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

package Azure::Storage::Blob;
use strict;
use warnings;
use Azure::Http;
use Azure::Storage::Account;
use Azure::Storage::SharedKey;
use Azure::Compute::DiskIO;
use Carp qw(croak);
use URI::Escape qw(uri_escape);
use MIME::Base64 qw(encode_base64);
use HTTP::Date qw(time2str);

our $VERSION_HDR = '2023-11-03';
our $BLOCK = 4 * 1024 * 1024;
our $SUFFIX = 'blob.core.windows.net';

sub endpoint {
    my ($account, $suffix) = @_;
    croak "account name must be 3-24 lowercase letters or digits"
        unless Azure::Storage::Account::valid_name($account);
    $suffix = $SUFFIX unless defined $suffix && length $suffix;
    croak "suffix required" if $suffix =~ m{[/:\s]};
    return "https://$account.$suffix";
}

sub _seg {
    my ($s) = @_;
    return uri_escape($s, '^A-Za-z0-9._~-');
}

sub object_url {
    my (%o) = @_;
    my $url = endpoint($o{account}, $o{suffix});
    if (defined $o{container} && length $o{container}) {
        $url .= '/' . _seg($o{container});
        if (defined $o{blob} && length $o{blob}) {
            my @parts = split m{/}, $o{blob}, -1;
            $url .= '/' . join('/', map { _seg($_) } @parts);
        }
    }
    if (defined $o{query} && length $o{query}) {
        my $q = $o{query};
        $q =~ s/^\?//;
        $url .= ($url =~ /\?/ ? '&' : '?') . $q;
    }
    return $url;
}

sub parse_list {
    my ($xml) = @_;
    croak "xml required" unless defined $xml && length $xml;
    eval { require XML::LibXML; 1 }
        or croak "XML::LibXML is required to parse blob listings\n";
    my $doc = XML::LibXML->load_xml(string => $xml);
    my @items;
    for my $node ($doc->findnodes('//*[local-name()="Container" or local-name()="Blob"]')) {
        my ($name) = $node->findnodes('./*[local-name()="Name"]');
        next unless $name;
        my ($len) = $node->findnodes('./*[local-name()="Properties"]/*[local-name()="Content-Length"]');
        my ($btype) = $node->findnodes('./*[local-name()="Properties"]/*[local-name()="BlobType"]');
        push @items, {
            name => $name->textContent,
            contentLength => $len ? $len->textContent : '',
            blobType => $btype ? $btype->textContent : '',
        };
    }
    my ($marker) = $doc->findnodes('//*[local-name()="NextMarker"]');
    my $next = $marker ? ($marker->textContent // '') : '';
    return { items => \@items, nextMarker => $next };
}

sub request {
    my (%o) = @_;
    my $method = uc($o{method} // 'GET');
    my $url = $o{url} // croak "url required";
    my $auth = $o{auth} // {};
    if (($auth->{kind} // '') eq 'sas') {
        my $s = $auth->{sas} // croak "sas required";
        $s =~ s/^\?//;
        if ($url !~ /(?:\?|&)sig=/) {
            $url .= ($url =~ /\?/ ? '&' : '?') . $s;
        }
    }
    my $headers = { %{ $o{headers} // {} } };
    $headers->{'x-ms-version'} //= $VERSION_HDR;
    $headers->{'x-ms-date'} //= time2str(time);
    $headers->{Accept} //= '*/*';
    my $body = $o{body};
    my $len = defined $body ? length($body) : 0;
    my $token;
    if (($auth->{kind} // '') eq 'bearer') {
        $token = $auth->{token} // croak "bearer token required";
    } elsif (($auth->{kind} // '') eq 'key') {
        my ($hdr) = Azure::Storage::SharedKey::authorization(
            method => $method,
            url => $url,
            account => $auth->{account},
            key => $auth->{key},
            headers => $headers,
            content_length => $len,
            content_type => $headers->{'Content-Type'} // '',
            range => $headers->{Range} // '',
        );
        $headers->{Authorization} = $hdr;
    } elsif (($auth->{kind} // '') eq 'sas' || ($auth->{kind} // '') eq '') {
        # SAS is already on the URL. An empty kind is only valid for SAS URLs.
    } else {
        croak "unknown blob auth kind '$auth->{kind}'";
    }
    return Azure::Http::request(
        method   => $method,
        url      => $url,
        token    => $token,
        headers  => $headers,
        body     => $body,
        raw_body => 1,
        accept_status => $o{accept_status},
    );
}

sub _paged {
    my ($auth, $base_query, $url_without_query) = @_;
    my @all;
    my $marker = '';
    while (1) {
        my $q = $base_query;
        $q .= '&marker=' . uri_escape($marker) if length $marker;
        my $res = request(
            method => 'GET',
            url => $url_without_query . '?' . $q,
            auth => $auth,
        );
        my $parsed = parse_list($res->{content} // '');
        push @all, @{ $parsed->{items} };
        $marker = $parsed->{nextMarker} // '';
        last unless length $marker;
    }
    return \@all;
}

sub list_containers {
    my (%o) = @_;
    my $url = endpoint($o{account}, $o{suffix});
    return _paged($o{auth}, 'comp=list', $url . '/');
}

sub create_container {
    my (%o) = @_;
    croak "container required" unless defined $o{container} && length $o{container};
    return request(
        method => 'PUT',
        url => object_url(%o, query => 'restype=container'),
        auth => $o{auth},
        body => '',
        headers => { 'Content-Type' => 'application/octet-stream' },
    );
}

sub delete_container {
    my (%o) = @_;
    croak "container required" unless defined $o{container} && length $o{container};
    return request(
        method => 'DELETE',
        url => object_url(%o, query => 'restype=container'),
        auth => $o{auth},
    );
}

sub list_blobs {
    my (%o) = @_;
    croak "container required" unless defined $o{container} && length $o{container};
    my $q = 'restype=container&comp=list';
    $q .= '&prefix=' . uri_escape($o{prefix}) if defined $o{prefix} && length $o{prefix};
    my $url = object_url(account => $o{account}, suffix => $o{suffix}, container => $o{container});
    return _paged($o{auth}, $q, $url);
}

sub delete_blob {
    my (%o) = @_;
    croak "blob required" unless defined $o{blob} && length $o{blob};
    return request(
        method => 'DELETE',
        url => object_url(%o),
        auth => $o{auth},
    );
}

sub get_blob_file {
    my (%o) = @_;
    croak "path required" unless defined $o{path} && length $o{path};
    croak "blob required" unless defined $o{blob} && length $o{blob};
    my $url = object_url(%o);
    open my $out, '>:raw', $o{path} or croak "open $o{path}: $!";
    my $got = 0;
    if (defined $o{size} && $o{size} =~ /^\d+$/ && $o{size} > 0) {
        for my $r (@{ Azure::Compute::DiskIO::page_ranges($o{size}, $BLOCK) }) {
            my $res = request(
                method => 'GET',
                url => $url,
                auth => $o{auth},
                accept_status => [206],
                headers => { Range => "bytes=$r->{start}-$r->{end}" },
            );
            my $chunk = $res->{content} // '';
            print {$out} $chunk;
            $got += length($chunk);
        }
    } else {
        my $res = request(method => 'GET', url => $url, auth => $o{auth});
        my $chunk = $res->{content} // '';
        print {$out} $chunk;
        $got = length($chunk);
    }
    close $out;
    return $got;
}

sub put_block_file {
    my (%o) = @_;
    croak "path required" unless defined $o{path} && -f $o{path};
    croak "blob required" unless defined $o{blob} && length $o{blob};
    my $size = -s $o{path};
    my $url = object_url(%o);
    if ($size == 0) {
        request(
            method => 'PUT',
            url => $url,
            auth => $o{auth},
            body => '',
            headers => {
                'x-ms-blob-type' => 'BlockBlob',
                'Content-Type' => 'application/octet-stream',
            },
        );
        return 0;
    }
    open my $fh, '<:raw', $o{path} or croak "open $o{path}: $!";
    my @ids;
    my $i = 0;
    my $sent = 0;
    while ($sent < $size) {
        my $n = $BLOCK;
        $n = $size - $sent if $sent + $n > $size;
        my $buf;
        my $got = read($fh, $buf, $n);
        croak "short read" unless defined $got && $got == $n;
        my $id = encode_base64(sprintf("%06d", $i), '');
        request(
            method => 'PUT',
            url => $url . '?comp=block&blockid=' . uri_escape($id),
            auth => $o{auth},
            body => $buf,
            headers => { 'Content-Type' => 'application/octet-stream' },
        );
        push @ids, $id;
        $sent += $n;
        $i++;
    }
    close $fh;
    my $xml = '<?xml version="1.0" encoding="utf-8"?><BlockList>'
        . join('', map { "<Latest>$_</Latest>" } @ids)
        . '</BlockList>';
    request(
        method => 'PUT',
        url => $url . '?comp=blocklist',
        auth => $o{auth},
        body => $xml,
        headers => { 'Content-Type' => 'application/xml' },
    );
    return $sent;
}

sub put_page_file {
    my (%o) = @_;
    croak "path required" unless defined $o{path} && -f $o{path};
    croak "blob required" unless defined $o{blob} && length $o{blob};
    my $size = -s $o{path};
    croak "page blob size must be a multiple of 512" if $size % 512;
    croak "page blob must be non-empty" if $size == 0;
    my $url = object_url(%o);
    request(
        method => 'PUT',
        url => $url,
        auth => $o{auth},
        body => '',
        headers => {
            'x-ms-blob-type' => 'PageBlob',
            'x-ms-blob-content-length' => $size,
            'Content-Type' => 'application/octet-stream',
        },
    );
    open my $fh, '<:raw', $o{path} or croak "open $o{path}: $!";
    for my $r (@{ Azure::Compute::DiskIO::page_ranges($size, $Azure::Compute::DiskIO::PAGE) }) {
        seek $fh, $r->{start}, 0 or croak "seek: $!";
        my $buf;
        my $n = read($fh, $buf, $r->{length});
        croak "short read" unless defined $n && $n == $r->{length};
        request(
            method => 'PUT',
            url => $url . '?comp=page',
            auth => $o{auth},
            body => $buf,
            headers => {
                'Content-Type' => 'application/octet-stream',
                'x-ms-page-write' => 'update',
                'x-ms-range' => "bytes=$r->{start}-$r->{end}",
            },
        );
    }
    close $fh;
    return $size;
}

sub copy_blob {
    my (%o) = @_;
    croak "blob required" unless defined $o{blob} && length $o{blob};
    croak "source_url required" unless defined $o{source_url} && length $o{source_url};
    return request(
        method => 'PUT',
        url => object_url(%o),
        auth => $o{auth},
        body => '',
        headers => {
            'x-ms-copy-source' => $o{source_url},
            'Content-Type' => 'application/octet-stream',
        },
    );
}

1;
