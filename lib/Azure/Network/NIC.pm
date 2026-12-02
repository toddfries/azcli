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

package Azure::Network::NIC;
use strict;
use warnings;
use Azure::Http;
use Azure::Arm;
use Carp qw(croak);

our $API = '2023-09-01';

sub list_subscription {
    my ($token, $sub) = @_;
    croak "subscription required" unless $sub;
    my $url = "https://management.azure.com/subscriptions/$sub/providers/Microsoft.Network/networkInterfaces?api-version=$API";
    return Azure::Http::get_all_pages($url, $token);
}

sub list_rg {
    my ($token, $sub, $rg) = @_;
    croak "subscription required" unless $sub;
    croak "resource group required" unless $rg;
    my $url = "https://management.azure.com/subscriptions/$sub/resourceGroups/$rg/providers/Microsoft.Network/networkInterfaces?api-version=$API";
    return Azure::Http::get_all_pages($url, $token);
}

sub get {
    my ($token, $sub, $rg, $name) = @_;
    croak "subscription required" unless $sub;
    croak "resource group required" unless $rg;
    croak "name required" unless $name;
    my $url = "https://management.azure.com/subscriptions/$sub/resourceGroups/$rg/providers/Microsoft.Network/networkInterfaces/$name?api-version=$API";
    return Azure::Http::get_json($url, $token);
}

sub filter_location {
    my ($nics, $location) = @_;
    return $nics unless defined $location && length $location;
    my $want = lc $location;
    $want =~ s/\s+//g;
    return [ grep { my $l = lc($_->{location} // ''); $l =~ s/\s+//g; $l eq $want } @$nics ];
}

sub resource_group_from_id {
    my ($id) = @_;
    return '' unless defined $id && length $id;
    if ($id =~ m{/resourceGroups/([^/]+)/}i) {
        return $1;
    }
    return '';
}

sub basename_from_id {
    my ($id) = @_;
    return '' unless defined $id && length $id;
    $id =~ s{.*/}{};
    return $id;
}

# Case-insensitive index by full ARM resource id.
sub index_by_id {
    my ($list) = @_;
    my %by;
    for my $nic (@{ $list // [] }) {
        next unless $nic && ref $nic eq 'HASH';
        my $id = $nic->{id} // next;
        $by{ lc $id } = $nic;
    }
    return \%by;
}

sub mac_canon {
    my ($mac) = @_;
    return '' unless defined $mac && length $mac;
    my $c = uc $mac;
    $c =~ s/[:-]//g;
    return $c;
}

sub slim {
    my ($nic) = @_;
    return undef unless $nic && ref $nic eq 'HASH';
    my $p = $nic->{properties} // {};
    my $vm_id = '';
    if (ref $p->{virtualMachine} eq 'HASH') {
        $vm_id = $p->{virtualMachine}{id} // '';
    }
    my $nsg = '';
    if (ref $p->{networkSecurityGroup} eq 'HASH') {
        $nsg = basename_from_id($p->{networkSecurityGroup}{id});
    }
    my @ips;
    for my $ipc (@{ $p->{ipConfigurations} // [] }) {
        next unless ref $ipc eq 'HASH';
        my $ip = $ipc->{properties} // {};
        my $subnet = '';
        $subnet = basename_from_id($ip->{subnet}{id}) if ref $ip->{subnet} eq 'HASH';
        my $pip = '';
        $pip = basename_from_id($ip->{publicIPAddress}{id}) if ref $ip->{publicIPAddress} eq 'HASH';
        push @ips, {
            name     => $ipc->{name} // '',
            primary  => $ip->{primary} ? 1 : 0,
            privateIP => $ip->{privateIPAddress} // '',
            alloc    => $ip->{privateIPAllocationMethod} // '',
            subnet   => $subnet,
            publicIP => $pip,
        };
    }
    @ips = sort { ($b->{primary} <=> $a->{primary}) || ($a->{name} cmp $b->{name}) } @ips;
    my $mac = $p->{macAddress} // '';
    return {
        name          => $nic->{name} // '',
        location      => $nic->{location} // '',
        resourceGroup => resource_group_from_id($nic->{id} // ''),
        id            => $nic->{id} // '',
        macAddress    => $mac,
        macCanon      => mac_canon($mac),
        primary       => $p->{primary} ? 1 : 0,
        enableIPForwarding => $p->{enableIPForwarding} ? 1 : 0,
        enableAcceleratedNetworking => $p->{enableAcceleratedNetworking} ? 1 : 0,
        networkSecurityGroup => $nsg,
        virtualMachine => basename_from_id($vm_id),
        virtualMachineId => $vm_id,
        provisioningState => $p->{provisioningState} // '',
        ipConfigurations => \@ips,
        privateIPs => [ map { $_->{privateIP} } grep { length $_->{privateIP} } @ips ],
    };
}

sub format_text {
    my ($nics, %opt) = @_;
    require Azure::Text;
    $nics = [] unless ref $nics eq 'ARRAY';
    my @out;
    push @out, $opt{title} if $opt{title};
    if (!@$nics) {
        push @out, '(none)';
        return join("\n", @out) . "\n";
    }
    my @rows = map {
        my $s = exists $_->{macCanon} ? $_ : slim($_);
        [
            $s->{name} // '?',
            $s->{macAddress} || '-',
            $s->{macCanon} || '-',
            ($s->{primary} ? 'yes' : 'no'),
            join(',', @{ $s->{privateIPs} // [] }) || '-',
            $s->{virtualMachine} || '-',
            $s->{networkSecurityGroup} || '-',
            $s->{resourceGroup} // '?',
            $s->{location} // '?',
            $s->{provisioningState} || '-',
        ]
    } @$nics;
    push @out, Azure::Text::table_lines(
        header => [qw(NAME MAC MAC_CANON PRIMARY PRIVATE_IPS VM NSG RG LOCATION PROV)],
        rows   => \@rows,
    );
    return join("\n", @out) . "\n";
}

sub create_body {
    my (%o) = @_;
    croak "location required" unless defined $o{location} && length $o{location};
    croak "subnet_id required" unless defined $o{subnet_id} && length $o{subnet_id};
    my $ip_props = {
        subnet => { id => $o{subnet_id} },
        privateIPAllocationMethod => $o{private_alloc} // 'Dynamic',
        primary => \1,
    };
    $ip_props->{publicIPAddress} = { id => $o{public_ip_id} }
        if defined $o{public_ip_id} && length $o{public_ip_id};
    my $props = {
        ipConfigurations => [ {
            name => 'ipconfig1',
            properties => $ip_props,
        } ],
    };
    $props->{networkSecurityGroup} = { id => $o{nsg_id} }
        if defined $o{nsg_id} && length $o{nsg_id};
    return { location => $o{location}, properties => $props };
}

sub put {
    my ($token, $sub, $rg, $name, $body, %opt) = @_;
    croak "subscription required" unless $sub;
    croak "resource group required" unless $rg;
    croak "name required" unless $name;
    my $url = "https://management.azure.com/subscriptions/$sub/resourceGroups/$rg/providers/Microsoft.Network/networkInterfaces/$name?api-version=$API";
    my $resp = Azure::Http::put_json($url, $token, $body);
    return Azure::Arm::wait_lro($resp, $token, follow => $url, timeout => $opt{timeout}, interval => $opt{interval});
}

sub remove {
    my ($token, $sub, $rg, $name, %opt) = @_;
    croak "subscription required" unless $sub;
    croak "resource group required" unless $rg;
    croak "name required" unless $name;
    my $url = "https://management.azure.com/subscriptions/$sub/resourceGroups/$rg/providers/Microsoft.Network/networkInterfaces/$name?api-version=$API";
    my $resp = Azure::Http::delete_json($url, $token);
    my $body = Azure::Arm::wait_lro($resp, $token, timeout => $opt{timeout}, interval => $opt{interval});
    return $body // { status => 'Succeeded' };
}

1;
