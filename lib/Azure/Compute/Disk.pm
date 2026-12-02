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

package Azure::Compute::Disk;
use strict;
use warnings;
use Azure::Arm;
use Carp qw(croak);

our $API = '2024-03-02';
our $PROVIDER = 'Microsoft.Compute';
our $TYPE = 'disks';
our $UPLOAD_MIN = 20 * 1024 * 1024 + 512;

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

sub _sku_zone {
    my ($body, %o) = @_;
    $body->{sku} = { name => $o{sku} } if defined $o{sku} && length $o{sku};
    $body->{zones} = [ $o{zone} ] if defined $o{zone} && length $o{zone};
    if (defined $o{os_type} && length $o{os_type}) {
        croak "os_type must be Linux or Windows" unless $o{os_type} =~ /^(Linux|Windows)$/;
        $body->{properties}{osType} = $o{os_type};
    }
    return $body;
}

sub empty_body {
    my (%o) = @_;
    croak "location required" unless defined $o{location} && length $o{location};
    croak "size_gb must be a positive integer" unless defined $o{size_gb} && $o{size_gb} =~ /^\d+$/ && $o{size_gb} > 0;
    my $body = {
        location => $o{location},
        sku => { name => $o{sku} // 'Standard_LRS' },
        properties => {
            creationData => { createOption => 'Empty' },
            diskSizeGB => $o{size_gb} + 0,
        },
    };
    return _sku_zone($body, %o, sku => $o{sku} // 'Standard_LRS');
}

sub copy_body {
    my (%o) = @_;
    croak "location required" unless defined $o{location} && length $o{location};
    croak "source required" unless defined $o{source} && length $o{source};
    my $body = {
        location => $o{location},
        properties => {
            creationData => {
                createOption => 'Copy',
                sourceResourceId => $o{source},
            },
        },
    };
    $body->{sku} = { name => $o{sku} } if defined $o{sku} && length $o{sku};
    return _sku_zone($body, %o);
}

sub upload_body {
    my (%o) = @_;
    croak "location required" unless defined $o{location} && length $o{location};
    my $n = $o{upload_bytes};
    croak "upload_bytes required" unless defined $n && $n =~ /^\d+$/;
    croak "upload_bytes must be a multiple of 512" if $n % 512;
    croak "upload_bytes must be at least $UPLOAD_MIN (20 MiB + 512 byte VHD footer)" if $n < $UPLOAD_MIN;
    my $body = {
        location => $o{location},
        sku => { name => $o{sku} // 'Standard_LRS' },
        properties => {
            creationData => {
                createOption => 'Upload',
                uploadSizeBytes => $n + 0,
            },
        },
    };
    return _sku_zone($body, %o, sku => $o{sku} // 'Standard_LRS');
}

sub grant_body {
    my (%o) = @_;
    my $access = $o{access} // 'Read';
    croak "access must be Read or Write" unless $access =~ /^(Read|Write)$/;
    my $dur = $o{duration} // 3600;
    croak "duration must be a positive integer" unless defined $dur && $dur =~ /^\d+$/ && $dur > 0;
    my $body = {
        access => $access,
        durationInSeconds => $dur + 0,
        fileFormat => $o{file_format} // 'VHD',
    };
    return $body;
}

sub grant {
    my ($token, $sub, $rg, $name, %o) = @_;
    _need($sub, $rg, $name);
    my $timeout = delete $o{timeout};
    my $interval = delete $o{interval};
    return Azure::Arm::post($token, grant_body(%o),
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
