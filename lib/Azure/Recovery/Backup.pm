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

sub jobs_url {
    my ($sub, $rg, $vault, $api) = @_;
    $api //= $API;
    return _vault($sub, $rg, $vault) . '/backupJobs?api-version=' . Azure::Arm::seg($api);
}

sub job_url {
    my ($job_id, $api) = @_;
    $api //= $API;
    return Azure::Arm::id_url(_strip_query($job_id), $api);
}

sub restore_url {
    my ($point_id, $api) = @_;
    $api //= $API;
    return Azure::Arm::id_url(_strip_query($point_id) . '/restore', $api);
}

# Point name, or the last segment of a recovery-point ARM id.
sub point_name {
    my ($point) = @_;
    croak "recovery point required" unless defined $point && length $point;
    my ($name) = $point =~ m{/recoveryPoints/([^/?]+)\z}i;
    return defined $name && length $name ? $name : $point;
}

# Full recovery-point id from an item id plus a point name, or the id itself.
sub point_resource_id {
    my ($item_id, $point) = @_;
    croak "recovery point required" unless defined $point && length $point;
    return _strip_query($point) if $point =~ m{\A/};
    croak "protected item id required" unless defined $item_id && length $item_id;
    return _strip_query($item_id) . '/recoveryPoints/' . $point;
}

# Resource group and vault name from a protected-item or job id.
sub vault_from_id {
    my ($id) = @_;
    croak "vault id required" unless defined $id && length $id;
    my ($rg, $vault) = $id =~ m{/resourceGroups/([^/]+)/providers/Microsoft\.RecoveryServices/vaults/([^/]+)/}i;
    croak "vault id required" unless defined $rg && length $rg && defined $vault && length $vault;
    return ($rg, $vault);
}

sub iso_utc {
    my ($epoch) = @_;
    $epoch = time unless defined $epoch;
    my @t = gmtime($epoch);
    return sprintf('%04d-%02d-%02dT%02d:%02d:%02dZ',
        $t[5] + 1900, $t[4] + 1, $t[3], $t[2], $t[1], $t[0]);
}

# Second resolution, so a fractional start time compares with a whole-second bound.
sub time_key {
    my ($t) = @_;
    return '' unless defined $t && length $t;
    return $1 if $t =~ /\A(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2})/;
    return '';
}

sub backup_body {
    return {
        properties => {
            objectType => 'IaasVMBackupRequest',
        },
    };
}

# restore-disks | alternate | original, or the API enum names.
# There is no default. OriginalLocation overwrites the source VM.
sub restore_type_name {
    my ($s) = @_;
    $s = lc($s // '');
    $s =~ s/_/-/g;
    return 'RestoreDisks' if $s eq 'restore-disks' || $s eq 'restoredisks';
    return 'AlternateLocation' if $s eq 'alternate' || $s eq 'alternatelocation';
    return 'OriginalLocation' if $s eq 'original' || $s eq 'originallocation';
    croak "invalid recovery type '$s' (restore-disks|alternate|original)";
}

sub _arm_id {
    my ($label, $id) = @_;
    croak "$label required" unless defined $id && $id =~ m{\A/};
    return $id;
}

# IaasVMRestoreRequest for API 2023-04-01.
# RestoreDisks does not replace the VM. AlternateLocation creates a different VM.
# OriginalLocation replaces the source VM. The caller must ask for that type.
sub restore_body {
    my (%o) = @_;
    my $type = restore_type_name($o{recovery_type});
    my $point = point_name($o{point});
    croak "recovery point name required" unless length $point && $point !~ m{/};
    my $source = _arm_id('source vm id', $o{source_vm});
    croak "region required" unless defined $o{region} && length $o{region};
    my $storage = _arm_id('storage account id', $o{storage_account});
    if ($type eq 'OriginalLocation') {
        croak "original restore overwrites the source VM and does not take a target VM"
            if defined $o{target_vm} && length $o{target_vm};
    } elsif ($type eq 'RestoreDisks') {
        croak "restore-disks does not create a VM"
            if defined $o{target_vm} && length $o{target_vm};
    }
    my $props = {
        objectType => 'IaasVMRestoreRequest',
        recoveryPointId => $point,
        recoveryType => $type,
        sourceResourceId => $source,
        storageAccountId => $storage,
        region => $o{region},
        createNewCloudService => \0,
        originalStorageAccountOption => \0,
    };
    if ($type eq 'AlternateLocation') {
        $props->{targetVirtualMachineId} = _arm_id('target vm id', $o{target_vm});
        $props->{targetResourceGroupId} = _arm_id('target resource group id', $o{target_rg});
        $props->{virtualNetworkId} = _arm_id('virtual network id', $o{vnet});
        $props->{subnetId} = _arm_id('subnet id', $o{subnet});
    } elsif (defined $o{target_rg} && length $o{target_rg}) {
        $props->{targetResourceGroupId} = _arm_id('target resource group id', $o{target_rg});
    }
    return { properties => $props };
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

sub get_item {
    my ($token, $item_id) = @_;
    return Azure::Http::get_json(Azure::Arm::id_url(_strip_query($item_id), $API), $token);
}

sub list_jobs {
    my ($token, $sub, $rg, $vault) = @_;
    my $got = Azure::Http::get_all_pages(jobs_url($sub, $rg, $vault), $token);
    return $got if ref $got eq 'ARRAY';
    return [];
}

# Every backup job in the subscription, or in one vault.
# A vault with no backup fabric (404) is skipped. 403 is returned to the caller.
sub collect_jobs {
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
    my @jobs;
    for my $v (@vaults) {
        next unless length $v->{name} && length $v->{resourceGroup};
        my $url = jobs_url($sub, $v->{resourceGroup}, $v->{name});
        my $got = eval { Azure::Http::get_all_pages($url, $token) };
        if ($@) {
            die $@ if call_denied($@);
            next if $@ =~ /\b404\b/;
            die $@;
        }
        push @jobs, @{ $got } if ref $got eq 'ARRAY';
    }
    return \@jobs;
}

sub get_job {
    my ($token, $job_id) = @_;
    return Azure::Http::get_json(job_url($job_id), $token);
}

# Newest Backup job for this VM that started at or after $since.
# $since and startTime are compared at whole-second resolution.
sub pick_backup_job {
    my ($jobs, %o) = @_;
    my $vm = $o{vm} // '';
    my $since = time_key($o{since});
    my ($best, $best_t);
    for my $job (@{ $jobs // [] }) {
        next unless ref $job eq 'HASH';
        my $p = ref $job->{properties} eq 'HASH' ? $job->{properties} : {};
        next unless ($p->{operation} // '') eq 'Backup';
        if (length $vm) {
            next unless lc($p->{entityFriendlyName} // '') eq lc($vm);
        }
        my $start = time_key($p->{startTime});
        next if length $since && (!length $start || $start lt $since);
        if (!defined $best || $start gt $best_t) {
            $best = $job;
            $best_t = $start;
        }
    }
    return $best;
}

sub task_status {
    my ($job, $task_id) = @_;
    return '' unless ref $job eq 'HASH' && defined $task_id && length $task_id;
    my $p = ref $job->{properties} eq 'HASH' ? $job->{properties} : {};
    my $ext = ref $p->{extendedInfo} eq 'HASH' ? $p->{extendedInfo} : {};
    my $tasks = ref $ext->{tasksList} eq 'ARRAY' ? $ext->{tasksList} : [];
    for my $task (@$tasks) {
        next unless ref $task eq 'HASH';
        next unless ($task->{taskId} // '') eq $task_id;
        return $task->{status} // '';
    }
    return '';
}

sub _closed_status {
    my ($status) = @_;
    return defined $status && $status =~ /^(Failed|Cancelled|Canceled)$/i ? 1 : 0;
}

# Take Snapshot has finished and the job itself has not failed.
# A jobs-list row has no tasksList, so it is not ready. The job-details GET is.
sub snapshot_ready {
    my ($job) = @_;
    return 0 unless ref $job eq 'HASH';
    my $p = ref $job->{properties} eq 'HASH' ? $job->{properties} : {};
    return 0 if _closed_status($p->{status});
    my $snap = task_status($job, 'Take Snapshot');
    return 0 if _closed_status($snap);
    return ($snap eq 'Completed' || $snap eq 'CompletedWithWarnings') ? 1 : 0;
}

sub snapshot_failed {
    my ($job) = @_;
    return 0 unless ref $job eq 'HASH';
    my $p = ref $job->{properties} eq 'HASH' ? $job->{properties} : {};
    return 1 if _closed_status($p->{status});
    return 1 if _closed_status(task_status($job, 'Take Snapshot'));
    return 0;
}

sub point_has_instant {
    my ($point) = @_;
    return 0 unless ref $point eq 'HASH';
    my $tier = $point->{tier};
    if (!defined $tier || !length $tier) {
        my $slim = slim_point($point);
        $tier = $slim->{tier} // '' if $slim;
    }
    return ($tier // '') =~ /InstantRP:(?!Deleted\b)/ ? 1 : 0;
}

# Snapshot task is done and one of these points still has a live instant tier.
sub snapshot_window_ready {
    my ($job, $points) = @_;
    return 0 unless snapshot_ready($job);
    for my $point (@{ $points // [] }) {
        return 1 if point_has_instant($point);
    }
    return 0;
}

sub slim_job {
    my ($job) = @_;
    my $p = ref $job eq 'HASH' && ref $job->{properties} eq 'HASH' ? $job->{properties} : {};
    return {
        status   => $p->{status} // '',
        snapshot => task_status($job, 'Take Snapshot'),
        transfer => task_status($job, 'Transfer data to vault'),
        validate => task_status($job, 'Validate Backup'),
    };
}

# One jobs-list row. The list omits tasksList, so this row has no tasks.
sub slim_job_row {
    my ($job) = @_;
    return undef unless ref $job eq 'HASH';
    my $p = ref $job->{properties} eq 'HASH' ? $job->{properties} : {};
    my $id = $job->{id} // '';
    my ($rg, $vault) = ('', '');
    if (length $id) {
        ($rg, $vault) = eval { vault_from_id($id) };
        ($rg, $vault) = ('', '') if $@;
    }
    return {
        name               => $job->{name} // '',
        id                 => $id,
        operation          => $p->{operation} // '',
        status             => $p->{status} // '',
        entityFriendlyName => $p->{entityFriendlyName} // '',
        startTime          => $p->{startTime} // '',
        endTime            => $p->{endTime} // '',
        resourceGroup      => $rg // '',
        vault              => $vault // '',
    };
}

sub _task_row {
    my ($task) = @_;
    return undef unless ref $task eq 'HASH';
    my %out;
    for my $k (qw(taskId status startTime endTime duration taskType)) {
        my $v = $task->{$k};
        next unless defined $v && !ref $v && length "$v";
        $out{$k} = "$v";
    }
    return keys %out ? \%out : undef;
}

# Job-details view. tasks comes from the job GET. A list row yields an empty list.
sub job_view {
    my ($job) = @_;
    my $row = slim_job_row($job) or return undef;
    my $p = ref $job->{properties} eq 'HASH' ? $job->{properties} : {};
    my $ext = ref $p->{extendedInfo} eq 'HASH' ? $p->{extendedInfo} : {};
    my $tasks = ref $ext->{tasksList} eq 'ARRAY' ? $ext->{tasksList} : [];
    $row->{tasks} = [ grep { defined } map { _task_row($_) } @$tasks ];
    my $pct = $ext->{progressPercentage};
    $row->{progressPercentage} = $pct + 0 if defined $pct && !ref $pct && "$pct" =~ /\A\d+(?:\.\d+)?\z/;
    my $slim = slim_job($job);
    $row->{snapshot} = $slim->{snapshot};
    $row->{transfer} = $slim->{transfer};
    $row->{validate} = $slim->{validate};
    return $row;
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

# POST the restore and wait out the 202. HTTP 202 is not finished.
sub restore {
    my ($token, $point_id, $body, %o) = @_;
    my $resp = Azure::Http::post_json(restore_url($point_id), $token, $body);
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
