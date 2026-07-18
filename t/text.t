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
use Azure::Text;

{
    my @lines = Azure::Text::table_lines(
        header => [qw(NAME STATE)],
        rows   => [
            [ 'a', 'ok' ],
            [ 'longer-name', 'failing' ],
        ],
    );
    is(scalar @lines, 4, 'header + underline + 2 data rows');
    like($lines[0], qr/^NAME\s+STATE/, 'header labels');
    like($lines[1], qr/^-+\s+-+$/, 'underline');
    # Column 2 starts at same index on every data row (and header)
    my $idx = index($lines[0], 'STATE');
    ok($idx > 0, 'found STATE col');
    is(index($lines[2], 'ok'), $idx, 'row1 STATE col aligned with header');
    is(index($lines[3], 'failing'), $idx, 'row2 STATE col aligned with header');
}

{
    my @lines = Azure::Text::table_lines(
        rows => [ [ 'k', 'v' ], [ 'kk', 'vv' ] ],
        underline => 0,
    );
    is(scalar @lines, 2, 'no header');
    my $idx = index($lines[1], 'vv');
    is(index($lines[0], 'v'), $idx, 'value column aligned without header');
}

{
    my @lines = Azure::Text::table_lines(
        header => [qw(N V)],
        rows   => [ [ 1, 10 ], [ 20, 3 ] ],
        align  => [ 'r', 'r' ],
    );
    my $idx = index($lines[0], 'V');
    # right-aligned: last char of "10" and "3 " end at same col
    ok(length($lines[2]) == length($lines[3]), 'right-align rows same width');
    is(substr($lines[2], -2), '10', 'row1 ends with 10');
}

{
    is(Azure::Text::cell(undef), '', 'cell undef');
    is(Azure::Text::cell("a\nb"), 'a b', 'cell newlines');
    is(Azure::Text::table(rows => []), '', 'empty table');
}

done_testing();
