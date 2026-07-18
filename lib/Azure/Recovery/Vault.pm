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

package Azure::Recovery::Vault;
use strict;
use warnings;
use Azure::Http;
use Carp qw(croak);

# Recovery Services vaults (shared by Backup + Site Recovery).
our $API = '2023-04-01';

sub list_subscription {
    my ($token, $sub) = @_;
    croak "subscription required" unless $sub;
    my $url = "https://management.azure.com/subscriptions/$sub/providers/Microsoft.RecoveryServices/vaults?api-version=$API";
    return Azure::Http::get_all_pages($url, $token);
}

sub list_rg {
    my ($token, $sub, $rg) = @_;
    croak "subscription required" unless $sub;
    croak "resource group required" unless $rg;
    my $url = "https://management.azure.com/subscriptions/$sub/resourceGroups/$rg/providers/Microsoft.RecoveryServices/vaults?api-version=$API";
    return Azure::Http::get_all_pages($url, $token);
}

sub resource_group_from_id {
    my ($id) = @_;
    return '' unless defined $id && length $id;
    if ($id =~ m{/resourceGroups/([^/]+)/}i) {
        return $1;
    }
    return '';
}

sub slim {
    my ($v) = @_;
    return undef unless $v && ref $v eq 'HASH';
    return {
        name          => $v->{name},
        location      => $v->{location},
        resourceGroup => resource_group_from_id($v->{id} // ''),
        id            => $v->{id},
    };
}

1;
