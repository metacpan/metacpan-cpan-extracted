package Alien::LunaSVG;

use strict;
use warnings;
use parent 'Alien::Base';

our $VERSION = '0.02';

1;

__END__

=head1 NAME

Alien::LunaSVG - Find or build the LunaSVG native library

=head1 SYNOPSIS

    use Alien::LunaSVG;

    print Alien::LunaSVG->version, "\n";
    print Alien::LunaSVG->cflags, "\n";
    print Alien::LunaSVG->libs, "\n";

=head1 DESCRIPTION

LunaSVG is a C++ library that turns SVG images into pixels.
This module finds the native library or builds it from source.
It supplies the headers and compiler and linker flags needed by
Perl XS distributions. It does not provide Perl SVG drawing methods.

The system installation uses pkg-config to find LunaSVG 3.5.0.
If that version is not found, Alien::Build downloads the pinned
release and builds it with CMake. The source build includes PlutoVG,
uses static libraries, and enables position-independent code for
linking into shared XS modules. The bundled build corrects PlutoVG's
static pkg-config metadata to include libstdthreads when CMake finds it.

The bundled build installs CMake package files for both libraries.
Other CMake projects can use the Alien installation directory in
C<CMAKE_PREFIX_PATH> and link against C<lunasvg::lunasvg>.

=head1 INSTALLATION

    cpanm Alien::LunaSVG

Use C<install_type> to check whether the module found a system library
(C<system>) or built its own copy (C<share>). C<version> reports the
native LunaSVG version, not the Perl module version.

=head1 REQUIREMENTS

A C compiler, a C++17 compiler, and the usual Perl XS build tools.
Source builds also need CMake 3.15 or newer. No display server is needed.

Set C<ALIEN_INSTALL_TYPE=share> to force a source build, or
C<ALIEN_INSTALL_TYPE=system> to require an existing system library.
Use C<PKG_CONFIG_PATH> to point to a custom system installation.

=head1 SECURITY

See the SECURITY.md file for how to report security issues privately.
Bundled downloads are verified against a pinned SHA-256 checksum.
Applications should treat SVG files from unknown sources as untrusted input.

=head1 SEE ALSO

L<Alien::Base>, L<Alien::Build>, L<https://github.com/sammycage/lunasvg>

=head1 LICENSE

MIT. See LICENSE. LunaSVG and PlutoVG have their own license notices,
which are included with the bundled native installation.

=cut
