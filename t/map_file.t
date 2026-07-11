#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/../lib";
use Test::More;
use Azure::Diff::NSG;

my $path = "$FindBin::Bin/../conf/nsg-pair-map.example.json";
ok(-f $path, 'example pair map exists');
my $map = Azure::Diff::NSG::load_name_map_file($path);
is($map->{'PRIMARY-VNET-ManagementSubnet-NSG'}, 'DR-VNET-ManagementSubnet-NSG',
    'mgmt nsg mapped');

done_testing();
