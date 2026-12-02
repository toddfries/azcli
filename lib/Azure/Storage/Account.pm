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

package Azure::Storage::Account;
use strict;
use warnings;
use Azure::Arm;
use Carp qw(croak);

our $API = '2023-05-01';
our $PROVIDER = 'Microsoft.Storage';
our $TYPE = 'storageAccounts';

sub valid_name {
    my ($name) = @_;
    return defined $name && $name =~ /\A[a-z0-9]{3,24}\z/;
}

sub _id { return (provider => $PROVIDER, type => $TYPE, api => $API); }

sub _need {
    my ($sub, $rg, $name) = @_;
    croak "subscription required" unless $sub;
    croak "resource group required" unless $rg;
    croak "account name must be 3-24 lowercase letters or digits" unless valid_name($name);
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

sub create_body {
    my (%o) = @_;
    croak "location required" unless defined $o{location} && length $o{location};
    croak "account name must be 3-24 lowercase letters or digits" unless valid_name($o{name});
    return {
        location => $o{location},
        sku => { name => $o{sku} // 'Standard_LRS' },
        kind => $o{kind} // 'StorageV2',
        properties => {
            minimumTlsVersion => 'TLS1_2',
            allowBlobPublicAccess => \0,
            supportsHttpsTrafficOnly => \1,
        },
    };
}

sub list_keys {
    my ($token, $sub, $rg, $name, %o) = @_;
    _need($sub, $rg, $name);
    return Azure::Arm::post($token, {},
        sub => $sub, rg => $rg, name => $name, action => 'listKeys', _id(),
        %o);
}

1;
