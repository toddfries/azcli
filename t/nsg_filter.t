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
use Azure::Network::NSG;

my $list = [
    { name => 'a', location => 'northeurope' },
    { name => 'b', location => 'North Europe' },  # space + case variant of northeurope? 
    # Azure uses "northeurope" not "North Europe" with space for that region;
    # use an explicit spaced name that normalizes distinctly:
    { name => 'c', location => 'South East Asia' },
    { name => 'd', location => 'westeurope' },
    { name => 'e', location => undef },
];

# normalize: lc + strip spaces → northeurope, northeurope, southeastasia, westeurope
is_deeply(
    [ map { $_->{name} } @{ Azure::Network::NSG::filter_location($list, 'northeurope') } ],
    ['a', 'b'],
    'filter northeurope matches spaced case variant'
);

is_deeply(
    [ map { $_->{name} } @{ Azure::Network::NSG::filter_location($list, 'southeastasia') } ],
    ['c'],
    'filter strips spaces and case'
);

is_deeply(
    [ map { $_->{name} } @{ Azure::Network::NSG::filter_location($list, 'westeurope') } ],
    ['d'],
    'filter westeurope'
);

is(scalar @{ Azure::Network::NSG::filter_location($list, 'japaneast') }, 0, 'no match');
is(scalar @{ Azure::Network::NSG::filter_location($list, undef) }, 5, 'undef location returns all');
is(scalar @{ Azure::Network::NSG::filter_location($list, '') }, 5, 'empty location returns all');

eval { Azure::Network::NSG::list_subscription('tok', undef) };
like($@, qr/subscription required/, 'list_subscription requires sub');

done_testing();
