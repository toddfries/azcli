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

sub rule {
    my (%p) = @_;
    return {
        name => $p{name},
        properties => {
            priority  => $p{priority},
            direction => $p{direction} // 'Inbound',
            access    => $p{access} // 'Allow',
            protocol  => $p{protocol} // 'Tcp',
            sourceAddressPrefix      => $p{sap} // '*',
            destinationAddressPrefix => $p{dap} // '*',
            sourcePortRange          => $p{spr} // '*',
            destinationPortRange     => $p{dpr} // '443',
        },
    };
}

sub nsg {
    my ($name, $loc, @rules) = @_;
    return {
        name => $name,
        location => $loc,
        properties => { securityRules => \@rules },
    };
}

# --- LCS basics ---
{
    my $ops = Azure::Diff::NSG::lcs_edit_script([qw(a b c)], [qw(a x c)]);
    my @kinds = map { $_->{op} } @$ops;
    is_deeply(\@kinds, [qw(eq del ins eq)], 'LCS a b c vs a x c');
}

{
    my $ops = Azure::Diff::NSG::lcs_edit_script([qw(a b)], [qw(a b c)]);
    my @kinds = map { $_->{op} } @$ops;
    is_deeply(\@kinds, [qw(eq eq ins)], 'LCS insert at end');
}

{
    my $ops = Azure::Diff::NSG::lcs_edit_script([], [qw(a)]);
    is($ops->[0]{op}, 'ins', 'LCS empty vs one');
}

{
    my $ops = Azure::Diff::NSG::coalesce_chg([
        { op => 'del', li => 0, ri => undef },
        { op => 'ins', li => undef, ri => 0 },
        { op => 'eq', li => 1, ri => 1 },
    ]);
    is($ops->[0]{op}, 'chg', 'coalesce del+ins → chg');
    is($ops->[1]{op}, 'eq', 'eq preserved');
}

# --- same action different priority: name vs name-loose vs order ---
{
    my $L = nsg('nsg-a', 'eastus',
        rule(name => 'https', priority => 100, dpr => '443'),
        rule(name => 'ssh',   priority => 200, dpr => '22', sap => '10.0.0.0/8'),
    );
    my $R = nsg('nsg-a', 'westus',
        rule(name => 'https', priority => 150, dpr => '443'), # renumbered
        rule(name => 'ssh',   priority => 250, dpr => '22', sap => '10.0.0.0/8'),
    );

    my $name = Azure::Diff::NSG::compare_nsgs($L, $R, rule_mode => 'name');
    ok(!$name->{equal}, 'name mode: priority difference → unequal');
    is(scalar @{ $name->{rules_diff} }, 2, 'both rules differ on priority');
    ok($name->{rules_diff}[0]{field_diff}{priority}, 'field_diff shows priority');

    my $loose = Azure::Diff::NSG::compare_nsgs($L, $R, rule_mode => 'name-loose');
    ok($loose->{equal}, 'name-loose: ignore priority → equal');
    is($loose->{matched}, 2, 'name-loose matched 2');

    my $order = Azure::Diff::NSG::compare_nsgs($L, $R, rule_mode => 'order');
    ok($order->{equal}, 'order mode: same sequence of actions → equal');
    is($order->{matched}, 2, 'order matched 2');
    # priority_mismatch noted in script
    ok($order->{script}[0]{priority_mismatch}, 'order notes priority mismatch');
}

# --- same actions different order ---
{
    my $L = nsg('nsg-a', 'c',
        rule(name => 'a', priority => 100, dpr => '443'),
        rule(name => 'b', priority => 200, dpr => '22'),
    );
    my $R = nsg('nsg-a', 'e',
        rule(name => 'b', priority => 100, dpr => '22'),
        rule(name => 'a', priority => 200, dpr => '443'),
    );
    # after sort by priority: L is 443 then 22, R is 22 then 443
    my $order = Azure::Diff::NSG::compare_nsgs($L, $R, rule_mode => 'order');
    ok(!$order->{equal}, 'order mode: swapped priority order → unequal');

    my $sem = Azure::Diff::NSG::compare_nsgs($L, $R, rule_mode => 'semantic');
    ok($sem->{equal}, 'semantic: same bag of actions → equal');
}

# --- insert/delete in sequence ---
{
    my $L = nsg('nsg-a', 'c',
        rule(name => 'https', priority => 100, dpr => '443'),
        rule(name => 'deny',  priority => 4096, access => 'Deny', protocol => '*', dpr => '*'),
    );
    my $R = nsg('nsg-a', 'e',
        rule(name => 'https', priority => 100, dpr => '443'),
        rule(name => 'ssh',   priority => 200, dpr => '22'),
        rule(name => 'deny',  priority => 4096, access => 'Deny', protocol => '*', dpr => '*'),
    );
    my $order = Azure::Diff::NSG::compare_nsgs($L, $R, rule_mode => 'order');
    ok(!$order->{equal}, 'order: extra rule → unequal');
    is(scalar @{ $order->{only_right} }, 1, 'ssh only right');
    is($order->{only_right}[0]{name}, 'ssh', 'inserted ssh');
    like(join("\n", @{ $order->{diff_lines} }), qr/^\+ /m, 'diff has + line');
}

# --- regional IP difference (real-world shaped) ---
{
    my $L = nsg('rega.x', 'eastus',
        rule(name => 'MgmtJump', priority => 601, sap => '10.1.0.10', protocol => '*', dpr => '*'),
    );
    my $R = nsg('regb.x', 'westus',
        rule(name => 'MgmtJump', priority => 601, sap => '10.2.0.10', protocol => '*', dpr => '*'),
    );
    for my $m (qw(name name-loose order semantic)) {
        my $c = Azure::Diff::NSG::compare_nsgs($L, $R, rule_mode => $m);
        ok(!$c->{equal}, "$m detects regional IP difference");
    }
    my $name = Azure::Diff::NSG::compare_nsgs($L, $R, rule_mode => 'name');
    is_deeply(
        $name->{rules_diff}[0]{field_diff}{sourceAddressPrefixes},
        { left => ['10.1.0.10'], right => ['10.2.0.10'] },
        'field_diff pinpoints source prefix'
    );
    my $text = Azure::Diff::NSG::format_text_report($name);
    like($text, qr/sourceAddressPrefixes/, 'text report shows field');
    like($text, qr/10\.1\.0\.10/, 'text shows left IP');
}

# --- mode all matrix ---
{
    my $L = nsg('a', 'c', rule(name => 'r', priority => 100, dpr => '443'));
    my $R = nsg('a', 'e', rule(name => 'r', priority => 200, dpr => '443'));
    my $all = Azure::Diff::NSG::compare_nsgs($L, $R, rule_mode => 'all');
    ok($all->{mode_equal}{'name-loose'}, 'all: name-loose EQ');
    ok($all->{mode_equal}{order}, 'all: order EQ');
    ok($all->{mode_equal}{semantic}, 'all: semantic EQ');
    ok(!$all->{mode_equal}{name}, 'all: name NE');
    ok(!$all->{equal}, 'all: primary equal follows name');
}

# --- format lines ---
{
    my $r = Azure::Diff::NSG::normalize_rule(rule(name => 'https', priority => 100, dpr => '443'));
    like(Azure::Diff::NSG::format_rule_line($r), qr/\[100\] https Inbound Allow Tcp/, 'format line');
}

# --- empty both ---
{
    my $L = nsg('a', 'c');
    my $R = nsg('a', 'e');
    for my $m (qw(name name-loose order semantic)) {
        ok(Azure::Diff::NSG::compare_nsgs($L, $R, rule_mode => $m)->{equal}, "$m empty equal");
    }
}

# --- unknown mode ---
{
    eval { Azure::Diff::NSG::compare_nsgs(nsg('a','c'), nsg('a','e'), rule_mode => 'nope') };
    like($@, qr/unknown rule_mode/, 'bad mode croaks');
}

# --- region by_mode summary ---
{
    my $left = [
        nsg('rega.a', 'eastus', rule(name => 'r', priority => 100, dpr => '443')),
    ];
    my $right = [
        nsg('regb.a', 'westus', rule(name => 'r', priority => 999, dpr => '443')),
    ];
    my $reg = Azure::Diff::NSG::compare_regions($left, $right,
        left_prefix => 'rega.', right_prefix => 'regb.', rule_mode => 'all');
    is($reg->{summary}{by_mode}{name}{unequal_pairs}, 1, 'by_mode name unequal');
    is($reg->{summary}{by_mode}{'name-loose'}{equal_pairs}, 1, 'by_mode name-loose equal');
    is($reg->{summary}{by_mode}{order}{equal_pairs}, 1, 'by_mode order equal');
}

done_testing();
