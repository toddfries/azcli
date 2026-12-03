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

package Azure::Compute::Related;
use strict;
use warnings;
use Azure::Arm;
use Azure::Compute::Disk;
use Azure::Compute::RestorePoint;
use Azure::Compute::Snapshot;
use Azure::Compute::VM;
use Azure::Network::NIC;
use Azure::Network::Subnet;
use Azure::Network::VNet;
use Azure::Text;
use Carp qw(croak);

# Rows are the ARM objects a VM points at, plus disk snapshots of its
# disks and restore point collections whose source is the VM.
# Shared network objects (subnet, vnet, subnet NSG) are included.

sub id_parts {
    my ($id) = @_;
    my %p = (name => '', type => '', resourceGroup => '');
    return \%p unless defined $id && length $id;
    if ($id =~ m{/resourceGroups/([^/]+)/}i) {
        $p{resourceGroup} = $1;
    }
    return \%p unless $id =~ m{/providers/(.+)\z}i;
    my @seg = split /\//, $1;
    return \%p unless @seg >= 3;
    my $provider = shift @seg;
    my $type = shift @seg;
    my $name = shift @seg;
    my @type = ($provider, $type);
    while (@seg >= 2) {
        push @type, shift @seg;
        $name = shift @seg;
    }
    $p{name} = $name;
    $p{type} = join '/', @type;
    return \%p;
}

sub vnet_id_from_subnet {
    my ($id) = @_;
    return '' unless defined $id && $id =~ m{^(.*/virtualNetworks/[^/]+)/subnets/[^/]+\z}i;
    return $1;
}

sub _doc_index {
    my (@groups) = @_;
    my %by;
    for my $group (@groups) {
        next unless ref $group eq 'ARRAY';
        for my $doc (@$group) {
            next unless ref $doc eq 'HASH' && length($doc->{id} // '');
            $by{ lc $doc->{id} } = $doc;
        }
    }
    return \%by;
}

sub _add {
    my ($rows, $seen, $docs, $role, $id) = @_;
    return unless defined $id && length $id;
    return if $seen->{ lc $id }++;
    my $doc = $docs->{ lc $id };
    my $parts = id_parts($id);
    my $name = $parts->{name};
    my $type = $parts->{type};
    my $rg = $parts->{resourceGroup};
    my $loc = '';
    if (ref $doc eq 'HASH') {
        $name = $doc->{name} if length($doc->{name} // '');
        $type = $doc->{type} if length($doc->{type} // '');
        $loc = $doc->{location} if length($doc->{location} // '');
        if (!length $rg) {
            $rg = Azure::Network::NIC::resource_group_from_id($doc->{id} // '');
        }
    }
    push @$rows, {
        role => $role,
        name => $name // '',
        type => $type // '',
        resourceGroup => $rg // '',
        location => $loc // '',
        id => $id,
    };
}

sub _ref_id {
    my ($node) = @_;
    return '' unless ref $node eq 'HASH';
    return $node->{id} // '';
}

sub _nic_links {
    my ($nic) = @_;
    my @out;
    my $p = (ref $nic eq 'HASH' ? $nic->{properties} : undef) // {};
    my $nsg = _ref_id($p->{networkSecurityGroup});
    push @out, [ 'nic-nsg', $nsg ] if length $nsg;
    for my $ipc (@{ $p->{ipConfigurations} // [] }) {
        next unless ref $ipc eq 'HASH';
        my $ip = $ipc->{properties} // {};
        my $sub = _ref_id($ip->{subnet});
        push @out, [ 'subnet', $sub ] if length $sub;
        my $pip = _ref_id($ip->{publicIPAddress});
        push @out, [ 'public-ip', $pip ] if length $pip;
        for my $pair (
            [ 'asg', $ip->{applicationSecurityGroups} ],
            [ 'lb-backend', $ip->{loadBalancerBackendAddressPools} ],
            [ 'lb-nat', $ip->{loadBalancerInboundNatRules} ],
            [ 'appgw-backend', $ip->{applicationGatewayBackendAddressPools} ],
        ) {
            my ($role, $list) = @$pair;
            next unless ref $list eq 'ARRAY';
            for my $item (@$list) {
                my $id = _ref_id($item);
                push @out, [ $role, $id ] if length $id;
            }
        }
    }
    return @out;
}

sub _subnet_links {
    my ($sn) = @_;
    my @out;
    my $p = (ref $sn eq 'HASH' ? $sn->{properties} : undef) // {};
    my $nsg = _ref_id($p->{networkSecurityGroup});
    push @out, [ 'subnet-nsg', $nsg ] if length $nsg;
    my $rt = _ref_id($p->{routeTable});
    push @out, [ 'route-table', $rt ] if length $rt;
    my $nat = _ref_id($p->{natGateway});
    push @out, [ 'nat-gateway', $nat ] if length $nat;
    return @out;
}

sub _disk_restore_point_ids {
    my ($rp) = @_;
    my @ids;
    my $iv = $rp->{properties}{instanceView};
    if (ref $iv eq 'HASH' && ref $iv->{diskRestorePoints} eq 'ARRAY') {
        for my $d (@{ $iv->{diskRestorePoints} }) {
            my $id = _ref_id($d);
            push @ids, $id if length $id;
        }
    }
    my $sp = $rp->{properties}{sourceMetadata};
    $sp = $sp->{storageProfile} if ref $sp eq 'HASH';
    if (ref $sp eq 'HASH') {
        my $os = $sp->{osDisk};
        my $os_id = ref $os eq 'HASH' ? _ref_id($os->{diskRestorePoint}) : '';
        push @ids, $os_id if length $os_id;
        for my $d (@{ $sp->{dataDisks} // [] }) {
            next unless ref $d eq 'HASH';
            my $id = _ref_id($d->{diskRestorePoint});
            push @ids, $id if length $id;
        }
    }
    return @ids;
}

sub _vm_extra_links {
    my ($vm) = @_;
    my @out;
    my $p = (ref $vm eq 'HASH' ? $vm->{properties} : undef) // {};
    my $aset = _ref_id($p->{availabilitySet});
    push @out, [ 'availability-set', $aset ] if length $aset;
    my $ppg = _ref_id($p->{proximityPlacementGroup});
    push @out, [ 'proximity-placement-group', $ppg ] if length $ppg;
    my $host = _ref_id($p->{host});
    push @out, [ 'host', $host ] if length $host;
    my $hg = _ref_id($p->{hostGroup});
    push @out, [ 'host-group', $hg ] if length $hg;
    my $vmss = _ref_id($p->{virtualMachineScaleSet});
    push @out, [ 'vmss', $vmss ] if length $vmss;
    my $cr = $p->{capacityReservation};
    $cr = $cr->{capacityReservationGroup} if ref $cr eq 'HASH';
    my $cr_id = _ref_id($cr);
    push @out, [ 'capacity-reservation', $cr_id ] if length $cr_id;
    for my $ext (@{ $vm->{resources} // [] }) {
        my $id = _ref_id($ext);
        push @out, [ 'extension', $id ] if length $id;
    }
    my $ids = $vm->{identity};
    $ids = $ids->{userAssignedIdentities} if ref $ids eq 'HASH';
    if (ref $ids eq 'HASH') {
        for my $id (sort keys %$ids) {
            push @out, [ 'user-assigned-identity', $id ] if length $id;
        }
    }
    return @out;
}

# Pure. Documents the caller already fetched. Snapshots and collections
# that do not point at this VM are omitted.
sub rows {
    my (%in) = @_;
    my $vm = $in{vm};
    croak "vm hash required" unless ref $vm eq 'HASH' && length($vm->{id} // '');
    my $nics = $in{nics} // [];
    my $subnets = $in{subnets} // [];
    my $disks = $in{disks} // [];
    my $snapshots = $in{snapshots} // [];
    my $collections = $in{collections} // [];
    my $docs = _doc_index([$vm], $nics, $subnets, $disks, $snapshots, $collections);
    my @rows;
    my %seen;
    my %nic_by = map {
        ref $_ eq 'HASH' && length($_->{id} // '') ? (lc $_->{id} => $_) : ()
    } @$nics;
    my %subnet_by = map {
        ref $_ eq 'HASH' && length($_->{id} // '') ? (lc $_->{id} => $_) : ()
    } @$subnets;

    _add(\@rows, \%seen, $docs, 'vm', $vm->{id});
    for my $pair (_vm_extra_links($vm)) {
        _add(\@rows, \%seen, $docs, @$pair);
    }
    for my $id (@{ Azure::Compute::VM::nic_ids($vm) }) {
        _add(\@rows, \%seen, $docs, 'nic', $id);
        my $nic = $nic_by{ lc $id } or next;
        for my $pair (_nic_links($nic)) {
            my ($role, $link) = @$pair;
            _add(\@rows, \%seen, $docs, $role, $link);
            next unless $role eq 'subnet';
            my $vnet = vnet_id_from_subnet($link);
            _add(\@rows, \%seen, $docs, 'vnet', $vnet) if length $vnet;
            my $sn = $subnet_by{ lc $link } or next;
            for my $sp (_subnet_links($sn)) {
                _add(\@rows, \%seen, $docs, @$sp);
            }
        }
    }

    my $refs = Azure::Compute::VM::disk_refs($vm);
    my %disk_ids;
    my $os = $refs->{osDisk} // '';
    if (length $os) {
        $disk_ids{ lc $os } = 1;
        _add(\@rows, \%seen, $docs, 'os-disk', $os);
    }
    for my $d (@{ $refs->{dataDisks} // [] }) {
        my $id = ref $d eq 'HASH' ? ($d->{id} // '') : '';
        next unless length $id;
        $disk_ids{ lc $id } = 1;
        _add(\@rows, \%seen, $docs, 'data-disk', $id);
    }
    for my $disk (@$disks) {
        next unless ref $disk eq 'HASH' && $disk_ids{ lc($disk->{id} // '') };
        my $enc = $disk->{properties}{encryption};
        my $des = ref $enc eq 'HASH' ? ($enc->{diskEncryptionSetId} // '') : '';
        _add(\@rows, \%seen, $docs, 'disk-encryption-set', $des) if length $des;
    }
    for my $snap (@$snapshots) {
        next unless ref $snap eq 'HASH';
        my $src = lc($snap->{properties}{creationData}{sourceResourceId} // '');
        next unless length $src && $disk_ids{$src};
        _add(\@rows, \%seen, $docs, 'snapshot', $snap->{id});
    }

    my $vm_id = lc $vm->{id};
    for my $col (@$collections) {
        next unless ref $col eq 'HASH';
        my $src = lc($col->{properties}{source}{id} // '');
        next unless length $src && $src eq $vm_id;
        _add(\@rows, \%seen, $docs, 'restore-point-collection', $col->{id});
        $docs->{ lc $col->{id} } = $col if length($col->{id} // '');
        for my $rp (@{ $col->{properties}{restorePoints} // [] }) {
            next unless ref $rp eq 'HASH' && length($rp->{id} // '');
            $docs->{ lc $rp->{id} } = $rp;
            _add(\@rows, \%seen, $docs, 'restore-point', $rp->{id});
            for my $drp (_disk_restore_point_ids($rp)) {
                _add(\@rows, \%seen, $docs, 'disk-restore-point', $drp);
            }
        }
    }
    return \@rows;
}

# Child ids pick up a parent location when ARM omits one (subnets, points).
sub inherit_location {
    my ($rows) = @_;
    return $rows unless ref $rows eq 'ARRAY';
    my @parents = sort { length($b->{id} // '') <=> length($a->{id} // '') }
        grep { length($_->{location} // '') && length($_->{id} // '') } @$rows;
    for my $row (@$rows) {
        next if length($row->{location} // '');
        my $id = lc($row->{id} // '');
        next unless length $id;
        for my $p (@parents) {
            my $prefix = lc($p->{id}) . '/';
            if (index($id, $prefix) == 0) {
                $row->{location} = $p->{location};
                last;
            }
        }
    }
    return $rows;
}

sub _as_list {
    my ($data) = @_;
    return [] unless defined $data;
    return $data if ref $data eq 'ARRAY';
    return $data->{value} if ref $data eq 'HASH' && ref $data->{value} eq 'ARRAY';
    return [$data] if ref $data eq 'HASH' && length($data->{id} // '');
    return [];
}

sub _fill_api {
    my ($type) = @_;
    return undef unless defined $type && length $type;
    return undef if $type =~ /restorePoints/;
    return $Azure::Compute::Disk::API
        if $type =~ m{\AMicrosoft\.Compute/(disks|snapshots|diskEncryptionSets)\b};
    return $Azure::Compute::VM::API if $type =~ m{\AMicrosoft\.Compute/};
    return $Azure::Network::VNet::API if $type =~ m{\AMicrosoft\.Network/};
    return undef;
}

sub _fill_locations {
    my ($token, $rows, $have) = @_;
    for my $row (@$rows) {
        next if $have->{ lc($row->{id} // '') };
        next if length($row->{location} // '');
        my $api = _fill_api($row->{type}) or next;
        my $doc = eval { Azure::Arm::get_id($token, $row->{id}, $api) };
        if ($@) {
            my $err = $@;
            $err =~ s/\s+\z//;
            $err =~ s/\n.*//s;
            warn "vm resources get $row->{name}: $err\n";
            next;
        }
        next unless ref $doc eq 'HASH';
        $row->{location} = $doc->{location}
            if length($doc->{location} // '');
        $row->{name} = $doc->{name} if length($doc->{name} // '');
        $row->{type} = $doc->{type} if length($doc->{type} // '');
    }
    return inherit_location($rows);
}

sub walk {
    my ($token, $sub, $rg, $name) = @_;
    croak "subscription required" unless $sub;
    croak "resource group required" unless $rg;
    croak "name required" unless $name;
    my $vm = Azure::Compute::VM::get($token, $sub, $rg, $name);
    my @nics;
    for my $id (@{ Azure::Compute::VM::nic_ids($vm) }) {
        my $nrg = Azure::Network::NIC::resource_group_from_id($id);
        my $nn = Azure::Network::NIC::basename_from_id($id);
        croak "nic id is not a resource: $id\n" unless length $nrg && length $nn;
        push @nics, Azure::Network::NIC::get($token, $sub, $nrg, $nn);
    }
    my @subnets;
    my %seen_sub;
    for my $nic (@nics) {
        for my $pair (_nic_links($nic)) {
            next unless $pair->[0] eq 'subnet';
            my $sid = $pair->[1];
            next if $seen_sub{ lc $sid }++;
            my $parts = id_parts($sid);
            my $srg = $parts->{resourceGroup};
            croak "subnet id is not a resource: $sid\n" unless length $srg;
            croak "subnet id is not under a vnet: $sid\n"
                unless $sid =~ m{/virtualNetworks/([^/]+)/subnets/([^/]+)\z}i;
            push @subnets, Azure::Network::Subnet::get($token, $sub, $srg, $1, $2);
        }
    }
    my @disks;
    my $refs = Azure::Compute::VM::disk_refs($vm);
    my @disk_ids = grep { length } (
        $refs->{osDisk} // '',
        map { ref $_ eq 'HASH' ? ($_->{id} // '') : '' } @{ $refs->{dataDisks} // [] },
    );
    for my $id (@disk_ids) {
        my $parts = id_parts($id);
        croak "disk id is not a resource: $id\n" unless length $parts->{resourceGroup};
        push @disks, Azure::Compute::Disk::get(
            $token, $sub, $parts->{resourceGroup}, $parts->{name});
    }
    my $snaps = _as_list(Azure::Compute::Snapshot::list_subscription($token, $sub));
    my $listed = _as_list(
        Azure::Compute::RestorePoint::list_collections_subscription($token, $sub));
    my $vm_id = lc($vm->{id} // '');
    my @cols;
    for my $c (@$listed) {
        next unless ref $c eq 'HASH';
        my $src = lc($c->{properties}{source}{id} // '');
        my $cid = $c->{id} // '';
        my $col = $c;
        if (!length $src && length $cid) {
            my $parts = id_parts($cid);
            $col = Azure::Compute::RestorePoint::get_collection(
                $token, $sub, $parts->{resourceGroup}, $parts->{name}, expand => 1);
            $src = lc($col->{properties}{source}{id} // '');
        }
        next unless length $src && $src eq $vm_id;
        my $props = ref $col->{properties} eq 'HASH' ? $col->{properties} : undef;
        my $points = ref $props eq 'HASH' ? $props->{restorePoints} : undef;
        if (ref $points ne 'ARRAY') {
            my $parts = id_parts($col->{id} // $cid);
            $col = Azure::Compute::RestorePoint::get_collection(
                $token, $sub, $parts->{resourceGroup}, $parts->{name}, expand => 1);
        }
        push @cols, $col;
    }
    my $rows = rows(
        vm => $vm,
        nics => \@nics,
        subnets => \@subnets,
        disks => \@disks,
        snapshots => $snaps,
        collections => \@cols,
    );
    my %have = map {
        ref $_ eq 'HASH' && length($_->{id} // '') ? (lc $_->{id} => 1) : ()
    } ($vm, @nics, @subnets, @disks, @$snaps, @cols);
    return prefer_rg_case(_fill_locations($token, $rows, \%have), $rg);
}

# ARM ids sometimes spell the same resource group in another case.
# Keep the spelling the caller passed.
sub prefer_rg_case {
    my ($rows, $rg) = @_;
    return $rows unless defined $rg && length $rg && ref $rows eq 'ARRAY';
    for my $row (@$rows) {
        next unless lc($row->{resourceGroup} // '') eq lc $rg;
        $row->{resourceGroup} = $rg;
    }
    return $rows;
}

sub format_text {
    my ($rows) = @_;
    $rows = [] unless ref $rows eq 'ARRAY';
    my @table = map { [
        $_->{role} // '',
        $_->{name} // '',
        $_->{type} // '',
        $_->{resourceGroup} // '',
        $_->{location} // '',
    ] } @$rows;
    return Azure::Text::table(
        header => [qw(ROLE NAME TYPE RG LOCATION)],
        rows => \@table,
    );
}

1;
