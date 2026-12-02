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

package Azure::Network::Read;
use strict;
use warnings;
use Azure::Arm;
use Carp qw(croak);

our $API = '2023-09-01';
our $PROVIDER = 'Microsoft.Network';

our %KIND = (
    vnet               => 'virtualNetworks',
    'public-ip'        => 'publicIPAddresses',
    publicip           => 'publicIPAddresses',
    'route-table'      => 'routeTables',
    lb                 => 'loadBalancers',
    nat                => 'natGateways',
    'private-endpoint' => 'privateEndpoints',
    appgw              => 'applicationGateways',
    nsg                => 'networkSecurityGroups',
    nic                => 'networkInterfaces',
);

sub kinds {
    my %seen;
    my @out;
    for my $k (sort keys %KIND) {
        my $t = $KIND{$k};
        next if $seen{$t}++;
        push @out, $k;
    }
    return @out;
}

sub type_for {
    my ($kind) = @_;
    my $t = $KIND{ lc($kind // '') };
    croak "unknown network kind '$kind'" unless $t;
    return $t;
}

sub list {
    my ($token, $sub, $kind, $rg) = @_;
    croak "subscription required" unless $sub;
    my %id = (provider => $PROVIDER, type => type_for($kind), api => $API, sub => $sub);
    $id{rg} = $rg if defined $rg && length $rg;
    return Azure::Arm::list($token, %id);
}

sub get {
    my ($token, $sub, $kind, $rg, $name) = @_;
    croak "subscription required" unless $sub;
    croak "resource group required" unless $rg;
    croak "name required" unless $name;
    return Azure::Arm::get($token,
        provider => $PROVIDER,
        type => type_for($kind),
        api => $API,
        sub => $sub,
        rg => $rg,
        name => $name,
    );
}

1;
