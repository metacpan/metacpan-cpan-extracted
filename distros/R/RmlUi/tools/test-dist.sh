#!/bin/sh
# Build, test and install the CPAN distribution in a temporary directory.
# Run from the repository root using: sh tools/test-dist.sh
set -eu
PERL_BIN=$(command -v "${PERL:-perl}")
MAKE_BIN=$(command -v "${MAKE:-make}")
root=$(pwd -P)
test -f "$root/Makefile.PL"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM

"$PERL_BIN" Makefile.PL
"$MAKE_BIN" dist
version=$("$PERL_BIN" -MExtUtils::MakeMaker -e 'print MM->parse_version("lib/RmlUi.pm")')
archive="$root/RmlUi-$version.tar.gz"
test -f "$archive"
tar -xzf "$archive" -C "$work"
cd "$work/RmlUi-$version"
prefix="$work/install"
"$PERL_BIN" Makefile.PL INSTALL_BASE="$prefix"
"$MAKE_BIN"
"$MAKE_BIN" test
"$MAKE_BIN" install

# Run against the staged installation, outside both source trees.
# Alien dependencies remain available through the caller's usual @INC.
cd "$work"
arch=$("$PERL_BIN" -MConfig -e 'print $Config{archname}')
"$PERL_BIN" -I"$prefix/lib/perl5/$arch" -I"$prefix/lib/perl5" - "$prefix" <<'PERL'
use strict;
use warnings;
use Cwd qw(abs_path);
use File::Spec;
use RmlUi;
use RmlUi::Application;
use RmlUi::Input;
use RmlUi::Renderer;
use RmlUi::System;
my $prefix = abs_path(shift) . '/';
for my $name (qw(RmlUi.pm RmlUi/Application.pm RmlUi/Input.pm RmlUi/Renderer.pm RmlUi/System.pm)) {
    my $path = abs_path($INC{$name});
    die "Not loaded from staged installation: $name ($path)\n"
        unless index($path, $prefix) == 0;
}
my (undef, $dir) = File::Spec->splitpath($INC{'RmlUi.pm'});
for my $name (qw(LatoLatin-Regular.ttf LatoLatin-Bold.ttf LatoLatin-Italic.ttf LatoLatin-BoldItalic.ttf LICENSE.txt)) {
    my $path = File::Spec->catfile($dir, 'RmlUi', 'fonts', $name);
    die "Missing installed asset $path\n" unless -f $path && -s $path;
}
RmlUi::initialize() or die "Installed runtime initialization failed\n";
RmlUi::shutdown();
if ($ENV{RMLUI_TEST_WINDOW}) {
    my $app = RmlUi::Application->new(title => 'Installed RmlUi smoke test', width => 320, height => 240);
    my $ctx = $app->context;
    my $doc = $app->load_document_from_string('<rml><body><div id="text" style="display:inline-block">Installed RmlUi</div></body></rml>');
    $doc->show;
    $ctx->update or die "Installed layout failed\n";
    my ($w, $h) = $doc->get_element_by_id('text')->client_size;
    die "Installed font layout failed\n" unless $w > 0 && $h > 0;
    $ctx->render or die "Installed rendering failed\n";
    $app->close;
}
print "PASS: staged RmlUi installation and bundled assets\n";
PERL
printf 'PASS: distribution archive built, tested and installed: %s\n' "$archive"
