package Alien::SDL3::Native;

use strict;
use warnings;
use parent 'Alien::Base';

our $VERSION = '0.03';

1;

__END__

=head1 NAME

Alien::SDL3::Native - Find or build SDL3 native development libraries

=head1 SYNOPSIS

    use Alien::SDL3::Native;

    print Alien::SDL3::Native->version, "\n";
    print Alien::SDL3::Native->cflags, "\n";
    print Alien::SDL3::Native->libs, "\n";

=head1 DESCRIPTION

Provides the native SDL3 library and development headers to Perl
distributions that compile C or C++ code. It is not a Perl SDL binding.

System discovery uses pkg-config's C<sdl3> package, requiring SDL 3.2
or newer. If no suitable package is found, Alien::Build downloads
and builds the pinned official SDL 3.4.20 release with CMake.

The bundled build provides a static, position-independent library.
C<libs> includes the static dependencies when using this installation
type. System installations use their normal pkg-config flags.
Set C<PKG_CONFIG_PATH> to discover a nonstandard native prefix.

=head1 REQUIREMENTS

A compatible native compiler and build environment are necessary.
Source builds require the platform development prerequisites for
SDL video and input support. In particular, Linux graphical support
requires the appropriate X11 and/or Wayland development libraries.
Source builds automatically omit missing optional X11 extensions.
Set C<ALIEN_SDL3_NATIVE_HEADLESS=1> to explicitly permit a build without
a desktop video backend, or to test a deliberately headless system SDL.
This option does not force headless mode or disable available drivers.
Applications that create windows must still have a suitable video
backend and graphics implementation. See the README for package examples.

This distribution does not provide SDL_image, SDL_ttf, SDL_mixer,
or an OpenGL implementation. It exposes SDL's native OpenGL
context and function-loading APIs.

=head1 SEE ALSO

L<Alien::Base>, L<Alien::Build>, L<https://github.com/libsdl-org/SDL>

=head1 LICENSE

MIT. See LICENSE. SDL has its own zlib license, installed by its
upstream build.

=cut
