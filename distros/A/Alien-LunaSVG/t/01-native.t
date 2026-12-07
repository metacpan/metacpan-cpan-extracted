use strict;
use warnings;
use Test2::V0;
use Test::Alien::CPP;
use Alien::LunaSVG;

alien_ok 'Alien::LunaSVG';
my $xs = do { local $/; <DATA> };
xs_ok $xs, with_subtest {
    my ($module) = @_;
    is($module->can('native_version')->(), 30500, 'native version');
    is($module->can('header_version')->(), 30500, 'header version');
    ok($module->can('render_svg')->(), 'render SVG with opaque red center');
};
done_testing;

__DATA__
#include <lunasvg.h>
#include <cstdint>
#include <cstring>
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"

MODULE = TA_MODULE PACKAGE = TA_MODULE

PROTOTYPES: DISABLE

int
native_version()
    CODE:
        RETVAL = lunasvg_version();
    OUTPUT:
        RETVAL

int
header_version()
    CODE:
        RETVAL = LUNASVG_VERSION;
    OUTPUT:
        RETVAL

int
render_svg()
    CODE:
        {
            auto doc = lunasvg::Document::loadFromData(
                "<svg xmlns='http://www.w3.org/2000/svg' width='8' height='8'>"
                "<rect width='8' height='8' fill='#ff0000'/></svg>");
            RETVAL = 0;
            if (doc) {
                auto bitmap = doc->renderToBitmap(8, 8);
                if (!bitmap.isNull() && bitmap.width() == 8 && bitmap.height() == 8) {
                    uint32_t pixel = 0;
                    std::memcpy(&pixel, bitmap.data() + 4 * bitmap.stride() + 4 * 4, 4);
                    RETVAL = pixel == 0xffff0000u;
                }
            }
        }
    OUTPUT:
        RETVAL
