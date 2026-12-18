package main;
use strict;
use warnings;
use Test2::V0;
use version 0.9913;
use FindBin qw($Bin);
use lib "$Bin/lib";
use RiceMathProbe;
BEGIN { my $why = RiceMathProbe::missing_platypus(); plan( skip_all => $why ) if $why; }
use Math::RiceMath::Quad qw(gauss_legendre trapezoid simpson);
use Math::RiceMath::Quad::FFI;

# Given each platform name, the loader picks the matching file names.
is( [ Math::RiceMath::Quad::FFI::library_names('MSWin32') ],
    [qw(ricemath_quad_capi.dll libricemath_quad_capi.dll)],
    'MSWin32 names'
);
is( [ Math::RiceMath::Quad::FFI::library_names('darwin') ],
    ['libricemath_quad_capi.dylib'],
    'darwin name'
);
is( [ Math::RiceMath::Quad::FFI::library_names('linux') ],
    ['libricemath_quad_capi.so'],
    'linux name'
);
ok( version::is_strict($Math::RiceMath::Quad::VERSION), 'VERSION is strict' );

# Given RICEMATH_QUAD_LIB names a missing file, the loader throws at once.
{
    local $ENV{RICEMATH_QUAD_LIB} = '/nonexistent/ricemath/no-library';
    my $error = dies { Math::RiceMath::Quad::FFI::find_library() };
    isa_ok( $error, ['Math::RiceMath::Quad::Error::LibraryNotFound'] );
    like( "$error", qr{RICEMATH_QUAD_LIB}msx, 'message names the variable' );
    like(
        "$error",
        qr{https://github[.]com/ricemath/ricemath-quad/releases}msx,
        'message names releases'
    );
}

# Given a found library, core functions return correct numbers.
my $found = eval { Math::RiceMath::Quad::FFI::find_library() };
SKIP: {
    skip( 'native library not present: build it or set RICEMATH_QUAD_LIB', 3 ) if !$found;
    is( trapezoid( [ 0, 1, 2 ], 1 ), 2, 'trapezoid' );
    ok( abs( gauss_legendre( sub { $_[0]**2 }, 0, 1, 8 ) - 1 / 3 ) < 1e-12, 'gauss_legendre' );
    ok( abs( simpson( [ 0, 1, 4 ], 1 ) - 8 / 3 ) < 1e-12,                   'simpson' );
}
done_testing;
1;
