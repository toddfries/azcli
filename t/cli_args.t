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
use Test::More;

my $bin = "$FindBin::Bin/../bin/azcli";
ok(-x $bin, 'azcli executable');

sub run_cli {
    my (@args) = @_;
    my $cmd = join(' ', map { quotemeta($_) } $bin, @args);
    my $out = `$cmd 2>&1`;
    my $rc = $? >> 8;
    return ($rc, $out);
}

{
    my ($rc, $out) = run_cli('help');
    is($rc, 0, 'help exit 0');
    like($out, qr/login/, 'help mentions login');
    like($out, qr/READ-ONLY/, 'help states read-only');
}

{
    my ($rc, $out) = run_cli('version');
    is($rc, 0, 'version ok');
    like($out, qr/azcli /, 'version string');
}

{
    my ($rc, $out) = run_cli('nope');
    isnt($rc, 0, 'unknown command non-zero');
}

{
    my ($rc, $out) = run_cli('nsg');
    isnt($rc, 0, 'nsg without subcmd fails');
    like($out, qr/usage: azcli nsg/, 'nsg usage');
}

{
    my ($rc, $out) = run_cli('nsg', 'get');
    isnt($rc, 0, 'nsg get missing args fails');
    like($out, qr/required/, 'nsg get required msg');
}

{
    my ($rc, $out) = run_cli('nsg', 'compare');
    isnt($rc, 0, 'nsg compare missing args fails');
    like($out, qr/required/, 'nsg compare required msg');
}

{
    my ($rc, $out) = run_cli('help');
    like($out, qr/vm list/, 'help mentions vm list');
    like($out, qr/vm compare/, 'help mentions vm compare');
    like($out, qr/vm status/, 'help mentions vm status');
}

{
    my ($rc, $out) = run_cli('vm');
    isnt($rc, 0, 'vm without subcmd fails');
    like($out, qr/usage: azcli vm/, 'vm usage');
}

{
    my ($rc, $out) = run_cli('vm', 'get');
    isnt($rc, 0, 'vm get missing args fails');
    like($out, qr/required/, 'vm get required msg');
}

{
    my ($rc, $out) = run_cli('vm', 'compare');
    isnt($rc, 0, 'vm compare missing args fails');
    like($out, qr/required/, 'vm compare required msg');
}

{
    my ($rc, $out) = run_cli('help');
    like($out, qr/activity list/, 'help mentions activity list');
    like($out, qr/resource-type all/, 'help mentions resource-type all default');
}

{
    my ($rc, $out) = run_cli('activity');
    isnt($rc, 0, 'activity without subcmd fails');
    like($out, qr/usage: azcli activity/, 'activity usage');
}

{
    my ($rc, $out) = run_cli('help');
    like($out, qr/asr status/, 'help mentions asr status');
    like($out, qr/reprotect/, 'help mentions reprotect');
}

{
    my ($rc, $out) = run_cli('asr');
    isnt($rc, 0, 'asr without subcmd fails');
    like($out, qr/usage: azcli asr/, 'asr usage');
}

done_testing();


