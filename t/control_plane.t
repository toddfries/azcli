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
use File::Temp qw(tempfile);
use Azure::Arm;
use Azure::Cli::Plane;
use Azure::Resources;
use Azure::Compute::Disk;
use Azure::Compute::DiskIO;
use Azure::Compute::Snapshot;
use Azure::Compute::VM;
use Azure::Network::NSG;
use Azure::Network::NIC;
use Azure::Network::VNet;
use Azure::Network::Subnet;
use Azure::Network::PublicIP;
use Azure::Network::Read;
use Azure::Storage::Account;
use Azure::Storage::SharedKey;
use Azure::Storage::Blob;

my $sub = '00000000-0000-0000-0000-000000000000';

# --- long-running operation phase ---
is(Azure::Arm::lro_phase(202, {}), 'pending', '202 pending');
is(Azure::Arm::lro_phase(200, { properties => { provisioningState => 'Updating' } }), 'pending', 'updating pending');
is(Azure::Arm::lro_phase(200, { status => 'InProgress' }), 'pending', 'inprogress pending');
is(Azure::Arm::lro_phase(200, { properties => { provisioningState => 'Succeeded' } }), 'done', 'succeeded done');
is(Azure::Arm::lro_phase(200, { properties => { provisioningState => 'ReadyToUpload' } }), 'done', 'ready to upload done');
is(Azure::Arm::lro_phase(200, { accessSAS => 'https://sas' }), 'done', 'sas body done');
is(Azure::Arm::lro_phase(200, { status => 'Failed' }), 'failed', 'failed');
is(Azure::Arm::lro_phase(204, undef), 'done', '204 done');
ok(Azure::Arm::is_operation_document({ status => 'Succeeded' }), 'operation document');
ok(!Azure::Arm::is_operation_document({ id => '/x', status => 'Succeeded' }), 'resource is not an operation document');
is(Azure::Arm::access_sas({ accessSAS => 'https://a' }), 'https://a', 'top-level sas');
is(Azure::Arm::access_sas({ properties => { output => { accessSAS => 'https://b' } } }), 'https://b', 'nested sas');

# --- urls ---
my $disk_url = Azure::Arm::item_url(
    sub => $sub, rg => 'rg1', provider => 'Microsoft.Compute', type => 'disks',
    name => 'd1', api => '2024-03-02',
);
like($disk_url, qr{/disks/d1\?api-version=2024-03-02\z}, 'disk url');
my $grant = Azure::Arm::item_url(
    sub => $sub, rg => 'rg1', provider => 'Microsoft.Compute', type => 'disks',
    name => 'd1', action => 'beginGetAccess', api => '2024-03-02',
);
like($grant, qr{/disks/d1/beginGetAccess\?}, 'grant url');
my $subnets = Azure::Arm::item_url(
    sub => $sub, rg => 'rg1', provider => 'Microsoft.Network', type => 'virtualNetworks',
    name => 'v1', child => 'subnets', api => '2023-09-01',
);
like($subnets, qr{/virtualNetworks/v1/subnets\?api-version=2023-09-01\z}, 'subnet list url');
my $rule = Azure::Arm::item_url(
    sub => $sub, rg => 'rg1', provider => 'Microsoft.Network', type => 'networkSecurityGroups',
    name => 'n1', child => 'securityRules', child_name => 'ssh', api => '2023-09-01',
);
like($rule, qr{/networkSecurityGroups/n1/securityRules/ssh\?}, 'nsg rule url');
my $arm_id = '/subscriptions/sub/resourceGroups/rg1/providers/Microsoft.Network/virtualNetworks/v1';
my $abs = Azure::Arm::id_url($arm_id, '2023-09-01');
like($abs, qr{\Ahttps://management\.azure\.com/subscriptions/sub/resourceGroups/rg1/providers/Microsoft\.Network/virtualNetworks/v1\?api-version=2023-09-01\z}, 'arm id becomes an absolute url');
my $already = Azure::Arm::id_url('https://management.azure.com/subscriptions/sub/resourceGroups/rg1/providers/Microsoft.Network/virtualNetworks/v1', '2023-09-01');
like($already, qr{\Ahttps://management\.azure\.com/subscriptions/sub/}, 'absolute id stays absolute');

my $res_url = Azure::Resources::resources_url(sub => $sub, type => 'Microsoft.Compute/disks', location => 'eastus');
like($res_url, qr/resourceType%20eq%20%27Microsoft.Compute%2Fdisks%27/, 'resource type filter encoded');
like($res_url, qr/location%20eq%20%27eastus%27/, 'location filter encoded');
my $prefix_url = Azure::Resources::resources_url(sub => $sub, type => 'Microsoft.Network');
unlike($prefix_url, qr/\$filter|%24filter/, 'namespace type is not a server filter');

ok(Azure::Resources::type_match('Microsoft.Network/virtualNetworks', 'Microsoft.Network'), 'namespace match');
ok(!Azure::Resources::type_match('Microsoft.Compute/disks', 'Microsoft.Network'), 'namespace miss');
ok(Azure::Resources::type_match('Microsoft.Compute/disks', 'Microsoft.Compute/disks'), 'exact type');
ok(!Azure::Resources::type_match('Microsoft.Compute/snapshots', 'Microsoft.Compute/disks'), 'exact miss');

my $filtered = Azure::Resources::filter_resources(
    [
        { name => 'a', type => 'Microsoft.Network/virtualNetworks', location => 'eastus' },
        { name => 'b', type => 'Microsoft.Compute/disks', location => 'eastus' },
        { name => 'c', type => 'Microsoft.Network/publicIPAddresses', location => 'westus' },
    ],
    type => 'Microsoft.Network',
    location => 'eastus',
);
is(scalar @$filtered, 1, 'one network resource in eastus');
is($filtered->[0]{name}, 'a', 'filtered name');

# --- disk and snapshot bodies ---
my $empty = Azure::Compute::Disk::empty_body(location => 'eastus', size_gb => 32);
is($empty->{properties}{creationData}{createOption}, 'Empty', 'empty disk');
is($empty->{properties}{diskSizeGB}, 32, 'size gb');
is($empty->{sku}{name}, 'Standard_LRS', 'default sku');
my $copy = Azure::Compute::Disk::copy_body(location => 'eastus', source => '/subscriptions/s/disks/d');
is($copy->{properties}{creationData}{createOption}, 'Copy', 'copy disk');
is($copy->{properties}{creationData}{sourceResourceId}, '/subscriptions/s/disks/d', 'copy source');
ok(!eval { Azure::Compute::Disk::upload_body(location => 'eastus', upload_bytes => 512); 1 }, 'upload min size');
my $up = Azure::Compute::Disk::upload_body(location => 'eastus', upload_bytes => $Azure::Compute::Disk::UPLOAD_MIN, os_type => 'Linux');
is($up->{properties}{creationData}{createOption}, 'Upload', 'upload disk');
is($up->{properties}{creationData}{uploadSizeBytes}, $Azure::Compute::Disk::UPLOAD_MIN, 'upload bytes');
is($up->{properties}{osType}, 'Linux', 'upload os type');
my $gb = Azure::Compute::Disk::grant_body(access => 'Write', duration => 60);
is($gb->{access}, 'Write', 'grant write');
is($gb->{durationInSeconds}, 60, 'grant duration');
is($gb->{fileFormat}, 'VHD', 'grant vhd');

my $snap = Azure::Compute::Snapshot::copy_body(
    location => 'eastus', source => '/subscriptions/s/disks/os', incremental => 1,
);
is($snap->{properties}{creationData}{createOption}, 'Copy', 'snapshot copy');
is(${ $snap->{properties}{incremental} }, 1, 'incremental snapshot');

# --- vhd pages ---
my $ranges = Azure::Compute::DiskIO::page_ranges(1024, 512);
is(scalar @$ranges, 2, 'two pages');
is($ranges->[1]{start}, 512, 'second page start');
is($ranges->[1]{end}, 1023, 'second page end');
is(Azure::Compute::DiskIO::sas_query('https://x/blob?sv=1', 'comp=page'), 'https://x/blob?sv=1&comp=page', 'sas comp');
ok(Azure::Compute::DiskIO::vhd_footer_ok('conectix' . ("\0" x 8)), 'footer cookie');
ok(!Azure::Compute::DiskIO::vhd_footer_ok('notavhd' . ("\0" x 8)), 'bad footer');
{
    my ($fh, $path) = tempfile(UNLINK => 1);
    binmode $fh;
    print $fh "x" x 512;
    close $fh;
    ok(!eval { Azure::Compute::DiskIO::check_vhd_path($path); 1 }, 'small file rejected');
    like($@, qr/20 MiB/, 'min size message');
}
is(Azure::Compute::DiskIO::vhd_size_from_disk({ properties => { diskSizeBytes => 4096 } }), 4608, 'vhd is disk plus footer');

# --- network bodies ---
my $vnet = Azure::Network::VNet::create_body(location => 'eastus', prefix => '10.0.0.0/16');
is($vnet->{properties}{addressSpace}{addressPrefixes}[0], '10.0.0.0/16', 'vnet prefix');
my $sn = Azure::Network::Subnet::create_body(prefix => '10.0.0.0/24', nsg_id => '/nsg');
is($sn->{properties}{addressPrefix}, '10.0.0.0/24', 'subnet prefix');
is($sn->{properties}{networkSecurityGroup}{id}, '/nsg', 'subnet nsg');
my $pip = Azure::Network::PublicIP::create_body(location => 'eastus');
is($pip->{sku}{name}, 'Standard', 'public ip sku');
is($pip->{properties}{publicIPAllocationMethod}, 'Static', 'public ip static');
ok(!eval { Azure::Network::PublicIP::create_body(location => 'eastus', sku => 'Standard', allocation => 'Dynamic'); 1 }, 'standard cannot be dynamic');

my $nic = Azure::Network::NIC::create_body(location => 'eastus', subnet_id => '/subnet', nsg_id => '/nsg', public_ip_id => '/pip');
is($nic->{properties}{ipConfigurations}[0]{properties}{subnet}{id}, '/subnet', 'nic subnet');
is($nic->{properties}{networkSecurityGroup}{id}, '/nsg', 'nic nsg');
is(${ $nic->{properties}{ipConfigurations}[0]{properties}{primary} }, 1, 'nic primary');

my $nsg_body = Azure::Network::NSG::create_body(location => 'eastus');
is(ref $nsg_body->{properties}{securityRules}, 'ARRAY', 'empty nsg rules');
my $rule_body = Azure::Network::NSG::rule_body(
    priority => 100, direction => 'inbound', access => 'allow', protocol => 'tcp', dest_port => '22',
);
is($rule_body->{properties}{direction}, 'Inbound', 'rule direction');
is($rule_body->{properties}{protocol}, 'Tcp', 'rule protocol');
is($rule_body->{properties}{destinationPortRange}, '22', 'rule port');
is($rule_body->{properties}{sourceAddressPrefix}, '*', 'rule src default');
ok(!eval { Azure::Network::NSG::rule_body(priority => 10, direction => 'Inbound', access => 'Allow', protocol => 'Tcp', dest_port => '22'); 1 }, 'priority floor');

my $view = Azure::Network::NSG::rules_from({
    properties => {
        securityRules => [ { name => 'ssh', properties => { priority => 100, access => 'Allow', direction => 'Inbound', protocol => 'Tcp', destinationPortRange => '22' } } ],
        defaultSecurityRules => [ { name => 'AllowVnetInBound', properties => { priority => 65000, access => 'Allow', direction => 'Inbound', protocol => '*' } } ],
    },
});
is($view->[0]{kind}, 'custom', 'custom rule');
is($view->[1]{kind}, 'default', 'default rule');
is(Azure::Network::Read::type_for('lb'), 'loadBalancers', 'lb kind');
is(Azure::Network::Read::type_for('route-table'), 'routeTables', 'route table kind');

# --- vm create ---
my $vm = Azure::Compute::VM::create_body(
    location => 'eastus', name => 'debian0', admin => 'debian', nic_id => '/nic',
    ssh_key => 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIExample',
);
is($vm->{properties}{hardwareProfile}{vmSize}, 'Standard_B1s', 'default size');
is($vm->{properties}{storageProfile}{imageReference}{publisher}, 'Debian', 'debian publisher');
is($vm->{properties}{storageProfile}{imageReference}{offer}, 'debian-12', 'debian offer');
is($vm->{properties}{storageProfile}{imageReference}{sku}, '12-gen2', 'debian sku');
is($vm->{properties}{storageProfile}{osDisk}{deleteOption}, 'Detach', 'os disk stays');
is(${ $vm->{properties}{osProfile}{linuxConfiguration}{disablePasswordAuthentication} }, 1, 'ssh disables password');
is($vm->{properties}{osProfile}{linuxConfiguration}{ssh}{publicKeys}[0]{path}, '/home/debian/.ssh/authorized_keys', 'authorized_keys path');
my $vm_pw = Azure::Compute::VM::create_body(
    location => 'eastus', name => 'debian0', admin => 'debian', nic_id => '/nic',
    password => 'a-long-password',
);
is(${ $vm_pw->{properties}{osProfile}{linuxConfiguration}{disablePasswordAuthentication} }, 0, 'password auth on');
ok(!eval { Azure::Compute::VM::create_body(location => 'eastus', name => 'n', admin => 'a', nic_id => '/n'); 1 }, 'vm needs a secret');
is(Azure::Compute::VM::computer_name('---Hello_World---'), 'Hello-World', 'computer name sanitized');
my $refs = Azure::Compute::VM::disk_refs({
    properties => {
        storageProfile => {
            osDisk => { managedDisk => { id => '/disks/os' } },
            dataDisks => [ { lun => 0, name => 'data', managedDisk => { id => '/disks/data' } } ],
        },
    },
});
is($refs->{osDisk}, '/disks/os', 'os disk id');
is($refs->{dataDisks}[0]{id}, '/disks/data', 'data disk id');

# --- storage ---
my $acct = Azure::Storage::Account::create_body(name => 'abc123', location => 'eastus');
is($acct->{kind}, 'StorageV2', 'storage kind');
is(${ $acct->{properties}{allowBlobPublicAccess} }, 0, 'no public blob');
ok(Azure::Storage::Account::valid_name('abc123'), 'account name ok');
ok(!Azure::Storage::Account::valid_name('AB'), 'account name rejected');
is(Azure::Storage::Blob::endpoint('abc123'), 'https://abc123.blob.core.windows.net', 'blob endpoint');
is(Azure::Storage::Blob::object_url(account => 'abc123', container => 'vhds', blob => 'a/b.vhd', query => 'comp=page'),
    'https://abc123.blob.core.windows.net/vhds/a/b.vhd?comp=page', 'blob url');

my $cr = Azure::Storage::SharedKey::canonical_resource(
    'myaccount',
    'https://myaccount.blob.core.windows.net/mycontainer?restype=container&comp=metadata',
);
is($cr, "/myaccount/mycontainer\ncomp:metadata\nrestype:container", 'canonical resource order');
my $root = Azure::Storage::SharedKey::canonical_resource(
    'myaccount',
    'https://myaccount.blob.core.windows.net/?comp=list',
);
is($root, "/myaccount/\ncomp:list", 'list containers resource');
my $sts = Azure::Storage::SharedKey::string_to_sign(
    method => 'GET',
    account => 'myaccount',
    url => 'https://myaccount.blob.core.windows.net/mycontainer?comp=metadata&restype=container&timeout=20',
    headers => {
        'x-ms-date' => 'Fri, 26 Jun 2015 23:39:12 GMT',
        'x-ms-version' => '2015-02-21',
    },
    content_length => 0,
);
is($sts, join("\n",
    'GET', ('') x 11,
    'x-ms-date:Fri, 26 Jun 2015 23:39:12 GMT',
    'x-ms-version:2015-02-21',
    '/myaccount/mycontainer',
    'comp:metadata',
    'restype:container',
    'timeout:20',
), 'shared key string to sign');
my ($auth_hdr, $sts2) = Azure::Storage::SharedKey::authorization(
    method => 'GET',
    account => 'myaccount',
    key => 'aaaa',
    url => 'https://myaccount.blob.core.windows.net/mycontainer?comp=metadata',
    headers => { 'x-ms-date' => 'Fri, 26 Jun 2015 23:39:12 GMT', 'x-ms-version' => '2015-02-21' },
    content_length => 0,
);
like($auth_hdr, qr/\ASharedKey myaccount:/, 'shared key header');
like($sts2, qr/\AGET\n/, 'string starts with the verb');

my $xml = <<'XML';
<?xml version="1.0" encoding="utf-8"?>
<EnumerationResults>
  <Containers>
    <Container><Name>vhds</Name></Container>
    <Container><Name>images</Name></Container>
  </Containers>
  <NextMarker>next</NextMarker>
</EnumerationResults>
XML
my $parsed = Azure::Storage::Blob::parse_list($xml);
is($parsed->{items}[0]{name}, 'vhds', 'container name');
is($parsed->{items}[1]{name}, 'images', 'second container');
is($parsed->{nextMarker}, 'next', 'next marker');
my $blobs = Azure::Storage::Blob::parse_list(<<'XML');
<EnumerationResults><Blobs><Blob><Name>disk.vhd</Name><Properties><Content-Length>512</Content-Length><BlobType>PageBlob</BlobType></Properties></Blob></Blobs><NextMarker></NextMarker></EnumerationResults>
XML
is($blobs->{items}[0]{blobType}, 'PageBlob', 'blob type');
is($blobs->{items}[0]{contentLength}, '512', 'blob length');
is($blobs->{nextMarker}, '', 'empty marker');

my $id = Azure::Arm::arm_id(
    sub => $sub, rg => 'rg', provider => 'Microsoft.Network', type => 'virtualNetworks',
    name => 'vnet', child => 'subnets', child_name => 'sub',
);
is($id, "/subscriptions/$sub/resourceGroups/rg/providers/Microsoft.Network/virtualNetworks/vnet/subnets/sub", 'subnet id');

{
    package AzcliCallProbe;
    sub list_subscription { return [@_]; }
}
my $called = Azure::Cli::Plane::_pkg_call('AzcliCallProbe', 'list_subscription', 'token-value', 'sub-id');
is_deeply($called, ['token-value', 'sub-id'], 'package call keeps the token out of the subscription slot');

done_testing();
