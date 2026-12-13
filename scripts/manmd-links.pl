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

# Rewrite mandoc -T markdown citations.
# A name(section) whose roff page is in the same directory becomes a
# relative link to name.section.md, whether or not that file exists yet.
# Any other citation links to https://man.openbsd.org/name.section.
# The uppercase title and footer (AZCLI(1)) are left alone.
use strict;
use warnings;

die "usage: manmd-links.pl file.md\n" unless @ARGV == 1;
my ($file) = @ARGV;

my $dir = $file;
$dir =~ s{/[^/]+\z}{};
$dir = '.' if $dir eq $file;

my %local;
opendir my $dh, $dir or die "opendir $dir: $!";
while (my $ent = readdir $dh) {
    next if $ent =~ /\.md(?:\.tmp)?\z/;
    next unless $ent =~ /\A(.+)\.(\d[a-z]?)\z/;
    $local{"$1($2)"} = "$1.$2.md";
}
closedir $dh;

open my $in, '<', $file or die "read $file: $!";
local $/;
my $text = <$in>;
close $in;
die "empty $file\n" unless defined $text;

$text =~ s{
    (?<!\[)
    ([A-Za-z_][A-Za-z0-9_+\-]*)
    \(
    (\d[a-z]?)
    \)
    (?!\]\()
}{
    my ($name, $sec) = ($1, $2);
    my $label = "$name($sec)";
    if ($name eq uc $name) {
        $label;
    } elsif (my $href = $local{$label}) {
        "[$label]($href)";
    } else {
        "[$label](https://man.openbsd.org/$name.$sec)";
    }
}gex;

open my $out, '>', $file or die "write $file: $!";
print $out $text;
close $out;
