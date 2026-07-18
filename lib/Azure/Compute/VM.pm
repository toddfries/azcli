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

package Azure::Compute::VM;
use strict;
use warnings;
use Azure::Http;
use Azure::Network::NIC;
use Carp qw(croak);

our $API = '2024-03-01';

sub list_subscription {
    my ($token, $sub) = @_;
    croak "subscription required" unless $sub;
    my $url = "https://management.azure.com/subscriptions/$sub/providers/Microsoft.Compute/virtualMachines?api-version=$API";
    return Azure::Http::get_all_pages($url, $token);
}

sub list_rg {
    my ($token, $sub, $rg) = @_;
    croak "subscription required" unless $sub;
    croak "resource group required" unless $rg;
    my $url = "https://management.azure.com/subscriptions/$sub/resourceGroups/$rg/providers/Microsoft.Compute/virtualMachines?api-version=$API";
    return Azure::Http::get_all_pages($url, $token);
}

sub get {
    my ($token, $sub, $rg, $name) = @_;
    croak "subscription required" unless $sub;
    croak "resource group required" unless $rg;
    croak "name required" unless $name;
    my $url = "https://management.azure.com/subscriptions/$sub/resourceGroups/$rg/providers/Microsoft.Compute/virtualMachines/$name?api-version=$API";
    return Azure::Http::get_json($url, $token);
}

sub filter_location {
    my ($vms, $location) = @_;
    return $vms unless defined $location && length $location;
    my $want = lc $location;
    $want =~ s/\s+//g;
    return [ grep { my $l = lc($_->{location} // ''); $l =~ s/\s+//g; $l eq $want } @$vms ];
}

sub resource_group_from_id {
    my ($id) = @_;
    return Azure::Network::NIC::resource_group_from_id($id);
}

# NIC ARM ids from VM networkProfile (order preserved).
sub nic_ids {
    my ($vm) = @_;
    return [] unless $vm && ref $vm eq 'HASH';
    my $nics = $vm->{properties}{networkProfile}{networkInterfaces} // [];
    return [] unless ref $nics eq 'ARRAY';
    my @ids;
    for my $n (@$nics) {
        next unless ref $n eq 'HASH';
        my $id = $n->{id} // next;
        push @ids, $id if length $id;
    }
    return \@ids;
}

# Attach full NIC resources under $vm->{_nics} (array, profile order).
# $nic_by_id: lc(id) => nic hash from Azure::Network::NIC::index_by_id.
sub enrich_with_nics {
    my ($vm, $nic_by_id) = @_;
    return $vm unless $vm && ref $vm eq 'HASH';
    $nic_by_id //= {};
    my @attached;
    for my $id (@{ nic_ids($vm) }) {
        my $nic = $nic_by_id->{ lc $id };
        push @attached, $nic if $nic;
    }
    $vm->{_nics} = \@attached;
    return $vm;
}

sub enrich_list {
    my ($vms, $nic_by_id) = @_;
    for my $vm (@{ $vms // [] }) {
        enrich_with_nics($vm, $nic_by_id);
    }
    return $vms;
}

1;
