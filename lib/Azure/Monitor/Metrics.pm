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

sub disk_report {
    my (%o) = @_;
    my $n = $o{minutes};
    croak "minutes required" unless defined $n && $n =~ /\A[1-9]\d*\z/;
    my @disks;
    for my $disk (@{ $o{disks} // [] }) {
        next unless ref $disk eq 'HASH';
        push @disks, {
            name    => $disk->{name} // '',
            role    => $disk->{role} // '',
            lun     => $disk->{lun},
            samples => joined_samples($disk->{payload}, \@DISK_FIELDS, $n),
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
    if (@times > $n) {
        @times = @times[-$n .. -1];
    }
    my @samples;
    for my $t (@times) {
        my $d = $at{$t};
        push @samples, {
            time                  => $t,
            cpuPercent            => $cpu{$t},
            availableMemoryBytes  => $mem{$t},
            readOperations        => _sum_field($d, 'readOperations'),
            writeOperations       => _sum_field($d, 'writeOperations'),
            readBytes             => _sum_field($d, 'readBytes'),
            writeBytes            => _sum_field($d, 'writeBytes'),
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

# One disk is four 5-character columns: r/s w/s rB/s wB/s.
sub _disk_cells {
    my ($sample) = @_;
    $sample //= {};
    return join(' ', map { _fit5($sample->{$_}) } qw(
        readOperations writeOperations readBytes writeBytes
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

sub _last_disk_sample {
    my ($disk) = @_;
    my $samples = $disk->{samples} // [];
    return @$samples ? $samples->[-1] : {};
}

sub format_diskio_legend {
    my ($report) = @_;
    my @lines = (
        "r/s   read operations/sec\n",
        "w/s   write operations/sec\n",
        "rB/s  read bytes/sec\n",
        "wB/s  write bytes/sec\n",
        "scale k=1000 M=1e6 G=1e9 T=1e12, each column 5\n",
        "\n",
        "Disk Key\n",
    );
    my $n = 0;
    my @nums;
    my @heads;
    for my $disk (@{ $report->{disks} // [] }) {
        $n++;
        my $name = $disk->{name} // '';
        $name .= ' (os)' if ($disk->{role} // '') eq 'os';
        push @lines, "$n $name\n";
        my $cells = _disk_cells({});
        push @nums, _center($n, length($cells));
        push @heads, sprintf('%5s %5s %5s %5s', 'r/s', 'w/s', 'rB/s', 'wB/s');
    }
    push @lines, "\nDisks:\n";
    push @lines, join('  ', @nums) . "\n" if @nums;
    push @lines, join('  ', @heads) . "\n" if @heads;
    return join('', @lines);
}

sub format_diskio_line {
    my ($report) = @_;
    my @groups;
    for my $disk (@{ $report->{disks} // [] }) {
        push @groups, _disk_cells(_last_disk_sample($disk));
    }
    return join('  ', @groups) . "\n";
}

sub format_diskio_text {
    my ($report) = @_;
    return format_diskio_legend($report) . format_diskio_line($report);
}

sub format_vmstat_header {
    return sprintf("%-20s  %8s  %12s  %8s  %8s  %10s  %10s\n",
        'time', 'cpu%', 'availB', 'r/s', 'w/s', 'rB/s', 'wB/s');
}

sub format_vmstat_line {
    my ($s) = @_;
    $s //= {};
    return sprintf("%-20s  %8s  %12s  %8s  %8s  %10s  %10s\n",
        $s->{time} // '',
        _num($s->{cpuPercent}),
        _num($s->{availableMemoryBytes}),
        _num($s->{readOperations}),
        _num($s->{writeOperations}),
        _num($s->{readBytes}),
        _num($s->{writeBytes}),
    );
}

sub format_vmstat_text {
    my ($report) = @_;
    my @lines = format_vmstat_header();
    for my $s (@{ $report->{samples} // [] }) {
        push @lines, format_vmstat_line($s);
    }
    return join('', @lines);
}

1;
