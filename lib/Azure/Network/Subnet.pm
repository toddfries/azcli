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

package Azure::Network::Subnet;
use strict;
use warnings;
use Azure::Arm;
use Azure::Network::VNet;
use Carp qw(croak);

our $API = '2023-09-01';

sub _id {
    my ($vnet, $name) = @_;
    return (
        provider => $Azure::Network::VNet::PROVIDER,
        type => $Azure::Network::VNet::TYPE,
        name => $vnet,
        child => 'subnets',
        (defined $name && length $name ? (child_name => $name) : ()),
        api => $API,
    );
}

sub _need {
    my ($sub, $rg, $vnet) = @_;
    croak "subscription required" unless $sub;
    croak "resource group required" unless $rg;
    croak "vnet required" unless $vnet;
}

sub list {
    my ($token, $sub, $rg, $vnet) = @_;
    _need($sub, $rg, $vnet);
    return Azure::Arm::list($token, sub => $sub, rg => $rg, _id($vnet));
}

sub get {
    my ($token, $sub, $rg, $vnet, $name) = @_;
    _need($sub, $rg, $vnet);
    croak "name required" unless $name;
    return Azure::Arm::get($token, sub => $sub, rg => $rg, _id($vnet, $name));
}

sub put {
    my ($token, $sub, $rg, $vnet, $name, $body, %o) = @_;
    _need($sub, $rg, $vnet);
    croak "name required" unless $name;
    return Azure::Arm::put($token, $body, sub => $sub, rg => $rg, _id($vnet, $name), %o);
}

sub remove {
    my ($token, $sub, $rg, $vnet, $name, %o) = @_;
    _need($sub, $rg, $vnet);
    croak "name required" unless $name;
    return Azure::Arm::remove($token, sub => $sub, rg => $rg, _id($vnet, $name), %o);
}

sub create_body {
    my (%o) = @_;
    croak "prefix required" unless defined $o{prefix} && length $o{prefix};
    my $props = { addressPrefix => $o{prefix} };
    $props->{networkSecurityGroup} = { id => $o{nsg_id} }
        if defined $o{nsg_id} && length $o{nsg_id};
    return { properties => $props };
}

1;
