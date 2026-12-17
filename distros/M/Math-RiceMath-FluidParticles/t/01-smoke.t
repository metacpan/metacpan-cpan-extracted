#!/usr/bin/perl
use strict;
use warnings;

use Test2::V0;
use Math::RiceMath::FluidParticles      ();
use Math::RiceMath::FluidParticles::FFI ();

# Given each platform name, when the file names are listed, then they match the platform.
is( [ Math::RiceMath::FluidParticles::FFI::library_names('MSWin32') ],
    [ 'ricemath_fluid_particles_capi.dll', 'libricemath_fluid_particles_capi.dll' ],
    'Windows names'
);
is( [ Math::RiceMath::FluidParticles::FFI::library_names('darwin') ],
    ['libricemath_fluid_particles_capi.dylib'],
    'macOS name'
);
is( [ Math::RiceMath::FluidParticles::FFI::library_names('linux') ],
    ['libricemath_fluid_particles_capi.so'],
    'Linux name'
);

# Given a missing library path in the environment, when the library is searched, then it throws.
{
    local $ENV{RICEMATH_FLUID_PARTICLES_LIB} = '/nonexistent/ricemath/no-such-library';
    my $error = dies { Math::RiceMath::FluidParticles::FFI::find_library() };
    isa_ok( $error, ['Math::RiceMath::FluidParticles::Error::LibraryNotFound'], 'error class' );
    like( "$error", qr/RICEMATH_FLUID_PARTICLES_LIB/xms, 'message names the variable' );
    my $page = 'https://github.com/ricemath/ricemath-fluid-particles/releases';
    ok( index( "$error", $page ) >= 0, 'message names the releases page' );
}

# Given the library, when core functions are called, then they return finite numbers.
my $found = eval { Math::RiceMath::FluidParticles::FFI::find_library() };
if ( !$found ) {
    diag 'No native library is installed: the live FFI calls are skipped.';
    done_testing;
    exit 0;
}
my $stokes = Math::RiceMath::FluidParticles::stokes_drag_coefficient(0.1);
is( $stokes, float(240), 'Stokes drag at Re 0.1 is 24 / Re' );
ok( Math::RiceMath::FluidParticles::schiller_naumann_drag_coefficient(10) > 0,
    'Schiller-Naumann drag is positive' );
ok( Math::RiceMath::FluidParticles::particle_reynolds_number( 1, 0.001, 1000, 0.001 ) > 0,
    'particle Reynolds number is positive' );
done_testing;
