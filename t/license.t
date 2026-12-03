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
use File::Find;
use Test::More;

my $root = "$FindBin::Bin/..";
my $notice = qr/Copyright \(c\) 2026 Todd T\. Fries/;
my $permission = qr/Permission to use, copy, modify, and distribute this software/;
my $disclaimer = qr/THE SOFTWARE IS PROVIDED "AS IS"/;

my @files;
find({
    wanted => sub {
        return unless -f $_;
        return unless /\.(pm|t|pl)\z/ || $_ eq 'azcli';
        my $path = $File::Find::name;
        # skip anything under .git
        return if $path =~ m{/\.git/};
        push @files, $path;
    },
    no_chdir => 1,
}, "$root/bin", "$root/lib", "$root/t");
push @files, "$root/Makefile.PL" if -f "$root/Makefile.PL";

# also bin/azcli may not end in .pm
{
    my $cli = "$root/bin/azcli";
    push @files, $cli if -f $cli && !grep { $_ eq $cli } @files;
}

@files = sort @files;
ok(@files > 0, 'found perl sources');

for my $f (@files) {
    open my $fh, '<', $f or die "read $f: $!";
    local $/;
    my $src = <$fh>;
    close $fh;
    my $rel = $f;
    $rel =~ s{^\Q$root\E/}{};
    like($src, $notice, "$rel has copyright");
    like($src, $permission, "$rel has permission grant");
    like($src, $disclaimer, "$rel has AS IS disclaimer");
}

done_testing();
