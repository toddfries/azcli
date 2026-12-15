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
use JSON qw(decode_json encode_json);
use HTTP::Response;
use Azure::Http;
use Azure::Inventory::Updates;
use Azure::ResourceGraph;

my $sub = '00000000-0000-0000-0000-000000000002';

sub _id {
    my ($rg, $vm, $patch) = @_;
    return "/subscriptions/$sub/resourceGroups/$rg/providers/Microsoft.Compute/virtualMachines/$vm"
        . "/patchAssessmentResults/latest/softwarePatches/$patch";
}

is(Azure::Inventory::Updates::class_bucket(['Critical Updates']), 'critical', 'critical bucket');
is(Azure::Inventory::Updates::class_bucket(['Security Updates']), 'security', 'security bucket');
is(Azure::Inventory::Updates::class_bucket(['Critical', 'Security']), 'critical', 'critical wins');
is(Azure::Inventory::Updates::class_bucket('Definition Updates'), 'other', 'definition is other');
is(Azure::Inventory::Updates::class_bucket('Others'), 'other', 'linux others is other');
is(Azure::Inventory::Updates::class_bucket(undef), 'other', 'missing class is other');

like($Azure::Inventory::Updates::QUERY, qr/softwarepatches/, 'query reads pending patches');
unlike($Azure::Inventory::Updates::QUERY, qr/\$opt|resourceGroup eq/, 'query has no caller filter');

my $critical = decode_json('{"patchName":"2026-12 Cumulative Update","kbId":"5000001","classifications":["Critical Updates"],"rebootRequired":true,"lastModifiedDateTime":"2026-12-14T18:00:00Z","publishedDateTime":"2026-12-09T00:00:00Z"}');
my $security = decode_json('{"patchName":"bash","version":"5.2.15","classifications":["Security"],"rebootRequired":false,"lastModifiedDateTime":"2026-12-14T18:05:00Z"}');
my $definition = decode_json('{"patchName":"Defender definition","Kbid":"2267602","classifications":["Definition Updates"],"rebootRequired":false,"lastModifiedDateTime":"2026-12-14T18:06:00Z"}');

my $items = [
    {
        id => _id('rg-b', 'web1', 'cu'),
        name => 'cu',
        location => 'eastus2',
        resourceGroup => 'rg-b',
        properties => $critical,
    },
    {
        id => _id('rg-a', 'db1', 'bash'),
        name => 'bash',
        location => 'East US 2',
        resourceGroup => 'rg-a',
        properties => $security,
    },
    {
        id => _id('rg-b', 'web1', 'def'),
        name => 'def',
        location => 'eastus2',
        resourceGroup => 'rg-b',
        properties => $definition,
    },
    {
        id => "/subscriptions/$sub/resourceGroups/rg-a/providers/Microsoft.HybridCompute/machines/arc1/patchAssessmentResults/latest/softwarePatches/pkg",
        name => 'arc-pkg',
        location => 'eastus2',
        resourceGroup => 'rg-a',
        properties => $security,
    },
];

my $report = Azure::Inventory::Updates::updates_report($sub, $items);
is($report->{count}, 3, 'arc machine is omitted');
is($report->{updates}[0]{vm}, 'db1', 'linux vm sorts first by resource group');
is($report->{updates}[0]{class}, 'security', 'package class');
is($report->{updates}[0]{version}, '5.2.15', 'linux version');
is($report->{updates}[0]{reboot}, 'no', 'published false is no');
is($report->{updates}[0]{kb}, '', 'linux row has no kb');
is($report->{updates}[1]{class}, 'critical', 'critical sorts before other on the same vm');
is($report->{updates}[1]{kb}, '5000001', 'windows kb');
is($report->{updates}[1]{reboot}, 'yes', 'reboot required is yes');
is($report->{updates}[1]{published}, '2026-12-09T00:00:00Z', 'published time is kept');
is($report->{updates}[2]{class}, 'other', 'definition bucket');
is($report->{updates}[2]{kb}, '2267602', 'Kbid is accepted');
is($report->{updates}[2]{classification}, 'Definition Updates', 'vendor class is kept');

my $one = Azure::Inventory::Updates::updates_report($sub, $items, name => 'web1');
is($one->{count}, 2, 'name keeps that vm');
my @other = grep { $_->{vm} eq 'db1' } @{ $one->{updates} };
is(scalar @other, 0, 'other vm is filtered');

my $region = Azure::Inventory::Updates::updates_report($sub, $items, location => 'eastus2');
is($region->{count}, 3, 'location match ignores spaces and case');

my $sec = Azure::Inventory::Updates::updates_report($sub, $items, class => 'security');
is($sec->{count}, 1, 'class security keeps one row');
is($sec->{updates}[0]{vm}, 'db1', 'class security is the package row');
is($sec->{updates}[0]{class}, 'security', 'kept bucket is security');

my $crit = Azure::Inventory::Updates::updates_report($sub, $items, class => 'CRITICAL');
is($crit->{count}, 1, 'class match ignores case');
is($crit->{updates}[0]{kb}, '5000001', 'critical row is the windows update');

my $named = Azure::Inventory::Updates::updates_report($sub, $items,
    name => 'web1', class => 'other');
is($named->{count}, 1, 'class and name both apply');
is($named->{updates}[0]{kb}, '2267602', 'other row on that vm');

eval { Azure::Inventory::Updates::updates_report($sub, $items, class => 'Definition Updates') };
like($@, qr/invalid class/, 'vendor string is not a class filter');

my $text = Azure::Inventory::Updates::format_updates_text($report);
like($text, qr/^updates  3/, 'text count');
like($text, qr/\bcritical\b/, 'text names critical');
like($text, qr/\bsecurity\b/, 'text names security');
like($text, qr/\bother\b/, 'text names other');
like($text, qr/5000001/, 'text shows the kb');
unlike($text, qr/arc-pkg/, 'text omits the arc machine');

my @bodies;
my $calls = 0;
{
    local $Azure::Http::SEND = sub {
        my ($req) = @_;
        my $body = decode_json($req->content);
        push @bodies, $body;
        $calls++;
        if ($calls == 1) {
            return HTTP::Response->new(200, 'OK', ['Content-Type' => 'application/json'], encode_json({
                data => [ $items->[0] ],
                '$skipToken' => 'page2',
            }));
        }
        return HTTP::Response->new(200, 'OK', ['Content-Type' => 'application/json'], encode_json({
            data => {
                columns => [ { name => 'id' }, { name => 'name' }, { name => 'location' },
                    { name => 'resourceGroup' }, { name => 'properties' } ],
                rows => [[
                    $items->[1]{id}, 'bash', 'eastus2', 'rg-a',
                    '{"patchName":"bash","classifications":["Security"],"version":"5.2.15"}',
                ]],
            },
        }));
    };
    Azure::Http::enable_write(0);
    my $rows = Azure::ResourceGraph::query('tok', $sub, $Azure::Inventory::Updates::QUERY);
    is($calls, 2, 'skipToken fetches the next page');
    is(scalar(@$rows), 2, 'both pages are kept');
    is($rows->[1]{properties}{patchName}, 'bash', 'table properties are decoded');
}
is_deeply($bodies[0]{subscriptions}, [$sub], 'query is one subscription');
is($bodies[0]{query}, $Azure::Inventory::Updates::QUERY, 'query text is the fixed assessment');
is($bodies[0]{options}{resultFormat}, 'objectArray', 'resultFormat is objectArray');
isnt($bodies[0]{options}{resultFormat}, 'object', 'resultFormat object is rejected by Azure');
ok(!exists $bodies[0]{options}{'$skipToken'}, 'first page has no skip token');
is($bodies[1]{options}{'$skipToken'}, 'page2', 'second page sends the token');

{
    local $Azure::Http::SEND = sub {
        return HTTP::Response->new(200, 'OK', ['Content-Type' => 'application/json'], encode_json({
            data => [ { id => 'x' } ],
            '$skipToken' => 'again',
        }));
    };
    eval { Azure::ResourceGraph::query('tok', $sub, 'q') };
    like($@, qr/skipToken repeated/, 'a repeated skip token stops');
}

my $bin = "$FindBin::Bin/../bin/azcli";
{
    my $cmd = join(' ', map { quotemeta($_) } $bin,
        'inventory', 'updates', '--format', 'xml', '--sub', $sub);
    my $out = `$cmd 2>&1`;
    my $rc = $? >> 8;
    isnt($rc, 0, 'bad format fails');
    like($out, qr/invalid --format/, 'format names text and json');
    unlike($out, qr/ResourceGraph/, 'bad format does not call Azure');
}

{
    my $cmd = join(' ', map { quotemeta($_) } $bin,
        'inventory', 'updates', '--class', 'Definition Updates', '--sub', $sub);
    my $out = `$cmd 2>&1`;
    my $rc = $? >> 8;
    isnt($rc, 0, 'bad class fails');
    like($out, qr/invalid --class/, 'class names the three buckets');
    unlike($out, qr/ResourceGraph/, 'bad class does not call Azure');
}

{
    my $cmd = join(' ', map { quotemeta($_) } $bin,
        'inventory', 'software', '--class', 'security', '--sub', $sub);
    my $out = `$cmd 2>&1`;
    my $rc = $? >> 8;
    isnt($rc, 0, 'software rejects --class');
    unlike($out, qr/ResourceGraph/, 'software --class does not call Azure');
}

done_testing();
