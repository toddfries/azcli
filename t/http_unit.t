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

# Pure unit coverage for Azure::Http helpers where network is not required.
use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/../lib";
use Test::More;
use Azure::Http;
use HTTP::Date qw(time2str);
use HTTP::Response;

ok(Azure::Http::ua(), 'ua singleton');
is(Azure::Http::ua(), Azure::Http::ua(), 'ua same object');

# request() without url croaks
{
    eval { Azure::Http::request(method => 'GET') };
    like($@, qr/url required/, 'request requires url');
}

# Retry-After: numeric floor 1s, cap 30s, HTTP-date is a delta not a numified string.
{
    is(Azure::Http::retry_wait_seconds(undef, 1, 1_000), 2, 'missing header uses 2**tries');
    is(Azure::Http::retry_wait_seconds('0', 1, 1_000), 1, 'zero waits at least 1s');
    is(Azure::Http::retry_wait_seconds('5', 1, 1_000), 5, 'numeric seconds');
    is(Azure::Http::retry_wait_seconds('120', 1, 1_000), 30, 'numeric cap 30');
    is(Azure::Http::retry_wait_seconds('not-a-date', 3, 1_000), 8, 'garbage falls back to backoff');
    my $now = 1_700_000_000;
    my $soon = time2str($now + 10);
    is(Azure::Http::retry_wait_seconds($soon, 1, $now), 10, 'HTTP-date delta');
    my $past = time2str($now - 50);
    is(Azure::Http::retry_wait_seconds($past, 1, $now), 1, 'past HTTP-date floors at 1');
    my $far = time2str($now + 3600);
    is(Azure::Http::retry_wait_seconds($far, 1, $now), 30, 'far HTTP-date caps at 30');
    # The bug: numifying an IMF-fix date yields 0 and would not sleep.
    ok($soon !~ /^\d/, 'date header is not a bare integer');
    is(Azure::Http::failure_status("HTTP GET https://x failed: 403 Forbidden\n"), 403, '403 from croak');
    is(Azure::Http::failure_status("HTTP GET https://x failed: 404 Not Found\n"), 404, '404 from croak');
    ok(!defined Azure::Http::failure_status('no status'), 'non-http error');
}

# Absent async headers must stay undef. An empty list from header() used to
# shift Location into the Azure-AsyncOperation value.
{
    use HTTP::Response;
    my $bare = HTTP::Response->new(200, 'OK');
    my $h = Azure::Http::_async_headers($bare);
    is($h->{'Azure-AsyncOperation'}, undef, 'missing async header stays undef');
    is($h->{Location}, undef, 'missing location stays undef');
    is($h->{'Retry-After'}, undef, 'missing retry stays undef');
    my $loc = HTTP::Response->new(202, 'Accepted');
    $loc->header(Location => 'https://example.test/op');
    my $one = Azure::Http::_async_headers($loc);
    is($one->{Location}, 'https://example.test/op', 'location kept under its own name');
    is($one->{'Azure-AsyncOperation'}, undef, 'async name is not the word Location');
}

# ExpiredAuthenticationToken refreshes once and retries with the new bearer.
# The expiry body is not the error when refresh itself fails.
{
    my $expiry = '{"error":{"code":"ExpiredAuthenticationToken","message":"The access token expiry UTC time \'12/12/2026 5:19:00 AM\' is earlier than current UTC time \'12/12/2026 5:19:01 AM\'."}}';
    my @auth;
    my $reups = 0;
    local $Azure::Http::SEND = sub {
        my ($req) = @_;
        my $got = $req->header('Authorization') // '';
        push @auth, $got;
        return HTTP::Response->new(401, 'Unauthorized', [], $expiry) if $got eq 'Bearer stale';
        return HTTP::Response->new(200, 'OK', ['Content-Type' => 'application/json'], '{"ok":1}');
    };
    local $Azure::Http::REUP = sub { $reups++; return 'fresh' };
    my $stderr = '';
    open my $errfh, '>', \$stderr;
    local *STDERR = $errfh;
    my $data = Azure::Http::get_json('https://management.azure.com/x', 'stale');
    is($data->{ok}, 1, 'expired token retries and returns the body');
    is($reups, 1, 'one refresh');
    is_deeply(\@auth, ['Bearer stale', 'Bearer fresh'], 'retry uses the new bearer');
    my $again = Azure::Http::get_json('https://management.azure.com/x', 'stale');
    is($again->{ok}, 1, 'later call uses the refreshed bearer');
    is($reups, 1, 'cached bearer is not refreshed again');
    is($auth[-1], 'Bearer fresh', 'later call does not send the stale bearer');
    is($stderr, '', 'refresh is silent');
}

{
    my $expiry = '{"error":{"code":"ExpiredAuthenticationToken"}}';
    my $reups = 0;
    local $Azure::Http::SEND = sub {
        return HTTP::Response->new(401, 'Unauthorized', [], $expiry);
    };
    local $Azure::Http::REUP = sub { $reups++; die "token refresh failed. Run: azcli login\n" };
    eval { Azure::Http::get_json('https://management.azure.com/x', 'stale-die') };
    like($@, qr/^token refresh failed\. Run: azcli login/, 'refresh failure is the error');
    unlike($@, qr/ExpiredAuthenticationToken/, 'expiry body is dropped when refresh fails');
    is($reups, 1, 'failed refresh is not retried');
}

{
    my $reups = 0;
    local $Azure::Http::SEND = sub {
        return HTTP::Response->new(401, 'Unauthorized', [], '{"error":{"code":"ExpiredAuthenticationToken"}}');
    };
    local $Azure::Http::REUP = sub { $reups++; return 'still-bad' };
    eval { Azure::Http::get_json('https://management.azure.com/x', 'stale-again') };
    like($@, qr/ExpiredAuthenticationToken/, 'a second expiry is reported');
    is($reups, 1, 'only one refresh per request');
}

{
    my $reups = 0;
    local $Azure::Http::SEND = sub {
        return HTTP::Response->new(403, 'Forbidden', [], '{"error":{"code":"AuthorizationFailed"}}');
    };
    local $Azure::Http::REUP = sub { $reups++; return 'nope' };
    eval { Azure::Http::get_json('https://management.azure.com/x', 'denied') };
    like($@, qr/AuthorizationFailed/, 'permission failure stays a permission failure');
    is($reups, 0, 'permission failure does not refresh');
}

done_testing();
