#!/usr/bin/env perl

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

use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/../lib";
use Test::More;
use JSON qw(encode_json decode_json);
use MIME::Base64 qw(encode_base64);
use HTTP::Response;
use File::Temp qw(tempdir);
use Azure::Auth;
use Azure::Config;

sub b64url {
    my ($raw) = @_;
    my $b = encode_base64($raw, '');
    $b =~ tr{+/}{-_};
    $b =~ s/=+\z//;
    return $b;
}

sub jwt_for {
    my (%c) = @_;
    return b64url('{"alg":"none"}') . '.' . b64url(encode_json(\%c)) . '.sig';
}

my $client = '22222222-2222-2222-2222-222222222222';
my $tenant = '11111111-1111-1111-1111-111111111111';
my $sub    = '44444444-4444-4444-4444-444444444444';
my $jwt = jwt_for(tid => $tenant, appid => $client, oid => '33333333-3333-3333-3333-333333333333');

my @urls;
my $fetch = sub {
    my ($url) = @_;
    push @urls, $url;
    my $res = HTTP::Response->new(200, 'OK');
    if ($url =~ m{/oauth2/token\?}) {
        $res->content(encode_json({
            access_token => $jwt,
            client_id    => $client,
            expires_in   => '1200',
            token_type   => 'Bearer',
            refresh_token => 'must-not-be-stored',
        }));
    } else {
        $res->content(encode_json({
            compute => { subscriptionId => $sub, name => 'vm-example' },
        }));
    }
    return $res;
};

my $dir = tempdir(CLEANUP => 1);
my $path = "$dir/tokens.json";
my $cfg = {
    token_path      => $path,
    tenant_id       => '00000000-0000-0000-0000-000000000001',
    client_id       => '04b07795-8ddb-461a-bbee-02f9e1bf7b46',
    subscription_id => '00000000-0000-0000-0000-000000000002',
    scope           => 'https://management.azure.com/user_impersonation offline_access',
};

{
    my $req = Azure::Auth::imds_request('http://169.254.169.254/metadata/identity/oauth2/token?api-version=2018-02-01');
    is($req->method, 'GET', 'IMDS request is GET');
    is($req->header('Metadata'), 'true', 'IMDS request sends Metadata true');
}

{
    my ($cache, $err) = Azure::Auth::login(config => $cfg, mode => 'mi', fetch => $fetch);
    ok($cache, 'login --mode mi returns a cache') or diag($err // '');
    is($err, undef, 'login mi has no error');
    is($cache->{mode}, 'mi', 'mode is mi');
    is($cache->{client_id}, $client, 'client id is the VM identity');
    is($cache->{tenant}, $tenant, 'tenant comes from the token');
    is($cache->{subscription_id}, $sub, 'subscription comes from instance metadata');
    ok(!exists $cache->{refresh_token}, 'cache has no refresh token');
    ok($urls[0] =~ /api-version=2018-02-01/, 'token URL pins 2018-02-01');
    ok($urls[0] =~ /resource=https%3A%2F%2Fmanagement\.azure\.com%2F/, 'token URL sets the ARM resource');
    unlike($urls[0], qr/client_id=/, 'system-assigned token URL has no client_id');
    ok($urls[1] =~ /metadata\/instance\?api-version=2021-02-01/, 'instance metadata is read');
    my $saved = Azure::Auth::load_cache($path);
    ok(!exists $saved->{refresh_token}, 'saved cache has no refresh token');
    unlike(encode_json($saved), qr/must-not-be-stored/, 'IMDS refresh token is dropped');
}

{
    local $ENV{AZCLI_TOKEN_PATH} = $path;
    local $ENV{AZCLI_SUB};
    delete $ENV{AZCLI_SUB};
    local $ENV{AZCLI_TENANT};
    delete $ENV{AZCLI_TENANT};
    is(Azure::Auth::default_subscription(), $sub, 'mi cache supplies the default subscription');
    local $ENV{AZCLI_SUB} = '00000000-0000-0000-0000-000000000002';
    is(Azure::Auth::default_subscription(), '00000000-0000-0000-0000-000000000002', 'AZCLI_SUB overrides the mi subscription');
}

{
    my ($c, $e) = Azure::Auth::login(config => $cfg, mode => 'nope');
    ok(!$c, 'unknown mode returns no cache');
    like($e, qr/unknown mode: nope/, 'unknown mode is rejected');
}

{
    my $token = Azure::Auth::get_access_token(config => $cfg);
    is($token, $jwt, 'valid mi cache is reused');
}

{
    my $saved = Azure::Auth::load_cache($path);
    $saved->{expires_at} = time() - 10;
    $saved->{access_token} = 'stale';
    Azure::Auth::save_cache($path, $saved);
    my $second = jwt_for(tid => $tenant, appid => $client);
    my $fetch2 = sub {
        my ($url) = @_;
        my $res = HTTP::Response->new(200, 'OK');
        if ($url =~ m{/oauth2/token\?}) {
            $res->content(encode_json({
                access_token => $second,
                client_id    => $client,
                expires_in   => 900,
                token_type   => 'Bearer',
            }));
        } else {
            $res->content(encode_json({ compute => { subscriptionId => $sub } }));
        }
        return $res;
    };
    local $Azure::Auth::IMDS_FETCH = $fetch2;
    my $token = Azure::Auth::get_access_token(config => $cfg);
    is($token, $second, 'expired mi cache is read again from IMDS');
    my $again = Azure::Auth::load_cache($path);
    ok(!exists $again->{refresh_token}, 'refreshed mi cache still has no refresh token');
}

done_testing();
