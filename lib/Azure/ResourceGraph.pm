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

package Azure::ResourceGraph;
use strict;
use warnings;
use Azure::Http;
use Carp qw(croak);
use JSON qw(decode_json);

# Azure Resource Graph query. This POST does not change a resource.
our $API = '2021-03-01';
our $TOP = 1000;
our $PAGE_LIMIT = 100;

sub query_url {
    my ($api) = @_;
    $api = $API unless defined $api && length $api;
    return 'https://management.azure.com/providers/Microsoft.ResourceGraph/resources'
        . '?api-version=' . $api;
}

sub _objects {
    my ($data) = @_;
    return [ grep { ref $_ eq 'HASH' } @$data ] if ref $data eq 'ARRAY';
    return [] unless ref $data eq 'HASH';
    my $cols = $data->{columns};
    my $rows = $data->{rows};
    return [] unless ref $cols eq 'ARRAY' && ref $rows eq 'ARRAY';
    my @names = map { ref $_ eq 'HASH' ? ($_->{name} // '') : '' } @$cols;
    my @out;
    for my $row (@$rows) {
        next unless ref $row eq 'ARRAY';
        my %o;
        for my $i (0 .. $#names) {
            next if $names[$i] eq '';
            $o{ $names[$i] } = $row->[$i];
        }
        if (defined $o{properties} && !ref $o{properties} && $o{properties} =~ /\A[\[\{]/) {
            my $parsed = eval { decode_json($o{properties}) };
            $o{properties} = $parsed if ref $parsed eq 'HASH';
        }
        push @out, \%o;
    }
    return \@out;
}

# One subscription, one Kusto string. Follows $skipToken. Returns object rows.
sub query {
    my ($token, $sub, $kql, %o) = @_;
    croak "token required" unless defined $token && length $token;
    croak "subscription required" unless defined $sub && length $sub;
    croak "query required" unless defined $kql && length $kql;
    my $url = query_url($o{api});
    my $skip = '';
    my %seen;
    my @all;
    for my $page (1 .. $PAGE_LIMIT) {
        my $options = {
            '$top' => $TOP,
            resultFormat => 'objectArray',
        };
        $options->{'$skipToken'} = $skip if length $skip;
        my $res = Azure::Http::request(
            method => 'POST',
            url => $url,
            token => $token,
            body => {
                subscriptions => [ $sub ],
                query => $kql,
                options => $options,
            },
            read_query => 1,
        );
        croak "resource graph returned no body\n" unless ref $res eq 'HASH';
        my $batch = _objects($res->{data});
        push @all, @$batch;
        my $next = $res->{'$skipToken'} // '';
        last if $next eq '' || !@$batch;
        croak "resource graph skipToken repeated\n" if $seen{$next};
        $seen{$next} = 1;
        $skip = $next;
        croak "resource graph page limit\n" if $page == $PAGE_LIMIT;
    }
    return \@all;
}

1;
