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

package Azure::Vmcli::State;
use strict;
use warnings;
use Carp qw(croak);
use JSON qw(decode_json encode_json);
use File::Path qw(make_path);
use Time::Piece;

# Local naming state until the restore-point name convention changes.
# AZCLI_VMCLI_DIR overrides $HOME/.local/vmcli (tests).
# counters.json is a list of {collection, next} rows.
# list-restore-points.json records subscriptions whose point list returned
# 403, so a later run does not ask again.

sub dir {
    my $d = $ENV{AZCLI_VMCLI_DIR};
    if (!defined $d || !length $d) {
        my $home = $ENV{HOME};
        croak "HOME is unset; cannot locate ~/.local/vmcli\n" unless defined $home && length $home;
        $d = "$home/.local/vmcli";
    }
    return $d;
}

sub ensure_dir {
    my $d = dir();
    if (!-d $d) {
        make_path($d, { mode => 0700, error => \my $err });
        if ($err && @$err) {
            my ($f, $msg) = %{ $err->[0] };
            croak "mkdir $f: $msg\n";
        }
    }
    chmod 0700, $d;
    return $d;
}

sub counters_path { return dir() . '/counters.json'; }
sub deny_path     { return dir() . '/list-restore-points.json'; }

sub _read_json {
    my ($path, $empty) = @_;
    return $empty unless -f $path;
    open my $fh, '<', $path or croak "read $path: $!\n";
    local $/;
    my $raw = <$fh>;
    close $fh;
    return $empty if !defined $raw || $raw !~ /\S/;
    my $data = eval { decode_json($raw) };
    croak "bad JSON in $path: $@\n" if $@;
    return $data;
}

sub _write_json {
    my ($path, $data) = @_;
    ensure_dir();
    my $tmp = "$path.tmp.$$";
    open my $fh, '>', $tmp or croak "write $tmp: $!\n";
    print $fh encode_json($data);
    print $fh "\n";
    close $fh or croak "close $tmp: $!\n";
    chmod 0600, $tmp;
    rename $tmp, $path or croak "rename $tmp $path: $!\n";
    return $path;
}

sub read_counters {
    my $data = _read_json(counters_path(), []);
    croak "counters.json must be a list\n" unless ref $data eq 'ARRAY';
    return $data;
}

sub write_counters {
    my ($list) = @_;
    croak "counters must be a list\n" unless ref $list eq 'ARRAY';
    return _write_json(counters_path(), $list);
}

sub next_for {
    my ($list, $collection) = @_;
    croak "collection required" unless defined $collection && length $collection;
    for my $row (@{ $list // [] }) {
        next unless ref $row eq 'HASH';
        next unless ($row->{collection} // '') eq $collection;
        my $n = $row->{next} // 0;
        return $n =~ /^\d+\z/ ? $n + 0 : 0;
    }
    return 0;
}

sub set_next {
    my ($list, $collection, $next) = @_;
    croak "collection required" unless defined $collection && length $collection;
    croak "next must be an integer" unless defined $next && $next =~ /^\d+\z/;
    $next += 0;
    for my $row (@$list) {
        next unless ref $row eq 'HASH';
        if (($row->{collection} // '') eq $collection) {
            $row->{next} = $next;
            return $list;
        }
    }
    push @$list, { collection => $collection, next => $next + 0 };
    return $list;
}

sub _deny_doc {
    my $data = _read_json(deny_path(), { subscriptions => {} });
    if (ref $data ne 'HASH') {
        croak "list-restore-points.json must be an object\n";
    }
    $data->{subscriptions} = {} unless ref $data->{subscriptions} eq 'HASH';
    return $data;
}

sub list_denied {
    my ($sub) = @_;
    croak "subscription required" unless defined $sub && length $sub;
    my $doc = _deny_doc();
    return $doc->{subscriptions}{$sub} ? 1 : 0;
}

# One 403 teaches. Later runs skip the list for this subscription.
sub remember_denied {
    my ($sub, $status, $error) = @_;
    croak "subscription required" unless defined $sub && length $sub;
    my $doc = _deny_doc();
    my $msg = $error // '';
    $msg =~ s/\s+/ /g;
    $msg = substr($msg, 0, 240);
    $doc->{subscriptions}{$sub} = {
        status => $status // 403,
        at     => gmtime->strftime('%Y-%m-%dT%H:%M:%SZ'),
        error  => $msg,
    };
    _write_json(deny_path(), $doc);
    return $doc->{subscriptions}{$sub};
}

1;
