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
use Azure::Inventory::Machine;

my $sub = '00000000-0000-0000-0000-000000000002';
my $vm_a = "/subscriptions/$sub/resourceGroups/rg-a/providers/Microsoft.Compute/virtualMachines/db1";
my $vm_b = "/subscriptions/$sub/resourceGroups/rg-b/providers/Microsoft.Compute/virtualMachines/web1";

my $vms = [
    {
        name => 'db1', id => $vm_a, location => 'eastus2',
        properties => {
            storageProfile => {
                osDisk => { osType => 'Linux' },
                imageReference => {
                    publisher => 'Debian', offer => 'debian-12', sku => '12-gen2', version => 'latest',
                },
            },
        },
    },
    {
        name => 'web1', id => $vm_b, location => 'westus',
        properties => {
            storageProfile => {
                osDisk => { osType => 'Windows' },
                imageReference => { id => "$vm_b/images/custom" },
            },
        },
    },
];

my $status = [
    { id => $vm_a, properties => { instanceView => { osName => 'ubuntu', osVersion => '22.04' } } },
    { id => $vm_b, properties => { instanceView => { osName => 'Windows Server 2022' } } },
];

my $os = Azure::Inventory::Machine::oslevel_report($sub, $vms, $status);
is($os->{count}, 2, 'oslevel lists every vm');
is($os->{vms}[0]{vm}, 'db1', 'oslevel sorts by location');
is($os->{vms}[0]{osType}, 'Linux', 'os type comes from the os disk');
is($os->{vms}[0]{osName}, 'ubuntu', 'guest os name');
is($os->{vms}[0]{osVersion}, '22.04', 'guest os version');
is($os->{vms}[0]{image}, 'Debian:debian-12:12-gen2:latest', 'marketplace image');
is($os->{vms}[1]{osVersion}, '', 'missing guest version stays empty');
is($os->{vms}[1]{image}, 'custom', 'custom image uses its name');
is($os->{vms}[1]{imageId}, "$vm_b/images/custom", 'custom image keeps its id');

my $one = Azure::Inventory::Machine::oslevel_report($sub, $vms, $status, name => 'web1');
is($one->{count}, 1, 'oslevel name filter');
is($one->{vms}[0]{resourceGroup}, 'rg-b', 'name filter keeps that vm');
my $region = Azure::Inventory::Machine::oslevel_report($sub, $vms, $status, location => 'East US 2');
is($region->{count}, 1, 'oslevel location ignores spaces and case');
is($region->{vms}[0]{vm}, 'db1', 'eastus2 vm');

my $sw_id = "$vm_a/providers/Microsoft.Security/softwareInventories/bash_5.2";
my $other = "$vm_b/providers/Microsoft.Security/softwareInventories/iis_10";
my $arc = "/subscriptions/$sub/resourceGroups/rg-a/providers/Microsoft.HybridCompute/machines/arc1/providers/Microsoft.Security/softwareInventories/x";
my $items = [
    {
        id => $sw_id, name => 'bash_5.2',
        properties => {
            softwareName => 'bash', version => '5.2', vendor => 'gnu', osPlatform => 'Linux',
        },
    },
    {
        id => $other,
        properties => { softwareName => 'IIS', version => '10', vendor => 'microsoft', osPlatform => 'Windows' },
    },
    { id => $arc, properties => { softwareName => 'skip', version => '1' } },
];
my $soft = Azure::Inventory::Machine::software_report($sub, $items, $vms);
is($soft->{count}, 2, 'software skips a non-vm id');
is($soft->{software}[0]{vm}, 'db1', 'software sorts onto its vm');
is($soft->{software}[0]{location}, 'eastus2', 'software takes the vm location');
is($soft->{software}[0]{software}, 'bash', 'software name');
is($soft->{software}[0]{version}, '5.2', 'software version');
is($soft->{software}[1]{osPlatform}, 'Windows', 'software platform');

my $named = Azure::Inventory::Machine::software_report($sub, $items, $vms, name => 'db1', rg => 'rg-a');
is($named->{count}, 1, 'software vm and group filter');
is($named->{software}[0]{software}, 'bash', 'filter matches the vm, not the package');
my $west = Azure::Inventory::Machine::software_report($sub, $items, $vms, location => 'westus');
is($west->{count}, 1, 'software location filter');
is($west->{software}[0]{vm}, 'web1', 'westus package');

my $text = Azure::Inventory::Machine::format_oslevel_text($one);
like($text, qr/^oslevel  1\n/, 'oslevel text count');
like($text, qr/\bweb1\b/, 'oslevel text names the vm');
like($text, qr/\s-\s/, 'missing version prints a dash');
my $stext = Azure::Inventory::Machine::format_software_text($named);
like($stext, qr/^software  1\n/, 'software text count');
like($stext, qr/\bbash\b/, 'software text names the package');

is(
    Azure::Inventory::Machine::software_url($sub),
    "https://management.azure.com/subscriptions/$sub/providers/Microsoft.Security/softwareInventories?api-version=2021-05-01-preview",
    'software list is the subscription inventory',
);
like(
    Azure::Inventory::Machine::software_url($sub, rg => 'rg-a', name => 'db1'),
    qr{/virtualMachines/db1/providers/Microsoft\.Security/softwareInventories\?},
    'a named vm reads that vm inventory',
);

my $bin = "$FindBin::Bin/../bin/azcli";
sub run_cli {
    my (@args) = @_;
    my $cmd = join(' ', map { quotemeta($_) } $bin, @args);
    my $out = `$cmd 2>&1`;
    my $rc = $? >> 8;
    return ($rc, $out);
}
{
    my ($rc, $out) = run_cli('inventory', 'software', '--format', 'xml', '--sub', $sub);
    isnt($rc, 0, 'bad software format fails');
    like($out, qr/invalid --format/, 'software format names text and json');
    unlike($out, qr/softwareInventories/, 'bad format does not call Azure');
}
{
    my ($rc, $out) = run_cli('inventory', 'oslevel', '--format', 'xml', '--sub', $sub);
    isnt($rc, 0, 'bad oslevel format fails');
    like($out, qr/invalid --format/, 'oslevel format names text and json');
    unlike($out, qr/instanceView/, 'bad oslevel format does not call Azure');
}

done_testing();
