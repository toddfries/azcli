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
use Azure::Arm;
use Azure::Network::NIC;
use Azure::Text;
use Carp qw(croak);
use URI;
use Time::Piece;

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

# Runtime status for all VMs in the subscription (statusOnly=true).
# Lighter than N instanceView GETs; power/agent live here.
sub list_status_subscription {
    my ($token, $sub) = @_;
    croak "subscription required" unless $sub;
    my $u = URI->new(
        "https://management.azure.com/subscriptions/$sub/providers/Microsoft.Compute/virtualMachines"
    );
    $u->query_form('api-version' => $API, 'statusOnly' => 'true');
    return Azure::Http::get_all_pages("$u", $token);
}

sub get {
    my ($token, $sub, $rg, $name) = @_;
    croak "subscription required" unless $sub;
    croak "resource group required" unless $rg;
    croak "name required" unless $name;
    my $url = "https://management.azure.com/subscriptions/$sub/resourceGroups/$rg/providers/Microsoft.Compute/virtualMachines/$name?api-version=$API";
    return Azure::Http::get_json($url, $token);
}

sub get_with_instance_view {
    my ($token, $sub, $rg, $name) = @_;
    croak "subscription required" unless $sub;
    croak "resource group required" unless $rg;
    croak "name required" unless $name;
    my $u = URI->new(
        "https://management.azure.com/subscriptions/$sub/resourceGroups/$rg/providers/Microsoft.Compute/virtualMachines/$name"
    );
    $u->query_form('api-version' => $API, '$expand' => 'instanceView');
    return Azure::Http::get_json("$u", $token);
}

sub instance_view {
    my ($token, $sub, $rg, $name) = @_;
    croak "subscription required" unless $sub;
    croak "resource group required" unless $rg;
    croak "name required" unless $name;
    my $url = "https://management.azure.com/subscriptions/$sub/resourceGroups/$rg/providers/Microsoft.Compute/virtualMachines/$name/instanceView?api-version=$API";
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

# ---------------------------------------------------------------------------
# Runtime / instanceView parse (power + related telemetry)
# ---------------------------------------------------------------------------

sub _iv_from_vm {
    my ($vm) = @_;
    return undef unless $vm && ref $vm eq 'HASH';
    return $vm->{properties}{instanceView}
        if ref($vm->{properties}) eq 'HASH'
        && ref($vm->{properties}{instanceView}) eq 'HASH';
    # statusOnly responses sometimes nest under properties only
    return $vm->{instanceView} if ref($vm->{instanceView}) eq 'HASH';
    return undef;
}

# Parse InstanceViewStatus[] → hash by prefix (PowerState, ProvisioningState, …)
sub parse_statuses {
    my ($statuses) = @_;
    my %by;
    return \%by unless ref $statuses eq 'ARRAY';
    for my $s (@$statuses) {
        next unless ref $s eq 'HASH';
        my $code = $s->{code} // next;
        my ($prefix, $rest) = split m{/}, $code, 2;
        $prefix = lc($prefix // '');
        $rest   = defined $rest ? lc($rest) : '';
        $by{$prefix} = {
            code         => $code,
            value        => $rest,
            displayStatus => $s->{displayStatus} // '',
            level        => $s->{level} // '',
            message      => $s->{message} // '',
            time         => $s->{time} // '',
        };
    }
    return \%by;
}

# online | offline | other
sub power_bucket {
    my ($power) = @_;
    $power = lc($power // '');
    $power =~ s/\s+/_/g;
    return 'online'  if $power =~ /^(running|starting)$/;
    return 'offline' if $power =~ /^(deallocated|stopped|stopping|deallocating)$/;
    return 'other';
}

sub is_online {
    return power_bucket($_[0]) eq 'online' ? 1 : 0;
}

# Slim runtime telemetry from a VirtualMachineInstanceView hash (or VM with nested IV).
sub slim_runtime {
    my ($iv_or_vm) = @_;
    return undef unless $iv_or_vm && ref $iv_or_vm eq 'HASH';
    my $iv = _iv_from_vm($iv_or_vm);
    $iv = $iv_or_vm unless $iv;
    # bare instanceView has statuses at top level
    return undef unless ref($iv->{statuses}) eq 'ARRAY' || exists $iv->{vmAgent}
        || exists $iv->{computerName} || exists $iv->{osName};

    my $st = parse_statuses($iv->{statuses});
    my $power = $st->{powerstate}{value} // '';
    my $power_disp = $st->{powerstate}{displayStatus} // '';
    my $prov = $st->{provisioningstate}{value} // '';
    my $prov_disp = $st->{provisioningstate}{displayStatus} // '';

    my $agent = '';
    my $agent_ver = '';
    if (ref $iv->{vmAgent} eq 'HASH') {
        $agent_ver = $iv->{vmAgent}{vmAgentVersion} // '';
        my $ast = parse_statuses($iv->{vmAgent}{statuses});
        # agent statuses often ProvisioningState/succeeded with display Ready
        for my $k (keys %$ast) {
            my $d = $ast->{$k}{displayStatus} // '';
            $agent = $d if length $d;
            last if length $agent;
        }
        $agent = $ast->{provisioningstate}{displayStatus}
            // $ast->{provisioningstate}{value}
            // $agent;
    }

    my $health = '';
    if (ref $iv->{vmHealth} eq 'HASH' && ref $iv->{vmHealth}{status} eq 'HASH') {
        $health = $iv->{vmHealth}{status}{displayStatus}
            // $iv->{vmHealth}{status}{code} // '';
    }

    my @disk_bad;
    for my $d (@{ $iv->{disks} // [] }) {
        next unless ref $d eq 'HASH';
        my $dst = parse_statuses($d->{statuses});
        for my $k (keys %$dst) {
            my $lvl = lc($dst->{$k}{level} // '');
            my $val = $dst->{$k}{value} // '';
            if ($lvl eq 'error' || $lvl eq 'warning' || $val =~ /fail/i) {
                push @disk_bad, $d->{name} // '?';
                last;
            }
        }
    }

    my @ext_bad;
    for my $e (@{ $iv->{extensions} // [] }) {
        next unless ref $e eq 'HASH';
        my $est = parse_statuses($e->{statuses});
        for my $k (keys %$est) {
            my $lvl = lc($est->{$k}{level} // '');
            my $val = $est->{$k}{value} // '';
            if ($lvl eq 'error' || $val =~ /fail/i) {
                push @ext_bad, $e->{name} // $e->{type} // '?';
                last;
            }
        }
    }

    my $maint = '';
    if (ref $iv->{maintenanceRedeployStatus} eq 'HASH') {
        my $m = $iv->{maintenanceRedeployStatus};
        if ($m->{isCustomerInitiatedMaintenanceAllowed}) {
            $maint = 'allowed';
        }
        if (defined $m->{lastOperationResultCode} && length $m->{lastOperationResultCode}
            && $m->{lastOperationResultCode} ne 'None') {
            $maint = $m->{lastOperationResultCode};
        }
    }

    my $reboot_pending = '';
    if (ref $iv->{patchStatus} eq 'HASH'
        && ref $iv->{patchStatus}{availablePatchSummary} eq 'HASH') {
        my $r = $iv->{patchStatus}{availablePatchSummary}{rebootPending};
        $reboot_pending = $r ? 'yes' : 'no' if defined $r;
    }

    return {
        power            => $power,
        powerDisplay     => $power_disp,
        powerBucket      => power_bucket($power),
        online           => is_online($power) ? 1 : 0,
        provisioning     => $prov,
        provisioningDisplay => $prov_disp,
        agent            => $agent // '',
        agentVersion     => $agent_ver,
        health           => $health,
        computerName     => $iv->{computerName} // '',
        osName            => $iv->{osName} // '',
        osVersion        => $iv->{osVersion} // '',
        hyperVGeneration => $iv->{hyperVGeneration} // '',
        faultDomain      => $iv->{platformFaultDomain},
        updateDomain     => $iv->{platformUpdateDomain},
        disksUnhealthy   => scalar @disk_bad,
        diskIssues       => \@disk_bad,
        extensionsUnhealthy => scalar @ext_bad,
        extensionIssues  => \@ext_bad,
        maintenance      => $maint,
        rebootPending    => $reboot_pending,
        standbyPool      => defined $iv->{isVMInStandbyPool}
            ? ($iv->{isVMInStandbyPool} ? 1 : 0)
            : undef,
    };
}

# Merge inventory VM + statusOnly/instanceView into one slim monitor row.
sub slim_status_row {
    my ($vm, $runtime) = @_;
    $vm = {} unless $vm && ref $vm eq 'HASH';
    $runtime //= slim_runtime($vm);
    $runtime = {} unless $runtime && ref $runtime eq 'HASH';
    my $rg = resource_group_from_id($vm->{id} // '');
    my $hw = ($vm->{properties} // {})->{hardwareProfile} // {};
    my $zones = $vm->{zones};
    my $zone = '';
    if (ref $zones eq 'ARRAY' && @$zones) {
        $zone = join(',', @$zones);
    }
    return {
        name          => $vm->{name} // '',
        resourceGroup => $rg,
        location      => $vm->{location} // '',
        zone          => $zone,
        vmSize        => $hw->{vmSize} // '',
        id            => $vm->{id} // '',
        %$runtime,
    };
}

# Collect monitor rows: statusOnly list, optional merge with inventory for size.
# %opt: location, rg, power (running|deallocated|online|offline|all|…)
sub collect_status {
    my ($token, $sub, %opt) = @_;
    croak "subscription required" unless $sub;

    my $status_list = list_status_subscription($token, $sub);
    $status_list = [] unless ref $status_list eq 'ARRAY';

    # Optional inventory for vmSize (statusOnly may omit hardwareProfile)
    my %inv_by_id;
    if ($opt{with_inventory} // 1) {
        my $inv = eval { list_subscription($token, $sub) };
        $inv = [] unless ref $inv eq 'ARRAY';
        for my $v (@$inv) {
            next unless $v && $v->{id};
            $inv_by_id{ lc $v->{id} } = $v;
        }
    }

    my @rows;
    for my $sv (@$status_list) {
        next unless $sv && ref $sv eq 'HASH';
        my $id = $sv->{id} // '';
        my $inv = length $id ? ($inv_by_id{ lc $id } // {}) : {};
        # Prefer inventory for static fields; runtime from status VM
        my $merged = {
            %$inv,
            %$sv,
            # keep inventory name/location if status row is sparse
            name     => $sv->{name} // $inv->{name},
            location => $sv->{location} // $inv->{location},
            id       => $id || ($inv->{id} // ''),
            properties => {
                %{ $inv->{properties} // {} },
                %{ $sv->{properties} // {} },
                # instanceView: prefer statusOnly
                instanceView => _iv_from_vm($sv) // _iv_from_vm($inv),
            },
        };
        my $row = slim_status_row($merged);
        push @rows, $row if $row;
    }

    @rows = @{ filter_location(
        [ map { +{ %$_, location => $_->{location} } } @rows ],
        $opt{location},
    ) } if $opt{location};

    if ($opt{rg} && length $opt{rg}) {
        my $want = lc $opt{rg};
        @rows = grep { lc($_->{resourceGroup} // '') eq $want } @rows;
    }

    if (defined $opt{power} && length $opt{power} && lc($opt{power}) ne 'all') {
        @rows = grep { power_matches($_ , $opt{power}) } @rows;
    }

    @rows = sort {
        ($a->{location} // '') cmp ($b->{location} // '')
          || ($a->{resourceGroup} // '') cmp ($b->{resourceGroup} // '')
          || ($a->{name} // '') cmp ($b->{name} // '')
    } @rows;

    my %by_power;
    my %by_bucket;
    for my $r (@rows) {
        my $p = $r->{power} || 'unknown';
        $by_power{$p}++;
        $by_bucket{ $r->{powerBucket} // 'other' }++;
    }

    return {
        subscriptionId => $sub,
        count          => scalar @rows,
        online         => $by_bucket{online} // 0,
        offline        => $by_bucket{offline} // 0,
        other          => $by_bucket{other} // 0,
        by_power       => \%by_power,
        by_bucket      => \%by_bucket,
        vms            => \@rows,
    };
}

sub power_matches {
    my ($row, $want) = @_;
    $want = lc($want // '');
    return 1 if $want eq '' || $want eq 'all';
    my $power = lc($row->{power} // '');
    my $bucket = lc($row->{powerBucket} // '');
    return 1 if $want eq $power;
    return 1 if $want eq $bucket;
    # aliases
    return 1 if $want eq 'up'   && $bucket eq 'online';
    return 1 if $want eq 'down' && $bucket eq 'offline';
    return 1 if $want eq 'on'   && $bucket eq 'online';
    return 1 if $want eq 'off'  && $bucket eq 'offline';
    return 0;
}

# vm wait predicate. Status tables keep power_matches / power_bucket,
# which treat starting as online and stopping|deallocating as offline.
# Wait demands a settled state: running, or stopped|deallocated.
# An exact power code (starting, deallocating, ...) still matches itself.
sub power_reached {
    my ($row, $want) = @_;
    $want = lc($want // '');
    return 1 if $want eq '' || $want eq 'all';
    my $power = lc($row->{power} // '');
    return 1 if $want eq $power;
    return 1 if $want =~ /^(online|up|on)$/ && $power eq 'running';
    return 1 if $want =~ /^(offline|down|off)$/
        && $power =~ /^(stopped|deallocated)$/;
    return 0;
}

# Power actions (require Azure::Http write enabled).
# $action: start | stop | powerOff | deallocate | restart
sub power_action {
    my ($token, $sub, $rg, $name, $action) = @_;
    croak "subscription required" unless $sub;
    croak "resource group required" unless $rg;
    croak "name required" unless $name;
    $action = lc($action // '');
    my %map = (
        start       => 'start',
        stop        => 'powerOff',
        poweroff    => 'powerOff',
        power_off   => 'powerOff',
        deallocate  => 'deallocate',
        restart     => 'restart',
        reboot      => 'restart',
    );
    my $op = $map{$action} // croak "invalid power action '$action' (start|stop|deallocate|restart)";
    my $url = "https://management.azure.com/subscriptions/$sub/resourceGroups/$rg/providers/Microsoft.Compute/virtualMachines/$name/$op?api-version=$API";
    # An empty POST is rejected with 411 unless it has a length. ARM accepts {}.
    return Azure::Http::post_json($url, $token, {});
}

# Poll until power matches --power (or timeout). Read-only GETs.
# Returns ($row_href, undef) on success or (undef, $err) on timeout/fail.
sub wait_power {
    my ($token, $sub, %opt) = @_;
    croak "subscription required" unless $sub;
    my $rg   = $opt{rg} // croak "rg required";
    my $name = $opt{name} // croak "name required";
    my $want = $opt{power} // 'online';
    my $timeout = $opt{timeout} // 1800;
    my $interval = $opt{interval} // 15;
    $timeout = 1800 if $timeout <= 0;
    $interval = 5 if $interval < 5;

    my $deadline = time + $timeout;
    my $last;
    while (1) {
        my $iv = eval { instance_view($token, $sub, $rg, $name) };
        if ($@ || !$iv) {
            $last = { error => "$@" || 'instance_view failed' };
        } else {
            my $vm = {
                name => $name,
                id => "/subscriptions/$sub/resourceGroups/$rg/providers/Microsoft.Compute/virtualMachines/$name",
                properties => { instanceView => $iv },
            };
            $last = slim_status_row($vm, slim_runtime($iv));
            if (power_reached($last, $want)) {
                return ($last, undef);
            }
        }
        if (time >= $deadline) {
            my $p = $last->{powerDisplay} || $last->{power} || $last->{error} || '?';
            return (undef, "timeout ${timeout}s waiting for power=$want (last=$p)");
        }
        sleep $interval;
    }
}

# stop (powerOff, stays allocated) then deallocate (releases compute).
# Settled states skip the step that is already done.
# Already deallocated is a no-op; bring it back with power action start.
sub shutdown_vm {
    my ($token, $sub, $rg, $name, %opt) = @_;
    croak "subscription required" unless $sub;
    croak "resource group required" unless $rg;
    croak "name required" unless $name;
    my $timeout = $opt{timeout} // 1800;
    my $interval = $opt{interval} // 15;
    $timeout = 1800 if $timeout <= 0;
    my $deadline = time + $timeout;

    my $row = _status_row($token, $sub, $rg, $name);
    my $power = lc($row->{power} // '');
    if ($power eq 'deallocated') {
        return { already => 'deallocated', status => $row };
    }

    my $stop;
    if ($power ne 'stopped' && $power ne 'deallocating') {
        if ($power ne 'stopping') {
            $stop = power_action($token, $sub, $rg, $name, 'stop');
        }
        my $left = $deadline - time;
        $left = 1 if $left < 1;
        my $err;
        ($row, $err) = wait_power($token, $sub,
            rg => $rg, name => $name, power => 'stopped',
            timeout => $left, interval => $interval);
        croak $err if $err;
    }

    if (lc($row->{power} // '') eq 'deallocating') {
        my $left = $deadline - time;
        $left = 1 if $left < 1;
        my $err;
        ($row, $err) = wait_power($token, $sub,
            rg => $rg, name => $name, power => 'deallocated',
            timeout => $left, interval => $interval);
        croak $err if $err;
        return { already => 'deallocating', status => $row, stop => $stop };
    }

    my $deal = power_action($token, $sub, $rg, $name, 'deallocate');
    my $left = $deadline - time;
    $left = 1 if $left < 1;
    my $err;
    ($row, $err) = wait_power($token, $sub,
        rg => $rg, name => $name, power => 'deallocated',
        timeout => $left, interval => $interval);
    croak $err if $err;
    return {
        stop       => $stop,
        deallocate => $deal,
        status     => $row,
    };
}

sub _status_row {
    my ($token, $sub, $rg, $name) = @_;
    my $iv = instance_view($token, $sub, $rg, $name);
    my $vm = {
        name => $name,
        id => "/subscriptions/$sub/resourceGroups/$rg/providers/Microsoft.Compute/virtualMachines/$name",
        properties => { instanceView => $iv },
    };
    return slim_status_row($vm, slim_runtime($iv));
}

# NICs attached to VM (from inventory profile + NIC index), slim with MAC.
sub nics_for_vm {
    my ($vm, $nic_by_id) = @_;
    return [] unless $vm && ref $vm eq 'HASH';
    $nic_by_id //= {};
    my @out;
    for my $id (@{ nic_ids($vm) }) {
        my $nic = $nic_by_id->{ lc $id };
        if ($nic) {
            my $s = Azure::Network::NIC::slim($nic);
            push @out, $s if $s;
        } else {
            push @out, {
                name => Azure::Network::NIC::basename_from_id($id),
                id   => $id,
                macAddress => '',
                macCanon => '',
                privateIPs => [],
            };
        }
    }
    return \@out;
}

sub format_status_text {
    my ($result, %opt) = @_;
    my @out;
    my $now = gmtime()->strftime('%Y-%m-%dT%H:%M:%SZ');
    push @out, "VM status  $now";
    push @out, Azure::Text::table_lines(
        rows => [
            [ 'sub',     $result->{subscriptionId} // '?' ],
            [ 'count',   $result->{count} // 0 ],
            [ 'online',  $result->{online} // 0 ],
            [ 'offline', $result->{offline} // 0 ],
            [ 'other',   $result->{other} // 0 ],
        ],
        underline => 0,
    );

    my $bp = $result->{by_power} // {};
    if (%$bp) {
        push @out, '';
        push @out, 'by_power';
        push @out, Azure::Text::table_lines(
            header => [qw(POWER COUNT)],
            rows => [ map { [ $_, $bp->{$_} ] } sort keys %$bp ],
            align => [ 'l', 'r' ],
        );
    }

    my $vms = $result->{vms} // [];
    push @out, '';
    if (!@$vms) {
        push @out, '(no VMs)';
    } else {
        my @rows = map {
            [
                $_->{name} // '?',
                $_->{powerDisplay} || $_->{power} || '?',
                $_->{powerBucket} // '?',
                $_->{provisioningDisplay} || $_->{provisioning} || '-',
                $_->{agent} || '-',
                $_->{agentVersion} || '-',
                $_->{health} || '-',
                $_->{vmSize} || '-',
                $_->{osName} || '-',
                $_->{computerName} || '-',
                $_->{resourceGroup} // '?',
                $_->{location} // '?',
                $_->{zone} || '-',
                ($_->{disksUnhealthy} // 0) || ($_->{extensionsUnhealthy} // 0)
                    ? sprintf('d=%s e=%s', $_->{disksUnhealthy} // 0, $_->{extensionsUnhealthy} // 0)
                    : '-',
                $_->{rebootPending} || '-',
            ]
        } @$vms;
        push @out, Azure::Text::table_lines(
            header => [qw(
                NAME POWER BUCKET PROVISION AGENT AGENT_VER HEALTH SIZE OS COMPUTER RG LOCATION ZONE ISSUES REBOOT
            )],
            rows  => \@rows,
            align => [
                'l', 'l', 'l', 'l', 'l', 'l', 'l', 'l', 'l', 'l', 'l', 'l', 'l', 'l', 'l',
            ],
        );
    }
    return join("\n", @out) . "\n";
}

our $DEFAULT_IMAGE = 'Debian:debian-12:12-gen2:latest';
our $DEFAULT_SIZE = 'Standard_B1s';

sub parse_image {
    my ($s) = @_;
    croak "image required" unless defined $s && length $s;
    my @p = split /:/, $s, -1;
    croak "image must be publisher:offer:sku:version"
        unless @p == 4 && !grep { !length $_ } @p;
    return {
        publisher => $p[0],
        offer => $p[1],
        sku => $p[2],
        version => $p[3],
    };
}

sub computer_name {
    my ($name) = @_;
    my $c = $name // '';
    $c =~ s/[^A-Za-z0-9-]/-/g;
    $c =~ s/^-+//;
    $c =~ s/-+$//;
    $c = substr($c, 0, 64);
    $c =~ s/-+$//;
    croak "computer name empty after sanitizing" unless length $c;
    return $c;
}

# OS disk plus data disks that have a managed disk id. Host metrics are per disk.
sub managed_disk_list {
    my ($vm) = @_;
    my $sp = ($vm && $vm->{properties} && $vm->{properties}{storageProfile}) || {};
    my @out;
    my $os = $sp->{osDisk};
    if (ref $os eq 'HASH' && ref $os->{managedDisk} eq 'HASH'
        && length($os->{managedDisk}{id} // '')) {
        push @out, {
            role => 'os',
            name => $os->{name} // '',
            lun  => undef,
            id   => $os->{managedDisk}{id},
        };
    }
    for my $d (@{ $sp->{dataDisks} // [] }) {
        next unless ref $d eq 'HASH' && ref $d->{managedDisk} eq 'HASH';
        my $id = $d->{managedDisk}{id} // '';
        next unless length $id;
        push @out, {
            role => 'data',
            name => $d->{name} // '',
            lun  => $d->{lun},
            id   => $id,
        };
    }
    return \@out;
}

sub disk_refs {
    my ($vm) = @_;
    my $sp = ($vm && $vm->{properties} && $vm->{properties}{storageProfile}) || {};
    my $os = '';
    if (ref $sp->{osDisk} eq 'HASH' && ref $sp->{osDisk}{managedDisk} eq 'HASH') {
        $os = $sp->{osDisk}{managedDisk}{id} // '';
    }
    my @data;
    for my $d (@{ $sp->{dataDisks} // [] }) {
        next unless ref $d eq 'HASH' && ref $d->{managedDisk} eq 'HASH';
        push @data, {
            lun => $d->{lun},
            name => $d->{name} // '',
            id => $d->{managedDisk}{id} // '',
        };
    }
    return { osDisk => $os, dataDisks => \@data };
}

# Linux VM. Azure starts the guest as part of create; there is no
# create-and-leave-powered-off request. Shut it down afterwards.
sub create_body {
    my (%o) = @_;
    for my $k (qw(location name admin nic_id)) {
        croak "$k required" unless defined $o{$k} && length $o{$k};
    }
    my $image = parse_image($o{image} // $DEFAULT_IMAGE);
    my $os = {
        computerName => computer_name($o{computer} // $o{name}),
        adminUsername => $o{admin},
    };
    if (defined $o{ssh_key} && length $o{ssh_key}) {
        my $key = $o{ssh_key};
        $key =~ s/\s+\z//;
        croak "ssh key must start with ssh-" unless $key =~ /^ssh-/;
        $os->{linuxConfiguration} = {
            disablePasswordAuthentication => \1,
            ssh => {
                publicKeys => [ {
                    path => "/home/$o{admin}/.ssh/authorized_keys",
                    keyData => $key,
                } ],
            },
        };
    } elsif (defined $o{password} && length $o{password}) {
        croak "password must be 12..123 characters" unless length($o{password}) >= 12 && length($o{password}) <= 123;
        $os->{adminPassword} = $o{password};
        $os->{linuxConfiguration} = { disablePasswordAuthentication => \0 };
    } else {
        croak "ssh_key or password required";
    }
    my $delete = $o{os_disk_delete} // 'Detach';
    croak "os_disk_delete must be Delete or Detach" unless $delete =~ /^(Delete|Detach)$/;
    my $body = {
        location => $o{location},
        properties => {
            hardwareProfile => { vmSize => $o{size} // $DEFAULT_SIZE },
            storageProfile => {
                imageReference => $image,
                osDisk => {
                    createOption => 'FromImage',
                    deleteOption => $delete,
                    managedDisk => { storageAccountType => $o{os_disk_sku} // 'Standard_LRS' },
                },
            },
            osProfile => $os,
            networkProfile => {
                networkInterfaces => [ {
                    id => $o{nic_id},
                    properties => { primary => \1 },
                } ],
            },
        },
    };
    $body->{zones} = [ $o{zone} ] if defined $o{zone} && length $o{zone};
    return $body;
}

sub put {
    my ($token, $sub, $rg, $name, $body, %opt) = @_;
    croak "subscription required" unless $sub;
    croak "resource group required" unless $rg;
    croak "name required" unless $name;
    my $url = "https://management.azure.com/subscriptions/$sub/resourceGroups/$rg/providers/Microsoft.Compute/virtualMachines/$name?api-version=$API";
    my $resp = Azure::Http::put_json($url, $token, $body);
    return Azure::Arm::wait_lro($resp, $token, follow => $url, timeout => $opt{timeout}, interval => $opt{interval});
}

1;
