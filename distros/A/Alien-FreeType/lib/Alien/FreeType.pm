package Alien::FreeType;

use strict;
use warnings;
use parent 'Alien::Base';

our $VERSION = '0.01';

1;

__END__

=head1 NAME

Alien::FreeType - Find or build the FreeType font rendering library

=head1 SYNOPSIS

    use Alien::FreeType;
    print Alien::FreeType->cflags, "\n";
    print Alien::FreeType->libs, "\n";

=head1 DESCRIPTION

Provides FreeType 2 to Perl distributions that need to compile and link
native code. Uses an existing installation discoverable via C<freetype2.pc>,
or builds FreeType 2.15.0 from source using CMake.

The bundled build uses static position-independent libraries and preserves
upstream's default detection of optional native dependencies. Available
font features depend on the build environment. No additional Alien font
dependencies are required.

The inherited C<version> method reports the upstream pkg-config version
(which uses FreeType's libtool version numbering, not its release number).
Use C<FT_Library_Version> in native code for the actual FreeType release.

=head1 LICENSE

The Perl distribution is MIT licensed. FreeType is separately licensed
under the FreeType License or GPLv2 (or later). Upstream notices are
included with the bundled library.

=head1 SEE ALSO

L<Alien::Base>, L<https://freetype.org/>

=cut
