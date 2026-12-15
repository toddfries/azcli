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

package Azure::Http;
use strict;
use warnings;
use LWP::UserAgent;
use HTTP::Request;
use JSON qw(decode_json encode_json);
use Carp qw(croak);
use HTTP::Date ();
use Azure;
use Azure::Auth;

our $VERSION = $Azure::VERSION;

# Write gate: non-GET requires enable_write() / azcli --rw / AZCLI_RW=1.
our $ALLOW_WRITE = 0;

my $UA;

# Test hook: sub { my ($req) = @_; return HTTP::Response }.
our $SEND;

# Test hook: sub { my ($url) = @_; return $bearer }. Default refreshes the cache.
our $REUP;

# Bearer we already replaced in this process, so the next call skips the 401.
my %BEARER;

sub ua {
    $UA ||= LWP::UserAgent->new(
        agent   => "azcli-perl/$VERSION",
        timeout => 120,
        keep_alive => 1,
    );
    return $UA;
}

sub write_allowed {
    return $ALLOW_WRITE ? 1 : 0;
}

sub enable_write {
    my ($on) = @_;
    $on = 1 unless defined $on;
    $ALLOW_WRITE = $on ? 1 : 0;
    return $ALLOW_WRITE;
}

# Honor env once at first use if not already enabled by CLI.
sub apply_env_write_flag {
    my $v = $ENV{AZCLI_RW} // '';
    if ($v =~ /^(1|true|yes|on)$/i) {
        $ALLOW_WRITE = 1;
    }
    return $ALLOW_WRITE;
}

# Two query POSTs do not change a resource. read_query is accepted only
# for those URLs. Every other non-GET still needs --rw.
sub cost_query_allowed {
    my ($method, $url) = @_;
    return 0 unless defined $method && uc($method) eq 'POST';
    return 0 unless defined $url;
    return $url =~ m{\Ahttps://management\.azure\.com/subscriptions/[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}/providers/Microsoft\.CostManagement/query(?:\?|\z)}
        ? 1 : 0;
}

sub graph_query_allowed {
    my ($method, $url) = @_;
    return 0 unless defined $method && uc($method) eq 'POST';
    return 0 unless defined $url;
    return $url =~ m{\Ahttps://management\.azure\.com/providers/Microsoft\.ResourceGraph/resources(?:\?|\z)}
        ? 1 : 0;
}

sub _read_query_allowed {
    my ($method, $url) = @_;
    return 1 if cost_query_allowed($method, $url);
    return 1 if graph_query_allowed($method, $url);
    return 0;
}

sub _assert_method_allowed {
    my ($method, $url, $read_query) = @_;
    return if $method eq 'GET' || $method eq 'HEAD';
    return if $read_query && _read_query_allowed($method, $url);
    apply_env_write_flag() unless $ALLOW_WRITE;
    return if $ALLOW_WRITE;
    croak "Azure write blocked: HTTP $method requires --rw (or AZCLI_RW=1). "
        . "Default mode is GET-only; see AGENTS.md.";
}

# header() is list-context aware. An absent header returns an empty list,
# which shifts the following pair when the result is placed in a hash.
sub _async_headers {
    my ($res) = @_;
    my %hdr = (
        'Azure-AsyncOperation' => scalar $res->header('Azure-AsyncOperation'),
        'Location'             => scalar $res->header('Location'),
        'Retry-After'          => scalar $res->header('Retry-After'),
    );
    for my $extra (qw(x-ms-copy-status x-ms-copy-id x-ms-request-id)) {
        my $v = scalar $res->header($extra);
        $hdr{$extra} = $v if defined $v && length $v;
    }
    return \%hdr;
}

sub _current_bearer {
    my ($token) = @_;
    my %seen;
    while (defined $token && defined $BEARER{$token} && !$seen{$token}++) {
        $token = $BEARER{$token};
    }
    return $token;
}

sub _apply_bearer {
    my ($req, $token) = @_;
    $token = _current_bearer($token);
    $req->header(Authorization => "Bearer $token") if defined $token && length $token;
    return $token;
}

sub _expired_token {
    my ($res) = @_;
    return 0 if !defined $res || $res->is_success;
    my $body = $res->decoded_content // '';
    return $body =~ /ExpiredAuthenticationToken/ ? 1 : 0;
}

# Refresh once. The Auth error is the failure; the expiry body is not.
sub _reup_bearer {
    my ($url) = @_;
    my $fresh = eval { $REUP ? $REUP->($url) : Azure::Auth::reup_for_url($url) };
    if ($@) {
        my $err = $@;
        $err =~ s/\s+\z//;
        croak "$err\n";
    }
    croak "token refresh failed\n" unless defined $fresh && length $fresh;
    return $fresh;
}

sub request {
    my (%arg) = @_;
    my $method  = uc($arg{method} // 'GET');
    my $url     = $arg{url} // croak "url required";
    my $token   = $arg{token};
    my $body    = $arg{body};    # hashref → JSON, or raw string
    my $headers = $arg{headers} // {};
    my $raw_response = $arg{raw_response} ? 1 : 0;
    my $raw_body = $arg{raw_body} ? 1 : 0;
    my %accept = map { $_ => 1 } @{ $arg{accept_status} // [] };

    _assert_method_allowed($method, $url, $arg{read_query});

    my $req = HTTP::Request->new($method, $url);
    $token = _apply_bearer($req, $token) if defined $token && length $token;
    $req->header(Accept => 'application/json');
    while (my ($k, $v) = each %$headers) {
        $req->header($k => $v);
    }
    if (defined $body) {
        my $raw = ref($body) ? encode_json($body) : $body;
        $req->content($raw);
        $req->header('Content-Type' => 'application/json') unless $req->header('Content-Type');
    }


    my $tries = 0;
    my $reupped = 0;
    while (1) {
        $tries++;
        my $res = $SEND ? $SEND->($req) : ua()->request($req);
        if ($res->code == 429 || $res->code == 503) {
            my $wait = retry_wait_seconds(scalar $res->header('Retry-After'), $tries, time);
            last if $tries > 5;
            sleep $wait;
            next;
        }
        if (!$reupped && _expired_token($res) && defined $token && length $token) {
            $reupped = 1;
            my $fresh = _reup_bearer($url);
            $BEARER{$token} = $fresh;
            $token = $fresh;
            _apply_bearer($req, $token);
            $tries--;
            next;
        }
        unless ($res->is_success || $accept{$res->code}) {
            my $err = $res->status_line;
            my $c = $res->decoded_content // '';
            $c = substr($c, 0, 800) if length($c) > 800;
            croak "HTTP $method $url failed: $err\n$c";
        }
        if ($raw_response || $raw_body) {
            my $hdr = _async_headers($res);
            return {
                status => $res->code,
                headers => $hdr,
                body => $raw_body ? undef : _decode_body($res),
                content => $res->content,
            };
        }
        return _decode_body($res);
    }
    croak "HTTP $method $url: too many retries";
}

# Seconds to sleep before another try.
# Retry-After is either delta-seconds or an HTTP-date (RFC 9110).
# A date must not be numified (that becomes 0 and tight-loops).
# Floor is 1s so a 0 or a past date still backs off. Cap is 30s.
# Missing or unparseable header uses 2**$tries, then the same floor and cap.
sub retry_wait_seconds {
    my ($header, $tries, $now) = @_;
    $tries = 1 if !defined $tries || $tries < 1;
    $now = time unless defined $now;
    my $wait;
    if (!defined $header || $header !~ /\S/) {
        $wait = 2 ** $tries;
    } elsif ($header =~ /^\s*(\d+(?:\.\d+)?)\s*\z/) {
        $wait = $1 + 0;
    } else {
        my $when = HTTP::Date::str2time($header);
        if (defined $when) {
            $wait = $when - $now;
        } else {
            $wait = 2 ** $tries;
        }
    }
    $wait = 1 if $wait < 1;
    $wait = 30 if $wait > 30;
    return $wait;
}

# Status code from an Azure::Http croak string, or undef.
sub failure_status {
    my ($err) = @_;
    return undef unless defined $err;
    return $1 + 0 if $err =~ /failed:\s+(\d{3})\b/;
    return undef;
}

sub _decode_body {
    my ($res) = @_;
    my $content = $res->decoded_content // '';
    return undef if $content eq '';
    return decode_json($content);
}

sub get_json {
    my ($url, $token) = @_;
    return request(method => 'GET', url => $url, token => $token);
}

sub put_json {
    my ($url, $token, $body) = @_;
    return request(method => 'PUT', url => $url, token => $token, body => $body, raw_response => 1);
}

sub post_json {
    my ($url, $token, $body) = @_;
    return request(method => 'POST', url => $url, token => $token, body => $body, raw_response => 1);
}

sub patch_json {
    my ($url, $token, $body) = @_;
    return request(method => 'PATCH', url => $url, token => $token, body => $body, raw_response => 1);
}

sub delete_json {
    my ($url, $token) = @_;
    return request(method => 'DELETE', url => $url, token => $token, raw_response => 1);
}

sub get_all_pages {
    my ($url, $token) = @_;
    my @items;
    while ($url) {
        my $data = get_json($url, $token);
        if (ref($data) eq 'HASH' && ref($data->{value}) eq 'ARRAY') {
            push @items, @{ $data->{value} };
            $url = $data->{nextLink};
        } else {
            return $data; # non-paged
        }
    }
    return \@items;
}

1;
