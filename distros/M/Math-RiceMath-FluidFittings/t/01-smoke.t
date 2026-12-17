package main;
use strict;
use warnings;
use Test2::V0;
use version                              ();
use Math::RiceMath::FluidFittings        ();
use Math::RiceMath::FluidFittings::FFI   ();
use Math::RiceMath::FluidFittings::Error ();

# Given a strict version, when checked, then version accepts it.
ok( version::is_strict($Math::RiceMath::FluidFittings::VERSION), 'strict version' );

# Given each platform, when names are asked, then the file names match.
{
    local $^O = 'MSWin32';
    is( [ Math::RiceMath::FluidFittings::FFI->library_names ],
        [ 'ricemath_fluid_fittings_capi.dll', 'libricemath_fluid_fittings_capi.dll' ],
        'windows names'
    );
    local $^O = 'darwin';
    is( [ Math::RiceMath::FluidFittings::FFI->library_names ],
        ['libricemath_fluid_fittings_capi.dylib'],
        'macos name'
    );
    local $^O = 'linux';
    is( [ Math::RiceMath::FluidFittings::FFI->library_names ],
        ['libricemath_fluid_fittings_capi.so'],
        'linux name'
    );
}

# Given a missing explicit path, when loading, then LibraryNotFound names the variable.
{
    local $ENV{RICEMATH_FLUIDFITTINGS_LIB} = '/nonexistent/ricemath-missing-library';
    my $release_url = 'https://github.com/ricemath/ricemath-fluid-fittings/releases';
    my $error       = dies { Math::RiceMath::FluidFittings::FFI->library };
    like( "$error", qr/RICEMATH_FLUIDFITTINGS_LIB/xms, 'names the variable' );
    like( "$error", qr/\Q$release_url\E/xms,           'names the release URL' );
    isa_ok( $error, ['Math::RiceMath::FluidFittings::Error::LibraryNotFound'] );
}

# Given a native library, when called, then results are right.
my $path = eval { Math::RiceMath::FluidFittings::FFI->library };
if ( !defined $path || !eval { require FFI::Platypus; 1 } ) {
    diag 'no native library or FFI::Platypus found: live FFI calls skipped';
}
else {
    is( Math::RiceMath::FluidFittings::cv_to_kv(10), float( 8.6, tolerance => 0.1 ), 'cv_to_kv' );
    is( Math::RiceMath::FluidFittings::pressure_drop( 2, 1000, 3 ), 9000, 'pressure_drop' );
    ok( dies { Math::RiceMath::FluidFittings::k_to_kv( -1, 0.1 ) }, 'domain error throws' );
}
done_testing;
1;
