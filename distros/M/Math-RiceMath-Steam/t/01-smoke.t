package main;

use strict;
use warnings;
use Test2::V0;
use Math::RiceMath::Steam ();
use Math::RiceMath::Steam::FFI;

# Given an operating system name, when names are listed, then the platform file names match.
is( [ Math::RiceMath::Steam::FFI::library_names('MSWin32') ],
    [ 'ricemath_steam_capi.dll', 'libricemath_steam_capi.dll' ],
    'Windows names'
);
is( [ Math::RiceMath::Steam::FFI::library_names('darwin') ],
    ['libricemath_steam_capi.dylib'],
    'macOS name'
);
is( [ Math::RiceMath::Steam::FFI::library_names('linux') ],
    ['libricemath_steam_capi.so'],
    'Linux name'
);

# Given a missing RICEMATH_STEAM_LIB path, when the loader runs, then it throws LibraryNotFound.
{
    local $ENV{RICEMATH_STEAM_LIB} = '/nonexistent/libricemath_steam_capi.so';
    my $error = dies { Math::RiceMath::Steam::FFI::find_library() };
    isa_ok( $error, ['Math::RiceMath::Steam::Error::LibraryNotFound'], 'error class' );
    like( "$error", qr/RICEMATH_STEAM_LIB/xms, 'message names the variable' );
}

# Given no library anywhere, when the loader runs, then the message names the release page.
{
    local $ENV{RICEMATH_STEAM_LIB} = undef;
    delete $ENV{RICEMATH_STEAM_LIB};
    local $ENV{LD_LIBRARY_PATH}   = q{};
    local $ENV{DYLD_LIBRARY_PATH} = q{};
    my $found = eval { Math::RiceMath::Steam::FFI::find_library( os => 'linux' ) };
    if ( !defined $found ) {
        like(
            "$@",
            qr{https://github[.]com/ricemath/ricemath-steam/releases}xms,
            'message names the release page'
        );
    }
    else {
        ok( -f $found, 'a library was found' );
    }
}

# Given a found library, when public functions run, then results are sane.
my $library = eval { Math::RiceMath::Steam::FFI::find_library() };
SKIP: {
    skip( 'no native library installed; set RICEMATH_STEAM_LIB for live calls', 2 )
        if !defined $library;
    my $state = Math::RiceMath::Steam::region1( 3, 300 );
    ok( $state->{rho} > 900 && $state->{rho} < 1100, 'region1 density is near water' );
    my $pressure = Math::RiceMath::Steam::saturation_pressure(373.15);
    ok( $pressure > 0.09 && $pressure < 0.11, 'saturation pressure at 373.15 K is near 0.1 MPa' );
}

done_testing;

1;
