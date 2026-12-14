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
like($line, qr/^20:01:00 /, 'diskio line starts with the minute');
like($line, qr/2\s+4\s+20\s+40\s+1200\s+2400\s+5\s+6\s+50\s+60\s+3000\s+3600/,
    'both disks include the minute byte totals');
like($text, qr/scale k=1000 M=1e6 G=1e9 T=1e12, each column 5/, 'legend names the scale');
like($text, qr/^2026-12-11 UTC$/m, 'diskio date header');
like($text, qr/time  HH:MM:SS UTC start of the interval/, 'legend names the clock');
like($text, qr/^rB    read bytes in the interval/m, 'legend names read bytes');
like($text, qr/^wB    write bytes in the interval/m, 'legend names write bytes');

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
my $head = sprintf('%5s %5s %5s %5s %5s %5s', 'r/s', 'w/s', 'rB/s', 'wB/s', 'rB', 'wB');
is(Azure::Monitor::Metrics::_disk_head(), $head, 'header names the byte totals');
is($wide, '  614   497  157k 12.50     -     -', 'scaled disk cells');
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
like($stext, qr/^HH:MM:SS /m, 'vmstat header names the clock');
like($stext, qr/^2026-12-11 UTC$/m, 'vmstat date header');
like($stext, qr/^20:01:00 /m, 'vmstat line starts with the minute');
like($stext, qr/12\.50/, 'cpu prints a fraction');
like($stext, qr/\s-\s/, 'missing memory prints a dash');
ok(Azure::Monitor::Metrics::vmstat_sample_ready($stat->{samples}[0]), 'complete vmstat minute is ready');
ok(Azure::Monitor::Metrics::vmstat_sample_ready($nomem->{samples}[0]),
    'absent memory metric does not hold the row');
my $vm_json = Azure::Monitor::Metrics::vmstat_report_rows($stat, $stat->{samples});
ok(!exists $vm_json->{samples}[0]{disksReady}, 'json omits disk readiness');
ok(!exists $vm_json->{samples}[0]{memExpected}, 'json omits memory expectation');
is($vm_json->{samples}[0]{readOperations}, 7, 'json keeps the summed reads');

is(Azure::Monitor::Metrics::query_minutes(undef), 1, 'one-shot asks for one minute');
is(Azure::Monitor::Metrics::query_minutes(10), 11, 'repeat asks for the sleep plus one minute');
ok(Azure::Monitor::Metrics::disk_fields_ready({
    readOperations => 0, writeOperations => 0, readBytes => 0, writeBytes => 0,
}), 'published zero is complete');
ok(!Azure::Monitor::Metrics::disk_fields_ready({
    readOperations => 1, writeOperations => 1, readBytes => 1,
}), 'missing write bytes is incomplete');

my $kept = Azure::Monitor::Metrics::disk_report(
    vm => 'vm1', resourceGroup => 'rg', minutes => 1, keep => 'all',
    disks => [
        { name => 'os1', role => 'os', payload => $disk_payload },
        { name => 'data0', role => 'data', lun => 0, payload => $data_payload },
    ],
);
my $krows = Azure::Monitor::Metrics::diskio_rows($kept);
is(scalar(@$krows), 2, 'both closed minutes are kept');
is($krows->[0]{time}, $t1, 'older minute comes first');
is($krows->[1]{time}, $t2, 'newer minute follows');
ok($krows->[0]{ready} == 0, 'minute missing a disk waits');
ok($krows->[1]{ready}, 'minute with every disk is ready');
my $ktext = Azure::Monitor::Metrics::format_diskio_text($kept);
like($ktext, qr/^20:00:00 /m, 'older minute is printed');
like($ktext, qr/^20:01:00 /m, 'newer minute is printed');

my $span_rows = [
    { time => '2026-12-11T20:00:00Z', ready => 1, cells => [] },
    { time => '2026-12-11T20:02:00Z', ready => 0, cells => [] },
    { time => '2026-12-11T20:03:00Z', ready => 1, cells => [] },
];
my $poll = Azure::Monitor::Metrics::stamp_epoch('2026-12-11T20:05:30Z');
my $emit = Azure::Monitor::Metrics::rows_to_emit(
    $span_rows, now => $poll, follow => 1, ready => sub { $_[0]{ready} },
);
is(scalar(@$emit), 1, 'a fresh incomplete minute holds later minutes');
is($emit->[0]{time}, '2026-12-11T20:00:00Z', 'the complete older minute is emitted');
my $later = Azure::Monitor::Metrics::rows_to_emit(
    $span_rows,
    after => $emit->[0]{time},
    now => Azure::Monitor::Metrics::stamp_epoch('2026-12-11T20:07:00Z'),
    follow => 1,
    ready => sub { $_[0]{ready} },
);
is(scalar(@$later), 2, 'the held minutes print once they age out');
is($later->[0]{time}, '2026-12-11T20:02:00Z', 'aged partial prints before the next minute');
my $once = Azure::Monitor::Metrics::rows_to_emit(
    $span_rows, now => $poll, follow => 0, ready => sub { $_[0]{ready} },
);
is(scalar(@$once), 3, 'one shot prints every minute on hand');

my $day_report = { disks => [ { name => 'os1', role => 'os' } ] };
my $day_rows = [
    { time => '2026-12-11T23:59:00Z', cells => [ {
        readOperations => 1, writeOperations => 0, readBytes => 0, writeBytes => 0,
    } ] },
    { time => '2026-12-12T00:00:00Z', cells => [ {
        readOperations => 4, writeOperations => 0, readBytes => 0, writeBytes => 0,
    } ] },
];
my ($day_text, $day_date) = Azure::Monitor::Metrics::format_diskio_rows($day_report, $day_rows, '');
like($day_text, qr/^2026-12-11 UTC\n/m, 'first day header');
like($day_text, qr/^2026-12-12 UTC\n/m, 'day change prints the new date');
is(scalar(() = $day_text =~ /r\/s   w\/s/g), 2, 'column header repeats on the new day');
is($day_date, '2026-12-12', 'caller keeps the date already shown');
my ($more, $more_date) = Azure::Monitor::Metrics::format_diskio_rows(
    $day_report,
    [ { time => '2026-12-12T00:01:00Z', cells => $day_rows->[1]{cells} } ],
    $day_date,
);
unlike($more, qr/2026-12-12/, 'same day does not repeat the date');
like($more, qr/^00:01:00 /m, 'later minute is only the row');
is($more_date, '2026-12-12', 'date stays on the same day');

my ($vday) = Azure::Monitor::Metrics::format_vmstat_rows([
    { time => '2026-12-11T23:59:00Z', cpuPercent => 1, readOperations => 1,
      writeOperations => 0, readBytes => 0, writeBytes => 0 },
    { time => '2026-12-12T00:01:00Z', cpuPercent => 2, readOperations => 3,
      writeOperations => 0, readBytes => 0, writeBytes => 0 },
], '');
like($vday, qr/^2026-12-11 UTC\n/m, 'vmstat first date');
like($vday, qr/^2026-12-12 UTC\n/m, 'vmstat new date');
is(scalar(() = $vday =~ /^HH:MM:SS /mg), 2, 'vmstat header repeats on the new day');
like($vday, qr/^23:59:00 /m, 'vmstat keeps the minute it happened');

my $lag = { %{ $stat->{samples}[0] }, time => '2026-12-11T20:04:00Z' };
delete $lag->{cpuPercent};
my $held = Azure::Monitor::Metrics::rows_to_emit(
    [$lag], now => $poll, follow => 1,
    ready => \&Azure::Monitor::Metrics::vmstat_sample_ready,
);
is(scalar(@$held), 0, 'fresh vmstat minute without cpu waits');
my $forced = Azure::Monitor::Metrics::rows_to_emit(
    [$lag],
    now => Azure::Monitor::Metrics::stamp_epoch('2026-12-11T20:09:00Z'),
    follow => 1,
    ready => \&Azure::Monitor::Metrics::vmstat_sample_ready,
);
is($forced->[0]{time}, '2026-12-11T20:04:00Z', 'stale vmstat minute is printed');

sub _io_cell {
    my ($r, $w, $rb, $wb) = @_;
    return {
        readOperations => $r,
        writeOperations => $w,
        readBytes => $rb,
        writeBytes => $wb,
    };
}

sub _io_minute {
    my ($time, $ready, @cells) = @_;
    return { time => $time, ready => $ready, cells => \@cells };
}

my $w0 = Azure::Monitor::Metrics::stamp_epoch('2026-12-11T20:00:00Z');
my @vary;
for my $i (0 .. 9) {
    my $r = $i < 5 ? 10 : 30;
    my $rb = $i < 5 ? 0 : 200;
    push @vary, _io_minute(
        Azure::Monitor::Metrics::iso_utc($w0 + $i * 60),
        1, _io_cell($r, 1, $rb, 2),
    );
}
my $full = Azure::Monitor::Metrics::diskio_interval_rows(\@vary, 10);
is(scalar(@$full), 1, 'ten minutes are one interval');
is($full->[0]{time}, '2026-12-11T20:00:00Z', 'interval clock is the window start');
is($full->[0]{hold}, '2026-12-11T20:09:00Z', 'hold is the last minute of the window');
ok($full->[0]{ready}, 'a full interval is ready');
is($full->[0]{span}, 10, 'interval records its span');
is($full->[0]{cells}[0]{readOperations}, 20, 'r/s averages the minutes');
is($full->[0]{cells}[0]{writeOperations}, 1, 'w/s averages the minutes');
is($full->[0]{cells}[0]{readBytes}, 100, 'rB/s averages the minutes');
is($full->[0]{cells}[0]{readTotal}, 60000, 'rB sums published rates times 60');
is($full->[0]{cells}[0]{writeTotal}, 1200, 'wB sums published rates times 60');

my @follow;
for my $i (0 .. 9) {
    push @follow, _io_minute(
        Azure::Monitor::Metrics::iso_utc($w0 + (10 + $i) * 60),
        1, _io_cell(7, 9, 3, 5),
    );
}
my $pair = Azure::Monitor::Metrics::diskio_interval_rows([@vary, @follow], 10);
is(scalar(@$pair), 2, 'adjacent intervals stay separate');
is($pair->[1]{time}, '2026-12-11T20:10:00Z', 'the next interval starts on its boundary');
is($pair->[0]{cells}[0]{readOperations}, 20, 'the first interval keeps its average');
is($pair->[1]{cells}[0]{readOperations}, 7, 'the next interval keeps its own average');

my @gap = @vary;
splice @gap, 7, 1;
my $gapped = Azure::Monitor::Metrics::diskio_interval_rows(\@gap, 10);
ok(!$gapped->[0]{ready}, 'a missing minute keeps the interval unready');
is($gapped->[0]{cells}[0]{readOperations}, 170 / 9, 'a missing minute is not averaged as zero');
is($gapped->[0]{cells}[0]{readTotal}, 48000, 'the byte total skips the missing minute');

my $open_at = Azure::Monitor::Metrics::stamp_epoch('2026-12-11T20:12:00Z');
my $waiting = Azure::Monitor::Metrics::rows_to_emit(
    $gapped, now => $open_at, follow => 1, ready => sub { $_[0]{ready} },
);
is(scalar(@$waiting), 0, 'an open interval waits on its last minute');
my $aged_at = Azure::Monitor::Metrics::stamp_epoch('2026-12-11T20:14:00Z');
my $aged = Azure::Monitor::Metrics::rows_to_emit(
    $gapped, now => $aged_at, follow => 1, ready => sub { $_[0]{ready} },
);
is($aged->[0]{time}, '2026-12-11T20:00:00Z', 'the interval prints once its end ages out');
is($aged->[0]{cells}[0]{readTotal}, 48000, 'the forced interval still skips the gap');

my $soon = Azure::Monitor::Metrics::stamp_epoch('2026-12-11T20:10:30Z');
my $closed = Azure::Monitor::Metrics::rows_to_emit(
    $full, now => $soon, follow => 1, ready => sub { $_[0]{ready} },
);
is($closed->[0]{time}, '2026-12-11T20:00:00Z', 'a complete interval prints while it is still young');

my $mid = Azure::Monitor::Metrics::diskio_interval_rows([
    _io_minute('2026-12-11T20:07:00Z', 1, _io_cell(4, 0, 1, 0)),
], 10);
is($mid->[0]{time}, '2026-12-11T20:00:00Z', 'a minute floors to the epoch interval');
is($mid->[0]{hold}, '2026-12-11T20:09:00Z', 'the floored interval still ends on its boundary');
ok(!$mid->[0]{ready}, 'one minute does not complete a ten minute interval');
is($mid->[0]{cells}[0]{readTotal}, 60, 'one published minute is rate times 60');

my $one = Azure::Monitor::Metrics::diskio_interval_rows(
    Azure::Monitor::Metrics::diskio_rows($kept), 1);
is($one->[0]{cells}[0]{readTotal}, 600, 'one minute of read bytes is the rate times 60');
is($one->[1]{cells}[0]{readTotal}, 1200, 'the next minute has its own byte total');
is($one->[1]{cells}[1]{writeTotal}, 3600, 'each disk totals its own bytes');
is($one->[0]{span}, 1, 'a one minute interval records span 1');

my $duo = Azure::Monitor::Metrics::diskio_interval_rows([
    _io_minute($t1, 1, _io_cell(1, 0, 10, 0), _io_cell(5, 0, 50, 0)),
    _io_minute($t2, 1, _io_cell(3, 0, 30, 0), _io_cell(7, 0, 70, 0)),
], 2);
is(scalar(@$duo), 1, 'two minutes share one two-minute interval');
is($duo->[0]{cells}[0]{readOperations}, 2, 'the first disk is averaged on its own');
is($duo->[0]{cells}[1]{readOperations}, 6, 'the second disk is averaged on its own');
is($duo->[0]{cells}[1]{readTotal}, 7200, 'the second disk totals its own bytes');

my $shot = Azure::Monitor::Metrics::diskio_interval_report($report, $one);
is($shot->{interval}, 'PT1M', 'one-shot json interval stays PT1M');
is($shot->{grain}, 'PT1M', 'json grain stays one minute');
is($shot->{disks}[0]{samples}[1]{readTotal}, 1200, 'json keeps the read total');
is($shot->{disks}[1]{samples}[1]{writeTotal}, 3600, 'json keeps the write total');
ok(!exists $shot->{disks}[0]{samples}[0]{ready}, 'json omits readiness');

my $bucket_doc = Azure::Monitor::Metrics::diskio_interval_report(
    {
        minutes => 11, interval => 'PT1M', vm => 'vm1', resourceGroup => 'rg',
        disks => [ { name => 'os1', role => 'os' } ],
    },
    $full,
);
is($bucket_doc->{interval}, 'PT10M', 'json interval is the printed span');
is($bucket_doc->{span}, 10, 'json records the span');
is($bucket_doc->{disks}[0]{samples}[0]{readOperations}, 20, 'json rate is the average');
is($bucket_doc->{disks}[0]{samples}[0]{readTotal}, 60000, 'json byte total is the interval sum');

my $cols = Azure::Monitor::Metrics::format_diskio_columns({
    disks => [ { name => 'os1', role => 'os' } ],
});
like($cols, qr/rB\/s  wB\/s    rB    wB/, 'column header names rB and wB');
my $iline = Azure::Monitor::Metrics::format_diskio_line(
    { disks => [ { name => 'os1', role => 'os' } ] }, $full->[0]);
like($iline, qr/^20:00:00 /, 'interval line is stamped with the start');
like($iline, qr/60000/, 'interval line shows the read bytes');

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
