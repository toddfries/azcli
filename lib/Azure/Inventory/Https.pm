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

package Azure::Inventory::Https;
use strict;
use warnings;
use Azure::Diff::NSG;
use Azure::Network::NIC;
use Azure::Network::NSG;
use Azure::Network::Read;
use Azure::Network::VNet;
use Azure::Storage::Account;
use Azure::Text;
use Carp qw(croak);
use URI;

# Subscription inventory for TLS connect targets and for NSG rules that
# allow inbound port 443 to a VM. Pure row builders take documents the
# caller already fetched. walk() only GETs.

sub port_includes {
    my ($spec, $port) = @_;
    return 0 unless defined $spec && length $spec;
    return 0 unless defined $port && $port =~ /^\d+$/;
    return 1 if $spec eq '*';
    if ($spec =~ /\A(\d+)\z/) {
        return $1 == $port;
    }
    if ($spec =~ /\A(\d+)-(\d+)\z/) {
        return $port >= $1 && $port <= $2;
    }
    return 0;
}

# Allow, inbound, Tcp or Udp or *, and a destination port spec that covers $port.
sub rule_allows_port {
    my ($rule, $port) = @_;
    $port //= 443;
    my $n = Azure::Diff::NSG::normalize_rule($rule);
    return 0 unless $n;
    return 0 unless lc($n->{direction} // '') eq 'inbound';
    return 0 unless lc($n->{access} // '') eq 'allow';
    my $proto = uc($n->{protocol} // '*');
    return 0 unless $proto eq '*' || $proto eq 'TCP' || $proto eq 'UDP';
    for my $range (@{ $n->{destinationPortRanges} // [] }) {
        return 1 if port_includes($range, $port);
    }
    return 0;
}

sub _rg {
    my ($id) = @_;
    return '' unless defined $id && $id =~ m{/resourceGroups/([^/]+)}i;
    return $1;
}

sub _base {
    my ($id) = @_;
    return '' unless defined $id && length $id;
    $id =~ s{.*/}{};
    return $id;
}

sub _https {
    my ($url) = @_;
    return () unless defined $url && length $url;
    my $u = eval { URI->new($url) };
    return () unless $u && lc($u->scheme // '') eq 'https';
    my $host = $u->host // '';
    return () unless length $host;
    return (host => $host, port => $u->port . '');
}

sub _csv {
    my ($items) = @_;
    return '' unless ref $items eq 'ARRAY' && @$items;
    return join(',', @$items);
}

sub _blank {
    return {
        kind => '',
        name => '',
        host => '',
        ip => '',
        port => '',
        scope => '',
        minTls => '',
        subnet => '',
        vnet => '',
        resourceGroup => '',
        id => '',
        group => '',
        target => '',
        locations => '',
    };
}

sub _private_links {
    my ($pe) = @_;
    return () unless ref $pe eq 'HASH';
    my $p = $pe->{properties} // {};
    my $target = '';
    my @groups;
    for my $conn (
        @{ $p->{privateLinkServiceConnections} // [] },
        @{ $p->{manualPrivateLinkServiceConnections} // [] },
    ) {
        next unless ref $conn eq 'HASH';
        my $cp = ref $conn->{properties} eq 'HASH' ? $conn->{properties} : $conn;
        my $id = $cp->{privateLinkServiceId} // '';
        $target = $id if length $id;
        if (ref $cp->{groupIds} eq 'ARRAY') {
            push @groups, grep { defined && length } @{ $cp->{groupIds} };
        }
    }
    my @ips;
    for my $ipc (@{ $p->{ipConfigurations} // [] }) {
        next unless ref $ipc eq 'HASH';
        my $ip = ref $ipc->{properties} eq 'HASH' ? $ipc->{properties} : {};
        my $addr = $ip->{privateIPAddress} // '';
        next unless length $addr;
        push @ips, { group => $ip->{groupId} // '', ip => $addr };
    }
    my %host_for;
    my $have_ip = @ips;
    for my $dns (@{ $p->{customDnsConfigs} // [] }) {
        next unless ref $dns eq 'HASH';
        my $fqdn = $dns->{fqdn} // '';
        next unless length $fqdn;
        my $addrs = ref $dns->{ipAddresses} eq 'ARRAY' ? $dns->{ipAddresses} : [];
        if (!@$addrs) {
            $host_for{''} = $fqdn;
            next;
        }
        for my $addr (@$addrs) {
            next unless defined $addr && length $addr;
            $host_for{$addr} = $fqdn;
            push @ips, { group => '', ip => $addr } unless $have_ip;
        }
    }
    @groups = ('') unless @groups;
    if (@groups == 1 && length $groups[0]) {
        for my $row (@ips) {
            $row->{group} = $groups[0] unless length $row->{group};
        }
    }
    my $subnet = _base($p->{subnet}{id}) if ref $p->{subnet} eq 'HASH';
    $subnet //= '';
    my @out;
    if (!@ips) {
        for my $g (@groups) {
            push @out, {
                pe => $pe, target => $target, group => $g,
                ip => '', host => $host_for{''} // '', subnet => $subnet,
            };
        }
        return @out;
    }
    my $grouped = grep { length $_->{group} } @ips;
    if (!$grouped && @groups > 1 && @groups == @ips) {
        for my $i (0 .. $#ips) {
            push @out, {
                pe => $pe, target => $target, group => $groups[$i],
                ip => $ips[$i]{ip},
                host => $host_for{ $ips[$i]{ip} } // $host_for{''} // '',
                subnet => $subnet,
            };
        }
        return @out;
    }
    for my $row (@ips) {
        my $g = length $row->{group} ? $row->{group} : ($groups[0] // '');
        push @out, {
            pe => $pe, target => $target, group => $g, ip => $row->{ip},
            host => $host_for{ $row->{ip} } // $host_for{''} // '',
            subnet => $subnet,
        };
    }
    return @out;
}

sub _storage_rows {
    my ($accounts, $links, $used) = @_;
    my @rows;
    for my $acct (@{ $accounts // [] }) {
        next unless ref $acct eq 'HASH';
        my $props = $acct->{properties} // {};
        my $min = $props->{minimumTlsVersion} // '';
        my $rg = _rg($acct->{id});
        my %seen_host;
        for my $which (qw(primaryEndpoints secondaryEndpoints)) {
            my $eps = $props->{$which};
            next unless ref $eps eq 'HASH';
            for my $group (sort keys %$eps) {
                my %hp = _https($eps->{$group});
                next unless $hp{host};
                my $dedupe = lc($acct->{id} // '') . '|' . $which . '|' . $group . '|' . $hp{host};
                next if $seen_host{$dedupe}++;
                my $row = _blank();
                $row->{kind} = $group;
                $row->{name} = $acct->{name} // '';
                $row->{host} = $hp{host};
                $row->{port} = $hp{port};
                $row->{scope} = 'public';
                $row->{minTls} = $min;
                $row->{resourceGroup} = $rg;
                $row->{id} = $acct->{id} // '';
                $row->{group} = $group;
                $row->{target} = $which eq 'primaryEndpoints' ? 'primary' : 'secondary';
                push @rows, $row;
                next unless $which eq 'primaryEndpoints';
                for my $link (@$links) {
                    next unless lc($link->{target} // '') eq lc($acct->{id} // '');
                    next unless lc($link->{group} // '') eq lc $group;
                    my $priv = _blank();
                    $priv->{kind} = $group;
                    $priv->{name} = $acct->{name} // '';
                    $priv->{host} = length($link->{host} // '') ? $link->{host} : $hp{host};
                    $priv->{ip} = $link->{ip} // '';
                    $priv->{port} = $hp{port};
                    $priv->{scope} = 'private';
                    $priv->{minTls} = $min;
                    $priv->{subnet} = $link->{subnet} // '';
                    $priv->{resourceGroup} = _rg($link->{pe}{id});
                    $priv->{id} = $link->{pe}{id} // '';
                    $priv->{group} = $group;
                    $priv->{target} = $acct->{id} // '';
                    push @rows, $priv;
                    $used->{ _link_key($link) } = 1;
                }
            }
        }
        my $custom = $props->{customDomain};
        $custom = $custom->{name} if ref $custom eq 'HASH';
        if (defined $custom && length $custom) {
            my $row = _blank();
            $row->{kind} = 'custom-domain';
            $row->{name} = $acct->{name} // '';
            $row->{host} = $custom;
            $row->{port} = '443';
            $row->{scope} = 'public';
            $row->{minTls} = $min;
            $row->{resourceGroup} = $rg;
            $row->{id} = $acct->{id} // '';
            $row->{group} = 'blob';
            push @rows, $row;
        }
    }
    return @rows;
}

sub _link_key {
    my ($link) = @_;
    return join('|',
        lc($link->{pe}{id} // ''),
        lc($link->{group} // ''),
        $link->{ip} // '',
    );
}

sub _service_rows {
    my ($vnets) = @_;
    my @rows;
    my %seen;
    for my $vnet (@{ $vnets // [] }) {
        next unless ref $vnet eq 'HASH';
        for my $sn (@{ $vnet->{properties}{subnets} // [] }) {
            next unless ref $sn eq 'HASH';
            my $eps = $sn->{properties}{serviceEndpoints};
            next unless ref $eps eq 'ARRAY';
            for my $se (@$eps) {
                next unless ref $se eq 'HASH';
                my $svc = $se->{service} // '';
                next unless length $svc;
                my $key = lc($sn->{id} // $sn->{name} // '') . '|' . lc $svc;
                next if $seen{$key}++;
                my $locs = ref $se->{locations} eq 'ARRAY' ? $se->{locations} : [];
                my $row = _blank();
                $row->{kind} = 'service-endpoint';
                $row->{name} = $svc;
                $row->{scope} = 'service';
                $row->{subnet} = $sn->{name} // _base($sn->{id});
                $row->{vnet} = $vnet->{name} // '';
                $row->{resourceGroup} = _rg($vnet->{id});
                $row->{id} = $sn->{id} // '';
                $row->{group} = $svc;
                $row->{locations} = _csv($locs);
                push @rows, $row;
            }
        }
    }
    return @rows;
}

sub _appgw_rows {
    my ($appgws, $pip_by) = @_;
    my @rows;
    for my $gw (@{ $appgws // [] }) {
        next unless ref $gw eq 'HASH';
        my $p = $gw->{properties} // {};
        my $min = '';
        if (ref $p->{sslPolicy} eq 'HASH') {
            $min = $p->{sslPolicy}{minProtocolVersion} // $p->{sslPolicy}{policyName} // '';
        }
        my %fe_by;
        for my $fe (@{ $p->{frontendIPConfigurations} // [] }) {
            next unless ref $fe eq 'HASH' && length($fe->{id} // '');
            $fe_by{ lc $fe->{id} } = $fe;
        }
        my %port_by;
        for my $fp (@{ $p->{frontendPorts} // [] }) {
            next unless ref $fp eq 'HASH' && length($fp->{id} // '');
            my $n = $fp->{properties}{port};
            $port_by{ lc $fp->{id} } = defined $n ? "$n" : '';
        }
        for my $ls (@{ $p->{httpListeners} // [] }) {
            next unless ref $ls eq 'HASH';
            my $lp = $ls->{properties} // {};
            next unless lc($lp->{protocol} // '') eq 'https';
            my $fe_id = ref $lp->{frontendIPConfiguration} eq 'HASH'
                ? ($lp->{frontendIPConfiguration}{id} // '') : '';
            my $fe = $fe_by{ lc $fe_id };
            my $fep = ref $fe eq 'HASH' ? ($fe->{properties} // {}) : {};
            my $ip = $fep->{privateIPAddress} // '';
            my $scope = length $ip ? 'private' : 'public';
            if (!length $ip && ref $fep->{publicIPAddress} eq 'HASH') {
                my $pip = $pip_by->{ lc($fep->{publicIPAddress}{id} // '') };
                $ip = $pip->{properties}{ipAddress} // '' if ref $pip eq 'HASH';
            }
            my $port_id = ref $lp->{frontendPort} eq 'HASH' ? ($lp->{frontendPort}{id} // '') : '';
            my $port = $port_by{ lc $port_id } // '443';
            $port = '443' unless length $port;
            my $host = $lp->{hostName} // '';
            if (!length $host && ref $lp->{hostNames} eq 'ARRAY' && @{ $lp->{hostNames} }) {
                $host = $lp->{hostNames}[0] // '';
            }
            my $row = _blank();
            $row->{kind} = 'appgw';
            $row->{name} = $gw->{name} // '';
            $row->{host} = $host;
            $row->{ip} = $ip;
            $row->{port} = $port;
            $row->{scope} = $scope;
            $row->{minTls} = $min;
            $row->{resourceGroup} = _rg($gw->{id});
            $row->{id} = $gw->{id} // '';
            $row->{group} = $ls->{name} // '';
            push @rows, $row;
        }
    }
    return @rows;
}

sub _leftover_private_rows {
    my ($links, $used) = @_;
    my @rows;
    for my $link (@$links) {
        next if $used->{ _link_key($link) };
        my $pe = $link->{pe};
        my $row = _blank();
        $row->{kind} = 'private-endpoint';
        $row->{name} = $pe->{name} // '';
        $row->{host} = $link->{host} // '';
        $row->{ip} = $link->{ip} // '';
        $row->{port} = '443';
        $row->{scope} = 'private';
        $row->{subnet} = $link->{subnet} // '';
        $row->{resourceGroup} = _rg($pe->{id});
        $row->{id} = $pe->{id} // '';
        $row->{group} = $link->{group} // '';
        $row->{target} = $link->{target} // '';
        push @rows, $row;
    }
    return @rows;
}

sub endpoint_rows {
    my (%in) = @_;
    my @links;
    for my $pe (@{ $in{private_endpoints} // [] }) {
        push @links, _private_links($pe);
    }
    my %pip = map {
        ref $_ eq 'HASH' && length($_->{id} // '') ? (lc $_->{id} => $_) : ()
    } @{ $in{public_ips} // [] };
    my %used;
    my @rows = (
        _storage_rows($in{accounts}, \@links, \%used),
        _service_rows($in{vnets}),
        _appgw_rows($in{appgws}, \%pip),
        _leftover_private_rows(\@links, \%used),
    );
    @rows = sort {
        ($a->{kind} // '') cmp ($b->{kind} // '')
            || ($a->{name} // '') cmp ($b->{name} // '')
            || ($a->{host} // '') cmp ($b->{host} // '')
            || ($a->{ip} // '') cmp ($b->{ip} // '')
            || ($a->{scope} // '') cmp ($b->{scope} // '')
    } @rows;
    return \@rows;
}

sub _rule_side {
    my ($rule, $side) = @_;
    my $n = Azure::Diff::NSG::normalize_rule($rule) // {};
    my $prefs = $side eq 'source' ? 'sourceAddressPrefixes' : 'destinationAddressPrefixes';
    my $asg = $side eq 'source' ? 'sourceAsgs' : 'destAsgs';
    my $text = _csv($n->{$prefs});
    $text = _csv($n->{$asg}) unless length $text;
    my $ports = $side eq 'source' ? 'sourcePortRanges' : 'destinationPortRanges';
    return ($text, _csv($n->{$ports}), uc($n->{protocol} // ''));
}

sub nsg_rows {
    my (%in) = @_;
    my %nsg_by = map {
        ref $_ eq 'HASH' && length($_->{id} // '') ? (lc $_->{id} => $_) : ()
    } @{ $in{nsgs} // [] };
    my %subnet_by;
    for my $vnet (@{ $in{vnets} // [] }) {
        next unless ref $vnet eq 'HASH';
        for my $sn (@{ $vnet->{properties}{subnets} // [] }) {
            next unless ref $sn eq 'HASH' && length($sn->{id} // '');
            $subnet_by{ lc $sn->{id} } = $sn;
        }
    }
    my @rows;
    my %seen;
    for my $nic (@{ $in{nics} // [] }) {
        next unless ref $nic eq 'HASH';
        my $np = $nic->{properties} // {};
        my $vm_id = ref $np->{virtualMachine} eq 'HASH' ? ($np->{virtualMachine}{id} // '') : '';
        next unless length $vm_id;
        my @attach;
        if (ref $np->{networkSecurityGroup} eq 'HASH' && length($np->{networkSecurityGroup}{id} // '')) {
            push @attach, { id => $np->{networkSecurityGroup}{id}, where => 'nic', subnet => '' };
        }
        my %subnet_once;
        for my $ipc (@{ $np->{ipConfigurations} // [] }) {
            next unless ref $ipc eq 'HASH';
            my $ipp = $ipc->{properties} // {};
            my $sid = ref $ipp->{subnet} eq 'HASH' ? ($ipp->{subnet}{id} // '') : '';
            next unless length $sid;
            next if $subnet_once{ lc $sid }++;
            my $sn = $subnet_by{ lc $sid } or next;
            my $nid = ref $sn->{properties}{networkSecurityGroup} eq 'HASH'
                ? ($sn->{properties}{networkSecurityGroup}{id} // '') : '';
            next unless length $nid;
            push @attach, { id => $nid, where => 'subnet', subnet => $sn->{name} // _base($sid) };
        }
        for my $at (@attach) {
            my $nsg = $nsg_by{ lc $at->{id} } or next;
            for my $kind (qw(custom default)) {
                my $slot = $kind eq 'custom' ? 'securityRules' : 'defaultSecurityRules';
                for my $rule (@{ $nsg->{properties}{$slot} // [] }) {
                    next unless rule_allows_port($rule, 443);
                    my $rname = $rule->{name} // '';
                    my $key = join('|', lc $vm_id, lc($nic->{id} // ''), lc $at->{id}, $at->{where}, $kind, lc $rname);
                    next if $seen{$key}++;
                    my ($source, undef, $proto) = _rule_side($rule, 'source');
                    my ($dest, $ports) = _rule_side($rule, 'destination');
                    my $pri = $rule->{properties}{priority};
                    push @rows, {
                        vm => _base($vm_id),
                        vmId => $vm_id,
                        nic => $nic->{name} // '',
                        nicId => $nic->{id} // '',
                        nsg => $nsg->{name} // _base($at->{id}),
                        nsgId => $nsg->{id} // $at->{id},
                        attached => $at->{where},
                        subnet => $at->{subnet},
                        rule => $rname,
                        kind => $kind,
                        priority => $pri,
                        protocol => $proto,
                        source => $source,
                        dest => $dest,
                        destPort => $ports,
                        resourceGroup => _rg($nsg->{id}),
                    };
                }
            }
        }
    }
    @rows = sort {
        ($a->{vm} // '') cmp ($b->{vm} // '')
            || ($a->{nic} // '') cmp ($b->{nic} // '')
            || ($a->{attached} // '') cmp ($b->{attached} // '')
            || (($a->{priority} // 1e9) <=> ($b->{priority} // 1e9))
            || ($a->{rule} // '') cmp ($b->{rule} // '')
    } @rows;
    return \@rows;
}

sub rows {
    my (%in) = @_;
    return {
        endpoints => endpoint_rows(%in),
        nsg => nsg_rows(%in),
    };
}

sub walk {
    my ($token, $sub) = @_;
    croak "subscription required" unless defined $sub && length $sub;
    my $accounts = Azure::Storage::Account::list_subscription($token, $sub);
    my $vnets = Azure::Network::VNet::list_subscription($token, $sub);
    my $pes = Azure::Network::Read::list($token, $sub, 'private-endpoint');
    my $appgws = Azure::Network::Read::list($token, $sub, 'appgw');
    my $pips = Azure::Network::Read::list($token, $sub, 'public-ip');
    my $nsgs = Azure::Network::NSG::list_subscription($token, $sub);
    my $nics = Azure::Network::NIC::list_subscription($token, $sub);
    return rows(
        accounts => $accounts,
        vnets => $vnets,
        private_endpoints => $pes,
        appgws => $appgws,
        public_ips => $pips,
        nsgs => $nsgs,
        nics => $nics,
    );
}

sub format_text {
    my ($report) = @_;
    $report = {} unless ref $report eq 'HASH';
    my $eps = $report->{endpoints} // [];
    my $rules = $report->{nsg} // [];
    my $e = Azure::Text::table(
        header => [qw(KIND NAME HOST IP PORT SCOPE MIN_TLS SUBNET RG)],
        rows => [ map { [
            $_->{kind} // '', $_->{name} // '', $_->{host} // '', $_->{ip} // '',
            $_->{port} // '', $_->{scope} // '', $_->{minTls} // '',
            $_->{subnet} // '', $_->{resourceGroup} // '',
        ] } @$eps ],
    );
    my $n = Azure::Text::table(
        header => [qw(VM NIC ATTACHED NSG RULE KIND PRI PROTO SOURCE PORT)],
        rows => [ map { [
            $_->{vm} // '', $_->{nic} // '', $_->{attached} // '', $_->{nsg} // '',
            $_->{rule} // '', $_->{kind} // '', $_->{priority} // '',
            $_->{protocol} // '', $_->{source} // '', $_->{destPort} // '',
        ] } @$rules ],
    );
    return "ENDPOINTS\n$e\nNSG\n$n";
}

1;
