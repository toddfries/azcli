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

package Azure::Inventory::Machine;
use strict;
use warnings;
use Azure::Compute::VM;
use Azure::Http;
use Azure::Text;
use Carp qw(croak);

# Defender for Cloud software inventory. Empty when that collection is off.
our $SOFTWARE_API = '2021-05-01-preview';

sub _norm_loc {
    my ($l) = @_;
    $l = lc($l // '');
    $l =~ s/\s+//g;
    return $l;
}

sub _keep {
    my ($rows, %opt) = @_;
    my $loc = _norm_loc($opt{location});
    my $rg = lc($opt{rg} // '');
    my $name = lc($opt{name} // '');
    return [ grep {
        ref $_ eq 'HASH'
            && ($loc eq '' || _norm_loc($_->{location}) eq $loc)
            && ($rg eq '' || lc($_->{resourceGroup} // '') eq $rg)
            && ($name eq '' || lc($_->{vm} // '') eq $name)
    } @{ $rows // [] } ];
}

sub _sort_rows {
    my ($rows) = @_;
    return [
        sort {
            _norm_loc($a->{location}) cmp _norm_loc($b->{location})
                || lc($a->{resourceGroup} // '') cmp lc($b->{resourceGroup} // '')
                || lc($a->{vm} // '') cmp lc($b->{vm} // '')
                || lc($a->{software} // '') cmp lc($b->{software} // '')
                || lc($a->{version} // '') cmp lc($b->{version} // '')
        } @{ $rows // [] }
    ];
}

sub _os_type {
    my ($vm) = @_;
    my $disk = $vm->{properties}{storageProfile}{osDisk};
    return '' unless ref $disk eq 'HASH';
    return $disk->{osType} // '';
}

sub _image_id {
    my ($vm) = @_;
    my $img = $vm->{properties}{storageProfile}{imageReference};
    return '' unless ref $img eq 'HASH';
    return $img->{id} // '';
}

# Marketplace tuple, or the custom image name. The running OS is osName.
sub _image {
    my ($vm) = @_;
    my $img = $vm->{properties}{storageProfile}{imageReference};
    return '' unless ref $img eq 'HASH';
    if (length($img->{publisher} // '')) {
        return join(':', map { $img->{$_} // '' } qw(publisher offer sku version));
    }
    my $id = $img->{id} // '';
    return '' unless length $id;
    $id =~ s{.*/}{};
    return $id;
}

sub _vm_of_software {
    my ($id) = @_;
    return unless defined $id && $id =~ m{/resourceGroups/([^/]+)/providers/Microsoft\.Compute/virtualMachines/([^/]+)/}i;
    return ($1, $2);
}

sub software_url {
    my ($sub, %o) = @_;
    croak "subscription required" unless defined $sub && length $sub;
    my $api = $o{api} // $SOFTWARE_API;
    my $rg = $o{rg} // '';
    my $name = $o{name} // '';
    if (length $rg && length $name) {
        return "https://management.azure.com/subscriptions/$sub/resourceGroups/$rg"
            . "/providers/Microsoft.Compute/virtualMachines/$name"
            . "/providers/Microsoft.Security/softwareInventories?api-version=$api";
    }
    return "https://management.azure.com/subscriptions/$sub"
        . "/providers/Microsoft.Security/softwareInventories?api-version=$api";
}

sub _vm_index {
    my ($vms) = @_;
    my %at;
    for my $vm (@{ $vms // [] }) {
        next unless ref $vm eq 'HASH';
        my $id = $vm->{id} // '';
        my $rg = Azure::Compute::VM::resource_group_from_id($id);
        my $name = $vm->{name} // '';
        next unless length $rg && length $name;
        $at{ lc($rg) . "\0" . lc($name) } = $vm;
    }
    return \%at;
}

sub software_report {
    my ($sub, $items, $vms, %opt) = @_;
    my $idx = _vm_index($vms);
    my @rows;
    for my $item (@{ $items // [] }) {
        next unless ref $item eq 'HASH';
        my ($rg, $vm) = _vm_of_software($item->{id});
        next unless defined $rg && length $vm;
        my $known = $idx->{ lc($rg) . "\0" . lc($vm) };
        my $props = $item->{properties};
        $props = {} unless ref $props eq 'HASH';
        push @rows, {
            vm            => $vm,
            resourceGroup => $rg,
            location      => (ref $known eq 'HASH' ? ($known->{location} // '') : ''),
            software      => $props->{softwareName} // $item->{name} // '',
            version       => $props->{version} // '',
            vendor        => $props->{vendor} // '',
            osPlatform    => $props->{osPlatform} // '',
        };
    }
    @rows = @{ _sort_rows(_keep(\@rows, %opt)) };
    return {
        subscriptionId => $sub // '',
        count          => scalar @rows,
        software       => \@rows,
    };
}

sub oslevel_report {
    my ($sub, $vms, $status, %opt) = @_;
    my %rt;
    for my $sv (@{ $status // [] }) {
        next unless ref $sv eq 'HASH' && length($sv->{id} // '');
        my $one = Azure::Compute::VM::slim_runtime($sv);
        $rt{ lc $sv->{id} } = $one if $one;
    }
    my @rows;
    for my $vm (@{ $vms // [] }) {
        next unless ref $vm eq 'HASH';
        my $id = $vm->{id} // '';
        my $one = $rt{ lc $id } // {};
        push @rows, {
            vm            => $vm->{name} // '',
            resourceGroup => Azure::Compute::VM::resource_group_from_id($id),
            location      => $vm->{location} // '',
            osType        => _os_type($vm),
            osName        => $one->{osName} // '',
            osVersion     => $one->{osVersion} // '',
            image         => _image($vm),
            imageId       => _image_id($vm),
        };
    }
    @rows = @{ _sort_rows(_keep(\@rows, %opt)) };
    return {
        subscriptionId => $sub // '',
        count          => scalar @rows,
        vms            => \@rows,
    };
}

sub walk_software {
    my ($token, $sub, %opt) = @_;
    croak "subscription required" unless defined $sub && length $sub;
    my $items = Azure::Http::get_all_pages(software_url($sub, %opt), $token);
    $items = [] unless ref $items eq 'ARRAY';
    my $vms = Azure::Compute::VM::list_subscription($token, $sub);
    return software_report($sub, $items, $vms, %opt);
}

# Models that match location, resource group, and name. Instance view is
# read only for these. statusOnly omits guest osName and osVersion.
sub oslevel_targets {
    my ($vms, %opt) = @_;
    my @rows;
    for my $vm (@{ $vms // [] }) {
        next unless ref $vm eq 'HASH';
        push @rows, {
            vm            => $vm->{name} // '',
            resourceGroup => Azure::Compute::VM::resource_group_from_id($vm->{id} // ''),
            location      => $vm->{location} // '',
            _vm           => $vm,
        };
    }
    return [ map { $_->{_vm} } @{ _keep(\@rows, %opt) } ];
}

sub walk_oslevel {
    my ($token, $sub, %opt) = @_;
    croak "subscription required" unless defined $sub && length $sub;
    my $vms;
    if (length($opt{rg} // '') && length($opt{name} // '')) {
        $vms = [ Azure::Compute::VM::get($token, $sub, $opt{rg}, $opt{name}) ];
    } elsif (length($opt{rg} // '')) {
        $vms = Azure::Compute::VM::list_rg($token, $sub, $opt{rg});
    } else {
        $vms = Azure::Compute::VM::list_subscription($token, $sub);
    }
    $vms = [] unless ref $vms eq 'ARRAY';
    $vms = oslevel_targets($vms, %opt);
    my @status;
    for my $vm (@$vms) {
        my $rg = Azure::Compute::VM::resource_group_from_id($vm->{id} // '');
        my $name = $vm->{name} // '';
        my $iv = {};
        if (length $rg && length $name) {
            $iv = Azure::Compute::VM::instance_view($token, $sub, $rg, $name);
            $iv = {} unless ref $iv eq 'HASH';
        }
        push @status, {
            id => $vm->{id} // '',
            properties => { instanceView => $iv },
        };
    }
    return oslevel_report($sub, $vms, \@status, %opt);
}

sub _cell {
    my ($v) = @_;
    return (defined $v && length $v) ? $v : '-';
}

sub format_software_text {
    my ($report) = @_;
    $report = {} unless ref $report eq 'HASH';
    my @lines = ('software  ' . ($report->{count} // 0));
    my @rows = map { [
        _cell($_->{vm}),
        _cell($_->{resourceGroup}),
        _cell($_->{location}),
        _cell($_->{software}),
        _cell($_->{version}),
        _cell($_->{vendor}),
        _cell($_->{osPlatform}),
    ] } @{ $report->{software} // [] };
    push @lines, Azure::Text::table_lines(
        header => [qw(VM RG LOCATION SOFTWARE VERSION VENDOR PLATFORM)],
        rows => \@rows,
    );
    return join("\n", @lines) . "\n";
}

sub format_oslevel_text {
    my ($report) = @_;
    $report = {} unless ref $report eq 'HASH';
    my @lines = ('oslevel  ' . ($report->{count} // 0));
    my @rows = map { [
        _cell($_->{vm}),
        _cell($_->{resourceGroup}),
        _cell($_->{location}),
        _cell($_->{osType}),
        _cell($_->{osName}),
        _cell($_->{osVersion}),
        _cell($_->{image}),
    ] } @{ $report->{vms} // [] };
    push @lines, Azure::Text::table_lines(
        header => [qw(VM RG LOCATION TYPE OS VERSION IMAGE)],
        rows => \@rows,
    );
    return join("\n", @lines) . "\n";
}

1;
