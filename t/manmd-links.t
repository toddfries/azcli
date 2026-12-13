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
use File::Temp qw(tempdir);
use Test::More;

my $dir = tempdir(CLEANUP => 1);
my $script = "$FindBin::Bin/../scripts/manmd-links.pl";

open my $page, '>', "$dir/azcli-setup.7" or die $!;
close $page;

my $md = "$dir/azcli.1.md";
open my $out, '>', $md or die $!;
print $out <<'EOF';
AZCLI(1) - General Commands Manual

see azcli-setup(7).
Also eqn(7) and mdoc(7).

azcli-setup(7),
azcli-login(7)

OpenBSD 8.0 - December 12, 2026 - AZCLI(1)
EOF
close $out;

system($^X, $script, $md) == 0 or die "script failed: $?";
open my $in, '<', $md or die $!;
local $/;
my $text = <$in>;
close $in;

like($text, qr/^AZCLI\(1\) - General Commands Manual/m, 'title stays plain');
like($text, qr/- AZCLI\(1\)\n\z/, 'footer stays plain');
like($text, qr/\[azcli-setup\(7\)\]\(azcli-setup\.7\.md\)\./, 'local page links to its md');
like($text, qr/\[azcli-setup\(7\)\]\(azcli-setup\.7\.md\),/, 'comma stays outside the link');
like($text, qr/\[azcli-login\(7\)\]\(https:\/\/man\.openbsd\.org\/azcli-login\.7\)/,
    'missing tree page links to man.openbsd.org');
like($text, qr/\[eqn\(7\)\]\(https:\/\/man\.openbsd\.org\/eqn\.7\)/, 'eqn links out');
like($text, qr/\[mdoc\(7\)\]\(https:\/\/man\.openbsd\.org\/mdoc\.7\)/, 'mdoc links out');
unlike($text, qr/azcli-setup\.7\.md\.md/, 'local link is one md suffix');

system($^X, $script, $md) == 0 or die "second pass failed: $?";
open my $in2, '<', $md or die $!;
my $again = <$in2>;
close $in2;
is($again, $text, 'a second pass does not wrap links again');

done_testing();
