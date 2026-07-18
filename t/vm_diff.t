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
use Azure::Diff::VM;
use Azure::Compute::VM;
use Azure::Network::NIC;

sub nic {
    my (%p) = @_;
    my $name = $p{name} // 'nic1';
    return {
        name     => $name,
        location => $p{location} // 'eastus',
        id => "/subscriptions/x/resourceGroups/rg/providers/Microsoft.Network/networkInterfaces/$name",
        properties => {
            primary                      => $p{primary} // 1,
            macAddress                   => $p{mac} // '00-0D-3A-11-22-33',
            enableIPForwarding           => $p{fwd} // 0,
            enableAcceleratedNetworking  => $p{accel} // 0,
            networkSecurityGroup => $p{nsg}
                ? { id => "/subscriptions/x/resourceGroups/rg/providers/Microsoft.Network/networkSecurityGroups/$p{nsg}" }
                : undef,
            ipConfigurations => [
                {
                    name => 'ipconfig1',
                    properties => {
                        primary                    => 1,
                        privateIPAddress           => $p{ip} // '10.0.0.4',
                        privateIPAllocationMethod  => $p{alloc} // 'Static',
                        privateIPAddressVersion    => 'IPv4',
                        subnet => {
                            id => "/subscriptions/x/resourceGroups/rg/providers/Microsoft.Network/virtualNetworks/vnet/subnets/"
                              . ($p{subnet} // 'app'),
                        },
                        ( $p{pip}
                            ? ( publicIPAddress => {
                                id => "/subscriptions/x/resourceGroups/rg/providers/Microsoft.Network/publicIPAddresses/$p{pip}"
                              } )
                            : () ),
                    },
                },
            ],
        },
    };
}

sub vm {
    my (%p) = @_;
    my $name = $p{name} // 'vm1';
    my @nics = @{ $p{nics} // [ nic(name => "$name-nic") ] };
    my @nic_refs = map {
        +{
            id => $_->{id},
            properties => { primary => $_->{properties}{primary} },
        }
    } @nics;
    return {
        name     => $name,
        location => $p{location} // 'eastus',
        id => "/subscriptions/x/resourceGroups/rg/providers/Microsoft.Compute/virtualMachines/$name",
        zones    => $p{zones} // [],
        properties => {
            hardwareProfile => { vmSize => $p{size} // 'Standard_D2s_v3' },
            storageProfile  => {
                osDisk => {
                    name         => "$name-os",
                    osType       => $p{os} // 'Linux',
                    caching      => 'ReadWrite',
                    createOption => 'FromImage',
                    diskSizeGB   => $p{os_gb} // 30,
                    managedDisk  => { storageAccountType => $p{os_sku} // 'Premium_LRS' },
                },
                dataDisks => $p{data} // [],
                imageReference => $p{image} // {
                    publisher => 'canonical',
                    offer     => '0001-com-ubuntu-server-jammy',
                    sku       => '22_04-lts',
                    version   => 'latest',
                },
            },
            networkProfile => { networkInterfaces => \@nic_refs },
            licenseType    => $p{license} // '',
            priority       => $p{priority} // '',
            evictionPolicy => $p{eviction} // '',
        },
        _nics => \@nics,
    };
}

# --- NIC helpers ---
{
    is(Azure::Network::NIC::basename_from_id(
        '/subscriptions/x/resourceGroups/rg/providers/Microsoft.Network/networkInterfaces/foo'),
        'foo', 'basename_from_id');
    is(Azure::Network::NIC::resource_group_from_id(
        '/subscriptions/x/resourceGroups/MyRG/providers/Microsoft.Network/networkInterfaces/foo'),
        'MyRG', 'resource_group_from_id');
    my $idx = Azure::Network::NIC::index_by_id([
        nic(name => 'a'),
        nic(name => 'b'),
    ]);
    ok(exists $idx->{lc nic(name => 'a')->{id}}, 'index_by_id lowercases');
}

# --- enrich ---
{
    my $n = nic(name => 'n1', mac => '00-11-22-33-44-55');
    my $v = vm(name => 'v1', nics => [$n]);
    delete $v->{_nics};
    my $idx = Azure::Network::NIC::index_by_id([$n]);
    Azure::Compute::VM::enrich_with_nics($v, $idx);
    is(scalar @{ $v->{_nics} }, 1, 'enrich attaches one nic');
    is($v->{_nics}[0]{properties}{macAddress}, '00-11-22-33-44-55', 'enrich has mac');
}

# --- normalize / equal ---
{
    my $L = vm(name => 'app01', location => 'eastus',
        nics => [ nic(name => 'app01-nic', mac => '00-0D-3A-AA-BB-CC', ip => '10.1.0.4') ]);
    my $R = vm(name => 'app01', location => 'westus',
        nics => [ nic(name => 'app01-nic', mac => '00-0D-3A-AA-BB-CC', ip => '10.1.0.4') ]);
    my $cmp = Azure::Diff::VM::compare_vms($L, $R);
    ok($cmp->{equal}, 'equal VMs incl same mac/ip');
}

# --- mac differs ---
{
    my $L = vm(name => 'app01', location => 'eastus',
        nics => [ nic(name => 'n', mac => '00-0D-3A-11-11-11', ip => '10.1.0.4') ]);
    my $R = vm(name => 'app01', location => 'westus',
        nics => [ nic(name => 'n', mac => '00-0D-3A-22-22-22', ip => '10.1.0.4') ]);
    my $cmp = Azure::Diff::VM::compare_vms($L, $R);
    ok(!$cmp->{equal}, 'mac difference → unequal');
    ok(exists $cmp->{nics}{nics_diff}[0]{field_diff}{macAddress}, 'mac in field_diff');
    like(join("\n", @{ $cmp->{diff_lines} }), qr/macAddress/, 'mac in text lines');
}

# --- ignore_mac ---
{
    my $L = vm(name => 'app01', location => 'eastus',
        nics => [ nic(name => 'n', mac => '00-0D-3A-11-11-11', ip => '10.1.0.4') ]);
    my $R = vm(name => 'app01', location => 'westus',
        nics => [ nic(name => 'n', mac => '00-0D-3A-22-22-22', ip => '10.1.0.4') ]);
    my $cmp = Azure::Diff::VM::compare_vms($L, $R, ignore_mac => 1);
    ok($cmp->{equal}, 'ignore_mac makes mac-only diff equal');
}

# --- private IP differs; ignore_private_ip ---
{
    my $L = vm(name => 'app01',
        nics => [ nic(name => 'n', mac => '00-0D-3A-11-11-11', ip => '10.1.0.4') ]);
    my $R = vm(name => 'app01',
        nics => [ nic(name => 'n', mac => '00-0D-3A-11-11-11', ip => '10.2.0.4') ]);
    my $cmp = Azure::Diff::VM::compare_vms($L, $R);
    ok(!$cmp->{equal}, 'private IP difference → unequal');
    my $cmp2 = Azure::Diff::VM::compare_vms($L, $R, ignore_private_ip => 1);
    ok($cmp2->{equal}, 'ignore_private_ip hides IP-only diff');
}

# --- size differs ---
{
    my $L = vm(name => 'app01', size => 'Standard_D2s_v3',
        nics => [ nic(name => 'n', mac => '00-0D-3A-11-11-11') ]);
    my $R = vm(name => 'app01', size => 'Standard_D4s_v3',
        nics => [ nic(name => 'n', mac => '00-0D-3A-11-11-11') ]);
    my $cmp = Azure::Diff::VM::compare_vms($L, $R);
    ok(!$cmp->{equal}, 'size difference → unequal');
    ok(exists $cmp->{field_diff}{vmSize}, 'vmSize in field_diff');
}

# --- mac format canon (colon vs dash) ---
{
    my $L = vm(name => 'app01',
        nics => [ nic(name => 'n', mac => '00-0D-3A-11-22-33', ip => '10.0.0.4') ]);
    my $R = vm(name => 'app01',
        nics => [ nic(name => 'n', mac => '00:0d:3a:11:22:33', ip => '10.0.0.4') ]);
    my $cmp = Azure::Diff::VM::compare_vms($L, $R);
    ok($cmp->{equal}, 'mac dash/colon/case treated equal via canon');
}

# --- region pair + prefixes ---
{
    my $left = [
        vm(name => 'rega.app01', location => 'eastus',
            nics => [ nic(name => 'rega.app01-nic', mac => '00-0D-3A-11-11-11', ip => '10.1.0.4') ]),
        vm(name => 'rega.only', location => 'eastus',
            nics => [ nic(name => 'only-nic', mac => '00-0D-3A-00-00-01') ]),
    ];
    my $right = [
        vm(name => 'regb.app01', location => 'westus',
            nics => [ nic(name => 'regb.app01-nic', mac => '00-0D-3A-22-22-22', ip => '10.2.0.4') ]),
        vm(name => 'regb.extra', location => 'westus',
            nics => [ nic(name => 'extra-nic', mac => '00-0D-3A-00-00-02') ]),
    ];
    my $res = Azure::Diff::VM::compare_regions($left, $right,
        left_prefix  => 'rega.',
        right_prefix => 'regb.',
    );
    is($res->{summary}{paired}, 1, 'one paired VM');
    is_deeply($res->{only_left_vms},  ['rega.only'], 'only left');
    is_deeply($res->{only_right_vms}, ['regb.extra'], 'only right');
    ok(!$res->{comparisons}[0]{equal}, 'paired app01 unequal (mac+ip)');
    is($res->{comparisons}[0]{pair_key}, 'app01', 'pair key stripped prefix');
}

# --- name map ---
{
    my $left  = [ vm(name => 'PRIMARY-vm', location => 'eastus',
        nics => [ nic(name => 'p-nic', mac => '00-0D-3A-11-11-11') ]) ];
    my $right = [ vm(name => 'DR-vm', location => 'westus',
        nics => [ nic(name => 'd-nic', mac => '00-0D-3A-11-11-11') ]) ];
    my $res = Azure::Diff::VM::compare_regions($left, $right,
        name_map => { 'PRIMARY-vm' => 'DR-vm' },
        ignore_mac => 0,
    );
    # same mac in fixture so equal if only names differ
    is($res->{summary}{paired}, 1, 'map pairs PRIMARY↔DR');
    ok($res->{comparisons}[0]{equal}, 'mapped pair equal when bodies match');
}

# --- text report ---
{
    my $L = vm(name => 'a', location => 'eastus', size => 'Standard_D2s_v3',
        nics => [ nic(name => 'n', mac => '00-0D-3A-11-11-11') ]);
    my $R = vm(name => 'a', location => 'westus', size => 'Standard_D4s_v3',
        nics => [ nic(name => 'n', mac => '00-0D-3A-22-22-22') ]);
    my $res = Azure::Diff::VM::compare_regions([$L], [$R]);
    $res->{subscriptionId} = 'sub-x';
    $res->{left_location} = 'eastus';
    $res->{right_location} = 'westus';
    my $text = Azure::Diff::VM::format_text_report($res);
    like($text, qr/VM region compare/, 'text header');
    like($text, qr/DIFF/, 'shows DIFF');
    like($text, qr/vmSize/, 'mentions vmSize');
    like($text, qr/mac/i, 'mentions mac');
}

# --- negatives ---
{
    eval { Azure::Diff::VM::compare_vms(undef, {}) };
    like($@, qr/left vm required/, 'compare_vms dies on undef left');
    eval { Azure::Diff::VM::compare_vms({}, undef) };
    like($@, qr/right vm required/, 'compare_vms dies on undef right');
    ok(!defined Azure::Diff::VM::normalize_vm(undef), 'normalize undef');
    ok(!defined Azure::Diff::VM::normalize_vm('x'), 'normalize non-hash');
    eval { Azure::Compute::VM::list_subscription('tok', undef) };
    like($@, qr/subscription required/, 'VM list requires sub');
    eval { Azure::Network::NIC::list_subscription('tok', undef) };
    like($@, qr/subscription required/, 'NIC list requires sub');
}

# --- filter location ---
{
    my $list = [
        { name => 'a', location => 'centralus' },
        { name => 'b', location => 'Central US' },
        { name => 'c', location => 'eastus2' },
    ];
    is_deeply(
        [ map { $_->{name} } @{ Azure::Compute::VM::filter_location($list, 'centralus') } ],
        ['a', 'b'],
        'VM filter_location normalizes case/space',
    );
}

done_testing();
