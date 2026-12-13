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

package Azure::Cost;
use strict;
use warnings;
use Carp qw(croak);
use Azure::Http;
use Azure::Text;

# Retail prices use 730 hours as one month.
our $MONTH_HOURS = 730;
our $QUERY_API = '2023-11-01';
our $CAVEAT = 'added sums priced lines only. A gap is not zero. '
    . 'Ramp-up totals stay incomplete until that section reports a rate. '
    . 'Month is 730 hours. Azure actual cost is month-to-date, so a full-month '
    . 'run-rate will not equal the bill on a partial month.';

our $PERIOD = 'month';
our $DRY_RUN = 0;

my %PRICER;

# rate free: the object has no meter, so the line is 0 and complete.
# rate missing: billable, no pricer yet. A gap, never a silent zero.
# types: ARM resource types this section owns in an inventory total.
# effect: add/remove/keep (or a power action) -> increase|decrease|unchanged|ongoing|unknown
my @CATALOG = (
    { id => 'group', rate => 'free', changes => 'group create|delete',
      types => ['Microsoft.Resources/resourceGroups'],
      effect => { default => 'unchanged' },
      note => 'Resource groups have no meter.' },
    { id => 'vnet', rate => 'free', changes => 'vnet create|delete',
      types => ['Microsoft.Network/virtualNetworks'],
      effect => { default => 'unchanged' },
      note => 'A virtual network has no meter.' },
    { id => 'subnet', rate => 'free', changes => 'subnet create|delete',
      types => [],
      effect => { default => 'unchanged' },
      note => 'A subnet has no meter. Inventory counts the parent virtual network.' },
    { id => 'nsg', rate => 'free', changes => 'nsg create|delete',
      types => ['Microsoft.Network/networkSecurityGroups'],
      effect => { default => 'unchanged' },
      note => 'A network security group has no meter.' },
    { id => 'nsg-rule', rate => 'free', changes => 'nsg rule add|remove',
      types => [],
      effect => { default => 'unchanged' },
      note => 'A security rule has no meter.' },
    { id => 'nic', rate => 'free', changes => 'nic create|delete',
      types => ['Microsoft.Network/networkInterfaces'],
      effect => { default => 'unchanged' },
      note => 'A network interface has no meter. A public IP on it is the public-ip section.' },
    { id => 'route-table', rate => 'free', changes => 'discovered route table',
      types => ['Microsoft.Network/routeTables'],
      effect => { default => 'unchanged' },
      note => 'A route table has no meter.' },
    { id => 'storage-container', rate => 'free', changes => 'storage container create|delete',
      types => [],
      effect => { default => 'unchanged' },
      note => 'A container has no meter. Bytes are the blob and storage-account sections.' },
    { id => 'storage-keys', rate => 'free', changes => 'storage account keys',
      types => [],
      effect => { default => 'unchanged' },
      note => 'Reading account keys does not change the bill.' },
    { id => 'public-ip', rate => 'missing', changes => 'public-ip create|delete',
      types => ['Microsoft.Network/publicIPAddresses'],
      effect => { add => 'increase', remove => 'decrease', keep => 'ongoing' },
      note => 'Standard or Basic IPv4 hourly price from retail, for the sku and region on the object. A missing sku stays a gap. Outbound bandwidth is not this line.' },
    { id => 'vm', rate => 'missing', changes => 'vm create|delete',
      types => ['Microsoft.Compute/virtualMachines'],
      effect => { add => 'increase', remove => 'decrease', keep => 'ongoing' },
      note => 'Linux pay-as-you-go compute from retail for the vm size and region. A deallocated VM is zero. No power state counts as allocated. The OS disk is a disk line.' },
    { id => 'vm-power', rate => 'missing', changes => 'vm power',
      types => [],
      effect => {
          start => 'increase', stop => 'unchanged', deallocate => 'decrease',
          shutdown => 'decrease', restart => 'unknown', default => 'unknown',
      },
      action_reason => {
          start => 'start allocates compute. The size rate is not priced yet.',
          stop => 'stop (powerOff) leaves the VM allocated, so compute billing continues. The size rate is not priced yet.',
          deallocate => 'deallocate releases compute. Disks and public IPs stay on their own lines. The size rate is not priced yet.',
          shutdown => 'shutdown is stop then deallocate. Compute billing stops after deallocate. Disks and public IPs stay on their own lines. The size rate is not priced yet.',
          restart => 'restart does not read power state, so the run-rate change is unknown. The size rate is not priced yet.',
      },
      note => 'Same Linux compute rate as vm. stop stays allocated, so the bill change is zero. start, deallocate, and shutdown need the vm size and region, which this command does not read.' },
    { id => 'disk', rate => 'missing', changes => 'disk create|delete',
      types => ['Microsoft.Compute/disks'],
      effect => { add => 'increase', remove => 'decrease', keep => 'ongoing' },
      note => 'Managed disk tier from sku and GiB, priced from retail. Ultra and Premium SSD v2 stay gaps. A missing size stays a gap.' },
    { id => 'snapshot', rate => 'missing', changes => 'snapshot create|delete',
      types => ['Microsoft.Compute/snapshots'],
      effect => { add => 'increase', remove => 'decrease', keep => 'ongoing' },
      note => 'Snapshot GiB-month price from retail. Used GiB is required. Provisioned size is not used bytes, so a list row without used GiB stays a gap.' },
    { id => 'restore-point', rate => 'missing', changes => 'vm restorepoint',
      types => ['Microsoft.Compute/restorePointCollections'],
      effect => { add => 'increase', remove => 'decrease', keep => 'ongoing' },
      note => 'A restore point is billed on stored bytes. The collection object has no used size, so this line stays a gap.' },
    { id => 'disk-transfer', rate => 'missing', changes => 'disk|snapshot grant-access|revoke-access|upload|download',
      types => [],
      effect => { default => 'unknown' },
      note => 'SAS grant and the page copy have no meter in this catalog. Egress is not priced yet.' },
    { id => 'storage-account', rate => 'missing', changes => 'storage account create|delete',
      types => ['Microsoft.Storage/storageAccounts'],
      effect => { add => 'increase', remove => 'decrease', keep => 'ongoing' },
      note => 'Account capacity and transactions need used GiB. The account object does not carry used GiB, so this line stays a gap.' },
    { id => 'blob', rate => 'missing', changes => 'storage blob put|delete|copy',
      types => [],
      effect => { add => 'increase', remove => 'decrease', keep => 'ongoing' },
      note => 'Blob capacity needs bytes, account sku, and region. Blobs are not in the ARM resource list, so this line stays a gap.' },
    { id => 'lb', rate => 'missing', changes => 'discovered load balancer',
      types => ['Microsoft.Network/loadBalancers'],
      effect => { add => 'increase', remove => 'decrease', keep => 'ongoing' },
      note => 'Basic is free. Standard prices the included rules hourly meter. Extra rules and data processed stay a gap.' },
    { id => 'nat', rate => 'missing', changes => 'discovered NAT gateway',
      types => ['Microsoft.Network/natGateways'],
      effect => { add => 'increase', remove => 'decrease', keep => 'ongoing' },
      note => 'NAT Gateway hourly meter from retail. Data processed stays a gap.' },
    { id => 'private-endpoint', rate => 'missing', changes => 'discovered private endpoint',
      types => ['Microsoft.Network/privateEndpoints'],
      effect => { add => 'increase', remove => 'decrease', keep => 'ongoing' },
      note => 'Standard private endpoint hourly meter from retail. Data processed stays a gap.' },
    { id => 'appgw', rate => 'missing', changes => 'discovered application gateway',
      types => ['Microsoft.Network/applicationGateways'],
      effect => { add => 'increase', remove => 'decrease', keep => 'ongoing' },
      note => 'Standard_v2 and WAF_v2 fixed and capacity-unit prices from retail. Data processed stays a gap. Other skus stay a gap.' },
    { id => 'asr', rate => 'missing', changes => 'discovered Recovery Services vault',
      types => ['Microsoft.RecoveryServices/vaults'],
      effect => { add => 'increase', remove => 'decrease', keep => 'ongoing' },
      note => 'Site Recovery is billed per protected instance. That count is not on the vault object, so this line stays a gap.' },
    { id => 'rest', rate => 'missing', changes => 'rest (non-GET)',
      types => [],
      effect => { default => 'unknown' },
      note => 'A raw REST call has no price. The matching typed command is the line that can grow a rate.' },
);

my %TYPE_SECTION;

sub _type_map {
    return if %TYPE_SECTION;
    for my $c (@CATALOG) {
        for my $t (@{ $c->{types} // [] }) {
            $TYPE_SECTION{lc $t} = $c->{id};
        }
    }
}

sub _cat {
    my ($id) = @_;
    for my $c (@CATALOG) {
        return $c if $c->{id} eq $id;
    }
    return undef;
}

sub set_period {
    my ($p) = @_;
    $p = lc($p // '');
    die "cost period must be hour or month\n" unless $p eq 'hour' || $p eq 'month';
    $PERIOD = $p;
    return $PERIOD;
}

sub period { return $PERIOD; }

sub period_hours {
    return $PERIOD eq 'hour' ? 1 : $MONTH_HOURS;
}

sub set_dry_run {
    my ($on) = @_;
    $DRY_RUN = $on ? 1 : 0;
    return $DRY_RUN;
}

sub dry_run { return $DRY_RUN ? 1 : 0; }

sub register {
    my ($id, $code) = @_;
    croak "unknown cost section '$id'" unless _cat($id);
    croak "pricer must be a coderef" unless ref $code eq 'CODE';
    $PRICER{$id} = $code;
    return 1;
}

sub unregister {
    my ($id) = @_;
    delete $PRICER{$id};
    return 1;
}

sub section_for_type {
    my ($type) = @_;
    _type_map();
    return undef unless defined $type && length $type;
    return $TYPE_SECTION{lc $type};
}

sub free_ids {
    return map { $_->{id} } grep { $_->{rate} eq 'free' } @CATALOG;
}

sub missing_ids {
    return map { $_->{id} } grep { $_->{rate} ne 'free' && !$PRICER{$_->{id}} } @CATALOG;
}

sub _number {
    my ($n, $signed) = @_;
    return 0 unless defined $n && !ref $n;
    my $re = $signed
        ? qr/\A[-+]?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][-+]?\d+)?\z/
        : qr/\A\+?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][-+]?\d+)?\z/;
    return "$n" =~ $re ? 1 : 0;
}

sub money {
    my ($n) = @_;
    croak "cost amount is not a number" unless _number($n, 1);
    return sprintf('%.6f', $n);
}

sub _flag { return $_[0] ? \1 : \0; }

sub _true {
    my ($v) = @_;
    return 0 unless defined $v;
    return $$v ? 1 : 0 if ref $v eq 'SCALAR';
    return $v ? 1 : 0;
}

sub _effect {
    my ($cat, $action) = @_;
    my $map = $cat->{effect} // {};
    return $map->{$action} if defined $action && exists $map->{$action};
    return $map->{default} if exists $map->{default};
    return 'unknown';
}

sub _detail_out {
    my ($d) = @_;
    return undef unless ref $d eq 'HASH';
    my %out;
    for my $k (sort keys %$d) {
        my $v = $d->{$k};
        next unless defined $v;
        next if ref $v;
        $out{$k} = "$v";
    }
    return keys %out ? \%out : undef;
}

sub _blank {
    my ($kind) = @_;
    return {
        kind     => $kind,
        period   => period(),
        hours    => period_hours(),
        currency => 'USD',
        items    => [],
        gaps     => [],
    };
}

sub _gap_row {
    my ($c, $effect, $reason) = @_;
    my $row = {
        section => $c->{section},
        name    => $c->{name} // '',
        id      => $c->{id} // '',
        action  => $c->{action} // '',
        effect  => $effect,
        reason  => $reason,
    };
    my $detail = _detail_out($c->{detail});
    $row->{detail} = $detail if $detail;
    return $row;
}

sub _add_gap {
    my ($report, $row) = @_;
    push @{ $report->{gaps} }, $row;
}

sub _line_amount {
    my ($report, $action, $effect, $rate, $quantity) = @_;
    $quantity = 1 unless defined $quantity && length "$quantity";
    croak "cost quantity is not a number" unless _number($quantity, 0);
    croak "usd_per_hour must be >= 0" unless _number($rate, 0);
    my $raw = $rate * $quantity * $report->{hours};
    if (($action // '') eq 'remove') {
        $raw = -$raw;
    } elsif (($effect // '') eq 'decrease') {
        $raw = -$raw;
    } elsif (($effect // '') eq 'unchanged') {
        $raw = 0;
    }
    return money($raw);
}

sub _add_item {
    my ($report, $cat, $c, $row, $effect) = @_;
    my $action = $c->{action} // '';
    my $eff = $row->{effect} // $effect;
    my $item = {
        section      => $c->{section},
        name         => $c->{name} // '',
        id           => $c->{id} // '',
        action       => $action,
        effect       => $eff,
        meter        => $row->{meter} // 'none',
        quantity     => defined $row->{quantity} ? $row->{quantity} + 0 : 1,
        usd_per_hour => money($row->{usd_per_hour}),
        currency     => 'USD',
        source       => $row->{source} // 'none',
        note         => $row->{note} // $cat->{note} // '',
        amount       => _line_amount($report, $action, $eff, $row->{usd_per_hour}, $row->{quantity}),
    };
    my $detail = _detail_out($c->{detail});
    $item->{detail} = $detail if $detail;
    push @{ $report->{items} }, $item;
}

sub _contribute {
    my ($report, %c) = @_;
    my $cat = _cat($c{section}) or croak "unknown cost section '$c{section}'";
    my $action = $c{action} // 'keep';
    $c{action} = $action;
    my $effect = _effect($cat, $action);
    if (my $code = $PRICER{$c{section}}) {
        my @rows = $code->(\%c);
        if (!@rows) {
            _add_gap($report, _gap_row(\%c, $effect, 'pricer returned no rows'));
            return;
        }
        for my $row (@rows) {
            if ($row->{gap}) {
                _add_gap($report, _gap_row(\%c, $row->{effect} // $effect, $row->{reason} // 'not priced'));
            } else {
                _add_item($report, $cat, \%c, $row, $effect);
            }
        }
        return;
    }
    if (($cat->{rate} // '') eq 'free') {
        _add_item($report, $cat, \%c, {
            meter => 'none', quantity => 1, usd_per_hour => 0,
            source => 'none', note => $cat->{note},
        }, 'unchanged');
        return;
    }
    my $reason = $cat->{note};
    if (ref $cat->{action_reason} eq 'HASH' && defined $action && exists $cat->{action_reason}{$action}) {
        $reason = $cat->{action_reason}{$action};
    }
    _add_gap($report, _gap_row(\%c, $effect, $reason));
}

sub _finish {
    my ($report) = @_;
    my $sum = 0;
    $sum += $_->{amount} for @{ $report->{items} };
    $report->{added} = money($sum);
    $report->{complete} = _flag(@{ $report->{gaps} } ? 0 : 1);
    $report->{caveat} = $CAVEAT;
    return $report;
}

# One change (a dry-run, or a single inventory object).
# section, action (add|remove|keep or a power action), name, id, detail, resource.
sub quote_change {
    my (%c) = @_;
    croak "cost section required" unless defined $c{section} && length $c{section};
    croak "unknown cost section '$c{section}'" unless _cat($c{section});
    my $report = _blank('change');
    _contribute($report, %c);
    return _finish($report);
}

# resources: ARM objects from resource list. groups: ARM resource groups.
# Unlisted types become gaps. Missing pricers become gaps. Free types are 0.
sub quote_inventory {
    my (%o) = @_;
    my $resources = $o{resources} // [];
    my $groups = $o{groups} // [];
    croak "resources must be an array" unless ref $resources eq 'ARRAY';
    croak "groups must be an array" unless ref $groups eq 'ARRAY';
    my $report = _blank('inventory');
    $report->{discovered} = @$resources + @$groups;
    for my $g (@$groups) {
        next unless ref $g eq 'HASH';
        _contribute($report,
            section => 'group', action => 'keep',
            name => $g->{name} // '', id => $g->{id} // '');
    }
    for my $r (@$resources) {
        next unless ref $r eq 'HASH';
        my $type = $r->{type} // '';
        my $section = section_for_type($type);
        if (!defined $section) {
            _add_gap($report, {
                section => 'unlisted',
                name    => $r->{name} // '',
                id      => $r->{id} // '',
                action  => 'keep',
                effect  => 'unknown',
                reason  => "no cost section for $type",
            });
            next;
        }
        _contribute($report,
            section => $section, action => 'keep',
            name => $r->{name} // '', id => $r->{id} // '',
            resource => $r);
    }
    return _finish($report);
}

sub sections_report {
    my @missing;
    my @rows;
    for my $c (@CATALOG) {
        my $plugin = $PRICER{$c->{id}} ? 1 : 0;
        my $priced = $plugin || ($c->{rate} eq 'free');
        push @missing, $c->{id} unless $priced;
        push @rows, {
            id       => $c->{id},
            priced   => _flag($priced),
            rate     => $plugin ? 'plugin' : $c->{rate},
            billable => _flag($c->{rate} ne 'free'),
            changes  => $c->{changes},
            types    => [ @{ $c->{types} // [] } ],
            note     => $c->{note},
        };
    }
    return {
        kind        => 'sections',
        period      => period(),
        hours       => period_hours(),
        currency    => 'USD',
        month_hours => $MONTH_HOURS,
        sections    => \@rows,
        missing     => \@missing,
        caveat      => $CAVEAT,
    };
}

sub query_url {
    my ($sub) = @_;
    croak "subscription required" unless defined $sub && length $sub;
    return 'https://management.azure.com/subscriptions/' . $sub
        . '/providers/Microsoft.CostManagement/query?api-version=' . $QUERY_API;
}

sub query_body {
    my (%o) = @_;
    my $timeframe = $o{timeframe} // 'MonthToDate';
    return {
        type      => 'ActualCost',
        timeframe => $timeframe,
        dataset   => {
            granularity => 'None',
            aggregation => {
                totalCost => { name => 'Cost', function => 'Sum' },
            },
        },
    };
}

# Cost Management query JSON -> { ok, amount, currency, source } or { ok => 0, error }.
sub parse_query {
    my ($res) = @_;
    my $props = (ref $res eq 'HASH' && ref $res->{properties} eq 'HASH') ? $res->{properties} : $res;
    return { ok => 0, error => 'cost query returned no body', source => 'Microsoft.CostManagement/query' }
        unless ref $props eq 'HASH';
    my $cols = $props->{columns} // [];
    my $rows = $props->{rows} // [];
    return { ok => 0, error => 'cost query returned no rows', source => 'Microsoft.CostManagement/query' }
        unless ref $cols eq 'ARRAY' && ref $rows eq 'ARRAY' && @$rows;
    my %idx;
    for my $i (0 .. $#$cols) {
        next unless ref $cols->[$i] eq 'HASH';
        $idx{lc($cols->[$i]{name} // '')} = $i;
    }
    my $ci = $idx{cost} // $idx{pretaxcost} // $idx{totalcost};
    return { ok => 0, error => 'cost query has no Cost column', source => 'Microsoft.CostManagement/query' }
        unless defined $ci;
    my $row = $rows->[0];
    return { ok => 0, error => 'cost query row is empty', source => 'Microsoft.CostManagement/query' }
        unless ref $row eq 'ARRAY';
    my $yi = $idx{currency};
    my $cur = (defined $yi && defined $row->[$yi] && length $row->[$yi]) ? $row->[$yi] : 'USD';
    my $amount = eval { money($row->[$ci]) };
    if ($@ || !defined $amount) {
        return { ok => 0, error => 'cost query Cost is not a number', source => 'Microsoft.CostManagement/query' };
    }
    return {
        ok       => 1,
        amount   => $amount,
        currency => $cur,
        source   => 'Microsoft.CostManagement/query',
    };
}

sub fetch_azure {
    my (%o) = @_;
    my $sub = $o{sub} or croak "subscription required";
    my $token = $o{token} or croak "token required";
    my $body = query_body(timeframe => $o{timeframe} // 'MonthToDate');
    my $url = query_url($sub);
    my $res = Azure::Http::request(
        method     => 'POST',
        url        => $url,
        token      => $token,
        body       => $body,
        read_query => 1,
    );
    my $parsed = parse_query($res);
    $parsed->{timeframe} = $body->{timeframe};
    return $parsed;
}

# ours: quote_inventory report. theirs: parse_query/fetch_azure hash.
# delta is known added minus Azure amount when both are USD.
# comparable is true only when ours is complete, theirs returned USD, and the
# period is month. The caveat still applies: month-to-date is not 730 hours.
sub compare {
    my ($ours, $theirs) = @_;
    croak "ours report required" unless ref $ours eq 'HASH';
    $theirs = { ok => 0, error => 'no Azure total', source => 'Microsoft.CostManagement/query' }
        unless ref $theirs eq 'HASH';
    my $their_ok = $theirs->{ok} ? 1 : 0;
    my $ccy = $theirs->{currency} // '';
    my $same = $their_ok && $ccy eq ($ours->{currency} // 'USD') && defined $theirs->{amount};
    my $month = ($ours->{period} // '') eq 'month';
    my $comparable = _true($ours->{complete}) && $same && $month;
    my $delta;
    if ($same) {
        $delta = money($ours->{added} - $theirs->{amount});
    }
    return {
        kind       => 'compare',
        period     => $ours->{period},
        hours      => $ours->{hours},
        currency   => $ours->{currency} // 'USD',
        comparable => _flag($comparable),
        added      => $ours->{added},
        azure      => $their_ok ? $theirs->{amount} : undef,
        delta      => $delta,
        ours       => $ours,
        theirs     => $theirs,
        caveat     => $CAVEAT,
    };
}

sub format_text {
    my ($r) = @_;
    return '' unless ref $r eq 'HASH';
    my @lines;
    if (($r->{kind} // '') eq 'sections') {
        push @lines, "period $r->{period} ($r->{hours} h)";
        my @rows = map {
            [ $_->{id}, _true($_->{priced}) ? 'yes' : 'no', $_->{rate} ]
        } @{ $r->{sections} // [] };
        push @lines, Azure::Text::table(
            header => [qw(section priced rate)],
            rows => \@rows,
            align => [qw(l l l)],
        );
        push @lines, 'missing: ' . join(', ', @{ $r->{missing} // [] });
        push @lines, $r->{caveat} // '';
        return join("\n", grep { defined && length } @lines) . "\n";
    }
    if (($r->{kind} // '') eq 'compare') {
        my $az = defined $r->{azure} ? $r->{azure} : ($r->{theirs}{error} // 'unavailable');
        my $delta = defined $r->{delta} ? $r->{delta} : '';
        push @lines, join('  ',
            "compare",
            "period $r->{period} ($r->{hours} h)",
            "added $r->{added} $r->{currency}",
            "azure $az",
            (length $delta ? "delta $delta" : ()),
            'comparable ' . (_true($r->{comparable}) ? 'yes' : 'no'),
        );
        push @lines, format_text($r->{ours}) if ref $r->{ours} eq 'HASH';
        push @lines, $r->{caveat} // '';
        return join("\n", @lines);
    }
    my $complete = _true($r->{complete}) ? 'yes' : 'no';
    my $extra = defined $r->{discovered} ? "  discovered $r->{discovered}" : '';
    push @lines, "$r->{kind}  period $r->{period} ($r->{hours} h)  added $r->{added} $r->{currency}  complete $complete$extra";
    if (@{ $r->{items} // [] }) {
        push @lines, Azure::Text::table(
            header => [qw(section name action effect amount meter)],
            rows => [ map { [ @$_{qw(section name action effect amount meter)} ] } @{ $r->{items} } ],
            align => [qw(l l l l r l)],
        );
    }
    if (@{ $r->{gaps} // [] }) {
        push @lines, Azure::Text::table(
            header => [qw(section name action effect reason)],
            rows => [ map { [ @$_{qw(section name action effect reason)} ] } @{ $r->{gaps} } ],
            align => [qw(l l l l l)],
        );
    }
    push @lines, $r->{caveat} // '';
    return join("\n", @lines);
}

1;
