#!/usr/bin/env perl
# Pure unit coverage for Azure::Http helpers where network is not required.
use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/../lib";
use Test::More;
use Azure::Http;

ok(Azure::Http::ua(), 'ua singleton');
is(Azure::Http::ua(), Azure::Http::ua(), 'ua same object');

# request() without url croaks
{
    eval { Azure::Http::request(method => 'GET') };
    like($@, qr/url required/, 'request requires url');
}

done_testing();
