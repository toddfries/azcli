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

package Azure::Network::NSG;
use strict;
use warnings;
use Azure::Http;
use Azure::Arm;
use Azure::Diff::NSG;
use Azure::Text;
use Carp qw(croak);

our $API = '2023-09-01';

sub list_subscription {
    my ($token, $sub) = @_;
    croak "subscription required" unless $sub;
    my $url = "https://management.azure.com/subscriptions/$sub/providers/Microsoft.Network/networkSecurityGroups?api-version=$API";
    return Azure::Http::get_all_pages($url, $token);
}

sub list_rg {
    my ($token, $sub, $rg) = @_;
    my $url = "https://management.azure.com/subscriptions/$sub/resourceGroups/$rg/providers/Microsoft.Network/networkSecurityGroups?api-version=$API";
    return Azure::Http::get_all_pages($url, $token);
}

sub get {
    my ($token, $sub, $rg, $name) = @_;
    my $url = "https://management.azure.com/subscriptions/$sub/resourceGroups/$rg/providers/Microsoft.Network/networkSecurityGroups/$name?api-version=$API";
    return Azure::Http::get_json($url, $token);
}

sub filter_location {
    my ($nsgs, $location) = @_;
    return $nsgs unless defined $location && length $location;
    my $want = lc $location;
    $want =~ s/\s+//g;
    return [ grep { my $l = lc($_->{location} // ''); $l =~ s/\s+//g; $l eq $want } @$nsgs ];
}

sub create_body {
    my (%o) = @_;
    croak "location required" unless defined $o{location} && length $o{location};
    return { location => $o{location}, properties => { securityRules => [] } };
}

sub put {
    my ($token, $sub, $rg, $name, $body, %opt) = @_;
    croak "subscription required" unless $sub;
    croak "resource group required" unless $rg;
    croak "name required" unless $name;
    my $url = "https://management.azure.com/subscriptions/$sub/resourceGroups/$rg/providers/Microsoft.Network/networkSecurityGroups/$name?api-version=$API";
    my $resp = Azure::Http::put_json($url, $token, $body);
    return Azure::Arm::wait_lro($resp, $token, follow => $url, timeout => $opt{timeout}, interval => $opt{interval});
}

sub remove {
    my ($token, $sub, $rg, $name, %opt) = @_;
    croak "subscription required" unless $sub;
    croak "resource group required" unless $rg;
    croak "name required" unless $name;
    my $url = "https://management.azure.com/subscriptions/$sub/resourceGroups/$rg/providers/Microsoft.Network/networkSecurityGroups/$name?api-version=$API";
    my $resp = Azure::Http::delete_json($url, $token);
    my $body = Azure::Arm::wait_lro($resp, $token, timeout => $opt{timeout}, interval => $opt{interval});
    return $body // { status => 'Succeeded' };
}

sub _rule_url {
    my ($sub, $rg, $nsg, $rule) = @_;
    croak "subscription required" unless $sub;
    croak "resource group required" unless $rg;
    croak "nsg required" unless $nsg;
    my $url = "https://management.azure.com/subscriptions/$sub/resourceGroups/$rg/providers/Microsoft.Network/networkSecurityGroups/$nsg/securityRules";
    $url .= "/$rule" if defined $rule && length $rule;
    return $url . "?api-version=$API";
}

sub rule_body {
    my (%o) = @_;
    for my $k (qw(priority direction access protocol dest_port)) {
        croak "$k required" unless defined $o{$k} && length $o{$k};
    }
    croak "priority must be 100..4096"
        unless $o{priority} =~ /^\d+$/ && $o{priority} >= 100 && $o{priority} <= 4096;
    my $dir = $o{direction};
    croak "direction must be Inbound or Outbound" unless $dir =~ /^(Inbound|Outbound)$/i;
    my $access = $o{access};
    croak "access must be Allow or Deny" unless $access =~ /^(Allow|Deny)$/i;
    my $proto = $o{protocol};
    croak "protocol must be Tcp, Udp, Icmp, or *" unless $proto =~ /^(Tcp|Udp|Icmp|\*)$/i;
    $proto = $proto eq '*' ? '*' : ucfirst(lc $proto);
    my $props = {
        protocol => $proto,
        sourcePortRange => (defined $o{src_port} && length $o{src_port}) ? $o{src_port} : '*',
        destinationPortRange => $o{dest_port},
        sourceAddressPrefix => (defined $o{src_prefix} && length $o{src_prefix}) ? $o{src_prefix} : '*',
        destinationAddressPrefix => (defined $o{dest_prefix} && length $o{dest_prefix}) ? $o{dest_prefix} : '*',
        access => ucfirst(lc $access),
        priority => $o{priority} + 0,
        direction => ucfirst(lc $dir),
    };
    $props->{description} = $o{description} if defined $o{description} && length $o{description};
    return { properties => $props };
}

sub slim_rule {
    my ($rule, $kind) = @_;
    my $p = $rule->{properties} // {};
    return {
        name => $rule->{name} // '',
        kind => $kind,
        priority => $p->{priority},
        direction => $p->{direction} // '',
        access => $p->{access} // '',
        protocol => $p->{protocol} // '',
        sourcePortRange => $p->{sourcePortRange} // '',
        destinationPortRange => $p->{destinationPortRange} // '',
        sourceAddressPrefix => $p->{sourceAddressPrefix} // '',
        destinationAddressPrefix => $p->{destinationAddressPrefix} // '',
        description => $p->{description} // '',
    };
}

our @POLICY_HEADER = qw(
    kind priority name direction access protocol
    src_port dst_port src dst src_asg dst_asg description
);

sub _policy_cell {
    my ($items, $empty) = @_;
    my @v = grep { defined $_ && length $_ } @{ $items // [] };
    return $empty if !@v;
    return join(',', @v);
}

# Custom rules, plus Azure default rules when include_default is set.
# Volatile ARM fields stay off this table.
sub policy_rows {
    my ($nsg, %opt) = @_;
    $nsg = {} unless ref $nsg eq 'HASH';
    my $props = $nsg->{properties} // {};
    my @rules;
    for my $rule (@{ $props->{securityRules} // [] }) {
        my $norm = Azure::Diff::NSG::normalize_rule($rule, keep_desc => 1);
        next unless $norm;
        $norm->{kind} = 'custom';
        push @rules, $norm;
    }
    if ($opt{include_default}) {
        for my $rule (@{ $props->{defaultSecurityRules} // [] }) {
            my $norm = Azure::Diff::NSG::normalize_rule($rule, keep_desc => 1);
            next unless $norm;
            $norm->{kind} = 'default';
            push @rules, $norm;
        }
    }
    my @rows;
    for my $norm (@{ Azure::Diff::NSG::sort_rules_by_priority(\@rules) }) {
        push @rows, [
            $norm->{kind} // '',
            defined $norm->{priority} ? $norm->{priority} : '',
            $norm->{name} // '',
            $norm->{direction} // '',
            $norm->{access} // '',
            $norm->{protocol} // '',
            _policy_cell($norm->{sourcePortRanges}, '*'),
            _policy_cell($norm->{destinationPortRanges}, '*'),
            _policy_cell($norm->{sourceAddressPrefixes}, '*'),
            _policy_cell($norm->{destinationAddressPrefixes}, '*'),
            _policy_cell($norm->{sourceAsgs}, ''),
            _policy_cell($norm->{destAsgs}, ''),
            $norm->{description} // '',
        ];
    }
    return \@rows;
}

sub _git_field {
    my ($v) = @_;
    $v = '' unless defined $v;
    $v =~ s/\\/\\\\/g;
    $v =~ s/\t/\\t/g;
    $v =~ s/\r/\\r/g;
    $v =~ s/\n/\\n/g;
    return $v;
}

sub _csv_field {
    my ($v) = @_;
    $v = '' unless defined $v;
    $v = "$v";
    if ($v =~ /[",\r\n]/) {
        $v =~ s/"/""/g;
        return qq{"$v"};
    }
    return $v;
}

sub _policy_rg {
    my ($nsg, %opt) = @_;
    return $opt{rg} if defined $opt{rg} && length $opt{rg};
    my $id = ref $nsg eq 'HASH' ? ($nsg->{id} // '') : '';
    return $1 if $id =~ m{/resourceGroups/([^/]+)/}i;
    return '';
}

sub format_policy_text {
    my ($nsg, %opt) = @_;
    $nsg = {} unless ref $nsg eq 'HASH';
    my $name = $nsg->{name} // $opt{name} // '';
    my @lines = ("nsg $name");
    push @lines, Azure::Text::table_lines(
        header => [@POLICY_HEADER],
        rows   => policy_rows($nsg, %opt),
    );
    return join("\n", @lines) . "\n";
}

sub format_policy_git {
    my ($nsg, %opt) = @_;
    $nsg = {} unless ref $nsg eq 'HASH';
    my @lines = (
        'name ' . _git_field($nsg->{name} // $opt{name} // ''),
        'rg ' . _git_field(_policy_rg($nsg, %opt)),
        'location ' . _git_field($nsg->{location} // ''),
        join("\t", @POLICY_HEADER),
    );
    my $rows = policy_rows($nsg, %opt);
    if (defined $opt{direction} && length $opt{direction}) {
        my $want = lc $opt{direction};
        $rows = [ grep { lc($_->[3] // '') eq $want } @$rows ];
    }
    for my $row (@$rows) {
        push @lines, join("\t", map { _git_field($_) } @$row);
    }
    return join("\n", @lines) . "\n";
}

sub format_policy_csv {
    my ($nsg, %opt) = @_;
    $nsg = {} unless ref $nsg eq 'HASH';
    my @lines = (join(',', map { _csv_field($_) } @POLICY_HEADER));
    for my $row (@{ policy_rows($nsg, %opt) }) {
        push @lines, join(',', map { _csv_field($_) } @$row);
    }
    return join("\n", @lines) . "\n";
}

# json returns the same ARM object. The other formats are the rule table.
sub render {
    my ($nsg, %opt) = @_;
    my $format = lc($opt{format} // 'json');
    croak "invalid format '$format'\n" unless $format =~ /^(json|text|git|csv)$/;
    return $nsg if $format eq 'json';
    return format_policy_text($nsg, %opt) if $format eq 'text';
    return format_policy_git($nsg, %opt) if $format eq 'git';
    return format_policy_csv($nsg, %opt);
}

sub rules_from {
    my ($nsg) = @_;
    my $p = $nsg->{properties} // {};
    my @out;
    push @out, map { slim_rule($_, 'custom') } @{ $p->{securityRules} // [] };
    push @out, map { slim_rule($_, 'default') } @{ $p->{defaultSecurityRules} // [] };
    return \@out;
}

sub list_rules {
    my ($token, $sub, $rg, $nsg) = @_;
    return Azure::Http::get_all_pages(_rule_url($sub, $rg, $nsg), $token);
}

sub put_rule {
    my ($token, $sub, $rg, $nsg, $rule, $body, %opt) = @_;
    croak "rule name required" unless defined $rule && length $rule;
    my $url = _rule_url($sub, $rg, $nsg, $rule);
    my $resp = Azure::Http::put_json($url, $token, $body);
    return Azure::Arm::wait_lro($resp, $token, follow => $url, timeout => $opt{timeout}, interval => $opt{interval});
}

sub remove_rule {
    my ($token, $sub, $rg, $nsg, $rule, %opt) = @_;
    croak "rule name required" unless defined $rule && length $rule;
    my $resp = Azure::Http::delete_json(_rule_url($sub, $rg, $nsg, $rule), $token);
    my $body = Azure::Arm::wait_lro($resp, $token, timeout => $opt{timeout}, interval => $opt{interval});
    return $body // { status => 'Succeeded' };
}

1;
