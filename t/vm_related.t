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
use Azure::Compute::Related;

my $vm_id  = '/subscriptions/sub/resourceGroups/rg-vm/providers/Microsoft.Compute/virtualMachines/vm1';
my $nic_id = '/subscriptions/sub/resourceGroups/rg-vm/providers/Microsoft.Network/networkInterfaces/nic1';
my $sub_id = '/subscriptions/sub/resourceGroups/rg-net/providers/Microsoft.Network/virtualNetworks/vnet1/subnets/sub1';
my $vnet_id = '/subscriptions/sub/resourceGroups/rg-net/providers/Microsoft.Network/virtualNetworks/vnet1';
my $nsg_id = '/subscriptions/sub/resourceGroups/rg-net/providers/Microsoft.Network/networkSecurityGroups/nsg1';
my $os_id  = '/subscriptions/sub/resourceGroups/rg-vm/providers/Microsoft.Compute/disks/osdisk';
my $data_id = '/subscriptions/sub/resourceGroups/rg-vm/providers/Microsoft.Compute/disks/datadisk';
my $des_id = '/subscriptions/sub/resourceGroups/rg-vm/providers/Microsoft.Compute/diskEncryptionSets/des1';
my $snap_id = '/subscriptions/sub/resourceGroups/rg-vm/providers/Microsoft.Compute/snapshots/snap1';
my $other_snap = '/subscriptions/sub/resourceGroups/rg-vm/providers/Microsoft.Compute/snapshots/other';
my $col_id = '/subscriptions/sub/resourceGroups/rg-vm/providers/Microsoft.Compute/restorePointCollections/col1';
my $rp_id  = "$col_id/restorePoints/rp0";
my $drp_id = "$rp_id/diskRestorePoints/osdisk_x";
my $other_col = '/subscriptions/sub/resourceGroups/rg-vm/providers/Microsoft.Compute/restorePointCollections/other';

my $parts = Azure::Compute::Related::id_parts($sub_id);
is($parts->{resourceGroup}, 'rg-net', 'subnet rg');
is($parts->{name}, 'sub1', 'subnet name');
is($parts->{type}, 'Microsoft.Network/virtualNetworks/subnets', 'subnet type');
is(Azure::Compute::Related::vnet_id_from_subnet($sub_id), $vnet_id, 'vnet id from subnet');

my $vm = {
    id => $vm_id,
    name => 'vm1',
    type => 'Microsoft.Compute/virtualMachines',
    location => 'eastus',
    properties => {
        networkProfile => { networkInterfaces => [ { id => $nic_id } ] },
        storageProfile => {
            osDisk => { managedDisk => { id => $os_id } },
            dataDisks => [ {
                lun => 0, name => 'datadisk',
                managedDisk => { id => $data_id },
            } ],
        },
    },
};
my $nic = {
    id => $nic_id,
    name => 'nic1',
    type => 'Microsoft.Network/networkInterfaces',
    location => 'eastus',
    properties => {
        ipConfigurations => [ {
            name => 'ip1',
            properties => { subnet => { id => $sub_id } },
        } ],
    },
};
my $subnet = {
    id => $sub_id,
    name => 'sub1',
    type => 'Microsoft.Network/virtualNetworks/subnets',
    properties => { networkSecurityGroup => { id => $nsg_id } },
};
my $os = {
    id => $os_id,
    name => 'osdisk',
    type => 'Microsoft.Compute/disks',
    location => 'eastus',
    properties => { encryption => { diskEncryptionSetId => $des_id } },
};
my $data = {
    id => $data_id,
    name => 'datadisk',
    type => 'Microsoft.Compute/disks',
    location => 'eastus',
};
my $snap = {
    id => $snap_id,
    name => 'snap1',
    type => 'Microsoft.Compute/snapshots',
    location => 'eastus',
    properties => { creationData => { sourceResourceId => $os_id } },
};
my $snap_other = {
    id => $other_snap,
    name => 'other',
    type => 'Microsoft.Compute/snapshots',
    location => 'eastus',
    properties => { creationData => { sourceResourceId => '/subscriptions/sub/resourceGroups/rg-vm/providers/Microsoft.Compute/disks/nope' } },
};
my $col = {
    id => $col_id,
    name => 'col1',
    type => 'Microsoft.Compute/restorePointCollections',
    location => 'eastus',
    properties => {
        source => { id => $vm_id },
        restorePoints => [ {
            id => $rp_id,
            name => 'rp0',
            type => 'Microsoft.Compute/restorePointCollections/restorePoints',
            location => 'eastus',
            properties => {
                sourceMetadata => {
                    storageProfile => {
                        osDisk => { diskRestorePoint => { id => $drp_id } },
                    },
                },
            },
        } ],
    },
};
my $col_other = {
    id => $other_col,
    name => 'other',
    type => 'Microsoft.Compute/restorePointCollections',
    location => 'eastus',
    properties => { source => { id => $vm_id . '-else' } },
};

my $rows = Azure::Compute::Related::rows(
    vm => $vm,
    nics => [$nic],
    subnets => [$subnet],
    disks => [$os, $data],
    snapshots => [$snap_other, $snap],
    collections => [$col_other, $col],
);
my @roles = map { $_->{role} } @$rows;
is_deeply(\@roles, [qw(
    vm nic subnet vnet subnet-nsg os-disk data-disk disk-encryption-set
    snapshot restore-point-collection restore-point disk-restore-point
)], 'roles follow the vm, then copies of its disks');

my %by = map { $_->{role} => $_ } @$rows;
is($by{vnet}{name}, 'vnet1', 'vnet name');
is($by{vnet}{resourceGroup}, 'rg-net', 'vnet rg is the subnet rg');
is($by{'subnet-nsg'}{name}, 'nsg1', 'subnet nsg');
is($by{snapshot}{name}, 'snap1', 'snapshot of the os disk');
is(scalar(grep { $_->{name} eq 'other' } @$rows), 0, 'unrelated snapshot and collection stay out');
is(scalar(grep { $_->{role} eq 'public-ip' } @$rows), 0, 'no public ip on the nic');

my $nic_nsg = {
    %$nic,
    properties => {
        networkSecurityGroup => { id => $nsg_id },
        ipConfigurations => $nic->{properties}{ipConfigurations},
    },
};
my $once = Azure::Compute::Related::rows(
    vm => $vm, nics => [$nic_nsg], subnets => [$subnet],
);
my @nsg = grep { $_->{id} eq $nsg_id } @$once;
is(scalar @nsg, 1, 'one row when nic and subnet share an nsg');
is($nsg[0]{role}, 'nic-nsg', 'nic link is recorded first');

my $inherited = Azure::Compute::Related::inherit_location([
    { role => 'vnet', id => $vnet_id, location => 'eastus', name => 'vnet1' },
    { role => 'subnet', id => $sub_id, location => '', name => 'sub1' },
    { role => 'disk-restore-point', id => $drp_id, location => '', name => 'osdisk_x' },
    { role => 'restore-point', id => $rp_id, location => 'eastus', name => 'rp0' },
]);
is($inherited->[1]{location}, 'eastus', 'subnet takes the vnet location');
is($inherited->[2]{location}, 'eastus', 'disk restore point takes the point location');

my $cased = Azure::Compute::Related::prefer_rg_case([
    { resourceGroup => 'AZCLI-MIN', name => 'snap1' },
    { resourceGroup => 'meddevrg01', name => 'vnet1' },
], 'azcli-min');
is($cased->[0]{resourceGroup}, 'azcli-min', 'requested rg spelling wins');
is($cased->[1]{resourceGroup}, 'meddevrg01', 'other groups keep their spelling');

my $text = Azure::Compute::Related::format_text($rows);
like($text, qr/\bvm1\b/, 'text names the vm');
like($text, qr/\bROLE\b/, 'text header');

done_testing;
