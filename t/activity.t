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
use Azure::Monitor::Activity;
use Time::Piece;

sub ev {
    my (%p) = @_;
    return {
        eventTimestamp => $p{ts} // '2026-07-18T12:00:00Z',
        caller         => $p{caller} // 'user@example.com',
        correlationId  => $p{corr} // 'c1',
        resourceGroupName => $p{rg} // 'rg1',
        resourceId => $p{id} // '/subscriptions/x/resourceGroups/rg1/providers/Microsoft.Compute/virtualMachines/vm1',
        operationName => { value => $p{op} // 'Microsoft.Compute/virtualMachines/start/action' },
        status        => { value => $p{status} // 'Succeeded' },
        subStatus     => { value => '' },
        resourceType  => { value => $p{rtype} // 'Microsoft.Compute/virtualMachines' },
        category      => { value => 'Administrative' },
        level         => 'Informational',
        description   => $p{desc} // '',
    };
}

# --- parse_offset ---
{
    is(Azure::Monitor::Activity::parse_offset('1d'), 86400, '1d');
    is(Azure::Monitor::Activity::parse_offset('24h'), 86400, '24h');
    is(Azure::Monitor::Activity::parse_offset('30m'), 1800, '30m');
    is(Azure::Monitor::Activity::parse_offset('60s'), 60, '60s');
    eval { Azure::Monitor::Activity::parse_offset('0d') };
    like($@, qr/offset must be > 0|invalid/, 'zero offset rejected');
    eval { Azure::Monitor::Activity::parse_offset('91d') };
    like($@, qr/too large|90/, '91d rejected');
    eval { Azure::Monitor::Activity::parse_offset('nope') };
    like($@, qr/invalid/, 'bad offset');
}

# --- parse_iso8601 / resolve_time_range ---
{
    my $tp = Azure::Monitor::Activity::parse_iso8601('2026-07-18T15:30:00Z');
    is(Azure::Monitor::Activity::format_iso8601($tp), '2026-07-18T15:30:00Z', 'roundtrip iso');
    my $d = Azure::Monitor::Activity::parse_iso8601('2026-07-18');
    is(Azure::Monitor::Activity::format_iso8601($d), '2026-07-18T00:00:00Z', 'date-only');

    my $now = Time::Piece->strptime('2026-07-18T12:00:00', '%Y-%m-%dT%H:%M:%S');
    my ($s, $u, $m) = Azure::Monitor::Activity::resolve_time_range(
        now => $now, offset => '1d',
    );
    is($u, '2026-07-18T12:00:00Z', 'until=now');
    is($s, '2026-07-17T12:00:00Z', 'since=now-1d default path');
    is($m->{offset}, '1d', 'meta offset');

    my ($s2, $u2) = Azure::Monitor::Activity::resolve_time_range(
        now   => $now,
        since => '2026-07-18T00:00:00Z',
        until => '2026-07-18T06:00:00Z',
    );
    is($s2, '2026-07-18T00:00:00Z', 'explicit since');
    is($u2, '2026-07-18T06:00:00Z', 'explicit until');

    # default offset when nothing given
    my ($s3, $u3, $m3) = Azure::Monitor::Activity::resolve_time_range(now => $now);
    is($u3, '2026-07-18T12:00:00Z', 'default until now');
    is($s3, '2026-07-17T12:00:00Z', 'default since 1d');
    is($m3->{offset}, '1d', 'default offset recorded');

    eval {
        Azure::Monitor::Activity::resolve_time_range(
            since => '2026-07-19T00:00:00Z',
            until => '2026-07-18T00:00:00Z',
        );
    };
    like($@, qr/since must be before until/, 'inverted range');
}

# --- build_filter ---
{
    my $f = Azure::Monitor::Activity::build_filter(
        since => '2026-07-18T00:00:00Z',
        until => '2026-07-18T12:00:00Z',
    );
    like($f, qr/eventTimestamp ge '2026-07-18T00:00:00Z'/, 'filter since');
    like($f, qr/eventTimestamp le '2026-07-18T12:00:00Z'/, 'filter until');
    unlike($f, qr/resourceType/, 'resource type not in OData filter');

    my $f2 = Azure::Monitor::Activity::build_filter(
        since          => '2026-07-18T00:00:00Z',
        until          => '2026-07-18T12:00:00Z',
        resource_group => 'rg-a',
        caller         => "o'reilly\@x.com",
        resource_provider => 'Microsoft.Compute',
    );
    like($f2, qr/resourceGroupName eq 'rg-a'/, 'rg filter');
    like($f2, qr/resourceProvider eq 'Microsoft.Compute'/, 'provider filter');
    like($f2, qr/caller eq 'o''reilly\@x.com'/, 'odata quote escape');
}

# --- list_url ---
{
    my $url = Azure::Monitor::Activity::list_url(
        'sub-1',
        "eventTimestamp ge '2026-07-18T00:00:00Z' and eventTimestamp le '2026-07-18T01:00:00Z'",
    );
    like($url, qr{management\.azure\.com/subscriptions/sub-1/providers/Microsoft\.Insights/eventtypes/management/values},
        'list url path');
    like($url, qr{api-version=2015-04-01}, 'api version');
    like($url, qr{(?:\$filter=|%24filter=)}, 'has filter query');
}

# --- filter_resource_type: default all ---
{
    my $events = [
        ev(rtype => 'Microsoft.Compute/virtualMachines', op => 'Microsoft.Compute/virtualMachines/start/action'),
        ev(rtype => 'Microsoft.Network/networkInterfaces', op => 'Microsoft.Network/networkInterfaces/write',
           id => '/subscriptions/x/resourceGroups/rg1/providers/Microsoft.Network/networkInterfaces/nic1'),
        ev(rtype => 'Microsoft.Compute/disks', op => 'Microsoft.Compute/disks/write',
           id => '/subscriptions/x/resourceGroups/rg1/providers/Microsoft.Compute/disks/d1'),
    ];

    is(scalar @{ Azure::Monitor::Activity::filter_resource_type($events, 'all') }, 3,
        'resource-type all keeps everything');
    is(scalar @{ Azure::Monitor::Activity::filter_resource_type($events, undef) }, 3,
        'undef resource-type ≡ all');
    is(scalar @{ Azure::Monitor::Activity::filter_resource_type($events, '*') }, 3,
        'star ≡ all');
    is(scalar @{ Azure::Monitor::Activity::filter_resource_type($events, 'Microsoft.Compute/virtualMachines') }, 1,
        'exact type');
    is(scalar @{ Azure::Monitor::Activity::filter_resource_type($events, 'virtualMachines') }, 1,
        'bare type suffix');
    is(scalar @{ Azure::Monitor::Activity::filter_resource_type($events, 'Microsoft.Compute') }, 2,
        'provider prefix matches VMs + disks');
    is(scalar @{ Azure::Monitor::Activity::filter_resource_type($events, 'Microsoft.Network/networkInterfaces') }, 1,
        'nic type');
}

# --- status / operation filters ---
{
    my $events = [
        ev(status => 'Succeeded', op => 'Microsoft.Compute/virtualMachines/start/action'),
        ev(status => 'Failed',    op => 'Microsoft.Compute/virtualMachines/deallocate/action'),
        ev(status => 'Accepted',  op => 'Microsoft.Compute/virtualMachines/restart/action'),
    ];
    is(scalar @{ Azure::Monitor::Activity::filter_status($events, 'Failed') }, 1, 'status Failed');
    is(scalar @{ Azure::Monitor::Activity::filter_status($events, 'all') }, 3,
        'status all is not applied by filter_status alone'); # client uses 'all' to skip
    is(scalar @{ Azure::Monitor::Activity::filter_operation($events, 'deallocate') }, 1, 'op substr');
    is(scalar @{ Azure::Monitor::Activity::filter_operation($events, 'virtualMachines') }, 3, 'op broad');
}

# --- slim + text ---
{
    my $e = ev(
        ts => '2026-07-18T14:00:00Z',
        op => 'Microsoft.Compute/virtualMachines/deallocate/action',
        status => 'Succeeded',
        caller => 'ops@example.com',
    );
    my $s = Azure::Monitor::Activity::slim_event($e);
    is($s->{operation}, 'Microsoft.Compute/virtualMachines/deallocate/action', 'slim op');
    is($s->{status}, 'Succeeded', 'slim status');
    is($s->{resourceName}, 'vm1', 'slim name from id');
    is($s->{resourceType}, 'Microsoft.Compute/virtualMachines', 'slim type');

    my $result = {
        subscriptionId => 'sub-x',
        resource_type  => 'all',
        time => { since => '2026-07-18T00:00:00Z', until => '2026-07-18T23:59:59Z' },
        events => [$e, ev(rtype => 'Microsoft.Network/networkSecurityGroups',
            op => 'Microsoft.Network/networkSecurityGroups/write',
            id => '/subscriptions/x/resourceGroups/rg1/providers/Microsoft.Network/networkSecurityGroups/nsg1',
            ts => '2026-07-18T13:00:00Z')],
    };
    my $text = Azure::Monitor::Activity::format_text_report($result);
    like($text, qr/Activity log/, 'text header');
    like($text, qr/resource_type\s+all/, 'text shows all default');
    like($text, qr/deallocate/, 'text has op');
    like($text, qr/count\s+2/, 'text count');
    like($text, qr/^TIME\s+STATUS\s+OPERATION/m, 'event table header');

    my $sum = Azure::Monitor::Activity::summarize($result);
    is($sum->{count}, 2, 'summary count');
    ok($sum->{by_resource_type}{'Microsoft.Compute/virtualMachines'}, 'summary by type');
}

# --- negatives ---
{
    eval { Azure::Monitor::Activity::build_filter() };
    like($@, qr/since required/, 'filter needs since');
    eval { Azure::Monitor::Activity::list_url(undef, 'x') };
    like($@, qr/subscription required/, 'list_url needs sub');
    eval { Azure::Monitor::Activity::parse_iso8601('not-a-date') };
    like($@, qr/invalid timestamp/, 'bad timestamp');
    ok(!defined Azure::Monitor::Activity::slim_event(undef), 'slim undef');
}

done_testing();
