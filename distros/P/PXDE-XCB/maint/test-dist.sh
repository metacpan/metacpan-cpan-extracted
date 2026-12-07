#!/bin/sh
set -eu
perl Makefile.PL
make
make test
archive=$(perl -Ilib -e 'open my $f,"<","lib/PXDE/XCB.pm" or die $!; local $/; my $s=<$f>; $s =~ /VERSION = '\''([^'\'']+)'\''/ or die; print "PXDE-XCB-$1.tar.gz"')
rm -f "$archive"
make dist
# Reject build output and repository metadata in the real archive.
tar -tzf "$archive" | perl -ne '
    die "Unwanted archive entry: $_" if m{^[^/]+/(?:\.git(?:hub|ignore)?(?:/|$)|blib/|Makefile(?:\.old)?$|MYMETA\.|XCB\.(?:c|o|bs)$|pm_to_blib$)};
'
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT HUP INT TERM
tar -xzf "$archive" -C "$work"
cd "$work"/PXDE-XCB-*
perl Makefile.PL INSTALL_BASE="$work/install"
make
make test
make install
PERL5LIB="$work/install/lib/perl5" perl -MPXDE::XCB -e 'print "Installed PXDE::XCB $PXDE::XCB::VERSION\n"'
so=$(find "$work/install" -name XCB.so)
readelf -d "$so" | grep 'Shared library: \[libxcb.so.1\]'
