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
use File::Temp qw(tempdir);
use JSON qw(decode_json);
use Azure::Vmcli::Names;
use Azure::Vmcli::State;
use Azure::Compute::RestorePoint;

{
    is(Azure::Vmcli::Names::point_name(0), 'vmcli-helloworld0', 'first name');
    is(Azure::Vmcli::Names::point_name(12), 'vmcli-helloworld12', 'later name');
    is(Azure::Vmcli::Names::index_of('vmcli-helloworld7'), 7, 'index');
    ok(!defined Azure::Vmcli::Names::index_of('other'), 'unrelated name');
    is(Azure::Vmcli::Names::default_collection('app01'), 'vmcli-app01', 'collection from vm');
    is(Azure::Vmcli::Names::next_index(local_next => 0), 0, 'local only starts at 0');
    is(Azure::Vmcli::Names::next_index(
        local_next => 0,
        remote_names => ['vmcli-helloworld0', 'notes', 'vmcli-helloworld2'],
    ), 3, 'remote max plus one wins');
    is(Azure::Vmcli::Names::next_index(
        local_next => 8,
        remote_names => ['vmcli-helloworld1'],
    ), 8, 'local counter ahead of remote is kept');
    is(Azure::Vmcli::Names::next_index(
        local_next => 4,
        remote_names => undef,
    ), 4, 'skipped list uses local only');
}

{
    my $body = Azure::Compute::RestorePoint::collection_body(
        { id => '/subscriptions/s/resourceGroups/rg/providers/Microsoft.Compute/virtualMachines/app01',
          location => 'eastus' },
    );
    is($body->{location}, 'eastus', 'collection location');
    is($body->{properties}{source}{id}, '/subscriptions/s/resourceGroups/rg/providers/Microsoft.Compute/virtualMachines/app01', 'source vm');
    is(${ $body->{properties}{instantAccess} }, 1, 'instant access default on');
    my $off = Azure::Compute::RestorePoint::collection_body(
        { id => 'id', location => 'eastus' },
        instant_access => 0,
    );
    is(${ $off->{properties}{instantAccess} }, 0, 'instant access off');
    is(Azure::Compute::RestorePoint::restore_point_body('vmcli-helloworld0')->{name},
        'vmcli-helloworld0', 'point body name');
    like(Azure::Compute::RestorePoint::points_url('sub', 'rg', 'vmcli-app01'),
        qr{restorePointCollections/vmcli-app01/restorePoints\?api-version=2025-04-01},
        'default restore point api');
    local $Azure::Compute::RestorePoint::API = '2024-07-01';
    like(Azure::Compute::RestorePoint::collection_url('sub', 'rg', 'c'),
        qr{api-version=2024-07-01}, 'localized api version');
}

{
    ok(!Azure::Compute::RestorePoint::point_ready({
        properties => { provisioningState => 'Succeeded' },
    }), 'succeeded without disk progress is not ready');
    ok(Azure::Compute::RestorePoint::point_ready({
        properties => {
            provisioningState => 'Succeeded',
            instanceView => {
                diskRestorePoints => [
                    { replicationStatus => { completionPercent => 100 } },
                    { completionPercent => 100 },
                ],
            },
        },
    }), 'all disks at 100');
    ok(!Azure::Compute::RestorePoint::point_ready({
        properties => {
            provisioningState => 'Succeeded',
            instanceView => {
                diskRestorePoints => [
                    { completionPercent => 40 },
                ],
            },
        },
    }), 'partial copy not ready');
    ok(Azure::Compute::RestorePoint::point_ready({
        properties => {
            provisioningState => 'Succeeded',
            sourceMetadata => {
                storageProfile => {
                    osDisk => { diskRestorePoint => { id => '/subscriptions/x/diskRestorePoints/os' } },
                    dataDisks => [],
                },
            },
        },
    }), 'succeeded sourceMetadata disk id is ready');
    ok(!Azure::Compute::RestorePoint::point_ready({
        properties => {
            provisioningState => 'Succeeded',
            sourceMetadata => {
                storageProfile => {
                    osDisk => { name => 'os' },
                    dataDisks => [ { name => 'data' } ],
                },
            },
        },
    }), 'sourceMetadata without disk restore point ids is not ready');
    is(Azure::Compute::RestorePoint::list_failure_class(
        "HTTP GET https://x failed: 403 Forbidden\nAuthorizationFailed"),
        'denied', '403 is denied');
    is(Azure::Compute::RestorePoint::list_failure_class(
        "HTTP GET https://x failed: 404 Not Found\n"),
        'missing', '404 is missing collection');
    is(Azure::Compute::RestorePoint::list_failure_class(
        "HTTP GET https://x failed: 500 Internal\n"),
        'http', 'other http stays a hard error');
    ok(!defined Azure::Compute::RestorePoint::list_failure_class('timeout'), 'non-http');
}

{
    local $ENV{AZCLI_VMCLI_DIR} = tempdir(CLEANUP => 1);
    ok(!Azure::Vmcli::State::list_denied('sub-a'), 'no deny yet');
    my $list = Azure::Vmcli::State::read_counters();
    is_deeply($list, [], 'empty counters');
    is(Azure::Vmcli::State::next_for($list, 'vmcli-app01'), 0, 'missing collection is 0');
    Azure::Vmcli::State::set_next($list, 'vmcli-app01', 1);
    Azure::Vmcli::State::set_next($list, 'vmcli-db01', 4);
    Azure::Vmcli::State::write_counters($list);
    my $again = Azure::Vmcli::State::read_counters();
    is(Azure::Vmcli::State::next_for($again, 'vmcli-app01'), 1, 'counter persisted');
    is(Azure::Vmcli::State::next_for($again, 'vmcli-db01'), 4, 'second collection');
    Azure::Vmcli::State::set_next($again, 'vmcli-app01', 2);
    Azure::Vmcli::State::write_counters($again);
    is(Azure::Vmcli::State::next_for(Azure::Vmcli::State::read_counters(), 'vmcli-app01'),
        2, 'counter updated in place');
    Azure::Vmcli::State::remember_denied('sub-a', 403, "HTTP GET https://x failed: 403 Forbidden\n");
    ok(Azure::Vmcli::State::list_denied('sub-a'), 'one 403 is remembered');
    ok(!Azure::Vmcli::State::list_denied('sub-b'), 'other subscription still lists');
    my $raw = do {
        open my $fh, '<', Azure::Vmcli::State::deny_path() or die $!;
        local $/; <$fh>;
    };
    my $doc = decode_json($raw);
    is($doc->{subscriptions}{'sub-a'}{status}, 403, 'deny file records status');
}

done_testing();
