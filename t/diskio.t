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
use URI;
use Azure::Opts;
use Azure::Compute::VM;
use Azure::Monitor::Metrics;

my $now = 1_700_000_000;
my $span = Azure::Monitor::Metrics::timespan(1, $now);
is($span, Azure::Monitor::Metrics::iso_utc($now - 240) . '/' . Azure::Monitor::Metrics::iso_utc($now),
    'timespan keeps three extra minutes');

{
    local $Azure::Monitor::Metrics::API = Azure::Opts::api_pin($Azure::Monitor::Metrics::API, undef);
    my $url = Azure::Monitor::Metrics::metrics_url(
        '/subscriptions/00000000-0000-0000-0000-000000000002/resourceGroups/rg/providers/Microsoft.Compute/disks/os1',
        names => [Azure::Monitor::Metrics::disk_metric_names()],
        minutes => 1,
        now => $now,
    );
    my $u = URI->new($url);
    my %q = $u->query_form;
    is($q{'api-version'}, '2018-01-01', 'metrics api pin');
    is($q{interval}, 'PT1M', 'one minute grain');
    is($q{aggregation}, 'Average', 'average aggregation');
    like($q{metricnames}, qr/Composite Disk Read Operations\/sec/, 'read ops metric');
    like($q{metricnames}, qr/Composite Disk Write Bytes\/sec/, 'write bytes metric');
    is($q{timespan}, $span, 'timespan query');
    like($u->path, qr{/disks/os1/providers/microsoft\.insights/metrics\z}, 'metrics path on the disk');
}

sub _series {
    my ($name, @rows) = @_;
    return {
        name => { value => $name },
        timeseries => [ {
            data => [ map { { timeStamp => $_->[0], average => $_->[1] } } @rows ],
        } ],
    };
}

my $t1 = '2026-12-11T20:00:00Z';
my $t2 = '2026-12-11T20:01:00Z';
my $t3 = '2026-12-11T20:02:00Z';

my $disk_payload = {
    value => [
        _series($Azure::Monitor::Metrics::DISK_READ_OPS,   [$t1, 1], [$t2, 2], [$t3, undef]),
        _series($Azure::Monitor::Metrics::DISK_WRITE_OPS,  [$t1, 3], [$t2, 4], [$t3, undef]),
        _series($Azure::Monitor::Metrics::DISK_READ_BYTES, [$t1, 10], [$t2, 20], [$t3, undef]),
        _series($Azure::Monitor::Metrics::DISK_WRITE_BYTES,[$t1, 30], [$t2, 40], [$t3, undef]),
    ],
};

{
    my $pts = Azure::Monitor::Metrics::points_for($disk_payload, $Azure::Monitor::Metrics::DISK_READ_OPS);
    is(scalar(@$pts), 2, 'null average is dropped');
    is($pts->[-1]{value}, 2, 'latest closed read ops');
}

my $vm = {
    properties => {
        storageProfile => {
            osDisk => {
                name => 'os1',
                managedDisk => { id => '/disks/os1' },
            },
            dataDisks => [
                { name => 'data0', lun => 0, managedDisk => { id => '/disks/data0' } },
                { name => 'skip', lun => 1 },
            ],
        },
    },
};
my $listed = Azure::Compute::VM::managed_disk_list($vm);
is(scalar(@$listed), 2, 'managed disks only');
is($listed->[0]{role}, 'os', 'os disk first');
ok(!defined $listed->[0]{lun}, 'os disk has no lun');
is($listed->[1]{lun}, 0, 'data lun 0 is kept');

my $data_payload = {
    value => [
        _series($Azure::Monitor::Metrics::DISK_READ_OPS,   [$t2, 5]),
        _series($Azure::Monitor::Metrics::DISK_WRITE_OPS,  [$t2, 6]),
        _series($Azure::Monitor::Metrics::DISK_READ_BYTES, [$t2, 50]),
        _series($Azure::Monitor::Metrics::DISK_WRITE_BYTES,[$t2, 60]),
    ],
};

my $report = Azure::Monitor::Metrics::disk_report(
    vm => 'vm1',
    resourceGroup => 'rg',
    minutes => 1,
    disks => [
        { name => 'os1', role => 'os', lun => undef, payload => $disk_payload },
        { name => 'data0', role => 'data', lun => 0, payload => $data_payload },
    ],
);
is($report->{interval}, 'PT1M', 'disk report grain');
is(scalar(@{ $report->{disks}[0]{samples} }), 1, 'one closed minute');
is($report->{disks}[0]{samples}[0]{time}, $t2, 'latest minute');
is($report->{disks}[0]{samples}[0]{readOperations}, 2, 'os read ops');
is($report->{disks}[0]{samples}[0]{writeBytes}, 40, 'os write bytes');
is($report->{disks}[1]{samples}[0]{readOperations}, 5, 'data read ops');
my $text = Azure::Monitor::Metrics::format_diskio_text($report);
like($text, qr/r\/s   read operations\/sec/, 'diskio legend names read ops');
like($text, qr/wB\/s  write bytes\/sec/, 'diskio legend names write bytes');
like($text, qr/^1 os1 \(os\)$/m, 'disk key numbers the os disk');
like($text, qr/^2 data0$/m, 'disk key numbers the data disk');
my $line = Azure::Monitor::Metrics::format_diskio_line($report);
is(scalar(() = $line =~ /\n/g), 1, 'disk values share one line');
like($line, qr/2\s+4\s+20\s+40\s+5\s+6\s+50\s+60/, 'both disks are on that line');
like($text, qr/scale k=1000 M=1e6 G=1e9 T=1e12, each column 5/, 'legend names the scale');

is(Azure::Monitor::Metrics::_fit5(undef), '    -', 'missing value is five characters');
is(Azure::Monitor::Metrics::_fit5(0), '    0', 'zero stays plain');
is(Azure::Monitor::Metrics::_fit5(12.5), '12.50', 'fraction keeps two decimals');
is(Azure::Monitor::Metrics::_fit5(99999), '99999', 'five digits stay plain');
is(Azure::Monitor::Metrics::_fit5(100000), ' 100k', 'six digits become thousands');
is(Azure::Monitor::Metrics::_fit5(156988), ' 157k', 'byte rate scales to k');
is(Azure::Monitor::Metrics::_fit5(350546), ' 351k', 'rounded thousands');
is(Azure::Monitor::Metrics::_fit5(1_569_880), '1.57M', 'millions use M');
is(Azure::Monitor::Metrics::_fit5(999500), '1.00M', '1000k bumps to M');
is(length(Azure::Monitor::Metrics::_fit5(1e20)), 5, 'huge value stays five characters');

my $wide = Azure::Monitor::Metrics::_disk_cells({
    readOperations => 614,
    writeOperations => 497,
    readBytes => 156988,
    writeBytes => 12.5,
});
my $head = sprintf('%5s %5s %5s %5s', 'r/s', 'w/s', 'rB/s', 'wB/s');
is($wide, '  614   497  157k 12.50', 'scaled disk cells');
is(length($wide), length($head), 'header width matches a scaled disk');
is(length(Azure::Monitor::Metrics::_disk_cells({})), length($head),
    'empty disk matches the header');

my $cpu = { value => [ _series($Azure::Monitor::Metrics::CPU, [$t2, 12.5]) ] };
my $mem = { value => [ _series($Azure::Monitor::Metrics::MEM, [$t2, 4096]) ] };
my $stat = Azure::Monitor::Metrics::vmstat_report(
    vm => 'vm1',
    resourceGroup => 'rg',
    minutes => 1,
    cpu => $cpu,
    mem => $mem,
    disks => [
        { name => 'os1', role => 'os', lun => undef, payload => $disk_payload },
        { name => 'data0', role => 'data', lun => 0, payload => $data_payload },
    ],
);
is($stat->{samples}[0]{cpuPercent}, 12.5, 'cpu percent');
is($stat->{samples}[0]{availableMemoryBytes}, 4096, 'available memory');
is($stat->{samples}[0]{readOperations}, 7, 'disk reads summed');
is($stat->{samples}[0]{writeOperations}, 10, 'disk writes summed');
is($stat->{samples}[0]{readBytes}, 70, 'read bytes summed');
is($stat->{samples}[0]{writeBytes}, 100, 'write bytes summed');

my $nomem = Azure::Monitor::Metrics::vmstat_report(
    vm => 'vm1', resourceGroup => 'rg', minutes => 1,
    cpu => $cpu, mem => undef,
    disks => [ { name => 'os1', role => 'os', payload => $disk_payload } ],
);
ok(!defined $nomem->{samples}[0]{availableMemoryBytes}, 'missing memory stays empty');
my $stext = Azure::Monitor::Metrics::format_vmstat_text($nomem);
like($stext, qr/cpu%/, 'vmstat header');
like($stext, qr/12\.50/, 'cpu prints a fraction');
like($stext, qr/\s-\s/, 'missing memory prints a dash');

my $bin = "$FindBin::Bin/../bin/azcli";
sub run_cli {
    my (@args) = @_;
    my $cmd = join(' ', map { quotemeta($_) } $bin, @args);
    my $out = `$cmd 2>&1`;
    my $rc = $? >> 8;
    return ($rc, $out);
}
{
    my ($rc, $out) = run_cli('vm', 'diskio');
    isnt($rc, 0, 'diskio without a vm fails');
    like($out, qr/--name/, 'once mode still requires --name');
    unlike($out, qr/microsoft\.insights/, 'missing name does not call Azure');
}
{
    my ($rc, $out) = run_cli('vm', 'diskio', '0', '--sub', '00000000-0000-0000-0000-000000000002', '--name', 'vm1');
    isnt($rc, 0, 'zero minutes fails');
    like($out, qr/positive integer/, 'zero minutes is rejected');
    unlike($out, qr/microsoft\.insights/, 'rejected minutes does not call Azure');
}
{
    my ($rc, $out) = run_cli('vm', 'vmstat', '1', '--format', 'xml', '--sub', '00000000-0000-0000-0000-000000000002', '--name', 'vm1');
    isnt($rc, 0, 'bad format fails');
    like($out, qr/invalid --format/, 'format names text and json');
    unlike($out, qr/microsoft\.insights/, 'bad format does not call Azure');
}

done_testing();
