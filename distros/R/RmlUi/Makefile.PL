use strict;
use warnings;
use Config;
use ExtUtils::MakeMaker;
use Alien::RmlUi 0.04;
use Alien::SDL3::Native 0.01;

my $cxx = $ENV{CXX} || 'c++';
# Perl's Config can contain C-only standard options (e.g. Strawberry's
# -std=c99). Retain the ABI/platform flags but select C++17 below.
my $perl_ccflags = $Config{ccflags};
$perl_ccflags =~ s/(?<!\S)-std=(?:(?:c|gnu)(?:89|90|99|9x|11|1x|17|18|2x|23)|iso9899:[0-9]+)(?!\S)//g;
my $cflags = Alien::RmlUi->cflags;
my $libs = Alien::RmlUi->libs;
die "Alien::RmlUi did not provide compiler/linker flags\n"
    unless defined $cflags && length $cflags && defined $libs && length $libs;

my $sdl_cflags = Alien::SDL3::Native->cflags;
my $sdl_libs = Alien::SDL3::Native->libs;
die "Alien::SDL3::Native did not provide compiler/linker flags\n"
    unless defined $sdl_cflags && defined $sdl_libs && length $sdl_libs;
$cflags .= " $sdl_cflags -DRMLUI_SDL_VERSION_MAJOR=3";
$libs .= " $sdl_libs";
$libs .= ' -ldl' if $^O eq 'linux' || $^O eq 'freebsd';

WriteMakefile(
    NAME => 'RmlUi',
    VERSION_FROM => 'lib/RmlUi.pm',
    ABSTRACT => 'Native Perl bindings for RmlUi',
    AUTHOR => 'Joshua S. Day',
    LICENSE => 'mit',
    MIN_PERL_VERSION => '5.016',
    CONFIGURE_REQUIRES => {
        'ExtUtils::MakeMaker' => '7.12',
        'Alien::RmlUi' => '0.04',
        'Alien::SDL3::Native' => '0.01',
    },
    PREREQ_PM => { 'Alien::RmlUi' => '0.04', 'Alien::SDL3::Native' => '0.01' },
    TEST_REQUIRES => { 'Test::More' => '0.98', 'MIME::Base64' => 0, 'File::Temp' => 0 },
    depend => { 'NativeWindow$(OBJ_EXT)' => 'NativeWindow.h third_party/stb_image.h' },
    OBJECT => '$(BASEEXT)$(OBJ_EXT) NativeWindow$(OBJ_EXT) RmlUi_Renderer_GL3$(OBJ_EXT) RmlUi_Platform_SDL$(OBJ_EXT)',
    PM => {
        map { $_ => '$(INST_LIB)/' . substr($_, 4) } (
            qw(lib/RmlUi.pm lib/RmlUi/Application.pm lib/RmlUi/Input.pm lib/RmlUi/Renderer.pm lib/RmlUi/System.pm),
            glob('lib/RmlUi/fonts/*')
        )
    },
    CC => $cxx,
    LD => $cxx,
    CCFLAGS => "$perl_ccflags -std=c++17 $cflags",
    # Preserve archive paths and link order from the Alien. MakeMaker's
    # LIBS parser may discard flags it does not recognize.
    LIBS => [''],
    dynamic_lib => { OTHERLDFLAGS => $libs },
    XSOPT => '-C++',
    clean => { FILES => 'RmlUi.c' },
    META_MERGE => {
        'meta-spec' => { version => 2 },
        resources => {
            repository => {
                type => 'git',
                url => 'https://github.com/haxmeister/perl-RmlUi.git',
                web => 'https://github.com/haxmeister/perl-RmlUi',
            },
            bugtracker => { web => 'https://github.com/haxmeister/perl-RmlUi/issues' },
        },
    },
);
