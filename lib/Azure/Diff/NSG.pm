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

package Azure::Diff::NSG;
use strict;
use warnings;
use JSON qw(to_json decode_json);
use Carp qw(croak);
use Azure::Text;

our @RULE_MODES = qw(name name-loose order semantic);

# ---------------------------------------------------------------------------
# Normalize / fingerprints
# ---------------------------------------------------------------------------

sub normalize_rule {
    my ($rule, %opt) = @_;
    return undef unless $rule && ref $rule eq 'HASH';
    my $p = $rule->{properties} // {};

    my $norm = {
        name      => $rule->{name},
        priority  => $p->{priority},
        direction => $p->{direction},
        access    => $p->{access},
        protocol  => _canon_proto($p->{protocol}),
        sourceAddressPrefixes      => _prefixes($p, 'source'),
        destinationAddressPrefixes => _prefixes($p, 'destination'),
        sourcePortRanges           => _ports($p, 'source'),
        destinationPortRanges      => _ports($p, 'destination'),
        sourceAsgs => _asg_ids($p->{sourceApplicationSecurityGroups}),
        destAsgs   => _asg_ids($p->{destinationApplicationSecurityGroups}),
    };
    $norm->{description} = $p->{description} // '' if $opt{keep_desc};
    return $norm;
}

sub _canon_proto {
    my ($p) = @_;
    $p //= '*';
    return uc($p) eq 'ASTERISK' ? '*' : $p;
}

sub _prefixes {
    my ($p, $side) = @_;
    my $multi = $p->{"${side}AddressPrefixes"};
    my $single = $p->{"${side}AddressPrefix"};
    my @list;
    if (ref $multi eq 'ARRAY' && @$multi) {
        @list = @$multi;
    } elsif (defined $single && length $single) {
        @list = ($single);
    }
    @list = sort @list;
    return \@list;
}

sub _ports {
    my ($p, $side) = @_;
    my $multi = $p->{"${side}PortRanges"};
    my $single = $p->{"${side}PortRange"};
    my @list;
    if (ref $multi eq 'ARRAY' && @$multi) {
        @list = @$multi;
    } elsif (defined $single && length $single) {
        @list = ($single);
    }
    @list = sort @list;
    return \@list;
}

sub _asg_ids {
    my ($arr) = @_;
    return [] unless ref $arr eq 'ARRAY';
    my @ids = map {
        my $id = ref($_) eq 'HASH' ? ($_->{id} // '') : "$_";
        $id =~ s{.*/}{};
        $id
    } @$arr;
    return [ sort @ids ];
}

sub rules_from_nsg {
    my ($nsg, %opt) = @_;
    return [] unless $nsg && ref $nsg eq 'HASH';
    my $props = $nsg->{properties} // {};
    my @rules = @{ $props->{securityRules} // [] };
    push @rules, @{ $props->{defaultSecurityRules} // [] } if $opt{include_default};
    my @norm = map { normalize_rule($_, %opt) } @rules;
    @norm = grep { defined } @norm;
    return \@norm;
}

sub rule_key {
    my ($r) = @_;
    return '' unless $r && ref $r eq 'HASH';
    return $r->{name} if defined $r->{name} && length $r->{name};
    return join('|', $r->{priority} // '', $r->{direction} // '');
}

sub _canon_json {
    my ($href) = @_;
    return to_json($href, { canonical => 1, utf8 => 1 });
}

# Full body without name (includes priority).
sub rule_fingerprint {
    my ($r) = @_;
    return '' unless $r && ref $r eq 'HASH';
    my %copy = %$r;
    delete $copy{name};
    return _canon_json(\%copy);
}

# Action only: no name, no priority — "does the same thing".
sub semantic_fingerprint {
    my ($r) = @_;
    return '' unless $r && ref $r eq 'HASH';
    my %copy = %$r;
    delete $copy{name};
    delete $copy{priority};
    return _canon_json(\%copy);
}

# name-loose: identity by name, body without priority.
sub rule_fingerprint_loose {
    my ($r) = @_;
    return semantic_fingerprint($r);
}

sub sort_rules_by_priority {
    my ($rules) = @_;
    return [
        sort {
            (($a->{priority} // 0) <=> ($b->{priority} // 0))
              || (($a->{name} // '') cmp ($b->{name} // ''))
        } @{ $rules // [] }
    ];
}

# Human one-liner for diffs.
sub format_rule_line {
    my ($r, %opt) = @_;
    return '(undef)' unless $r && ref $r eq 'HASH';
    my $prio = defined $r->{priority} ? $r->{priority} : '?';
    my $name = $r->{name} // '?';
    my $dir  = $r->{direction} // '?';
    my $acc  = $r->{access} // '?';
    my $proto = $r->{protocol} // '?';
    my $sap = join(',', @{ $r->{sourceAddressPrefixes} // [] }) || '-';
    my $spr = join(',', @{ $r->{sourcePortRanges} // [] }) || '-';
    my $dap = join(',', @{ $r->{destinationAddressPrefixes} // [] }) || '-';
    my $dpr = join(',', @{ $r->{destinationPortRanges} // [] }) || '-';
    my $sasg = @{ $r->{sourceAsgs} // [] } ? ' sasg=' . join(',', @{ $r->{sourceAsgs} }) : '';
    my $dasg = @{ $r->{destAsgs} // [] } ? ' dasg=' . join(',', @{ $r->{destAsgs} }) : '';
    my $show_prio = $opt{show_priority} // 1;
    my $head = $show_prio ? sprintf('[%s] %s', $prio, $name) : $name;
    return sprintf('%s %s %s %s src=%s:%s dst=%s:%s%s%s',
        $head, $dir, $acc, $proto, $sap, $spr, $dap, $dpr, $sasg, $dasg);
}

# Which normalized fields differ (for name-based pairs).
sub field_diff {
    my ($l, $r) = @_;
    return {} unless $l && $r;
    my @fields = qw(
        priority direction access protocol
        sourceAddressPrefixes destinationAddressPrefixes
        sourcePortRanges destinationPortRanges
        sourceAsgs destAsgs description
    );
    my %d;
    for my $f (@fields) {
        next unless exists $l->{$f} || exists $r->{$f};
        my $jl = _canon_json(_box($l->{$f}));
        my $jr = _canon_json(_box($r->{$f}));
        next if $jl eq $jr;
        $d{$f} = { left => $l->{$f}, right => $r->{$f} };
    }
    return \%d;
}

sub _box {
    my ($v) = @_;
    return $v if ref $v;
    return { _ => $v };
}

# ---------------------------------------------------------------------------
# LCS edit script on two arrays of comparable keys
# Returns list of { op => 'eq'|'del'|'ins'|'chg', li => i|undef, ri => j|undef }
# chg is not produced by pure LCS; we post-process optional zip of del+ins — skip for pure LCS
# ---------------------------------------------------------------------------

sub lcs_edit_script {
    my ($a, $b) = @_;
    $a = [] unless ref $a eq 'ARRAY';
    $b = [] unless ref $b eq 'ARRAY';
    my $n = scalar @$a;
    my $m = scalar @$b;

    # DP table of lengths
    my @dp;
    for my $i (0 .. $n) {
        $dp[$i] = [ (0) x ($m + 1) ];
    }
    for my $i (1 .. $n) {
        for my $j (1 .. $m) {
            if ($a->[$i - 1] eq $b->[$j - 1]) {
                $dp[$i][$j] = $dp[$i - 1][$j - 1] + 1;
            } else {
                my $up = $dp[$i - 1][$j];
                my $le = $dp[$i][$j - 1];
                $dp[$i][$j] = $up >= $le ? $up : $le;
            }
        }
    }

    my @ops;
    my ($i, $j) = ($n, $m);
    while ($i > 0 || $j > 0) {
        if ($i > 0 && $j > 0 && $a->[$i - 1] eq $b->[$j - 1]) {
            unshift @ops, { op => 'eq', li => $i - 1, ri => $j - 1 };
            $i--; $j--;
        } elsif ($j > 0 && ($i == 0 || $dp[$i][$j - 1] >= $dp[$i - 1][$j])) {
            unshift @ops, { op => 'ins', li => undef, ri => $j - 1 };
            $j--;
        } elsif ($i > 0) {
            unshift @ops, { op => 'del', li => $i - 1, ri => undef };
            $i--;
        }
    }
    return \@ops;
}

# Coalesce adjacent del+ins into chg when useful for display (same position intent).
# Pure sequential: after LCS, leave del/ins; optional pass merges del then ins runs pairwise.
sub coalesce_chg {
    my ($ops) = @_;
    my @out;
    my $i = 0;
    while ($i < @$ops) {
        if ($i + 1 < @$ops
            && $ops->[$i]{op} eq 'del'
            && $ops->[$i + 1]{op} eq 'ins') {
            push @out, {
                op => 'chg',
                li => $ops->[$i]{li},
                ri => $ops->[$i + 1]{ri},
            };
            $i += 2;
        } else {
            push @out, $ops->[$i];
            $i++;
        }
    }
    return \@out;
}

# ---------------------------------------------------------------------------
# Per-mode rule compares
# ---------------------------------------------------------------------------

sub compare_rules_name {
    my ($L, $R, %opt) = @_;
    my $loose = $opt{loose} ? 1 : 0;
    my %l_by = map { rule_key($_) => $_ } @$L;
    my %r_by = map { rule_key($_) => $_ } @$R;

    my @only_left_keys  = sort grep { !exists $r_by{$_} } keys %l_by;
    my @only_right_keys = sort grep { !exists $l_by{$_} } keys %r_by;
    my @only_left  = map { $l_by{$_} } @only_left_keys;
    my @only_right = map { $r_by{$_} } @only_right_keys;

    my @diff;
    my $matched = 0;
    my $fp = $loose ? \&rule_fingerprint_loose : \&rule_fingerprint;
    for my $k (sort keys %l_by) {
        next unless exists $r_by{$k};
        if ($fp->($l_by{$k}) eq $fp->($r_by{$k})) {
            $matched++;
        } else {
            push @diff, {
                name       => $k,
                left       => $l_by{$k},
                right      => $r_by{$k},
                field_diff => field_diff($l_by{$k}, $r_by{$k}),
            };
        }
    }

    my @diff_lines = _name_diff_lines(\@only_left, \@only_right, \@diff, $loose);
    return {
        mode       => $loose ? 'name-loose' : 'name',
        only_left  => \@only_left,
        only_right => \@only_right,
        rules_diff => \@diff,
        matched    => $matched,
        equal      => !@only_left && !@only_right && !@diff,
        diff_lines => \@diff_lines,
    };
}

sub _name_diff_lines {
    my ($only_l, $only_r, $diff, $loose) = @_;
    my @lines;
    for my $r (@$only_l) {
        push @lines, '- ' . format_rule_line($r);
    }
    for my $r (@$only_r) {
        push @lines, '+ ' . format_rule_line($r);
    }
    for my $d (@$diff) {
        my $fd = $d->{field_diff} // {};
        my $fields = join(',', sort keys %$fd) || '?';
        push @lines, sprintf('~ %s  (fields: %s)', $d->{name}, $fields);
        push @lines, '- ' . format_rule_line($d->{left});
        push @lines, '+ ' . format_rule_line($d->{right});
        # field-level detail
        for my $f (sort keys %$fd) {
            my $lv = _fmt_val($fd->{$f}{left});
            my $rv = _fmt_val($fd->{$f}{right});
            push @lines, sprintf('  @@ %s: %s => %s', $f, $lv, $rv);
        }
    }
    return @lines;
}

sub _fmt_val {
    my ($v) = @_;
    return 'null' unless defined $v;
    return join(',', @$v) if ref $v eq 'ARRAY';
    return "$v";
}

sub compare_rules_order {
    my ($L, $R, %opt) = @_;
    my $ls = sort_rules_by_priority($L);
    my $rs = sort_rules_by_priority($R);
    my @lk = map { semantic_fingerprint($_) } @$ls;
    my @rk = map { semantic_fingerprint($_) } @$rs;

    my $ops = lcs_edit_script(\@lk, \@rk);
    $ops = coalesce_chg($ops) if $opt{coalesce_chg} // 1;

    my @diff_lines;
    my @script;
    my $matched = 0;
    my @only_left;
    my @only_right;
    my @rules_diff; # semantic changes (chg) or eq with name-only mismatch

    for my $op (@$ops) {
        my $lr = defined $op->{li} ? $ls->[$op->{li}] : undef;
        my $rr = defined $op->{ri} ? $rs->[$op->{ri}] : undef;
        if ($op->{op} eq 'eq') {
            $matched++;
            my $name_mismatch = (($lr->{name} // '') ne ($rr->{name} // ''));
            my $prio_mismatch = (($lr->{priority} // '') ne ($rr->{priority} // ''));
            push @script, {
                op => 'eq',
                left  => $lr,
                right => $rr,
                name_mismatch     => $name_mismatch ? 1 : 0,
                priority_mismatch => $prio_mismatch ? 1 : 0,
            };
            if ($name_mismatch || $prio_mismatch) {
                my $note = join(',', grep { $_ } (
                    $name_mismatch ? 'name' : (),
                    $prio_mismatch ? 'priority' : (),
                ));
                push @diff_lines, '  ' . format_rule_line($lr);
                push @diff_lines, sprintf('  = %s  (same action; differs: %s)',
                    format_rule_line($rr), $note);
            } else {
                push @diff_lines, '  ' . format_rule_line($lr);
            }
        } elsif ($op->{op} eq 'del') {
            push @only_left, $lr;
            push @script, { op => 'del', left => $lr };
            push @diff_lines, '- ' . format_rule_line($lr);
        } elsif ($op->{op} eq 'ins') {
            push @only_right, $rr;
            push @script, { op => 'ins', right => $rr };
            push @diff_lines, '+ ' . format_rule_line($rr);
        } elsif ($op->{op} eq 'chg') {
            push @rules_diff, {
                left  => $lr,
                right => $rr,
                field_diff => field_diff($lr, $rr),
            };
            push @script, { op => 'chg', left => $lr, right => $rr, field_diff => field_diff($lr, $rr) };
            push @diff_lines, '- ' . format_rule_line($lr);
            push @diff_lines, '+ ' . format_rule_line($rr);
            my $fd = field_diff($lr, $rr);
            for my $f (sort keys %$fd) {
                push @diff_lines, sprintf('  @@ %s: %s => %s', $f, _fmt_val($fd->{$f}{left}), _fmt_val($fd->{$f}{right}));
            }
        }
    }

    # equal if every op is eq (priority/name notes don't break equality of action+order)
    my $equal = !@only_left && !@only_right && !@rules_diff;
    return {
        mode       => 'order',
        only_left  => \@only_left,
        only_right => \@only_right,
        rules_diff => \@rules_diff,
        matched    => $matched,
        equal      => $equal,
        script     => \@script,
        diff_lines => \@diff_lines,
        left_count  => scalar @$ls,
        right_count => scalar @$rs,
    };
}

sub compare_rules_semantic {
    my ($L, $R, %opt) = @_;
    # Multiset match by semantic fingerprint (order-agnostic, name-agnostic).
    my %l_bags; # fp => [ rules ]
    my %r_bags;
    for my $r (@$L) {
        push @{ $l_bags{ semantic_fingerprint($r) } }, $r;
    }
    for my $r (@$R) {
        push @{ $r_bags{ semantic_fingerprint($r) } }, $r;
    }

    my $matched = 0;
    my @only_left;
    my @only_right;
    my @diff_lines;

    for my $fp (sort keys %l_bags) {
        my @lb = @{ $l_bags{$fp} };
        my @rb = @{ $r_bags{$fp} // [] };
        my $pair = @lb < @rb ? scalar @lb : scalar @rb;
        $matched += $pair;
        push @only_left,  @lb[ $pair .. $#lb ] if $pair <= $#lb;
        push @only_right, @rb[ $pair .. $#rb ] if $pair <= $#rb;
        delete $r_bags{$fp};
    }
    for my $fp (sort keys %r_bags) {
        push @only_right, @{ $r_bags{$fp} };
    }

    for my $r (@only_left) {
        push @diff_lines, '- ' . format_rule_line($r);
    }
    for my $r (@only_right) {
        push @diff_lines, '+ ' . format_rule_line($r);
    }

    return {
        mode       => 'semantic',
        only_left  => \@only_left,
        only_right => \@only_right,
        rules_diff => [],
        matched    => $matched,
        equal      => !@only_left && !@only_right,
        diff_lines => \@diff_lines,
    };
}

# ---------------------------------------------------------------------------
# NSG-level compare
# ---------------------------------------------------------------------------

sub compare_nsgs {
    my ($left_nsg, $right_nsg, %opt) = @_;
    croak "left nsg required"  unless $left_nsg  && ref $left_nsg  eq 'HASH';
    croak "right nsg required" unless $right_nsg && ref $right_nsg eq 'HASH';

    my $mode = $opt{rule_mode} // 'name';
    my $L = rules_from_nsg($left_nsg, %opt);
    my $R = rules_from_nsg($right_nsg, %opt);

    my $base = {
        left_name      => $left_nsg->{name},
        right_name     => $right_nsg->{name},
        left_location  => $left_nsg->{location},
        right_location => $right_nsg->{location},
        pair_key       => $opt{pair_key},
    };

    if ($mode eq 'all') {
        my %modes;
        for my $m (@RULE_MODES) {
            $modes{$m} = _run_mode($m, $L, $R, %opt);
        }
        my %eq = map { $_ => $modes{$_}{equal} ? 1 : 0 } @RULE_MODES;
        return {
            %$base,
            rule_mode => 'all',
            modes     => \%modes,
            equal     => $modes{name}{equal}, # backward-compat primary
            mode_equal => \%eq,
            # surface name mode fields at top for older consumers
            only_left  => $modes{name}{only_left},
            only_right => $modes{name}{only_right},
            rules_diff => $modes{name}{rules_diff},
            matched    => $modes{name}{matched},
            diff_lines => [
                map {
                    my $m = $_;
                    ("--- mode: $m ---", @{ $modes{$m}{diff_lines} // [] }, '')
                } @RULE_MODES
            ],
        };
    }

    my $res = _run_mode($mode, $L, $R, %opt);
    return { %$base, rule_mode => $mode, %$res };
}

sub _run_mode {
    my ($mode, $L, $R, %opt) = @_;
    if ($mode eq 'name') {
        return compare_rules_name($L, $R, %opt, loose => 0);
    }
    if ($mode eq 'name-loose') {
        return compare_rules_name($L, $R, %opt, loose => 1);
    }
    if ($mode eq 'order') {
        return compare_rules_order($L, $R, %opt);
    }
    if ($mode eq 'semantic') {
        return compare_rules_semantic($L, $R, %opt);
    }
    croak "unknown rule_mode: $mode (want: name|name-loose|order|semantic|all)";
}

# Build a pairing key for an NSG name.
sub pair_key_for {
    my ($name, %opt) = @_;
    $name //= '';
    my $side = $opt{side} // 'left';
    my $map  = $opt{name_map};

    if ($map && ref $map eq 'HASH' && %$map) {
        if ($side eq 'left' && exists $map->{$name}) {
            return $map->{$name};
        }
        if ($side eq 'right') {
            my %inv = reverse %$map;
            return $name if exists $inv{$name} || grep { $_ eq $name } values %$map;
        }
    }

    my $prefix = $side eq 'right' ? ($opt{right_prefix} // '') : ($opt{left_prefix} // '');
    if (length $prefix && index($name, $prefix) == 0) {
        return substr($name, length($prefix));
    }
    return $name;
}

sub index_by_pair_key {
    my ($list, %opt) = @_;
    my %by;
    my @dups;
    for my $nsg (@{ $list // [] }) {
        next unless $nsg && ref $nsg eq 'HASH';
        my $key = pair_key_for($nsg->{name}, %opt);
        if (exists $by{$key}) {
            push @dups, { key => $key, names => [ $by{$key}{name}, $nsg->{name} ] };
        }
        $by{$key} = $nsg;
    }
    return (\%by, \@dups);
}

sub compare_regions {
    my ($left_list, $right_list, %opt) = @_;
    $left_list  = [] unless ref $left_list  eq 'ARRAY';
    $right_list = [] unless ref $right_list eq 'ARRAY';

    my ($l_idx, $l_dups) = index_by_pair_key($left_list,  %opt, side => 'left');
    my ($r_idx, $r_dups) = index_by_pair_key($right_list, %opt, side => 'right');

    my @only_left_keys  = sort grep { !exists $r_idx->{$_} } keys %$l_idx;
    my @only_right_keys = sort grep { !exists $l_idx->{$_} } keys %$r_idx;

    my @only_left  = map { $l_idx->{$_}{name} } @only_left_keys;
    my @only_right = map { $r_idx->{$_}{name} } @only_right_keys;

    my @pairs;
    for my $key (sort keys %$l_idx) {
        next unless exists $r_idx->{$key};
        push @pairs, compare_nsgs(
            $l_idx->{$key},
            $r_idx->{$key},
            %opt,
            pair_key => $key,
        );
    }

    my $rule_mode = $opt{rule_mode} // 'name';
    my %summary = (
        left_count    => scalar keys %$l_idx,
        right_count   => scalar keys %$r_idx,
        paired        => scalar @pairs,
        equal_pairs   => scalar(grep { $_->{equal} } @pairs),
        unequal_pairs => scalar(grep { !$_->{equal} } @pairs),
        rule_mode     => $rule_mode,
    );

    if ($rule_mode eq 'all') {
        my %by_mode;
        for my $m (@RULE_MODES) {
            my $eq = scalar grep { $_->{mode_equal}{$m} } @pairs;
            $by_mode{$m} = {
                equal_pairs   => $eq,
                unequal_pairs => (scalar @pairs) - $eq,
            };
        }
        $summary{by_mode} = \%by_mode;
    }

    return {
        only_left_nsgs  => \@only_left,
        only_right_nsgs => \@only_right,
        comparisons     => \@pairs,
        pair_duplicates => {
            left  => $l_dups,
            right => $r_dups,
        },
        pairing => {
            left_prefix  => $opt{left_prefix},
            right_prefix => $opt{right_prefix},
            name_map     => $opt{name_map},
            rule_mode    => $rule_mode,
        },
        summary => \%summary,
    };
}

# Render text unified-ish report for region compare or single pair.
sub format_text_report {
    my ($result, %opt) = @_;
    my @out;
    if ($result->{comparisons}) {
        push @out, 'NSG region compare';
        push @out, Azure::Text::table_lines(
            rows => [
                [ 'rule_mode',  $result->{summary}{rule_mode} // '?' ],
                [ 'sub',        $result->{subscriptionId} // '?' ],
                [ 'left',       $result->{left_location} // '?' ],
                [ 'right',      $result->{right_location} // '?' ],
                [ 'paired',     $result->{summary}{paired} // 0 ],
                [ 'equal',      $result->{summary}{equal_pairs} // 0 ],
                [ 'unequal',    $result->{summary}{unequal_pairs} // 0 ],
                [ 'only_left',  scalar @{ $result->{only_left_nsgs} // [] } ],
                [ 'only_right', scalar @{ $result->{only_right_nsgs} // [] } ],
            ],
            underline => 0,
        );
        if ($result->{summary}{by_mode}) {
            push @out, '';
            push @out, 'by_mode';
            push @out, Azure::Text::table_lines(
                header => [qw(MODE EQUAL UNEQUAL)],
                rows => [
                    map {
                        my $bm = $result->{summary}{by_mode}{$_} // {};
                        [ $_, $bm->{equal_pairs} // 0, $bm->{unequal_pairs} // 0 ]
                    } @RULE_MODES
                ],
                align => [ 'l', 'r', 'r' ],
            );
        }
        if (@{ $result->{only_left_nsgs} // [] }) {
            push @out, 'only left NSGs: ' . join(', ', @{ $result->{only_left_nsgs} });
        }
        if (@{ $result->{only_right_nsgs} // [] }) {
            push @out, 'only right NSGs: ' . join(', ', @{ $result->{only_right_nsgs} });
        }
        # Pair summary table (aligned)
        my @prows;
        for my $c (@{ $result->{comparisons} }) {
            push @prows, [
                $c->{pair_key} // $c->{left_name} // '?',
                $c->{equal} ? 'EQUAL' : 'DIFF',
                $c->{left_name} // '',
                $c->{right_name} // '',
                $c->{rule_mode} // $c->{mode} // '?',
                $c->{matched} // '',
            ];
        }
        if (@prows) {
            push @out, '';
            push @out, 'pairs';
            push @out, Azure::Text::table_lines(
                header => [qw(PAIR STATUS LEFT RIGHT MODE MATCHED)],
                rows   => \@prows,
                align  => [ 'l', 'l', 'l', 'l', 'l', 'r' ],
            );
        }
        push @out, '';
        for my $c (@{ $result->{comparisons} }) {
            push @out, _format_pair_text($c, %opt);
            push @out, '';
        }
    } else {
        push @out, _format_pair_text($result, %opt);
    }
    return join("\n", @out) . "\n";
}

sub _format_pair_text {
    my ($c, %opt) = @_;
    my @out;
    my $eq = $c->{equal} ? 'EQUAL' : 'DIFF';
    if ($c->{rule_mode} && $c->{rule_mode} eq 'all') {
        my @mode_bits = map {
            [ $_, $c->{mode_equal}{$_} ? 'EQ' : 'NE' ]
        } @RULE_MODES;
        push @out, sprintf('=== %s  [%s]', $c->{pair_key} // $c->{left_name}, $eq);
        push @out, Azure::Text::table_lines(
            header => [qw(MODE RESULT)],
            rows   => \@mode_bits,
            indent => '  ',
        );
        push @out, Azure::Text::table_lines(
            rows => [
                [ '---', $c->{left_name} // '',  '@', $c->{left_location} // '' ],
                [ '+++', $c->{right_name} // '', '@', $c->{right_location} // '' ],
            ],
            underline => 0,
        );
        for my $m (@RULE_MODES) {
            my $mc = $c->{modes}{$m} // {};
            next if $mc->{equal} && !($opt{show_equal} // 0);
            push @out, sprintf('--- mode: %s (%s) matched=%s ---',
                $m, $mc->{equal} ? 'EQUAL' : 'DIFF', $mc->{matched} // 0);
            push @out, @{ $mc->{diff_lines} // [] };
        }
    } else {
        push @out, Azure::Text::table_lines(
            rows => [
                [ 'pair',    $c->{pair_key} // $c->{left_name} // '?' ],
                [ 'status',  $eq ],
                [ 'mode',    $c->{rule_mode} // $c->{mode} // '?' ],
                [ 'matched', $c->{matched} // 0 ],
                [ 'left',    sprintf('%s @ %s', $c->{left_name} // '', $c->{left_location} // '') ],
                [ 'right',   sprintf('%s @ %s', $c->{right_name} // '', $c->{right_location} // '') ],
            ],
            underline => 0,
        );
        if ($c->{equal} && !($opt{show_equal} // 0)) {
            push @out, '  (no differences)';
        } else {
            push @out, @{ $c->{diff_lines} // [] };
        }
    }
    return join("\n", @out);
}

sub load_name_map_file {
    my ($path) = @_;
    return {} unless defined $path && length $path;
    open my $fh, '<', $path or croak "read name map $path: $!";
    local $/;
    my $raw = <$fh>;
    close $fh;
    my $data = decode_json($raw);
    croak "name map must be JSON object { left_name: right_name }"
        unless ref $data eq 'HASH';
    return $data;
}

sub parse_map_args {
    my (@pairs) = @_;
    my %map;
    for my $p (@pairs) {
        my ($l, $r) = split /=/, $p, 2;
        croak "bad --map '$p' (want left=right)" unless defined $l && defined $r && length $l && length $r;
        $map{$l} = $r;
    }
    return \%map;
}

1;
