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

package Azure::Cost::Rates;
use strict;
use warnings;
use Azure::Cost;
use Azure::Cost::Retail;
use Azure::Compute::VM;

# Retail pay-as-you-go rates. A missing sku, region, size, or used-GiB is a
# gap. These sections stay unpriced because the object never carries the
# meter inputs, or there is no single meter: restore-point, disk-transfer,
# storage-account, blob, asr, rest.

my @PREMIUM_TIER = (
    [4, '1'], [8, '2'], [16, '3'], [32, '4'], [64, '6'], [128, '10'],
    [256, '15'], [512, '20'], [1024, '30'], [2048, '40'], [4096, '50'],
    [8192, '60'], [16384, '70'], [32767, '80'],
);
my @HDD_TIER = (
    [32, '4'], [64, '6'], [128, '10'], [256, '15'], [512, '20'],
    [1024, '30'], [2048, '40'], [4096, '50'], [8192, '60'],
    [16384, '70'], [32767, '80'],
);

my %APPGW = (
    standard_v2 => {
        product  => 'Application Gateway Standard v2',
        fixed    => 'Standard Fixed Cost',
        capacity => 'Standard Capacity Units',
    },
    waf_v2 => {
        product  => 'Application Gateway WAF v2',
        fixed    => 'Standard Fixed Cost',
        capacity => 'Standard Capacity Units',
    },
);

sub _gap {
    my ($reason) = @_;
    return { gap => 1, reason => $reason };
}

sub _detail { return ref $_[0]{detail} eq 'HASH' ? $_[0]{detail} : {}; }
sub _res { return ref $_[0]{resource} eq 'HASH' ? $_[0]{resource} : {}; }

sub _loc {
    my ($c) = @_;
    my $d = _detail($c);
    return $d->{location} if defined $d->{location} && length $d->{location};
    my $loc = _res($c)->{location} // '';
    return $loc;
}

sub _sku_name {
    my ($c) = @_;
    my $d = _detail($c);
    return $d->{sku} if defined $d->{sku} && length $d->{sku};
    my $sku = _res($c)->{sku};
    return $sku if defined $sku && !ref $sku && length $sku;
    return $sku->{name} // '' if ref $sku eq 'HASH';
    return '';
}

sub _tier_label {
    my ($family, $size) = @_;
    my $rows = $family eq 'hdd' ? \@HDD_TIER : \@PREMIUM_TIER;
    if ($family eq 'hdd' && $size <= $rows->[0][0]) {
        return $rows->[0][1];
    }
    return undef if $size < $rows->[0][0];
    for my $row (@$rows) {
        return $row->[1] if $size <= $row->[0];
    }
    return undef;
}

# sku + GiB -> { product, meter } or { gap => 1, reason }.
# Tier bands are the disk size definitions. The price is not in this table.
sub disk_spec {
    my ($sku, $size) = @_;
    return _gap('disk size is required') unless defined $size && "$size" =~ /^\d+$/ && $size > 0;
    return _gap('disk sku is required') unless defined $sku && length $sku;
    my ($product, $prefix, $family);
    if ($sku eq 'Premium_LRS' || $sku eq 'Premium_ZRS') {
        ($product, $prefix, $family) = ('Premium SSD Managed Disks', 'P', 'premium');
    } elsif ($sku eq 'StandardSSD_LRS' || $sku eq 'StandardSSD_ZRS') {
        ($product, $prefix, $family) = ('Standard SSD Managed Disks', 'E', 'premium');
    } elsif ($sku eq 'Standard_LRS' || $sku eq 'Standard_ZRS') {
        ($product, $prefix, $family) = ('Standard HDD Managed Disks', 'S', 'hdd');
    } elsif ($sku =~ /Ultra/i || $sku =~ /V2/i) {
        return _gap("disk sku $sku has no tier price in this catalog");
    } else {
        return _gap("disk sku $sku has no tier price in this catalog");
    }
    my $label = _tier_label($family, $size + 0);
    if (!defined $label) {
        return _gap('disk size is outside the tier table') if $size > 32767;
        return _gap('disk size is below the smallest tier');
    }
    my $red = $sku =~ /_ZRS\z/ ? 'ZRS' : 'LRS';
    return { product => $product, meter => "$prefix$label $red Disk" };
}

sub snapshot_spec {
    my ($sku) = @_;
    return _gap('snapshot sku is required') unless defined $sku && length $sku;
    my ($product, $meter);
    if ($sku eq 'Premium_LRS') {
        ($product, $meter) = ('Premium SSD Managed Disks', 'LRS Snapshots');
    } elsif ($sku eq 'Premium_ZRS') {
        ($product, $meter) = ('Premium SSD Managed Disks', 'ZRS Snapshots');
    } elsif ($sku eq 'Standard_LRS') {
        ($product, $meter) = ('Standard HDD Managed Disks', 'LRS Snapshots');
    } elsif ($sku eq 'Standard_ZRS') {
        ($product, $meter) = ('Standard HDD Managed Disks', 'ZRS Snapshots');
    } elsif ($sku eq 'StandardSSD_LRS') {
        ($product, $meter) = ('Standard SSD Managed Disks', 'Snapshots LRS Snapshots');
    } elsif ($sku eq 'StandardSSD_ZRS') {
        ($product, $meter) = ('Standard SSD Managed Disks', 'Snapshots ZRS Snapshots');
    } else {
        return _gap("snapshot sku $sku has no meter in this catalog");
    }
    return { product => $product, meter => $meter };
}

sub public_ip_meter {
    my ($sku, $alloc) = @_;
    $alloc //= '';
    return _gap('public IP sku is required') unless defined $sku && length $sku;
    if ($sku eq 'Standard') {
        return _gap('Standard public IP allocation must be Static')
            if length $alloc && $alloc ne 'Static';
        return { meter => 'Standard IPv4 Static Public IP' };
    }
    if ($sku eq 'Basic') {
        $alloc = 'Dynamic' unless length $alloc;
        return { meter => 'Basic IPv4 Static Public IP' } if $alloc eq 'Static';
        return { meter => 'Basic IPv4 Dynamic Public IP' } if $alloc eq 'Dynamic';
        return _gap("public IP allocation $alloc has no meter");
    }
    if ($sku eq 'Global') {
        return { meter => 'Global IPv4 Static Public IP' };
    }
    return _gap("public IP sku $sku has no meter");
}

sub _filter_gap {
    my ($err) = @_;
    $err =~ s/\s+at\s+\S+\s+line\s+\d+\.?\s*\z//;
    $err =~ s/\s+\z//;
    return _gap($err);
}

sub _lookup {
    my (%o) = @_;
    my %eq = %{ $o{eq} // {} };
    $eq{priceType} = 'Consumption';
    my $filter = eval { Azure::Cost::Retail::eq_filter(%eq) };
    return _filter_gap($@) if $@;
    my $got = Azure::Cost::Retail::meter(
        filter   => $filter,
        match    => $o{match},
        quantity => $o{quantity},
        note     => $o{note},
        none     => $o{none},
    );
    if ($got->{gap} && $got->{empty} && $o{global}) {
        delete $eq{armRegionName};
        $eq{armRegionName} = 'Global';
        my $gfilter = eval { Azure::Cost::Retail::eq_filter(%eq) };
        return _filter_gap($@) if $@;
        $got = Azure::Cost::Retail::meter(
            filter   => $gfilter,
            match    => $o{match},
            quantity => $o{quantity},
            note     => $o{note},
            none     => $o{none},
        );
        if (!$got->{gap}) {
            $got->{note} = ($got->{note} // '') . ' Retail lists this meter as Global.';
        }
    }
    return $got;
}

sub _vm_size {
    my ($c) = @_;
    my $d = _detail($c);
    return $d->{size} if defined $d->{size} && length $d->{size};
    my $hw = _res($c)->{properties}{hardwareProfile}{vmSize} // '';
    return $hw if length $hw;
    my $sku = _sku_name($c);
    return $sku if $sku =~ /\AStandard_/;
    return '';
}

sub _power {
    my ($c) = @_;
    my $d = _detail($c);
    my $flag = lc($d->{power} // '');
    return 'deallocated' if $flag eq 'deallocated';
    return 'running' if $flag eq 'running' || $flag eq 'stopped';
    my $statuses = _res($c)->{properties}{instanceView}{statuses} // [];
    return '' unless ref $statuses eq 'ARRAY';
    for my $s (@$statuses) {
        next unless ref $s eq 'HASH';
        my $code = $s->{code} // '';
        return 'deallocated' if $code eq 'PowerState/deallocated';
        return 'running' if $code eq 'PowerState/running' || $code eq 'PowerState/stopped';
    }
    return '';
}

sub _linux_row {
    my ($row) = @_;
    my $product = $row->{productName} // '';
    my $meter = $row->{meterName} // '';
    my $sku = $row->{skuName} // '';
    return 0 if $product =~ /Windows|Cloud Services/i;
    return 0 if "$meter $sku" =~ /Spot|Low Priority/i;
    return ($row->{unitOfMeasure} // '') eq '1 Hour';
}

sub _price_vm {
    my ($c) = @_;
    my $os = _detail($c)->{os_type} // _res($c)->{properties}{storageProfile}{osDisk}{osType} // '';
    return _gap('Windows VM is not priced') if $os =~ /Windows/i;
    my $size = _vm_size($c);
    if (!length $size && ($c->{action} // '') eq 'add') {
        $size = $Azure::Compute::VM::DEFAULT_SIZE;
    }
    my $loc = _loc($c);
    return _gap('vm size is required') unless length $size;
    return _gap('vm location is required') unless length $loc;
    return _gap('spot and low-priority sizes are not priced') if $size =~ /Spot|Low Priority|_Promo/i;
    if (_power($c) eq 'deallocated') {
        return {
            meter => 'none', quantity => 1, usd_per_hour => 0, source => 'none',
            note => 'VM is deallocated, so compute is not billed.',
        };
    }
    my $note = 'Linux pay-as-you-go.';
    if (_power($c) eq 'running') {
        $note .= ' Allocated.';
    } else {
        $note .= ' Counted as allocated because this object has no power state.';
    }
    return _lookup(
        eq => {
            serviceName   => 'Virtual Machines',
            armRegionName => $loc,
            armSkuName    => $size,
        },
        match => \&_linux_row,
        note  => $note,
        none  => "retail returned no Linux meter for $size in $loc",
    );
}

sub price_public_ip {
    my ($c) = @_;
    my $ver = _detail($c)->{version} // _res($c)->{properties}{publicIPAddressVersion} // '';
    return _gap('IPv6 public IP is not priced') if $ver =~ /v6/i;
    my $sku = _sku_name($c);
    my $alloc = _detail($c)->{allocation} // _res($c)->{properties}{publicIPAllocationMethod} // '';
    if (!length $sku && ($c->{action} // '') eq 'add') {
        $sku = 'Standard';
        $alloc = 'Static' unless length $alloc;
    }
    my $spec = public_ip_meter($sku, $alloc);
    return $spec if $spec->{gap};
    my $loc = _loc($c);
    return _gap('public IP location is required') unless length $loc;
    return _lookup(
        eq => {
            serviceName   => 'Virtual Network',
            productName   => 'IP Addresses',
            meterName     => $spec->{meter},
            armRegionName => $loc,
        },
        none => "retail returned no meter for $spec->{meter} in $loc",
    );
}

sub price_vm {
    my ($c) = @_;
    return _price_vm($c);
}

sub price_vm_power {
    my ($c) = @_;
    my $action = $c->{action} // '';
    if ($action eq 'restart') {
        return _gap('restart does not read power state, so the run-rate change is unknown');
    }
    my $row = _price_vm($c);
    return $row if $row->{gap};
    if ($action eq 'stop') {
        $row->{note} = 'stop leaves the VM allocated, so this rate does not change the bill. ' . ($row->{note} // '');
    } elsif ($action eq 'deallocate' || $action eq 'shutdown') {
        $row->{note} = 'deallocate releases compute. ' . ($row->{note} // '');
    } elsif ($action eq 'start') {
        $row->{note} = 'start allocates compute. ' . ($row->{note} // '');
    }
    return $row;
}

sub _disk_size {
    my ($c) = @_;
    my $d = _detail($c);
    return $d->{size_gb} + 0 if defined $d->{size_gb} && "$d->{size_gb}" =~ /^\d+$/ && $d->{size_gb} > 0;
    my $gb = _res($c)->{properties}{diskSizeGB};
    return $gb + 0 if defined $gb && "$gb" =~ /^\d+$/ && $gb > 0;
    my $bytes = $d->{upload_bytes};
    if (defined $bytes && "$bytes" =~ /^\d+$/ && $bytes > 0) {
        return int(($bytes + 1073741824 - 1) / 1073741824);
    }
    return undef;
}

sub _disk_sku {
    my ($c) = @_;
    my $sku = _sku_name($c);
    return $sku if length $sku;
    my $d = _detail($c);
    return '' if length($d->{source} // '');
    my $action = $c->{action} // '';
    if ($action eq 'add') {
        my $sized = (defined $d->{size_gb} && length "$d->{size_gb}")
            || (defined $d->{upload_bytes} && length "$d->{upload_bytes}");
        return 'Standard_LRS' if $sized;
    }
    return '';
}

sub price_disk {
    my ($c) = @_;
    my $spec = disk_spec(_disk_sku($c), _disk_size($c));
    return $spec if $spec->{gap};
    my $loc = _loc($c);
    return _gap('disk location is required') unless length $loc;
    return _lookup(
        eq => {
            serviceName   => 'Storage',
            productName   => $spec->{product},
            meterName     => $spec->{meter},
            armRegionName => $loc,
        },
        none => "retail returned no meter for $spec->{meter} in $loc",
    );
}

sub _used_gib {
    my ($c) = @_;
    my $d = _detail($c);
    if (defined $d->{used_gib} && "$d->{used_gib}" =~ /\A\d+(?:\.\d+)?\z/) {
        return $d->{used_gib} + 0;
    }
    my $b = _res($c)->{properties}{usedSizeBytes};
    if (defined $b && "$b" =~ /^\d+$/) {
        return $b / 1073741824;
    }
    return undef;
}

sub price_snapshot {
    my ($c) = @_;
    my $used = _used_gib($c);
    return _gap('snapshot used GiB is not on this object') unless defined $used;
    if ($used == 0) {
        return {
            meter => 'none', quantity => 0, usd_per_hour => 0, source => 'none',
            note => 'snapshot used GiB is 0.',
        };
    }
    my $spec = snapshot_spec(_sku_name($c));
    return $spec if $spec->{gap};
    my $loc = _loc($c);
    return _gap('snapshot location is required') unless length $loc;
    return _lookup(
        eq => {
            serviceName   => 'Storage',
            productName   => $spec->{product},
            meterName     => $spec->{meter},
            armRegionName => $loc,
        },
        quantity => $used,
        none     => "retail returned no meter for $spec->{meter} in $loc",
    );
}

sub price_lb {
    my ($c) = @_;
    my $sku = _sku_name($c);
    return _gap('load balancer sku is required') unless length $sku;
    if ($sku eq 'Basic') {
        return {
            meter => 'none', quantity => 1, usd_per_hour => 0, source => 'none',
            note => 'Basic load balancer has no meter.',
        };
    }
    return _gap('gateway load balancer is not priced') if $sku eq 'Gateway';
    return _gap("load balancer sku $sku has no meter") if $sku ne 'Standard';
    my $loc = _loc($c);
    return _gap('load balancer location is required') unless length $loc;
    my $row = _lookup(
        eq => {
            serviceName => 'Load Balancer',
            productName => 'Load Balancer',
            meterName   => 'Standard Included LB Rules and Outbound Rules',
            armRegionName => $loc,
        },
        global => 1,
        none => 'retail returned no meter for Standard Included LB Rules and Outbound Rules',
    );
    return $row if $row->{gap};
    return (
        $row,
        _gap('load balancer data processed and extra rules are not on this object'),
    );
}

sub price_nat {
    my ($c) = @_;
    my $loc = _loc($c);
    return _gap('NAT gateway location is required') unless length $loc;
    my $row = _lookup(
        eq => {
            productName   => 'NAT Gateway',
            meterName     => 'Standard Gateway',
            armRegionName => $loc,
        },
        global => 1,
        none => 'retail returned no meter for NAT Gateway Standard Gateway',
    );
    return $row if $row->{gap};
    return (
        $row,
        _gap('NAT gateway data processed is not on this object'),
    );
}

sub price_private_endpoint {
    my ($c) = @_;
    my $loc = _loc($c);
    return _gap('private endpoint location is required') unless length $loc;
    my $row = _lookup(
        eq => {
            serviceName   => 'Virtual Network',
            productName   => 'Virtual Network Private Link',
            meterName     => 'Standard Private Endpoint',
            armRegionName => 'Global',
        },
        note => 'Standard private endpoint hourly meter. Retail lists this meter as Global.',
        none => 'retail returned no meter for Standard Private Endpoint',
    );
    return $row if $row->{gap};
    return (
        $row,
        _gap('private endpoint data processed is not on this object'),
    );
}

sub _capacity {
    my ($c) = @_;
    my $d = _detail($c);
    return $d->{capacity} + 0 if defined $d->{capacity} && "$d->{capacity}" =~ /^\d+$/ && $d->{capacity} > 0;
    my $sku = _res($c)->{sku};
    my $cap = ref $sku eq 'HASH' ? $sku->{capacity} : undef;
    $cap = _res($c)->{properties}{sku}{capacity}
        if (!defined $cap || "$cap" !~ /^\d+$/) && ref _res($c)->{properties}{sku} eq 'HASH';
    return $cap + 0 if defined $cap && "$cap" =~ /^\d+$/ && $cap > 0;
    return undef;
}

sub price_appgw {
    my ($c) = @_;
    my $sku = lc _sku_name($c);
    $sku =~ s/-/_/g;
    return _gap('application gateway sku is required') unless length $sku;
    my $spec = $APPGW{$sku};
    return _gap("application gateway sku $sku has no rate selection") unless $spec;
    my $loc = _loc($c);
    return _gap('application gateway location is required') unless length $loc;
    my $fixed = _lookup(
        eq => {
            productName   => $spec->{product},
            meterName     => $spec->{fixed},
            armRegionName => $loc,
        },
        none => "retail returned no meter for $spec->{fixed} in $loc",
    );
    return $fixed if $fixed->{gap};
    my $cap = _capacity($c);
    my @rows = ($fixed);
    if (defined $cap) {
        my $unit = _lookup(
            eq => {
                productName   => $spec->{product},
                meterName     => $spec->{capacity},
                armRegionName => $loc,
            },
            quantity => $cap,
            none => "retail returned no meter for $spec->{capacity} in $loc",
        );
        return $unit if $unit->{gap};
        push @rows, $unit;
    } else {
        push @rows, _gap('application gateway capacity units are not on this object');
    }
    push @rows, _gap('application gateway data processed is not priced');
    return @rows;
}

sub install {
    Azure::Cost::register('public-ip', \&price_public_ip);
    Azure::Cost::register('vm', \&price_vm);
    Azure::Cost::register('vm-power', \&price_vm_power);
    Azure::Cost::register('disk', \&price_disk);
    Azure::Cost::register('snapshot', \&price_snapshot);
    Azure::Cost::register('lb', \&price_lb);
    Azure::Cost::register('nat', \&price_nat);
    Azure::Cost::register('private-endpoint', \&price_private_endpoint);
    Azure::Cost::register('appgw', \&price_appgw);
    return 1;
}

1;
