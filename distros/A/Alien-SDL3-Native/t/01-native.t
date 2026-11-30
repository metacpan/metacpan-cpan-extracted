use strict;
use warnings;
use Test2::V0;
use Test::Alien::CPP;
use Alien::SDL3::Native;

alien_ok 'Alien::SDL3::Native';
my $xs = do { local $/; <DATA> };
xs_ok $xs, with_subtest {
    my ($module) = @_;
    ok($module->can('native_version')->() >= 3002000, 'SDL >= 3.2.0');
    ok($module->can('header_version')->() >= 3002000, 'complete SDL3 headers');
    ok($module->can('smoke')->(), 'initialize SDL without video and shut down');
    ok($module->can('video_drivers')->() > 0, 'native video driver enumeration');
    my $headless = Alien::SDL3::Native->runtime_prop->{sdl3_native_headless_allowed};
    if ($^O =~ /^(?:linux|freebsd|openbsd|netbsd|dragonfly|solaris)$/ && !$headless) {
        ok($module->can('desktop_driver')->(), 'X11 or Wayland video driver compiled in');
    } else {
        diag 'Unix desktop backend check not required for this installation';
    }
    ok($module->can('gl_api')->(), 'OpenGL context entry points linked');
};
done_testing;

__DATA__
#include <SDL3/SDL.h>
#include <SDL3/SDL_opengl.h>
#include <cstring>
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"

MODULE = TA_MODULE PACKAGE = TA_MODULE

PROTOTYPES: DISABLE

int
native_version()
    CODE:
        RETVAL = SDL_GetVersion();
    OUTPUT:
        RETVAL

int
header_version()
    CODE:
        RETVAL = SDL_VERSION;
    OUTPUT:
        RETVAL

int
smoke()
    CODE:
        RETVAL = SDL_Init(0);
        if (RETVAL)
            SDL_Quit();
    OUTPUT:
        RETVAL

int
video_drivers()
    CODE:
        RETVAL = SDL_GetNumVideoDrivers();
    OUTPUT:
        RETVAL

int
desktop_driver()
    CODE:
        RETVAL = 0;
        for (int i = 0; i < SDL_GetNumVideoDrivers(); ++i) {
            const char *name = SDL_GetVideoDriver(i);
            if (name && (std::strcmp(name, "x11") == 0 ||
                         std::strcmp(name, "wayland") == 0)) {
                RETVAL = 1;
                break;
            }
        }
    OUTPUT:
        RETVAL

int
gl_api()
    CODE:
        {
            // Volatile pointers require the linker to resolve the actual
            // entry points without calling them or needing a display.
            auto volatile create = &SDL_GL_CreateContext;
            auto volatile lookup = &SDL_GL_GetProcAddress;
            auto volatile swap = &SDL_GL_SwapWindow;
            RETVAL = create && lookup && swap;
        }
    OUTPUT:
        RETVAL
