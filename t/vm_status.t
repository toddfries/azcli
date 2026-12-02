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
use Azure::Compute::VM;

sub iv {
    my (%p) = @_;
    return {
        computerName => $p{computer} // 'host1',
        osName        => $p{os} // 'ubuntu',
        osVersion    => '22.04',
        hyperVGeneration => 'V2',
        platformFaultDomain => 0,
        platformUpdateDomain => 0,
        vmAgent => {
            vmAgentVersion => $p{agent_ver} // '2.7.0',
            statuses => [
                {
                    code => 'ProvisioningState/succeeded',
                    level => 'Info',
                    displayStatus => $p{agent} // 'Ready',
                },
            ],
        },
        vmHealth => {
            status => {
                code => 'HealthState/healthy',
                displayStatus => $p{health} // 'Healthy',
                level => 'Info',
            },
        },
        disks => $p{disks} // [
            {
                name => 'os',
                statuses => [
                    { code => 'ProvisioningState/succeeded', level => 'Info', displayStatus => 'Provisioning succeeded' },
                ],
            },
        ],
        extensions => $p{ext} // [],
        statuses => [
            {
                code => 'ProvisioningState/succeeded',
                level => 'Info',
                displayStatus => 'Provisioning succeeded',
            },
            {
                code => 'PowerState/' . ($p{power} // 'running'),
                level => 'Info',
                displayStatus => $p{power_disp} // ('VM ' . ($p{power} // 'running')),
            },
        ],
    };
}

# --- parse / power bucket ---
{
    my $st = Azure::Compute::VM::parse_statuses([
        { code => 'PowerState/running', displayStatus => 'VM running', level => 'Info' },
        { code => 'ProvisioningState/succeeded', displayStatus => 'Provisioning succeeded' },
    ]);
    is($st->{powerstate}{value}, 'running', 'power value');
    is($st->{provisioningstate}{value}, 'succeeded', 'prov value');
    is(Azure::Compute::VM::power_bucket('running'), 'online', 'running online');
    is(Azure::Compute::VM::power_bucket('starting'), 'online', 'starting online');
    is(Azure::Compute::VM::power_bucket('deallocated'), 'offline', 'deallocated offline');
    is(Azure::Compute::VM::power_bucket('stopped'), 'offline', 'stopped offline');
    is(Azure::Compute::VM::power_bucket('weird'), 'other', 'unknown other');
    ok(Azure::Compute::VM::is_online('running'), 'is_online');
    ok(!Azure::Compute::VM::is_online('deallocated'), 'not online');
}

# --- slim_runtime from bare IV ---
{
    my $rt = Azure::Compute::VM::slim_runtime(iv(power => 'running'));
    is($rt->{power}, 'running', 'rt power');
    is($rt->{powerBucket}, 'online', 'rt bucket');
    is($rt->{online}, 1, 'rt online');
    is($rt->{agent}, 'Ready', 'rt agent');
    is($rt->{agentVersion}, '2.7.0', 'rt agent ver');
    is($rt->{health}, 'Healthy', 'rt health');
    is($rt->{computerName}, 'host1', 'computer');
}

# --- slim_runtime from VM with nested properties.instanceView ---
{
    my $vm = {
        name => 'vm1',
        location => 'eastus',
        id => '/subscriptions/x/resourceGroups/rg1/providers/Microsoft.Compute/virtualMachines/vm1',
        properties => {
            hardwareProfile => { vmSize => 'Standard_D2s_v3' },
            instanceView => iv(power => 'deallocated', power_disp => 'VM deallocated'),
        },
    };
    my $rt = Azure::Compute::VM::slim_runtime($vm);
    is($rt->{power}, 'deallocated', 'nested IV power');
    is($rt->{powerBucket}, 'offline', 'nested offline');
    my $row = Azure::Compute::VM::slim_status_row($vm);
    is($row->{name}, 'vm1', 'row name');
    is($row->{vmSize}, 'Standard_D2s_v3', 'row size');
    is($row->{resourceGroup}, 'rg1', 'row rg');
    is($row->{power}, 'deallocated', 'row power');
}

# --- power_matches filter ---
{
    my $on  = { power => 'running', powerBucket => 'online' };
    my $off = { power => 'deallocated', powerBucket => 'offline' };
    ok(Azure::Compute::VM::power_matches($on, 'all'), 'all');
    ok(Azure::Compute::VM::power_matches($on, 'online'), 'online bucket');
    ok(Azure::Compute::VM::power_matches($on, 'running'), 'running exact');
    ok(Azure::Compute::VM::power_matches($off, 'offline'), 'offline');
    ok(Azure::Compute::VM::power_matches($off, 'down'), 'down alias');
    ok(!Azure::Compute::VM::power_matches($on, 'offline'), 'online not offline');
    my $starting = { power => 'starting', powerBucket => 'online' };
    my $stopping = { power => 'stopping', powerBucket => 'offline' };
    my $deallocating = { power => 'deallocating', powerBucket => 'offline' };
    ok(Azure::Compute::VM::power_matches($starting, 'online'), 'status bucket starting is online');
    ok(Azure::Compute::VM::power_matches($stopping, 'offline'), 'status bucket stopping is offline');
    ok(!Azure::Compute::VM::power_reached($starting, 'online'), 'wait online ignores starting');
    ok(Azure::Compute::VM::power_reached($on, 'online'), 'wait online is running');
    ok(!Azure::Compute::VM::power_reached($stopping, 'offline'), 'wait offline ignores stopping');
    ok(!Azure::Compute::VM::power_reached($deallocating, 'offline'), 'wait offline ignores deallocating');
    ok(Azure::Compute::VM::power_reached($off, 'offline'), 'wait offline accepts deallocated');
    ok(Azure::Compute::VM::power_reached({ power => 'stopped' }, 'offline'), 'wait offline accepts stopped');
    ok(Azure::Compute::VM::power_reached($starting, 'starting'), 'exact transitional still matches');
    ok(!Azure::Compute::VM::power_reached($off, 'stopped'), 'deallocated is not stopped');
}

# --- text table ---
{
    my $result = {
        subscriptionId => 'sub-x',
        count => 2,
        online => 1,
        offline => 1,
        other => 0,
        by_power => { running => 1, deallocated => 1 },
        vms => [
            {
                name => 'app01', power => 'running', powerDisplay => 'VM running',
                powerBucket => 'online', provisioning => 'succeeded',
                provisioningDisplay => 'Provisioning succeeded',
                agent => 'Ready', agentVersion => '2.7.0', health => 'Healthy',
                vmSize => 'Standard_D2s_v3', osName => 'ubuntu', computerName => 'app01',
                resourceGroup => 'rg-a', location => 'centralus', zone => '1',
                disksUnhealthy => 0, extensionsUnhealthy => 0, rebootPending => 'no',
            },
            {
                name => 'db01-longer', power => 'deallocated', powerDisplay => 'VM deallocated',
                powerBucket => 'offline', provisioning => 'succeeded',
                provisioningDisplay => 'Provisioning succeeded',
                agent => '-', agentVersion => '', health => '',
                vmSize => 'Standard_E4s_v3', osName => '', computerName => '',
                resourceGroup => 'rg-b', location => 'eastus2', zone => '',
                disksUnhealthy => 0, extensionsUnhealthy => 0, rebootPending => '',
            },
        ],
    };
    my $text = Azure::Compute::VM::format_status_text($result);
    like($text, qr/VM status/, 'header');
    like($text, qr/online\s+1/, 'online count');
    like($text, qr/^NAME\s+POWER\s+BUCKET/m, 'table header');
    my @lines = split /\n/, $text;
    my ($hdr) = grep { /^NAME\s+POWER/ } @lines;
    my $pidx = index($hdr, 'POWER');
    my @data = grep { /^(app01|db01)/ } @lines;
    is(scalar @data, 2, 'two data rows');
    is(index($data[0], 'VM running'), $pidx, 'POWER col aligned row1');
    is(index($data[1], 'VM deallocated'), $pidx, 'POWER col aligned row2');
}

# --- disk/extension issue counts ---
{
    my $rt = Azure::Compute::VM::slim_runtime(iv(
        power => 'running',
        disks => [
            {
                name => 'bad-disk',
                statuses => [
                    { code => 'ProvisioningState/failed', level => 'Error', displayStatus => 'Failed' },
                ],
            },
        ],
        ext => [
            {
                name => 'bad-ext',
                type => 'CustomScript',
                statuses => [
                    { code => 'ProvisioningState/failed', level => 'Error', displayStatus => 'Failed' },
                ],
            },
        ],
    ));
    is($rt->{disksUnhealthy}, 1, 'disk issue');
    is($rt->{extensionsUnhealthy}, 1, 'ext issue');
}

# --- negatives ---
{
    ok(!defined Azure::Compute::VM::slim_runtime(undef), 'slim undef');
    ok(!defined Azure::Compute::VM::slim_runtime({}), 'slim empty');
    eval { Azure::Compute::VM::list_status_subscription('t', undef) };
    like($@, qr/subscription required/, 'status list needs sub');
    eval { Azure::Compute::VM::instance_view('t', undef, 'rg', 'vm') };
    like($@, qr/subscription required/, 'instance_view needs sub');
}

done_testing();
