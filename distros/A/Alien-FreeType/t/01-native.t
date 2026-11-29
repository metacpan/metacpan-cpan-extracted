use strict;
use warnings;
use Test2::V0;
use Test::Alien;
use Alien::FreeType;

alien_ok 'Alien::FreeType';
bail_out('Missing FreeType build metadata')
    unless (Alien::FreeType->cflags // '') =~ /\S/ && (Alien::FreeType->libs // '') =~ /\S/;

my $xs = do { local $/; <DATA> };
xs_ok $xs, with_subtest {
    my ($module) = @_;
    my $version = $module->can('native_version')->();
    like($version, qr/^2\.\d+\.\d+$/, 'FreeType 2 runtime and headers agree');
    if (Alien::FreeType->install_type eq 'share') {
        is($version, '2.15.0', 'bundled release');
    }
    diag "Native FreeType release: $version";
};
done_testing;

__DATA__
#include <ft2build.h>
#include FT_FREETYPE_H
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"

MODULE = TA_MODULE PACKAGE = TA_MODULE

PROTOTYPES: DISABLE

SV *
native_version()
    PREINIT:
        FT_Library library;
        FT_Int major, minor, patch;
    CODE:
        if (FT_Init_FreeType(&library))
            croak("FT_Init_FreeType failed");
        FT_Library_Version(library, &major, &minor, &patch);
        if (FT_Done_FreeType(library))
            croak("FT_Done_FreeType failed");
        if (major != FREETYPE_MAJOR || minor != FREETYPE_MINOR || patch != FREETYPE_PATCH)
            croak("FreeType headers do not match the runtime library");
        RETVAL = newSVpvf("%d.%d.%d", (int)major, (int)minor, (int)patch);
    OUTPUT:
        RETVAL
