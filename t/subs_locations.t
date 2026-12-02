#!/usr/bin/env perl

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

use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/../lib";
use Test::More;
use Azure::Subs;

{
    local $Azure::Subs::API = '2020-01-01';
    like(Azure::Subs::locations_url('sub-1'),
        qr{\Ahttps://management\.azure\.com/subscriptions/sub-1/locations\?api-version=2020-01-01\z},
        'locations url');
    eval { Azure::Subs::locations_url('') };
    like($@, qr/subscription required/, 'empty sub rejected');
    eval { Azure::Subs::locations_url(undef) };
    like($@, qr/subscription required/, 'undef sub rejected');
}

{
    local $Azure::Subs::API = '2022-12-01';
    like(Azure::Subs::locations_url('sub-1'), qr/api-version=2022-12-01/, 'pin override');
}

{
    my $s = Azure::Subs::slim_location({
        name => 'eastus',
        displayName => 'East US',
        metadata => { pairedRegion => [ { name => 'westus' } ] },
    });
    is($s->{name}, 'eastus', 'name');
    is($s->{displayName}, 'East US', 'display');
    is($s->{pairedRegion}, 'westus', 'paired');
    my $bare = Azure::Subs::slim_location({ name => 'eastus2', displayName => 'East US 2' });
    is($bare->{pairedRegion}, '', 'no pair is empty');
}

done_testing();
