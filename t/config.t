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
use Azure::Config;

{
    local $ENV{AZCLI_TENANT};
    local $ENV{AZCLI_SUB};
    local $ENV{AZCLI_CLIENT_ID};
    local $ENV{AZCLI_SCOPE};
    local $ENV{AZCLI_TOKEN_PATH};
    local $ENV{AZCLI_ROOT} = "$FindBin::Bin/..";
    my $c = Azure::Config::load();
    ok($c->{tenant_id}, 'tenant from conf/default');
    ok($c->{subscription_id}, 'sub from conf/default');
    ok($c->{client_id}, 'client_id present');
    like($c->{scope}, qr/management\.azure\.com/, 'ARM scope');
}

{
    local $ENV{AZCLI_TENANT} = 'tenant-from-env';
    local $ENV{AZCLI_SUB} = 'sub-from-env';
    local $ENV{AZCLI_CLIENT_ID} = 'client-from-env';
    local $ENV{AZCLI_ROOT} = "$FindBin::Bin/..";
    my $c = Azure::Config::load();
    is($c->{tenant_id}, 'tenant-from-env', 'env overrides tenant');
    is($c->{subscription_id}, 'sub-from-env', 'env overrides sub');
    is($c->{client_id}, 'client-from-env', 'env overrides client');
}

{
    my $dir = tempdir(CLEANUP => 1);
    my $path = "$dir/t.json";
    Azure::Config::write_json_file($path, { a => 1 }, 0600);
    my $mode = (stat $path)[2] & 0777;
    is($mode, 0600, 'token-like file mode 0600');
    my $got = Azure::Config::read_json_file($path);
    is_deeply($got, { a => 1 }, 'roundtrip json');
    ok(!defined Azure::Config::read_json_file("$dir/missing"), 'missing file → undef');
}

done_testing();
