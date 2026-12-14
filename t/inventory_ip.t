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
use Azure::Inventory::Ip;

my $sub = '00000000-0000-0000-0000-000000000003';
my $rg = 'rg1';

sub arm {
    my ($type, $name, @rest) = @_;
    my $id = "/subscriptions/$sub/resourceGroups/$rg/providers/Microsoft.Network/$type/$name";
    $id .= join('', map { "/$_" } @rest) if @rest;
    return $id;
}

my $sn1 = arm('virtualNetworks', 'v1', 'subnets', 'sn1');
my $sn2 = arm('virtualNetworks', 'v1', 'subnets', 'sn2');
my $snf = arm('virtualNetworks', 'v1', 'subnets', 'AzureFirewallSubnet');
my $nat_id = arm('natGateways', 'nat1');
my $pip = {
    web  => arm('publicIPAddresses', 'web-ip'),
    nat  => arm('publicIPAddresses', 'nat-ip'),
    fw   => arm('publicIPAddresses', 'fw-ip'),
    vng  => arm('publicIPAddresses', 'vng-ip'),
    bas  => arm('publicIPAddresses', 'bas-ip'),
    lb   => arm('publicIPAddresses', 'lb-ip'),
    app  => arm('publicIPAddresses', 'app-ip'),
    idle => arm('publicIPAddresses', 'idle-ip'),
    loose => arm('publicIPAddresses', 'loose-ip'),
    a    => arm('publicIPAddresses', 'a-ip'),
    b    => arm('publicIPAddresses', 'b-ip'),
    v6a  => arm('publicIPAddresses', 'v6a'),
    v6b  => arm('publicIPAddresses', 'v6b'),
};
my $pfx_id = arm('publicIPPrefixes', 'pfx1');
my $nic_web = arm('networkInterfaces', 'nic-web');
my $nic_a = arm('networkInterfaces', 'nic-a');
my $nic_pe = arm('networkInterfaces', 'nic-pe');
my $nic_fw = arm('networkInterfaces', 'nic-fw');
my $web_cfg = "$nic_web/ipConfigurations/ipcfg";

my $docs = {
    vnets => [ {
        name => 'v1', id => arm('virtualNetworks', 'v1'), location => 'eastus',
        properties => { subnets => [
            { id => $sn1, properties => { natGateway => { id => $nat_id } } },
            { id => $sn2, properties => {} },
            { id => $snf, properties => {} },
        ] },
    } ],
    nats => [ {
        name => 'nat1', id => $nat_id, location => 'eastus',
        properties => {
            publicIpAddresses => [ { id => $pip->{nat} } ],
            publicIpPrefixes  => [ { id => $pfx_id } ],
            subnets            => [ { id => $sn1 } ],
        },
    } ],
    nics => [
        {
            name => 'nic-web', id => $nic_web, location => 'eastus',
            properties => {
                virtualMachine => { id => "/subscriptions/$sub/resourceGroups/$rg/providers/Microsoft.Compute/virtualMachines/web1" },
                ipConfigurations => [ {
                    id => $web_cfg,
                    properties => {
                        privateIPAddress => '10.0.0.4',
                        privateIPAddressVersion => 'IPv4',
                        subnet => { id => $sn1 },
                        loadBalancerBackendAddressPools => [ {
                            id => arm('loadBalancers', 'lb1', 'backendAddressPools', 'pool'),
                        } ],
                        loadBalancerInboundNatRules => [ {
                            id => arm('loadBalancers', 'lb1', 'inboundNatRules', 'rdp'),
                        } ],
                    },
                } ],
            },
        },
        {
            name => 'nic-a', id => $nic_a, location => 'eastus',
            properties => {
                virtualMachine => { id => "/subscriptions/$sub/resourceGroups/$rg/providers/Microsoft.Compute/virtualMachines/other" },
                ipConfigurations => [ {
                    id => "$nic_a/ipConfigurations/ipcfg",
                    properties => {
                        privateIPAddress => '10.0.0.4',
                        subnet => { id => $sn2 },
                    },
                } ],
            },
        },
        {
            name => 'nic-pe', id => $nic_pe, location => 'eastus',
            properties => {
                ipConfigurations => [ {
                    id => "$nic_pe/ipConfigurations/ipcfg",
                    properties => {
                        privateIPAddress => '10.0.0.8',
                        subnet => { id => $sn2 },
                    },
                } ],
            },
        },
        {
            name => 'nic-fw', id => $nic_fw, location => 'eastus',
            properties => {
                ipConfigurations => [ {
                    id => "$nic_fw/ipConfigurations/ipcfg",
                    properties => {
                        privateIPAddress => '10.1.0.4',
                        subnet => { id => $snf },
                    },
                } ],
            },
        },
    ],
    private_endpoints => [ {
        name => 'kv1', id => arm('privateEndpoints', 'kv1'), location => 'eastus',
        properties => { networkInterfaces => [ { id => $nic_pe } ] },
    } ],
    public_ips => [
        pip('web-ip', $pip->{web}, '20.1.2.3', { ipConfiguration => { id => $web_cfg } }),
        pip('nat-ip', $pip->{nat}, '20.9.9.9'),
        pip('fw-ip', $pip->{fw}, '20.8.8.8'),
        pip('vng-ip', $pip->{vng}, '20.7.7.7', {
            ipConfiguration => { id => arm('virtualNetworkGateways', 'gw1', 'ipConfigurations', 'ip') },
        }),
        pip('bas-ip', $pip->{bas}, '20.6.6.6'),
        pip('lb-ip', $pip->{lb}, '20.5.5.5'),
        pip('app-ip', $pip->{app}, '20.4.4.4'),
        pip('loose-ip', $pip->{loose}, '20.3.3.3'),
        pip('a-ip', $pip->{a}, '20.0.0.10'),
        pip('b-ip', $pip->{b}, '20.0.0.2'),
        pip('v6a', $pip->{v6a}, '2001:db8::10'),
        pip('v6b', $pip->{v6b}, '2001:db8::2'),
        {
            name => 'idle-ip', id => $pip->{idle}, location => 'eastus',
            properties => {},
        },
    ],
    prefixes => [ {
        name => 'pfx1', id => $pfx_id, location => 'eastus',
        properties => { ipPrefix => '20.9.0.0/28', publicIPAddressVersion => 'IPv4' },
    } ],
    lbs => [ {
        name => 'lb1', id => arm('loadBalancers', 'lb1'), location => 'eastus',
        properties => { frontendIPConfigurations => [
            { id => arm('loadBalancers', 'lb1', 'frontendIPConfigurations', 'priv'),
              properties => { privateIPAddress => '10.4.0.4', subnet => { id => $sn2 } } },
            { id => arm('loadBalancers', 'lb1', 'frontendIPConfigurations', 'pub'),
              properties => { publicIPAddress => { id => $pip->{lb} } } },
        ] },
    } ],
    appgws => [ {
        name => 'ag1', id => arm('applicationGateways', 'ag1'), location => 'eastus',
        properties => { frontendIPConfigurations => [
            { id => arm('applicationGateways', 'ag1', 'frontendIPConfigurations', 'priv'),
              properties => { privateIPAddress => '10.5.0.4', subnet => { id => $sn2 } } },
            { properties => { publicIPAddress => { id => $pip->{app} } } },
        ] },
    } ],
    firewalls => [ {
        name => 'fw1', id => arm('azureFirewalls', 'fw1'), location => 'eastus',
        properties => {
            ipConfigurations => [ {
                id => arm('azureFirewalls', 'fw1', 'ipConfigurations', 'cfg'),
                properties => {
                    privateIPAddress => '10.1.0.4',
                    subnet => { id => $snf },
                    publicIPAddress => { id => $pip->{fw} },
                },
            } ],
            managementIpConfiguration => {
                properties => { publicIPAddress => { id => $pip->{fw} } },
            },
            hubIPAddresses => {
                privateIPAddress => '10.2.0.4',
                publicIPs => { addresses => [ { address => '20.8.1.1' } ] },
            },
        },
    } ],
    vngs => [ {
        name => 'gw1', id => arm('virtualNetworkGateways', 'gw1'), location => 'eastus',
        properties => { ipConfigurations => [ {
            id => arm('virtualNetworkGateways', 'gw1', 'ipConfigurations', 'ip'),
            properties => {
                privateIPAddress => '10.3.0.4',
                publicIPAddress => { id => $pip->{vng} },
            },
        } ] },
    } ],
    bastions => [ {
        name => 'bas1', id => arm('bastionHosts', 'bas1'), location => 'eastus',
        properties => { ipConfigurations => [ {
            properties => { publicIPAddress => { id => $pip->{bas} } },
        } ] },
    } ],
};

sub pip {
    my ($name, $id, $addr, $extra) = @_;
    $extra = {} unless ref $extra eq 'HASH';
    return {
        name => $name, id => $id, location => 'eastus',
        properties => { ipAddress => $addr, publicIPAddressVersion => ($addr =~ /:/ ? 'IPv6' : 'IPv4'), %$extra },
    };
}

my $report = Azure::Inventory::Ip::ip_report($sub, $docs);
is($report->{count}, 22, 'every allocated address is one row');
my @idle = grep { ($_->{ip} // '') eq '' || ($_->{id} // '') eq $pip->{idle} } @{ $report->{ips} };
is(scalar @idle, 0, 'an unallocated public ip is omitted');

my $web = row($report, '10.0.0.4', 'nic-web');
is($web->{vm}, 'web1', 'private address names its vm');
is(join(',', @{ $web->{includes} }), 'private,vm,nat,lb', 'vm private address lists every match');
is(join(',', @{ $web->{attached} }), 'nat:nat1,lb:lb1', 'nat and load balancer names sit on the private address');
my $other = row($report, '10.0.0.4', 'nic-a');
is(join(',', @{ $other->{includes} }), 'private,vm', 'same address in another subnet stays its own row');
is($other->{vm}, 'other', 'second private address keeps its vm');

my $pe = row($report, '10.0.0.8', 'nic-pe');
is($pe->{vm}, '', 'private endpoint has no vm');
is(join(',', @{ $pe->{includes} }), 'private,pe', 'private endpoint designation');
is(join(',', @{ $pe->{attached} }), 'pe:kv1', 'private endpoint name');

my $fwpriv = row($report, '10.1.0.4', 'nic-fw');
is(join(',', @{ $fwpriv->{includes} }), 'private,fw', 'firewall private address merges onto its nic');
is(join(',', @{ $fwpriv->{attached} }), 'fw:fw1', 'firewall name');
my $hubpriv = row($report, '10.2.0.4', '');
is(join(',', @{ $hubpriv->{includes} }), 'private,fw', 'hub firewall private address');

is(join(',', @{ row($report, '10.3.0.4', '')->{includes} }), 'private,vng', 'gateway private address');
is(join(',', @{ row($report, '10.4.0.4', '')->{includes} }), 'private,lb', 'load balancer frontend');
is(join(',', @{ row($report, '10.5.0.4', '')->{includes} }), 'private,appgw', 'application gateway frontend');

my $webpub = row($report, '20.1.2.3', 'nic-web');
is($webpub->{vm}, 'web1', 'public address on a nic names the vm');
is(join(',', @{ $webpub->{includes} }), 'public,vm,lb', 'public vm address does not inherit subnet nat');
is(join(',', @{ $webpub->{attached} }), 'pip:web-ip,lb:lb1', 'public ip resource name');

is(join(',', @{ row($report, '20.9.9.9', '')->{includes} }), 'public,nat', 'nat public address');
is(join(',', @{ row($report, '20.9.9.9', '')->{attached} }), 'pip:nat-ip,nat:nat1', 'nat attachment');
is(join(',', @{ row($report, '20.8.8.8', '')->{includes} }), 'public,fw', 'firewall public address');
is(join(',', @{ row($report, '20.7.7.7', '')->{includes} }), 'public,vng', 'gateway public address');
is(join(',', @{ row($report, '20.6.6.6', '')->{includes} }), 'public,bastion', 'bastion public address');
is(join(',', @{ row($report, '20.5.5.5', '')->{includes} }), 'public,lb', 'load balancer public address');
is(join(',', @{ row($report, '20.4.4.4', '')->{includes} }), 'public,appgw', 'application gateway public address');
is(join(',', @{ row($report, '20.3.3.3', '')->{includes} }), 'public', 'unattached public address');
is(join(',', @{ row($report, '20.8.1.1', '')->{includes} }), 'public,fw', 'hub public address without a public ip resource');
is(join(',', @{ row($report, '20.9.0.0/28', '')->{includes} }), 'public,prefix,nat', 'prefix is one row');
is(join(',', @{ row($report, '20.9.0.0/28', '')->{attached} }), 'prefix:pfx1,nat:nat1', 'prefix names its nat gateway');

my @ips = map { $_->{ip} } @{ $report->{ips} };
my $at = sub {
    my ($ip) = @_;
    my ($i) = grep { $ips[$_] eq $ip } 0 .. $#ips;
    return $i;
};
ok($at->('20.0.0.2') < $at->('20.0.0.10'), 'ipv4 sorts by octet');
ok($at->('2001:db8::2') < $at->('2001:db8::10'), 'ipv6 sorts by address');
ok($at->('20.0.0.10') < $at->('2001:db8::2'), 'ipv4 rows precede ipv6');

my $nat_only = Azure::Inventory::Ip::ip_report($sub, $docs, include => ['nat']);
my %nat_ips = map { $_->{ip} => $_ } @{ $nat_only->{ips} };
ok($nat_ips{'10.0.0.4'} && $nat_ips{'10.0.0.4'}{nic} eq 'nic-web', 'nat filter keeps the subnet address');
ok($nat_ips{'20.9.9.9'}, 'nat filter keeps the nat public address');
ok($nat_ips{'20.9.0.0/28'}, 'nat filter keeps the prefix');
ok(!$nat_ips{'20.1.2.3'}, 'nat filter skips the vm public address');
is(join(',', @{ $nat_ips{'10.0.0.4'}{includes} }), 'private,vm,nat,lb',
    'includes still lists designations outside the filter');

my $or = Azure::Inventory::Ip::ip_report($sub, $docs, include => 'public,vm');
my %or_ips = map { $_->{ip} . '|' . ($_->{nic} // '') => 1 } @{ $or->{ips} };
ok($or_ips{'10.0.0.4|nic-web'}, 'include keeps a row matching any designation');
ok($or_ips{'10.0.0.4|nic-a'}, 'include vm keeps a private vm address');
ok($or_ips{'20.8.8.8|'}, 'include public keeps a firewall address');
ok(!$or_ips{'10.2.0.4|'}, 'a private firewall address matches neither public nor vm');

is_deeply(Azure::Inventory::Ip::parse_include('public, vm', 'nat,public'),
    [qw(public vm nat)], 'include splits commas and repeats');
my $bad = eval { Azure::Inventory::Ip::parse_include('public,nope'); 1 };
ok(!$bad, 'unknown include fails');
like($@, qr/unknown --include 'nope'/, 'unknown include names the token');

my $text = Azure::Inventory::Ip::format_ip_text($nat_only);
like($text, qr/^ip  3\n/, 'text count');
like($text, qr/\bINCLUDES\b/, 'text header names includes');
like($text, qr/\bnic-web\b/, 'text names the nic');
like($text, qr/\bweb1\b/, 'text names the vm');
like($text, qr/private,vm,nat,lb/, 'text prints every include');

{
    no warnings 'redefine';
    my @types;
    local *Azure::Arm::list = sub {
        my ($token, %o) = @_;
        push @types, $o{type};
        is($o{api}, '2023-09-01', "list $o{type} uses the network pin");
        return [];
    };
    my $empty = Azure::Inventory::Ip::walk_ip('tok', $sub);
    is($empty->{count}, 0, 'empty subscription lists no addresses');
    my %have = map { $_ => 1 } @types;
    for my $type (qw(
        networkInterfaces publicIPAddresses publicIPPrefixes natGateways
        loadBalancers applicationGateways azureFirewalls virtualNetworkGateways
        bastionHosts privateEndpoints virtualNetworks
    )) {
        ok($have{$type}, "walk lists $type");
    }
}

my $bin = "$FindBin::Bin/../bin/azcli";
sub run_cli {
    my (@args) = @_;
    my $cmd = join(' ', map { quotemeta($_) } $bin, @args);
    my $out = `$cmd 2>&1`;
    my $rc = $? >> 8;
    return ($rc, $out);
}
{
    my ($rc, $out) = run_cli('inventory', 'ip', '--include', 'nope', '--sub', $sub);
    isnt($rc, 0, 'bad include fails');
    like($out, qr/unknown --include/, 'bad include names the vocabulary');
    unlike($out, qr/networkInterfaces|publicIPAddresses|azureFirewalls/,
        'bad include does not call Azure');
}
{
    my ($rc, $out) = run_cli('inventory', 'ip', '--format', 'xml', '--sub', $sub);
    isnt($rc, 0, 'bad ip format fails');
    like($out, qr/invalid --format/, 'ip format names text and json');
    unlike($out, qr/networkInterfaces/, 'bad ip format does not call Azure');
}

sub row {
    my ($report, $ip, $nic) = @_;
    my @hit = grep {
        $_->{ip} eq $ip && ($_->{nic} // '') eq $nic
    } @{ $report->{ips} };
    return $hit[0] // {};
}

done_testing();
