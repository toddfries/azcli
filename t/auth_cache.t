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
use File::Temp qw(tempdir);
use Azure::Auth;
use Azure::Config;

my $dir = tempdir(CLEANUP => 1);
my $path = "$dir/tokens.json";

{
    my $cache = {
        access_token => 'tok',
        expires_at   => time() + 3600,
        refresh_token => 'ref',
        mode => 'device',
    };
    Azure::Auth::save_cache($path, $cache);
    my $got = Azure::Auth::load_cache($path);
    is($got->{access_token}, 'tok', 'load_cache access');
    is($got->{mode}, 'device', 'load_cache mode');
    ok(Azure::Auth::_still_valid($got), 'still valid future exp');
}

{
    my $expired = { access_token => 'x', expires_at => time() - 10 };
    ok(!Azure::Auth::_still_valid($expired), 'expired not valid');
    ok(!Azure::Auth::_still_valid(undef), 'undef not valid');
    ok(!Azure::Auth::_still_valid({ access_token => 'x' }), 'missing expires not valid');
    # within skew window
    my $skew = { access_token => 'x', expires_at => time() + 60 };
    ok(!Azure::Auth::_still_valid($skew), 'within 120s skew treated expired');
}

{
    # _b64url no padding /url safe
    my $b = Azure::Auth::_b64url("\x00\x01\xff");
    unlike($b, qr/[+\/=]/, 'b64url charset');
    ok(length Azure::Auth::_rand_bytes(16) == 16, 'rand 16 bytes');
}

# try_refresh with junk should fail soft
{
    my $cfg = {
        tenant_id  => '00000000-0000-0000-0000-000000000000',
        client_id  => '00000000-0000-0000-0000-000000000000',
        scope      => 'https://management.azure.com/user_impersonation offline_access',
        token_path => $path,
    };
    my $bad = { refresh_token => 'not-a-real-token', mode => 'device' };
    my $r = Azure::Auth::try_refresh($cfg, $bad);
    ok(!defined $r, 'try_refresh fails soft on bad token');
}

# A still-valid cache is reused. reup mints a new bearer anyway.
{
    my $cfg = {
        tenant_id  => '00000000-0000-0000-0000-000000000000',
        client_id  => '00000000-0000-0000-0000-000000000000',
        scope      => 'https://management.azure.com/user_impersonation offline_access',
        token_path => $path,
    };
    Azure::Auth::save_cache($path, {
        access_token => 'old',
        refresh_token => 'ref',
        expires_at => time() + 3600,
        mode => 'device',
    });
    is(Azure::Auth::get_access_token(config => $cfg), 'old', 'valid cache is reused');
    no warnings 'redefine';
    local *Azure::Auth::try_refresh = sub {
        return { access_token => 'new', expires_at => time() + 3600, mode => 'device' };
    };
    is(Azure::Auth::reup_access_token(config => $cfg), 'new', 'reup ignores a still-valid access token');
    is(Azure::Auth::get_access_token(config => $cfg), 'old', 'plain get still uses the cache');
}

{
    my $cfg = {
        tenant_id  => '00000000-0000-0000-0000-000000000000',
        client_id  => '00000000-0000-0000-0000-000000000000',
        scope      => 'https://management.azure.com/user_impersonation offline_access',
        token_path => $path,
    };
    Azure::Auth::save_cache($path, {
        access_token => 'old',
        expires_at => time() + 3600,
        mode => 'device',
    });
    eval { Azure::Auth::reup_access_token(config => $cfg) };
    like($@, qr/token refresh failed/, 'reup fails when refresh cannot run');
}

{
    my $cfg = {
        tenant_id  => '00000000-0000-0000-0000-000000000000',
        client_id  => '00000000-0000-0000-0000-000000000000',
        scope      => 'https://management.azure.com/.default',
        token_path => $path,
    };
    Azure::Auth::save_cache($path, {
        access_token => 'old-mi',
        expires_at => time() + 3600,
        mode => 'mi',
    });
    no warnings 'redefine';
    local *Azure::Auth::login_mi = sub { return ({ access_token => 'from-imds' }, undef) };
    is(Azure::Auth::reup_access_token(config => $cfg), 'from-imds', 'mi reup reads IMDS again');
    local *Azure::Auth::login_mi = sub { return (undef, 'IMDS down') };
    eval { Azure::Auth::reup_access_token(config => $cfg) };
    like($@, qr/managed identity token refresh failed: IMDS down/, 'mi reup failure is the error');
}

{
    no warnings 'redefine';
    local *Azure::Auth::reup_access_token = sub { return 'arm' };
    local *Azure::Auth::reup_scoped_token = sub { return 'blob' };
    is(Azure::Auth::reup_for_url('https://management.azure.com/subscriptions/x'), 'arm', 'ARM URL refreshes the ARM token');
    is(Azure::Auth::reup_for_url('https://acct.blob.core.windows.net/c/b'), 'blob', 'blob URL refreshes the storage token');
}

done_testing();
