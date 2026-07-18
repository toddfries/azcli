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

package Azure::Recovery::Replication;
use strict;
use warnings;
use Azure::Http;
use Azure::Recovery::Vault;
use Carp qw(croak);
use Time::Piece;

# Azure Site Recovery (replication*) under Recovery Services vaults.
our $API = '2025-01-01';

# Scenario names that relate to reprotect / reverse replication / resync.
our @REPROTECT_SCENARIO_RE = (
    qr/reprotect/i,
    qr/switchprotection/i,
    qr/reverse/i,
    qr/changepilot/i,
    qr/repairreplication/i,
);

# ---------------------------------------------------------------------------
# HTTP list
# ---------------------------------------------------------------------------

sub _vault_base {
    my ($sub, $rg, $vault) = @_;
    croak "subscription required" unless $sub;
    croak "resource group required" unless $rg;
    croak "vault required" unless $vault;
    return "https://management.azure.com/subscriptions/$sub/resourceGroups/$rg/providers/Microsoft.RecoveryServices/vaults/$vault";
}

sub list_protected_items {
    my ($token, $sub, $rg, $vault) = @_;
    my $url = _vault_base($sub, $rg, $vault) . "/replicationProtectedItems?api-version=$API";
    return Azure::Http::get_all_pages($url, $token);
}

sub list_jobs {
    my ($token, $sub, $rg, $vault) = @_;
    my $url = _vault_base($sub, $rg, $vault) . "/replicationJobs?api-version=$API";
    return Azure::Http::get_all_pages($url, $token);
}

# ---------------------------------------------------------------------------
# Disk / item normalization (A2A + common providers)
# ---------------------------------------------------------------------------

sub _basename {
    my ($id) = @_;
    return '' unless defined $id && length $id;
    $id =~ s{.*/}{};
    return $id;
}

# Normalize JSON booleans / 0/1 / true|false → 0|1|undef.
# Note: unblessed \0 is TRUE in boolean context; must dereference.
sub _json_bool {
    my ($v) = @_;
    return undef unless defined $v;
    if (ref $v eq 'SCALAR') {
        return $$v ? 1 : 0;
    }
    if (ref $v) {
        # JSON::PP::Boolean etc. (bool overload)
        return $v ? 1 : 0;
    }
    return 1 if $v =~ /^(?:true|yes|1)$/i;
    return 0 if $v =~ /^(?:false|no|0)$/i || $v eq '';
    return $v ? 1 : 0;
}

sub slim_disk {
    my ($d) = @_;
    return undef unless $d && ref $d eq 'HASH';
    my $pending_src = $d->{dataPendingAtSourceAgentInMB};
    my $pending_stg = $d->{dataPendingInStagingStorageAccountInMB}
        // $d->{dataPendingInLogDataStoreInMB};
    my $pct = $d->{monitoringPercentageCompletion};
    # InMage-style resync progress
    $pct = $d->{resyncProgressPercentage} if !defined $pct && defined $d->{resyncProgressPercentage};
    my $ir = $d->{irDetails} // {};
    my $rs = $d->{resyncDetails} // {};
    if (!defined $pct && ref $ir eq 'HASH' && defined $ir->{progressPercentage}) {
        $pct = $ir->{progressPercentage};
    }
    if (!defined $pct && ref $rs eq 'HASH' && defined $rs->{progressPercentage}) {
        $pct = $rs->{progressPercentage};
    }
    my $resync_req = _json_bool($d->{resyncRequired});

    return {
        diskName     => $d->{diskName} // _basename($d->{diskId} // $d->{diskUri} // '') || '?',
        diskState    => $d->{diskState} // '',
        diskType     => $d->{diskType} // '',
        resyncRequired => $resync_req,
        monitoringJobType => $d->{monitoringJobType} // '',
        pct          => defined $pct ? 0 + $pct : undef,
        pendingSourceMB  => defined $pending_src ? 0 + $pending_src : undef,
        pendingStagingMB => defined $pending_stg ? 0 + $pending_stg : undef,
        capacityBytes    => $d->{diskCapacityInBytes} // $d->{capacityInBytes},
        irProgressHealth => ref $ir eq 'HASH' ? ($ir->{progressHealth} // '') : '',
        resyncProgressHealth => ref $rs eq 'HASH' ? ($rs->{progressHealth} // '') : '',
    };
}

sub extract_disks {
    my ($psd) = @_;
    return [] unless $psd && ref $psd eq 'HASH';
    my @raw;
    for my $key (qw(
        protectedManagedDisks protectedDisks
        azureVmDiskDetails
    )) {
        my $arr = $psd->{$key};
        next unless ref $arr eq 'ARRAY';
        push @raw, @$arr;
    }
    my @out;
    for my $d (@raw) {
        my $s = slim_disk($d);
        push @out, $s if $s;
    }
    return \@out;
}

sub slim_item {
    my ($item, %meta) = @_;
    return undef unless $item && ref $item eq 'HASH';
    my $p = $item->{properties} // {};
    my $psd = $p->{providerSpecificDetails} // {};
    my $scenario = $p->{currentScenario} // {};
    my $disks = extract_disks($psd);

    my $vm_pct = $psd->{monitoringPercentageCompletion};
    $vm_pct = $psd->{resyncProgressPercentage} if !defined $vm_pct && defined $psd->{resyncProgressPercentage};
    $vm_pct = $psd->{initialReplicationProgressPercentage}
        if !defined $vm_pct && defined $psd->{initialReplicationProgressPercentage};

    my $pending_src = 0;
    my $pending_stg = 0;
    my $has_pending = 0;
    my $min_pct;
    for my $d (@$disks) {
        if (defined $d->{pendingSourceMB}) {
            $pending_src += $d->{pendingSourceMB};
            $has_pending = 1 if $d->{pendingSourceMB} > 0;
        }
        if (defined $d->{pendingStagingMB}) {
            $pending_stg += $d->{pendingStagingMB};
            $has_pending = 1 if $d->{pendingStagingMB} > 0;
        }
        if (defined $d->{pct}) {
            $min_pct = $d->{pct} if !defined $min_pct || $d->{pct} < $min_pct;
        }
        if ($d->{resyncRequired}) {
            $has_pending = 1;
        }
        if (($d->{diskState} // '') =~ /InitialReplication|Pending|Resync|InProgress/i) {
            $has_pending = 1;
        }
    }

    my $sc_name = $scenario->{scenarioName} // '';
    $sc_name = '' if $sc_name eq 'None';

    my $state = $p->{protectionState} // $psd->{vmProtectionState} // '';
    my $health = $p->{replicationHealth} // '';

    return {
        vault         => $meta{vault} // '',
        resourceGroup => $meta{rg} // '',
        name          => $item->{name},
        friendlyName  => $p->{friendlyName} // $item->{name},
        protectionState => $state,
        protectionStateDescription => $p->{protectionStateDescription}
            // $psd->{vmProtectionStateDescription} // '',
        replicationHealth => $health,
        activeLocation    => $p->{activeLocation} // '',
        primaryFabric     => $p->{primaryFabricFriendlyName} // $psd->{primaryFabricLocation} // '',
        recoveryFabric    => $p->{recoveryFabricFriendlyName} // $psd->{recoveryFabricLocation} // '',
        instanceType      => $psd->{instanceType} // $p->{protectedItemType} // '',
        rpoSeconds        => $psd->{rpoInSeconds},
        lastRpoTime       => $psd->{lastRpoCalculatedTime} // '',
        monitoringJobType => $psd->{monitoringJobType} // '',
        monitoringPct     => defined $vm_pct ? 0 + $vm_pct : $min_pct,
        currentScenario   => $sc_name,
        currentScenarioJobId => _basename($scenario->{jobId} // ''),
        currentScenarioStart => $scenario->{startTime} // '',
        pendingSourceMB   => $has_pending || $pending_src ? $pending_src : undef,
        pendingStagingMB  => $has_pending || $pending_stg ? $pending_stg : undef,
        diskCount         => scalar @$disks,
        disks             => $disks,
        id                => $item->{id},
    };
}

sub slim_job {
    my ($job, %meta) = @_;
    return undef unless $job && ref $job eq 'HASH';
    my $p = $job->{properties} // {};
    my @tasks;
    for my $t (@{ $p->{tasks} // [] }) {
        next unless ref $t eq 'HASH';
        push @tasks, {
            name  => $t->{friendlyName} // $t->{name} // '',
            state => $t->{state} // '',
            stateDescription => $t->{stateDescription} // '',
        };
    }
    my $err_count = 0;
    $err_count = scalar @{ $p->{errors} } if ref $p->{errors} eq 'ARRAY';
    return {
        vault         => $meta{vault} // '',
        resourceGroup => $meta{rg} // '',
        name          => $job->{name},
        scenarioName  => $p->{scenarioName} // '',
        friendlyName  => $p->{friendlyName} // '',
        state         => $p->{state} // '',
        stateDescription => $p->{stateDescription} // '',
        startTime     => $p->{startTime} // '',
        endTime       => $p->{endTime} // '',
        targetObjectName => $p->{targetObjectName} // '',
        targetInstanceType => $p->{targetInstanceType} // '',
        errorCount    => $err_count,
        tasks         => \@tasks,
        id            => $job->{id},
    };
}

# ---------------------------------------------------------------------------
# Classification helpers
# ---------------------------------------------------------------------------

sub is_reprotect_scenario {
    my ($name) = @_;
    $name //= '';
    return 0 unless length $name;
    for my $re (@REPROTECT_SCENARIO_RE) {
        return 1 if $name =~ $re;
    }
    return 0;
}

sub is_active_job_state {
    my ($state) = @_;
    $state //= '';
    return $state =~ /^(NotStarted|InProgress|Suspended|Other)$/i ? 1 : 0;
}

sub item_needs_attention {
    my ($slim) = @_;
    return 0 unless $slim && ref $slim eq 'HASH';
    my $state = $slim->{protectionState} // '';
    # Steady protected with normal health and no scenario → quiet
    my $steady = $state =~ /^(Protected|ProtectionCompleted)$/i;
    my $health_ok = ($slim->{replicationHealth} // '') =~ /^(Normal|)$/i
        || !length($slim->{replicationHealth} // '');
    my $no_sc = !length($slim->{currentScenario} // '');
    my $no_mon = !length($slim->{monitoringJobType} // '')
        || ($slim->{monitoringJobType} // '') =~ /^(None|)$/i;

    my $disk_busy = 0;
    for my $d (@{ $slim->{disks} // [] }) {
        if (defined $d->{pct} && $d->{pct} < 100) {
            $disk_busy = 1;
            last;
        }
        if (($d->{pendingSourceMB} // 0) > 0 || ($d->{pendingStagingMB} // 0) > 0) {
            $disk_busy = 1;
            last;
        }
        if ($d->{resyncRequired}) {
            $disk_busy = 1;
            last;
        }
        if (($d->{diskState} // '') =~ /InitialReplication|Pending|Failed|Resync/i) {
            $disk_busy = 1;
            last;
        }
    }
    if (defined $slim->{monitoringPct} && $slim->{monitoringPct} < 100 && !$no_mon) {
        $disk_busy = 1;
    }
    if (defined $slim->{pendingSourceMB} && $slim->{pendingSourceMB} > 0) {
        $disk_busy = 1;
    }
    if (defined $slim->{pendingStagingMB} && $slim->{pendingStagingMB} > 0) {
        $disk_busy = 1;
    }

    return 1 if $disk_busy;
    return 1 if length($slim->{currentScenario} // '');
    return 1 if !$steady;
    return 1 if !$health_ok;
    return 0;
}

# ---------------------------------------------------------------------------
# Collect across vaults + status dashboard
# ---------------------------------------------------------------------------

sub resolve_vaults {
    my ($token, $sub, %opt) = @_;
    my $vaults;
    if ($opt{rg} && $opt{vault}) {
        return [ {
            name => $opt{vault},
            resourceGroup => $opt{rg},
            id => "/subscriptions/$sub/resourceGroups/$opt{rg}/providers/Microsoft.RecoveryServices/vaults/$opt{vault}",
        } ];
    }
    if ($opt{rg}) {
        $vaults = Azure::Recovery::Vault::list_rg($token, $sub, $opt{rg});
    } else {
        $vaults = Azure::Recovery::Vault::list_subscription($token, $sub);
    }
    $vaults = [] unless ref $vaults eq 'ARRAY';
    my @out;
    for my $v (@$vaults) {
        next unless $v && ref $v eq 'HASH';
        my $name = $v->{name} // next;
        if ($opt{vault} && lc($name) ne lc($opt{vault})) {
            next;
        }
        push @out, {
            name => $name,
            resourceGroup => Azure::Recovery::Vault::resource_group_from_id($v->{id} // ''),
            location => $v->{location},
            id => $v->{id},
        };
    }
    return \@out;
}

sub collect_status {
    my ($token, $sub, %opt) = @_;
    croak "subscription required" unless $sub;

    my $vaults = resolve_vaults($token, $sub, %opt);
    my @items;
    my @jobs;
    my @errors;

    for my $v (@$vaults) {
        my $rg = $v->{resourceGroup};
        my $vn = $v->{name};
        next unless length $rg && length $vn;
        my $raw_items = eval { list_protected_items($token, $sub, $rg, $vn) };
        if ($@) {
            push @errors, { vault => $vn, rg => $rg, what => 'items', error => "$@" };
            $raw_items = [];
        }
        $raw_items = [] unless ref $raw_items eq 'ARRAY';
        for my $it (@$raw_items) {
            my $s = slim_item($it, vault => $vn, rg => $rg);
            push @items, $s if $s;
        }

        my $raw_jobs = eval { list_jobs($token, $sub, $rg, $vn) };
        if ($@) {
            push @errors, { vault => $vn, rg => $rg, what => 'jobs', error => "$@" };
            $raw_jobs = [];
        }
        $raw_jobs = [] unless ref $raw_jobs eq 'ARRAY';
        for my $j (@$raw_jobs) {
            my $s = slim_job($j, vault => $vn, rg => $rg);
            push @jobs, $s if $s;
        }
    }

    # Sort jobs newest first
    @jobs = sort { ($b->{startTime} // '') cmp ($a->{startTime} // '') } @jobs;
    @items = sort {
        ($a->{vault} // '') cmp ($b->{vault} // '')
          || ($a->{friendlyName} // '') cmp ($b->{friendlyName} // '')
    } @items;

    my @reprotect_jobs = grep {
        is_reprotect_scenario($_->{scenarioName})
          || is_reprotect_scenario($_->{friendlyName})
    } @jobs;

    my @active_jobs = grep { is_active_job_state($_->{state}) } @jobs;
    my @active_reprotect = grep {
        is_active_job_state($_->{state})
          && (is_reprotect_scenario($_->{scenarioName})
              || is_reprotect_scenario($_->{friendlyName}))
    } @jobs;

    # If no scenario-name match, still surface active jobs that look like reverse/IR
    # when user wants reprotect focus — already covered by active_reprotect.

    my @sync_items = grep { item_needs_attention($_) } @items;
    # Prefer items currently in reprotect scenario or with disk activity
    my @reprotect_items = grep {
        is_reprotect_scenario($_->{currentScenario})
          || item_needs_attention($_)
    } @items;

    my %summary = (
        vaults            => scalar @$vaults,
        items_total       => scalar @items,
        items_attention   => scalar @sync_items,
        jobs_total        => scalar @jobs,
        jobs_active       => scalar @active_jobs,
        reprotect_jobs_active => scalar @active_reprotect,
        reprotect_jobs_all    => scalar @reprotect_jobs,
        errors            => scalar @errors,
    );

    return {
        subscriptionId => $sub,
        vaults         => $vaults,
        summary        => \%summary,
        errors         => \@errors,
        reprotect_jobs_active => \@active_reprotect,
        reprotect_jobs        => \@reprotect_jobs,
        active_jobs           => \@active_jobs,
        sync_items            => \@sync_items,
        items                 => ($opt{all_items} ? \@items : \@sync_items),
        all_items             => \@items,
        jobs                  => ($opt{all_jobs} ? \@jobs : \@active_jobs),
        all_jobs              => \@jobs,
    };
}

sub format_status_text {
    my ($st, %opt) = @_;
    my @out;
    my $now = gmtime()->strftime('%Y-%m-%dT%H:%M:%SZ');
    my $sum = $st->{summary} // {};
    push @out, "ASR status  $now";
    push @out, sprintf(
        'sub=%s  vaults=%d  items=%d (attention=%d)  jobs_active=%d  reprotect_active=%d',
        $st->{subscriptionId} // '?',
        $sum->{vaults} // 0,
        $sum->{items_total} // 0,
        $sum->{items_attention} // 0,
        $sum->{jobs_active} // 0,
        $sum->{reprotect_jobs_active} // 0,
    );

    if (@{ $st->{errors} // [] }) {
        push @out, '';
        push @out, 'ERRORS:';
        for my $e (@{ $st->{errors} }) {
            my $msg = $e->{error} // '';
            $msg =~ s/\s+/ /g;
            $msg = substr($msg, 0, 200) if length $msg > 200;
            push @out, sprintf('  ! %s/%s [%s] %s',
                $e->{rg} // '?', $e->{vault} // '?', $e->{what} // '?', $msg);
        }
    }

    push @out, '';
    push @out, '=== Reprotect jobs (active) ===';
    my $rj = $st->{reprotect_jobs_active} // [];
    if (!@$rj) {
        push @out, '  (none)';
    } else {
        for my $j (@$rj) {
            push @out, _format_job_line($j);
            for my $t (@{ $j->{tasks} // [] }) {
                next if ($t->{state} // '') =~ /^(Succeeded|Skipped)$/i && !($opt{show_done_tasks});
                push @out, sprintf('      task %-12s %s',
                    $t->{state} // '?', $t->{name} // '');
            }
        }
    }

    if ($opt{show_all_reprotect}) {
        push @out, '';
        push @out, '=== Reprotect jobs (recent, all states) ===';
        my $n = 0;
        for my $j (@{ $st->{reprotect_jobs} // [] }) {
            last if $n++ >= 20;
            push @out, _format_job_line($j);
        }
        push @out, '  (none)' unless $n;
    }

    push @out, '';
    push @out, '=== Disk sync / replication (attention) ===';
    my $items = $st->{sync_items} // [];
    if (!@$items) {
        push @out, '  (none — all items steady Protected / Normal)';
    } else {
        for my $it (@$items) {
            push @out, _format_item_line($it);
            for my $d (@{ $it->{disks} // [] }) {
                push @out, _format_disk_line($d);
            }
        }
    }

    if ($opt{show_active_jobs}) {
        push @out, '';
        push @out, '=== All active ASR jobs ===';
        my $aj = $st->{active_jobs} // [];
        if (!@$aj) {
            push @out, '  (none)';
        } else {
            for my $j (@$aj) {
                push @out, _format_job_line($j);
            }
        }
    }

    return join("\n", @out) . "\n";
}

sub _format_job_line {
    my ($j) = @_;
    return sprintf('  [%s] %-12s  %s  target=%s  vault=%s/%s  start=%s',
        $j->{state} // '?',
        $j->{scenarioName} // '?',
        $j->{friendlyName} // '',
        $j->{targetObjectName} // '-',
        $j->{resourceGroup} // '?',
        $j->{vault} // '?',
        $j->{startTime} // '',
    );
}

sub _format_item_line {
    my ($it) = @_;
    my $pct = defined $it->{monitoringPct} ? sprintf('%d%%', $it->{monitoringPct}) : '-';
    my $rpo = defined $it->{rpoSeconds} ? $it->{rpoSeconds} . 's' : '-';
    my $sc  = $it->{currentScenario} || '-';
    my $pend = '';
    if (defined $it->{pendingSourceMB} || defined $it->{pendingStagingMB}) {
        $pend = sprintf(' pending_src=%.1fMB pending_stg=%.1fMB',
            $it->{pendingSourceMB} // 0,
            $it->{pendingStagingMB} // 0);
    }
    return sprintf(
        '  %-20s  state=%-18s  health=%-10s  scenario=%s  mon=%s rpo=%s  vault=%s/%s%s',
        $it->{friendlyName} // $it->{name} // '?',
        $it->{protectionState} // '?',
        $it->{replicationHealth} // '-',
        $sc,
        $pct,
        $rpo,
        $it->{resourceGroup} // '?',
        $it->{vault} // '?',
        $pend,
    );
}

sub _format_disk_line {
    my ($d) = @_;
    my $pct = defined $d->{pct} ? sprintf('%d%%', $d->{pct}) : '-';
    my $ps = defined $d->{pendingSourceMB} ? sprintf('%.1f', $d->{pendingSourceMB}) : '-';
    my $pg = defined $d->{pendingStagingMB} ? sprintf('%.1f', $d->{pendingStagingMB}) : '-';
    return sprintf(
        '      disk %-24s  state=%-22s  pct=%-4s  pending_src=%sMB pending_stg=%sMB  resync=%s  job=%s',
        $d->{diskName} // '?',
        $d->{diskState} // '-',
        $pct,
        $ps,
        $pg,
        defined $d->{resyncRequired} ? ($d->{resyncRequired} ? 'yes' : 'no') : '-',
        $d->{monitoringJobType} || '-',
    );
}

1;
