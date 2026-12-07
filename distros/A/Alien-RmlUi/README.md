# Alien::RmlUi

Alien::RmlUi **0.04** finds or builds **RmlUi 6.3** with its core,
debugger, FreeType font engine, and native SVG plugin. It gives Perl XS projects the headers and build flags they need to use RmlUi.
XS lets Perl call native code written in languages such as C and C++.

This is a native dependency package. It does not provide Perl UI methods,
a window, an event loop, or a graphics backend. It has no dependency on
PXDE, Linux::Event, SDL3, or OpenGL.

## Requirements

- Perl 5.16 or newer and the usual Perl extension build tools.
- A C++17 compiler compatible with the Perl binding that will use RmlUi.
- Alien::FreeType 0.01 or newer.
- Alien::LunaSVG 0.02 or newer (LunaSVG 3.5.0, with PlutoVG in source builds).
- pkg-config or pkgconf. Alien::Build can supply missing build tools.
- CMake for source builds. Alien::Build's CMake plugin manages this dependency.

Our automated tests cover Linux, macOS, and Windows with Strawberry Perl.
FreeBSD 15 is also a CI target. On Windows, use `gmake` instead of `make`.
On macOS, install the Xcode command-line tools.
On FreeBSD, install the build and download tools with:

    pkg install -y cmake gmake pkgconf p5-App-cpanminus curl ca_root_nss
    ALIEN_INSTALL_TYPE=system cpanm Alien::cmake3
 No display server or GPU is needed to build or test this package.

## Install or build

To install a published release:

    cpanm Alien::RmlUi

To work from this checkout:

    cpanm ExtUtils::MakeMaker Alien::Build::MM ExtUtils::CBuilder ExtUtils::CppGuess Text::Patch
    cpanm --installdeps .
    ALIEN_INSTALL_TYPE=share perl Makefile.PL
    make
    make test

On PowerShell, set `$env:ALIEN_INSTALL_TYPE = 'share'` before running Perl.

## Choose an installation mode

With no mode set, Alien::Build looks for a compatible system library.
If none is found, it builds the pinned source archive. Set
`ALIEN_INSTALL_TYPE=share` to always build from source, or
`ALIEN_INSTALL_TYPE=system` to require an existing installation.

The source build creates static RmlUi libraries. It builds them with
position-independent code (PIC) so they can be linked into a Perl extension.
FreeType handles fonts. LunaSVG reads SVG images, and PlutoVG draws their
shapes. Lua, Lottie, samples, and
backend libraries are not enabled.

All bundled RmlUi archives and pkg-config files go under `lib`, including
on Fedora systems that otherwise use `lib64`. The build checks this layout.

## System libraries must pass the SVG ownership test

**Unpatched RmlUi 6.3 can fail when two independent renderers use SVG.**
A renderer draws the interface. RmlUi saves SVG drawing data for reuse in
a cache. The old cache can give one renderer data that belongs to another.
Our source build includes a patch that keeps this data separate. Details, source hashes,
and reproduction instructions are in [patches/README.md](patches/README.md).

During `make`, every installation builds and runs a native test without
opening a window. It checks that SVG images draw correctly and that each
renderer uses its own drawing data. Finding version 6.3 or an SVG header
is not enough. A detected system library with
SVG disabled or the old cache behavior fails the build with an explanation.
It is never marked as validated. Reconfigure with `ALIEN_INSTALL_TYPE=share`
to use the corrected source, or ask your system-library provider to apply
the supplied patches. This distribution does not modify system libraries.

System discovery first uses `rmlui.pc`. That file must describe core,
debugger, and all native dependencies. A static package must include
`-DRMLUI_STATIC_LIB` and complete static dependency information. Export
`PKG_CONFIG_PATH` for a custom prefix and keep it set during configuration
and `make`.

On Linux, a fallback reads the upstream CMake package and compiles a test
program. Set `CMAKE_PREFIX_PATH` or `RmlUi_DIR` for a custom installation.
This fallback requires CMake 3.16 or newer and GNU-style library flags.
Other platforms use pkg-config or build from source. Shared system
libraries must also be available to the operating system's runtime loader.
Native compile-and-run checks mean cross-compiling is not supported.

## Use the flags

    use Alien::RmlUi;

    print Alien::RmlUi->install_type, "\n"; # system or share
    print Alien::RmlUi->version, "\n";      # native version: 6.3
    print Alien::RmlUi->cflags, "\n";
    print Alien::RmlUi->libs, "\n";

Use a compatible C++ compiler and linker. Do not reorder the returned
library flags: static archives must appear before the libraries they use.
`cflags_static` and `libs_static` are available for static consumers.
For bundled RmlUi, the ordinary flags already include the full static
dependency chain, including PlutoVG and optional FreeType dependencies.
The installed `rmlui.pc` names FreeType and LunaSVG as dependencies.

The build uses the CMake packages supplied by Alien::LunaSVG to find both
LunaSVG and PlutoVG. It verifies that bundled dependencies came from the
expected Alien prefixes. The supplied CMake patch also finds Threads before
loading PlutoVG's exported target.

## Relocation

The Perl flag methods follow moved Alien::RmlUi, Alien::FreeType, and
Alien::LunaSVG installations. The dependencies may move with RmlUi or to
separate locations, provided Perl can find them through `@INC` or `PERL5LIB`.
This updates file paths only. It cannot fix changes to the native binary
interface (ABI). Rebuild RmlUi if you replace a dependency or switch its
installation mode.
System-library locations and runtime loader paths remain your responsibility.

To test a complete bundled installation, install both dependency Aliens
under the same prefix with `ALIEN_INSTALL_TYPE=share`, then:

    export PERL5LIB="$prefix/lib/perl5:${PERL5LIB:-}"
    ALIEN_INSTALL_TYPE=share perl Makefile.PL INSTALL_BASE="$prefix"
    make
    make test
    make install
    mv "$prefix" "$prefix-moved"
    perl tools/test-installed.pl "$prefix-moved"

Use a fresh build directory when changing modes or native dependencies.
The installed test runs outside the source directory and checks that the
loaded module and native library come from the moved installation.
For direct pkg-config or CMake use after relocation, set their search paths
to the new native prefixes too; the Perl flag methods do not set shell
variables for other tools.

## Native tests and CI

The tests compile a Perl XS smoke test and lightweight C++ renderers. They
cover SVG files, inline SVG, decorators, actual red RGBA texture pixels,
cache reuse, equal and different colors, two independent RenderInterfaces,
geometry and texture ownership, context removal, resource regeneration,
and repeated initialization and shutdown. No window is opened.

CI includes older and current Perl versions on Linux, Fedora 44's native
Perl, FreeBSD 15, Strawberry Perl on Windows, and macOS. The FreeBSD job
builds RmlUi and its bundled dependencies. It checks the linker flags for
PlutoVG's C11 threading library and runs the native tests after moving the
installation. CI also tests bundled builds and moved installations. Separate Linux jobs build upstream
libraries into independent prefixes, using static and shared linking with
both pkg-config and CMake discovery. These jobs first reproduce the cache
failure, then verify the corrected build. They do not point system discovery
at an Alien share directory.

The Git checkout includes `tools/build-system.sh` for these independent
Linux builds. It downloads checksum-verified source archives and needs a
system FreeType development package, CMake, pkg-config, a C++ compiler,
Text::Patch, and `patch` for its negative-control build.

## Release checks

From a configured build:

    make dist
    sh tools/check-dist.sh Alien-RmlUi-0.04.tar.gz
    perl tools/check-kwalitee.pl Alien-RmlUi-0.04.tar.gz
    make disttest

The Kwalitee check uses Module::CPANTS::Analyse to check the package's
quality. It runs every core check that does not need the CPANTS database.
The archive check compares the files in the tarball with MANIFEST.
The CPAN archive includes the patches, patch runner, security policy, and
native regression source. CI files and developer-only tools stay in Git.

## Security and licenses

See [SECURITY.md](SECURITY.md) for private reporting instructions. Native
SVG parsing is not a security sandbox. Applications should treat SVG files
from unknown sources as untrusted input.

Alien::RmlUi uses the MIT license. The native installation preserves RmlUi's
license and its core/debugger third-party notices under
`share/licenses/RmlUi`. Alien::FreeType and Alien::LunaSVG retain their own
native license notices. Source downloads and patch results are checked with
SHA-256.

Upstream: [RmlUi](https://github.com/mikke89/RmlUi),
[LunaSVG](https://github.com/sammycage/lunasvg), and
[FreeType](https://freetype.org/).
