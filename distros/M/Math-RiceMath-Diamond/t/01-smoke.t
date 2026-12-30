package main;
use strict;
use warnings;
use Test2::V0;
use FindBin qw($Bin);
use lib "$Bin/lib";
use NativeLib;
use Math::RiceMath::Diamond::FFI;

# Given each platform name, the file names follow the platform rule.
is( [ Math::RiceMath::Diamond::FFI::library_names('MSWin32') ],
    [ 'ricemath_diamond_capi.dll', 'libricemath_diamond_capi.dll' ],
    'MSWin32 names'
);
is( [ Math::RiceMath::Diamond::FFI::library_names('darwin') ],
    ['libricemath_diamond_capi.dylib'],
    'darwin name'
);
is( [ Math::RiceMath::Diamond::FFI::library_names('linux') ],
    ['libricemath_diamond_capi.so'],
    'linux name'
);

# Given a missing path in RICEMATH_DIAMOND_LIB, the loader throws at once.
my $err = dies {
    Math::RiceMath::Diamond::FFI::find_library( 'linux',
        { RICEMATH_DIAMOND_LIB => '/no/such/lib.so' } );
};
isa_ok( $err, ['Math::RiceMath::Diamond::Error::LibraryNotFound'], 'error class' );
like( "$err", qr/RICEMATH_DIAMOND_LIB/x, 'message names the variable' );

# Given a real file in RICEMATH_DIAMOND_LIB, the loader returns it first.
is( Math::RiceMath::Diamond::FFI::find_library( 'linux', { RICEMATH_DIAMOND_LIB => $0 } ),
    $0, 'the variable wins' );

# Given a strict version, version.pm accepts it.
require version;
require Math::RiceMath::Diamond;
ok( version::is_strict($Math::RiceMath::Diamond::VERSION), 'VERSION is strict' );

# Given a native library, core functions run. Else skip with a diagnostic.
my $why = NativeLib::skip_reason();
SKIP: {
    skip( $why, 2 ) if $why;
    Math::RiceMath::Diamond->import(qw(trace_norm depolarizing_diamond));
    my $norm
        = Math::RiceMath::Diamond::trace_norm( 2, [ [ 1, 0 ], [ 0, 0 ], [ 0, 0 ], [ -1, 0 ] ] );
    is( $norm, 2, 'trace_norm of diag(1,-1) is 2' );
    my $d = Math::RiceMath::Diamond::depolarizing_diamond( 2, 0.0, 0.0 );
    ok( defined $d, 'depolarizing_diamond returns a value' );
}
done_testing;
1;
