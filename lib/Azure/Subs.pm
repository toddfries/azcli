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

package Azure::Subs;
use strict;
use warnings;
use Azure::Http;
use Carp qw(croak);

our $API = '2020-01-01';

sub list {
    my ($token) = @_;
    my $url = "https://management.azure.com/subscriptions?api-version=$API";
    return Azure::Http::get_all_pages($url, $token);
}

# Catalog of location names for one subscription. Same pin as list();
# --api-version 2022-12-01 adds metadata.pairedRegion on many rows.
sub locations_url {
    my ($sub) = @_;
    croak "subscription required" unless defined $sub && length $sub;
    return "https://management.azure.com/subscriptions/$sub/locations?api-version=$API";
}

sub list_locations {
    my ($token, $sub) = @_;
    return Azure::Http::get_all_pages(locations_url($sub), $token);
}

sub slim_location {
    my ($loc) = @_;
    $loc = {} unless ref $loc eq 'HASH';
    my $paired = '';
    my $pairs = $loc->{metadata}{pairedRegion};
    if (ref $pairs eq 'ARRAY' && @$pairs && ref $pairs->[0] eq 'HASH') {
        $paired = $pairs->[0]{name} // '';
    }
    return {
        name          => $loc->{name} // '',
        displayName   => $loc->{displayName} // '',
        pairedRegion  => $paired,
    };
}

1;
