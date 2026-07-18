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
use Azure::Recovery::Vault;
use Azure::Recovery::Replication;

# --- vault helpers ---
{
    is(Azure::Recovery::Vault::resource_group_from_id(
        '/subscriptions/x/resourceGroups/rg-asr/providers/Microsoft.RecoveryServices/vaults/v1'),
        'rg-asr', 'vault rg from id');
    my $s = Azure::Recovery::Vault::slim({
        name => 'v1', location => 'eastus',
        id => '/subscriptions/x/resourceGroups/rg1/providers/Microsoft.RecoveryServices/vaults/v1',
    });
    is($s->{resourceGroup}, 'rg1', 'slim vault rg');
    is($s->{name}, 'v1', 'slim vault name');
}

# --- reprotect scenario match ---
{
    ok(Azure::Recovery::Replication::is_reprotect_scenario('Reprotect'), 'Reprotect');
    ok(Azure::Recovery::Replication::is_reprotect_scenario('AzureToAzureReprotect'), 'A2A reprotect');
    ok(Azure::Recovery::Replication::is_reprotect_scenario('SwitchProtection'), 'SwitchProtection');
    ok(Azure::Recovery::Replication::is_reprotect_scenario('ReverseReplicate'), 'Reverse');
    ok(!Azure::Recovery::Replication::is_reprotect_scenario('TestFailover'), 'not TFO');
    ok(!Azure::Recovery::Replication::is_reprotect_scenario('None'), 'not None');
    ok(!Azure::Recovery::Replication::is_reprotect_scenario(''), 'empty');
}

# --- job active state ---
{
    ok(Azure::Recovery::Replication::is_active_job_state('InProgress'), 'InProgress');
    ok(Azure::Recovery::Replication::is_active_job_state('NotStarted'), 'NotStarted');
    ok(!Azure::Recovery::Replication::is_active_job_state('Succeeded'), 'Succeeded not active');
    ok(!Azure::Recovery::Replication::is_active_job_state('Failed'), 'Failed not active');
}

# --- slim disk / item (A2A style) ---
{
    my $item = {
        name => 'pe-guid-1',
        id   => '/subscriptions/x/resourceGroups/rg/providers/Microsoft.RecoveryServices/vaults/v/replicationProtectedItems/pe-guid-1',
        properties => {
            friendlyName => 'vm-app01',
            protectionState => 'Protected',
            protectionStateDescription => 'Protected',
            replicationHealth => 'Normal',
            activeLocation => 'Primary',
            primaryFabricFriendlyName => 'eastus',
            recoveryFabricFriendlyName => 'westus',
            currentScenario => {
                scenarioName => 'None',
                jobId => '/.../replicationJobs/None',
                startTime => '1753-01-01T01:01:01Z',
            },
            providerSpecificDetails => {
                instanceType => 'A2A',
                rpoInSeconds => 30,
                monitoringJobType => '',
                protectedManagedDisks => [
                    {
                        diskName => 'vm-app01_OsDisk',
                        diskState => 'Protected',
                        dataPendingAtSourceAgentInMB => 0,
                        dataPendingInStagingStorageAccountInMB => 0,
                        monitoringPercentageCompletion => 100,
                        resyncRequired => \0,
                    },
                ],
            },
        },
    };
    my $s = Azure::Recovery::Replication::slim_item($item, vault => 'v1', rg => 'rg1');
    is($s->{friendlyName}, 'vm-app01', 'item friendly');
    is($s->{diskCount}, 1, 'one disk');
    is($s->{disks}[0]{diskName}, 'vm-app01_OsDisk', 'disk name');
    ok(!Azure::Recovery::Replication::item_needs_attention($s), 'steady protected ok');
}

# --- item with reprotect + disk sync in progress ---
{
    my $item = {
        name => 'pe-2',
        properties => {
            friendlyName => 'vm-db01',
            protectionState => 'UnplannedFailoverProtectionDisableInProgress',
            replicationHealth => 'Warning',
            currentScenario => {
                scenarioName => 'Reprotect',
                jobId => '/subscriptions/x/.../replicationJobs/job-99',
                startTime => '2026-07-18T10:00:00Z',
            },
            providerSpecificDetails => {
                instanceType => 'A2A',
                monitoringJobType => 'DeltaSync',
                monitoringPercentageCompletion => 42,
                protectedManagedDisks => [
                    {
                        diskName => 'os',
                        diskState => 'InitialReplicationPending',
                        dataPendingAtSourceAgentInMB => 120.5,
                        dataPendingInStagingStorageAccountInMB => 50,
                        monitoringPercentageCompletion => 42,
                        monitoringJobType => 'DeltaSync',
                        resyncRequired => \1,
                    },
                    {
                        diskName => 'data1',
                        diskState => 'Protected',
                        dataPendingAtSourceAgentInMB => 0,
                        dataPendingInStagingStorageAccountInMB => 0,
                        monitoringPercentageCompletion => 100,
                    },
                ],
            },
        },
    };
    my $s = Azure::Recovery::Replication::slim_item($item, vault => 'v1', rg => 'rg1');
    ok(Azure::Recovery::Replication::item_needs_attention($s), 'busy item needs attention');
    is($s->{currentScenario}, 'Reprotect', 'scenario reprotect');
    is($s->{monitoringPct}, 42, 'vm mon pct');
    ok($s->{pendingSourceMB} > 0, 'pending source rolled up');
    is(scalar @{ $s->{disks} }, 2, 'two disks');
}

# --- slim job ---
{
    my $job = {
        name => 'job-1',
        properties => {
            scenarioName => 'AzureToAzureReprotect',
            friendlyName => 'Reprotect',
            state => 'InProgress',
            stateDescription => 'Running',
            startTime => '2026-07-18T11:00:00Z',
            targetObjectName => 'vm-db01',
            targetInstanceType => 'ProtectionEntity',
            tasks => [
                { friendlyName => 'Prepare', state => 'Succeeded' },
                { friendlyName => 'Sync disks', state => 'InProgress' },
            ],
            errors => [],
        },
    };
    my $j = Azure::Recovery::Replication::slim_job($job, vault => 'v1', rg => 'rg1');
    is($j->{scenarioName}, 'AzureToAzureReprotect', 'job scenario');
    ok(Azure::Recovery::Replication::is_reprotect_scenario($j->{scenarioName}), 'job is reprotect');
    ok(Azure::Recovery::Replication::is_active_job_state($j->{state}), 'job active');
    is(scalar @{ $j->{tasks} }, 2, 'tasks');
}

# --- text dashboard ---
{
    my $st = {
        subscriptionId => 'sub-x',
        summary => {
            vaults => 1,
            items_total => 2,
            items_attention => 1,
            jobs_active => 1,
            reprotect_jobs_active => 1,
            errors => 0,
        },
        errors => [],
        reprotect_jobs_active => [
            {
                state => 'InProgress',
                scenarioName => 'Reprotect',
                friendlyName => 'Reprotect',
                targetObjectName => 'vm-db01',
                resourceGroup => 'rg1',
                vault => 'v1',
                startTime => '2026-07-18T11:00:00Z',
                tasks => [
                    { name => 'Sync disks', state => 'InProgress' },
                ],
            },
        ],
        reprotect_jobs => [],
        active_jobs => [],
        sync_items => [
            {
                friendlyName => 'vm-db01',
                protectionState => 'Reprotecting',
                replicationHealth => 'Warning',
                currentScenario => 'Reprotect',
                monitoringPct => 42,
                rpoSeconds => undef,
                resourceGroup => 'rg1',
                vault => 'v1',
                pendingSourceMB => 120.5,
                pendingStagingMB => 50,
                disks => [
                    {
                        diskName => 'os',
                        diskState => 'InitialReplicationPending',
                        pct => 42,
                        pendingSourceMB => 120.5,
                        pendingStagingMB => 50,
                        resyncRequired => 1,
                        monitoringJobType => 'DeltaSync',
                    },
                ],
            },
        ],
    };
    my $text = Azure::Recovery::Replication::format_status_text($st);
    like($text, qr/ASR status/, 'header');
    like($text, qr/Reprotect jobs \(active\)/, 'reprotect section');
    like($text, qr/Disk sync/, 'disk section');
    like($text, qr/vm-db01/, 'vm name');
    like($text, qr/42%/, 'progress');
    like($text, qr/PEND_SRC_MB|pending_src|120\.5/, 'pending source');
    like($text, qr/^STATE\s+SCENARIO/m, 'job table header aligned');
    like($text, qr/^NAME\s+STATE\s+HEALTH/m, 'item table header aligned');
}

{
    my $items = [
        {
            friendlyName => 'short',
            protectionState => 'Protected',
            replicationHealth => 'Normal',
            currentScenario => '',
            monitoringPct => undef,
            rpoSeconds => 30,
            resourceGroup => 'rg',
            vault => 'v',
            primaryFabric => 'eastus',
            recoveryFabric => 'westus',
            instanceType => 'A2A',
            diskCount => 1,
            disks => [
                { diskName => 'os', diskState => 'Protected', pct => 100,
                  pendingSourceMB => 0, pendingStagingMB => 0, resyncRequired => 0 },
            ],
        },
        {
            friendlyName => 'very-long-vm-name-here',
            protectionState => 'Reprotecting',
            replicationHealth => 'Warning',
            currentScenario => 'Reprotect',
            monitoringPct => 5,
            rpoSeconds => undef,
            pendingSourceMB => 1.5,
            pendingStagingMB => 2.5,
            resourceGroup => 'rg-long',
            vault => 'vault1',
            primaryFabric => 'centralus',
            recoveryFabric => 'eastus2',
            instanceType => 'A2A',
            diskCount => 1,
            disks => [],
        },
    ];
    my $text = Azure::Recovery::Replication::format_items_text($items, title => 'ASR items');
    like($text, qr/^NAME\s+STATE\s+HEALTH/m, 'items header');
    my @lines = split /\n/, $text;
    my ($hdr) = grep { /^NAME\s+STATE\s+HEALTH/ } @lines;
    ok($hdr, 'found items header line');
    my $state_idx = index($hdr, 'STATE');
    my @item_lines = grep { /^(short|very-long)/ } @lines;
    is(scalar @item_lines, 2, 'two item data rows');
    is(index($item_lines[0], 'Protected'), $state_idx, 'short row STATE aligned');
    is(index($item_lines[1], 'Reprotecting'), $state_idx, 'long row STATE aligned');
}

# --- InMageRcm-style resync fields ---
{
    my $item = {
        name => 'pe-3',
        properties => {
            friendlyName => 'onprem-vm',
            protectionState => 'Resynchronizing',
            replicationHealth => 'Critical',
            currentScenario => { scenarioName => 'None' },
            providerSpecificDetails => {
                instanceType => 'InMageRcm',
                resyncProgressPercentage => 15,
                protectedDisks => [
                    {
                        diskName => 'Hard disk 1',
                        diskState => 'Protected',
                        resyncDetails => {
                            progressPercentage => 15,
                            progressHealth => 'InProgress',
                            transferredBytes => 1000,
                        },
                        dataPendingAtSourceAgentInMB => 10,
                    },
                ],
            },
        },
    };
    my $s = Azure::Recovery::Replication::slim_item($item, vault => 'v', rg => 'r');
    ok(Azure::Recovery::Replication::item_needs_attention($s), 'resync needs attention');
    is($s->{monitoringPct}, 15, 'resync pct from provider');
    is($s->{disks}[0]{pct}, 15, 'disk resync pct');
}

# --- negatives ---
{
    eval { Azure::Recovery::Replication::list_protected_items('t', undef, 'rg', 'v') };
    like($@, qr/subscription required/, 'items need sub');
    eval { Azure::Recovery::Vault::list_subscription('t', undef) };
    like($@, qr/subscription required/, 'vaults need sub');
    ok(!defined Azure::Recovery::Replication::slim_item(undef), 'slim undef item');
    ok(!Azure::Recovery::Replication::item_needs_attention(undef), 'attention undef');
}

done_testing();
