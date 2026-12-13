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

package Azure::Cost::Retail;
use strict;
use warnings;
use Carp qw(croak);
use URI::Escape qw(uri_escape);
use Azure::Cost;
use Azure::Http;

# Public retail prices. No Azure token. Pay-as-you-go only.
our $API = '2023-01-01-preview';
our $SOURCE = 'https://prices.azure.com/api/retail/prices';
# Test hook: sub { my ($url) = @_; return a decoded prices document }.
our $FETCH;
my %CACHE;

sub clear_cache { %CACHE = (); return 1; }

sub prices_url {
    my ($filter) = @_;
    croak "retail filter required" unless defined $filter && length $filter;
    return $SOURCE . '?api-version=' . uri_escape($API) . '&$filter=' . uri_escape($filter);
}

# key => value pairs. Values are OData string literals. No quotes in the value.
sub eq_filter {
    my @pairs = @_;
    croak "retail filter is empty" unless @pairs && @pairs % 2 == 0;
    my @bits;
    while (my ($k, $v) = splice @pairs, 0, 2) {
        croak "bad retail filter field" unless defined $k && $k =~ /\A[A-Za-z][A-Za-z0-9]*\z/;
        croak "bad retail filter value" unless defined $v && $v =~ /\A[A-Za-z0-9][A-Za-z0-9_ .+\-]*\z/;
        push @bits, "$k eq '$v'";
    }
    return join(' and ', @bits);
}

sub _get {
    my ($url) = @_;
    return $FETCH->($url) if $FETCH;
    return Azure::Http::request(method => 'GET', url => $url);
}

sub items {
    my ($filter) = @_;
    if (!$FETCH && $CACHE{$filter}) {
        return $CACHE{$filter};
    }
    my $url = prices_url($filter);
    my $body = _get($url);
    my @all;
    my %seen;
    my $pages = 0;
    while (1) {
        croak "retail prices body is not an object" unless ref $body eq 'HASH';
        my $list = $body->{Items} // [];
        croak "retail Items is not a list" unless ref $list eq 'ARRAY';
        push @all, @$list;
        my $next = $body->{NextPageLink} // '';
        last unless length $next;
        $pages++;
        croak "retail prices page cap" if $pages > 4 || $seen{$next}++;
        $body = _get($next);
    }
    my $got = \@all;
    $CACHE{$filter} = $got unless $FETCH;
    return $got;
}

# USD per hour for one unit. 1/Month and 1 GB/Month use 730 hours.
# 1 GB/Month is per GiB. The caller sets quantity to the GiB count.
sub hour_rate {
    my ($row) = @_;
    return undef unless ref $row eq 'HASH';
    my $unit = $row->{unitOfMeasure} // '';
    my $price = $row->{retailPrice};
    return undef unless defined $price && "$price" =~ /\A\d+(?:\.\d+)?\z/;
    my $n = $price + 0;
    return $n if $unit eq '1 Hour' || $unit eq '1/Hour';
    return $n / $Azure::Cost::MONTH_HOURS if $unit eq '1/Month' || $unit eq '1 GB/Month';
    return undef;
}

sub _collapse {
    my ($items, $match) = @_;
    my @rows;
    for my $row (@{ $items // [] }) {
        next unless ref $row eq 'HASH';
        my $ccy = $row->{currencyCode} // 'USD';
        next if $ccy ne 'USD';
        next if $match && !$match->($row);
        push @rows, $row;
    }
    return @rows if @rows < 2;
    my $price = $rows[0]{retailPrice};
    my $meter = $rows[0]{meterName} // '';
    for my $row (@rows) {
        return @rows if ($row->{retailPrice} // '') ne ($price // '');
        return @rows if ($row->{meterName} // '') ne $meter;
    }
    return ($rows[0]);
}

# One Consumption meter. { meter, quantity, usd_per_hour, source, note }
# or { gap => 1, reason }. Does not invent a price when the rows disagree.
sub meter {
    my (%o) = @_;
    my $items = eval { items($o{filter}) };
    if ($@) {
        my $e = $@;
        $e =~ s/\s+/ /g;
        $e =~ s/\A //;
        $e =~ s/ \z//;
        $e = substr($e, 0, 160);
        return { gap => 1, reason => "retail price lookup failed: $e" };
    }
    my @rows = _collapse($items, $o{match});
    if (!@rows) {
        return { gap => 1, empty => 1, reason => $o{none} // 'retail returned no meter' };
    }
    if (@rows > 1) {
        return { gap => 1, reason => 'retail returned ' . scalar(@rows) . ' meters' };
    }
    my $rate = hour_rate($rows[0]);
    unless (defined $rate) {
        my $unit = $rows[0]{unitOfMeasure} // '';
        return { gap => 1, reason => "retail unit '$unit' is not priced as an hour" };
    }
    my $note = $o{note};
    if (!defined $note || !length $note) {
        $note = join(' ', grep { defined && length } (
            $rows[0]{productName}, $rows[0]{meterName},
            $rows[0]{armRegionName}, $rows[0]{unitOfMeasure},
        ));
    }
    return {
        meter        => $rows[0]{meterName} // 'retail',
        quantity     => defined $o{quantity} ? $o{quantity} : 1,
        usd_per_hour => $rate,
        source       => $SOURCE,
        note         => $note,
    };
}

1;
