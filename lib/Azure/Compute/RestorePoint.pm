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

package Azure::Compute::RestorePoint;
use strict;
use warnings;
use Azure::Http;
use Carp qw(croak);
use JSON qw(encode_json);

# VM restore points. Separate pin from Azure::Compute::VM so a snapshot
# can use a current Compute version while list/get stay on 2024-03-01.
# Override per invocation with --api-version (localizes $API).
our $API = '2025-04-01';

sub _arm {
    my ($sub, $rg) = @_;
    croak "subscription required" unless $sub;
    croak "resource group required" unless $rg;
    return "https://management.azure.com/subscriptions/$sub/resourceGroups/$rg/providers/Microsoft.Compute";
}

sub collection_url {
    my ($sub, $rg, $name) = @_;
    croak "collection required" unless defined $name && length $name;
    return _arm($sub, $rg) . "/restorePointCollections/$name?api-version=$API";
}

sub collections_subscription_url {
    my ($sub) = @_;
    croak "subscription required" unless $sub;
    return "https://management.azure.com/subscriptions/$sub/providers/Microsoft.Compute/restorePointCollections?api-version=$API";
}

sub list_collections_subscription {
    my ($token, $sub) = @_;
    return Azure::Http::get_all_pages(collections_subscription_url($sub), $token);
}

# $expand=restorePoints is the read that returns the points. The child
# collection URL (.../restorePoints) is rejected on this pin.
sub get_collection {
    my ($token, $sub, $rg, $name, %opt) = @_;
    my $url = collection_url($sub, $rg, $name);
    $url .= '&$expand=restorePoints' if $opt{expand};
    return Azure::Http::get_json($url, $token);
}

sub points_url {
    my ($sub, $rg, $collection) = @_;
    croak "collection required" unless defined $collection && length $collection;
    return _arm($sub, $rg) . "/restorePointCollections/$collection/restorePoints?api-version=$API";
}

sub point_url {
    my ($sub, $rg, $collection, $name, %opt) = @_;
    croak "restore point name required" unless defined $name && length $name;
    my $u = _arm($sub, $rg)
        . "/restorePointCollections/$collection/restorePoints/$name?api-version=$API";
    $u .= '&$expand=instanceView' if $opt{expand};
    return $u;
}

sub collection_body {
    my ($vm, %opt) = @_;
    croak "vm hash required" unless ref $vm eq 'HASH';
    my $id = $vm->{id} // croak "vm id required";
    my $loc = $vm->{location} // croak "vm location required";
    my $instant = exists $opt{instant_access} ? ($opt{instant_access} ? 1 : 0) : 1;
    return {
        location => $loc,
        properties => {
            source => { id => $id },
            instantAccess => $instant ? \1 : \0,
        },
    };
}

sub restore_point_body {
    my ($name) = @_;
    croak "restore point name required" unless defined $name && length $name;
    return {
        name => $name,
        properties => {},
    };
}

# True when every disk copy has finished. provisioningState alone is not enough.
# instanceView carries completionPercent while a copy is running.
# 2025-04-01 omits instanceView after success and names each diskRestorePoint
# under sourceMetadata.storageProfile instead.
sub point_ready {
    my ($rp) = @_;
    return 0 unless ref $rp eq 'HASH';
    my $ps = lc($rp->{properties}{provisioningState} // '');
    return 0 if $ps ne 'succeeded';
    my $iv = $rp->{properties}{instanceView};
    if (ref $iv eq 'HASH') {
        my $disks = $iv->{diskRestorePoints};
        return 0 unless ref $disks eq 'ARRAY' && @$disks;
        for my $d (@$disks) {
            next unless ref $d eq 'HASH';
            my $pct = $d->{completionPercent};
            if (!defined $pct && ref $d->{replicationStatus} eq 'HASH') {
                $pct = $d->{replicationStatus}{completionPercent};
            }
            return 0 unless defined $pct && $pct >= 100;
        }
        return 1;
    }
    my $sp = $rp->{properties}{sourceMetadata};
    $sp = $sp->{storageProfile} if ref $sp eq 'HASH';
    return 0 unless ref $sp eq 'HASH';
    my $os = $sp->{osDisk};
    return 0 unless ref $os eq 'HASH'
        && ref $os->{diskRestorePoint} eq 'HASH'
        && length($os->{diskRestorePoint}{id} // '');
    for my $d (@{ $sp->{dataDisks} // [] }) {
        return 0 unless ref $d eq 'HASH'
            && ref $d->{diskRestorePoint} eq 'HASH'
            && length($d->{diskRestorePoint}{id} // '');
    }
    return 1;
}

sub collection_ready {
    my ($col) = @_;
    return 0 unless ref $col eq 'HASH';
    my $ps = lc($col->{properties}{provisioningState} // '');
    return $ps eq 'succeeded';
}

sub list_point_names {
    my ($token, $sub, $rg, $collection) = @_;
    my $items = Azure::Http::get_all_pages(points_url($sub, $rg, $collection), $token);
    my @names;
    for my $rp (@{ $items // [] }) {
        next unless ref $rp eq 'HASH' && defined $rp->{name};
        push @names, $rp->{name};
    }
    return \@names;
}

sub _poll {
    my ($token, $url, $ready, %opt) = @_;
    my $timeout = $opt{timeout} // 1800;
    my $interval = $opt{interval} // 15;
    $timeout = 1800 if $timeout <= 0;
    $interval = 5 if $interval < 5;
    my $deadline = time + $timeout;
    my $last;
    while (1) {
        $last = Azure::Http::get_json($url, $token);
        my $ps = '';
        $ps = lc($last->{properties}{provisioningState} // '') if ref $last eq 'HASH';
        if ($ps eq 'failed') {
            croak "provisioning failed for $url\n";
        }
        return $last if $ready->($last);
        if (time >= $deadline) {
            croak "timeout ${timeout}s waiting for $url\n";
        }
        sleep $interval;
    }
}

sub ensure_collection {
    my ($token, $sub, $rg, $name, $vm, %opt) = @_;
    my $url = collection_url($sub, $rg, $name);
    my $res = Azure::Http::put_json($url, $token, collection_body($vm, %opt));
    my $body = ref $res eq 'HASH' ? $res->{body} : undef;
    return $body if collection_ready($body);
    return _poll($token, $url, \&collection_ready, %opt);
}

# PUT only. Caller records the local counter before the long copy poll.
sub put_point {
    my ($token, $sub, $rg, $collection, $name) = @_;
    my $url = point_url($sub, $rg, $collection, $name);
    return Azure::Http::put_json($url, $token, restore_point_body($name));
}

sub wait_point {
    my ($token, $sub, $rg, $collection, $name, %opt) = @_;
    my $get = point_url($sub, $rg, $collection, $name, expand => 1);
    return _poll($token, $get, \&point_ready, %opt);
}

sub create_point {
    my ($token, $sub, $rg, $collection, $name, %opt) = @_;
    my $res = put_point($token, $sub, $rg, $collection, $name);
    my $body = ref $res eq 'HASH' ? $res->{body} : undef;
    return $body if point_ready($body);
    return wait_point($token, $sub, $rg, $collection, $name, %opt);
}

# Short failure class for the name-list call. Undef if it is not an HTTP failure.
sub list_failure_class {
    my ($err) = @_;
    my $st = Azure::Http::failure_status($err);
    return undef unless defined $st;
    return 'denied'  if $st == 403;
    return 'missing' if $st == 404;
    return 'http';
}

1;
