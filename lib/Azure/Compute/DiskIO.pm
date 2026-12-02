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

package Azure::Compute::DiskIO;
use strict;
use warnings;
use Azure::Http;
use Carp qw(croak);

# Page blob data plane used by a disk grantAccess SAS.
# The SAS is the credential. Do not send the ARM bearer token.
our $PAGE = 4 * 1024 * 1024;
our $BLOB_VERSION = '2023-11-03';
our $UPLOAD_MIN = 20 * 1024 * 1024 + 512;

sub page_ranges {
    my ($size, $chunk) = @_;
    $chunk //= $PAGE;
    croak "size must be a positive integer" unless defined $size && $size =~ /^\d+$/ && $size > 0;
    croak "chunk must be a positive multiple of 512" unless $chunk =~ /^\d+$/ && $chunk > 0 && $chunk % 512 == 0;
    my @r;
    for (my $off = 0; $off < $size; $off += $chunk) {
        my $n = $chunk;
        $n = $size - $off if $off + $n > $size;
        push @r, { start => $off, end => $off + $n - 1, length => $n };
    }
    return \@r;
}

sub sas_query {
    my ($sas, $extra) = @_;
    croak "sas url required" unless defined $sas && length $sas;
    croak "query required" unless defined $extra && length $extra;
    my $join = ($sas =~ /\?/) ? '&' : '?';
    return $sas . $join . $extra;
}

sub vhd_footer_ok {
    my ($bytes) = @_;
    return 0 unless defined $bytes && length($bytes) >= 8;
    return substr($bytes, 0, 8) eq 'conectix';
}

sub check_vhd_path {
    my ($path) = @_;
    croak "file required" unless defined $path && length $path;
    croak "not a file: $path" unless -f $path;
    my $size = -s _;
    croak "VHD size must be a multiple of 512 (got $size)" if $size % 512;
    croak "VHD must be at least $UPLOAD_MIN bytes (20 MiB plus a 512-byte footer)"
        if $size < $UPLOAD_MIN;
    open my $fh, '<:raw', $path or croak "open $path: $!";
    seek $fh, -512, 2 or croak "seek $path: $!";
    my $footer;
    my $n = read($fh, $footer, 512);
    close $fh;
    croak "short footer read" unless defined $n && $n == 512;
    croak "file does not end with a VHD footer (conectix)" unless vhd_footer_ok($footer);
    return $size;
}

sub vhd_size_from_disk {
    my ($disk) = @_;
    my $p = ref $disk eq 'HASH' ? ($disk->{properties} // {}) : {};
    if (defined $p->{diskSizeBytes} && $p->{diskSizeBytes} =~ /^\d+$/ && $p->{diskSizeBytes} > 0) {
        return $p->{diskSizeBytes} + 512;
    }
    if (defined $p->{diskSizeGB} && $p->{diskSizeGB} =~ /^\d+$/ && $p->{diskSizeGB} > 0) {
        return $p->{diskSizeGB} * 1024 * 1024 * 1024 + 512;
    }
    croak "disk has no diskSizeBytes or diskSizeGB; pass --vhd-bytes";
}

sub _blob_headers {
    my ($extra) = @_;
    return {
        Accept => '*/*',
        'x-ms-version' => $BLOB_VERSION,
        'Content-Type' => 'application/octet-stream',
        %{ $extra // {} },
    };
}

sub upload_pages {
    my (%o) = @_;
    my $sas = $o{sas} // croak "sas required";
    my $path = $o{path} // croak "path required";
    my $size = $o{size} // check_vhd_path($path);
    Azure::Http::request(
        method => 'PUT',
        url => $sas,
        raw_body => 1,
        body => '',
        headers => _blob_headers({
            'x-ms-blob-type' => 'PageBlob',
            'x-ms-blob-content-length' => $size,
        }),
    );
    open my $fh, '<:raw', $path or croak "open $path: $!";
    for my $r (@{ page_ranges($size, $o{chunk}) }) {
        seek $fh, $r->{start}, 0 or croak "seek: $!";
        my $buf;
        my $n = read($fh, $buf, $r->{length});
        croak "short read at $r->{start}" unless defined $n && $n == $r->{length};
        Azure::Http::request(
            method => 'PUT',
            url => sas_query($sas, 'comp=page'),
            raw_body => 1,
            body => $buf,
            headers => _blob_headers({
                'x-ms-page-write' => 'update',
                'x-ms-range' => "bytes=$r->{start}-$r->{end}",
            }),
        );
    }
    close $fh;
    return $size;
}

sub download_pages {
    my (%o) = @_;
    my $sas = $o{sas} // croak "sas required";
    my $path = $o{path} // croak "path required";
    my $size = $o{size} // croak "size required";
    open my $out, '>:raw', $path or croak "open $path: $!";
    my $got = 0;
    for my $r (@{ page_ranges($size, $o{chunk}) }) {
        my $res = Azure::Http::request(
            method => 'GET',
            url => $sas,
            raw_body => 1,
            accept_status => [206],
            headers => _blob_headers({
                Range => "bytes=$r->{start}-$r->{end}",
            }),
        );
        my $chunk = $res->{content} // '';
        print {$out} $chunk;
        $got += length($chunk);
    }
    close $out;
    return $got;
}

1;
