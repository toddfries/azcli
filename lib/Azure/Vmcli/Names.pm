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

package Azure::Vmcli::Names;
use strict;
use warnings;
use Carp qw(croak);

# Restore point names until a different convention is chosen.
# First point in a collection is vmcli-helloworld0.
our $PREFIX = 'vmcli-helloworld';

sub point_name {
    my ($n) = @_;
    croak "index required" unless defined $n && $n =~ /^\d+\z/;
    return $PREFIX . $n;
}

sub index_of {
    my ($name) = @_;
    return undef unless defined $name;
    return $1 + 0 if $name =~ /\Avmcli-helloworld(\d+)\z/;
    return undef;
}

# local_next is the next index stored for this collection (0 if new).
# remote_names: array of existing point names, or undef when list was skipped.
# Next index is the max of the local counter and (highest remote index + 1).
sub next_index {
    my (%o) = @_;
    my $n = $o{local_next} // 0;
    croak "local_next must be an integer" unless $n =~ /^\d+\z/;
    $n += 0;
    my $remote = $o{remote_names};
    if (defined $remote) {
        croak "remote_names must be an array" unless ref $remote eq 'ARRAY';
        for my $name (@$remote) {
            my $i = index_of($name);
            next unless defined $i;
            my $cand = $i + 1;
            $n = $cand if $cand > $n;
        }
    }
    return $n;
}

# One collection per VM. Caller may override with --collection.
sub default_collection {
    my ($vm_name) = @_;
    croak "vm name required" unless defined $vm_name && length $vm_name;
    my $safe = $vm_name;
    $safe =~ s/[^A-Za-z0-9._-]/-/g;
    $safe =~ s/^-+//;
    $safe =~ s/-+$//;
    croak "vm name has no usable characters" unless length $safe;
    return "vmcli-$safe";
}

1;
