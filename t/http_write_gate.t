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
use Azure::Http;
use Azure::Network::NIC;

# reset
{
    local $ENV{AZCLI_RW};
    delete local $ENV{AZCLI_RW};
    Azure::Http::enable_write(0);
    ok(!Azure::Http::write_allowed(), 'writes off by default');
    eval {
        Azure::Http::request(
            method => 'POST',
            url    => 'https://example.invalid/x',
            token  => 't',
            body   => {},
        );
    };
    like($@, qr/write blocked|--rw/, 'POST blocked without --rw');
}

{
    Azure::Http::enable_write(1);
    ok(Azure::Http::write_allowed(), 'enable_write on');
    Azure::Http::enable_write(0);
}

{
    local $ENV{AZCLI_RW} = '1';
    Azure::Http::enable_write(0);
    Azure::Http::apply_env_write_flag();
    ok(Azure::Http::write_allowed(), 'AZCLI_RW=1 enables writes');
    Azure::Http::enable_write(0);
    delete $ENV{AZCLI_RW};
}

# GET still allowed when writes off
{
    Azure::Http::enable_write(0);
    # will fail network but must not die with write blocked
    eval {
        Azure::Http::request(
            method => 'GET',
            url    => 'https://example.invalid/nope',
            token  => 't',
        );
    };
    unlike($@, qr/write blocked/, 'GET not write-blocked');
}

# nic slim mac
{
    my $nic = {
        name => 'n1',
        location => 'eastus',
        id => '/subscriptions/x/resourceGroups/rg/providers/Microsoft.Network/networkInterfaces/n1',
        properties => {
            primary => 1,
            macAddress => '00-0d-3a-11-22-33',
            provisioningState => 'Succeeded',
            ipConfigurations => [{
                name => 'ipconfig1',
                properties => {
                    primary => 1,
                    privateIPAddress => '10.0.0.4',
                    privateIPAllocationMethod => 'Dynamic',
                    subnet => { id => '/subscriptions/x/resourceGroups/rg/providers/Microsoft.Network/virtualNetworks/v/subnets/default' },
                },
            }],
            virtualMachine => {
                id => '/subscriptions/x/resourceGroups/rg/providers/Microsoft.Compute/virtualMachines/vm1',
            },
        },
    };
    my $s = Azure::Network::NIC::slim($nic);
    is($s->{macAddress}, '00-0d-3a-11-22-33', 'mac');
    is($s->{macCanon}, '000D3A112233', 'mac canon');
    is($s->{virtualMachine}, 'vm1', 'vm basename');
    is_deeply($s->{privateIPs}, ['10.0.0.4'], 'ips');
    my $text = Azure::Network::NIC::format_text([$s], title => 't');
    like($text, qr/MAC_CANON/, 'text header');
    like($text, qr/000D3A112233/, 'text mac');
}

done_testing();
