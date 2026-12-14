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

package Azure::Inventory::Ip;
use strict;
use warnings;
use Azure::Arm;
use Azure::Network::NIC;
use Azure::Text;
use Carp qw(croak);

# One pin for every Microsoft.Network list this command reads.
our $API = '2023-09-01';

# Stable column order. public/private/prefix describe the address.
# The rest name the object it is attached to.
my @TOKENS = qw(public private prefix vm vng fw nat lb appgw pe bastion);
my %TOKEN = map { $_ => 1 } @TOKENS;
my %TYPE_TAG = (
    virtualnetworkgateways => 'vng',
    azurefirewalls         => 'fw',
    natgateways            => 'nat',
    loadbalancers          => 'lb',
    applicationgateways    => 'appgw',
    privateendpoints       => 'pe',
    bastionhosts           => 'bastion',
);
my @ATTACH_RANK = qw(pip prefix nat fw vng lb appgw pe bastion);
my %ATTACH_RANK = do { my $i = 0; map { $_ => $i++ } @ATTACH_RANK };

my @LISTS = (
    [ nics              => 'networkInterfaces' ],
    [ public_ips        => 'publicIPAddresses' ],
    [ prefixes          => 'publicIPPrefixes' ],
    [ nats              => 'natGateways' ],
    [ lbs               => 'loadBalancers' ],
    [ appgws            => 'applicationGateways' ],
    [ firewalls         => 'azureFirewalls' ],
    [ vngs              => 'virtualNetworkGateways' ],
    [ bastions          => 'bastionHosts' ],
    [ private_endpoints => 'privateEndpoints' ],
    [ vnets             => 'virtualNetworks' ],
);

sub tokens { return @TOKENS }

sub parse_include {
    my (@args) = @_;
    my @bad;
    my %seen;
    my @out;
    for my $raw (@args) {
        next unless defined $raw;
        for my $part (split /,/, $raw) {
            $part =~ s/^\s+|\s+$//g;
            next unless length $part;
            my $t = lc $part;
            if (!$TOKEN{$t}) {
                push @bad, $part;
                next;
            }
            push @out, $t unless $seen{$t}++;
        }
    }
    if (@bad) {
        die "unknown --include '" . join(',', @bad)
            . "' (" . join('|', @TOKENS) . ")\n";
    }
    return \@out;
}

sub walk_ip {
    my ($token, $sub, %opt) = @_;
    croak "subscription required" unless defined $sub && length $sub;
    my $include = parse_include(_include_args($opt{include}));
    my %docs;
    for my $pair (@LISTS) {
        my ($key, $type) = @$pair;
        my $items = Azure::Arm::list($token,
            provider => 'Microsoft.Network',
            type     => $type,
            api      => $API,
            sub      => $sub,
        );
        $docs{$key} = ref $items eq 'ARRAY' ? $items : [];
    }
    return ip_report($sub, \%docs, include => $include);
}

sub ip_report {
    my ($sub, $docs, %opt) = @_;
    $docs = {} unless ref $docs eq 'HASH';
    my $include = parse_include(_include_args($opt{include}));
    my $state = _indexes($docs);
    _from_nics($state, $docs);
    _from_public_ips($state, $docs);
    _from_nat($state, $docs);
    _from_lb($state, $docs);
    _from_appgw($state, $docs);
    _from_firewall($state, $docs);
    _from_vng($state, $docs);
    _from_bastion($state, $docs);
    _from_prefixes($state, $docs);

    my @rows = (
        values %{ $state->{priv} },
        values %{ $state->{pub} },
        values %{ $state->{pfx} },
    );
    @rows = map { _finish($_) } @rows;
    @rows = @{ _filter(\@rows, $include) };
    @rows = sort {
        _ip_sort_key($a->{ip}) cmp _ip_sort_key($b->{ip})
            || lc($a->{resourceGroup} // '') cmp lc($b->{resourceGroup} // '')
            || lc($a->{nic} // '') cmp lc($b->{nic} // '')
            || lc($a->{vm} // '') cmp lc($b->{vm} // '')
            || join(',', @{ $a->{includes} }) cmp join(',', @{ $b->{includes} })
    } @rows;
    return {
        subscriptionId => $sub // '',
        count          => scalar @rows,
        include        => $include,
        ips            => \@rows,
    };
}

sub format_ip_text {
    my ($report) = @_;
    $report = {} unless ref $report eq 'HASH';
    my @lines = ('ip  ' . ($report->{count} // 0));
    my @rows = map { [
        _cell($_->{ip}),
        _cell($_->{nic}),
        _cell($_->{vm}),
        _cell($_->{resourceGroup}),
        _cell($_->{location}),
        _cell(join(',', @{ $_->{attached} // [] })),
        _cell(join(',', @{ $_->{includes} // [] })),
    ] } @{ $report->{ips} // [] };
    push @lines, Azure::Text::table_lines(
        header => [qw(IP NIC VM RG LOCATION ATTACHED INCLUDES)],
        rows   => \@rows,
    );
    return join("\n", @lines) . "\n";
}

sub _include_args {
    my ($v) = @_;
    return @{ $v } if ref $v eq 'ARRAY';
    return $v if defined $v && length $v;
    return;
}

sub _indexes {
    my ($docs) = @_;
    my $state = { priv => {}, pub => {}, pfx => {}, by_pip => {},
        nic_by_id => {}, nat_by_subnet => {}, pe_by_nic => {}, prefix_nat => {} };
    for my $nic (@{ $docs->{nics} // [] }) {
        next unless ref $nic eq 'HASH' && length($nic->{id} // '');
        $state->{nic_by_id}{ lc $nic->{id} } = $nic;
    }
    for my $vnet (@{ $docs->{vnets} // [] }) {
        next unless ref $vnet eq 'HASH';
        for my $sn (@{ $vnet->{properties}{subnets} // [] }) {
            next unless ref $sn eq 'HASH' && length($sn->{id} // '');
            my ($type, $name) = _type_name(_ref($sn->{properties}{natGateway}));
            $state->{nat_by_subnet}{ lc $sn->{id} } = $name
                if $type eq 'natgateways' && length $name;
        }
    }
    for my $nat (@{ $docs->{nats} // [] }) {
        next unless ref $nat eq 'HASH';
        my $name = $nat->{name} // '';
        next unless length $name;
        for my $sn (@{ $nat->{properties}{subnets} // [] }) {
            my $id = _ref($sn);
            $state->{nat_by_subnet}{ lc $id } = $name if length $id;
        }
    }
    for my $pe (@{ $docs->{private_endpoints} // [] }) {
        next unless ref $pe eq 'HASH';
        my $name = $pe->{name} // '';
        next unless length $name;
        for my $nic (@{ $pe->{properties}{networkInterfaces} // [] }) {
            my $id = _ref($nic);
            $state->{pe_by_nic}{ lc $id } = $name if length $id;
        }
    }
    return $state;
}

sub _from_nics {
    my ($state, $docs) = @_;
    for my $nic (@{ $docs->{nics} // [] }) {
        next unless ref $nic eq 'HASH';
        my $p = $nic->{properties} // {};
        my $vm = _vm_name(_ref($p->{virtualMachine}));
        my $pe = $state->{pe_by_nic}{ lc($nic->{id} // '') } // '';
        if (!length $pe) {
            my ($type, $name) = _type_name(_ref($p->{privateEndpoint}));
            $pe = $name if $type eq 'privateendpoints';
        }
        for my $ipc (@{ $p->{ipConfigurations} // [] }) {
            next unless ref $ipc eq 'HASH';
            my $ip = $ipc->{properties} // {};
            my $addr = $ip->{privateIPAddress} // '';
            next unless length $addr;
            my $subnet = _ref($ip->{subnet});
            my $row = _new_row(
                ip            => $addr,
                nic           => $nic->{name} // '',
                vm            => $vm,
                resourceGroup => _rg($nic->{id}),
                location      => $nic->{location} // '',
                id            => $ipc->{id} || $nic->{id} || '',
                version       => $ip->{privateIPAddressVersion} // '',
            );
            _tag($row, 'private');
            _tag($row, 'vm') if length $vm;
            if (length $pe) {
                _tag($row, 'pe');
                _att($row, 'pe', $pe);
            }
            _tag_ids($row, 'lb', $ip->{loadBalancerBackendAddressPools});
            _tag_ids($row, 'lb', $ip->{loadBalancerInboundNatRules});
            _tag_ids($row, 'appgw', $ip->{applicationGatewayBackendAddressPools});
            my $nat = $state->{nat_by_subnet}{ lc $subnet } // '';
            if (length $nat) {
                _tag($row, 'nat');
                _att($row, 'nat', $nat);
            }
            my $owner = $ipc->{id} || $nic->{id} || '';
            _put($state->{priv}, _priv_key($addr, $subnet, $owner), $row);
        }
    }
}

sub _from_public_ips {
    my ($state, $docs) = @_;
    for my $pip (@{ $docs->{public_ips} // [] }) {
        next unless ref $pip eq 'HASH';
        my $addr = $pip->{properties}{ipAddress} // '';
        next unless length $addr;
        my $row = _ensure_public($state, $addr,
            resourceGroup => _rg($pip->{id}),
            location      => $pip->{location} // '',
            id            => $pip->{id} // '',
            version       => $pip->{properties}{publicIPAddressVersion} // '',
        );
        _att($row, 'pip', $pip->{name} // '');
        _bind_pip($state, $pip->{id}, $row);
        my $cfg = _ref($pip->{properties}{ipConfiguration});
        _apply_target($state, $row, $cfg) if length $cfg;
        my $nat = _ref($pip->{properties}{natGateway});
        _apply_target($state, $row, $nat) if length $nat;
    }
}

sub _from_nat {
    my ($state, $docs) = @_;
    for my $nat (@{ $docs->{nats} // [] }) {
        next unless ref $nat eq 'HASH';
        my $name = $nat->{name} // '';
        next unless length $name;
        for my $ref (@{ $nat->{properties}{publicIpAddresses} // [] }) {
            _tag_pip($state, _ref($ref), 'nat', $name);
        }
        for my $ref (@{ $nat->{properties}{publicIpPrefixes} // [] }) {
            my $id = _ref($ref);
            $state->{prefix_nat}{ lc $id } = $name if length $id;
        }
    }
}

sub _from_lb {
    my ($state, $docs) = @_;
    for my $lb (@{ $docs->{lbs} // [] }) {
        next unless ref $lb eq 'HASH';
        my $name = $lb->{name} // '';
        for my $fe (@{ $lb->{properties}{frontendIPConfigurations} // [] }) {
            next unless ref $fe eq 'HASH';
            my $p = $fe->{properties} // {};
            _frontend_private($state, $p, $lb, $fe, 'lb', $name);
            _tag_pip($state, _ref($p->{publicIPAddress}), 'lb', $name);
        }
    }
}

sub _from_appgw {
    my ($state, $docs) = @_;
    for my $gw (@{ $docs->{appgws} // [] }) {
        next unless ref $gw eq 'HASH';
        my $name = $gw->{name} // '';
        for my $fe (@{ $gw->{properties}{frontendIPConfigurations} // [] }) {
            next unless ref $fe eq 'HASH';
            my $p = $fe->{properties} // {};
            _frontend_private($state, $p, $gw, $fe, 'appgw', $name);
            _tag_pip($state, _ref($p->{publicIPAddress}), 'appgw', $name);
        }
    }
}

sub _from_vng {
    my ($state, $docs) = @_;
    for my $gw (@{ $docs->{vngs} // [] }) {
        next unless ref $gw eq 'HASH';
        my $name = $gw->{name} // '';
        for my $cfg (@{ $gw->{properties}{ipConfigurations} // [] }) {
            next unless ref $cfg eq 'HASH';
            my $p = $cfg->{properties} // {};
            _frontend_private($state, $p, $gw, $cfg, 'vng', $name);
            _tag_pip($state, _ref($p->{publicIPAddress}), 'vng', $name);
        }
    }
}

sub _from_bastion {
    my ($state, $docs) = @_;
    for my $b (@{ $docs->{bastions} // [] }) {
        next unless ref $b eq 'HASH';
        my $name = $b->{name} // '';
        for my $cfg (@{ $b->{properties}{ipConfigurations} // [] }) {
            next unless ref $cfg eq 'HASH';
            my $p = $cfg->{properties} // {};
            _frontend_private($state, $p, $b, $cfg, 'bastion', $name);
            _tag_pip($state, _ref($p->{publicIPAddress}), 'bastion', $name);
        }
    }
}

sub _from_firewall {
    my ($state, $docs) = @_;
    for my $fw (@{ $docs->{firewalls} // [] }) {
        next unless ref $fw eq 'HASH';
        my $name = $fw->{name} // '';
        my $p = $fw->{properties} // {};
        my @cfgs = @{ $p->{ipConfigurations} // [] };
        push @cfgs, $p->{managementIpConfiguration}
            if ref $p->{managementIpConfiguration} eq 'HASH';
        for my $cfg (@cfgs) {
            next unless ref $cfg eq 'HASH';
            my $cp = $cfg->{properties} // {};
            _frontend_private($state, $cp, $fw, $cfg, 'fw', $name);
            _tag_pip($state, _ref($cp->{publicIPAddress}), 'fw', $name);
        }
        my $hub = $p->{hubIPAddresses};
        next unless ref $hub eq 'HASH';
        if (length($hub->{privateIPAddress} // '')) {
            my $row = _new_row(
                ip            => $hub->{privateIPAddress},
                resourceGroup => _rg($fw->{id}),
                location      => $fw->{location} // '',
                id            => $fw->{id} // '',
            );
            _tag($row, 'private', 'fw');
            _att($row, 'fw', $name);
            _put($state->{priv}, _priv_key($hub->{privateIPAddress}, '', $fw->{id}), $row);
        }
        my $pubs = $hub->{publicIPs};
        $pubs = $pubs->{addresses} if ref $pubs eq 'HASH';
        next unless ref $pubs eq 'ARRAY';
        for my $a (@$pubs) {
            next unless ref $a eq 'HASH';
            my $addr = $a->{address} // '';
            my $pip = _ref($a->{publicIPAddress});
            if (length $addr) {
                my $row = _ensure_public($state, $addr,
                    resourceGroup => _rg($fw->{id}),
                    location      => $fw->{location} // '',
                    id            => length $pip ? $pip : ($fw->{id} // ''),
                );
                _tag($row, 'fw');
                _att($row, 'fw', $name);
                _bind_pip($state, $pip, $row);
            } else {
                _tag_pip($state, $pip, 'fw', $name);
            }
        }
    }
}

sub _from_prefixes {
    my ($state, $docs) = @_;
    for my $px (@{ $docs->{prefixes} // [] }) {
        next unless ref $px eq 'HASH';
        my $cidr = $px->{properties}{ipPrefix} // '';
        next unless length $cidr;
        my $row = _new_row(
            ip            => $cidr,
            resourceGroup => _rg($px->{id}),
            location      => $px->{location} // '',
            id            => $px->{id} // '',
            version       => $px->{properties}{publicIPAddressVersion} // '',
        );
        _tag($row, 'public', 'prefix');
        _att($row, 'prefix', $px->{name} // '');
        my $nat = $state->{prefix_nat}{ lc($px->{id} // '') } // '';
        if (!length $nat) {
            my ($type, $name) = _type_name(_ref($px->{properties}{natGateway}));
            $nat = $name if $type eq 'natgateways';
        }
        if (length $nat) {
            _tag($row, 'nat');
            _att($row, 'nat', $nat);
        }
        _put($state->{pfx}, lc($cidr) . "\0" . lc($px->{id} // ''), $row);
    }
}

sub _frontend_private {
    my ($state, $props, $owner, $cfg, $tag, $name) = @_;
    my $addr = $props->{privateIPAddress} // '';
    return unless length $addr;
    my $row = _new_row(
        ip            => $addr,
        resourceGroup => _rg($owner->{id}),
        location      => $owner->{location} // '',
        id            => (ref $cfg eq 'HASH' ? ($cfg->{id} // '') : '') || $owner->{id} || '',
        version       => $props->{privateIPAddressVersion} // '',
    );
    _tag($row, 'private', $tag);
    _att($row, $tag, $name);
    my $subnet = _ref($props->{subnet});
    my $owner_id = (ref $cfg eq 'HASH' ? ($cfg->{id} // '') : '') || $owner->{id} || '';
    _put($state->{priv}, _priv_key($addr, $subnet, $owner_id), $row);
}

sub _apply_target {
    my ($state, $row, $id) = @_;
    my ($type, $name) = _type_name($id);
    return unless length $type;
    if ($type eq 'networkinterfaces') {
        my $nic_id = _nic_id($id);
        my $nic = $state->{nic_by_id}{ lc $nic_id };
        if ($nic) {
            _copy_nic($state, $row, $nic, $id);
        } elsif (!length($row->{nic} // '') && length $name) {
            $row->{nic} = $name;
        }
        return;
    }
    my $tag = $TYPE_TAG{$type} or return;
    _tag($row, $tag);
    _att($row, $tag, $name);
}

# Public address on a NIC inherits the NIC's VM, load balancer, application
# gateway, and private endpoint. It does not inherit the subnet NAT gateway.
sub _copy_nic {
    my ($state, $row, $nic, $ipconfig_id) = @_;
    $row->{nic} = $nic->{name} if length($nic->{name} // '') && !length($row->{nic} // '');
    my $vm = _vm_name(_ref($nic->{properties}{virtualMachine}));
    if (length $vm && !length($row->{vm} // '')) {
        $row->{vm} = $vm;
    }
    _tag($row, 'vm') if length($row->{vm} // '');
    my $pe = $state->{pe_by_nic}{ lc($nic->{id} // '') } // '';
    if (!length $pe) {
        my ($type, $name) = _type_name(_ref($nic->{properties}{privateEndpoint}));
        $pe = $name if $type eq 'privateendpoints';
    }
    if (length $pe) {
        _tag($row, 'pe');
        _att($row, 'pe', $pe);
    }
    for my $ipc (_ipconfigs($nic, $ipconfig_id)) {
        my $ip = $ipc->{properties} // {};
        _tag_ids($row, 'lb', $ip->{loadBalancerBackendAddressPools});
        _tag_ids($row, 'lb', $ip->{loadBalancerInboundNatRules});
        _tag_ids($row, 'appgw', $ip->{applicationGatewayBackendAddressPools});
    }
}

sub _ipconfigs {
    my ($nic, $want) = @_;
    my @all = grep { ref $_ eq 'HASH' } @{ $nic->{properties}{ipConfigurations} // [] };
    return @all unless length($want // '');
    my @hit = grep { lc($_->{id} // '') eq lc $want } @all;
    return @hit if @hit;
    return @all;
}

sub _tag_ids {
    my ($row, $tag, $list) = @_;
    return unless ref $list eq 'ARRAY';
    for my $item (@$list) {
        my ($type, $name) = _type_name(_ref($item));
        next unless length $name;
        my $got = $TYPE_TAG{$type} // '';
        next unless $got eq $tag;
        _tag($row, $tag);
        _att($row, $tag, $name);
    }
}

sub _ensure_public {
    my ($state, $ip, %f) = @_;
    return unless defined $ip && length $ip;
    my $row = _new_row(%f, ip => $ip);
    _tag($row, 'public');
    my $key = lc $ip;
    if (my $have = $state->{pub}{$key}) {
        $row = _merge($have, $row);
    } else {
        $state->{pub}{$key} = $row;
    }
    _bind_pip($state, $row->{id}, $row);
    return $row;
}

sub _tag_pip {
    my ($state, $pip_id, $tag, $name) = @_;
    return unless length($pip_id // '');
    my $row = $state->{by_pip}{ lc $pip_id } or return;
    _tag($row, $tag);
    _att($row, $tag, $name);
    return $row;
}

sub _bind_pip {
    my ($state, $pip_id, $row) = @_;
    return unless length($pip_id // '') && $row;
    return unless $pip_id =~ /publicIPAddresses/i;
    $state->{by_pip}{ lc $pip_id } = $row;
}

sub _put {
    my ($bucket, $key, $row) = @_;
    if (my $have = $bucket->{$key}) {
        return _merge($have, $row);
    }
    $bucket->{$key} = $row;
    return $row;
}

sub _new_row {
    my (%f) = @_;
    return {
        ip            => $f{ip} // '',
        nic           => $f{nic} // '',
        vm            => $f{vm} // '',
        resourceGroup => $f{resourceGroup} // '',
        location      => $f{location} // '',
        id            => $f{id} // '',
        version       => $f{version} // '',
        _inc          => {},
        _att          => {},
    };
}

sub _merge {
    my ($dst, $src) = @_;
    return $dst unless ref $src eq 'HASH';
    if (!length($dst->{nic} // '') && length($src->{nic} // '')) {
        $dst->{nic} = $src->{nic};
        $dst->{vm} = $src->{vm} if length($src->{vm} // '');
        for my $k (qw(resourceGroup location id version)) {
            $dst->{$k} = $src->{$k} if length($src->{$k} // '');
        }
    }
    for my $k (qw(nic vm resourceGroup location id version)) {
        $dst->{$k} = $src->{$k}
            if !length($dst->{$k} // '') && length($src->{$k} // '');
    }
    if (ref $src->{_inc} eq 'HASH') {
        $dst->{_inc}{$_} = 1 for keys %{ $src->{_inc} };
    }
    if (ref $src->{_att} eq 'HASH') {
        $dst->{_att}{$_} = 1 for keys %{ $src->{_att} };
    }
    return $dst;
}

sub _tag {
    my ($row, @tags) = @_;
    $row->{_inc}{$_} = 1 for grep { length($_ // '') } @tags;
}

sub _att {
    my ($row, $kind, $name) = @_;
    return unless length($kind // '') && length($name // '');
    $row->{_att}{"$kind:$name"} = 1;
}

sub _finish {
    my ($row) = @_;
    my $ver = $row->{version} // '';
    if (!length $ver) {
        $ver = ($row->{ip} // '') =~ /:/ ? 'IPv6' : 'IPv4';
    }
    return {
        ip            => $row->{ip} // '',
        nic           => $row->{nic} // '',
        vm            => $row->{vm} // '',
        resourceGroup => $row->{resourceGroup} // '',
        location      => $row->{location} // '',
        id            => $row->{id} // '',
        version       => $ver,
        attached      => _attached_list($row->{_att}),
        includes      => [ grep { $row->{_inc}{$_} } @TOKENS ],
    };
}

sub _attached_list {
    my ($set) = @_;
    $set = {} unless ref $set eq 'HASH';
    return [ sort {
        my ($ak, $an) = split /:/, $a, 2;
        my ($bk, $bn) = split /:/, $b, 2;
        ($ATTACH_RANK{$ak} // 99) <=> ($ATTACH_RANK{$bk} // 99)
            || lc($an // '') cmp lc($bn // '')
            || $a cmp $b
    } keys %$set ];
}

sub _filter {
    my ($rows, $include) = @_;
    return $rows unless $include && @$include;
    my %want = map { $_ => 1 } @$include;
    return [ grep {
        my $hit = 0;
        for my $t (@{ $_->{includes} // [] }) {
            $hit = 1 if $want{$t};
        }
        $hit;
    } @$rows ];
}

sub _priv_key {
    my ($ip, $subnet, $owner) = @_;
    my $scope = length($subnet // '') ? lc $subnet : lc($owner // '');
    return lc($ip // '') . "\0" . $scope;
}

sub _ref {
    my ($node) = @_;
    return '' unless ref $node eq 'HASH';
    return $node->{id} // '';
}

sub _rg {
    my ($id) = @_;
    return Azure::Network::NIC::resource_group_from_id($id // '');
}

sub _type_name {
    my ($id) = @_;
    return ('', '') unless defined $id && length $id;
    return ('', '') unless $id =~ m{/providers/[^/]+/([^/]+)/([^/]+)}i;
    return (lc $1, $2);
}

sub _nic_id {
    my ($id) = @_;
    return '' unless defined $id && $id =~ m{\A(.*/networkInterfaces/[^/]+)}i;
    return $1;
}

sub _vm_name {
    my ($id) = @_;
    return '' unless defined $id && $id =~ m{/virtualMachines/([^/]+)}i;
    return $1;
}

sub _cell {
    my ($v) = @_;
    return (defined $v && length $v) ? $v : '-';
}

sub _ip_sort_key {
    my ($ip) = @_;
    my ($addr, $mask) = split m{/}, ($ip // ''), 2;
    $mask = '' unless defined $mask;
    if ($addr =~ /\A(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})\z/) {
        my $bits = length $mask ? ($mask + 0) : 32;
        return pack('C*', 4, $1, $2, $3, $4, $bits);
    }
    my $v6 = _expand_v6($addr);
    if (defined $v6) {
        my $bits = length $mask ? ($mask + 0) : 128;
        return pack('C', 6) . $v6 . pack('C', $bits);
    }
    return pack('C', 9) . ($addr // '');
}

sub _expand_v6 {
    my ($addr) = @_;
    return undef unless defined $addr && $addr =~ /:/ && $addr !~ /\./;
    my @g;
    if ($addr =~ /::/) {
        return undef if $addr =~ /::.*::/;
        my ($h, $t) = $addr =~ /\A(.*?)::(.*)\z/;
        my @h = ($h // '') eq '' ? () : split /:/, $h;
        my @t = ($t // '') eq '' ? () : split /:/, $t;
        my $n = 8 - @h - @t;
        return undef if $n < 0;
        @g = (@h, ('0') x $n, @t);
    } else {
        @g = split /:/, $addr;
    }
    return undef unless @g == 8;
    my $bin = '';
    for my $g (@g) {
        return undef unless defined $g && $g =~ /\A[0-9A-Fa-f]{1,4}\z/;
        $bin .= pack('n', hex $g);
    }
    return $bin;
}

1;
