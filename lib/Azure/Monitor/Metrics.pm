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

package Azure::Monitor::Metrics;
use strict;
use warnings;
use Azure::Http;
use Carp qw(croak);
use URI;

# Azure Monitor metrics. Disk and VM platform metrics are sampled each minute.
our $API = '2018-01-01';

# Overlap a repeating poll keeps so a minute that is still missing a rate
# can be filled in next time. timespan() adds three minutes. query_minutes()
# asks for one more on a repeating interval, so the next poll still covers
# a minute held back from this one.
our $HOLD_SEC = 4 * 60;

our $DISK_READ_OPS   = 'Composite Disk Read Operations/sec';
our $DISK_WRITE_OPS  = 'Composite Disk Write Operations/sec';
our $DISK_READ_BYTES = 'Composite Disk Read Bytes/sec';
our $DISK_WRITE_BYTES = 'Composite Disk Write Bytes/sec';
our $CPU = 'Percentage CPU';
our $MEM = 'Available Memory Bytes';

my @DISK_FIELDS = (
    [readOperations  => $DISK_READ_OPS],
    [writeOperations => $DISK_WRITE_OPS],
    [readBytes       => $DISK_READ_BYTES],
    [writeBytes      => $DISK_WRITE_BYTES],
);

sub disk_metric_names {
    return ($DISK_READ_OPS, $DISK_WRITE_OPS, $DISK_READ_BYTES, $DISK_WRITE_BYTES);
}

sub iso_utc {
    my ($epoch) = @_;
    my @t = gmtime($epoch);
    return sprintf('%04d-%02d-%02dT%02d:%02d:%02dZ',
        $t[5] + 1900, $t[4] + 1, $t[3], $t[2], $t[1], $t[0]);
}

# One-shot asks for one minute. A repeating interval asks for the sleep
# plus one minute; timespan() adds the rest of $HOLD_SEC.
sub query_minutes {
    my ($interval) = @_;
    return 1 unless defined $interval && $interval =~ /\A[1-9]\d*\z/;
    return $interval + 1;
}

sub _stamp_match {
    my ($stamp) = @_;
    return unless defined $stamp;
    return unless $stamp =~ /\A(\d{4}-\d{2}-\d{2})T(\d{2}:\d{2}:\d{2})(?:\.\d+)?Z\z/;
    return ($1, $2);
}

sub stamp_date {
    my ($date) = _stamp_match($_[0]);
    return $date;
}

sub stamp_hms {
    my (undef, $hms) = _stamp_match($_[0]);
    return $hms;
}

sub stamp_epoch {
    my ($stamp) = @_;
    my ($date, $hms) = _stamp_match($stamp);
    return undef unless defined $date;
    my ($y, $mo, $d) = split /-/, $date;
    my ($h, $mi, $s) = split /:/, $hms;
    require Time::Local;
    return Time::Local::timegm($s, $mi, $h, $d, $mo - 1, $y);
}

# Look back a few extra minutes so the still-open bucket can be dropped
# and the requested number of closed minutes remains.
sub timespan {
    my ($minutes, $now) = @_;
    croak "minutes required" unless defined $minutes && $minutes =~ /\A[1-9]\d*\z/;
    $now = time unless defined $now;
    my $start = $now - (($minutes + 3) * 60);
    return iso_utc($start) . '/' . iso_utc($now);
}

sub metrics_url {
    my ($id, %o) = @_;
    croak "resource id required" unless defined $id && length $id;
    my $names = $o{names} // croak "metric names required";
    croak "metric names required" unless ref $names eq 'ARRAY' && @$names;
    my $api = $o{api} // $API;
    my $base = $id;
    $base = 'https://management.azure.com' . $base if $base =~ m{\A/};
    $base =~ s{/+\z}{};
    my $u = URI->new($base . '/providers/microsoft.insights/metrics');
    $u->query_form(
        'api-version' => $api,
        metricnames   => join(',', @$names),
        interval      => 'PT1M',
        aggregation   => 'Average',
        timespan      => timespan($o{minutes} // 1, $o{now}),
    );
    return "$u";
}

sub query {
    my ($token, $id, $names, %o) = @_;
    return Azure::Http::get_json(metrics_url($id, names => $names, %o), $token);
}

# Closed samples for one metric name. A null average is the open minute.
sub points_for {
    my ($payload, $metric) = @_;
    return [] unless ref $payload eq 'HASH' && ref $payload->{value} eq 'ARRAY';
    my @pts;
    for my $series (@{ $payload->{value} }) {
        next unless ref $series eq 'HASH';
        my $name = '';
        if (ref $series->{name} eq 'HASH') {
            $name = $series->{name}{value} // '';
        }
        next unless $name eq $metric;
        for my $ts (@{ $series->{timeseries} // [] }) {
            next unless ref $ts eq 'HASH';
            for my $row (@{ $ts->{data} // [] }) {
                next unless ref $row eq 'HASH';
                my $v = $row->{average};
                next unless defined $v && $v ne '';
                push @pts, { time => $row->{timeStamp} // '', value => 0 + $v };
            }
        }
    }
    @pts = sort { $a->{time} cmp $b->{time} } @pts;
    return \@pts;
}

sub joined_samples {
    my ($payload, $pairs, $n) = @_;
    my %by;
    for my $pair (@{ $pairs // [] }) {
        my ($field, $metric) = @$pair;
        for my $pt (@{ points_for($payload, $metric) }) {
            $by{ $pt->{time} }{$field} = $pt->{value};
        }
    }
    my @times = sort keys %by;
    if (defined $n && $n =~ /\A[1-9]\d*\z/ && @times > $n) {
        @times = @times[-$n .. -1];
    }
    my @rows;
    for my $t (@times) {
        my $row = { time => $t, %{ $by{$t} } };
        push @rows, $row;
    }
    return \@rows;
}

sub disk_fields_ready {
    my ($sample) = @_;
    return 0 unless ref $sample eq 'HASH';
    for my $field (qw(readOperations writeOperations readBytes writeBytes)) {
        my $v = $sample->{$field};
        return 0 unless defined $v && $v ne '';
    }
    return 1;
}

sub disk_report {
    my (%o) = @_;
    my $n = $o{minutes};
    croak "minutes required" unless defined $n && $n =~ /\A[1-9]\d*\z/;
    my $keep = (defined $o{keep} && $o{keep} eq 'all') ? undef : $n;
    my @disks;
    for my $disk (@{ $o{disks} // [] }) {
        next unless ref $disk eq 'HASH';
        push @disks, {
            name    => $disk->{name} // '',
            role    => $disk->{role} // '',
            lun     => $disk->{lun},
            samples => joined_samples($disk->{payload}, \@DISK_FIELDS, $keep),
        };
    }
    return {
        minutes       => 0 + $n,
        interval      => 'PT1M',
        vm            => $o{vm} // '',
        resourceGroup => $o{resourceGroup} // '',
        disks         => \@disks,
    };
}

sub _sum_field {
    my ($bucket, $field) = @_;
    return undef unless ref $bucket eq 'HASH' && $bucket->{_seen}{$field};
    return $bucket->{$field};
}

sub vmstat_report {
    my (%o) = @_;
    my $n = $o{minutes};
    my $disks = disk_report(%o);
    my %cpu = map { $_->{time} => $_->{value} } @{ points_for($o{cpu}, $CPU) };
    my %mem = map { $_->{time} => $_->{value} } @{ points_for($o{mem}, $MEM) };
    my %at;
    for my $disk (@{ $disks->{disks} }) {
        for my $sample (@{ $disk->{samples} }) {
            for my $field (qw(readOperations writeOperations readBytes writeBytes)) {
                next unless defined $sample->{$field};
                $at{ $sample->{time} }{$field} += $sample->{$field};
                $at{ $sample->{time} }{_seen}{$field} = 1;
            }
        }
    }
    my %times = map { $_ => 1 } (keys %cpu, keys %mem, keys %at);
    my @times = sort keys %times;
    my $keep_all = defined $o{keep} && $o{keep} eq 'all';
    if (!$keep_all && @times > $n) {
        @times = @times[-$n .. -1];
    }
    my $mem_expected = ref $o{mem} eq 'HASH' ? 1 : 0;
    my $disk_list = $disks->{disks} // [];
    my @samples;
    for my $t (@times) {
        my $d = $at{$t};
        my $disks_ready = 1;
        for my $disk (@$disk_list) {
            my $sample;
            for my $s (@{ $disk->{samples} // [] }) {
                next unless ref $s eq 'HASH' && ($s->{time} // '') eq $t;
                $sample = $s;
                last;
            }
            $disks_ready = 0 unless disk_fields_ready($sample);
        }
        push @samples, {
            time                  => $t,
            cpuPercent            => $cpu{$t},
            availableMemoryBytes  => $mem{$t},
            readOperations        => _sum_field($d, 'readOperations'),
            writeOperations       => _sum_field($d, 'writeOperations'),
            readBytes             => _sum_field($d, 'readBytes'),
            writeBytes            => _sum_field($d, 'writeBytes'),
            disksReady            => $disks_ready,
            memExpected           => $mem_expected,
        };
    }
    return {
        minutes       => 0 + $n,
        interval      => 'PT1M',
        vm            => $o{vm} // '',
        resourceGroup => $o{resourceGroup} // '',
        samples       => \@samples,
    };
}

# Minutes still missing a rate stay out while the next poll can see them.
# $rows are in time order. follow is true when another poll will run.
# ready returns true when the row is complete enough to print.
# Freshness uses hold when the row names the minute that must age out
# (the last minute of an interval). Otherwise it uses time.
sub rows_to_emit {
    my ($rows, %o) = @_;
    my $after = $o{after} // '';
    my $now = $o{now};
    $now = time unless defined $now;
    my $hold = $o{hold_sec};
    $hold = $HOLD_SEC unless defined $hold;
    my $cut = $now - $hold;
    my $ready = $o{ready} // sub { 1 };
    my @out;
    for my $row (@{ $rows // [] }) {
        next unless ref $row eq 'HASH';
        my $t = $row->{time} // '';
        next if $t eq '';
        next if $after ne '' && ($t le $after);
        my $stamp = $row->{hold};
        $stamp = $t unless defined $stamp && $stamp ne '';
        my $epoch = stamp_epoch($stamp);
        my $fresh = defined $epoch && $epoch >= $cut;
        if ($o{follow} && !$ready->($row) && $fresh) {
            last;
        }
        push @out, $row;
    }
    return \@out;
}

sub diskio_rows {
    my ($report) = @_;
    my $disks = $report->{disks} // [];
    my %at;
    for my $i (0 .. $#$disks) {
        for my $sample (@{ $disks->[$i]{samples} // [] }) {
            next unless ref $sample eq 'HASH' && defined $sample->{time} && $sample->{time} ne '';
            $at{ $sample->{time} }[$i] = $sample;
        }
    }
    my @rows;
    for my $time (sort keys %at) {
        my @cells;
        my $ready = 1;
        for my $i (0 .. $#$disks) {
            my $cell = $at{$time}[$i] // {};
            $ready = 0 unless disk_fields_ready($cell);
            push @cells, $cell;
        }
        $ready = 0 unless @$disks;
        push @rows, { time => $time, cells => \@cells, ready => $ready };
    }
    return \@rows;
}

sub _defined_num {
    my ($v) = @_;
    return defined $v && $v ne '';
}

sub _mean {
    my ($vals) = @_;
    return undef unless ref $vals eq 'ARRAY' && @$vals;
    my $sum = 0;
    $sum += $_ for @$vals;
    return $sum / @$vals;
}

# Bytes in the interval are the per-minute rate times 60, summed.
# Minutes with no published rate are left out.
sub _byte_total {
    my ($vals) = @_;
    return undef unless ref $vals eq 'ARRAY' && @$vals;
    my $sum = 0;
    $sum += $_ * 60 for @$vals;
    return $sum;
}

# One row per span minutes, aligned to the unix epoch. span 1 is one
# minute. Rates are the average of minutes that published a value.
# readTotal and writeTotal are bytes over those minutes.
# ready is true only when every minute in the window is present and ready.
# hold is the last minute of the window, for rows_to_emit freshness.
sub diskio_interval_rows {
    my ($rows, $span) = @_;
    $span = 1 unless defined $span && $span =~ /\A[1-9]\d*\z/;
    my $width = $span * 60;
    my %win;
    for my $row (@{ $rows // [] }) {
        next unless ref $row eq 'HASH';
        my $epoch = stamp_epoch($row->{time});
        next unless defined $epoch;
        my $start = iso_utc($epoch - ($epoch % $width));
        $win{$start}{ $row->{time} } = $row;
    }
    my @out;
    for my $start (sort keys %win) {
        my $start_epoch = stamp_epoch($start);
        my @expect;
        for my $i (0 .. $span - 1) {
            push @expect, iso_utc($start_epoch + $i * 60);
        }
        my $ndisks = 0;
        for my $t (@expect) {
            my $minute = $win{$start}{$t};
            next unless $minute && ref $minute->{cells} eq 'ARRAY';
            my $n = @{ $minute->{cells} };
            $ndisks = $n if $n > $ndisks;
        }
        my $ready = $ndisks > 0 ? 1 : 0;
        for my $t (@expect) {
            my $minute = $win{$start}{$t};
            if (!$minute || !$minute->{ready}) {
                $ready = 0;
                last;
            }
        }
        my @cells;
        for my $i (0 .. $ndisks - 1) {
            my %got;
            for my $field (qw(readOperations writeOperations readBytes writeBytes)) {
                my @vals;
                for my $t (@expect) {
                    my $minute = $win{$start}{$t};
                    next unless $minute && ref $minute->{cells} eq 'ARRAY';
                    my $cell = $minute->{cells}[$i];
                    next unless ref $cell eq 'HASH' && _defined_num($cell->{$field});
                    push @vals, $cell->{$field};
                }
                $got{$field} = \@vals;
            }
            push @cells, {
                readOperations => _mean($got{readOperations}),
                writeOperations => _mean($got{writeOperations}),
                readBytes => _mean($got{readBytes}),
                writeBytes => _mean($got{writeBytes}),
                readTotal => _byte_total($got{readBytes}),
                writeTotal => _byte_total($got{writeBytes}),
            };
        }
        push @out, {
            time  => $start,
            hold  => $expect[-1],
            ready => $ready,
            span  => $span,
            cells => \@cells,
        };
    }
    return \@out;
}

sub vmstat_sample_ready {
    my ($sample) = @_;
    return 0 unless ref $sample eq 'HASH' && $sample->{disksReady};
    return 0 unless defined $sample->{cpuPercent} && $sample->{cpuPercent} ne '';
    if ($sample->{memExpected}) {
        return 0 unless defined $sample->{availableMemoryBytes}
            && $sample->{availableMemoryBytes} ne '';
    }
    return 1;
}

sub disk_report_rows {
    my ($report, $rows) = @_;
    my %want = map { ($_->{time} // '') => 1 } @{ $rows // [] };
    my @disks;
    for my $disk (@{ $report->{disks} // [] }) {
        next unless ref $disk eq 'HASH';
        my @samples = grep { $want{ $_->{time} // '' } } @{ $disk->{samples} // [] };
        push @disks, {
            name    => $disk->{name} // '',
            role    => $disk->{role} // '',
            lun     => $disk->{lun},
            samples => \@samples,
        };
    }
    return {
        minutes       => $report->{minutes},
        interval      => $report->{interval},
        vm            => $report->{vm} // '',
        resourceGroup => $report->{resourceGroup} // '',
        disks         => \@disks,
    };
}

# JSON for interval rows. interval is the printed span. grain stays PT1M.
# Rates on each sample are the window averages. readTotal and writeTotal
# are bytes in the window.
sub diskio_interval_report {
    my ($report, $rows) = @_;
    my $span = 1;
    for my $row (@{ $rows // [] }) {
        next unless ref $row eq 'HASH';
        my $n = $row->{span};
        if (defined $n && $n =~ /\A[1-9]\d*\z/) {
            $span = $n + 0;
            last;
        }
    }
    my $src = $report->{disks} // [];
    my @disks;
    for my $i (0 .. $#$src) {
        my $disk = $src->[$i];
        next unless ref $disk eq 'HASH';
        my @samples;
        for my $row (@{ $rows // [] }) {
            next unless ref $row eq 'HASH';
            my $cell = {};
            $cell = $row->{cells}[$i] if ref $row->{cells} eq 'ARRAY' && ref $row->{cells}[$i] eq 'HASH';
            push @samples, {
                time            => $row->{time},
                readOperations  => $cell->{readOperations},
                writeOperations => $cell->{writeOperations},
                readBytes       => $cell->{readBytes},
                writeBytes      => $cell->{writeBytes},
                readTotal       => $cell->{readTotal},
                writeTotal      => $cell->{writeTotal},
            };
        }
        push @disks, {
            name    => $disk->{name} // '',
            role    => $disk->{role} // '',
            lun     => $disk->{lun},
            samples => \@samples,
        };
    }
    return {
        minutes       => $report->{minutes},
        interval      => 'PT' . $span . 'M',
        grain         => 'PT1M',
        span          => $span,
        vm            => $report->{vm} // '',
        resourceGroup => $report->{resourceGroup} // '',
        disks         => \@disks,
    };
}

sub vmstat_report_rows {
    my ($report, $rows) = @_;
    my @samples = map { {
        time                 => $_->{time},
        cpuPercent           => $_->{cpuPercent},
        availableMemoryBytes => $_->{availableMemoryBytes},
        readOperations       => $_->{readOperations},
        writeOperations      => $_->{writeOperations},
        readBytes            => $_->{readBytes},
        writeBytes           => $_->{writeBytes},
    } } @{ $rows // [] };
    return {
        minutes       => $report->{minutes},
        interval      => $report->{interval},
        vm            => $report->{vm} // '',
        resourceGroup => $report->{resourceGroup} // '',
        samples       => \@samples,
    };
}

sub _num {
    my ($v) = @_;
    return '-' unless defined $v && $v ne '';
    return sprintf('%.0f', $v) if $v == int($v);
    return sprintf('%.2f', $v);
}

# Five-character column. Plain through 99999, then k=1000, M=1e6, G=1e9, T=1e12.
sub _fit5 {
    my ($v) = @_;
    return sprintf('%5s', '-') unless defined $v && $v ne '';
    my $neg = $v < 0 ? 1 : 0;
    $v = abs($v);
    my $room = 5 - $neg;
    my @scale = (
        [1, ''], [1e3, 'k'], [1e6, 'M'], [1e9, 'G'], [1e12, 'T'],
    );
    for my $i (0 .. $#scale) {
        my ($div, $suf) = @{ $scale[$i] };
        my $body = $room - length($suf);
        next if $body < 1;
        my $text = _fit_sig($v / $div, $body, $i > 0 && $i < $#scale);
        if (defined $text) {
            $text .= $suf;
            $text = '-' . $text if $neg;
            return sprintf('%5s', $text);
        }
    }
    return sprintf('%5s', ($neg ? '-' : '') . ('#' x $room));
}

sub _fit_sig {
    my ($x, $body, $bump) = @_;
    return undef if $body < 1 || $x < 0;
    my $whole = sprintf('%.0f', $x);
    if (abs($x - $whole) < 1e-6) {
        return undef if length($whole) > $body;
        return undef if $bump && $whole >= 1000;
        return $whole;
    }
    my $max_d = $body - 1;
    $max_d = 2 if $max_d > 2;
    for (my $d = $max_d; $d >= 1; $d--) {
        my $s = sprintf('%.*f', $d, $x);
        next if length($s) > $body;
        next if $bump && $s >= 1000;
        next if $x >= 0.005 && $s == 0;
        return $s;
    }
    return undef if length($whole) > $body;
    return undef if $bump && $whole >= 1000;
    return undef if $x >= 0.5 && $whole == 0;
    return $whole;
}

# One disk is six 5-character columns: r/s w/s rB/s wB/s rB wB.
sub _disk_head {
    return sprintf('%5s %5s %5s %5s %5s %5s',
        'r/s', 'w/s', 'rB/s', 'wB/s', 'rB', 'wB');
}

sub _disk_cells {
    my ($sample) = @_;
    $sample //= {};
    return join(' ', map { _fit5($sample->{$_}) } qw(
        readOperations writeOperations readBytes writeBytes readTotal writeTotal
    ));
}

sub _center {
    my ($text, $width) = @_;
    $text //= '';
    my $pad = $width - length($text);
    return $text if $pad <= 0;
    my $left = int($pad / 2);
    return (' ' x $left) . $text . (' ' x ($pad - $left));
}

sub _time_prefix {
    my ($stamp) = @_;
    my $hms = stamp_hms($stamp);
    $hms = '??:??:??' unless defined $hms;
    return $hms . ' ';
}

sub _day_banner {
    my ($date) = @_;
    return '' unless defined $date && length $date;
    return $date . " UTC\n";
}

sub format_diskio_legend {
    my ($report) = @_;
    my @lines = (
        "r/s   read operations/sec, average over the interval\n",
        "w/s   write operations/sec, average over the interval\n",
        "rB/s  read bytes/sec, average over the interval\n",
        "wB/s  write bytes/sec, average over the interval\n",
        "rB    read bytes in the interval\n",
        "wB    write bytes in the interval\n",
        "scale k=1000 M=1e6 G=1e9 T=1e12, each column 5\n",
        "time  HH:MM:SS UTC start of the interval\n",
        "\n",
        "Disk Key\n",
    );
    my $n = 0;
    for my $disk (@{ $report->{disks} // [] }) {
        $n++;
        my $name = $disk->{name} // '';
        $name .= ' (os)' if ($disk->{role} // '') eq 'os';
        push @lines, "$n $name\n";
    }
    return join('', @lines);
}

sub format_diskio_columns {
    my ($report) = @_;
    my @nums;
    my @heads;
    for my $disk (@{ $report->{disks} // [] }) {
        my $n = @nums + 1;
        my $cells = _disk_cells({});
        push @nums, _center($n, length($cells));
        push @heads, _disk_head();
    }
    my $pad = ' ' x length(_time_prefix('2000-01-01T00:00:00Z'));
    my @lines = ("Disks:\n");
    push @lines, $pad . join('  ', @nums) . "\n" if @nums;
    push @lines, $pad . join('  ', @heads) . "\n" if @heads;
    return join('', @lines);
}

sub format_diskio_line {
    my ($report, $row) = @_;
    if (!ref $row) {
        my $rows = diskio_interval_rows(diskio_rows($report), 1);
        $row = @$rows ? $rows->[-1] : undef;
    }
    $row //= { time => '', cells => [] };
    my @groups = map { _disk_cells($_) } @{ $row->{cells} // [] };
    return _time_prefix($row->{time}) . join('  ', @groups) . "\n";
}

# $prev is the UTC date already printed. Returns the text and the new date.
sub format_diskio_rows {
    my ($report, $rows, $prev) = @_;
    my $text = '';
    my $date = defined $prev ? $prev : '';
    for my $row (@{ $rows // [] }) {
        my $d = stamp_date($row->{time}) // '';
        if ($d ne $date) {
            $text .= _day_banner($d);
            $text .= format_diskio_columns($report);
            $date = $d;
        }
        $text .= format_diskio_line($report, $row);
    }
    return ($text, $date);
}

sub format_diskio_text {
    my ($report) = @_;
    my ($text) = format_diskio_rows(
        $report, diskio_interval_rows(diskio_rows($report), 1), '');
    return format_diskio_legend($report) . $text;
}

sub format_vmstat_header {
    return sprintf("%s %8s  %12s  %8s  %8s  %10s  %10s\n",
        'HH:MM:SS', 'cpu%', 'availB', 'r/s', 'w/s', 'rB/s', 'wB/s');
}

sub format_vmstat_line {
    my ($s) = @_;
    $s //= {};
    my $hms = stamp_hms($s->{time}) // '??:??:??';
    return sprintf("%s %8s  %12s  %8s  %8s  %10s  %10s\n",
        $hms,
        _num($s->{cpuPercent}),
        _num($s->{availableMemoryBytes}),
        _num($s->{readOperations}),
        _num($s->{writeOperations}),
        _num($s->{readBytes}),
        _num($s->{writeBytes}),
    );
}

sub format_vmstat_rows {
    my ($rows, $prev) = @_;
    my $text = '';
    my $date = defined $prev ? $prev : '';
    for my $row (@{ $rows // [] }) {
        my $d = stamp_date($row->{time}) // '';
        if ($d ne $date) {
            $text .= _day_banner($d);
            $text .= format_vmstat_header();
            $date = $d;
        }
        $text .= format_vmstat_line($row);
    }
    return ($text, $date);
}

sub format_vmstat_text {
    my ($report) = @_;
    my ($text) = format_vmstat_rows($report->{samples}, '');
    return $text;
}

1;
