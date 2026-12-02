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

package Azure::Compute::Snapshot;
use strict;
use warnings;
use Azure::Arm;
use Azure::Compute::Disk;
use Carp qw(croak);

# Managed disk snapshot (Microsoft.Compute/snapshots).
# A VM restore point is a different resource; see Azure::Compute::RestorePoint.
our $API = '2024-03-02';
our $PROVIDER = 'Microsoft.Compute';
our $TYPE = 'snapshots';

sub _id {
    return (provider => $PROVIDER, type => $TYPE, api => $API);
}

sub _need {
    my ($sub, $rg, $name) = @_;
    croak "subscription required" unless $sub;
    croak "resource group required" unless $rg;
    croak "name required" unless $name;
}

sub list_subscription {
    my ($token, $sub) = @_;
    croak "subscription required" unless $sub;
    return Azure::Arm::list($token, sub => $sub, _id());
}

sub list_rg {
    my ($token, $sub, $rg) = @_;
    croak "subscription required" unless $sub;
    croak "resource group required" unless $rg;
    return Azure::Arm::list($token, sub => $sub, rg => $rg, _id());
}

sub get {
    my ($token, $sub, $rg, $name) = @_;
    _need($sub, $rg, $name);
    return Azure::Arm::get($token, sub => $sub, rg => $rg, name => $name, _id());
}

sub put {
    my ($token, $sub, $rg, $name, $body, %o) = @_;
    _need($sub, $rg, $name);
    return Azure::Arm::put($token, $body, sub => $sub, rg => $rg, name => $name, _id(), %o);
}

sub remove {
    my ($token, $sub, $rg, $name, %o) = @_;
    _need($sub, $rg, $name);
    return Azure::Arm::remove($token, sub => $sub, rg => $rg, name => $name, _id(), %o);
}

sub copy_body {
    my (%o) = @_;
    croak "location required" unless defined $o{location} && length $o{location};
    croak "source required" unless defined $o{source} && length $o{source};
    my $props = {
        creationData => {
            createOption => 'Copy',
            sourceResourceId => $o{source},
        },
    };
    $props->{incremental} = $o{incremental} ? \1 : \0 if exists $o{incremental};
    my $body = {
        location => $o{location},
        properties => $props,
    };
    $body->{sku} = { name => $o{sku} } if defined $o{sku} && length $o{sku};
    return $body;
}

sub grant {
    my ($token, $sub, $rg, $name, %o) = @_;
    _need($sub, $rg, $name);
    my $timeout = delete $o{timeout};
    my $interval = delete $o{interval};
    return Azure::Arm::post($token, Azure::Compute::Disk::grant_body(%o),
        sub => $sub, rg => $rg, name => $name, action => 'beginGetAccess', _id(),
        timeout => $timeout, interval => $interval);
}

sub revoke {
    my ($token, $sub, $rg, $name, %o) = @_;
    _need($sub, $rg, $name);
    return Azure::Arm::post($token, {},
        sub => $sub, rg => $rg, name => $name, action => 'endGetAccess', _id(),
        %o);
}

1;
