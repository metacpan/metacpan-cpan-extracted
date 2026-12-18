package main;
use strict;
use warnings;
use FindBin qw($Bin);
use Test2::V0;
use lib "$Bin/../lib";

BEGIN {
    my $native = eval {
        require Math::RiceMath::Unitary::FFI;
        Math::RiceMath::Unitary::FFI::find_library();
        1;
    };
    if ( !$native ) {
        my ($why) = split /\n/x, "$@";
        plan( skip_all => "needs FFI::Platypus and the native library: $why" );
    }
}
use Math::RiceMath::Unitary qw(rx zyz_angles);
use Math::RiceMath::Unitary::FFI;

# Given a platform name, when the loader lists file names, then they match the platform.
is( [ Math::RiceMath::Unitary::FFI::library_names('MSWin32') ],
    [qw(ricemath_unitary_capi.dll libricemath_unitary_capi.dll)],
    'Windows names'
);
is( [ Math::RiceMath::Unitary::FFI::library_names('darwin') ],
    ['libricemath_unitary_capi.dylib'],
    'macOS name'
);
is( [ Math::RiceMath::Unitary::FFI::library_names('linux') ],
    ['libricemath_unitary_capi.so'],
    'Linux name'
);

# Given the strict version, then version::is_strict is true.
require version;
ok( version::is_strict($Math::RiceMath::Unitary::VERSION), 'the version is strict' );

# Given a missing RICEMATH_UNITARY_LIB, when the loader runs, then it throws LibraryNotFound.
{
    local $ENV{RICEMATH_UNITARY_LIB} = '/nonexistent/ricemath/lib.so';
    my $error = dies { Math::RiceMath::Unitary::FFI::find_library() };
    isa_ok( $error, ['Math::RiceMath::Unitary::Error::LibraryNotFound'], 'error class' );
    like( "$error", qr{RICEMATH_UNITARY_LIB}x, 'the message names the variable' );
    like(
        "$error",
        qr{https://github[.]com/ricemath/ricemath-unitary/releases}x,
        'the message names the releases page'
    );
}

# Given a native library, when two functions run, then they return values.
my $found = eval { Math::RiceMath::Unitary::FFI::find_library() };
SKIP: {
    skip 'no native library is installed', 2 if !$found;
    my $gate = rx(0.5);
    is( scalar @{ $gate->{m} }, 8, 'rx gives 8 scalars' );
    ok( ref zyz_angles($gate), 'zyz_angles gives a reference' );
}

done_testing;

1;
