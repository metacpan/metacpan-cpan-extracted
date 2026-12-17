#!/usr/bin/env perl

use 5.020;
use strict;
use warnings;

use Carp qw(croak);
use File::Spec;
use File::Temp qw(tempdir);

require Test2::V0;
Test2::V0->import();
require Math::RiceMath::PlatesShells;

# Given each platform name, when filenames are listed, then they match the platform.
is( [ Math::RiceMath::PlatesShells::library_filenames('MSWin32') ],
    [qw(ricemath_plates_shells_capi.dll libricemath_plates_shells_capi.dll)],
    'Windows names'
);
is( [ Math::RiceMath::PlatesShells::library_filenames('darwin') ],
    ['libricemath_plates_shells_capi.dylib'],
    'macOS name'
);
is( [ Math::RiceMath::PlatesShells::library_filenames('linux') ],
    ['libricemath_plates_shells_capi.so'],
    'Linux name'
);

# Given a missing override path, when the library is sought, then LibraryNotFound names the sources.
{
    local $ENV{RICEMATH_PLATES_SHELLS_LIB} = '/nonexistent/ricemath/lib.so';
    my $error = dies( sub { Math::RiceMath::PlatesShells::find_library() } );
    like( "$error", qr/RICEMATH_PLATES_SHELLS_LIB/xms, 'Error names the variable' );
    isa_ok( $error, ['Math::RiceMath::PlatesShells::Error::LibraryNotFound'] );
    my $releases = 'https://github.com/ricemath/ricemath-plates-shells/releases';
    like( "$error", qr/\Q$releases\E/xms, 'Error names the release URL' );
}

# Given competing locations, when discovery runs, then it returns the first existing file.
{
    my $temp   = tempdir( CLEANUP => 1 );
    my ($name) = Math::RiceMath::PlatesShells::library_filenames();
    my $path   = File::Spec->catfile( $temp, $name );
    open my $handle, '>', $path or croak 'Cannot create test library';
    close $handle or croak 'Cannot close test library';
    local $ENV{RICEMATH_PLATES_SHELLS_LIB} = $path;
    is( Math::RiceMath::PlatesShells::find_library(), $path, 'Override takes priority' );
    local $ENV{RICEMATH_PLATES_SHELLS_LIB} = q{};
    local $INC{'Alien/RiceMath.pm'}        = __FILE__;
    local $INC{'FFI/CheckLib.pm'}          = __FILE__;
    local *Alien::RiceMath::dynamic_libs
        = sub { return ( File::Spec->catfile( $temp, 'missing' ), $path ) };
    local *FFI::CheckLib::find_lib = sub {return};
    is( Math::RiceMath::PlatesShells::find_library(), $path, 'Optional Alien location' );
    local *Alien::RiceMath::dynamic_libs = sub {return};
    local *FFI::CheckLib::find_lib       = sub { return $path };
    is( Math::RiceMath::PlatesShells::find_library(), $path, 'Optional CheckLib location' );
    local *FFI::CheckLib::find_lib = sub {return};
    local $ENV{LD_LIBRARY_PATH} = $temp;
    is( Math::RiceMath::PlatesShells::find_library(), $path, 'Core environment scan' );
    my $share = File::Spec->catdir( $temp, 'auto', 'share', 'dist', 'Math-RiceMath-PlatesShells' );
    require File::Path;
    File::Path::make_path($share);
    my $shared = File::Spec->catfile( $share, $name );
    open $handle, '>', $shared or croak 'Cannot create shared test library';
    close $handle or croak 'Cannot close shared test library';
    local @INC = ( $temp, @INC );
    is( Math::RiceMath::PlatesShells::find_library(), $shared, 'Share precedes system paths' );
}

# Given a native library, when public functions run, then they return results.
my $found = eval { require FFI::Platypus; Math::RiceMath::PlatesShells::find_library() };
SKIP: {
    skip( 'no FFI::Platypus or native library installed', 2 ) if !defined $found;
    my $plate = { e => 2e11, h => 0.02, nu => 0.3 };
    my $out   = Math::RiceMath::PlatesShells::circular_uniform( $plate, 0, 1, 1000, 0 );
    ok( $out->{w} > 0, 'circular_uniform deflection is positive' );
    my $sphere = Math::RiceMath::PlatesShells::sphere_pressure( 1000, 2 );
    ok( defined $sphere->{n_hoop}, 'sphere_pressure has n_hoop' );
}

done_testing();
