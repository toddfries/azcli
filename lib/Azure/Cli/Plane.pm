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

package Azure::Cli::Plane;
use strict;
use warnings;
use JSON qw(encode_json);
use Azure::Opts;
use Azure::Http;
use Azure::Config;
use Azure::Auth;
use Azure::Arm;
use Azure::Resources;
use Azure::Compute::Disk;
use Azure::Compute::DiskIO;
use Azure::Compute::Snapshot;
use Azure::Compute::VM;
use Azure::Network::NSG;
use Azure::Network::NIC;
use Azure::Network::VNet;
use Azure::Network::Subnet;
use Azure::Network::PublicIP;
use Azure::Network::Read;
use Azure::Storage::Account;
use Azure::Storage::Blob;
use Azure::Cost;

sub _out {
    print encode_json($_[0]);
    print "\n";
}

sub _opts {
    my ($args, %o) = @_;
    my $bag = eval { Azure::Opts::parse_cmd(args => $args, %o) };
    if ($@) {
        my $e = $@;
        $e .= "\n" unless $e =~ /\n\z/;
        warn $e;
        exit 2;
    }
    return $bag;
}

sub _subdefault { return Azure::Config::load()->{subscription_id}; }
sub _token { return Azure::Auth::get_access_token(); }

sub _need_write {
    my ($what) = @_;
    return if Azure::Http::write_allowed();
    die "$what requires writes: use azcli --rw ...\n";
}

# Dry-run prints the cost of this change and does not call Azure.
# Returns true when the caller should stop. A missing rate is a gap, not a zero.
sub _dry {
    my ($section, $change) = @_;
    return 0 unless Azure::Cost::dry_run();
    my $report = eval { Azure::Cost::quote_change(section => $section, %{ $change // {} }) };
    if ($@) {
        warn "cost: $@";
        exit 1;
    }
    _out($report);
    return 1;
}

sub _cost_period {
    my ($o) = @_;
    return unless defined $o->{period} && length $o->{period};
    eval { Azure::Cost::set_period($o->{period}) };
    if ($@) {
        warn $@;
        exit 2;
    }
}

sub _emit_cost {
    my ($o, $report) = @_;
    my $fmt = lc($o->{format} // 'json');
    die "invalid --format '$fmt' (json|text)\n" unless $fmt =~ /^(json|text)$/;
    if ($fmt eq 'text') {
        print Azure::Cost::format_text($report);
        return;
    }
    _out($report);
}

sub _try {
    my ($label, $code) = @_;
    my $res = eval { $code->() };
    if ($@) {
        warn "$label failed: $@";
        exit 1;
    }
    return $res;
}

sub _same_rg_id {
    my ($value, %id) = @_;
    return '' unless defined $value && length $value;
    return $value if $value =~ m{\A/};
    return Azure::Arm::arm_id(%id, name => $value);
}

sub _read_ssh_key {
    my ($inline, $file) = @_;
    if (defined $file && length $file) {
        open my $fh, '<', $file or die "ssh key file: $!\n";
        local $/;
        my $text = <$fh>;
        close $fh;
        my ($line) = grep { /^ssh-/ } split /\n/, ($text // '');
        die "no ssh- public key in $file\n" unless $line;
        return $line;
    }
    return $inline // '';
}

sub _blob_auth {
    my ($o) = @_;
    my $account = $o->{account};
    die "missing required: --account\n" unless defined $account && length $account;
    if (defined $o->{sas} && length $o->{sas}) {
        return { kind => 'sas', sas => $o->{sas}, account => $account };
    }
    my $key = $o->{'account-key'};
    $key = $ENV{AZCLI_STORAGE_KEY} if !defined $key || !length $key;
    if (defined $key && length $key) {
        return { kind => 'key', key => $key, account => $account };
    }
    my $tok = _try('storage token', sub {
        Azure::Auth::get_scoped_token(scope => $Azure::Auth::STORAGE_SCOPE);
    });
    return { kind => 'bearer', token => $tok, account => $account };
}

sub cmd_group {
    my $subcmd = shift @_ // '';
    my @args = @_;
    if ($subcmd eq 'list') {
        my $o = _opts(\@args, spec => [qw(sub=s)], need => ['sub'], defaults => { sub => _subdefault() });
        local $Azure::Resources::API = Azure::Opts::api_pin($Azure::Resources::API, $o->{'api-version'});
        _out(_try('group list', sub { Azure::Resources::list_groups(_token(), $o->{sub}) }));
        return;
    }
    if ($subcmd eq 'get') {
        my $o = _opts(\@args, spec => [qw(sub=s name=s)], need => [qw(sub name)], defaults => { sub => _subdefault() });
        local $Azure::Resources::API = Azure::Opts::api_pin($Azure::Resources::API, $o->{'api-version'});
        _out(_try('group get', sub { Azure::Resources::get_group(_token(), $o->{sub}, $o->{name}) }));
        return;
    }
    if ($subcmd eq 'create') {
        my $o = _opts(\@args,
            spec => [qw(sub=s name=s location=s timeout=i)],
            init => { timeout => 1800 },
            need => [qw(sub name location)],
            defaults => { sub => _subdefault() },
        );
        local $Azure::Resources::API = Azure::Opts::api_pin($Azure::Resources::API, $o->{'api-version'});
        my $body = Azure::Resources::group_body(location => $o->{location});
        return if _dry('group', { action => 'add', name => $o->{name}, detail => { location => $o->{location} } });
        _need_write('group create');
        _out(_try('group create', sub {
            Azure::Resources::put_group(_token(), $o->{sub}, $o->{name}, $body, timeout => $o->{timeout});
        }));
        return;
    }
    if ($subcmd eq 'delete') {
        my $o = _opts(\@args,
            spec => [qw(sub=s name=s timeout=i)],
            init => { timeout => 1800 },
            need => [qw(sub name)],
            defaults => { sub => _subdefault() },
        );
        return if _dry('group', { action => 'remove', name => $o->{name} });
        _need_write('group delete');
        local $Azure::Resources::API = Azure::Opts::api_pin($Azure::Resources::API, $o->{'api-version'});
        my $res = _try('group delete', sub {
            Azure::Resources::remove_group(_token(), $o->{sub}, $o->{name}, timeout => $o->{timeout});
        });
        _out({ ok => \1, name => $o->{name}, result => $res });
        return;
    }
    die "usage: azcli group list|get|create|delete ...\n";
}

sub cmd_resource {
    my $subcmd = shift @_ // '';
    my @args = @_;
    if ($subcmd eq 'list') {
        my $o = _opts(\@args,
            spec => [qw(sub=s rg=s type=s location=s name=s)],
            need => ['sub'],
            defaults => { sub => _subdefault() },
        );
        local $Azure::Resources::API = Azure::Opts::api_pin($Azure::Resources::API, $o->{'api-version'});
        my $list = _try('resource list', sub {
            Azure::Resources::list_resources(_token(),
                sub => $o->{sub},
                rg => $o->{rg},
                type => $o->{type},
                location => $o->{location},
                name => $o->{name},
            );
        });
        _out($list);
        return;
    }
    die "usage: azcli resource list [--rg NAME] [--type TYPE] [--location LOC] [--name NAME]\n";
}

sub cmd_disk {
    my $subcmd = shift @_ // '';
    my @args = @_;
    if ($subcmd eq 'list' || $subcmd eq 'get' || $subcmd eq 'delete') {
        if ($subcmd eq 'list') {
            my $o = _opts(\@args, spec => [qw(sub=s rg=s location=s)], need => ['sub'], defaults => { sub => _subdefault() });
            local $Azure::Compute::Disk::API = Azure::Opts::api_pin($Azure::Compute::Disk::API, $o->{'api-version'});
            my $list = _try('disk list', sub {
                my $tok = _token();
                $o->{rg}
                    ? Azure::Compute::Disk::list_rg($tok, $o->{sub}, $o->{rg})
                    : Azure::Compute::Disk::list_subscription($tok, $o->{sub});
            });
            $list = Azure::Arm::filter_location($list, $o->{location}) if $o->{location};
            _out($list);
            return;
        }
        if ($subcmd eq 'get') {
            my $o = _opts(\@args, spec => [qw(sub=s rg=s name=s)], need => [qw(sub rg name)], defaults => { sub => _subdefault() });
            local $Azure::Compute::Disk::API = Azure::Opts::api_pin($Azure::Compute::Disk::API, $o->{'api-version'});
            _out(_try('disk get', sub { Azure::Compute::Disk::get(_token(), $o->{sub}, $o->{rg}, $o->{name}) }));
            return;
        }
        my $o = _opts(\@args, spec => [qw(sub=s rg=s name=s timeout=i)], init => { timeout => 1800 }, need => [qw(sub rg name)], defaults => { sub => _subdefault() });
        return if _dry('disk', { action => 'remove', name => $o->{name} });
        _need_write('disk delete');
        local $Azure::Compute::Disk::API = Azure::Opts::api_pin($Azure::Compute::Disk::API, $o->{'api-version'});
        my $res = _try('disk delete', sub { Azure::Compute::Disk::remove(_token(), $o->{sub}, $o->{rg}, $o->{name}, timeout => $o->{timeout}) });
        _out({ ok => \1, name => $o->{name}, result => $res });
        return;
    }
    if ($subcmd eq 'create') {
        my $o = _opts(\@args,
            spec => [qw(sub=s rg=s name=s location=s size-gb=i sku=s zone=s source=s upload-bytes=s os-type=s timeout=i)],
            init => { timeout => 1800 },
            need => [qw(sub rg name location)],
            defaults => { sub => _subdefault() },
        );
        local $Azure::Compute::Disk::API = Azure::Opts::api_pin($Azure::Compute::Disk::API, $o->{'api-version'});
        my $modes = 0;
        $modes++ if defined $o->{'size-gb'};
        $modes++ if defined $o->{source} && length $o->{source};
        $modes++ if defined $o->{'upload-bytes'} && length $o->{'upload-bytes'};
        die "disk create needs exactly one of --size-gb, --source, --upload-bytes\n" if $modes != 1;
        my $body;
        if (defined $o->{'size-gb'}) {
            $body = Azure::Compute::Disk::empty_body(
                location => $o->{location}, size_gb => $o->{'size-gb'},
                sku => $o->{sku}, zone => $o->{zone}, os_type => $o->{'os-type'},
            );
        } elsif (defined $o->{source} && length $o->{source}) {
            my $src = _same_rg_id($o->{source},
                sub => $o->{sub}, rg => $o->{rg}, provider => 'Microsoft.Compute', type => 'disks');
            $body = Azure::Compute::Disk::copy_body(
                location => $o->{location}, source => $src,
                sku => $o->{sku}, zone => $o->{zone}, os_type => $o->{'os-type'},
            );
        } else {
            $body = Azure::Compute::Disk::upload_body(
                location => $o->{location}, upload_bytes => $o->{'upload-bytes'},
                sku => $o->{sku}, zone => $o->{zone}, os_type => $o->{'os-type'},
            );
        }
        return if _dry('disk', {
            action => 'add', name => $o->{name},
            detail => {
                location => $o->{location}, size_gb => $o->{'size-gb'}, sku => $o->{sku},
                source => $o->{source}, upload_bytes => $o->{'upload-bytes'}, os_type => $o->{'os-type'},
            },
        });
        _need_write('disk create');
        _out(_try('disk create', sub {
            Azure::Compute::Disk::put(_token(), $o->{sub}, $o->{rg}, $o->{name}, $body, timeout => $o->{timeout});
        }));
        return;
    }
    if ($subcmd eq 'grant-access' || $subcmd eq 'revoke-access') {
        my $o = _opts(\@args,
            spec => [qw(sub=s rg=s name=s access=s duration=i timeout=i)],
            init => { access => 'Read', duration => 3600, timeout => 1800 },
            need => [qw(sub rg name)],
            defaults => { sub => _subdefault() },
        );
        return if _dry('disk-transfer', {
            action => $subcmd, name => $o->{name},
            detail => { kind => 'disk', access => $o->{access} },
        });
        _need_write("disk $subcmd");
        local $Azure::Compute::Disk::API = Azure::Opts::api_pin($Azure::Compute::Disk::API, $o->{'api-version'});
        my $res = _try("disk $subcmd", sub {
            my $tok = _token();
            if ($subcmd eq 'revoke-access') {
                return Azure::Compute::Disk::revoke($tok, $o->{sub}, $o->{rg}, $o->{name}, timeout => $o->{timeout});
            }
            return Azure::Compute::Disk::grant($tok, $o->{sub}, $o->{rg}, $o->{name},
                access => $o->{access}, duration => $o->{duration}, timeout => $o->{timeout});
        });
        _out($res);
        return;
    }
    if ($subcmd eq 'upload' || $subcmd eq 'download') {
        return _disk_transfer('disk', \@args, $subcmd);
    }
    die "usage: azcli disk list|get|create|delete|grant-access|revoke-access|upload|download ...\n";
}

sub _disk_transfer {
    my ($kind, $args, $subcmd) = @_;
    my $o = _opts($args,
        spec => [qw(sub=s rg=s name=s file=s location=s sku=s os-type=s duration=i vhd-bytes=s timeout=i)],
        init => { duration => 14400, timeout => 1800 },
        need => [qw(sub rg name file)],
        defaults => { sub => _subdefault() },
    );
    return if _dry('disk-transfer', {
        action => $subcmd, name => $o->{name},
        detail => { kind => $kind, file => $o->{file} },
    });
    _need_write("$kind $subcmd");
    my $pkg = $kind eq 'snapshot' ? 'Azure::Compute::Snapshot' : 'Azure::Compute::Disk';
    local $Azure::Compute::Disk::API = Azure::Opts::api_pin($Azure::Compute::Disk::API, $o->{'api-version'});
    local $Azure::Compute::Snapshot::API = Azure::Opts::api_pin($Azure::Compute::Snapshot::API, $o->{'api-version'});
    my $tok = _token();
    my $size;
    if ($subcmd eq 'upload') {
        die "snapshot upload is not a disk upload; create an Upload disk\n" if $kind eq 'snapshot';
        $size = _try('disk upload', sub { Azure::Compute::DiskIO::check_vhd_path($o->{file}) });
        my $disk = eval { Azure::Compute::Disk::get($tok, $o->{sub}, $o->{rg}, $o->{name}) };
        if ($@) {
            my $st = Azure::Http::failure_status("$@");
            die "disk upload failed: $@" unless defined $st && $st == 404;
            die "disk upload of a new disk needs --location\n" unless $o->{location};
            my $body = Azure::Compute::Disk::upload_body(
                location => $o->{location}, upload_bytes => $size,
                sku => $o->{sku}, os_type => $o->{'os-type'},
            );
            $disk = _try('disk upload create', sub {
                Azure::Compute::Disk::put($tok, $o->{sub}, $o->{rg}, $o->{name}, $body, timeout => $o->{timeout});
            });
        } else {
            my $how = $disk->{properties}{creationData}{createOption} // '';
            die "disk $o->{name} createOption is '$how'; upload requires Upload\n" if $how ne 'Upload';
        }
    }
    my $access = $subcmd eq 'upload' ? 'Write' : 'Read';
    my $grant = _try("$kind grant-access", sub {
        _pkg_call($pkg, 'grant', $tok, $o->{sub}, $o->{rg}, $o->{name},
            access => $access, duration => $o->{duration}, timeout => $o->{timeout});
    });
    my $sas = Azure::Arm::access_sas($grant);
    die "$kind grant-access returned no accessSAS\n" unless length $sas;
    my $err;
    eval {
        if ($subcmd eq 'upload') {
            Azure::Compute::DiskIO::upload_pages(sas => $sas, path => $o->{file}, size => $size);
        } else {
            my $obj = _pkg_call($pkg, 'get', $tok, $o->{sub}, $o->{rg}, $o->{name});
            my $bytes = $o->{'vhd-bytes'};
            $bytes = Azure::Compute::DiskIO::vhd_size_from_disk($obj) unless defined $bytes && length $bytes;
            Azure::Compute::DiskIO::download_pages(sas => $sas, path => $o->{file}, size => $bytes);
        }
        1;
    } or do { $err = $@; };
    my $revoke_err;
    eval { _pkg_call($pkg, 'revoke', $tok, $o->{sub}, $o->{rg}, $o->{name}, timeout => $o->{timeout}); 1 }
        or do { $revoke_err = $@; };
    if ($err) {
        warn "$kind $subcmd failed: $err";
        warn "revoke-access also failed: $revoke_err" if $revoke_err;
        exit 1;
    }
    if ($revoke_err) {
        warn "revoke-access failed after $subcmd: $revoke_err";
        exit 1;
    }
    _out({ ok => \1, name => $o->{name}, file => $o->{file}, action => $subcmd });
}

sub cmd_snapshot {
    my $subcmd = shift @_ // '';
    my @args = @_;
    if ($subcmd eq 'list') {
        my $o = _opts(\@args, spec => [qw(sub=s rg=s location=s)], need => ['sub'], defaults => { sub => _subdefault() });
        local $Azure::Compute::Snapshot::API = Azure::Opts::api_pin($Azure::Compute::Snapshot::API, $o->{'api-version'});
        my $list = _try('snapshot list', sub {
            my $tok = _token();
            $o->{rg}
                ? Azure::Compute::Snapshot::list_rg($tok, $o->{sub}, $o->{rg})
                : Azure::Compute::Snapshot::list_subscription($tok, $o->{sub});
        });
        $list = Azure::Arm::filter_location($list, $o->{location}) if $o->{location};
        _out($list);
        return;
    }
    if ($subcmd eq 'get') {
        my $o = _opts(\@args, spec => [qw(sub=s rg=s name=s)], need => [qw(sub rg name)], defaults => { sub => _subdefault() });
        local $Azure::Compute::Snapshot::API = Azure::Opts::api_pin($Azure::Compute::Snapshot::API, $o->{'api-version'});
        _out(_try('snapshot get', sub { Azure::Compute::Snapshot::get(_token(), $o->{sub}, $o->{rg}, $o->{name}) }));
        return;
    }
    if ($subcmd eq 'delete') {
        my $o = _opts(\@args, spec => [qw(sub=s rg=s name=s timeout=i)], init => { timeout => 1800 }, need => [qw(sub rg name)], defaults => { sub => _subdefault() });
        return if _dry('snapshot', { action => 'remove', name => $o->{name} });
        _need_write('snapshot delete');
        local $Azure::Compute::Snapshot::API = Azure::Opts::api_pin($Azure::Compute::Snapshot::API, $o->{'api-version'});
        my $res = _try('snapshot delete', sub { Azure::Compute::Snapshot::remove(_token(), $o->{sub}, $o->{rg}, $o->{name}, timeout => $o->{timeout}) });
        _out({ ok => \1, name => $o->{name}, result => $res });
        return;
    }
    if ($subcmd eq 'create') {
        my $o = _opts(\@args,
            spec => [qw(sub=s rg=s name=s location=s disk=s source=s sku=s incremental timeout=i)],
            init => { timeout => 1800 },
            need => [qw(sub rg name location)],
            defaults => { sub => _subdefault() },
        );
        local $Azure::Compute::Snapshot::API = Azure::Opts::api_pin($Azure::Compute::Snapshot::API, $o->{'api-version'});
        my $src = $o->{disk} || $o->{source};
        die "snapshot create needs --disk (disk name or ARM id)\n" unless defined $src && length $src;
        $src = _same_rg_id($src, sub => $o->{sub}, rg => $o->{rg}, provider => 'Microsoft.Compute', type => 'disks');
        my %body_arg = (location => $o->{location}, source => $src, sku => $o->{sku});
        $body_arg{incremental} = $o->{incremental} ? 1 : 0 if $o->{incremental};
        my $body = Azure::Compute::Snapshot::copy_body(%body_arg);
        return if _dry('snapshot', {
            action => 'add', name => $o->{name},
            detail => { location => $o->{location}, disk => $src, sku => $o->{sku}, incremental => $o->{incremental} ? 1 : 0 },
        });
        _need_write('snapshot create');
        _out(_try('snapshot create', sub {
            Azure::Compute::Snapshot::put(_token(), $o->{sub}, $o->{rg}, $o->{name}, $body, timeout => $o->{timeout});
        }));
        return;
    }
    if ($subcmd eq 'grant-access' || $subcmd eq 'revoke-access') {
        my $o = _opts(\@args,
            spec => [qw(sub=s rg=s name=s access=s duration=i timeout=i)],
            init => { access => 'Read', duration => 3600, timeout => 1800 },
            need => [qw(sub rg name)],
            defaults => { sub => _subdefault() },
        );
        return if _dry('disk-transfer', {
            action => $subcmd, name => $o->{name},
            detail => { kind => 'snapshot', access => $o->{access} },
        });
        _need_write("snapshot $subcmd");
        local $Azure::Compute::Snapshot::API = Azure::Opts::api_pin($Azure::Compute::Snapshot::API, $o->{'api-version'});
        my $res = _try("snapshot $subcmd", sub {
            my $tok = _token();
            if ($subcmd eq 'revoke-access') {
                return Azure::Compute::Snapshot::revoke($tok, $o->{sub}, $o->{rg}, $o->{name}, timeout => $o->{timeout});
            }
            return Azure::Compute::Snapshot::grant($tok, $o->{sub}, $o->{rg}, $o->{name},
                access => $o->{access}, duration => $o->{duration}, timeout => $o->{timeout});
        });
        _out($res);
        return;
    }
    if ($subcmd eq 'download') {
        return _disk_transfer('snapshot', \@args, 'download');
    }
    die "usage: azcli snapshot list|get|create|delete|grant-access|revoke-access|download ...\n";
}

sub cmd_vnet {
    my $subcmd = shift @_ // '';
    my @args = @_;
    if ($subcmd eq 'list' || $subcmd eq 'get' || $subcmd eq 'delete') {
        return if _dispatch_net('vnet', 'Azure::Network::VNet', $subcmd, \@args);
    }
    if ($subcmd eq 'create') {
        my $o = _opts(\@args,
            spec => [qw(sub=s rg=s name=s location=s prefix=s subnet=s subnet-prefix=s timeout=i)],
            init => { timeout => 1800 },
            need => [qw(sub rg name location prefix)],
            defaults => { sub => _subdefault() },
        );
        local $Azure::Network::VNet::API = Azure::Opts::api_pin($Azure::Network::VNet::API, $o->{'api-version'});
        my $body = Azure::Network::VNet::create_body(
            location => $o->{location}, prefix => $o->{prefix},
            subnet => $o->{subnet}, subnet_prefix => $o->{'subnet-prefix'},
        );
        return if _dry('vnet', {
            action => 'add', name => $o->{name},
            detail => { location => $o->{location}, prefix => $o->{prefix} },
        });
        _need_write('vnet create');
        _out(_try('vnet create', sub {
            Azure::Network::VNet::put(_token(), $o->{sub}, $o->{rg}, $o->{name}, $body, timeout => $o->{timeout});
        }));
        return;
    }
    die "usage: azcli vnet list|get|create|delete ...\n";
}

# These packages export plain subs. A method call would put the package
# name in the token slot and the token in the subscription slot.
sub _pkg_call {
    my ($pkg, $name, @args) = @_;
    my $fn = $pkg->can($name) or die "$pkg has no $name\n";
    return $fn->(@args);
}

sub _dispatch_net {
    my ($what, $pkg, $subcmd, $args) = @_;
    no strict 'refs';
    if ($subcmd eq 'list') {
        my $o = _opts($args, spec => [qw(sub=s rg=s location=s)], need => ['sub'], defaults => { sub => _subdefault() });
        local ${"${pkg}::API"} = Azure::Opts::api_pin(${"${pkg}::API"}, $o->{'api-version'});
        my $list = _try("$what list", sub {
            my $tok = _token();
            my $fn = $o->{rg} ? 'list_rg' : 'list_subscription';
            return $o->{rg}
                ? _pkg_call($pkg, $fn, $tok, $o->{sub}, $o->{rg})
                : _pkg_call($pkg, $fn, $tok, $o->{sub});
        });
        $list = Azure::Arm::filter_location($list, $o->{location}) if $o->{location};
        _out($list);
        return 1;
    }
    if ($subcmd eq 'get') {
        my $o = _opts($args, spec => [qw(sub=s rg=s name=s)], need => [qw(sub rg name)], defaults => { sub => _subdefault() });
        local ${"${pkg}::API"} = Azure::Opts::api_pin(${"${pkg}::API"}, $o->{'api-version'});
        _out(_try("$what get", sub { _pkg_call($pkg, 'get', _token(), $o->{sub}, $o->{rg}, $o->{name}) }));
        return 1;
    }
    if ($subcmd eq 'delete') {
        my $o = _opts($args, spec => [qw(sub=s rg=s name=s timeout=i)], init => { timeout => 1800 }, need => [qw(sub rg name)], defaults => { sub => _subdefault() });
        return 1 if _dry($what, { action => 'remove', name => $o->{name} });
        _need_write("$what delete");
        local ${"${pkg}::API"} = Azure::Opts::api_pin(${"${pkg}::API"}, $o->{'api-version'});
        my $res = _try("$what delete", sub { _pkg_call($pkg, 'remove', _token(), $o->{sub}, $o->{rg}, $o->{name}, timeout => $o->{timeout}) });
        _out({ ok => \1, name => $o->{name}, result => $res });
        return 1;
    }
    return 0;
}

sub cmd_subnet {
    my $subcmd = shift @_ // '';
    my @args = @_;
    if ($subcmd eq 'list') {
        my $o = _opts(\@args, spec => [qw(sub=s rg=s vnet=s)], need => [qw(sub rg vnet)], defaults => { sub => _subdefault() });
        local $Azure::Network::Subnet::API = Azure::Opts::api_pin($Azure::Network::Subnet::API, $o->{'api-version'});
        _out(_try('subnet list', sub { Azure::Network::Subnet::list(_token(), $o->{sub}, $o->{rg}, $o->{vnet}) }));
        return;
    }
    if ($subcmd eq 'get') {
        my $o = _opts(\@args, spec => [qw(sub=s rg=s vnet=s name=s)], need => [qw(sub rg vnet name)], defaults => { sub => _subdefault() });
        local $Azure::Network::Subnet::API = Azure::Opts::api_pin($Azure::Network::Subnet::API, $o->{'api-version'});
        _out(_try('subnet get', sub { Azure::Network::Subnet::get(_token(), $o->{sub}, $o->{rg}, $o->{vnet}, $o->{name}) }));
        return;
    }
    if ($subcmd eq 'create') {
        my $o = _opts(\@args,
            spec => [qw(sub=s rg=s vnet=s name=s prefix=s nsg=s timeout=i)],
            init => { timeout => 1800 },
            need => [qw(sub rg vnet name prefix)],
            defaults => { sub => _subdefault() },
        );
        local $Azure::Network::Subnet::API = Azure::Opts::api_pin($Azure::Network::Subnet::API, $o->{'api-version'});
        my $nsg_id = _same_rg_id($o->{nsg},
            sub => $o->{sub}, rg => $o->{rg}, provider => 'Microsoft.Network', type => 'networkSecurityGroups');
        my $body = Azure::Network::Subnet::create_body(prefix => $o->{prefix}, nsg_id => $nsg_id);
        return if _dry('subnet', {
            action => 'add', name => $o->{name},
            detail => { vnet => $o->{vnet}, prefix => $o->{prefix} },
        });
        _need_write('subnet create');
        _out(_try('subnet create', sub {
            Azure::Network::Subnet::put(_token(), $o->{sub}, $o->{rg}, $o->{vnet}, $o->{name}, $body, timeout => $o->{timeout});
        }));
        return;
    }
    if ($subcmd eq 'delete') {
        my $o = _opts(\@args,
            spec => [qw(sub=s rg=s vnet=s name=s timeout=i)],
            init => { timeout => 1800 },
            need => [qw(sub rg vnet name)],
            defaults => { sub => _subdefault() },
        );
        return if _dry('subnet', { action => 'remove', name => $o->{name}, detail => { vnet => $o->{vnet} } });
        _need_write('subnet delete');
        local $Azure::Network::Subnet::API = Azure::Opts::api_pin($Azure::Network::Subnet::API, $o->{'api-version'});
        my $res = _try('subnet delete', sub {
            Azure::Network::Subnet::remove(_token(), $o->{sub}, $o->{rg}, $o->{vnet}, $o->{name}, timeout => $o->{timeout});
        });
        _out({ ok => \1, name => $o->{name}, result => $res });
        return;
    }
    die "usage: azcli subnet list|get|create|delete --vnet VNET ...\n";
}

sub cmd_public_ip {
    my $subcmd = shift @_ // '';
    my @args = @_;
    if ($subcmd eq 'list' || $subcmd eq 'get' || $subcmd eq 'delete') {
        return if _dispatch_net('public-ip', 'Azure::Network::PublicIP', $subcmd, \@args);
    }
    if ($subcmd eq 'create') {
        my $o = _opts(\@args,
            spec => [qw(sub=s rg=s name=s location=s sku=s allocation=s zone=s timeout=i)],
            init => { timeout => 1800 },
            need => [qw(sub rg name location)],
            defaults => { sub => _subdefault() },
        );
        local $Azure::Network::PublicIP::API = Azure::Opts::api_pin($Azure::Network::PublicIP::API, $o->{'api-version'});
        my $body = Azure::Network::PublicIP::create_body(
            location => $o->{location}, sku => $o->{sku}, allocation => $o->{allocation}, zone => $o->{zone},
        );
        return if _dry('public-ip', {
            action => 'add', name => $o->{name},
            detail => { location => $o->{location}, sku => $o->{sku}, allocation => $o->{allocation} },
        });
        _need_write('public-ip create');
        _out(_try('public-ip create', sub {
            Azure::Network::PublicIP::put(_token(), $o->{sub}, $o->{rg}, $o->{name}, $body, timeout => $o->{timeout});
        }));
        return;
    }
    die "usage: azcli public-ip list|get|create|delete ...\n";
}

sub cmd_network {
    my $subcmd = shift @_ // '';
    my @args = @_;
    if ($subcmd eq 'list') {
        my $o = _opts(\@args,
            spec => [qw(sub=s rg=s location=s kind=s)],
            need => ['sub'],
            defaults => { sub => _subdefault() },
        );
        if (defined $o->{kind} && length $o->{kind}) {
            local $Azure::Network::Read::API = Azure::Opts::api_pin($Azure::Network::Read::API, $o->{'api-version'});
            my $list = _try('network list', sub {
                Azure::Network::Read::list(_token(), $o->{sub}, $o->{kind}, $o->{rg});
            });
            $list = Azure::Arm::filter_location($list, $o->{location}) if $o->{location};
            _out($list);
            return;
        }
        local $Azure::Resources::API = Azure::Opts::api_pin($Azure::Resources::API, $o->{'api-version'});
        _out(_try('network list', sub {
            Azure::Resources::list_resources(_token(),
                sub => $o->{sub}, rg => $o->{rg}, type => 'Microsoft.Network', location => $o->{location});
        }));
        return;
    }
    if ($subcmd eq 'get') {
        my $o = _opts(\@args,
            spec => [qw(sub=s id=s kind=s rg=s name=s)],
            need => ['sub'],
            defaults => { sub => _subdefault() },
        );
        if (defined $o->{id} && length $o->{id}) {
            local $Azure::Network::Read::API = Azure::Opts::api_pin($Azure::Network::Read::API, $o->{'api-version'});
            _out(_try('network get', sub { Azure::Arm::get_id(_token(), $o->{id}, $Azure::Network::Read::API) }));
            return;
        }
        die "network get needs --id or --kind --rg --name\n" unless $o->{kind} && $o->{rg} && $o->{name};
        local $Azure::Network::Read::API = Azure::Opts::api_pin($Azure::Network::Read::API, $o->{'api-version'});
        _out(_try('network get', sub {
            Azure::Network::Read::get(_token(), $o->{sub}, $o->{kind}, $o->{rg}, $o->{name});
        }));
        return;
    }
    die "usage: azcli network list [--kind vnet|public-ip|route-table|lb|nat|private-endpoint|appgw|nsg|nic]\n"
        . "       azcli network get --id ARM_ID | --kind KIND --rg RG --name NAME\n";
}

sub nsg_create {
    my @args = @_;
    my $o = _opts(\@args,
        spec => [qw(sub=s rg=s name=s location=s timeout=i)],
        init => { timeout => 1800 },
        need => [qw(sub rg name location)],
        defaults => { sub => _subdefault() },
    );
    local $Azure::Network::NSG::API = Azure::Opts::api_pin($Azure::Network::NSG::API, $o->{'api-version'});
    my $body = Azure::Network::NSG::create_body(location => $o->{location});
    return if _dry('nsg', { action => 'add', name => $o->{name}, detail => { location => $o->{location} } });
    _need_write('nsg create');
    _out(_try('nsg create', sub {
        Azure::Network::NSG::put(_token(), $o->{sub}, $o->{rg}, $o->{name}, $body, timeout => $o->{timeout});
    }));
}

sub nsg_delete {
    my @args = @_;
    my $o = _opts(\@args,
        spec => [qw(sub=s rg=s name=s timeout=i)],
        init => { timeout => 1800 },
        need => [qw(sub rg name)],
        defaults => { sub => _subdefault() },
    );
    return if _dry('nsg', { action => 'remove', name => $o->{name} });
    _need_write('nsg delete');
    local $Azure::Network::NSG::API = Azure::Opts::api_pin($Azure::Network::NSG::API, $o->{'api-version'});
    my $res = _try('nsg delete', sub { Azure::Network::NSG::remove(_token(), $o->{sub}, $o->{rg}, $o->{name}, timeout => $o->{timeout}) });
    _out({ ok => \1, name => $o->{name}, result => $res });
}

sub cmd_nsg_rule {
    my $subcmd = shift @_ // '';
    my @args = @_;
    if ($subcmd eq 'list') {
        my $o = _opts(\@args,
            spec => [qw(sub=s rg=s nsg=s full)],
            need => [qw(sub rg nsg)],
            defaults => { sub => _subdefault() },
        );
        local $Azure::Network::NSG::API = Azure::Opts::api_pin($Azure::Network::NSG::API, $o->{'api-version'});
        my $nsg = _try('nsg rule list', sub { Azure::Network::NSG::get(_token(), $o->{sub}, $o->{rg}, $o->{nsg}) });
        if ($o->{full}) {
            _out({
                securityRules => $nsg->{properties}{securityRules} // [],
                defaultSecurityRules => $nsg->{properties}{defaultSecurityRules} // [],
            });
            return;
        }
        _out(Azure::Network::NSG::rules_from($nsg));
        return;
    }
    if ($subcmd eq 'add') {
        my $o = _opts(\@args,
            spec => [qw(sub=s rg=s nsg=s name=s priority=i direction=s access=s protocol=s dest-port=s src-port=s src-prefix=s dest-prefix=s description=s timeout=i)],
            init => { direction => 'Inbound', access => 'Allow', protocol => 'Tcp', timeout => 1800 },
            need => [qw(sub rg nsg name priority dest-port)],
            defaults => { sub => _subdefault() },
        );
        local $Azure::Network::NSG::API = Azure::Opts::api_pin($Azure::Network::NSG::API, $o->{'api-version'});
        my $body = Azure::Network::NSG::rule_body(
            priority => $o->{priority},
            direction => $o->{direction},
            access => $o->{access},
            protocol => $o->{protocol},
            dest_port => $o->{'dest-port'},
            src_port => $o->{'src-port'},
            src_prefix => $o->{'src-prefix'},
            dest_prefix => $o->{'dest-prefix'},
            description => $o->{description},
        );
        return if _dry('nsg-rule', {
            action => 'add', name => $o->{name},
            detail => { nsg => $o->{nsg}, priority => $o->{priority}, dest_port => $o->{'dest-port'} },
        });
        _need_write('nsg rule add');
        _out(_try('nsg rule add', sub {
            Azure::Network::NSG::put_rule(_token(), $o->{sub}, $o->{rg}, $o->{nsg}, $o->{name}, $body, timeout => $o->{timeout});
        }));
        return;
    }
    if ($subcmd eq 'remove') {
        my $o = _opts(\@args,
            spec => [qw(sub=s rg=s nsg=s name=s timeout=i)],
            init => { timeout => 1800 },
            need => [qw(sub rg nsg name)],
            defaults => { sub => _subdefault() },
        );
        return if _dry('nsg-rule', { action => 'remove', name => $o->{name}, detail => { nsg => $o->{nsg} } });
        _need_write('nsg rule remove');
        local $Azure::Network::NSG::API = Azure::Opts::api_pin($Azure::Network::NSG::API, $o->{'api-version'});
        my $res = _try('nsg rule remove', sub {
            Azure::Network::NSG::remove_rule(_token(), $o->{sub}, $o->{rg}, $o->{nsg}, $o->{name}, timeout => $o->{timeout});
        });
        _out({ ok => \1, name => $o->{name}, result => $res });
        return;
    }
    die "usage: azcli nsg rule list|add|remove ...\n";
}

sub nic_create {
    my @args = @_;
    my $o = _opts(\@args,
        spec => [qw(sub=s rg=s name=s location=s vnet=s subnet=s subnet-id=s nsg=s public-ip=s timeout=i)],
        init => { timeout => 1800 },
        need => [qw(sub rg name location)],
        defaults => { sub => _subdefault() },
    );
    local $Azure::Network::NIC::API = Azure::Opts::api_pin($Azure::Network::NIC::API, $o->{'api-version'});
    my $subnet_id = $o->{'subnet-id'};
    if (!defined $subnet_id || !length $subnet_id) {
        die "nic create needs --subnet-id or --vnet and --subnet\n"
            unless $o->{vnet} && $o->{subnet};
        $subnet_id = Azure::Arm::arm_id(
            sub => $o->{sub}, rg => $o->{rg},
            provider => 'Microsoft.Network', type => 'virtualNetworks', name => $o->{vnet},
            child => 'subnets', child_name => $o->{subnet},
        );
    }
    my $body = Azure::Network::NIC::create_body(
        location => $o->{location},
        subnet_id => $subnet_id,
        nsg_id => _same_rg_id($o->{nsg}, sub => $o->{sub}, rg => $o->{rg}, provider => 'Microsoft.Network', type => 'networkSecurityGroups'),
        public_ip_id => _same_rg_id($o->{'public-ip'}, sub => $o->{sub}, rg => $o->{rg}, provider => 'Microsoft.Network', type => 'publicIPAddresses'),
    );
    return if _dry('nic', {
        action => 'add', name => $o->{name},
        detail => { location => $o->{location}, public_ip => $o->{'public-ip'} },
    });
    _need_write('nic create');
    _out(_try('nic create', sub {
        Azure::Network::NIC::put(_token(), $o->{sub}, $o->{rg}, $o->{name}, $body, timeout => $o->{timeout});
    }));
}

sub nic_delete {
    my @args = @_;
    my $o = _opts(\@args,
        spec => [qw(sub=s rg=s name=s timeout=i)],
        init => { timeout => 1800 },
        need => [qw(sub rg name)],
        defaults => { sub => _subdefault() },
    );
    return if _dry('nic', { action => 'remove', name => $o->{name} });
    _need_write('nic delete');
    local $Azure::Network::NIC::API = Azure::Opts::api_pin($Azure::Network::NIC::API, $o->{'api-version'});
    my $res = _try('nic delete', sub { Azure::Network::NIC::remove(_token(), $o->{sub}, $o->{rg}, $o->{name}, timeout => $o->{timeout}) });
    _out({ ok => \1, name => $o->{name}, result => $res });
}

sub vm_create {
    my @args = @_;
    my $o = _opts(\@args,
        spec => [qw(sub=s rg=s name=s location=s nic=s size=s image=s admin=s ssh-key=s ssh-key-file=s password=s os-disk-sku=s os-disk-delete=s zone=s timeout=i)],
        init => { admin => 'debian', timeout => 1800 },
        need => [qw(sub rg name location nic)],
        defaults => { sub => _subdefault() },
    );
    local $Azure::Compute::VM::API = Azure::Opts::api_pin($Azure::Compute::VM::API, $o->{'api-version'});
    my $nic_id = _same_rg_id($o->{nic},
        sub => $o->{sub}, rg => $o->{rg}, provider => 'Microsoft.Network', type => 'networkInterfaces');
    my $key = _read_ssh_key($o->{'ssh-key'}, $o->{'ssh-key-file'});
    my $password = $o->{password};
    $password = $ENV{AZCLI_VM_PASSWORD} if !defined $password || !length $password;
    my $body = Azure::Compute::VM::create_body(
        location => $o->{location},
        name => $o->{name},
        admin => $o->{admin},
        nic_id => $nic_id,
        size => $o->{size},
        image => $o->{image},
        ssh_key => $key,
        password => $password,
        os_disk_sku => $o->{'os-disk-sku'},
        os_disk_delete => $o->{'os-disk-delete'},
        zone => $o->{zone},
    );
    return if _dry('vm', {
        action => 'add', name => $o->{name},
        detail => {
            location => $o->{location}, size => $o->{size}, image => $o->{image},
            os_disk_sku => $o->{'os-disk-sku'},
        },
    });
    _need_write('vm create');
    _out(_try('vm create', sub {
        Azure::Compute::VM::put(_token(), $o->{sub}, $o->{rg}, $o->{name}, $body, timeout => $o->{timeout});
    }));
}

sub vm_disks {
    my @args = @_;
    my $o = _opts(\@args,
        spec => [qw(sub=s rg=s name=s)],
        need => [qw(sub rg name)],
        defaults => { sub => _subdefault() },
    );
    local $Azure::Compute::VM::API = Azure::Opts::api_pin($Azure::Compute::VM::API, $o->{'api-version'});
    my $vm = _try('vm disks', sub { Azure::Compute::VM::get(_token(), $o->{sub}, $o->{rg}, $o->{name}) });
    _out(Azure::Compute::VM::disk_refs($vm));
}

sub cmd_storage {
    my $area = shift @_ // '';
    my $subcmd = shift @_ // '';
    my @args = @_;
    if ($area eq 'account') {
        return _storage_account($subcmd, \@args);
    }
    if ($area eq 'container') {
        return _storage_container($subcmd, \@args);
    }
    if ($area eq 'blob') {
        return _storage_blob($subcmd, \@args);
    }
    die "usage: azcli storage account|container|blob ...\n";
}

sub _storage_account {
    my ($subcmd, $args) = @_;
    if ($subcmd eq 'list') {
        my $o = _opts($args, spec => [qw(sub=s rg=s)], need => ['sub'], defaults => { sub => _subdefault() });
        local $Azure::Storage::Account::API = Azure::Opts::api_pin($Azure::Storage::Account::API, $o->{'api-version'});
        my $list = _try('storage account list', sub {
            my $tok = _token();
            $o->{rg}
                ? Azure::Storage::Account::list_rg($tok, $o->{sub}, $o->{rg})
                : Azure::Storage::Account::list_subscription($tok, $o->{sub});
        });
        _out($list);
        return;
    }
    if ($subcmd eq 'get') {
        my $o = _opts($args, spec => [qw(sub=s rg=s name=s)], need => [qw(sub rg name)], defaults => { sub => _subdefault() });
        local $Azure::Storage::Account::API = Azure::Opts::api_pin($Azure::Storage::Account::API, $o->{'api-version'});
        _out(_try('storage account get', sub { Azure::Storage::Account::get(_token(), $o->{sub}, $o->{rg}, $o->{name}) }));
        return;
    }
    if ($subcmd eq 'create') {
        my $o = _opts($args,
            spec => [qw(sub=s rg=s name=s location=s sku=s kind=s timeout=i)],
            init => { timeout => 1800 },
            need => [qw(sub rg name location)],
            defaults => { sub => _subdefault() },
        );
        local $Azure::Storage::Account::API = Azure::Opts::api_pin($Azure::Storage::Account::API, $o->{'api-version'});
        my $body = Azure::Storage::Account::create_body(
            name => $o->{name}, location => $o->{location}, sku => $o->{sku}, kind => $o->{kind},
        );
        return if _dry('storage-account', {
            action => 'add', name => $o->{name},
            detail => { location => $o->{location}, sku => $o->{sku}, kind => $o->{kind} },
        });
        _need_write('storage account create');
        _out(_try('storage account create', sub {
            Azure::Storage::Account::put(_token(), $o->{sub}, $o->{rg}, $o->{name}, $body, timeout => $o->{timeout});
        }));
        return;
    }
    if ($subcmd eq 'delete') {
        my $o = _opts($args, spec => [qw(sub=s rg=s name=s timeout=i)], init => { timeout => 1800 }, need => [qw(sub rg name)], defaults => { sub => _subdefault() });
        return if _dry('storage-account', { action => 'remove', name => $o->{name} });
        _need_write('storage account delete');
        local $Azure::Storage::Account::API = Azure::Opts::api_pin($Azure::Storage::Account::API, $o->{'api-version'});
        my $res = _try('storage account delete', sub {
            Azure::Storage::Account::remove(_token(), $o->{sub}, $o->{rg}, $o->{name}, timeout => $o->{timeout});
        });
        _out({ ok => \1, name => $o->{name}, result => $res });
        return;
    }
    if ($subcmd eq 'keys') {
        my $o = _opts($args, spec => [qw(sub=s rg=s name=s)], need => [qw(sub rg name)], defaults => { sub => _subdefault() });
        return if _dry('storage-keys', { action => 'keep', name => $o->{name} });
        _need_write('storage account keys');
        local $Azure::Storage::Account::API = Azure::Opts::api_pin($Azure::Storage::Account::API, $o->{'api-version'});
        _out(_try('storage account keys', sub { Azure::Storage::Account::list_keys(_token(), $o->{sub}, $o->{rg}, $o->{name}) }));
        return;
    }
    die "usage: azcli storage account list|get|create|delete|keys ...\n";
}

sub _storage_container {
    my ($subcmd, $args) = @_;
    my $need = [qw(account)];
    push @$need, 'name' if $subcmd ne 'list';
    my $o = _opts($args,
        spec => [qw(account=s name=s sas=s account-key=s suffix=s)],
        need => $need,
    );
    die "usage: azcli storage container list|create|delete ...\n" unless $subcmd =~ /^(list|create|delete)$/;
    if ($subcmd ne 'list') {
        my $action = $subcmd eq 'delete' ? 'remove' : 'add';
        return if _dry('storage-container', {
            action => $action, name => $o->{name}, detail => { account => $o->{account} },
        });
        _need_write('storage container ' . $subcmd);
    }
    my $auth = _blob_auth($o);
    my %common = (account => $o->{account}, suffix => $o->{suffix}, auth => $auth, container => $o->{name});
    if ($subcmd eq 'list') {
        _out(_try('storage container list', sub { Azure::Storage::Blob::list_containers(%common) }));
        return;
    }
    if ($subcmd eq 'create') {
        my $res = _try('storage container create', sub { Azure::Storage::Blob::create_container(%common) });
        _out({ ok => \1, name => $o->{name}, status => $res->{status} });
        return;
    }
    my $res = _try('storage container delete', sub { Azure::Storage::Blob::delete_container(%common) });
    _out({ ok => \1, name => $o->{name}, status => $res->{status} });
}

sub _storage_blob {
    my ($subcmd, $args) = @_;
    die "usage: azcli storage blob list|get|put|delete|copy ...\n"
        unless $subcmd =~ /^(list|get|put|delete|copy)$/;
    my @need = qw(account container);
    push @need, 'name' if $subcmd ne 'list';
    push @need, 'file' if $subcmd eq 'get' || $subcmd eq 'put';
    push @need, 'source-url' if $subcmd eq 'copy';
    my $o = _opts($args,
        spec => [qw(account=s container=s name=s file=s prefix=s type=s sas=s account-key=s suffix=s source-url=s size=s)],
        init => { type => 'block' },
        need => \@need,
    );
    if ($subcmd eq 'put') {
        my $type = lc($o->{type} // 'block');
        die "blob --type must be block or page\n" unless $type =~ /^(block|page)$/;
    }
    if ($subcmd ne 'list' && $subcmd ne 'get') {
        my $action = $subcmd eq 'delete' ? 'remove' : 'add';
        return if _dry('blob', {
            action => $action, name => $o->{name},
            detail => { account => $o->{account}, container => $o->{container}, type => $o->{type} },
        });
        _need_write('storage blob ' . $subcmd);
    }
    my $auth = _blob_auth($o);
    my %common = (
        account => $o->{account}, container => $o->{container}, blob => $o->{name},
        suffix => $o->{suffix}, auth => $auth,
    );
    if ($subcmd eq 'list') {
        _out(_try('storage blob list', sub { Azure::Storage::Blob::list_blobs(%common, prefix => $o->{prefix}) }));
        return;
    }
    if ($subcmd eq 'get') {
        my $n = _try('storage blob get', sub {
            Azure::Storage::Blob::get_blob_file(%common, path => $o->{file}, size => $o->{size});
        });
        _out({ ok => \1, file => $o->{file}, bytes => $n });
        return;
    }
    if ($subcmd eq 'put') {
        my $type = lc($o->{type} // 'block');
        die "blob --type must be block or page\n" unless $type =~ /^(block|page)$/;
        my $n = _try('storage blob put', sub {
            $type eq 'page'
                ? Azure::Storage::Blob::put_page_file(%common, path => $o->{file})
                : Azure::Storage::Blob::put_block_file(%common, path => $o->{file});
        });
        _out({ ok => \1, name => $o->{name}, bytes => $n, type => $type });
        return;
    }
    if ($subcmd eq 'delete') {
        my $res = _try('storage blob delete', sub { Azure::Storage::Blob::delete_blob(%common) });
        _out({ ok => \1, name => $o->{name}, status => $res->{status} });
        return;
    }
    my $res = _try('storage blob copy', sub { Azure::Storage::Blob::copy_blob(%common, source_url => $o->{'source-url'}) });
    _out({
        ok => \1,
        name => $o->{name},
        status => $res->{status},
        copyStatus => $res->{headers}{'x-ms-copy-status'},
        copyId => $res->{headers}{'x-ms-copy-id'},
    });
}

sub cmd_cost {
    my $subcmd = shift @_ // '';
    my @args = @_;
    if ($subcmd eq 'sections') {
        my $o = _opts(\@args, spec => [qw(period=s format=s)], init => { format => 'json' }, no_api => 1);
        _cost_period($o);
        _emit_cost($o, Azure::Cost::sections_report());
        return;
    }
    if ($subcmd eq 'total' || $subcmd eq 'compare') {
        my $o = _opts(\@args,
            spec => [qw(sub=s rg=s period=s format=s)],
            init => { format => 'json' },
            need => ['sub'],
            defaults => { sub => _subdefault() },
        );
        _cost_period($o);
        local $Azure::Resources::API = Azure::Opts::api_pin($Azure::Resources::API, $o->{'api-version'});
        my $resources = _try('cost ' . $subcmd, sub {
            Azure::Resources::list_resources(_token(), sub => $o->{sub}, rg => $o->{rg});
        });
        my $groups = [];
        if (!defined $o->{rg} || !length $o->{rg}) {
            $groups = _try('cost groups', sub { Azure::Resources::list_groups(_token(), $o->{sub}) });
        }
        my $ours = Azure::Cost::quote_inventory(resources => $resources, groups => $groups);
        if ($subcmd eq 'total') {
            _emit_cost($o, $ours);
            return;
        }
        my $theirs = eval { Azure::Cost::fetch_azure(token => _token(), sub => $o->{sub}) };
        if ($@) {
            my $e = $@;
            $e =~ s/\s+\z//;
            warn "cost compare: Azure total unavailable: $e\n";
            $theirs = { ok => 0, error => $e, source => 'Microsoft.CostManagement/query' };
        }
        _emit_cost($o, Azure::Cost::compare($ours, $theirs));
        return;
    }
    die "usage: azcli cost sections [--period hour|month] [--format json|text]\n"
        . "       azcli cost total [--sub ID] [--rg NAME] [--period hour|month] [--format json|text]\n"
        . "       azcli cost compare [--sub ID] [--rg NAME] [--period hour|month] [--format json|text]\n";
}

1;
