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

package Azure::Arm;
use strict;
use warnings;
use Azure::Http;
use Carp qw(croak);
use JSON qw(encode_json);

sub seg {
    my ($s) = @_;
    croak "path segment required" unless defined $s && length $s;
    $s =~ s/([^A-Za-z0-9._~-])/sprintf("%%%02X", ord($1))/eg;
    return $s;
}

sub filter_location {
    my ($items, $location) = @_;
    return $items unless defined $location && length $location;
    my $want = lc $location;
    $want =~ s/\s+//g;
    return [ grep {
        my $l = lc($_->{location} // '');
        $l =~ s/\s+//g;
        $l eq $want
    } @{ $items // [] } ];
}

# https://management.azure.com/subscriptions/{sub}[/resourceGroups/{rg}]
#   [/providers/{provider}/{type}[/{name}][/{child}[/{child_name}]][/{action}]]
#   ?api-version=
sub item_url {
    my (%o) = @_;
    my $sub = $o{sub} // croak "subscription required";
    my $api = $o{api} // croak "api required";
    my $url = "https://management.azure.com/subscriptions/" . seg($sub);
    if (defined $o{rg} && length $o{rg}) {
        $url .= "/resourceGroups/" . seg($o{rg});
    }
    if (defined $o{provider} && length $o{provider}) {
        croak "type required" unless defined $o{type} && length $o{type};
        $url .= "/providers/" . seg($o{provider}) . "/" . seg($o{type});
        $url .= "/" . seg($o{name}) if defined $o{name} && length $o{name};
        if (defined $o{child} && length $o{child}) {
            $url .= "/" . seg($o{child});
            $url .= "/" . seg($o{child_name}) if defined $o{child_name} && length $o{child_name};
        }
        $url .= "/" . seg($o{action}) if defined $o{action} && length $o{action};
    }
    return $url . "?api-version=" . seg($api);
}

sub id_url {
    my ($id, $api) = @_;
    croak "id required" unless defined $id && length $id;
    croak "api required" unless defined $api && length $api;
    $id =~ s/\?.*\z//;
    if ($id =~ m{\A/}) {
        $id = 'https://management.azure.com' . $id;
    }
    return $id . "?api-version=" . seg($api);
}

sub arm_id {
    my (%o) = @_;
    for my $k (qw(sub rg provider type name)) {
        croak "$k required" unless defined $o{$k} && length $o{$k};
    }
    my $id = "/subscriptions/$o{sub}/resourceGroups/$o{rg}/providers/$o{provider}/$o{type}/$o{name}";
    if (defined $o{child} && length $o{child}) {
        croak "child_name required" unless defined $o{child_name} && length $o{child_name};
        $id .= "/$o{child}/$o{child_name}";
    }
    return $id;
}

# done | pending | failed
# 200 with provisioningState Updating is still pending.
# 200 with accessSAS and no status is done.
# ReadyToUpload is done: the disk can take a write SAS.
sub lro_phase {
    my ($http_status, $body) = @_;
    $http_status //= 0;
    return 'pending' if $http_status == 202;
    return 'failed' if $http_status >= 400;
    return 'done' if $http_status == 204;
    my $st = '';
    if (ref $body eq 'HASH') {
        $st = $body->{status} // '';
        if (!length $st && ref $body->{properties} eq 'HASH') {
            $st = $body->{properties}{provisioningState} // '';
        }
    }
    return 'failed' if $st =~ /^(Failed|Canceled|Cancelled)$/i;
    return 'pending' if $st =~ /^(InProgress|Creating|Updating|Accepted|Running)$/i;
    return 'done';
}

sub is_operation_document {
    my ($body) = @_;
    return ref $body eq 'HASH' && exists $body->{status} && !exists $body->{id};
}

sub access_sas {
    my ($body) = @_;
    return '' unless ref $body eq 'HASH';
    return $body->{accessSAS} if defined $body->{accessSAS} && length $body->{accessSAS};
    my $out = $body->{properties} && ref $body->{properties} eq 'HASH'
        ? $body->{properties}{output} : undef;
    if (ref $out eq 'HASH' && defined $out->{accessSAS} && length $out->{accessSAS}) {
        return $out->{accessSAS};
    }
    return '';
}

sub _sleep_for {
    my ($resp, $interval) = @_;
    $interval = 5 unless defined $interval && $interval >= 1;
    my $ra = ref $resp eq 'HASH' ? $resp->{headers}{'Retry-After'} : undef;
    if (defined $ra && $ra =~ /\S/) {
        return Azure::Http::retry_wait_seconds($ra, 1, time);
    }
    return $interval;
}

# $resp is Azure::Http raw_response. follow => resource URL after an
# operation document succeeds (PUT). Omit follow for beginGetAccess,
# whose result is the operation body (accessSAS), not the disk document.
sub wait_lro {
    my ($resp, $token, %opt) = @_;
    croak "lro response required" unless ref $resp eq 'HASH';
    my $timeout = $opt{timeout} // 1800;
    my $interval = $opt{interval} // 5;
    my $deadline = time + $timeout;
    my $status = $resp->{status} // 200;
    my $body = $resp->{body};
    my $poll = $resp->{headers}{'Azure-AsyncOperation'} || $resp->{headers}{Location} || '';
    my $phase = lro_phase($status, $body);
    while ($phase eq 'pending') {
        croak "async operation timed out\n" if time >= $deadline;
        my $url = length $poll ? $poll : ($opt{follow} // '');
        croak "async operation has no poll URL\n" unless length $url;
        sleep _sleep_for($resp, $interval);
        $resp = Azure::Http::request(
            method        => 'GET',
            url           => $url,
            token         => $token,
            raw_response  => 1,
            accept_status => [202],
        );
        $status = $resp->{status};
        $body = $resp->{body};
        $poll = $resp->{headers}{'Azure-AsyncOperation'} || $resp->{headers}{Location} || $poll;
        $phase = lro_phase($status, $body);
    }
    if ($phase eq 'failed') {
        my $msg = ref $body eq 'HASH' ? encode_json($body) : ($body // '');
        croak "async operation failed\n$msg";
    }
    if ($opt{follow} && is_operation_document($body)) {
        return Azure::Http::get_json($opt{follow}, $token);
    }
    return $body;
}

sub _strip_wait {
    my ($o) = @_;
    return (delete $o->{timeout}, delete $o->{interval});
}

sub get {
    my ($token, %o) = @_;
    return Azure::Http::get_json(item_url(%o), $token);
}

sub get_id {
    my ($token, $id, $api) = @_;
    return Azure::Http::get_json(id_url($id, $api), $token);
}

sub list {
    my ($token, %o) = @_;
    if (defined $o{name} && length $o{name}) {
        croak "list does not take a resource name"
            unless defined $o{child} && length $o{child};
        croak "list does not take a child name"
            if defined $o{child_name} && length $o{child_name};
    }
    return Azure::Http::get_all_pages(item_url(%o), $token);
}

sub put {
    my ($token, $body, %o) = @_;
    my ($timeout, $interval) = _strip_wait(\%o);
    my $url = item_url(%o);
    my $resp = Azure::Http::put_json($url, $token, $body);
    return wait_lro($resp, $token, follow => $url, timeout => $timeout, interval => $interval);
}

sub post {
    my ($token, $body, %o) = @_;
    my ($timeout, $interval) = _strip_wait(\%o);
    my $url = item_url(%o);
    my $resp = Azure::Http::post_json($url, $token, $body // {});
    return wait_lro($resp, $token, timeout => $timeout, interval => $interval);
}

sub remove {
    my ($token, %o) = @_;
    my ($timeout, $interval) = _strip_wait(\%o);
    my $url = item_url(%o);
    my $resp = Azure::Http::delete_json($url, $token);
    my $body = wait_lro($resp, $token, timeout => $timeout, interval => $interval);
    return $body // { status => 'Succeeded' };
}

1;
