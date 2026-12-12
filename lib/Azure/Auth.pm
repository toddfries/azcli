# Copyright (c) 2026 Todd T. Fries <todd@fries.net>
#
# Permission to use, copy, modify, and distribute this software for any
# purpose with or without fee is hereby granted, provided that the above
# copyright notice and this permission notice appear in all copies.
#
# THE SOFTWARE IS PROVIDED "AS IS" AND THE AUTHOR DISCLAIMS ALL WARRANTIES
# WITH REGARD TO THIS SOFTWARE INCLUDING ALL IMPLIED WARRANTIES OF
# MERCHANTABILITY AND FITNESS. IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR
# ANY SPECIAL, DIRECT, INDIRECT, OR CONSEQUENTIAL DAMAGES OR ANY DAMAGES
# WHATSOEVER RESULTING FROM LOSS OF USE, DATA OR PROFITS, WHETHER IN AN
# ACTION OF CONTRACT, NEGLIGENCE OR OTHER TORTIOUS ACTION, ARISING OUT OF
# OR IN CONNECTION WITH THE USE OR PERFORMANCE OF THIS SOFTWARE.

package Azure::Auth;
use strict;
use warnings;
use JSON qw(decode_json encode_json);
use LWP::UserAgent;
use HTTP::Request::Common qw(POST);
use MIME::Base64 qw(encode_base64 decode_base64);
use HTTP::Request;
use Digest::SHA qw(sha256);
use IO::Socket::INET;
use Time::HiRes qw(sleep);
use Carp qw(croak);
use Azure::Config;
use Azure;

our $VERSION = $Azure::VERSION;

sub _ua {
    return LWP::UserAgent->new(agent => "azcli-perl/$VERSION", timeout => 30);
}

sub _b64url {
    my ($data) = @_;
    my $b = encode_base64($data, '');
    $b =~ tr{+/}{-_};
    $b =~ s/=+\z//;
    return $b;
}

sub _rand_bytes {
    my ($n) = @_;
    open my $fh, '<:raw', '/dev/urandom' or croak "urandom: $!";
    my $buf;
    read($fh, $buf, $n) == $n or croak "urandom short read";
    close $fh;
    return $buf;
}

sub _token_url {
    my ($tenant) = @_;
    return "https://login.microsoftonline.com/$tenant/oauth2/v2.0/token";
}

sub _auth_url {
    my ($tenant) = @_;
    return "https://login.microsoftonline.com/$tenant/oauth2/v2.0/authorize";
}

sub _device_url {
    my ($tenant) = @_;
    return "https://login.microsoftonline.com/$tenant/oauth2/v2.0/devicecode";
}

sub load_cache {
    my ($path) = @_;
    return Azure::Config::read_json_file($path);
}

sub save_cache {
    my ($path, $data) = @_;
    Azure::Config::write_json_file($path, $data, 0600);
}

sub _still_valid {
    my ($cache) = @_;
    return 0 unless $cache && $cache->{access_token} && $cache->{expires_at};
    return time() < ($cache->{expires_at} - 120);
}

sub _store_token_response {
    my ($cfg, $data, $mode) = @_;
    my $expires_in = $data->{expires_in} // 3600;
    my $cache = {
        access_token  => $data->{access_token},
        refresh_token => $data->{refresh_token},
        expires_at    => time() + $expires_in,
        tenant        => $cfg->{tenant_id},
        client_id     => $cfg->{client_id},
        scope         => $data->{scope} // $cfg->{scope},
        mode          => $mode,
        token_type    => $data->{token_type} // 'Bearer',
    };
    save_cache($cfg->{token_path}, $cache);
    return $cache;
}

sub try_refresh {
    my ($cfg, $cache) = @_;
    return undef unless $cache && $cache->{refresh_token};
    my $ua = _ua();
    my $res = $ua->post(_token_url($cfg->{tenant_id}), {
        grant_type    => 'refresh_token',
        client_id     => $cfg->{client_id},
        refresh_token => $cache->{refresh_token},
        scope         => $cfg->{scope},
    });
    return undef unless $res->is_success;
    my $data = decode_json($res->decoded_content);
    # keep old refresh if not rotated
    $data->{refresh_token} //= $cache->{refresh_token};
    return _store_token_response($cfg, $data, $cache->{mode} // 'refresh');
}

# B: device code flow
sub login_device {
    my ($cfg, %opt) = @_;
    my $ua = _ua();
    my $res = $ua->post(_device_url($cfg->{tenant_id}), {
        client_id => $cfg->{client_id},
        scope     => $cfg->{scope},
    });
    unless ($res->is_success) {
        return (undef, "device code request failed: " . $res->status_line . "\n" . ($res->decoded_content // ''));
    }
    my $dc = decode_json($res->decoded_content);
    my $msg = $dc->{message} // sprintf(
        "To sign in, open %s and enter code %s",
        $dc->{verification_uri} // 'https://microsoft.com/devicelogin',
        $dc->{user_code} // '?'
    );
    print STDERR "$msg\n";
    print STDERR "Waiting for approval...\n";

    my $interval = $dc->{interval} // 5;
    my $expires  = time() + ($dc->{expires_in} // 900);
    while (time() < $expires) {
        sleep $interval;
        my $tr = $ua->post(_token_url($cfg->{tenant_id}), {
            grant_type  => 'urn:ietf:params:oauth:grant-type:device_code',
            client_id   => $cfg->{client_id},
            device_code => $dc->{device_code},
        });
        my $body = eval { decode_json($tr->decoded_content // '{}') } // {};
        if ($tr->is_success && $body->{access_token}) {
            my $cache = _store_token_response($cfg, $body, 'device');
            print STDERR "Device login OK.\n";
            return ($cache, undef);
        }
        my $err = $body->{error} // '';
        next if $err eq 'authorization_pending';
        if ($err eq 'slow_down') {
            $interval += 5;
            next;
        }
        return (undef, "device token error: $err " . ($body->{error_description} // $tr->status_line));
    }
    return (undef, "device code expired");
}

# A: auth code + PKCE + localhost
sub login_pkce {
    my ($cfg, %opt) = @_;
    my $port = $opt{port} // 0; # 0 = ephemeral

    my $server = IO::Socket::INET->new(
        LocalAddr => '127.0.0.1',
        LocalPort => $port,
        Proto     => 'tcp',
        Listen    => 1,
        ReuseAddr => 1,
    ) or return (undef, "cannot bind localhost: $!");

    my $listen_port = $server->sockport;
    my $redirect = "http://localhost:$listen_port/";

    my $verifier  = _b64url(_rand_bytes(32));
    my $challenge = _b64url(sha256($verifier));
    my $state     = _b64url(_rand_bytes(16));

    my $scope = $cfg->{scope};
    $scope =~ s/ /+/g;
    my $url = _auth_url($cfg->{tenant_id})
        . "?client_id=" . _ue($cfg->{client_id})
        . "&response_type=code"
        . "&redirect_uri=" . _ue($redirect)
        . "&response_mode=query"
        . "&scope=" . _ue($cfg->{scope})
        . "&state=" . _ue($state)
        . "&code_challenge=" . _ue($challenge)
        . "&code_challenge_method=S256";

    print STDERR "PKCE login: open this URL in a browser:\n\n$url\n\n";
    print STDERR "Listening on $redirect ...\n";

    # try to open browser
    if ($opt{open_browser} // 1) {
        for my $cmd (
            "xdg-open '$url'",
            "sensible-browser '$url'",
            "open '$url'",
        ) {
            system("$cmd >/dev/null 2>&1") == 0 and last;
        }
    }

    local $SIG{ALRM} = sub { croak "PKCE login timed out waiting for browser redirect" };
    alarm($opt{timeout} // 300);
    my $client = $server->accept;
    alarm(0);
    unless ($client) {
        close $server;
        return (undef, "accept failed: $!");
    }

    my $req = '';
    while (<$client>) {
        $req .= $_;
        last if $req =~ /\r\n\r\n/;
    }
    my ($path) = $req =~ m{^GET\s+(\S+)};
    my %q;
    if ($path && $path =~ /\?(.+)/) {
        for my $pair (split /&/, $1) {
            my ($k, $v) = split /=/, $pair, 2;
            $v //= '';
            $v =~ s/\+/ /g;
            $v =~ s/%([0-9A-Fa-f]{2})/chr(hex($1))/eg;
            $q{$k} = $v;
        }
    }

    my $html_ok = "<html><body><h1>azcli login OK</h1><p>You can close this tab.</p></body></html>";
    my $html_err = "<html><body><h1>azcli login failed</h1><p>See terminal.</p></body></html>";

    if (!$q{code} || ($q{state} // '') ne $state) {
        my $err = $q{error_description} // $q{error} // "missing code/state mismatch";
        print {$client} "HTTP/1.1 400 Bad Request\r\nContent-Type: text/html\r\nConnection: close\r\n\r\n$html_err";
        close $client;
        close $server;
        return (undef, "PKCE redirect error: $err");
    }

    print {$client} "HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nConnection: close\r\n\r\n$html_ok";
    close $client;
    close $server;

    my $ua = _ua();
    my $tres = $ua->post(_token_url($cfg->{tenant_id}), {
        grant_type    => 'authorization_code',
        client_id     => $cfg->{client_id},
        code          => $q{code},
        redirect_uri  => $redirect,
        code_verifier => $verifier,
        scope         => $cfg->{scope},
    });
    unless ($tres->is_success) {
        return (undef, "PKCE token exchange failed: " . $tres->status_line . "\n" . ($tres->decoded_content // ''));
    }
    my $tdata = decode_json($tres->decoded_content);
    my $cache = _store_token_response($cfg, $tdata, 'pkce');
    print STDERR "PKCE login OK.\n";
    return ($cache, undef);
}

sub _ue {
    my ($s) = @_;
    $s //= '';
    $s =~ s/([^A-Za-z0-9\-\._~])/sprintf("%%%02X", ord($1))/eg;
    return $s;
}

# client credentials (legacy / automation)
sub login_client_credentials {
    my ($cfg, %opt) = @_;
    my $secret = $opt{client_secret} // $ENV{AZCLI_CLIENT_SECRET}
        // return (undef, "AZCLI_CLIENT_SECRET not set");
    my $scope = $opt{scope} // 'https://management.azure.com/.default';
    my $ua = _ua();
    my $res = $ua->post(_token_url($cfg->{tenant_id}), {
        grant_type    => 'client_credentials',
        client_id     => $cfg->{client_id},
        client_secret => $secret,
        scope         => $scope,
    });
    unless ($res->is_success) {
        return (undef, "client_credentials failed: " . $res->status_line . "\n" . ($res->decoded_content // ''));
    }
    my $data = decode_json($res->decoded_content);
    return (_store_token_response($cfg, $data, 'sp'), undef);
}

# Return a cached token, refresh it, or ask for azcli login.
# mode mi has no refresh token; an expired cache is read again from IMDS.
# force skips a still-valid access token. Azure can reject that bearer
# (ExpiredAuthenticationToken) while expires_at still looks fine.
sub get_access_token {
    my (%opt) = @_;
    my $cfg = $opt{config} // Azure::Config::load();
    my $cache = load_cache($cfg->{token_path});

    if (!$opt{force} && _still_valid($cache)) {
        return $cache->{access_token};
    }

    if ($cache && ($cache->{mode} // '') eq 'az') {
        croak "Cached login used az, which azcli no longer calls. Run: azcli login\n";
    }

    if ($cache && ($cache->{mode} // '') eq 'mi') {
        my ($fresh, $err) = login_mi($cfg);
        croak "managed identity token refresh failed: $err\n" if !$fresh;
        return $fresh->{access_token};
    }

    if (my $refreshed = try_refresh($cfg, $cache)) {
        return $refreshed->{access_token};
    }

    croak "token refresh failed. Run: azcli login\n" if $opt{force};
    croak "No valid token. Run: azcli login\n";
}

# Ignore the cached access token and mint another one.
sub reup_access_token {
    my (%opt) = @_;
    $opt{force} = 1;
    return get_access_token(%opt);
}

# Subscription for commands that omit --sub.
# An explicit AZCLI_SUB wins. Otherwise mode mi uses the VM metadata
# subscription stored at login, and every other mode uses config.
sub default_subscription {
    my ($cfg) = @_;
    $cfg //= Azure::Config::load();
    if (!$ENV{AZCLI_SUB}) {
        my $cache = eval { load_cache($cfg->{token_path}) };
        if ($cache && ($cache->{mode} // '') eq 'mi') {
            my $sub = $cache->{subscription_id} // '';
            return $sub if length $sub;
        }
    }
    return $cfg->{subscription_id};
}

our $STORAGE_SCOPE = 'https://storage.azure.com/user_impersonation offline_access';

# A second audience. The ARM access_token is left alone.
# The refresh token from login can mint a storage token when the app
# has that delegated permission and the user has consented.
# mode=sp uses client credentials and https://storage.azure.com/.default.
sub get_scoped_token {
    my (%opt) = @_;
    my $scope = $opt{scope} // croak "scope required";
    my $cfg = $opt{config} // Azure::Config::load();
    my $cache = load_cache($cfg->{token_path}) || {};
    my $slot = $cache->{scopes}{$scope};
    if (!$opt{force} && $slot && _still_valid($slot)) {
        return $slot->{access_token};
    }

    if ($cache->{refresh_token}) {
        my $ua = _ua();
        my $res = $ua->post(_token_url($cfg->{tenant_id}), {
            grant_type    => 'refresh_token',
            client_id     => $cfg->{client_id},
            refresh_token => $cache->{refresh_token},
            scope         => $scope,
        });
        if ($res->is_success) {
            my $data = decode_json($res->decoded_content);
            $cache->{scopes}{$scope} = {
                access_token => $data->{access_token},
                expires_at   => time() + ($data->{expires_in} // 3600),
                scope        => $data->{scope} // $scope,
            };
            $cache->{refresh_token} = $data->{refresh_token} if $data->{refresh_token};
            save_cache($cfg->{token_path}, $cache);
            return $data->{access_token};
        }
        my $err = $res->decoded_content // '';
        $err = substr($err, 0, 400) if length($err) > 400;
        $opt{_refresh_error} = "storage token refresh failed: " . $res->status_line . "\n$err";
    }

    if ($ENV{AZCLI_CLIENT_SECRET}) {
        my $sp_scope = $scope;
        if ($sp_scope =~ m{\A(https://[A-Za-z0-9.-]+)/}) {
            $sp_scope = "$1/.default";
        }
        my $ua = _ua();
        my $res = $ua->post(_token_url($cfg->{tenant_id}), {
            grant_type    => 'client_credentials',
            client_id     => $cfg->{client_id},
            client_secret => $ENV{AZCLI_CLIENT_SECRET},
            scope         => $sp_scope,
        });
        if ($res->is_success) {
            my $data = decode_json($res->decoded_content);
            $cache->{scopes}{$scope} = {
                access_token => $data->{access_token},
                expires_at   => time() + ($data->{expires_in} // 3600),
                scope        => $sp_scope,
            };
            save_cache($cfg->{token_path}, $cache);
            return $data->{access_token};
        }
        my $err = $res->decoded_content // '';
        $err = substr($err, 0, 400) if length($err) > 400;
        croak "storage client-credentials failed: " . $res->status_line . "\n$err";
    }

    if ($opt{_refresh_error}) {
        croak $opt{_refresh_error}
            . "\nThe app registration needs delegated $scope, "
            . "and the user needs a blob data role. "
            . "Or pass --account-key / AZCLI_STORAGE_KEY, or --sas.\n";
    }
    croak "No storage token. Run azcli login (the refresh token is reused for $scope), "
        . "or pass --account-key / AZCLI_STORAGE_KEY, or --sas.\n";
}

sub reup_scoped_token {
    my (%opt) = @_;
    $opt{force} = 1;
    return get_scoped_token(%opt);
}

# ARM bearer, or a storage bearer when the URL is the blob data plane.
sub reup_for_url {
    my ($url) = @_;
    $url //= '';
    if ($url =~ m{\Ahttps://[^/?#]+\.core\.windows\.net(?:[/?#]|\z)}i) {
        return reup_scoped_token(scope => $STORAGE_SCOPE);
    }
    return reup_access_token();
}

# System-assigned managed identity. No client_id query, no secret, no refresh token.
# $IMDS_FETCH is a test hook: sub { my ($url) = @_; return HTTP::Response }.
our $IMDS_TOKEN_URL = 'http://169.254.169.254/metadata/identity/oauth2/token';
our $IMDS_INSTANCE_URL = 'http://169.254.169.254/metadata/instance';
our $IMDS_TOKEN_API = '2018-02-01';
our $IMDS_INSTANCE_API = '2021-02-01';
our $IMDS_FETCH;

sub imds_request {
    my ($url) = @_;
    my $req = HTTP::Request->new(GET => $url);
    $req->header(Metadata => 'true');
    return $req;
}

sub _imds_ua {
    my $ua = LWP::UserAgent->new(agent => "azcli-perl/$VERSION", timeout => 10);
    $ua->no_proxy('169.254.169.254');
    return $ua;
}

sub imds_get {
    my ($url) = @_;
    return $IMDS_FETCH->($url) if $IMDS_FETCH;
    return _imds_ua()->request(imds_request($url));
}

sub jwt_payload {
    my ($jwt) = @_;
    return {} unless defined $jwt && $jwt =~ /\A[^.]+\.([^.]+)\./;
    my $p = $1;
    $p =~ tr{-_}{+/};
    my $pad = (4 - length($p) % 4) % 4;
    $p .= '=' x $pad;
    my $json = eval { decode_base64($p) };
    return {} unless defined $json && length $json;
    my $data = eval { decode_json($json) };
    return ref $data eq 'HASH' ? $data : {};
}

sub _imds_fail {
    my ($what, $res) = @_;
    my $line = $res && $res->can('status_line') ? $res->status_line : 'no response';
    my $body = $res && $res->can('decoded_content') ? ($res->decoded_content // '') : '';
    $body =~ s/\s+/ /g;
    $body = substr($body, 0, 240) if length $body > 240;
    return "$what failed: $line $body";
}

sub login_mi {
    my ($cfg, %opt) = @_;
    my $fetch = $opt{fetch} // \&imds_get;
    my $resource = $opt{resource} // 'https://management.azure.com/';
    my $token_url = $IMDS_TOKEN_URL
        . '?api-version=' . _ue($IMDS_TOKEN_API)
        . '&resource=' . _ue($resource);
    my $res = eval { $fetch->($token_url) };
    return (undef, "IMDS token request failed: $@") if $@ || !$res;
    unless ($res->is_success) {
        return (undef, _imds_fail('IMDS token', $res));
    }
    my $data = eval { decode_json($res->decoded_content // '{}') } // {};
    my $access = $data->{access_token} // '';
    return (undef, "IMDS token response had no access_token") unless length $access;
    my $claims = jwt_payload($access);
    my $client_id = $data->{client_id} // $claims->{appid} // '';
    my $tenant = $claims->{tid} // '';
    return (undef, "IMDS token had no client_id") unless length $client_id;
    return (undef, "IMDS token had no tenant id") unless length $tenant;

    my $inst_url = $IMDS_INSTANCE_URL . '?api-version=' . _ue($IMDS_INSTANCE_API);
    my $ires = eval { $fetch->($inst_url) };
    return (undef, "IMDS instance request failed: $@") if $@ || !$ires;
    unless ($ires->is_success) {
        return (undef, _imds_fail('IMDS instance', $ires));
    }
    my $meta = eval { decode_json($ires->decoded_content // '{}') } // {};
    my $compute = ref $meta->{compute} eq 'HASH' ? $meta->{compute} : {};
    my $sub = $compute->{subscriptionId} // '';
    return (undef, "IMDS instance metadata had no subscriptionId") unless length $sub;

    my $expires_in = $data->{expires_in} // 3600;
    my $cache = {
        access_token    => $access,
        expires_at      => time() + $expires_in,
        tenant          => $tenant,
        client_id       => $client_id,
        subscription_id => $sub,
        scope           => $resource,
        mode            => 'mi',
        token_type      => $data->{token_type} // 'Bearer',
    };
    save_cache($cfg->{token_path}, $cache);
    return ($cache, undef);
}

sub login {
    my (%opt) = @_;
    my $cfg = $opt{config} // Azure::Config::load();
    my $mode = $opt{mode} // 'auto'; # auto|pkce|device|sp|mi

    if ($mode eq 'az') {
        return (undef, "mode az was removed; azcli does not call az. Use device, pkce, or sp.\n");
    }
    if ($mode eq 'mi') {
        return login_mi($cfg, %opt);
    }
    if ($mode eq 'auto') {
        my ($c, $e);
        ($c, $e) = login_device($cfg);
        return ($c, undef) if $c;
        print STDERR "mode device: $e\n" if $e;

        ($c, $e) = login_pkce($cfg, %opt);
        return ($c, undef) if $c;
        return (undef, "all login modes failed; last pkce: $e");
    }
    if ($mode eq 'device') { return login_device($cfg); }
    if ($mode eq 'pkce')   { return login_pkce($cfg, %opt); }
    if ($mode eq 'sp')     { return login_client_credentials($cfg, %opt); }
    return (undef, "unknown mode: $mode");
}

1;
