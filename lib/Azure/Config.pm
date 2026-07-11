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

package Azure::Config;
use strict;
use warnings;
use JSON qw(decode_json encode_json);
use File::Path qw(make_path);
use Carp qw(croak);

# Placeholders only — never commit real tenant/subscription IDs.
# Prefer conf/azcli.local.json (gitignored) or env AZCLI_TENANT / AZCLI_SUB.
our $DEFAULT_TENANT = '00000000-0000-0000-0000-000000000001';
our $DEFAULT_SUB    = '00000000-0000-0000-0000-000000000002';
# Microsoft Azure CLI public client — no secret; used until dedicated app reg exists
our $AZURE_CLI_CLIENT_ID = '04b07795-8ddb-461a-bbee-02f9e1bf7b46';
our $ARM_SCOPE = 'https://management.azure.com/user_impersonation offline_access';

sub home_config_dir {
    my $home = $ENV{HOME} // croak "HOME not set";
    return "$home/.config/azcli";
}

sub project_conf {
    my $root = _find_root();
    # Prefer local (untracked) overrides, then committed template.
    my $local = "$root/conf/azcli.local.json";
    return $local if -f $local;
    return "$root/conf/azcli.json";
}

sub _find_root {
    my $cand = $ENV{AZCLI_ROOT};
    return $cand if $cand && -d $cand;
    require FindBin;
    my $bin = $FindBin::Bin // '.';
    return "$bin/.." if -d "$bin/../lib";
    return '.';
}

sub ensure_dir {
    my ($dir) = @_;
    make_path($dir, { mode => 0700 }) unless -d $dir;
    chmod 0700, $dir;
}

sub read_json_file {
    my ($path) = @_;
    return undef unless -f $path;
    open my $fh, '<', $path or croak "read $path: $!";
    local $/;
    my $raw = <$fh>;
    close $fh;
    return decode_json($raw);
}

sub write_json_file {
    my ($path, $data, $mode) = @_;
    $mode //= 0600;
    my $dir = $path;
    $dir =~ s{/[^/]+$}{};
    ensure_dir($dir) if length $dir;
    open my $fh, '>', $path or croak "write $path: $!";
    print {$fh} encode_json($data);
    print {$fh} "\n";
    close $fh;
    chmod $mode, $path;
}

sub load {
    my %c = (
        tenant_id       => $DEFAULT_TENANT,
        subscription_id => $DEFAULT_SUB,
        client_id       => $AZURE_CLI_CLIENT_ID,
        scope           => $ARM_SCOPE,
        token_path      => home_config_dir() . '/tokens.json',
        conf_path       => project_conf(),
    );

    # Load committed conf first, then local if present (project_conf prefers local).
    # Also merge conf/azcli.json under local when both exist for partial overrides.
    my $root = _find_root();
    for my $path ("$root/conf/azcli.json", "$root/conf/azcli.local.json") {
        my $file = read_json_file($path);
        next unless $file;
        for my $k (qw(tenant_id subscription_id client_id scope token_path)) {
            $c{$k} = $file->{$k} if defined $file->{$k} && length $file->{$k};
        }
    }
    $c{conf_path} = project_conf();

    # env wins
    $c{tenant_id}       = $ENV{AZCLI_TENANT}     if $ENV{AZCLI_TENANT};
    $c{subscription_id} = $ENV{AZCLI_SUB}        if $ENV{AZCLI_SUB};
    $c{client_id}       = $ENV{AZCLI_CLIENT_ID}  if $ENV{AZCLI_CLIENT_ID};
    $c{scope}           = $ENV{AZCLI_SCOPE}      if $ENV{AZCLI_SCOPE};
    $c{token_path}      = $ENV{AZCLI_TOKEN_PATH} if $ENV{AZCLI_TOKEN_PATH};

    return \%c;
}

1;
