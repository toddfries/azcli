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

package Azure::Inventory::Updates;
use strict;
use warnings;
use Azure::ResourceGraph;
use Azure::Text;
use Carp qw(croak);
use JSON qw(decode_json);

# Latest Update Manager assessment. One row per pending update.
# This query is fixed. Caller filters are applied after the rows return.
our $QUERY = join(' ',
    'patchassessmentresources',
    "| where type =~ 'microsoft.compute/virtualmachines/patchassessmentresults/softwarepatches'",
    '| project id, name, location, resourceGroup, properties',
);

sub _norm_loc {
    my ($l) = @_;
    $l = lc($l // '');
    $l =~ s/\s+//g;
    return $l;
}

sub _class_list {
    my ($v) = @_;
    my @raw;
    if (ref $v eq 'ARRAY') {
        @raw = @$v;
    } elsif (defined $v && !ref $v && $v ne '') {
        @raw = ($v);
    }
    return grep { defined $_ && !ref $_ && $_ ne '' } @raw;
}

# Portal buckets. Critical wins over Security. Anything else is other.
sub class_bucket {
    my ($classifications) = @_;
    my @c = _class_list($classifications);
    for my $c (@c) {
        return 'critical' if $c =~ /\Acritical\b/i;
    }
    for my $c (@c) {
        return 'security' if $c =~ /\Asecurity\b/i;
    }
    return 'other';
}

# --class filter. Omitted means every bucket. The value is the bucket name.
sub class_filter {
    my ($v) = @_;
    return '' unless defined $v;
    my $c = lc $v;
    $c =~ s/\A\s+|\s+\z//g;
    croak "invalid class '$v'\n" unless $c =~ /\A(critical|security|other)\z/;
    return $c;
}

sub _classification_text {
    my ($v) = @_;
    return join(', ', _class_list($v));
}

sub _yes_no {
    my ($v) = @_;
    return '' unless defined $v;
    return '' if ref($v) && ref($v) !~ /Boolean\z/;
    return '' if !ref($v) && $v eq '';
    return $v ? 'yes' : 'no';
}

sub _text {
    my ($v) = @_;
    return '' unless defined $v && !ref $v;
    return $v;
}

sub _vm_of_patch {
    my ($id) = @_;
    return unless defined $id;
    return unless $id =~ m{/resourceGroups/([^/]+)/providers/Microsoft\.Compute/virtualMachines/([^/]+)/patchAssessmentResults/latest/softwarePatches/}i;
    return ($1, $2);
}

sub _props {
    my ($row) = @_;
    my $props = $row->{properties};
    if (defined $props && !ref $props && $props =~ /\A\{/) {
        my $parsed = eval { decode_json($props) };
        $props = $parsed if ref $parsed eq 'HASH';
    }
    return {} unless ref $props eq 'HASH';
    return $props;
}

sub _kb {
    my ($props) = @_;
    for my $key (qw(kbId Kbid kbid)) {
        my $v = _text($props->{$key});
        return $v if length $v;
    }
    return '';
}

sub _row {
    my ($item) = @_;
    return undef unless ref $item eq 'HASH';
    my ($rg, $vm) = _vm_of_patch($item->{id});
    return undef unless defined $rg && length $vm;
    my $from_row = _text($item->{resourceGroup});
    $rg = $from_row if length $from_row;
    my $props = _props($item);
    my $classes = $props->{classifications};
    return {
        vm             => $vm,
        resourceGroup  => $rg,
        location       => _text($item->{location}),
        class          => class_bucket($classes),
        classification => _classification_text($classes),
        update         => _text($props->{patchName}) || _text($item->{name}),
        kb             => _kb($props),
        version        => _text($props->{version}),
        reboot         => _yes_no($props->{rebootRequired}),
        assessed       => _text($props->{lastModifiedDateTime}),
        published      => _text($props->{publishedDateTime}),
    };
}

sub _keep {
    my ($rows, %opt) = @_;
    my $loc = _norm_loc($opt{location});
    my $rg = lc($opt{rg} // '');
    my $name = lc($opt{name} // '');
    my $class = class_filter($opt{class});
    return [ grep {
        ref $_ eq 'HASH'
            && ($loc eq '' || _norm_loc($_->{location}) eq $loc)
            && ($rg eq '' || lc($_->{resourceGroup} // '') eq $rg)
            && ($name eq '' || lc($_->{vm} // '') eq $name)
            && ($class eq '' || ($_->{class} // '') eq $class)
    } @{ $rows // [] } ];
}

sub _sort_rows {
    my ($rows) = @_;
    my %rank = (critical => 0, security => 1, other => 2);
    return [
        sort {
            _norm_loc($a->{location}) cmp _norm_loc($b->{location})
                || lc($a->{resourceGroup} // '') cmp lc($b->{resourceGroup} // '')
                || lc($a->{vm} // '') cmp lc($b->{vm} // '')
                || ($rank{ $a->{class} // '' } // 9) <=> ($rank{ $b->{class} // '' } // 9)
                || lc($a->{update} // '') cmp lc($b->{update} // '')
                || lc($a->{kb} // '') cmp lc($b->{kb} // '')
        } @{ $rows // [] }
    ];
}

sub updates_report {
    my ($sub, $items, %opt) = @_;
    my @rows;
    for my $item (@{ $items // [] }) {
        my $row = _row($item);
        push @rows, $row if $row;
    }
    @rows = @{ _sort_rows(_keep(\@rows, %opt)) };
    return {
        subscriptionId => $sub // '',
        count          => scalar @rows,
        updates        => \@rows,
    };
}

sub walk_updates {
    my ($token, $sub, %opt) = @_;
    croak "subscription required" unless defined $sub && length $sub;
    my $items = Azure::ResourceGraph::query($token, $sub, $QUERY, api => $opt{api});
    return updates_report($sub, $items, %opt);
}

sub _cell {
    my ($v) = @_;
    return (defined $v && length $v) ? $v : '-';
}

sub format_updates_text {
    my ($report) = @_;
    $report = {} unless ref $report eq 'HASH';
    my @lines = ('updates  ' . ($report->{count} // 0));
    my @rows = map { [
        _cell($_->{vm}),
        _cell($_->{resourceGroup}),
        _cell($_->{location}),
        _cell($_->{class}),
        _cell($_->{update}),
        _cell($_->{kb}),
        _cell($_->{version}),
        _cell($_->{reboot}),
        _cell($_->{assessed}),
    ] } @{ $report->{updates} // [] };
    push @lines, Azure::Text::table_lines(
        header => [qw(VM RG LOCATION CLASS UPDATE KB VERSION REBOOT ASSESSED)],
        rows => \@rows,
    );
    return join("\n", @lines) . "\n";
}

1;
