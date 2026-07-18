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

package Azure::Diff::VM;
use strict;
use warnings;
use JSON qw(to_json decode_json);
use Carp qw(croak);
use Azure::Network::NIC;
use Azure::Text;
use Azure::Diff::NSG ();    # pair_key_for, load_name_map_file, parse_map_args

# ---------------------------------------------------------------------------
# Normalize / fingerprints
# ---------------------------------------------------------------------------

sub _basename {
    my ($id) = @_;
    return Azure::Network::NIC::basename_from_id($id // '');
}

sub _boolish {
    my ($v) = @_;
    return 0 unless defined $v;
    return $v ? 1 : 0 if !ref $v;
    return 0;
}

sub _canon_json {
    my ($href) = @_;
    return to_json($href, { canonical => 1, utf8 => 1 });
}

sub _box {
    my ($v) = @_;
    return $v if ref $v;
    return { _ => $v };
}

sub normalize_ipconfig {
    my ($ipc) = @_;
    return undef unless $ipc && ref $ipc eq 'HASH';
    my $p = $ipc->{properties} // {};
    my $subnet = '';
    if (ref $p->{subnet} eq 'HASH') {
        $subnet = _basename($p->{subnet}{id});
    }
    my $pip = '';
    if (ref $p->{publicIPAddress} eq 'HASH') {
        $pip = _basename($p->{publicIPAddress}{id});
    }
    return {
        name                       => $ipc->{name} // '',
        primary                    => _boolish($p->{primary}),
        privateIPAddress           => $p->{privateIPAddress} // '',
        privateIPAllocationMethod  => $p->{privateIPAllocationMethod} // '',
        privateIPAddressVersion    => $p->{privateIPAddressVersion} // '',
        subnet                     => $subnet,
        publicIP                   => $pip,
    };
}

sub normalize_nic {
    my ($nic, %opt) = @_;
    return undef unless $nic && ref $nic eq 'HASH';
    my $p = $nic->{properties} // {};
    my $nsg = '';
    if (ref $p->{networkSecurityGroup} eq 'HASH') {
        $nsg = _basename($p->{networkSecurityGroup}{id});
    }
    my @ipcs;
    for my $raw (@{ $p->{ipConfigurations} // [] }) {
        my $n = normalize_ipconfig($raw);
        push @ipcs, $n if $n;
    }
    @ipcs = sort {
        ($b->{primary} <=> $a->{primary})
          || (($a->{name} // '') cmp ($b->{name} // ''))
    } @ipcs;

    my $out = {
        name                         => $nic->{name} // '',
        primary                      => _boolish($p->{primary}),
        enableIPForwarding           => _boolish($p->{enableIPForwarding}),
        enableAcceleratedNetworking  => _boolish($p->{enableAcceleratedNetworking}),
        networkSecurityGroup         => $nsg,
        ipConfigurations             => \@ipcs,
    };
    unless ($opt{ignore_mac}) {
        my $mac = $p->{macAddress} // '';
        $mac = uc $mac;
        $mac =~ s/[:-]//g;    # compare 000D3A… form; display keeps original below
        $out->{macAddress}        = $p->{macAddress} // '';
        $out->{macAddress_canon}  = $mac;
    }
    unless ($opt{ignore_private_ip}) {
        # private IPs already in ipConfigurations; flag only for field list control
    }
    if ($opt{ignore_private_ip}) {
        for my $ipc (@{ $out->{ipConfigurations} }) {
            delete $ipc->{privateIPAddress};
        }
    }
    return $out;
}

sub normalize_os_disk {
    my ($od) = @_;
    return undef unless $od && ref $od eq 'HASH';
    my $md = $od->{managedDisk} // {};
    # omit disk resource name — usually mirrors VM name / region, not DR intent
    return {
        osType             => $od->{osType} // '',
        caching            => $od->{caching} // '',
        createOption       => $od->{createOption} // '',
        diskSizeGB         => $od->{diskSizeGB} // '',
        storageAccountType => $md->{storageAccountType} // '',
    };
}

sub normalize_data_disk {
    my ($dd) = @_;
    return undef unless $dd && ref $dd eq 'HASH';
    my $md = $dd->{managedDisk} // {};
    # omit data-disk name; keep lun as identity
    return {
        lun                => $dd->{lun} // '',
        caching            => $dd->{caching} // '',
        createOption       => $dd->{createOption} // '',
        diskSizeGB         => $dd->{diskSizeGB} // '',
        storageAccountType => $md->{storageAccountType} // '',
    };
}

sub normalize_image {
    my ($ref) = @_;
    return undef unless $ref && ref $ref eq 'HASH';
    return {
        publisher => $ref->{publisher} // '',
        offer     => $ref->{offer} // '',
        sku       => $ref->{sku} // '',
        version   => $ref->{version} // '',
    };
}

# Expects VM optionally enriched with _nics (full NIC resources).
sub normalize_vm {
    my ($vm, %opt) = @_;
    return undef unless $vm && ref $vm eq 'HASH';
    my $props = $vm->{properties} // {};
    my $hw    = $props->{hardwareProfile} // {};
    my $stor  = $props->{storageProfile} // {};
    my @nics;
    my $raw_nics = $vm->{_nics};
    if (ref $raw_nics eq 'ARRAY' && @$raw_nics) {
        for my $n (@$raw_nics) {
            my $nn = normalize_nic($n, %opt);
            push @nics, $nn if $nn;
        }
    } else {
        # Fall back to profile stubs (no MAC/IP without enrich).
        for my $stub (@{ $props->{networkProfile}{networkInterfaces} // [] }) {
            next unless ref $stub eq 'HASH';
            my $primary = 0;
            if (ref $stub->{properties} eq 'HASH') {
                $primary = _boolish($stub->{properties}{primary});
            }
            push @nics, {
                name    => _basename($stub->{id}),
                primary => $primary,
                ( $opt{ignore_mac} ? () : ( macAddress => '', macAddress_canon => '' ) ),
                enableIPForwarding          => 0,
                enableAcceleratedNetworking => 0,
                networkSecurityGroup        => '',
                ipConfigurations            => [],
            };
        }
    }
    @nics = sort {
        ($b->{primary} <=> $a->{primary})
          || (($a->{name} // '') cmp ($b->{name} // ''))
    } @nics;

    my @data;
    for my $raw (@{ $stor->{dataDisks} // [] }) {
        my $d = normalize_data_disk($raw);
        push @data, $d if $d;
    }
    @data = sort {
        (($a->{lun} // 0) <=> ($b->{lun} // 0))
          || (($a->{name} // '') cmp ($b->{name} // ''))
    } @data;

    my $zones = $vm->{zones} // [];
    $zones = [] unless ref $zones eq 'ARRAY';
    my @zones = sort @$zones;

    my $out = {
        name                   => $vm->{name} // '',
        location               => $vm->{location} // '',
        vmSize                 => $hw->{vmSize} // '',
        zones                  => \@zones,
        licenseType            => $props->{licenseType} // '',
        priority               => $props->{priority} // '',
        evictionPolicy         => $props->{evictionPolicy} // '',
        availabilitySet        => _basename(($props->{availabilitySet} // {})->{id}),
        proximityPlacementGroup => _basename(($props->{proximityPlacementGroup} // {})->{id}),
        osDisk                 => normalize_os_disk($stor->{osDisk}) // {},
        dataDisks              => \@data,
        imageReference         => normalize_image($stor->{imageReference}) // {},
        nics                   => \@nics,
    };

    if ($opt{keep_tags} && ref $vm->{tags} eq 'HASH') {
        $out->{tags} = $vm->{tags};
    }
    return $out;
}

sub fingerprint {
    my ($norm) = @_;
    return '' unless $norm && ref $norm eq 'HASH';
    my %copy = %$norm;
    delete $copy{name};
    delete $copy{location};
    # macAddress kept as display; equality uses macAddress_canon only
    if (ref $copy{nics} eq 'ARRAY') {
        $copy{nics} = [
            map {
                my %n = %$_;
                delete $n{macAddress};    # display form; canon remains if present
                delete $n{name};          # NIC resource names often region-prefixed
                \%n
            } @{ $copy{nics} }
        ];
    }
    return _canon_json(\%copy);
}

# ---------------------------------------------------------------------------
# Field diffs
# ---------------------------------------------------------------------------

sub field_diff {
    my ($l, $r, @fields) = @_;
    return {} unless $l && $r;
    my %d;
    for my $f (@fields) {
        next unless exists $l->{$f} || exists $r->{$f};
        my $jl = _canon_json(_box($l->{$f}));
        my $jr = _canon_json(_box($r->{$f}));
        next if $jl eq $jr;
        $d{$f} = { left => $l->{$f}, right => $r->{$f} };
    }
    return \%d;
}

sub _fmt_val {
    my ($v) = @_;
    return 'null' unless defined $v;
    return join(',', @$v) if ref $v eq 'ARRAY';
    return _canon_json($v) if ref $v eq 'HASH';
    return "$v";
}

# ---------------------------------------------------------------------------
# NIC pairing within a VM pair (primary first, then name)
# ---------------------------------------------------------------------------

sub compare_nics {
    my ($lnics, $rnics, %opt) = @_;
    $lnics = [] unless ref $lnics eq 'ARRAY';
    $rnics = [] unless ref $rnics eq 'ARRAY';

    my @L = @$lnics;
    my @R = @$rnics;
    my $n = @L > @R ? scalar @L : scalar @R;

    my @only_left;
    my @only_right;
    my @diff;
    my @diff_lines;
    my $matched = 0;

    for my $i (0 .. $n - 1) {
        my $l = $i < @L ? $L[$i] : undef;
        my $r = $i < @R ? $R[$i] : undef;
        if ($l && !$r) {
            push @only_left, $l;
            push @diff_lines, '- nic ' . _format_nic_line($l, %opt);
            next;
        }
        if ($r && !$l) {
            push @only_right, $r;
            push @diff_lines, '+ nic ' . _format_nic_line($r, %opt);
            next;
        }
        my @fields = qw(
            primary enableIPForwarding enableAcceleratedNetworking
            networkSecurityGroup ipConfigurations
        );
        push @fields, 'macAddress_canon' unless $opt{ignore_mac};
        # Compare display mac when canon path used
        my $fd = field_diff($l, $r, @fields);
        # Also surface human macAddress if canon differs
        if (exists $fd->{macAddress_canon}) {
            $fd->{macAddress} = {
                left  => $l->{macAddress} // '',
                right => $r->{macAddress} // '',
            };
            delete $fd->{macAddress_canon};
        }
        if (%$fd) {
            push @diff, {
                left_name  => $l->{name},
                right_name => $r->{name},
                left       => $l,
                right      => $r,
                field_diff => $fd,
            };
            push @diff_lines, sprintf('~ nic %s => %s', $l->{name} // '?', $r->{name} // '?');
            push @diff_lines, '- ' . _format_nic_line($l, %opt);
            push @diff_lines, '+ ' . _format_nic_line($r, %opt);
            for my $f (sort keys %$fd) {
                if ($f eq 'ipConfigurations') {
                    push @diff_lines, @{ _ipconfig_diff_lines($l->{ipConfigurations}, $r->{ipConfigurations}) };
                } else {
                    push @diff_lines, sprintf('  @@ %s: %s => %s',
                        $f, _fmt_val($fd->{$f}{left}), _fmt_val($fd->{$f}{right}));
                }
            }
        } else {
            $matched++;
            if ($opt{show_equal_nics}) {
                push @diff_lines, '  nic ' . _format_nic_line($l, %opt);
            }
        }
    }

    return {
        only_left  => \@only_left,
        only_right => \@only_right,
        nics_diff  => \@diff,
        matched    => $matched,
        equal      => !@only_left && !@only_right && !@diff,
        diff_lines => \@diff_lines,
    };
}

sub _ipconfig_diff_lines {
    my ($L, $R) = @_;
    $L = [] unless ref $L eq 'ARRAY';
    $R = [] unless ref $R eq 'ARRAY';
    my @lines;
    my $n = @$L > @$R ? scalar @$L : scalar @$R;
    for my $i (0 .. $n - 1) {
        my $l = $i < @$L ? $L->[$i] : undef;
        my $r = $i < @$R ? $R->[$i] : undef;
        if ($l && !$r) {
            push @lines, '  - ip ' . _format_ipc_line($l);
            next;
        }
        if ($r && !$l) {
            push @lines, '  + ip ' . _format_ipc_line($r);
            next;
        }
        my $fd = field_diff($l, $r, qw(
            primary privateIPAddress privateIPAllocationMethod
            privateIPAddressVersion subnet publicIP
        ));
        if (%$fd) {
            push @lines, sprintf('  ~ ip %s => %s', $l->{name} // '?', $r->{name} // '?');
            for my $f (sort keys %$fd) {
                push @lines, sprintf('    @@ %s: %s => %s',
                    $f, _fmt_val($fd->{$f}{left}), _fmt_val($fd->{$f}{right}));
            }
        }
    }
    return \@lines;
}

sub _format_nic_line {
    my ($n, %opt) = @_;
    return '(undef)' unless $n;
    my $mac = $opt{ignore_mac} ? '-' : ($n->{macAddress} // '');
    $mac = '-' if !defined $mac || $mac eq '';
    my $pri = $n->{primary} ? 'primary' : 'secondary';
    my $ips = join(',', map {
        my $ip = $_->{privateIPAddress} // '';
        $ip = '?' unless length $ip;
        $ip
    } @{ $n->{ipConfigurations} // [] }) || '-';
    my $nsg = $n->{networkSecurityGroup} // '';
    $nsg = '-' unless length $nsg;
    return sprintf('%s (%s) mac=%s ip=%s nsg=%s accel=%s fwd=%s',
        $n->{name} // '?',
        $pri,
        $mac,
        $ips,
        $nsg,
        $n->{enableAcceleratedNetworking} ? '1' : '0',
        $n->{enableIPForwarding} ? '1' : '0',
    );
}

sub _format_ipc_line {
    my ($i) = @_;
    return '(undef)' unless $i;
    return sprintf('%s primary=%s ip=%s alloc=%s subnet=%s pip=%s',
        $i->{name} // '?',
        $i->{primary} ? '1' : '0',
        $i->{privateIPAddress} // '',
        $i->{privateIPAllocationMethod} // '',
        $i->{subnet} // '',
        $i->{publicIP} // '',
    );
}

# ---------------------------------------------------------------------------
# VM pair compare
# ---------------------------------------------------------------------------

sub compare_vms {
    my ($left_vm, $right_vm, %opt) = @_;
    croak "left vm required"  unless $left_vm  && ref $left_vm  eq 'HASH';
    croak "right vm required" unless $right_vm && ref $right_vm eq 'HASH';

    my $L = normalize_vm($left_vm, %opt);
    my $R = normalize_vm($right_vm, %opt);

    my @top_fields = qw(
        vmSize zones licenseType priority evictionPolicy
        availabilitySet proximityPlacementGroup
        osDisk dataDisks imageReference
    );
    push @top_fields, 'tags' if $opt{keep_tags};

    my $top_fd = field_diff($L, $R, @top_fields);
    my $nic_cmp = compare_nics($L->{nics}, $R->{nics}, %opt);

    my @diff_lines;
    for my $f (sort keys %$top_fd) {
        push @diff_lines, sprintf('@@ %s: %s => %s',
            $f, _fmt_val($top_fd->{$f}{left}), _fmt_val($top_fd->{$f}{right}));
    }
    push @diff_lines, @{ $nic_cmp->{diff_lines} // [] };

    my $equal = !%$top_fd && $nic_cmp->{equal};

    return {
        left_name      => $left_vm->{name},
        right_name     => $right_vm->{name},
        left_location  => $left_vm->{location},
        right_location => $right_vm->{location},
        pair_key       => $opt{pair_key},
        left           => $L,
        right          => $R,
        field_diff     => $top_fd,
        nics           => $nic_cmp,
        equal          => $equal ? 1 : 0,
        diff_lines     => \@diff_lines,
    };
}

# ---------------------------------------------------------------------------
# Region compare (pairing mirrors Diff::NSG)
# ---------------------------------------------------------------------------

sub pair_key_for {
    return Azure::Diff::NSG::pair_key_for(@_);
}

sub index_by_pair_key {
    my ($list, %opt) = @_;
    my %by;
    my @dups;
    for my $vm (@{ $list // [] }) {
        next unless $vm && ref $vm eq 'HASH';
        my $key = pair_key_for($vm->{name}, %opt);
        if (exists $by{$key}) {
            push @dups, { key => $key, names => [ $by{$key}{name}, $vm->{name} ] };
        }
        $by{$key} = $vm;
    }
    return (\%by, \@dups);
}

sub compare_regions {
    my ($left_list, $right_list, %opt) = @_;
    $left_list  = [] unless ref $left_list  eq 'ARRAY';
    $right_list = [] unless ref $right_list eq 'ARRAY';

    my ($l_idx, $l_dups) = index_by_pair_key($left_list,  %opt, side => 'left');
    my ($r_idx, $r_dups) = index_by_pair_key($right_list, %opt, side => 'right');

    my @only_left_keys  = sort grep { !exists $r_idx->{$_} } keys %$l_idx;
    my @only_right_keys = sort grep { !exists $l_idx->{$_} } keys %$r_idx;

    my @only_left  = map { $l_idx->{$_}{name} } @only_left_keys;
    my @only_right = map { $r_idx->{$_}{name} } @only_right_keys;

    my @pairs;
    for my $key (sort keys %$l_idx) {
        next unless exists $r_idx->{$key};
        push @pairs, compare_vms(
            $l_idx->{$key},
            $r_idx->{$key},
            %opt,
            pair_key => $key,
        );
    }

    my %summary = (
        left_count    => scalar keys %$l_idx,
        right_count   => scalar keys %$r_idx,
        paired        => scalar @pairs,
        equal_pairs   => scalar(grep { $_->{equal} } @pairs),
        unequal_pairs => scalar(grep { !$_->{equal} } @pairs),
    );

    return {
        only_left_vms  => \@only_left,
        only_right_vms => \@only_right,
        comparisons    => \@pairs,
        pair_duplicates => {
            left  => $l_dups,
            right => $r_dups,
        },
        pairing => {
            left_prefix  => $opt{left_prefix},
            right_prefix => $opt{right_prefix},
            name_map     => $opt{name_map},
            ignore_mac        => $opt{ignore_mac} ? 1 : 0,
            ignore_private_ip => $opt{ignore_private_ip} ? 1 : 0,
        },
        summary => \%summary,
    };
}

sub format_text_report {
    my ($result, %opt) = @_;
    my @out;
    if ($result->{comparisons}) {
        push @out, 'VM region compare';
        my @meta = (
            [ 'sub',        $result->{subscriptionId} // '?' ],
            [ 'left',       $result->{left_location} // '?' ],
            [ 'right',      $result->{right_location} // '?' ],
            [ 'paired',     $result->{summary}{paired} // 0 ],
            [ 'equal',      $result->{summary}{equal_pairs} // 0 ],
            [ 'unequal',    $result->{summary}{unequal_pairs} // 0 ],
            [ 'only_left',  scalar @{ $result->{only_left_vms} // [] } ],
            [ 'only_right', scalar @{ $result->{only_right_vms} // [] } ],
        );
        my $pair = $result->{pairing} // {};
        if ($pair->{ignore_mac} || $pair->{ignore_private_ip}) {
            push @meta,
                [ 'ignore_mac',        $pair->{ignore_mac} ? '1' : '0' ],
                [ 'ignore_private_ip', $pair->{ignore_private_ip} ? '1' : '0' ];
        }
        push @out, Azure::Text::table_lines(rows => \@meta, underline => 0);
        if (@{ $result->{only_left_vms} // [] }) {
            push @out, 'only left VMs: ' . join(', ', @{ $result->{only_left_vms} });
        }
        if (@{ $result->{only_right_vms} // [] }) {
            push @out, 'only right VMs: ' . join(', ', @{ $result->{only_right_vms} });
        }
        my @prows;
        for my $c (@{ $result->{comparisons} }) {
            push @prows, [
                $c->{pair_key} // $c->{left_name} // '?',
                $c->{equal} ? 'EQUAL' : 'DIFF',
                $c->{left_name} // '',
                $c->{right_name} // '',
                $c->{left_location} // '',
                $c->{right_location} // '',
            ];
        }
        if (@prows) {
            push @out, '';
            push @out, 'pairs';
            push @out, Azure::Text::table_lines(
                header => [qw(PAIR STATUS LEFT RIGHT LEFT_LOC RIGHT_LOC)],
                rows   => \@prows,
            );
        }
        push @out, '';
        for my $c (@{ $result->{comparisons} }) {
            push @out, _format_pair_text($c, %opt);
            push @out, '';
        }
    } else {
        push @out, _format_pair_text($result, %opt);
    }
    return join("\n", @out) . "\n";
}

sub _format_pair_text {
    my ($c, %opt) = @_;
    my @out;
    my $eq = $c->{equal} ? 'EQUAL' : 'DIFF';
    push @out, Azure::Text::table_lines(
        rows => [
            [ 'pair',   $c->{pair_key} // $c->{left_name} // '?' ],
            [ 'status', $eq ],
            [ 'left',   sprintf('%s @ %s', $c->{left_name} // '', $c->{left_location} // '') ],
            [ 'right',  sprintf('%s @ %s', $c->{right_name} // '', $c->{right_location} // '') ],
        ],
        underline => 0,
    );
    if ($c->{equal} && !($opt{show_equal} // 0)) {
        push @out, '  (no differences)';
    } else {
        # Align top-level @@ field lines as FIELD / LEFT / RIGHT when possible
        my @field_rows;
        my @other;
        for my $line (@{ $c->{diff_lines} // [] }) {
            if ($line =~ /^@@\s+(\S+):\s+(.*?)\s+=>\s+(.*)$/) {
                push @field_rows, [ $1, $2, $3 ];
            } else {
                push @other, $line;
            }
        }
        if (@field_rows) {
            push @out, Azure::Text::table_lines(
                header => [qw(FIELD LEFT RIGHT)],
                rows   => \@field_rows,
            );
        }
        push @out, @other if @other;
    }
    return join("\n", @out);
}

sub load_name_map_file {
    return Azure::Diff::NSG::load_name_map_file(@_);
}

sub parse_map_args {
    return Azure::Diff::NSG::parse_map_args(@_);
}

1;
