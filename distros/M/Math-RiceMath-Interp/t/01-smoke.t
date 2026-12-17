package main;

use strict;
use warnings;
use Test2::V0;
use version ();
use FindBin qw($Bin);
use lib "$Bin/../lib";
use Math::RiceMath::Interp qw(find_interval check_grid);
use Math::RiceMath::Interp::FFI;

ok( version::is_strict($Math::RiceMath::Interp::VERSION), 'VERSION is strict' );
is( [ Math::RiceMath::Interp::FFI::library_names('MSWin32') ],
    [qw(ricemath_interp_capi.dll libricemath_interp_capi.dll)],
    'Windows names'
);
is( [ Math::RiceMath::Interp::FFI::library_names('darwin') ],
    ['libricemath_interp_capi.dylib'],
    'macOS name'
);
is( [ Math::RiceMath::Interp::FFI::library_names('linux') ],
    ['libricemath_interp_capi.so'],
    'Linux name'
);

{
    local $ENV{RICEMATH_INTERP_LIB} = '/nonexistent/ricemath/missing-lib';
    my $err = dies { Math::RiceMath::Interp::FFI::find_library() };
    isa_ok( $err, ['Math::RiceMath::Interp::Error::LibraryNotFound'], 'missing path throws' );
    like( "$err", qr/RICEMATH_INTERP_LIB/msx, 'message names the variable' );
    like(
        "$err",
        qr{https://github[.]com/ricemath/ricemath-interp/releases}msx,
        'message names the releases URL'
    );
}

if ( !eval { Math::RiceMath::Interp::FFI::find_library() } ) {
    diag('no native library found: live FFI calls skipped');
}
else {
    is( find_interval( [ 0, 1, 2, 3 ], 1.5 ), 1,     'find_interval' );
    is( check_grid( 'x', [ 0, 1, 2 ], 2 ),    undef, 'check_grid accepts a good grid' );
    ok( dies { check_grid( 'x', [ 0, 0, 2 ], 2 ) }, 'check_grid rejects a bad grid' );
}

done_testing;

1;
