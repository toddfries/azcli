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

package Azure::Monitor::Activity;
use strict;
use warnings;
use Azure::Http;
use Azure::Text;
use Carp qw(croak);
use Time::Piece;
use URI;

our $API = '2015-04-01';

# Azure Activity Log retains ~90 days; refuse larger windows.
our $MAX_RANGE_SECS = 90 * 24 * 3600;

# ---------------------------------------------------------------------------
# Time helpers
# ---------------------------------------------------------------------------

sub now_utc {
    return gmtime();
}

sub format_iso8601 {
    my ($tp) = @_;
    croak "Time::Piece required" unless ref $tp && $tp->isa('Time::Piece');
    # Azure accepts ...Z
    return $tp->strftime('%Y-%m-%dT%H:%M:%SZ');
}

sub parse_iso8601 {
    my ($s) = @_;
    croak "timestamp required" unless defined $s && length $s;
    $s =~ s/^\s+|\s+$//g;
    # accept trailing Z or offset-less UTC
    if ($s =~ /^(\d{4}-\d{2}-\d{2})[T ](\d{2}:\d{2}:\d{2})(?:\.\d+)?Z?$/i) {
        my $tp = Time::Piece->strptime("$1T$2", '%Y-%m-%dT%H:%M:%S');
        return $tp;
    }
    if ($s =~ /^(\d{4}-\d{2}-\d{2})$/) {
        return Time::Piece->strptime("$1T00:00:00", '%Y-%m-%dT%H:%M:%S');
    }
    croak "invalid timestamp '$s' (want ISO8601 like 2026-07-18T00:00:00Z or 2026-07-18)";
}

# Parse offset: 90d | 7d | 24h | 1h | 30m | 3600s
sub parse_offset {
    my ($off) = @_;
    croak "offset required" unless defined $off && length $off;
    $off =~ s/^\s+|\s+$//g;
    if ($off =~ /^(\d+)\s*([dhms])$/i) {
        my ($n, $u) = ($1, lc $2);
        my $mult = $u eq 'd' ? 86400
                 : $u eq 'h' ? 3600
                 : $u eq 'm' ? 60
                 :             1;
        my $secs = $n * $mult;
        croak "offset must be > 0" if $secs <= 0;
        croak "offset too large (max 90d)" if $secs > $MAX_RANGE_SECS;
        return $secs;
    }
    croak "invalid --offset '$off' (want e.g. 1d, 24h, 30m, 3600s; max 90d)";
}

# Resolve since/until from CLI-style options.
# Returns ($since_iso, $until_iso, $meta_href).
sub resolve_time_range {
    my (%opt) = @_;
    my $now = $opt{now} // now_utc();
    $now = parse_iso8601($now) unless ref $now;

    my $since = $opt{since};
    my $until = $opt{until};
    my $offset = $opt{offset};

    my $until_tp;
    my $since_tp;

    if (defined $until && length $until) {
        $until_tp = parse_iso8601($until);
    } else {
        $until_tp = $now;
    }

    if (defined $since && length $since) {
        $since_tp = parse_iso8601($since);
    } elsif (defined $offset && length $offset) {
        my $secs = parse_offset($offset);
        $since_tp = gmtime($until_tp->epoch - $secs);
    } else {
        # default: last 1 day
        $since_tp = gmtime($until_tp->epoch - parse_offset('1d'));
        $offset = '1d';
    }

    if ($since_tp->epoch > $until_tp->epoch) {
        croak "since must be before until (since="
            . format_iso8601($since_tp) . " until=" . format_iso8601($until_tp) . ")";
    }
    my $span = $until_tp->epoch - $since_tp->epoch;
    if ($span > $MAX_RANGE_SECS) {
        croak "time range exceeds 90 days (Activity Log retention limit)";
    }

    return (
        format_iso8601($since_tp),
        format_iso8601($until_tp),
        {
            since  => format_iso8601($since_tp),
            until  => format_iso8601($until_tp),
            offset => $offset,
            seconds => $span,
        },
    );
}

# ---------------------------------------------------------------------------
# OData $filter
# ---------------------------------------------------------------------------

sub _odata_str {
    my ($s) = @_;
    $s //= '';
    # single-quote escape for OData string literals
    $s =~ s/'/''/g;
    return "'$s'";
}

# Build $filter string. resource_type is NOT server-side (client filter).
sub build_filter {
    my (%opt) = @_;
    my $since = $opt{since} // croak "since required for filter";
    my $until = $opt{until} // croak "until required for filter";

    my @parts = (
        "eventTimestamp ge " . _odata_str($since),
        "eventTimestamp le " . _odata_str($until),
    );

    if (defined $opt{resource_group} && length $opt{resource_group}) {
        push @parts, "resourceGroupName eq " . _odata_str($opt{resource_group});
    }
    if (defined $opt{resource_uri} && length $opt{resource_uri}) {
        # API uses resourceUri
        push @parts, "resourceUri eq " . _odata_str($opt{resource_uri});
    }
    if (defined $opt{resource_id} && length $opt{resource_id}) {
        push @parts, "resourceUri eq " . _odata_str($opt{resource_id});
    }
    if (defined $opt{caller} && length $opt{caller}) {
        push @parts, "caller eq " . _odata_str($opt{caller});
    }
    # resourceProvider is provider only, e.g. Microsoft.Compute
    if (defined $opt{resource_provider} && length $opt{resource_provider}) {
        push @parts, "resourceProvider eq " . _odata_str($opt{resource_provider});
    }
    if (defined $opt{correlation_id} && length $opt{correlation_id}) {
        push @parts, "correlationId eq " . _odata_str($opt{correlation_id});
    }

    return join(' and ', @parts);
}

sub list_url {
    my ($sub, $filter) = @_;
    croak "subscription required" unless $sub;
    croak "filter required" unless defined $filter && length $filter;
    my $base = "https://management.azure.com/subscriptions/$sub/providers/Microsoft.Insights/eventtypes/management/values";
    my $u = URI->new($base);
    $u->query_form(
        'api-version' => $API,
        '$filter'     => $filter,
    );
    return "$u";
}

sub list {
    my ($token, $sub, %opt) = @_;
    croak "subscription required" unless $sub;

    my ($since, $until, $meta) = resolve_time_range(%opt);
    my $filter = build_filter(
        since             => $since,
        until             => $until,
        resource_group    => $opt{resource_group},
        resource_uri      => $opt{resource_uri},
        resource_id       => $opt{resource_id},
        caller            => $opt{caller},
        resource_provider => $opt{resource_provider},
        correlation_id    => $opt{correlation_id},
    );
    my $url = list_url($sub, $filter);
    my $raw = Azure::Http::get_all_pages($url, $token);
    $raw = [] unless ref $raw eq 'ARRAY';

    my $rtype = $opt{resource_type} // 'all';
    my $filtered = filter_resource_type($raw, $rtype);

    # Optional client-side filters not always reliable server-side
    if (defined $opt{status} && length $opt{status} && lc($opt{status}) ne 'all') {
        $filtered = filter_status($filtered, $opt{status});
    }
    if (defined $opt{operation} && length $opt{operation}) {
        $filtered = filter_operation($filtered, $opt{operation});
    }

    # Newest first for journal reading
    my @sorted = sort {
        ($b->{eventTimestamp} // '') cmp ($a->{eventTimestamp} // '')
    } @$filtered;

    return {
        subscriptionId => $sub,
        filter         => $filter,
        time           => $meta,
        resource_type  => (defined $rtype && length $rtype) ? $rtype : 'all',
        count          => scalar @sorted,
        events         => \@sorted,
    };
}

# ---------------------------------------------------------------------------
# Client-side filters
# ---------------------------------------------------------------------------

sub _lv {
    my ($v) = @_;
    return '' unless defined $v;
    return $v if !ref $v;
    return $v->{value} // $v->{localizedValue} // '' if ref $v eq 'HASH';
    return "$v";
}

sub event_resource_type {
    my ($ev) = @_;
    return '' unless $ev && ref $ev eq 'HASH';
    my $rt = _lv($ev->{resourceType});
    return $rt if length $rt;
    # fallback: parse from resourceId
    my $id = $ev->{resourceId} // '';
    if ($id =~ m{/providers/([^/]+/[^/]+)}i) {
        return $1;
    }
    return '';
}

sub filter_resource_type {
    my ($events, $rtype) = @_;
    $events = [] unless ref $events eq 'ARRAY';
    $rtype //= 'all';
    $rtype =~ s/^\s+|\s+$//g;
    return $events if !length $rtype || lc($rtype) eq 'all' || $rtype eq '*';

    my $want = lc $rtype;
    # allow provider-only: Microsoft.Compute
    # allow full: Microsoft.Compute/virtualMachines
    # allow bare type suffix: virtualMachines
    return [
        grep {
            my $have = lc event_resource_type($_);
            $have eq $want
              || $have =~ m{/\Q$want\E\z}
              || index($have, $want) == 0
              || ($want !~ m{/} && $have =~ m{/\Q$want\E\z});
        } @$events
    ];
}

sub filter_status {
    my ($events, $status) = @_;
    $events = [] unless ref $events eq 'ARRAY';
    my $want = lc($status // '');
    return $events unless length $want;
    return $events if $want eq 'all' || $want eq '*';
    return [
        grep { lc(_lv($_->{status})) eq $want } @$events
    ];
}

sub filter_operation {
    my ($events, $op) = @_;
    $events = [] unless ref $events eq 'ARRAY';
    my $want = lc($op // '');
    return $events unless length $want;
    return [
        grep {
            my $have = lc _lv($_->{operationName});
            index($have, $want) >= 0;
        } @$events
    ];
}

# ---------------------------------------------------------------------------
# Normalize / text
# ---------------------------------------------------------------------------

sub slim_event {
    my ($ev) = @_;
    return undef unless $ev && ref $ev eq 'HASH';
    my $rid = $ev->{resourceId} // '';
    my $rname = '';
    $rname = $1 if $rid =~ m{/([^/]+)\z};

    return {
        eventTimestamp   => $ev->{eventTimestamp},
        operation        => _lv($ev->{operationName}),
        status           => _lv($ev->{status}),
        subStatus        => _lv($ev->{subStatus}),
        caller           => $ev->{caller} // '',
        resourceGroup    => $ev->{resourceGroupName} // '',
        resourceType     => event_resource_type($ev),
        resourceId       => $rid,
        resourceName     => $rname,
        correlationId    => $ev->{correlationId} // '',
        category         => _lv($ev->{category}),
        level            => $ev->{level} // '',
        description      => $ev->{description} // '',
    };
}

sub slim_events {
    my ($events) = @_;
    return [ map { slim_event($_) } grep { defined } @{ $events // [] } ];
}

sub summarize {
    my ($result) = @_;
    my $events = $result->{events} // [];
    my %by_op;
    my %by_type;
    my %by_status;
    my %by_caller;
    for my $ev (@$events) {
        my $s = slim_event($ev);
        $by_op{ $s->{operation} || '(none)' }++;
        $by_type{ $s->{resourceType} || '(none)' }++;
        $by_status{ $s->{status} || '(none)' }++;
        $by_caller{ $s->{caller} || '(none)' }++;
    }
    return {
        count      => scalar @$events,
        time       => $result->{time},
        resource_type => $result->{resource_type} // 'all',
        by_status  => \%by_status,
        by_resource_type => \%by_type,
        by_operation => \%by_op,
        by_caller  => \%by_caller,
    };
}

sub format_text_report {
    my ($result, %opt) = @_;
    my $events = $result->{events} // [];
    my $full = $opt{full} ? 1 : 0;
    my @out;
    my $t = $result->{time} // {};
    push @out, 'Activity log';
    push @out, Azure::Text::table_lines(
        rows => [
            [ 'sub',           $result->{subscriptionId} // '?' ],
            [ 'since',         $t->{since} // '?' ],
            [ 'until',         $t->{until} // '?' ],
            [ 'resource_type', $result->{resource_type} // 'all' ],
            [ 'count',         scalar @$events ],
        ],
        underline => 0,
    );
    if ($opt{summary_only}) {
        my $sum = summarize($result);
        push @out, '';
        push @out, 'by_status';
        push @out, Azure::Text::table_lines(
            header => [qw(STATUS COUNT)],
            rows => [
                map { [ $_, $sum->{by_status}{$_} ] }
                sort keys %{ $sum->{by_status} }
            ],
            align => [ 'l', 'r' ],
        );
        push @out, '';
        push @out, 'by_resource_type';
        push @out, Azure::Text::table_lines(
            header => [qw(RESOURCE_TYPE COUNT)],
            rows => [
                map { [ $_, $sum->{by_resource_type}{$_} ] }
                sort keys %{ $sum->{by_resource_type} }
            ],
            align => [ 'l', 'r' ],
        );
        push @out, '';
        push @out, 'by_operation (top)';
        my @ops = sort { $sum->{by_operation}{$b} <=> $sum->{by_operation}{$a} }
            keys %{ $sum->{by_operation} };
        my @op_rows;
        for my $k (@ops[0 .. ($#ops > 19 ? 19 : $#ops)]) {
            push @op_rows, [ $sum->{by_operation}{$k}, $k ];
        }
        push @out, Azure::Text::table_lines(
            header => [qw(COUNT OPERATION)],
            rows   => \@op_rows,
            align  => [ 'r', 'l' ],
        );
        return join("\n", @out) . "\n";
    }

    push @out, '';
    my @header = qw(TIME STATUS OPERATION CALLER TYPE RG NAME);
    push @header, qw(RESOURCE_ID CORRELATION) if $full;
    my @rows;
    for my $ev (@$events) {
        my $s = slim_event($ev);
        my @row = (
            $s->{eventTimestamp} // '?',
            $s->{status} // '?',
            $s->{operation} // '?',
            $s->{caller} || '-',
            $s->{resourceType} || '-',
            $s->{resourceGroup} || '-',
            $s->{resourceName} || '-',
        );
        if ($full) {
            push @row, $s->{resourceId} || '-', $s->{correlationId} || '-';
        }
        push @rows, \@row;
    }
    if (@rows) {
        push @out, Azure::Text::table_lines(
            header => \@header,
            rows   => \@rows,
        );
    } else {
        push @out, '(no events)';
    }
    return join("\n", @out) . "\n";
}

1;
