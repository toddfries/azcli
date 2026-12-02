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
use Test::More;
use Azure::Cost;

Azure::Cost::set_period('month');
Azure::Cost::set_dry_run(0);

is_deeply(
    [Azure::Cost::free_ids()],
    [qw(group vnet subnet nsg nsg-rule nic route-table storage-container storage-keys)],
    'free sections',
);
is_deeply(
    [Azure::Cost::missing_ids()],
    [qw(public-ip vm vm-power disk snapshot restore-point disk-transfer storage-account blob lb nat private-endpoint appgw asr rest)],
    'sections that still need a rate',
);

{
    my $r = Azure::Cost::quote_change(section => 'group', action => 'add', name => 'rg');
    ok(${ $r->{complete} }, 'free create is complete');
    is($r->{added}, '0.000000', 'free create adds nothing');
    is($r->{period}, 'month', 'default period month');
    is($r->{hours}, 730, 'month is 730 hours');
    is($r->{items}[0]{effect}, 'unchanged', 'free effect');
    is($r->{items}[0]{source}, 'none', 'free source');
    ok(!@{ $r->{gaps} }, 'no gaps');
}

{
    Azure::Cost::set_period('hour');
    my $r = Azure::Cost::quote_change(section => 'group', action => 'remove', name => 'rg');
    is($r->{hours}, 1, 'hour period');
    is($r->{added}, '0.000000', 'free delete is still zero');
    Azure::Cost::set_period('month');
}

{
    my $r = Azure::Cost::quote_change(
        section => 'disk', action => 'add', name => 'd1',
        detail => { size_gb => 32, sku => 'Standard_LRS' },
    );
    ok(!${ $r->{complete} }, 'unpriced disk is incomplete');
    is($r->{added}, '0.000000', 'gap does not count as zero in the sum');
    is($r->{gaps}[0]{section}, 'disk', 'gap section');
    is($r->{gaps}[0]{effect}, 'increase', 'create effect');
    is($r->{items}[0], undef, 'no priced item');
    is($r->{gaps}[0]{name}, 'd1', 'gap keeps the name');
}

{
    my $r = Azure::Cost::quote_change(section => 'vm-power', action => 'shutdown', name => 'vm1');
    is($r->{gaps}[0]{effect}, 'decrease', 'shutdown decreases compute');
    like($r->{gaps}[0]{reason}, qr/deallocate/, 'shutdown reason names deallocate');
    my $stop = Azure::Cost::quote_change(section => 'vm-power', action => 'stop', name => 'vm1');
    is($stop->{gaps}[0]{effect}, 'unchanged', 'stop stays allocated');
    like($stop->{gaps}[0]{reason}, qr/allocated/, 'stop reason');
}

{
    eval { Azure::Cost::set_period('week') };
    like($@, qr/hour or month/, 'bad period rejected');
    is(Azure::Cost::period(), 'month', 'period unchanged after reject');
}

{
    eval { Azure::Cost::quote_change(section => 'nope', action => 'add') };
    like($@, qr/unknown cost section/, 'unknown section is an error');
}

{
    Azure::Cost::register('disk', sub {
        my ($c) = @_;
        return (
            { meter => 'S4', quantity => 1, usd_per_hour => 1, source => 'table', note => 'test' },
            { gap => 1, reason => 'transactions not priced' },
        );
    });
    my $r = Azure::Cost::quote_change(section => 'disk', action => 'add', name => 'd');
    ok(!${ $r->{complete} }, 'partial pricer stays incomplete');
    is($r->{added}, '730.000000', 'priced sibling still sums');
    is($r->{items}[0]{usd_per_hour}, '1.000000', 'rate stored');
    is($r->{items}[0]{amount}, '730.000000', 'monthly amount');
    is($r->{gaps}[0]{reason}, 'transactions not priced', 'pricer gap');

    Azure::Cost::unregister('disk');
    Azure::Cost::register('disk', sub {
        return { meter => 'S4', quantity => 2, usd_per_hour => 1, source => 'table' };
    });
    Azure::Cost::set_period('hour');
    my $hour = Azure::Cost::quote_change(section => 'disk', action => 'add', name => 'd');
    is($hour->{added}, '2.000000', 'hourly amount is rate times quantity');
    my $gone = Azure::Cost::quote_change(section => 'disk', action => 'remove', name => 'd');
    is($gone->{added}, '-2.000000', 'delete is a negative add');
    is($gone->{items}[0]{effect}, 'decrease', 'delete effect');
    Azure::Cost::set_period('month');
    Azure::Cost::unregister('disk');
    my $back = Azure::Cost::quote_change(section => 'disk', action => 'add', name => 'd');
    ok(!${ $back->{complete} }, 'unregister restores the gap');
}

{
    my $r = Azure::Cost::quote_inventory(
        groups => [ { name => 'rg', id => '/subscriptions/s/resourceGroups/rg' } ],
        resources => [
            { name => 'nsg1', type => 'Microsoft.Network/networkSecurityGroups', id => '/nsg' },
            { name => 'disk1', type => 'Microsoft.Compute/disks', id => '/disk' },
            { name => 'other', type => 'Microsoft.Foo/bars', id => '/x' },
        ],
    );
    is($r->{kind}, 'inventory', 'inventory kind');
    is($r->{discovered}, 4, 'groups plus resources');
    ok(!${ $r->{complete} }, 'inventory incomplete while a disk is unpriced');
    is($r->{added}, '0.000000', 'free lines do not invent a disk price');
    is(scalar @{ $r->{items} }, 2, 'group and nsg priced at zero');
    is(scalar @{ $r->{gaps} }, 2, 'disk gap and unlisted gap');
    my @gap_sec = sort map { $_->{section} } @{ $r->{gaps} };
    is_deeply(\@gap_sec, ['disk', 'unlisted'], 'gap sections');
}

{
    my $r = Azure::Cost::quote_inventory(
        resources => [
            { name => 'nsg1', type => 'microsoft.network/networksecuritygroups' },
        ],
    );
    ok(${ $r->{complete} }, 'only free objects is a complete total');
    is($r->{added}, '0.000000', 'complete zero');
    is(Azure::Cost::section_for_type('Microsoft.Compute/snapshots'), 'snapshot', 'type map');
    ok(!defined Azure::Cost::section_for_type('Microsoft.Foo/bars'), 'unknown type');
}

{
    my $url = Azure::Cost::query_url('11111111-1111-1111-1111-111111111111');
    like($url, qr{/providers/Microsoft\.CostManagement/query\?api-version=2023-11-01\z}, 'query url');
    my $body = Azure::Cost::query_body();
    is($body->{type}, 'ActualCost', 'query type');
    is($body->{timeframe}, 'MonthToDate', 'query window');
    is($body->{dataset}{aggregation}{totalCost}{function}, 'Sum', 'query sum');

    my $parsed = Azure::Cost::parse_query({
        properties => {
            columns => [ { name => 'Cost' }, { name => 'Currency' } ],
            rows => [ [ 12.5, 'USD' ] ],
        },
    });
    ok($parsed->{ok}, 'parse ok');
    is($parsed->{amount}, '12.500000', 'parsed amount');
    is($parsed->{currency}, 'USD', 'parsed currency');

    my $empty = Azure::Cost::parse_query({ properties => { columns => [], rows => [] } });
    ok(!$empty->{ok}, 'empty query is not a zero');
    like($empty->{error}, qr/no rows/, 'empty reason');
}

{
    my $ours = Azure::Cost::quote_inventory(resources => []);
    my $cmp = Azure::Cost::compare($ours, { ok => 1, amount => '0.000000', currency => 'USD' });
    ok(${ $cmp->{comparable} }, 'complete zero matches a zero Azure month');
    is($cmp->{delta}, '0.000000', 'delta zero');
    is($cmp->{azure}, '0.000000', 'azure amount');

    my $gap = Azure::Cost::quote_change(section => 'public-ip', action => 'add', name => 'pip');
    my $bad = Azure::Cost::compare($gap, { ok => 1, amount => '5.000000', currency => 'USD' });
    ok(!${ $bad->{comparable} }, 'gaps are not comparable');
    is($bad->{delta}, '-5.000000', 'delta still shows known minus Azure');

    Azure::Cost::set_period('hour');
    my $hour_ours = Azure::Cost::quote_inventory(resources => []);
    my $hour = Azure::Cost::compare($hour_ours, { ok => 1, amount => '0.000000', currency => 'USD' });
    ok(!${ $hour->{comparable} }, 'hourly run-rate is not the month-to-date bill');
    Azure::Cost::set_period('month');

    my $eur = Azure::Cost::compare($ours, { ok => 1, amount => '0.000000', currency => 'EUR' });
    ok(!${ $eur->{comparable} }, 'currency mismatch');
    ok(!defined $eur->{delta}, 'no delta across currencies');

    my $down = Azure::Cost::compare($ours, { ok => 0, error => 'forbidden' });
    ok(!${ $down->{comparable} }, 'failed Azure query is not comparable');
    is($down->{theirs}{error}, 'forbidden', 'error kept');
}

{
    my $text = Azure::Cost::format_text(Azure::Cost::sections_report());
    like($text, qr/public-ip\s+no\s+missing/, 'text lists an unpriced section');
    like($text, qr/group\s+yes\s+free/, 'text lists a free section');
    like($text, qr/missing: .*public-ip/, 'text missing list');
}

{
    my $s = Azure::Cost::sections_report();
    is($s->{month_hours}, 730, 'sections report records 730');
    ok(!${ $s->{sections}[0]{billable} }, 'group is not billable');
    my ($vm) = grep { $_->{id} eq 'vm' } @{ $s->{sections} };
    ok(!${ $vm->{priced} }, 'vm not priced');
    ok(${ $vm->{billable} }, 'vm is billable');
}

done_testing();
