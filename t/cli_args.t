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
use lib "$FindBin::Bin/../lib";
use Test::More;
use Azure;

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
    like($out, qr/GET-only|--rw/, 'help mentions default GET-only / --rw');
    like($out, qr/vm list/, 'help mentions vm list');
    like($out, qr/status\|compare|vm list\|get\|status/, 'help mentions vm subcmds');
    like($out, qr/nic list/, 'help mentions nic list');
    like($out, qr/activity list/, 'help mentions activity list');
    like($out, qr/asr status/, 'help mentions asr status');
    unlike($out, qr/asr-mac-drill/, 'help does not mention the removed drill script');
    like($out, qr/auto\|pkce\|device\|sp\|mi/, 'help login modes');
    like($out, qr/backup items/, 'help mentions backup items');
    like($out, qr/--until snapshot\|vault/, 'help mentions backup until');
    unlike($out, qr/device\|az\|sp/, 'help does not offer mode az');
    like($out, qr/shutdown/, 'help mentions shutdown');
    like($out, qr/vm restorepoint/, 'help mentions vm restorepoint');
    unlike($out, qr/vm snapshot/, 'help does not advertise vm snapshot');
    like($out, qr/api-version/, 'help mentions per-command api version');
    like($out, qr/location list/, 'help mentions location list');
    like($out, qr/disk list/, 'help mentions disk list');
    like($out, qr/snapshot list/, 'help mentions disk snapshot');
    like($out, qr/vm list\|get\|status\|compare\|nics\|disks\|resources\|wait\|power\|restorepoint\|create\|diskio\|vmstat/, 'help mentions vm create');
    like($out, qr/vm diskio \[MINUTES\]/, 'help mentions vm diskio');
    like($out, qr/vm vmstat \[MINUTES\]/, 'help mentions vm vmstat');
    like($out, qr/vm resources/, 'help mentions vm resources');
    like($out, qr/resource list/, 'help mentions resource list');
    like($out, qr/inventory https/, 'help mentions inventory https');
    like($out, qr/inventory software/, 'help mentions inventory software');
    like($out, qr/inventory oslevel/, 'help mentions inventory oslevel');
    like($out, qr/inventory ip/, 'help mentions inventory ip');
    like($out, qr/inventory updates/, 'help mentions inventory updates');
    like($out, qr/rg list/, 'help mentions rg list');
    like($out, qr/--format json\|text\|git\|csv/, 'help mentions nsg get formats');
    like($out, qr/--class critical\|security\|other/, 'help mentions update class');
    like($out, qr/nsg rule/, 'help mentions nsg rules');
    like($out, qr/subnet list/, 'help mentions subnet');
    like($out, qr/storage blob/, 'help mentions blob storage');
    like($out, qr/--dry-run/, 'help mentions dry-run');
    like($out, qr/--cost-period/, 'help mentions cost period');
    like($out, qr/cost sections/, 'help mentions cost sections');
    like($out, qr/cost compare/, 'help mentions cost compare');
}

{
    my ($rc, $out) = run_cli('inventory');
    isnt($rc, 0, 'inventory without subcmd fails');
    like($out, qr/usage: azcli inventory https/, 'inventory usage');
}

{
    my ($rc, $out) = run_cli('location');
    isnt($rc, 0, 'location without subcmd fails');
    like($out, qr/usage: azcli location list/, 'location usage');
}

{
    my ($rc, $out) = run_cli('locations');
    isnt($rc, 0, 'locations alias without subcmd fails');
    like($out, qr/usage: azcli location list/, 'locations alias usage');
}

{
    my ($rc, $out) = run_cli('version');
    is($rc, 0, 'version ok');
    like($out, qr/^azcli \Q$Azure::VERSION\E\n/m, 'version matches Azure::VERSION');
    like($out, qr/write=/, 'version shows write gate');
}

{
    my ($rc, $out) = run_cli('--rw', 'version');
    is($rc, 0, '--rw version ok');
    like($out, qr/write=on/, '--rw enables write flag in version');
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
    my ($rc, $out) = run_cli('vm', 'power', '--action', 'start');
    isnt($rc, 0, 'vm power without --rw fails');
    like($out, qr/--rw|required|write/i, 'vm power hints write or required');
}

{
    my ($rc, $out) = run_cli('vm', 'restorepoint', '--rg', 'rg1', '--name', 'vm1');
    isnt($rc, 0, 'vm restorepoint without --rw fails');
    like($out, qr/--rw|required|write/i, 'vm restorepoint hints write or required');
}

{
    my ($rc, $out) = run_cli('vm', 'snapshot', '--rg', 'rg1', '--name', 'vm1');
    isnt($rc, 0, 'vm snapshot is not a command');
    like($out, qr/restorepoint/, 'usage names vm restorepoint');
    unlike($out, qr/is now/, 'no compatibility hint');
}

{
    my ($rc, $out) = run_cli('activity');
    isnt($rc, 0, 'activity without subcmd fails');
    like($out, qr/usage: azcli activity/, 'activity usage');
}

{
    my ($rc, $out) = run_cli('asr');
    isnt($rc, 0, 'asr without subcmd fails');
    like($out, qr/usage: azcli asr/, 'asr usage');
}

{
    my ($rc, $out) = run_cli('nic');
    isnt($rc, 0, 'nic without subcmd fails');
    like($out, qr/usage: azcli nic/, 'nic usage');
}

{
    my ($rc, $out) = run_cli('disk');
    isnt($rc, 0, 'disk without subcmd fails');
    like($out, qr/usage: azcli disk/, 'disk usage');
}

{
    my ($rc, $out) = run_cli('disk', 'create', '--rg', 'rg1', '--name', 'd1', '--location', 'eastus', '--size-gb', '32');
    isnt($rc, 0, 'disk create without --rw fails');
    like($out, qr/--rw|required|write/i, 'disk create hints write or required');
}

{
    my ($rc, $out) = run_cli('vm', 'create');
    isnt($rc, 0, 'vm create missing args fails');
    like($out, qr/required/, 'vm create required');
}

{
    my ($rc, $out) = run_cli('nsg', 'rule');
    isnt($rc, 0, 'nsg rule without verb fails');
    like($out, qr/usage: azcli nsg rule/, 'nsg rule usage');
}

{
    my ($rc, $out) = run_cli('storage');
    isnt($rc, 0, 'storage without area fails');
    like($out, qr/usage: azcli storage/, 'storage usage');
}

{
    my ($rc, $out) = run_cli('snapshot', 'create', '--rg', 'rg1', '--name', 's1', '--location', 'eastus', '--disk', 'd1');
    isnt($rc, 0, 'snapshot create without --rw fails');
    like($out, qr/--rw|required|write/i, 'snapshot create hints write or required');
}

{
    my ($rc, $out) = run_cli('login', '--mode', 'az');
    isnt($rc, 0, 'mode az is rejected');
    like($out, qr/does not call az/, 'mode az explains that the program does not call az');
    unlike($out, qr/get-access-token/, 'mode az does not ask az for a token');
}

{
    my $root = "$FindBin::Bin/..";
    my @scan = (
        "$root/lib", "$root/bin", "$root/man", "$root/apidocs",
        "$root/scripts", "$root/README.md", "$root/future-todo.md",
    );
    my @hits;
    File::Find::find({
        no_chdir => 1,
        wanted => sub {
            return unless -f $_;
            return if $File::Find::name =~ m{/\.git/};
            open my $fh, '<', $_ or die "read $_: $!";
            local $/;
            my $src = <$fh>;
            close $fh;
            my $rel = $File::Find::name;
            $rel =~ s{^\Q$root\E/}{};
            push @hits, "$rel calls az" if $src =~ /`az\b|command -v az\b|\baz login\b|\baz account\b/;
        },
    }, @scan);
    is_deeply(\@hits, [], 'program and docs do not call az') or diag(join("\n", @hits));
}

{
    my ($rc, $out) = run_cli('cost');
    isnt($rc, 0, 'cost without subcmd fails');
    like($out, qr/usage: azcli cost sections/, 'cost usage');
}

{
    my ($rc, $out) = run_cli('--cost-period', 'week', 'version');
    isnt($rc, 0, 'bad cost period fails');
    like($out, qr/hour or month/, 'bad period message');
}

{
    my ($rc, $out) = run_cli('cost', 'sections', '--format', 'text');
    is($rc, 0, 'cost sections needs no network');
    like($out, qr/group\s+yes\s+free/, 'sections text shows a free line');
    like($out, qr/public-ip\s+yes\s+plugin/, 'sections text shows a retail public IP rate');
    like($out, qr/rest\s+no\s+missing/, 'raw rest stays unpriced');
    my ($missing) = $out =~ /^(missing: .*)$/m;
    like($missing, qr/\brest\b/, 'missing list keeps rest');
    like($missing, qr/\bdisk-transfer\b/, 'missing list keeps disk transfer');
    like($missing, qr/\brestore-point\b/, 'missing list keeps restore points');
    unlike($missing, qr/\bpublic-ip\b/, 'public IP is no longer missing');
}

{
    my ($rc, $out) = run_cli('--dry-run', '--cost-period', 'hour', 'group', 'create',
        '--sub', '00000000-0000-0000-0000-000000000000', '--name', 'rg', '--location', 'eastus');
    is($rc, 0, 'dry-run group create does not need --rw');
    like($out, qr/"complete":true/, 'free change is complete');
    like($out, qr/"added":"0\.000000"/, 'free change adds zero');
    like($out, qr/"period":"hour"/, 'hour period selected');
    like($out, qr/"hours":1/, 'hour is one hour');
    unlike($out, qr/requires writes|write blocked/, 'dry-run did not hit the write gate');
}

{
    my ($rc, $out) = run_cli('--dry-run', 'disk', 'create',
        '--sub', '00000000-0000-0000-0000-000000000000',
        '--rg', 'rg1', '--name', 'd1', '--location', 'eastus', '--size-gb', '32');
    is($rc, 0, 'dry-run disk create does not need --rw');
    like($out, qr/"section":"disk"/, 'disk section');
    like($out, qr/"size_gb":"32"/, 'dry-run keeps the size that the rate uses');
    unlike($out, qr/No rate table yet/, 'disk create no longer stops at an empty rate table');
    unlike($out, qr/requires writes|write blocked/, 'disk dry-run did not hit the write gate');
}

{
    my ($rc, $out) = run_cli('--dry-run', 'vm', 'power',
        '--sub', '00000000-0000-0000-0000-000000000000',
        '--rg', 'rg1', '--name', 'vm1', '--action', 'shutdown');
    is($rc, 0, 'dry-run shutdown does not need --rw');
    like($out, qr/"section":"vm-power"/, 'power section');
    like($out, qr/"effect":"decrease"/, 'shutdown decreases compute');
    unlike($out, qr/requires writes|write blocked/, 'power dry-run skipped the write');
}

{
    my ($rc, $out) = run_cli('--dry-run', 'vm', 'restorepoint',
        '--sub', '00000000-0000-0000-0000-000000000000',
        '--rg', 'rg1', '--name', 'vm1');
    is($rc, 0, 'dry-run vm restorepoint does not need --rw');
    like($out, qr/"section":"restore-point"/, 'restore point section id');
    unlike($out, qr/requires writes|write blocked/, 'restorepoint dry-run skipped the write');
}

{
    my ($rc, $out) = run_cli('--dry-run', 'vm', 'snapshot',
        '--sub', '00000000-0000-0000-0000-000000000000',
        '--rg', 'rg1', '--name', 'vm1');
    isnt($rc, 0, 'dry-run does not accept vm snapshot');
    unlike($out, qr/"section":"restore-point"/, 'old name does not quote a restore point');
}

{
    my ($rc, $out) = run_cli('--dry-run', 'vm', 'create',
        '--sub', '00000000-0000-0000-0000-000000000000',
        '--rg', 'rg1', '--name', 'vm1', '--location', 'eastus', '--nic', 'nic1',
        '--password', 'correct-horse');
    is($rc, 0, 'dry-run vm create does not need --rw');
    like($out, qr/"section":"vm"/, 'vm gap');
    unlike($out, qr/correct-horse/, 'password stays out of the cost report');
}

{
    my ($rc, $out) = run_cli('--cost-period', 'hour', 'version');
    is($rc, 0, 'hour period version ok');
    like($out, qr/cost-period=hour/, 'version shows the period');
    like($out, qr/dry-run=off/, 'version shows dry-run off');
}

done_testing();
