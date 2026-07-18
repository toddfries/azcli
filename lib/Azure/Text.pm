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

package Azure::Text;
use strict;
use warnings;

# Column-aligned text tables for --format text output.
# Widths grow to fit content (may be very wide); no truncation.

sub cell {
    my ($v) = @_;
    return '' unless defined $v;
    my $s = "$v";
    $s =~ s/[\r\n\t]+/ /g;
    return $s;
}

sub col_widths {
    my ($rows) = @_;
    my @w;
    for my $row (@{ $rows // [] }) {
        next unless ref $row eq 'ARRAY';
        for my $i (0 .. $#$row) {
            my $l = length cell($row->[$i]);
            $w[$i] = $l if !defined $w[$i] || $l > $w[$i];
        }
    }
    for my $i (0 .. $#w) {
        $w[$i] = 0 unless defined $w[$i];
    }
    return @w;
}

# Return list of lines (no trailing newline on each).
#   header => [ ... ]     optional header row
#   rows   => [ [..], … ]
#   sep    => '  '        column separator (default two spaces)
#   indent => ''          prefix each line
#   align  => ['l','r',…] per-column; default all left
#   underline => 1        dash rule under header (default 1 if header)
sub table_lines {
    my (%opt) = @_;
    my $header = $opt{header};
    my $rows   = $opt{rows} // [];
    return () unless (ref $header eq 'ARRAY' && @$header) || @$rows;

    my $sep    = $opt{sep} // '  ';
    my $indent = $opt{indent} // '';
    my $align  = $opt{align} // [];
    my $uline  = exists $opt{underline} ? $opt{underline} : (ref $header eq 'ARRAY' ? 1 : 0);

    my @all;
    push @all, $header if ref $header eq 'ARRAY' && @$header;
    push @all, @$rows;
    my @w = col_widths(\@all);

    my $fmt = sub {
        my ($row) = @_;
        $row = [] unless ref $row eq 'ARRAY';
        my @cells;
        for my $i (0 .. $#w) {
            my $c = cell($row->[$i]);
            my $a = $align->[$i] // 'l';
            if ($a eq 'r') {
                push @cells, sprintf('%*s', $w[$i], $c);
            } else {
                push @cells, sprintf('%-*s', $w[$i], $c);
            }
        }
        # drop trailing empty columns still pad — keep full width for alignment
        return $indent . join($sep, @cells);
    };

    my @lines;
    if (ref $header eq 'ARRAY' && @$header) {
        push @lines, $fmt->($header);
        if ($uline) {
            push @lines, $indent . join($sep, map { $_ > 0 ? ('-' x $_) : '' } @w);
        }
    }
    for my $row (@$rows) {
        push @lines, $fmt->($row);
    }
    return @lines;
}

sub table {
    my (%opt) = @_;
    my @lines = table_lines(%opt);
    return '' unless @lines;
    return join("\n", @lines) . "\n";
}

# Key/value pairs as two-column table (KEY  VALUE), widths fitted.
sub kv_lines {
    my ($pairs, %opt) = @_;
    # $pairs: arrayref of [key, value] or hashref
    my @rows;
    if (ref $pairs eq 'HASH') {
        for my $k (sort keys %$pairs) {
            push @rows, [ $k, cell($pairs->{$k}) ];
        }
    } elsif (ref $pairs eq 'ARRAY') {
        for my $p (@$pairs) {
            next unless ref $p eq 'ARRAY';
            push @rows, [ cell($p->[0]), cell($p->[1]) ];
        }
    }
    return table_lines(
        rows   => \@rows,
        sep    => $opt{sep} // '  ',
        indent => $opt{indent} // '',
        align  => $opt{align} // [ 'l', 'l' ],
        underline => 0,
    );
}

1;
