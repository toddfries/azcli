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

package Azure::Resources;
use strict;
use warnings;
use Azure::Arm;
use Azure::Http;
use Carp qw(croak);
use URI::Escape qw(uri_escape);

our $API = '2021-04-01';

sub _eq {
    my ($field, $value) = @_;
    croak "filter value must not contain a quote" if $value =~ /'/;
    return "$field eq '$value'";
}

# Exact types (Microsoft.Compute/disks) can be filtered by ARM.
# A namespace (Microsoft.Network) is matched client-side after paging.
sub server_type_filter {
    my ($type) = @_;
    return 0 unless defined $type && length $type;
    return $type =~ m{/} && $type !~ m{/\z};
}

sub type_match {
    my ($got, $want) = @_;
    return 1 unless defined $want && length $want;
    $got //= '';
    if (!server_type_filter($want)) {
        my $p = $want;
        $p =~ s{/\z}{};
        return lc($got) eq lc($p) || index(lc($got), lc($p) . '/') == 0;
    }
    return lc($got) eq lc($want);
}

sub filter_resources {
    my ($items, %o) = @_;
    my @out = @{ $items // [] };
    if (defined $o{type} && length $o{type}) {
        @out = grep { type_match($_->{type}, $o{type}) } @out;
    }
    if (defined $o{location} && length $o{location}) {
        @out = @{ Azure::Arm::filter_location(\@out, $o{location}) };
    }
    if (defined $o{name} && length $o{name}) {
        my $n = lc $o{name};
        @out = grep { lc($_->{name} // '') eq $n } @out;
    }
    return \@out;
}

sub group_url {
    my ($sub, $name) = @_;
    croak "subscription required" unless $sub;
    my $url = "https://management.azure.com/subscriptions/" . Azure::Arm::seg($sub) . "/resourcegroups";
    $url .= "/" . Azure::Arm::seg($name) if defined $name && length $name;
    return $url . "?api-version=$API";
}

sub resources_url {
    my (%o) = @_;
    croak "subscription required" unless $o{sub};
    my $api = $o{api} // $API;
    my $url = "https://management.azure.com/subscriptions/" . Azure::Arm::seg($o{sub});
    if (defined $o{rg} && length $o{rg}) {
        $url .= "/resourceGroups/" . Azure::Arm::seg($o{rg}) . "/resources";
    } else {
        $url .= "/resources";
    }
    my @filter;
    if (server_type_filter($o{type})) {
        push @filter, _eq('resourceType', $o{type});
    }
    if (defined $o{location} && length $o{location}) {
        push @filter, _eq('location', $o{location});
    }
    my $q = "api-version=" . Azure::Arm::seg($api);
    if (@filter) {
        $q .= '&$filter=' . uri_escape(join(' and ', @filter), '^A-Za-z0-9._~-');
    }
    return "$url?$q";
}

sub list_groups {
    my ($token, $sub) = @_;
    return Azure::Http::get_all_pages(group_url($sub), $token);
}

sub get_group {
    my ($token, $sub, $name) = @_;
    croak "name required" unless $name;
    return Azure::Http::get_json(group_url($sub, $name), $token);
}

sub group_body {
    my (%o) = @_;
    croak "location required" unless defined $o{location} && length $o{location};
    return { location => $o{location} };
}

sub put_group {
    my ($token, $sub, $name, $body, %o) = @_;
    croak "name required" unless $name;
    my $url = group_url($sub, $name);
    my $resp = Azure::Http::put_json($url, $token, $body);
    return Azure::Arm::wait_lro($resp, $token, follow => $url, timeout => $o{timeout}, interval => $o{interval});
}

sub remove_group {
    my ($token, $sub, $name, %o) = @_;
    croak "name required" unless $name;
    my $resp = Azure::Http::delete_json(group_url($sub, $name), $token);
    my $body = Azure::Arm::wait_lro($resp, $token, timeout => $o{timeout}, interval => $o{interval});
    return $body // { status => 'Succeeded' };
}

sub list_resources {
    my ($token, %o) = @_;
    my $url = resources_url(%o);
    my $items = Azure::Http::get_all_pages($url, $token);
    $items = [] unless ref $items eq 'ARRAY';
    return filter_resources($items, %o);
}

1;
