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
use File::Temp qw(tempdir);
use File::Spec;

require "$FindBin::Bin/../examples/nsg2git";

sub _rule {
    my (%p) = @_;
    return {
        name => $p{name},
        properties => {
            priority => $p{priority} // 100,
            direction => $p{direction},
            access => $p{access} // 'Allow',
            protocol => 'Tcp',
            sourceAddressPrefix => '*',
            destinationAddressPrefix => '*',
            sourcePortRange => '*',
            destinationPortRange => $p{dport} // '22',
            description => $p{description} // '',
        },
    };
}

sub _nsg {
    my (%p) = @_;
    return {
        name => $p{name},
        location => $p{location} // 'eastus',
        id => "/subscriptions/$p{sub}/resourceGroups/$p{rg}/providers/Microsoft.Network/networkSecurityGroups/$p{name}",
        etag => 'W/"noise"',
        properties => {
            provisioningState => 'Succeeded',
            securityRules => $p{rules},
        },
    };
}

my $dir = tempdir(CLEANUP => 1);
my @nsg_calls;
my $result = Nsg2Git::run(
    dir => $dir,
    token => sub { 'tok' },
    list_subs => sub {
        return [
            { subscriptionId => 'sub-a', tenantId => 'tenant-a', state => 'Enabled' },
            { subscriptionId => 'sub-b', tenantId => 'tenant-a', state => 'Disabled' },
            { subscriptionId => 'sub-c', tenantId => 'tenant-b', state => 'Enabled' },
        ];
    },
    list_nsgs => sub {
        my ($token, $sid) = @_;
        push @nsg_calls, $sid;
        is($token, 'tok', 'token is the one from this process');
        if ($sid eq 'sub-a') {
            return [
                _nsg(sub => $sid, rg => 'rg-a', name => 'app', rules => [
                    _rule(name => 'allow-ssh', direction => 'Inbound', dport => '22'),
                    _rule(name => 'deny-out', direction => 'Outbound', priority => 200, dport => '443'),
                ]),
                _nsg(sub => $sid, rg => 'rg-a', name => 'extra', rules => [
                    _rule(name => 'watch', direction => 'Audit', dport => '53'),
                ]),
            ];
        }
        if ($sid eq 'sub-c') {
            return [
                _nsg(sub => $sid, rg => 'rg-c', name => 'edge', location => 'westus', rules => [
                    _rule(name => 'allow-web', direction => 'Inbound', dport => '80'),
                ]),
            ];
        }
        die "disabled subscription was listed: $sid";
    },
);

is_deeply(\@nsg_calls, ['sub-a', 'sub-c'], 'disabled subscription is not listed');
is($result->{subscriptions}, 2, 'two subscriptions written');
is($result->{tenants}, 2, 'two tenants');
is($result->{skipped}, 1, 'disabled subscription counted as skipped');

my $in = File::Spec->catfile($dir, 't-tenant-a', 'rg-rg-a', 'nsg-app', 'inbound.nsg');
my $out = File::Spec->catfile($dir, 't-tenant-a', 'rg-rg-a', 'nsg-app', 'outbound.nsg');
my $audit = File::Spec->catfile($dir, 't-tenant-a', 'rg-rg-a', 'nsg-extra', 'audit.nsg');
my $other = File::Spec->catfile($dir, 't-tenant-b', 'rg-rg-c', 'nsg-edge', 'inbound.nsg');
ok(-f $in, 'inbound file');
ok(-f $out, 'outbound file');
ok(-f $audit, 'a third direction is its own file');
ok(-f $other, 'second tenant has its own tree');

open my $fh, '<', $in or die $!;
my $body = do { local $/; <$fh> };
close $fh;
like($body, qr/^name app\nrg rg-a\nlocation eastus\n/, 'git identity header');
like($body, qr/allow-ssh/, 'inbound file has the inbound rule');
unlike($body, qr/deny-out/, 'inbound file omits the outbound rule');
unlike($body, qr/W\/"noise"|Succeeded/, 'file omits etag and provisioning state');

open my $oh, '<', $out or die $!;
my $obody = do { local $/; <$oh> };
close $oh;
like($obody, qr/deny-out/, 'outbound file has the outbound rule');
unlike($obody, qr/allow-ssh/, 'outbound file omits the inbound rule');

my $again = eval {
    Nsg2Git::run(
        dir => $dir,
        token => sub { 'tok' },
        list_subs => sub {
            return [
                { subscriptionId => 'sub-a', tenantId => 'tenant-a', state => 'Enabled' },
                { subscriptionId => 'sub-d', tenantId => 'tenant-a', state => 'Enabled' },
            ];
        },
        list_nsgs => sub {
            my ($token, $sid) = @_;
            return [ _nsg(sub => $sid, rg => 'rg-a', name => 'app', rules => [
                _rule(name => 'allow-ssh', direction => 'Inbound'),
            ]) ];
        },
    );
};
like($@, qr/already holds subscription sub-a/, 'same path from another subscription stops');
ok(!defined $again, 'collision does not return a tree');

eval { Nsg2Git::main() };
like($@, qr/usage: nsg2git -d targetdir/, 'missing -d is a usage error');

done_testing();
