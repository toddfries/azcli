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
use Azure::Diff::NSG;
use JSON qw(encode_json);

sub rule {
    my (%p) = @_;
    return {
        name => $p{name},
        etag => $p{etag} // 'W/"x"',
        properties => {
            priority  => $p{priority},
            direction => $p{direction} // 'Inbound',
            access    => $p{access} // 'Allow',
            protocol  => $p{protocol} // 'Tcp',
            sourceAddressPrefix      => $p{sap} // '*',
            destinationAddressPrefix => $p{dap} // '*',
            sourcePortRange          => $p{spr} // '*',
            destinationPortRange     => $p{dpr} // '443',
            description              => $p{desc} // '',
            ($p{saps} ? (sourceAddressPrefixes => $p{saps}) : ()),
            ($p{dprs} ? (destinationPortRanges => $p{dprs}) : ()),
        },
    };
}

sub nsg {
    my ($name, $loc, @rules) = @_;
    return {
        name => $name,
        location => $loc,
        id => "/subscriptions/x/resourceGroups/rg/providers/Microsoft.Network/networkSecurityGroups/$name",
        properties => {
            provisioningState => 'Succeeded',
            resourceGuid => "guid-$name",
            securityRules => \@rules,
            defaultSecurityRules => [
                rule(name => 'AllowVnetInBound', priority => 65000, dpr => '*'),
            ],
        },
    };
}

# --- normalize / fingerprint ---
{
    my $a = Azure::Diff::NSG::normalize_rule(rule(name => 'https', priority => 100, dpr => '443', desc => 'a'));
    my $b = Azure::Diff::NSG::normalize_rule(rule(name => 'https', priority => 100, dpr => '443', desc => 'b', etag => 'W/"z"'));
    is(Azure::Diff::NSG::rule_fingerprint($a), Azure::Diff::NSG::rule_fingerprint($b),
        'noise: etag+desc ignored by default');
    my $ad = Azure::Diff::NSG::normalize_rule(rule(name => 'https', priority => 100, dpr => '443', desc => 'a'), keep_desc => 1);
    my $bd = Azure::Diff::NSG::normalize_rule(rule(name => 'https', priority => 100, dpr => '443', desc => 'b'), keep_desc => 1);
    isnt(Azure::Diff::NSG::rule_fingerprint($ad), Azure::Diff::NSG::rule_fingerprint($bd),
        'keep_desc makes description significant');
}

{
    my $single = Azure::Diff::NSG::normalize_rule(rule(name => 'r', priority => 1, sap => '10.0.0.0/8'));
    my $multi  = Azure::Diff::NSG::normalize_rule({
        name => 'r',
        properties => {
            priority => 1, direction => 'Inbound', access => 'Allow', protocol => 'Tcp',
            sourceAddressPrefixes => ['10.0.0.0/8'],
            destinationAddressPrefix => '*',
            sourcePortRange => '*', destinationPortRange => '443',
        },
    });
    is(Azure::Diff::NSG::rule_fingerprint($single), Azure::Diff::NSG::rule_fingerprint($multi),
        'single prefix ≡ one-element prefixes array');
}

{
    my $u = Azure::Diff::NSG::normalize_rule({
        name => 'r',
        properties => {
            priority => 1, direction => 'Inbound', access => 'Allow', protocol => 'Tcp',
            sourceAddressPrefixes => ['10.1.0.0/16', '10.0.0.0/8'],
            destinationAddressPrefix => '*', sourcePortRange => '*', destinationPortRange => '443',
        },
    });
    is_deeply($u->{sourceAddressPrefixes}, ['10.0.0.0/8', '10.1.0.0/16'], 'prefixes sorted');
}

ok(!defined Azure::Diff::NSG::normalize_rule(undef), 'normalize undef → undef');
ok(!defined Azure::Diff::NSG::normalize_rule('x'), 'normalize non-hash → undef');
is_deeply(Azure::Diff::NSG::rules_from_nsg(undef), [], 'rules_from_nsg undef');
is_deeply(Azure::Diff::NSG::rules_from_nsg({}), [], 'rules_from_nsg empty');

# --- compare_nsgs equal / unequal ---
{
    my $L = nsg('nsg-app', 'eastus',
        rule(name => 'allow-https', priority => 100, dpr => '443'),
        rule(name => 'deny-all', priority => 4096, access => 'Deny', protocol => '*', dpr => '*'),
    );
    my $R = nsg('nsg-app', 'westus',
        rule(name => 'allow-https', priority => 100, dpr => '443', desc => 'noise'),
        rule(name => 'deny-all', priority => 4096, access => 'Deny', protocol => '*', dpr => '*'),
    );
    my $cmp = Azure::Diff::NSG::compare_nsgs($L, $R);
    ok($cmp->{equal}, 'equal after noise strip');
    is($cmp->{matched}, 2, 'two matched rules');
}

{
    my $L = nsg('nsg-app', 'eastus',
        rule(name => 'allow-https', priority => 100, dpr => '443'),
        rule(name => 'deny-all', priority => 4096, access => 'Deny', protocol => '*', dpr => '*'),
    );
    my $R = nsg('nsg-app', 'westus',
        rule(name => 'allow-https', priority => 100, dpr => '8443'),
        rule(name => 'allow-ssh', priority => 110, dpr => '22', sap => '10.0.0.0/8'),
    );
    my $cmp = Azure::Diff::NSG::compare_nsgs($L, $R);
    ok(!$cmp->{equal}, 'not equal when ports differ');
    is(scalar @{ $cmp->{rules_diff} }, 1, 'one rule body diff');
    is($cmp->{rules_diff}[0]{name}, 'allow-https', 'https rule differs');
    is(scalar @{ $cmp->{only_left} }, 1, 'deny-all only left');
    is(scalar @{ $cmp->{only_right} }, 1, 'allow-ssh only right');
}

{
    my $empty = nsg('e', 'eastus');
    $empty->{properties}{securityRules} = [];
    my $cmp = Azure::Diff::NSG::compare_nsgs($empty, $empty);
    ok($cmp->{equal}, 'empty rules equal');
    is($cmp->{matched}, 0, 'zero matched on empty');
}

{
    eval { Azure::Diff::NSG::compare_nsgs(undef, {}) };
    like($@, qr/left nsg required/, 'compare_nsgs dies on undef left');
    eval { Azure::Diff::NSG::compare_nsgs({}, undef) };
    like($@, qr/right nsg required/, 'compare_nsgs dies on undef right');
}

# --- pair_key_for / prefix / map ---
{
    is(Azure::Diff::NSG::pair_key_for('rega.app.control.nsg', side => 'left', left_prefix => 'rega.'),
        'app.control.nsg', 'strip left prefix');
    is(Azure::Diff::NSG::pair_key_for('regb.app.control.nsg', side => 'right', right_prefix => 'regb.'),
        'app.control.nsg', 'strip right prefix');
    is(Azure::Diff::NSG::pair_key_for('rega.app.control.nsg', side => 'left', left_prefix => 'regb.'),
        'rega.app.control.nsg', 'wrong prefix leaves name');
    is(Azure::Diff::NSG::pair_key_for('rega.x', side => 'left'), 'rega.x', 'no prefix → identity');
}

{
    my $map = { 'PRIMARY-VNET-ManagementSubnet-NSG' => 'DR-VNET-ManagementSubnet-NSG' };
    is(Azure::Diff::NSG::pair_key_for('PRIMARY-VNET-ManagementSubnet-NSG',
        side => 'left', name_map => $map, left_prefix => 'rega.'),
        'DR-VNET-ManagementSubnet-NSG', 'map overrides left name');
    is(Azure::Diff::NSG::pair_key_for('DR-VNET-ManagementSubnet-NSG',
        side => 'right', name_map => $map, right_prefix => 'regb.'),
        'DR-VNET-ManagementSubnet-NSG', 'map target on right is key');
}

# --- compare_regions with prefixes (two-region-shaped) ---
{
    my $left = [
        nsg('rega.app.control.nsg', 'eastus', rule(name => 'r1', priority => 100, dpr => '443')),
        nsg('rega.app.web.nsg', 'eastus', rule(name => 'r1', priority => 100, dpr => '443')),
        nsg('PRIMARY-VNET-ManagementSubnet-NSG', 'eastus', rule(name => 'm', priority => 100, dpr => '22')),
        nsg('rega.only.left.nsg', 'eastus'),
    ];
    my $right = [
        nsg('regb.app.control.nsg', 'westus', rule(name => 'r1', priority => 100, dpr => '443')),
        nsg('regb.app.web.nsg', 'westus', rule(name => 'r1', priority => 100, dpr => '8443')), # diff
        nsg('DR-VNET-ManagementSubnet-NSG', 'westus', rule(name => 'm', priority => 100, dpr => '22')),
        nsg('regb.only.right.nsg', 'westus'),
        nsg('DR-EXTRA-APP01-nsg', 'westus'),
    ];
    my $map = { 'PRIMARY-VNET-ManagementSubnet-NSG' => 'DR-VNET-ManagementSubnet-NSG' };
    my $reg = Azure::Diff::NSG::compare_regions($left, $right,
        left_prefix  => 'rega.',
        right_prefix => 'regb.',
        name_map     => $map,
    );
    is($reg->{summary}{paired}, 3, 'three pairs with prefix+map');
    is($reg->{summary}{equal_pairs}, 2, 'control+mgmt equal');
    is($reg->{summary}{unequal_pairs}, 1, 'web unequal');
    is_deeply($reg->{only_left_nsgs}, ['rega.only.left.nsg'], 'only left');
    ok(grep({ $_ eq 'regb.only.right.nsg' } @{ $reg->{only_right_nsgs} }), 'only right has regb.only');
    ok(grep({ $_ eq 'DR-EXTRA-APP01-nsg' } @{ $reg->{only_right_nsgs} }), 'extra app only right');
}

# exact name pairing still works
{
    my $reg = Azure::Diff::NSG::compare_regions(
        [ nsg('same', 'a', rule(name => 'r', priority => 1, dpr => '80')) ],
        [ nsg('same', 'b', rule(name => 'r', priority => 1, dpr => '80')) ],
    );
    is($reg->{summary}{paired}, 1, 'exact name pair');
    ok($reg->{comparisons}[0]{equal}, 'exact equal');
}

# empty regions
{
    my $reg = Azure::Diff::NSG::compare_regions([], []);
    is($reg->{summary}{paired}, 0, 'empty regions');
    is_deeply($reg->{only_left_nsgs}, [], 'no only left');
}

# include_default
{
    my $L = nsg('a', 'e');
    my $R = nsg('a', 'w');
    $L->{properties}{securityRules} = [];
    $R->{properties}{securityRules} = [];
    my $without = Azure::Diff::NSG::compare_nsgs($L, $R);
    ok($without->{equal}, 'defaults excluded → empty equal');
    my $with = Azure::Diff::NSG::compare_nsgs($L, $R, include_default => 1);
    ok($with->{equal}, 'identical defaults still equal');
    is($with->{matched}, 1, 'one default matched');
}

# parse_map_args / load errors
{
    my $m = Azure::Diff::NSG::parse_map_args('A=B', 'C=D');
    is_deeply($m, { A => 'B', C => 'D' }, 'parse_map_args');
    eval { Azure::Diff::NSG::parse_map_args('noseconds') };
    like($@, qr/bad --map/, 'parse_map_args rejects bad');
    eval { Azure::Diff::NSG::load_name_map_file('/nonexistent/map.json') };
    like($@, qr/read name map/, 'load_name_map_file missing file');
}

# ASG basename strip
{
    my $r = Azure::Diff::NSG::normalize_rule({
        name => 'x',
        properties => {
            priority => 1, direction => 'Inbound', access => 'Allow', protocol => 'Tcp',
            sourceAddressPrefix => '*', destinationAddressPrefix => '*',
            sourcePortRange => '*', destinationPortRange => '*',
            sourceApplicationSecurityGroups => [
                { id => '/subscriptions/s/resourceGroups/rg/providers/Microsoft.Network/applicationSecurityGroups/asg1' },
            ],
        },
    });
    is_deeply($r->{sourceAsgs}, ['asg1'], 'ASG id basenamed');
}

# rule_key fallback
{
    is(Azure::Diff::NSG::rule_key({ priority => 10, direction => 'Outbound' }), '10|Outbound',
        'rule_key without name');
    is(Azure::Diff::NSG::rule_key(undef), '', 'rule_key undef');
}

done_testing();
