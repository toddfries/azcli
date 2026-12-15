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
use Azure::Network::NSG;

sub _rule {
    my (%p) = @_;
    my %props = (
        priority => $p{priority},
        direction => $p{direction} // 'Inbound',
        access => $p{access} // 'Allow',
        protocol => $p{protocol} // 'Tcp',
        sourcePortRange => '*',
        destinationPortRange => $p{dport},
        provisioningState => 'Succeeded',
    );
    if ($p{prefixes}) {
        $props{sourceAddressPrefixes} = $p{prefixes};
    } else {
        $props{sourceAddressPrefix} = $p{prefix} // '*';
    }
    $props{destinationAddressPrefix} = '*';
    $props{description} = $p{description} if exists $p{description};
    $props{sourceApplicationSecurityGroups} = $p{asgs} if $p{asgs};
    return {
        name => $p{name},
        etag => $p{etag} // 'W/"rule"',
        id => "/subscriptions/sub/resourceGroups/rg-a/providers/Microsoft.Network/networkSecurityGroups/app-nsg/securityRules/$p{name}",
        properties => \%props,
    };
}

sub _nsg {
    my (%p) = @_;
    return {
        name => 'app-nsg',
        location => 'eastus',
        etag => $p{etag} // 'W/"one"',
        id => $p{id} // '/subscriptions/sub/resourceGroups/rg-a/providers/Microsoft.Network/networkSecurityGroups/app-nsg',
        type => 'Microsoft.Network/networkSecurityGroups',
        properties => {
            provisioningState => $p{state} // 'Updating',
            resourceGuid => $p{guid} // 'guid-a',
            securityRules => $p{rules},
            defaultSecurityRules => $p{defaults} // [],
            networkInterfaces => $p{nics} // [ { id => '/subscriptions/sub/resourceGroups/rg-a/providers/Microsoft.Network/networkInterfaces/nic-a' } ],
            subnets => [ { id => '/subscriptions/sub/resourceGroups/rg-a/providers/Microsoft.Network/virtualNetworks/vnet/subnets/sub-a' } ],
        },
    };
}

my $asg = '/subscriptions/sub/resourceGroups/rg-a/providers/Microsoft.Network/applicationSecurityGroups/app-servers';

my $rules_a = [
    _rule(name => 'allow-https', priority => 200, dport => '443'),
    _rule(name => 'allow-ssh', priority => 100, dport => '22', prefix => '10.0.0.0/8',
        description => 'ssh', asgs => [ { id => $asg } ]),
];
my $rules_b = [
    _rule(name => 'allow-ssh', priority => 100, dport => '22',
        prefixes => ['10.0.0.0/8'], description => 'ssh', asgs => [ { id => $asg } ],
        etag => 'W/"other-rule"'),
    _rule(name => 'allow-https', priority => 200, dport => '443', description => ''),
];

my $a = _nsg(rules => $rules_a);
my $b = _nsg(
    rules => $rules_b,
    etag => 'W/"two"',
    state => 'Succeeded',
    guid => 'guid-b',
    id => '/subscriptions/sub/resourceGroups/rg-a/providers/Microsoft.Network/networkSecurityGroups/app-nsg',
    nics => [ { id => '/subscriptions/sub/resourceGroups/rg-a/providers/Microsoft.Network/networkInterfaces/nic-b' } ],
);

my %view = (format => 'git', rg => 'rg-a');
my $git_a = Azure::Network::NSG::render($a, %view);
my $git_b = Azure::Network::NSG::render($b, %view);
is($git_a, $git_b, 'etag and prefix shape do not change git bytes');
unlike($git_a, qr/etag|provisioningState|resourceGuid|networkInterfaces|subscriptions/,
    'git output omits volatile ARM fields');
like($git_a, qr/^name app-nsg\nrg rg-a\nlocation eastus\n/s, 'git identity header');
like($git_a, qr/description\n/, 'description column stays in the header');

my @lines = split /\n/, $git_a;
my @rule_lines = grep { /^\t?custom\t/ || /^custom\t/ } @lines;
is(scalar @rule_lines, 2, 'two custom rules');
like($rule_lines[0], qr/^custom\t100\tallow-ssh\t/, 'lower priority sorts first');
like($rule_lines[0], qr/\tapp-servers\t\tssh$/, 'ASG id is the basename and description is kept');
like($rule_lines[1], qr/^custom\t200\tallow-https\t/, 'second rule follows');
like($rule_lines[1], qr/\t\t$/, 'empty description stays an empty field');

my $changed = _nsg(rules => [
    _rule(name => 'allow-https', priority => 200, dport => '443'),
    _rule(name => 'allow-ssh', priority => 100, dport => '2222', prefix => '10.0.0.0/8',
        description => 'ssh', asgs => [ { id => $asg } ]),
]);
my $git_c = Azure::Network::NSG::render($changed, %view);
my @before = split /\n/, $git_a;
my @after = split /\n/, $git_c;
is(scalar @before, scalar @after, 'a port change keeps the line count');
my $diff = 0;
for my $i (0 .. $#before) {
    $diff++ if $before[$i] ne $after[$i];
}
is($diff, 1, 'a port change replaces one git line');
like($git_c, qr/\t2222\t/, 'the new port is on that line');

my $with_default = _nsg(
    rules => $rules_a,
    defaults => [ _rule(name => 'AllowVNetInBound', priority => 65000, dport => '*', prefix => 'VirtualNetwork') ],
);
my $git_plain = Azure::Network::NSG::render($with_default, %view);
my $git_def = Azure::Network::NSG::render($with_default, %view, include_default => 1);
unlike($git_plain, qr/AllowVNetInBound/, 'default rules stay out');
like($git_def, qr/default\t65000\tAllowVNetInBound\t/, 'include-default adds the default row');

my $text = Azure::Network::NSG::render($a, format => 'text', rg => 'rg-a');
like($text, qr/^nsg app-nsg\n/, 'text title');
like($text, qr/allow-ssh/, 'text contains the rule name');
like($text, qr/kind\s{2,}priority/, 'text pads the header');

my $csv = Azure::Network::NSG::render($a, format => 'csv');
my $csv_b = Azure::Network::NSG::render($b, format => 'csv');
is($csv, $csv_b, 'csv bytes ignore the same noise');
like($csv, qr/^kind,priority,name,direction,access,protocol,src_port,dst_port,src,dst,src_asg,dst_asg,description\n/,
    'csv header has no identity lines');

my $quoted = _nsg(rules => [
    _rule(name => 'allow-ssh', priority => 100, dport => '22', description => 'ssh, admin'),
]);
my $csv_q = Azure::Network::NSG::render($quoted, format => 'csv');
like($csv_q, qr/"ssh, admin"/, 'a comma in a description is quoted');

my $same = Azure::Network::NSG::render($a, format => 'json');
is($same, $a, 'json returns the ARM object');
is($same->{etag}, 'W/"one"', 'json keeps the etag');

my $bin = "$FindBin::Bin/../bin/azcli";
{
    my $cmd = join(' ', map { quotemeta($_) } $bin,
        'nsg', 'get', '--format', 'xml', '--sub', '00000000-0000-0000-0000-000000000002',
        '--rg', 'rg-a', '--name', 'app-nsg');
    my $out = `$cmd 2>&1`;
    my $rc = $? >> 8;
    isnt($rc, 0, 'bad format fails');
    like($out, qr/invalid --format/, 'format names json, text, git, and csv');
    unlike($out, qr/management\.azure\.com/, 'bad format does not call Azure');
}

{
    my ($rc_g, $out_g) = _run('group');
    my ($rc_r, $out_r) = _run('rg');
    isnt($rc_g, 0, 'group without a subcommand fails');
    is($out_r, $out_g, 'rg prints the same usage as group');
    like($out_r, qr/usage: azcli group list\|get\|create\|delete/, 'usage names group');
}

{
    my ($rc, $out) = _run('help');
    is($rc, 0, 'help exits 0');
    like($out, qr/rg list/, 'help mentions rg list');
    like($out, qr/--format json\|text\|git\|csv/, 'help mentions nsg get formats');
}

sub _run {
    my (@args) = @_;
    my $cmd = join(' ', map { quotemeta($_) } $bin, @args);
    my $out = `$cmd 2>&1`;
    my $rc = $? >> 8;
    return ($rc, $out);
}

done_testing();
