#!/usr/bin/env perl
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

done_testing();
