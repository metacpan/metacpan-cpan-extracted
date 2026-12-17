#!/usr/bin/env perl
use strict;
use warnings;
use Test2::V0;
use Carp       qw(croak);
use File::Temp qw(tempdir);
use File::Spec;
use version                  ();
use Math::RiceMath::ArchGeom ();

# Given each platform, when names are requested, then native suffixes are used.
is( [ Math::RiceMath::ArchGeom::library_names('MSWin32') ],
    [qw(ricemath_arch_geom_capi.dll libricemath_arch_geom_capi.dll)],
    'Windows names'
);
is( [ Math::RiceMath::ArchGeom::library_names('darwin') ],
    ['libricemath_arch_geom_capi.dylib'],
    'macOS name'
);
is( [ Math::RiceMath::ArchGeom::library_names('linux') ],
    ['libricemath_arch_geom_capi.so'],
    'Linux name'
);
ok( version::is_strict($Math::RiceMath::ArchGeom::VERSION), 'strict CPAN version' );
is( $Math::RiceMath::ArchGeom::VERSION, 'v0.1.2', 'release version' );

# Given an explicit missing path, when discovery runs, then it fails before fallback.
{
    local $ENV{RICEMATH_ARCH_GEOM_LIB} = '/nonexistent/ricemath-library';
    my $error = dies { Math::RiceMath::ArchGeom::library_path() };
    isa_ok( $error, ['Math::RiceMath::ArchGeom::Error::LibraryNotFound'] );
    like(
        "$error",
        qr/RICEMATH_ARCH_GEOM_LIB=.*platform[ ]filenames=/xms,
        'names override and platform'
    );
    like(
        "$error",
        qr{https://github.com/ricemath/ricemath-arch-geom/releases}xms,
        'gives archive location'
    );
}

# Given candidate files, when providers run, then discovery preserves search order.
my $directory = tempdir( CLEANUP => 1 );
my @names     = Math::RiceMath::ArchGeom::library_names($^O);
my $file      = File::Spec->catfile( $directory, $names[0] );
open my $handle, '>', $file or croak "Cannot create candidate: $!";
close $handle or croak "Cannot close candidate: $!";
is( Math::RiceMath::ArchGeom::first_library( [ undef, sub { }, '/missing', $directory ], \@names ),
    $file,
    'first existing candidate'
);
{
    local $ENV{RICEMATH_ARCH_GEOM_LIB} = $file;
    is( Math::RiceMath::ArchGeom::library_path(), $file, 'explicit override' );
}
{
    local $INC{'Alien/RiceMath.pm'} = __FILE__;
    my $alien = mock 'Alien::RiceMath' => ( add => [ dynamic_libs => sub { return $file; } ] );
    local $ENV{RICEMATH_ARCH_GEOM_LIB} = q{};
    is( Math::RiceMath::ArchGeom::library_path(), $file, 'optional Alien precedes other paths' );
    $alien->override( dynamic_libs => sub { croak 'unavailable'; } );
    is( Math::RiceMath::ArchGeom::alien_library( \@names ), undef, 'optional Alien failure' );
}
{
    require File::Path;
    my $share = File::Spec->catdir( $directory, 'auto', 'share', 'dist', 'Math-RiceMath-ArchGeom' );
    File::Path::make_path($share);
    require File::Copy;
    my $shared = File::Spec->catfile( $share, $names[0] );
    File::Copy::copy( $file, $shared ) or croak "Cannot copy candidate: $!";
    my $providers = mock 'Math::RiceMath::ArchGeom' => (
        override => [
            alien_library  => sub { return; },
            system_library => sub { croak 'share must precede system'; }
        ],
    );
    local @INC = ( $directory, @INC );
    local $ENV{RICEMATH_ARCH_GEOM_LIB} = undef;
    is( Math::RiceMath::ArchGeom::library_path(), $shared, 'installed share directory' );
}
{
    local $INC{'FFI/CheckLib.pm'} = __FILE__;
    my $mode    = FFI::CheckLib->can('find_lib') ? 'override' : 'add';
    my $checker = mock 'FFI::CheckLib' => ( $mode => [ find_lib => sub { return $file; } ] );
    is( Math::RiceMath::ArchGeom::system_library( \@names ), $file, 'optional CheckLib' );
    $checker->override( find_lib => sub { croak 'unavailable'; } );
    my $variable
        = $^O eq 'MSWin32' ? 'PATH' : $^O eq 'darwin' ? 'DYLD_LIBRARY_PATH' : 'LD_LIBRARY_PATH';
    local $ENV{$variable} = $directory;
    is( Math::RiceMath::ArchGeom::system_library( \@names ),
        $file, 'core scan after provider failure' );
}

# Given an installed library, when public functions run, then geometry is returned.
my $path;
my $error = dies { $path = Math::RiceMath::ArchGeom::library_path() };
SKIP: {
    if ($error) {
        croak $error if defined $ENV{RICEMATH_ARCH_GEOM_LIB} && length $ENV{RICEMATH_ARCH_GEOM_LIB};
        note("Native calls skipped: $error");
        skip 'native library is not installed', 3;
    }
    is( Math::RiceMath::ArchGeom::rafter_length( 4, 0.75 ),           5, 'rafter length' );
    is( Math::RiceMath::ArchGeom::average_end_area_volume( 2, 4, 3 ), 9, 'volume' );
    is( Math::RiceMath::ArchGeom::polygon_props( [ [ 0, 0 ], [ 4, 0 ], [ 4, 3 ], [ 0, 3 ] ] )
            ->{area},
        12,
        'polygon area'
    );
}
done_testing();
