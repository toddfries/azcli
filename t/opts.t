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
use Azure::Opts;

# happy path
{
    my @a = qw(--sub abc-123 --left-location eastus --right-location westus --left-prefix rega.);
    my ($sub, $left, $right, $lp);
    Azure::Opts::get_options(\@a,
        'sub=s' => \$sub,
        'left-location=s' => \$left,
        'right-location=s' => \$right,
        'left-prefix=s' => \$lp,
    );
    is($sub, 'abc-123', 'sub parsed');
    is($left, 'eastus', 'left-location');
    is($right, 'westus', 'right-location');
    is($lp, 'rega.', 'prefix with trailing dot');
}

# classic shell gotcha: empty $sub → --sub --left-location ...
{
    my @a = qw(--sub --left-location eastus --right-location westus);
    my ($sub, $left, $right);
    eval {
        Azure::Opts::get_options(\@a,
            'sub=s' => \$sub,
            'left-location=s' => \$left,
            'right-location=s' => \$right,
        );
        1;
    };
    like($@, qr/option-like value/, 'rejects --sub consuming next flag');
    like($@, qr/empty shell variable/, 'mentions shell variable hint');
    ok(!defined $left || !length $left, 'left not wrongly set when parse aborts');
}

# empty string value
{
    my @a = ('--sub', '', '--left-location', 'eastus');
    my ($sub, $left);
    eval {
        Azure::Opts::get_options(\@a,
            'sub=s' => \$sub,
            'left-location=s' => \$left,
        );
        1;
    };
    like($@, qr/empty/, 'rejects empty --sub value');
}

# or_default: empty and undef fall back; 0 is kept if length
{
    is(Azure::Opts::or_default(undef, 'def'), 'def', 'undef → default');
    is(Azure::Opts::or_default('', 'def'), 'def', 'empty → default');
    is(Azure::Opts::or_default('x', 'def'), 'x', 'set kept');
}

# parse_cmd adds --api-version and applies defaults
{
    my @a = qw(--location eastus --api-version 2025-04-01);
    my $o = Azure::Opts::parse_cmd(
        args => \@a,
        spec => [qw(sub=s location=s full)],
        defaults => { sub => 'from-conf' },
    );
    is($o->{sub}, 'from-conf', 'default sub');
    is($o->{location}, 'eastus', 'location');
    is($o->{'api-version'}, '2025-04-01', 'per-command api version');
    ok(!defined $o->{full}, 'flag absent');
    is(Azure::Opts::api_pin('2024-03-01', $o->{'api-version'}), '2025-04-01', 'pin override');
    is(Azure::Opts::api_pin('2024-03-01', undef), '2024-03-01', 'pin default');
    is(Azure::Opts::api_pin('2024-03-01', ''), '2024-03-01', 'empty pin ignored');
}

{
    my @a = qw(--map a=b --map c=d --full);
    my $o = Azure::Opts::parse_cmd(
        args => \@a,
        spec => [qw(map=s@ full)],
        no_api => 1,
    );
    is_deeply($o->{map}, ['a=b', 'c=d'], 'repeatable map');
    ok($o->{full}, 'boolean flag');
    ok(!exists $o->{'api-version'}, 'no_api omits api-version');
}

# require_params
{
    eval {
        Azure::Opts::require_params(
            { sub => 'x', 'left-location' => undef, 'right-location' => 'westus' },
            qw(sub left-location right-location),
        );
        1;
    };
    like($@, qr/missing required: --left-location/, 'lists missing');
    like($@, qr/hint:/, 'hint for location missing');
}

{
    eval {
        Azure::Opts::require_params({ sub => 'x' }, 'sub');
        1;
    };
    ok(!$@, 'require_params ok when present');
}

# repeatable map=
{
    my @a = qw(--map A=B --map C=D);
    my @maps;
    Azure::Opts::get_options(\@a, 'map=s' => \@maps);
    is_deeply(\@maps, ['A=B', 'C=D'], 'repeatable map');
}

# CLI integration: empty shell var gets clear error (not silent wrong parse)
{
    my $bin = "$FindBin::Bin/../bin/azcli";
    my $out = `$bin nsg compare --sub --left-location eastus --right-location westus 2>&1`;
    my $rc = $? >> 8;
    isnt($rc, 0, 'cli non-zero on gotcha argv');
    like($out, qr/option-like value|empty shell variable|missing required/, 'cli clear error');
}

# CLI: omit --sub uses conf default; only locations required
{
    my $bin = "$FindBin::Bin/../bin/azcli";
    # will fail on auth or succeed; but must NOT say left-location required if provided
    my $out = `$bin nsg compare --left-location eastus --right-location westus --summary 2>&1`;
    my $rc = $? >> 8;
    unlike($out, qr/missing required: --left-location/, 'locations accepted without --sub');
    # either JSON summary or token/login error — both OK for this assert
    ok($rc == 0 || $out =~ /token|login|HTTP|No valid/i, 'runs past arg parse');
}

done_testing();
