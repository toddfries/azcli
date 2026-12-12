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
use Azure::Opts;
use Azure::Recovery::Backup;

my $sub = '00000000-0000-0000-0000-000000000002';
my $item = "/subscriptions/$sub/resourceGroups/rg/providers/Microsoft.RecoveryServices/vaults/vault/backupFabrics/Azure/protectionContainers/IaasVMContainer;iaasvmcontainerv2;rg;vm1/protectedItems/VM;iaasvmcontainerv2;rg;vm1";

{
    local $Azure::Recovery::Backup::API = Azure::Opts::api_pin($Azure::Recovery::Backup::API, undef);
    my $url = Azure::Recovery::Backup::items_url($sub, 'rg', 'vault');
    like($url, qr{/vaults/vault/backupProtectedItems\?api-version=2023-04-01\z}, 'items URL');
    my $points = Azure::Recovery::Backup::points_url($item);
    like($points, qr{/protectedItems/VM;iaasvmcontainerv2;rg;vm1/recoveryPoints\?api-version=2023-04-01\z}, 'points URL keeps the item id');
    my $trig = Azure::Recovery::Backup::trigger_url($item);
    like($trig, qr{/backup\?api-version=2023-04-01\z}, 'trigger URL');
    is(Azure::Recovery::Backup::backup_body()->{properties}{objectType}, 'IaasVMBackupRequest', 'backup body');
    my $jobs = Azure::Recovery::Backup::jobs_url($sub, 'rg', 'vault');
    like($jobs, qr{/vaults/vault/backupJobs\?api-version=2023-04-01\z}, 'jobs URL');
    my $job_id = "/subscriptions/$sub/resourceGroups/rg/providers/Microsoft.RecoveryServices/vaults/vault/backupJobs/job1";
    like(Azure::Recovery::Backup::job_url($job_id), qr{/backupJobs/job1\?api-version=2023-04-01\z}, 'job details URL');
    is(Azure::Recovery::Backup::iso_utc(0), '1970-01-01T00:00:00Z', 'utc stamp');
    my ($rg, $vault) = Azure::Recovery::Backup::vault_from_id($item);
    is($rg, 'rg', 'vault group from item id');
    is($vault, 'vault', 'vault name from item id');
}

{
    local $Azure::Recovery::Backup::API = Azure::Opts::api_pin($Azure::Recovery::Backup::API, '2022-10-01');
    my $url = Azure::Recovery::Backup::items_url($sub, 'rg', 'vault');
    like($url, qr/api-version=2022-10-01\z/, 'api pin overrides the backup list');
}

{
    ok(Azure::Recovery::Backup::call_denied('HTTP POST url failed: 403 Forbidden AuthorizationFailed'), '403 is a stop');
    ok(!Azure::Recovery::Backup::call_denied('HTTP 404'), '404 is not the operator stop');
    ok(!Azure::Recovery::Backup::call_denied(undef), 'empty error is not a stop');
}

{
    my $item_obj = {
        name => 'VM;iaasvmcontainerv2;rg;vm1',
        id   => $item,
        properties => {
            friendlyName      => 'vm1',
            containerName     => 'iaasvmcontainerv2;rg;vm1',
            protectionState   => 'Protected',
            lastRecoveryPoint => '2026-12-10T05:00:00Z',
            virtualMachineId  => "/subscriptions/$sub/resourceGroups/rg/providers/Microsoft.Compute/virtualMachines/vm1",
        },
    };
    ok(Azure::Recovery::Backup::item_matches_vm($item_obj, 'vm1'), 'friendly name matches');
    ok(Azure::Recovery::Backup::item_matches_vm($item_obj, 'VM1'), 'match is case-insensitive');
    ok(!Azure::Recovery::Backup::item_matches_vm($item_obj, 'vm10'), 'vm10 is a different VM');
    my $slim = Azure::Recovery::Backup::slim_item($item_obj);
    is($slim->{vault}, 'vault', 'slim item vault');
    is($slim->{resourceGroup}, 'rg', 'slim item group');
    is($slim->{friendlyName}, 'vm1', 'slim item name');
}

{
    my $rp = {
        name => 'rp-1',
        id   => "$item/recoveryPoints/rp-1",
        properties => {
            recoveryPointTime => '2026-12-11T05:00:00Z',
            objectType        => 'IaasVMRecoveryPoint',
            providerSpecificDetails => {
                recoveryPointType => 'CrashConsistent',
                recoveryPointTierDetails => [
                    { type => 'InstantRP', status => 'Valid' },
                    { type => 'VaultStandard', status => 'Valid' },
                ],
            },
        },
    };
    my $slim = Azure::Recovery::Backup::slim_point($rp);
    is($slim->{name}, 'rp-1', 'point name');
    is($slim->{time}, '2026-12-11T05:00:00Z', 'point time');
    is($slim->{tier}, 'InstantRP:Valid,VaultStandard:Valid', 'point tiers');
    my $on_props = {
        name => 'rp-2',
        properties => {
            recoveryPointTime => '2026-12-11T05:39:28Z',
            recoveryPointType => 'CrashConsistent',
            objectType => 'IaasVMRecoveryPoint',
            recoveryPointTierDetails => [
                { type => 'InstantRP', status => 'Valid' },
                { type => 'HardenedRP', status => 'Rehydrated' },
            ],
        },
    };
    my $slim2 = Azure::Recovery::Backup::slim_point($on_props);
    is($slim2->{type}, 'CrashConsistent', 'type on the recovery point properties');
    is($slim2->{tier}, 'InstantRP:Valid,HardenedRP:Rehydrated', 'tiers on the recovery point properties');
    ok(Azure::Recovery::Backup::point_has_both($slim2), 'valid instant tier plus vault tier');
    ok(!Azure::Recovery::Backup::point_has_both({ tier => 'InstantRP:Deleted,HardenedRP:Valid' }), 'deleted instant tier is not both');
    ok(!Azure::Recovery::Backup::point_has_both({ tier => 'InstantRP:Valid' }), 'instant tier alone is not both');
}

{
    my $disk = "/subscriptions/$sub/resourceGroups/rg/providers/Microsoft.Compute/disks/vm1_OsDisk";
    my $vm = {
        properties => {
            storageProfile => {
                osDisk => { managedDisk => { id => $disk } },
                dataDisks => [],
            },
        },
    };
    is_deeply(Azure::Recovery::Backup::disk_ids_from_vm($vm), [$disk], 'os disk id');
    my $snap = {
        name => 'snap-a',
        properties => { timeCreated => '2026-12-11T05:01:00Z', creationData => { sourceResourceId => $disk } },
    };
    my $other = {
        name => 'snap-b',
        properties => { creationData => { sourceResourceId => "/subscriptions/$sub/resourceGroups/rg/providers/Microsoft.Compute/disks/other" } },
    };
    ok(Azure::Recovery::Backup::snapshot_hit($snap, disks => [$disk]), 'snapshot of the VM disk');
    ok(!Azure::Recovery::Backup::snapshot_hit($other, disks => [$disk], vm => 'vm1'), 'other disk is skipped');
    is_deeply(Azure::Recovery::Backup::added_names(['snap-a'], ['snap-a', 'snap-c']), ['snap-c'], 'new snapshot name');
}

sub _job {
    my ($snap, $job_status, %extra) = @_;
    $job_status //= 'InProgress';
    my $props = {
        status => $job_status,
        operation => 'Backup',
        entityFriendlyName => 'vm1',
        startTime => '2026-12-12T01:47:40.8945472Z',
        extendedInfo => {
            tasksList => [
                { taskId => 'Take Snapshot', status => $snap },
                { taskId => 'Transfer data to vault', status => 'InProgress' },
                { taskId => 'Validate Backup', status => 'NotStarted' },
            ],
        },
    };
    delete $props->{extendedInfo} if $extra{no_tasks};
    return { properties => $props };
}

{
    my $ready = _job('Completed');
    my $point = { name => 'rp-new', tier => 'InstantRP:Valid' };
    ok(Azure::Recovery::Backup::snapshot_ready($ready), 'snapshot task completed while transfer continues');
    ok(Azure::Recovery::Backup::snapshot_window_ready($ready, [$point]), 'snapshot plus a live instant tier');
    is(Azure::Recovery::Backup::slim_job($ready)->{transfer}, 'InProgress', 'vault transfer still running');
    is(Azure::Recovery::Backup::slim_job($ready)->{validate}, 'NotStarted', 'validate has not started');
    ok(!Azure::Recovery::Backup::snapshot_ready(_job('InProgress')), 'snapshot still running');
    ok(!Azure::Recovery::Backup::snapshot_ready(_job('Failed')), 'failed snapshot task');
    ok(Azure::Recovery::Backup::snapshot_failed(_job('Failed')), 'failed snapshot is a stop');
    ok(!Azure::Recovery::Backup::snapshot_ready(_job('Completed', 'Failed')), 'failed job is not ready');
    ok(Azure::Recovery::Backup::snapshot_failed(_job('InProgress', 'Cancelled')), 'cancelled job is a stop');
    ok(Azure::Recovery::Backup::snapshot_ready(_job('CompletedWithWarnings')), 'snapshot completed with warnings');
    ok(!Azure::Recovery::Backup::snapshot_ready(_job('Completed', 'InProgress', no_tasks => 1)), 'jobs list has no tasks');
    ok(!Azure::Recovery::Backup::snapshot_window_ready($ready, []), 'snapshot done but no recovery point yet');
    ok(!Azure::Recovery::Backup::snapshot_window_ready($ready, [{ tier => 'InstantRP:Deleted' }]), 'deleted instant tier does not open the window');
    my $jobs = [
        { properties => { operation => 'Backup', entityFriendlyName => 'vm1', startTime => '2026-12-12T01:00:00Z' }, name => 'old' },
        { properties => { operation => 'Backup', entityFriendlyName => 'vm1', startTime => '2026-12-12T01:47:40.8945472Z' }, name => 'new' },
        { properties => { operation => 'Backup', entityFriendlyName => 'vm10', startTime => '2026-12-12T01:50:00Z' }, name => 'other' },
    ];
    is(Azure::Recovery::Backup::pick_backup_job($jobs, vm => 'vm1', since => '2026-12-12T01:47:40Z')->{name}, 'new', 'picks the new backup for this VM');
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
    my ($rc, $out) = run_cli('backup');
    isnt($rc, 0, 'backup without a subcommand fails');
    like($out, qr/usage: azcli backup items\|points\|trigger/, 'backup usage');
}

{
    my $id = "/subscriptions/$sub/resourceGroups/rg/providers/Microsoft.RecoveryServices/vaults/vault/backupFabrics/Azure/protectionContainers/c/protectedItems/item1";
    my ($rc, $out) = run_cli('--dry-run', 'backup', 'trigger', '--sub', $sub, '--item-id', $id);
    is($rc, 0, 'dry-run trigger does not need --rw');
    like($out, qr/IaasVMBackupRequest/, 'dry-run names the backup request');
    like($out, qr/protectedItems\/item1\/backup/, 'dry-run names the backup URL');
    ($rc, $out) = run_cli('--dry-run', 'backup', 'trigger', '--sub', $sub, '--until', 'snapshot', '--item-id', $id);
    is($rc, 0, 'dry-run snapshot wait does not call Azure');
    like($out, qr/until.*snapshot|snapshot/, 'dry-run names the snapshot wait');
    like($out, qr/IaasVMBackupRequest/, 'snapshot dry-run still names the backup request');
}

{
    my ($rc, $out) = run_cli('backup', 'trigger', '--sub', $sub, '--until', 'later', '--vm', 'vm1');
    isnt($rc, 0, 'unknown --until fails');
    like($out, qr/invalid --until/, 'unknown --until names the legal values');
    unlike($out, qr/backupProtectedItems/, 'unknown --until does not call Azure');
}

{
    my ($rc, $out) = run_cli('backup', 'trigger', '--sub', $sub, '--vm', 'vm1');
    isnt($rc, 0, 'trigger without --rw fails');
    like($out, qr/requires writes/, 'trigger tells the operator to pass --rw');
    unlike($out, qr/backupProtectedItems/, 'refused trigger does not call Azure');
}

done_testing();
