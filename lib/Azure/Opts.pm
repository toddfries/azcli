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

package Azure::Opts;
use strict;
use warnings;
use Getopt::Long qw(GetOptionsFromArray);
# Parse @args per Getopt::Long spec, rejecting option-like values for =s options.
# Prevents the classic shell gotcha:
#   --sub $unset  →  argv: --sub --left-location eastus
#   Getopt would set sub="--left-location" and leave left undef.
#
# $spec is arrayref of pairs like GetOptions: 'name=s' => \$var, ...
# For scalar string options (matching /=s$/), values starting with '-' are rejected.
# User-facing failures use die (no stack file:line noise).

sub get_options {
    my ($args, @spec) = @_;
    die "args arrayref required\n" unless ref $args eq 'ARRAY';

    my @wrapped;
    my @errors;

    while (my ($opt, $dest) = splice @spec, 0, 2) {
        if ($opt =~ /=(s)\z/ && ref($dest) eq 'SCALAR') {
            my $name = $opt;
            $name =~ s/=s\z//;
            push @wrapped, $opt => sub {
                my ($oname, $val) = @_;
                if (!defined $val || $val eq '') {
                    push @errors, "--$name value is empty";
                    return;
                }
                if ($val =~ /^-/) {
                    push @errors,
                        "--$name got option-like value '$val' "
                        . "(often an empty shell variable: use --$name \"\$VAR\" "
                        . "or omit --$name to use conf/env default)";
                    return;
                }
                $$dest = $val;
            };
        } elsif ($opt =~ /=(s)\z/ && ref($dest) eq 'ARRAY') {
            # repeatable string opts (e.g. map=s => \@maps)
            my $name = $opt;
            $name =~ s/=s\z//;
            push @wrapped, $opt => sub {
                my ($oname, $val) = @_;
                if (!defined $val || $val eq '' || $val =~ /^-/) {
                    push @errors, "--$name invalid value '" . ($val // '') . "'";
                    return;
                }
                push @$dest, $val;
            };
        } else {
            push @wrapped, $opt => $dest;
        }
    }

    my $ok = GetOptionsFromArray($args, @wrapped);
    unless ($ok) {
        die "option parse failed\n";
    }
    if (@errors) {
        die join("\n", @errors) . "\n";
    }
    return 1;
}

# Return $val if non-empty; else $default. Does not treat "0" specially beyond length.
sub or_default {
    my ($val, $default) = @_;
    return $val if defined $val && length $val;
    return $default;
}

# Die listing which required named params are missing.
# %have: name => value; @need: list of names
sub require_params {
    my ($have, @need) = @_;
    my @missing;
    for my $n (@need) {
        my $v = $have->{$n};
        push @missing, $n if !defined $v || !length $v;
    }
    return 1 unless @missing;
    my $msg = "missing required: " . join(", ", map { "--$_" } @missing);
    # helpful extras for common cases
    if (grep { $_ eq 'left-location' || $_ eq 'right-location' } @missing) {
        $msg .= "\nhint: if you used --sub \$sub and \$sub was empty/unset, the shell drops it and "
             .  "Getopt can swallow the next flag. Use: --sub \"\$sub\"  or omit --sub "
             .  "(defaults from conf/azcli.json / AZCLI_SUB)";
    }
    die "$msg\n";
}

# Parse a command's options into a hash.
# spec: 'name=s', 'timeout=i', 'map=s@' (repeatable), or a boolean flag 'full'.
# init: values used when the flag is omitted (Getopt overwrites when present).
# defaults: or_default() after parse (empty string falls through).
# need: require_params names.
# no_api: do not accept --api-version (login-style commands, raw rest URL).
# Otherwise --api-version is always accepted and returned under key api-version.
sub parse_cmd {
    my (%o) = @_;
    my $args = $o{args};
    die "args arrayref required\n" unless ref $args eq 'ARRAY';
    my $init = $o{init} // {};
    my @spec = @{ $o{spec} // [] };
    my $has_api = grep { /\Aapi-version(?:=|\z)/ } @spec;
    push @spec, 'api-version=s' if !$o{no_api} && !$has_api;

    my %bag;
    my @g;
    for my $s (@spec) {
        my ($name, $kind) = $s =~ /^([^=]+)(?:=(.*))?\z/;
        die "bad option spec '$s'\n" unless defined $name && length $name;
        if (($kind // '') eq 's@') {
            $bag{$name} = [];
            push @g, "$name=s" => $bag{$name};
        } elsif (($kind // '') eq 's' || ($kind // '') eq 'i') {
            $bag{$name} = $init->{$name} if exists $init->{$name};
            push @g, $s => \$bag{$name};
        } else {
            $bag{$name} = $init->{$name} if exists $init->{$name};
            push @g, $name => \$bag{$name};
        }
    }
    get_options($args, @g);
    if (my $defs = $o{defaults}) {
        for my $k (keys %$defs) {
            $bag{$k} = or_default($bag{$k}, $defs->{$k});
        }
    }
    if (my $need = $o{need}) {
        require_params(\%bag, @$need);
    }
    return \%bag;
}

# Per-command API pin. Empty override keeps the module default so one
# command can move versions without retuning every other command.
sub api_pin {
    my ($current, $override) = @_;
    return $current unless defined $override && length $override;
    return $override;
}

1;
