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
use Azure::Inventory::Https;

ok(Azure::Inventory::Https::port_includes('443', 443), 'exact port');
ok(!Azure::Inventory::Https::port_includes('442', 443), 'other port');
ok(Azure::Inventory::Https::port_includes('400-443', 443), 'range end');
ok(Azure::Inventory::Https::port_includes('1-1024', 443), 'range middle');
ok(!Azure::Inventory::Https::port_includes('444-500', 443), 'range past');
ok(Azure::Inventory::Https::port_includes('*', 443), 'star');
ok(Azure::Inventory::Https::port_includes('0-65535', 443), 'all ports');
ok(!Azure::Inventory::Https::port_includes('', 443), 'empty spec');

my $acct = '/subscriptions/sub/resourceGroups/rg1/providers/Microsoft.Storage/storageAccounts/acct1';
my $pe_id = '/subscriptions/sub/resourceGroups/rg1/providers/Microsoft.Network/privateEndpoints/peblob';
my $vault_pe = '/subscriptions/sub/resourceGroups/rg1/providers/Microsoft.Network/privateEndpoints/pevault';
my $vnet_id = '/subscriptions/sub/resourceGroups/rgnet/providers/Microsoft.Network/virtualNetworks/vnet1';
my $sub_id = "$vnet_id/subnets/sub1";
my $nsg_nic = '/subscriptions/sub/resourceGroups/rg1/providers/Microsoft.Network/networkSecurityGroups/nsg-nic';
my $nsg_sub = '/subscriptions/sub/resourceGroups/rgnet/providers/Microsoft.Network/networkSecurityGroups/nsg-sub';
my $nsg_idle = '/subscriptions/sub/resourceGroups/rg1/providers/Microsoft.Network/networkSecurityGroups/nsg-idle';
my $nic_id = '/subscriptions/sub/resourceGroups/rg1/providers/Microsoft.Network/networkInterfaces/nic1';
my $vm_id = '/subscriptions/sub/resourceGroups/rg1/providers/Microsoft.Compute/virtualMachines/vm1';
my $gw_id = '/subscriptions/sub/resourceGroups/rg1/providers/Microsoft.Network/applicationGateways/gw1';
my $pip_id = '/subscriptions/sub/resourceGroups/rg1/providers/Microsoft.Network/publicIPAddresses/pip1';
my $fe_ip = "$gw_id/frontendIPConfigurations/public";
my $fe_port = "$gw_id/frontendPorts/port443";

sub rule {
    my (%o) = @_;
    my $props = {
        protocol => $o{protocol} // 'Tcp',
        sourcePortRange => '*',
        sourceAddressPrefix => $o{source} // '*',
        destinationAddressPrefix => $o{dest} // '*',
        access => $o{access} // 'Allow',
        priority => $o{priority} // 100,
        direction => $o{direction} // 'Inbound',
    };
    if ($o{ports}) {
        $props->{destinationPortRanges} = $o{ports};
    } else {
        $props->{destinationPortRange} = $o{port} // '443';
    }
    return { name => $o{name}, properties => $props };
}

my $report = Azure::Inventory::Https::rows(
    accounts => [ {
        id => $acct,
        name => 'acct1',
        properties => {
            minimumTlsVersion => 'TLS1_2',
            primaryEndpoints => {
                blob => 'https://acct1.blob.core.windows.net/',
                queue => 'https://acct1.queue.core.windows.net/',
                file => 'http://acct1.file.core.windows.net/',
            },
            secondaryEndpoints => {
                blob => 'https://acct1-secondary.blob.core.windows.net/',
            },
            customDomain => { name => 'blobs.example.test' },
        },
    } ],
    private_endpoints => [
        {
            id => $pe_id,
            name => 'peblob',
            properties => {
                subnet => { id => $sub_id },
                privateLinkServiceConnections => [ {
                    properties => {
                        privateLinkServiceId => $acct,
                        groupIds => ['blob'],
                    },
                } ],
                ipConfigurations => [ {
                    properties => { groupId => 'blob', privateIPAddress => '10.1.2.4' },
                } ],
                customDnsConfigs => [ {
                    fqdn => 'acct1.privatelink.blob.core.windows.net',
                    ipAddresses => ['10.1.2.4'],
                } ],
            },
        },
        {
            id => $vault_pe,
            name => 'pevault',
            properties => {
                subnet => { id => $sub_id },
                privateLinkServiceConnections => [ {
                    properties => {
                        privateLinkServiceId => '/subscriptions/sub/resourceGroups/rg1/providers/Microsoft.KeyVault/vaults/vault1',
                        groupIds => ['vault'],
                    },
                } ],
                customDnsConfigs => [ {
                    fqdn => 'vault1.privatelink.vaultcore.azure.net',
                    ipAddresses => ['10.1.2.9'],
                } ],
            },
        },
    ],
    vnets => [ {
        id => $vnet_id,
        name => 'vnet1',
        properties => {
            subnets => [ {
                id => $sub_id,
                name => 'sub1',
                properties => {
                    networkSecurityGroup => { id => $nsg_sub },
                    serviceEndpoints => [
                        { service => 'Microsoft.Storage', locations => ['eastus'] },
                        { service => 'Microsoft.Sql', locations => ['*'] },
                    ],
                },
            } ],
        },
    } ],
    appgws => [ {
        id => $gw_id,
        name => 'gw1',
        properties => {
            sslPolicy => { minProtocolVersion => 'TLSv1_2' },
            frontendIPConfigurations => [ {
                id => $fe_ip,
                properties => { publicIPAddress => { id => $pip_id } },
            } ],
            frontendPorts => [ { id => $fe_port, properties => { port => 443 } } ],
            httpListeners => [
                {
                    name => 'https-ls',
                    properties => {
                        protocol => 'Https',
                        hostName => 'app.example.test',
                        frontendIPConfiguration => { id => $fe_ip },
                        frontendPort => { id => $fe_port },
                    },
                },
                {
                    name => 'http-ls',
                    properties => {
                        protocol => 'Http',
                        hostName => 'app.example.test',
                        frontendPort => { id => $fe_port },
                    },
                },
            ],
        },
    } ],
    public_ips => [ {
        id => $pip_id,
        name => 'pip1',
        properties => { ipAddress => '20.1.2.3' },
    } ],
    nics => [
        {
            id => $nic_id,
            name => 'nic1',
            properties => {
                virtualMachine => { id => $vm_id },
                networkSecurityGroup => { id => $nsg_nic },
                ipConfigurations => [ { properties => { subnet => { id => $sub_id } } } ],
            },
        },
        {
            id => "$nic_id-loose",
            name => 'nic-loose',
            properties => {
                networkSecurityGroup => { id => $nsg_nic },
            },
        },
    ],
    nsgs => [
        {
            id => $nsg_nic,
            name => 'nsg-nic',
            properties => {
                securityRules => [
                    rule(name => 'https', port => '443', priority => 100, source => 'Internet'),
                    rule(name => 'https-range', ports => ['80', '400-500'], priority => 110),
                    rule(name => 'ssh', port => '22', priority => 120),
                    rule(name => 'deny-https', port => '443', access => 'Deny', priority => 130),
                    rule(name => 'out-https', port => '443', direction => 'Outbound', priority => 140),
                    rule(name => 'quic', port => '443', protocol => 'Udp', priority => 150),
                    rule(name => 'ping', port => '*', protocol => 'Icmp', priority => 160),
                ],
                defaultSecurityRules => [
                    rule(name => 'AllowVNetInBound', port => '*', protocol => '*',
                        priority => 65000, source => 'VirtualNetwork', dest => 'VirtualNetwork'),
                ],
            },
        },
        {
            id => $nsg_sub,
            name => 'nsg-sub',
            properties => {
                securityRules => [
                    rule(name => 'subnet-https', port => '443', priority => 200, source => '10.0.0.0/8'),
                ],
            },
        },
        {
            id => $nsg_idle,
            name => 'nsg-idle',
            properties => {
                securityRules => [ rule(name => 'idle-https', port => '443') ],
            },
        },
    ],
);

my @blob = grep { $_->{kind} eq 'blob' && $_->{name} eq 'acct1' } @{ $report->{endpoints} };
is(scalar(@blob), 3, 'public primary, private primary, public secondary blob');
my ($pub) = grep { $_->{scope} eq 'public' && $_->{target} eq 'primary' } @blob;
is($pub->{host}, 'acct1.blob.core.windows.net', 'blob host');
is($pub->{port}, '443', 'blob port');
is($pub->{ip}, '', 'public blob has no address');
is($pub->{minTls}, 'TLS1_2', 'storage minimum tls');
my ($priv) = grep { $_->{scope} eq 'private' } @blob;
is($priv->{ip}, '10.1.2.4', 'private blob address');
is($priv->{host}, 'acct1.privatelink.blob.core.windows.net', 'private blob name');
is($priv->{port}, '443', 'private blob port');
ok((grep { $_->{kind} eq 'queue' && $_->{scope} eq 'public' } @{ $report->{endpoints} }), 'queue endpoint');
is(scalar(grep { $_->{kind} eq 'file' } @{ $report->{endpoints} }), 0, 'http file endpoint omitted');
ok((grep { $_->{kind} eq 'custom-domain' && $_->{host} eq 'blobs.example.test' } @{ $report->{endpoints} }),
    'custom domain');
ok((grep { $_->{kind} eq 'service-endpoint' && $_->{name} eq 'Microsoft.Storage' && $_->{subnet} eq 'sub1' && $_->{vnet} eq 'vnet1' && $_->{ip} eq '' } @{ $report->{endpoints} }),
    'storage service endpoint');
ok((grep { $_->{kind} eq 'service-endpoint' && $_->{name} eq 'Microsoft.Sql' } @{ $report->{endpoints} }),
    'sql service endpoint');
my ($gw) = grep { $_->{kind} eq 'appgw' } @{ $report->{endpoints} };
is($gw->{host}, 'app.example.test', 'appgw host');
is($gw->{ip}, '20.1.2.3', 'appgw public address');
is($gw->{port}, '443', 'appgw port');
is($gw->{minTls}, 'TLSv1_2', 'appgw minimum tls');
is($gw->{group}, 'https-ls', 'appgw listener');
is(scalar(grep { ($_->{group} // '') eq 'http-ls' } @{ $report->{endpoints} }), 0, 'http listener omitted');
my ($vault) = grep { $_->{kind} eq 'private-endpoint' && $_->{name} eq 'pevault' } @{ $report->{endpoints} };
is($vault->{ip}, '10.1.2.9', 'vault private address');
is($vault->{host}, 'vault1.privatelink.vaultcore.azure.net', 'vault private name');
is($vault->{port}, '443', 'vault port');
is(scalar(grep { $_->{name} eq 'peblob' && $_->{kind} eq 'private-endpoint' } @{ $report->{endpoints} }), 0,
    'storage private endpoint is not listed twice');

my @rules = @{ $report->{nsg} };
my @names = map { $_->{rule} } @rules;
ok((grep { $_ eq 'https' } @names), 'nic allow 443');
ok((grep { $_ eq 'https-range' } @names), 'range covering 443');
ok((grep { $_ eq 'quic' } @names), 'udp 443');
ok((grep { $_ eq 'AllowVNetInBound' } @names), 'default allow includes 443');
ok((grep { $_ eq 'subnet-https' } @names), 'subnet nsg on the vm nic');
is(scalar(grep { $_ eq 'ssh' } @names), 0, 'port 22 omitted');
is(scalar(grep { $_ eq 'deny-https' } @names), 0, 'deny omitted');
is(scalar(grep { $_ eq 'out-https' } @names), 0, 'outbound omitted');
is(scalar(grep { $_ eq 'ping' } @names), 0, 'icmp omitted');
is(scalar(grep { $_ eq 'idle-https' } @names), 0, 'nsg without a vm omitted');
my ($https) = grep { $_->{rule} eq 'https' } @rules;
is($https->{vm}, 'vm1', 'vm name');
is($https->{nic}, 'nic1', 'nic name');
is($https->{attached}, 'nic', 'nic attachment');
is($https->{kind}, 'custom', 'custom rule');
is($https->{priority}, 100, 'priority');
is($https->{source}, 'Internet', 'source');
is($https->{protocol}, 'TCP', 'protocol');
my ($def) = grep { $_->{rule} eq 'AllowVNetInBound' } @rules;
is($def->{kind}, 'default', 'default kind');
is($def->{destPort}, '*', 'default port spec');
my ($subrule) = grep { $_->{rule} eq 'subnet-https' } @rules;
is($subrule->{attached}, 'subnet', 'subnet attachment');
is($subrule->{subnet}, 'sub1', 'subnet name');

my $text = Azure::Inventory::Https::format_text($report);
like($text, qr/^ENDPOINTS\n/, 'text starts with endpoints');
like($text, qr/\nNSG\n/, 'text has an nsg section');
like($text, qr/acct1\.blob\.core\.windows\.net/, 'text lists the blob host');
like($text, qr/\bvm1\b/, 'text lists the vm');
unlike($text, qr/\A\d+\n\z/, 'text is not a row count');

done_testing();
