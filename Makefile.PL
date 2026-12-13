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
use ExtUtils::MakeMaker;

WriteMakefile(
    NAME          => 'Azure',
    VERSION_FROM  => 'lib/Azure.pm',
    ABSTRACT      => 'Azure control-plane client',
    AUTHOR        => 'Todd T. Fries <todd@fries.net>',
    LICENSE       => 'open_source',
    MIN_PERL_VERSION => '5.016',
    EXE_FILES     => ['bin/azcli'],
    PREREQ_PM     => {
        'JSON'                   => 0,
        'LWP::UserAgent'         => 0,
        'HTTP::Request'          => 0,
        'HTTP::Request::Common'  => 0,
        'HTTP::Date'             => 0,
        'URI'                    => 0,
        'URI::Escape'            => 0,
        'XML::LibXML'            => 0,
    },
    TEST_REQUIRES => {
        'Test::More' => 0,
    },
    PMLIBDIRS     => ['lib'],
    clean         => { FILES => 'MYMETA.json MYMETA.yml' },
);

sub MY::postamble {
    opendir my $dh, 'man' or die "opendir man: $!";
    my @pages = sort grep { /\Aazcli.*\.\d\z/ && -f "man/$_" } readdir $dh;
    closedir $dh;
    die "no man pages under man/\n" unless @pages;

    my @src = map { "man/$_" } @pages;
    my $deps = join(' ', @src, 'scripts/manmd-links.pl');
    my @md;
    my $rules = '';
    for my $page (@pages) {
        my $src = "man/$page";
        my $dst = "$src.md";
        push @md, $dst;
        $rules .= "$dst : $deps\n"
            . "\tmandoc -T markdown $src > $dst.tmp\n"
            . "\tperl scripts/manmd-links.pl $dst.tmp\n"
            . "\tmv $dst.tmp $dst\n\n";
    }
    my $list = join(' ', @md);

    my $install = <<'END';
pure_install :: extra_docs
	$(NOECHO) $(NOOP)

extra_docs :
	$(MKPATH) $(DESTDIR)$(PREFIX)/man/man1
	$(MKPATH) $(DESTDIR)$(PREFIX)/man/man7
	$(MKPATH) $(DESTDIR)$(PREFIX)/share/examples/azcli
	$(CP) man/azcli.1 $(DESTDIR)$(PREFIX)/man/man1/azcli.1
	$(CP) man/azcli-login.7 $(DESTDIR)$(PREFIX)/man/man7/azcli-login.7
	$(CP) man/azcli-nsg.7 $(DESTDIR)$(PREFIX)/man/man7/azcli-nsg.7
	$(CP) man/azcli-setup.7 $(DESTDIR)$(PREFIX)/man/man7/azcli-setup.7
	$(CP) conf/azcli.json.example $(DESTDIR)$(PREFIX)/share/examples/azcli/azcli.json.example
	$(CP) conf/azcli.local.json.example $(DESTDIR)$(PREFIX)/share/examples/azcli/azcli.local.json.example
	$(CP) conf/nsg-pair-map.example.json $(DESTDIR)$(PREFIX)/share/examples/azcli/nsg-pair-map.example.json
	$(CHMOD) 644 $(DESTDIR)$(PREFIX)/man/man1/azcli.1
	$(CHMOD) 644 $(DESTDIR)$(PREFIX)/man/man7/azcli-login.7
	$(CHMOD) 644 $(DESTDIR)$(PREFIX)/man/man7/azcli-nsg.7
	$(CHMOD) 644 $(DESTDIR)$(PREFIX)/man/man7/azcli-setup.7
	$(CHMOD) 644 $(DESTDIR)$(PREFIX)/share/examples/azcli/azcli.json.example
	$(CHMOD) 644 $(DESTDIR)$(PREFIX)/share/examples/azcli/azcli.local.json.example
	$(CHMOD) 644 $(DESTDIR)$(PREFIX)/share/examples/azcli/nsg-pair-map.example.json
END

    return <<"MAKE" . $install;
all :: man_md

man_md : $list

$rules
MAKE
}
