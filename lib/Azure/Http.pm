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

package Azure::Http;
use strict;
use warnings;
use LWP::UserAgent;
use HTTP::Request;
use JSON qw(decode_json encode_json);
use Carp qw(croak);

our $VERSION = '0.1';

my $UA;

sub ua {
    $UA ||= LWP::UserAgent->new(
        agent   => "azcli-perl/$VERSION",
        timeout => 60,
        keep_alive => 1,
    );
    return $UA;
}

sub request {
    my (%arg) = @_;
    my $method  = uc($arg{method} // 'GET');
    my $url     = $arg{url} // croak "url required";
    my $token   = $arg{token};
    my $body    = $arg{body};    # hashref → JSON, or raw string
    my $headers = $arg{headers} // {};

    my $req = HTTP::Request->new($method, $url);
    $req->header(Authorization => "Bearer $token") if defined $token && length $token;
    $req->header(Accept => 'application/json');
    while (my ($k, $v) = each %$headers) {
        $req->header($k => $v);
    }
    if (defined $body) {
        my $raw = ref($body) ? encode_json($body) : $body;
        $req->content($raw);
        $req->header('Content-Type' => 'application/json') unless $req->header('Content-Type');
    }

    my $tries = 0;
    while (1) {
        $tries++;
        my $res = ua()->request($req);
        if ($res->code == 429 || $res->code == 503) {
            my $wait = $res->header('Retry-After') // (2 ** $tries);
            $wait = 30 if $wait > 30;
            last if $tries > 5;
            sleep $wait;
            next;
        }
        unless ($res->is_success) {
            my $err = $res->status_line;
            my $c = $res->decoded_content // '';
            $c = substr($c, 0, 800) if length($c) > 800;
            croak "HTTP $method $url failed: $err\n$c";
        }
        my $content = $res->decoded_content // '';
        return undef if $content eq '';
        return decode_json($content);
    }
    croak "HTTP $method $url: too many retries";
}

sub get_json {
    my ($url, $token) = @_;
    return request(method => 'GET', url => $url, token => $token);
}

sub get_all_pages {
    my ($url, $token) = @_;
    my @items;
    while ($url) {
        my $data = get_json($url, $token);
        if (ref($data) eq 'HASH' && ref($data->{value}) eq 'ARRAY') {
            push @items, @{ $data->{value} };
            $url = $data->{nextLink};
        } else {
            return $data; # non-paged
        }
    }
    return \@items;
}

1;
