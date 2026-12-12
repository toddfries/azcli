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

package Azure::Recovery::Backup;
use strict;
use warnings;
use Azure::Arm;
use Azure::Http;
use Azure::Recovery::Vault;
use Carp qw(croak);

# Recovery Services backup protected items and recovery points.
# Azure Backup instant-restore snapshots are Microsoft.Compute/snapshots
# created by the same job; list those with snapshot list.
our $API = '2023-04-01';
our $FABRIC = 'Azure';

sub _vault {
    my ($sub, $rg, $vault) = @_;
    croak "subscription required" unless defined $sub && length $sub;
    croak "resource group required" unless defined $rg && length $rg;
    croak "vault required" unless defined $vault && length $vault;
    return 'https://management.azure.com/subscriptions/' . Azure::Arm::seg($sub)
        . '/resourceGroups/' . Azure::Arm::seg($rg)
        . '/providers/Microsoft.RecoveryServices/vaults/' . Azure::Arm::seg($vault);
}

sub items_url {
    my ($sub, $rg, $vault, $api) = @_;
    $api //= $API;
    return _vault($sub, $rg, $vault) . '/backupProtectedItems?api-version=' . Azure::Arm::seg($api);
}

sub _strip_query {
    my ($id) = @_;
    croak "protected item id required" unless defined $id && length $id;
    $id =~ s/\?.*\z//;
    $id =~ s{/+\z}{};
    return $id;
}

sub points_url {
    my ($item_id, $api) = @_;
    $api //= $API;
    return Azure::Arm::id_url(_strip_query($item_id) . '/recoveryPoints', $api);
}

sub trigger_url {
    my ($item_id, $api) = @_;
    $api //= $API;
    return Azure::Arm::id_url(_strip_query($item_id) . '/backup', $api);
}

sub backup_body {
    return {
        properties => {
            objectType => 'IaasVMBackupRequest',
        },
    };
}

sub call_denied {
    my ($err) = @_;
    return 0 unless defined $err;
    return ($err =~ /\b403\b/ || $err =~ /AuthorizationFailed/) ? 1 : 0;
}

sub list_items {
    my ($token, $sub, $rg, $vault) = @_;
    return Azure::Http::get_all_pages(items_url($sub, $rg, $vault), $token);
}

# Every backup protected item in the subscription, or in one vault.
# A vault with no backup fabric (404) is skipped. 403 is returned to the caller.
sub collect_items {
    my ($token, $sub, %o) = @_;
    croak "subscription required" unless defined $sub && length $sub;
    my @vaults;
    if (defined $o{vault} && length $o{vault}) {
        croak "resource group required with vault" unless defined $o{rg} && length $o{rg};
        @vaults = ({ name => $o{vault}, resourceGroup => $o{rg} });
    } else {
        my $list = (defined $o{rg} && length $o{rg})
            ? Azure::Recovery::Vault::list_rg($token, $sub, $o{rg})
            : Azure::Recovery::Vault::list_subscription($token, $sub);
        for my $v (@{ $list // [] }) {
            next unless ref $v eq 'HASH';
            push @vaults, {
                name          => $v->{name} // '',
                resourceGroup => Azure::Recovery::Vault::resource_group_from_id($v->{id} // ''),
            };
        }
    }
    my @items;
    for my $v (@vaults) {
        next unless length $v->{name} && length $v->{resourceGroup};
        my $url = items_url($sub, $v->{resourceGroup}, $v->{name});
        my $got = eval { Azure::Http::get_all_pages($url, $token) };
        if ($@) {
            die $@ if call_denied($@);
            next if $@ =~ /\b404\b/;
            die $@;
        }
        push @items, @{ $got } if ref $got eq 'ARRAY';
    }
    return \@items;
}

sub list_points {
    my ($token, $item_id) = @_;
    return Azure::Http::get_all_pages(points_url($item_id), $token);
}

sub trigger {
    my ($token, $item_id, %o) = @_;
    my $url = trigger_url($item_id);
    my $resp = Azure::Http::post_json($url, $token, backup_body());
    return Azure::Arm::wait_lro(
        $resp, $token,
        timeout  => $o{timeout},
        interval => $o{interval},
    );
}

sub slim_item {
    my ($item) = @_;
    return undef unless ref $item eq 'HASH';
    my $p = ref $item->{properties} eq 'HASH' ? $item->{properties} : {};
    my $id = $item->{id} // '';
    my ($rg) = $id =~ m{/resourceGroups/([^/]+)/}i;
    my ($vault) = $id =~ m{/vaults/([^/]+)/}i;
    return {
        name              => $item->{name} // '',
        friendlyName      => $p->{friendlyName} // '',
        containerName     => $p->{containerName} // '',
        protectionState   => $p->{protectionState} // '',
        lastRecoveryPoint => $p->{lastRecoveryPoint} // '',
        resourceGroup     => $rg // '',
        vault             => $vault // '',
        id                => $id,
    };
}

sub _tier_text {
    my ($rows) = @_;
    return '' unless ref $rows eq 'ARRAY';
    my @bits;
    for my $row (@$rows) {
        next unless ref $row eq 'HASH';
        my $type = $row->{type} // $row->{tierType} // '';
        my $st = $row->{status} // '';
        push @bits, length $st ? "$type:$st" : $type if length $type || length $st;
    }
    return join ',', @bits;
}

sub slim_point {
    my ($rp) = @_;
    return undef unless ref $rp eq 'HASH';
    my $p = ref $rp->{properties} eq 'HASH' ? $rp->{properties} : {};
    my $d = ref $p->{providerSpecificDetails} eq 'HASH' ? $p->{providerSpecificDetails} : {};
    my $tier = _tier_text($p->{recoveryPointTierDetails});
    $tier = _tier_text($d->{recoveryPointTierDetails}) if !length $tier;
    return {
        name => $rp->{name} // '',
        time => $p->{recoveryPointTime} // '',
        type => $p->{recoveryPointType} // $d->{recoveryPointType} // $p->{objectType} // '',
        tier => $tier,
        id   => $rp->{id} // '',
    };
}

sub item_matches_vm {
    my ($item, $vm) = @_;
    return 0 unless ref $item eq 'HASH' && defined $vm && length $vm;
    my $p = ref $item->{properties} eq 'HASH' ? $item->{properties} : {};
    my $friendly = $p->{friendlyName} // '';
    return 1 if length $friendly && lc($friendly) eq lc($vm);
    my $vid = $p->{virtualMachineId} // '';
    my ($vlast) = $vid =~ m{/([^/]+)\z};
    return 1 if defined $vlast && lc($vlast) eq lc($vm);
    my $name = $item->{name} // '';
    my ($tail) = $name =~ m/;([^;]+)\z/;
    return 1 if defined $tail && lc($tail) eq lc($vm);
    return 0;
}

sub disk_ids_from_vm {
    my ($vm) = @_;
    return [] unless ref $vm eq 'HASH';
    my $props = ref $vm->{properties} eq 'HASH' ? $vm->{properties} : {};
    my $sp = ref $props->{storageProfile} eq 'HASH' ? $props->{storageProfile} : {};
    my @ids;
    if (ref $sp->{osDisk} eq 'HASH') {
        my $md = $sp->{osDisk}{managedDisk};
        my $id = ref $md eq 'HASH' ? ($md->{id} // '') : '';
        push @ids, $id if length $id;
    }
    if (ref $sp->{dataDisks} eq 'ARRAY') {
        for my $d (@{ $sp->{dataDisks} }) {
            next unless ref $d eq 'HASH';
            my $md = $d->{managedDisk};
            my $id = ref $md eq 'HASH' ? ($md->{id} // '') : '';
            push @ids, $id if length $id;
        }
    }
    return \@ids;
}

sub snapshot_hit {
    my ($snap, %o) = @_;
    return 0 unless ref $snap eq 'HASH';
    my $name = $snap->{name} // '';
    my $src = '';
    my $props = ref $snap->{properties} eq 'HASH' ? $snap->{properties} : {};
    my $cd = ref $props->{creationData} eq 'HASH' ? $props->{creationData} : {};
    $src = $cd->{sourceResourceId} // '';
    my $vm = $o{vm} // '';
    if (length $vm) {
        return 1 if _token($name, $vm) || _token($src, $vm);
    }
    my $src_l = lc $src;
    for my $d (@{ $o{disks} // [] }) {
        next unless defined $d && length $d;
        return 1 if $src_l eq lc $d;
        my $base = $d;
        $base =~ s{.*/}{};
        return 1 if length $base && $src =~ m{/\Q$base\E\z}i;
    }
    return 0;
}

sub _token {
    my ($hay, $needle) = @_;
    return 0 unless defined $hay && defined $needle && length $needle;
    return 1 if lc($hay) eq lc($needle);
    return $hay =~ m{(?:^|[;/])\Q$needle\E(?:$|[;/])}i ? 1 : 0;
}

# One backup job exposes both objects as tiers on the new recovery point:
# InstantRP is the instant-restore snapshot, HardenedRP (or VaultStandard)
# is the vault copy. A tier marked Deleted does not count.
sub point_has_both {
    my ($point) = @_;
    return 0 unless ref $point eq 'HASH';
    my $tier = $point->{tier} // '';
    return 0 unless $tier =~ /InstantRP:(?!Deleted\b)/;
    return 0 unless $tier =~ /(?:HardenedRP|VaultStandard):(?!Deleted\b)/;
    return 1;
}

sub added_names {
    my ($before, $after) = @_;
    my %have = map { $_ => 1 } @{ $before // [] };
    my @new;
    my %seen;
    for my $n (@{ $after // [] }) {
        next unless defined $n && length $n;
        next if $have{$n} || $seen{$n}++;
        push @new, $n;
    }
    return \@new;
}

1;
