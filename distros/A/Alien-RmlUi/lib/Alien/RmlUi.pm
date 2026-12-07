package Alien::RmlUi;

use strict;
use warnings;
use parent 'Alien::Base';

our $VERSION = '0.04';

# Alien::Base relocates our own native prefix. Also relocate the prefix
# of bundled native dependencies independently of our installation.
sub _flags {
    my ($class, $key) = @_;
    my $flags = $class->SUPER::_flags($key);
    for my $dependency (['Alien::FreeType', 'freetype_prefix'], ['Alien::LunaSVG', 'lunasvg_prefix']) {
        my ($module, $key) = @$dependency;
        my $old = $class->runtime_prop->{$key};
        next unless defined $flags && defined $old;
        (my $file = "$module.pm") =~ s{::}{/}g;
        require $file;
        die "Alien::RmlUi was built with bundled $module; reinstall Alien::RmlUi after changing that dependency\n"
            unless $module->install_type eq 'share';
        my $new = $module->dist_dir;
        if ($old ne $new) {
            $flags = join ' ', map {
                my $flag = $_;
                $flag =~ s{^(-I|-L)?\Q$old\E(?=/|$)}{($1 // '') . $new}e;
                $flag =~ s/(\s)/\\$1/g;
                $flag;
            } $class->split_flags($flags);
        }
    }
    return $flags;
}

1;

__END__

=head1 NAME

Alien::RmlUi - Find or build the RmlUi C++ user interface library

=head1 SYNOPSIS

    use Alien::RmlUi;
    print Alien::RmlUi->version, "\n";
    print Alien::RmlUi->cflags, "\n";
    print Alien::RmlUi->libs, "\n";

=head1 DESCRIPTION

Alien::RmlUi provides RmlUi 6.3 core, debugger, FreeType fonts, and native
SVG rendering for Perl distributions that compile C++ code. It supplies
headers and build flags for Perl XS projects. XS lets Perl call native code.
This module does not provide Perl UI methods, windows, a graphics backend,
or an event loop.

The source build creates static libraries with position-independent code
(PIC). This lets you link them into shared Perl extensions.
L<Alien::FreeType> supplies fonts.
L<Alien::LunaSVG> 0.02 or newer supplies LunaSVG and its PlutoVG dependency.
Use a compatible C++17 compiler and linker. No display server is required.

=head1 INSTALLATION

    cpanm Alien::RmlUi

From an unpacked distribution or Git checkout:

    cpanm ExtUtils::MakeMaker Alien::Build::MM ExtUtils::CBuilder ExtUtils::CppGuess Text::Patch
    cpanm --installdeps .
    perl Makefile.PL
    make
    make test

Use C<gmake> on Strawberry Perl. Perl 5.16 or newer is required. Source
builds need CMake, which Alien::Build can supply. Linux, FreeBSD 15, macOS,
and Windows with Strawberry Perl are CI targets. On FreeBSD, install
CMake and download tools first:

    pkg install -y cmake gmake pkgconf p5-App-cpanminus curl ca_root_nss
    ALIEN_INSTALL_TYPE=system cpanm Alien::cmake3

=head2 Installation modes

By default, Alien::Build searches for a compatible system library and
builds from source if none is found. Set C<ALIEN_INSTALL_TYPE=share> to
force a source build. Set C<ALIEN_INSTALL_TYPE=system> to require an existing
native installation.

System pkg-config metadata must describe RmlUi 6.3 core, debugger, and all
dependencies. Set C<PKG_CONFIG_PATH> for a custom prefix and keep it set
through configuration and make. Static packages must export
C<-DRMLUI_STATIC_LIB> and complete static dependencies.

On Linux, a fallback uses upstream's CMake package. It requires CMake 3.16
or newer and GNU-style linker flags. Set C<CMAKE_PREFIX_PATH> or C<RmlUi_DIR>
for a custom prefix. Other platforms use pkg-config or a source build.
Shared system libraries must be visible to the runtime loader.

=head2 SVG ownership validation

Unpatched RmlUi 6.3 can give one renderer SVG drawing data that belongs
to another renderer. A renderer draws the interface. The source build
includes a patch that keeps SVG textures and geometry separate for each
RenderManager. Renderers can still share the parsed SVG document.
The patches do not change the public API or ABI.

During C<make>, every installation builds and runs an SVG test without
opening a window. It checks the actual pixels and makes sure each renderer
uses its own drawing data. A system
library with SVG disabled or incorrect cache behavior is rejected, even
if it reports version 6.3. No system files are changed. Reconfigure with
C<ALIEN_INSTALL_TYPE=share> to use the corrected bundled copy, or rebuild
the system library with the supplied patches.

See F<patches/README.md> for the investigation, patch hashes, and
reproduction commands. Cross-compiling is not supported because the
native validation executable must run on the build machine.

=head1 METHODS

These methods come from L<Alien::Base>:

=head2 install_type

Returns C<system> for a discovered library or C<share> for a bundled build.

=head2 version

Returns the native RmlUi version, C<6.3>. The Perl distribution version is
C<$Alien::RmlUi::VERSION>.

=head2 cflags and libs

Return the compiler and linker flags for C++ consumers. Bundled builds
include the full static dependency chain. Keep library flags in their
returned order, so static archives can find their dependencies.

=head2 cflags_static and libs_static

Return flags with static dependencies included. The regular flags already
include these dependencies for bundled RmlUi.

=head2 dist_dir

Returns the installed native share directory. This is useful for bundled
builds, for example when supplying native prefixes to CMake. System
installations keep their own paths.

=head1 RELOCATION

The flag methods follow moved Alien::RmlUi, Alien::FreeType, and
Alien::LunaSVG installations. Keep their Perl modules visible in C<@INC>,
usually through C<PERL5LIB>. Dependencies can move together or separately.
Rebuild RmlUi after replacing a native dependency or changing its mode.
Moving files does not fix changes to the native binary interface (ABI).

When using CMake or pkg-config directly, set their search paths to the
new native prefixes. The Perl methods do not alter other tools' search
paths. System-library and runtime loader paths remain your responsibility.

=head1 TESTING

The native tests use lightweight renderers with no display or OpenGL.
They check SVG files, inline SVG, decorators, generated pixels, cache
reuse, two independent renderers, resource ownership, context destruction,
texture regeneration, and repeated startup and shutdown. A separate XS
smoke test verifies linking into Perl.

The Git checkout includes installed-distribution and relocation tests.
CI also builds independent system libraries with static and shared
linking, checks the release archive, runs core Kwalitee checks, and runs
C<make disttest>. See the README for commands.

=head1 SECURITY

See F<SECURITY.md> for private reporting instructions. Source archives
and patch results are checked with SHA-256. SVG parsing is not a sandbox;
applications should treat files from unknown sources as untrusted input.

=head1 AUTHOR

Joshua S. Day

=head1 SEE ALSO

L<Alien::Base>, L<Alien::Build>, L<Alien::FreeType>, L<Alien::LunaSVG>,
L<https://github.com/mikke89/RmlUi>

=head1 LICENSE

MIT. See F<LICENSE>. RmlUi and third-party notices are preserved under
C<share/licenses/RmlUi> in the native installation. The dependency Aliens
keep their own native license notices.

=cut
