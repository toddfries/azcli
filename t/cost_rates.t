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
use Azure::Cost::Rates;
use Azure::Cost::Retail;
use URI::Escape qw(uri_unescape);

Azure::Cost::set_period('month');
Azure::Cost::Rates::install();

is_deeply(
    [Azure::Cost::missing_ids()],
    [qw(restore-point disk-transfer storage-account blob asr rest)],
    'sections that still have no rate',
);

{
    my $spec = Azure::Cost::Rates::disk_spec('Standard_LRS', 32);
    is($spec->{meter}, 'S4 LRS Disk', '32 GiB HDD is S4');
    is($spec->{product}, 'Standard HDD Managed Disks', 'HDD product');
    is(Azure::Cost::Rates::disk_spec('Standard_LRS', 40)->{meter}, 'S6 LRS Disk', '40 GiB rounds up');
    is(Azure::Cost::Rates::disk_spec('Premium_LRS', 128)->{meter}, 'P10 LRS Disk', '128 GiB premium is P10');
    is(Azure::Cost::Rates::disk_spec('StandardSSD_ZRS', 64)->{meter}, 'E6 ZRS Disk', 'SSD ZRS tier');
    ok(Azure::Cost::Rates::disk_spec('UltraSSD_LRS', 128)->{gap}, 'Ultra stays a gap');
    ok(Azure::Cost::Rates::disk_spec('Premium_LRS', 3)->{gap}, 'below P1 stays a gap');
    is(Azure::Cost::Rates::public_ip_meter('Standard', '')->{meter}, 'Standard IPv4 Static Public IP', 'Standard meter');
    ok(Azure::Cost::Rates::public_ip_meter('', '')->{gap}, 'missing public IP sku stays a gap');
}

sub retail_doc {
    my ($url) = @_;
    $url = uri_unescape($url);
    if ($url =~ /Standard IPv4 Static Public IP/) {
        return { Items => [ {
            productName => 'IP Addresses', meterName => 'Standard IPv4 Static Public IP',
            unitOfMeasure => '1 Hour', retailPrice => 0.005, currencyCode => 'USD',
            armRegionName => 'eastus2',
        } ] };
    }
    if ($url =~ /Standard_B1s/) {
        return { Items => [
            { productName => 'Virtual Machines BS Series Windows', meterName => 'B1s',
              unitOfMeasure => '1 Hour', retailPrice => 0.014, currencyCode => 'USD' },
            { productName => 'Virtual Machines BS Series', meterName => 'B1s',
              unitOfMeasure => '1 Hour', retailPrice => 0.0104, currencyCode => 'USD',
              armRegionName => 'eastus' },
        ] };
    }
    if ($url =~ /S4 LRS Disk/) {
        return { Items => [ {
            productName => 'Standard HDD Managed Disks', meterName => 'S4 LRS Disk',
            unitOfMeasure => '1/Month', retailPrice => 730, currencyCode => 'USD',
        } ] };
    }
    if ($url =~ /LRS Snapshots/) {
        return { Items => [ {
            productName => 'Standard HDD Managed Disks', meterName => 'LRS Snapshots',
            unitOfMeasure => '1 GB/Month', retailPrice => 0.05, currencyCode => 'USD',
        } ] };
    }
    if ($url =~ /Standard Gateway/ && $url =~ /Global/) {
        return { Items => [ {
            productName => 'NAT Gateway', meterName => 'Standard Gateway',
            unitOfMeasure => '1 Hour', retailPrice => 0.045, currencyCode => 'USD',
            armRegionName => 'Global',
        } ] };
    }
    if ($url =~ /Standard Gateway/) {
        return { Items => [] };
    }
    die "unexpected retail url $url";
}

{
    my $calls = 0;
    local $Azure::Cost::Retail::FETCH = sub { $calls++; die "retail called\n" };
    my $r = Azure::Cost::quote_change(
        section => 'disk', action => 'add', name => 'd',
        detail => { location => 'eastus' },
    );
    ok(!${ $r->{complete} }, 'disk without a size is incomplete');
    like($r->{gaps}[0]{reason}, qr/size/, 'disk gap names the missing size');
    is($calls, 0, 'missing size does not call retail');
    my $vm = Azure::Cost::quote_inventory(resources => [
        { name => 'vm1', type => 'Microsoft.Compute/virtualMachines', location => 'eastus' },
    ]);
    like($vm->{gaps}[0]{reason}, qr/vm size/, 'resource list without a vm size stays a gap');
    is($calls, 0, 'missing vm size does not call retail');
    my $off = Azure::Cost::quote_change(
        section => 'vm', action => 'keep', name => 'vm1',
        detail => { location => 'eastus', size => 'Standard_B1s', power => 'deallocated' },
    );
    ok(${ $off->{complete} }, 'deallocated compute is a known zero');
    is($off->{added}, '0.000000', 'deallocated compute adds nothing');
    is($calls, 0, 'deallocated compute does not call retail');
}

{
    local $Azure::Cost::Retail::FETCH = \&retail_doc;
    my $ip = Azure::Cost::quote_change(
        section => 'public-ip', action => 'add', name => 'pip',
        detail => { location => 'eastus2' },
    );
    ok(${ $ip->{complete} }, 'Standard public IP create is priced');
    is($ip->{items}[0]{meter}, 'Standard IPv4 Static Public IP', 'public IP meter');
    is($ip->{added}, '3.650000', 'public IP month is the hourly rate times 730');
    is($ip->{items}[0]{source}, 'https://prices.azure.com/api/retail/prices', 'retail source');

    my $disk = Azure::Cost::quote_change(
        section => 'disk', action => 'add', name => 'd',
        detail => { location => 'eastus', size_gb => 32 },
    );
    ok(${ $disk->{complete} }, 'S4 disk create is priced');
    is($disk->{items}[0]{meter}, 'S4 LRS Disk', 'disk meter');
    is($disk->{added}, '730.000000', 'monthly disk price is the retail month price');
    is($disk->{items}[0]{usd_per_hour}, '1.000000', 'month price divided by 730');

    my $vm = Azure::Cost::quote_change(
        section => 'vm', action => 'add', name => 'vm1',
        detail => { location => 'eastus' },
    );
    ok(${ $vm->{complete} }, 'default Linux size is priced');
    is($vm->{items}[0]{meter}, 'B1s', 'Linux meter, not Windows');
    is($vm->{added}, '7.592000', 'B1s month');
    like($vm->{items}[0]{note}, qr/no power state/, 'allocated assumption is stated');

    my $stop = Azure::Cost::quote_change(
        section => 'vm-power', action => 'stop', name => 'vm1',
        detail => { location => 'eastus', size => 'Standard_B1s' },
    );
    is($stop->{items}[0]{effect}, 'unchanged', 'stop stays allocated');
    is($stop->{added}, '0.000000', 'stop does not change the bill');
    is($stop->{items}[0]{usd_per_hour}, '0.010400', 'stop still records the size rate');
    my $down = Azure::Cost::quote_change(
        section => 'vm-power', action => 'shutdown', name => 'vm1',
        detail => { location => 'eastus', size => 'Standard_B1s' },
    );
    is($down->{items}[0]{effect}, 'decrease', 'shutdown decreases compute');
    is($down->{added}, '-7.592000', 'shutdown removes the monthly compute');
    my $restart = Azure::Cost::quote_change(
        section => 'vm-power', action => 'restart', name => 'vm1',
        detail => { location => 'eastus', size => 'Standard_B1s' },
    );
    ok(!${ $restart->{complete} }, 'restart stays unknown');
    like($restart->{gaps}[0]{reason}, qr/power state/, 'restart reason');

    my $snap = Azure::Cost::quote_change(
        section => 'snapshot', action => 'add', name => 's',
        detail => { location => 'eastus' },
    );
    ok(!${ $snap->{complete} }, 'snapshot without used GiB is a gap');
    like($snap->{gaps}[0]{reason}, qr/used GiB/, 'snapshot gap names used GiB');
    my $used = Azure::Cost::quote_change(
        section => 'snapshot', action => 'add', name => 's',
        detail => { location => 'eastus', sku => 'Standard_LRS', used_gib => 2 },
    );
    ok(${ $used->{complete} }, 'snapshot with used GiB is priced');
    is($used->{items}[0]{quantity}, 2, 'snapshot quantity is used GiB');
    is($used->{added}, '0.100000', '2 GiB at 0.05 per GiB-month');

    my $nat = Azure::Cost::quote_change(
        section => 'nat', action => 'keep', name => 'nat1',
        detail => { location => 'eastus2' },
    );
    ok(!${ $nat->{complete} }, 'NAT data processed stays a gap');
    is($nat->{items}[0]{meter}, 'Standard Gateway', 'NAT hourly meter');
    like($nat->{items}[0]{note}, qr/Global/, 'NAT falls back to the Global meter');
    is($nat->{added}, '32.850000', 'NAT hourly rate still sums');
    like($nat->{gaps}[0]{reason}, qr/data processed/, 'NAT gap names data');
}

{
    local $Azure::Cost::Retail::FETCH = sub {
        return { Items => [
            { meterName => 'B1s', productName => 'Virtual Machines BS Series',
              unitOfMeasure => '1 Hour', retailPrice => 0.01, currencyCode => 'USD' },
            { meterName => 'B1s', productName => 'Virtual Machines BS Series',
              unitOfMeasure => '1 Hour', retailPrice => 0.02, currencyCode => 'USD' },
        ] };
    };
    my $r = Azure::Cost::quote_change(
        section => 'vm', action => 'keep', name => 'vm1',
        detail => { location => 'eastus', size => 'Standard_B1s', power => 'running' },
    );
    ok(!${ $r->{complete} }, 'two retail prices stay a gap');
    like($r->{gaps}[0]{reason}, qr/2 meters/, 'disagreement is not averaged');
}

{
    local $Azure::Cost::Retail::FETCH = sub { die "prices down\n" };
    my $r = Azure::Cost::quote_change(
        section => 'public-ip', action => 'keep', name => 'pip',
        resource => {
            location => 'eastus2',
            sku => { name => 'Standard' },
        },
    );
    ok(!${ $r->{complete} }, 'retail failure is a gap');
    like($r->{gaps}[0]{reason}, qr/retail price lookup failed/, 'failure reason');
    is($r->{added}, '0.000000', 'a failed lookup is not zero');
}

done_testing();
