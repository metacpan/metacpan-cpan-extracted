package main;

use strict;
use warnings;
use Test2::V0;
use Math::RiceMath::Cosmo      ();
use Math::RiceMath::Cosmo::FFI ();

# Given each operating system name, when the names are listed, then they match the platform.
is( [ Math::RiceMath::Cosmo::FFI::library_names('MSWin32') ],
    [ 'ricemath_cosmo_capi.dll', 'libricemath_cosmo_capi.dll' ],
    'Windows names'
);
is( [ Math::RiceMath::Cosmo::FFI::library_names('darwin') ],
    ['libricemath_cosmo_capi.dylib'],
    'macOS name'
);
is( [ Math::RiceMath::Cosmo::FFI::library_names('linux') ],
    ['libricemath_cosmo_capi.so'],
    'Linux name'
);

# Given RICEMATH_COSMO_LIB names a missing file, when the path is read, then it throws.
{
    local $ENV{RICEMATH_COSMO_LIB} = '/nonexistent/ricemath/libricemath_cosmo_capi.so';
    my $error = dies { Math::RiceMath::Cosmo::FFI::library_path() };
    isa_ok( $error, ['Math::RiceMath::Cosmo::Error::LibraryNotFound'], 'error class' );
    like( "$error", qr/RICEMATH_COSMO_LIB/x, 'the message names the variable' );
    like(
        "$error",
        qr{https://github\.com/ricemath/ricemath-cosmo/releases}x,
        'the message names the releases page'
    );
}

# Given RICEMATH_COSMO_LIB names a file, when the path is read, then the file is used.
{
    local $ENV{RICEMATH_COSMO_LIB} = $0;
    is( Math::RiceMath::Cosmo::FFI::library_path(), $0, 'the variable wins' );
}

# Given a native library, when core functions run, then they return numbers.
my $path = eval { Math::RiceMath::Cosmo::FFI::library_path() };
if ( !defined $path ) {
    diag('no native library found: skipping the live calls');
}
else {
    my $c = { h0 => 70, om0 => 0.3 };
    my $d = Math::RiceMath::Cosmo::luminosity_distance( $c, 0.5 );
    ok( $d > 0,                                     'luminosity_distance is positive' );
    ok( Math::RiceMath::Cosmo::age( $c, 0 ) > 0,    'age is positive' );
    ok( Math::RiceMath::Cosmo::hubble_time($c) > 0, 'hubble_time is positive' );
}

done_testing;

1;
