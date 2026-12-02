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

package Azure::Storage::SharedKey;
use strict;
use warnings;
use Carp qw(croak);
use URI;
use URI::Escape qw(uri_unescape);
use Digest::SHA qw(hmac_sha256);
use MIME::Base64 qw(encode_base64 decode_base64);

# Shared Key for Blob service, x-ms-version after 2015-02-21.
# Content-Length is an empty field when the body length is 0.
# Date is empty because the request sends x-ms-date.

sub canonical_headers {
    my ($headers) = @_;
    $headers //= {};
    my @rows;
    for my $k (keys %$headers) {
        next unless lc($k) =~ /^x-ms-/;
        my $v = $headers->{$k} // '';
        $v =~ s/[ \t]*\r?\n[ \t]*/ /g;
        $v =~ s/^\s+|\s+$//g;
        push @rows, lc($k) . ':' . $v;
    }
    @rows = sort @rows;
    return join('', map { "$_\n" } @rows);
}

sub canonical_resource {
    my ($account, $url) = @_;
    croak "account required" unless defined $account && length $account;
    croak "url required" unless defined $url && length $url;
    my $u = URI->new($url);
    my $path = $u->path;
    $path = '/' if !defined $path || $path eq '';
    my $cr = "/$account$path";
    my %q;
    my $query = $u->query // '';
    for my $pair (split /&/, $query) {
        next unless length $pair;
        my ($k, $v) = split /=/, $pair, 2;
        $v //= '';
        $k = lc uri_unescape($k);
        $v = uri_unescape($v);
        push @{ $q{$k} }, $v;
    }
    for my $k (sort keys %q) {
        my @vals = sort @{ $q{$k} };
        $cr .= "\n$k:" . join(',', @vals);
    }
    return $cr;
}

sub string_to_sign {
    my (%o) = @_;
    my $method = uc($o{method} // croak "method required");
    my $len = $o{content_length};
    my $len_field = (defined $len && $len =~ /^\d+$/ && $len > 0) ? $len : '';
    my $headers = $o{headers} // {};
    my @std = (
        $method,
        $o{content_encoding} // '',
        $o{content_language} // '',
        $len_field,
        $o{content_md5} // '',
        $o{content_type} // ($headers->{'Content-Type'} // ''),
        '',
        $o{if_modified_since} // '',
        $o{if_match} // '',
        $o{if_none_match} // '',
        $o{if_unmodified_since} // '',
        $o{range} // ($headers->{Range} // ''),
    );
    return join("\n", @std) . "\n"
        . canonical_headers($headers)
        . canonical_resource($o{account}, $o{url});
}

sub authorization {
    my (%o) = @_;
    my $key = $o{key} // croak "key required";
    my $account = $o{account} // croak "account required";
    my $sts = string_to_sign(%o);
    my $sig = encode_base64(hmac_sha256($sts, decode_base64($key)), '');
    return ("SharedKey $account:$sig", $sts);
}

1;
