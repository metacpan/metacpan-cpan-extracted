package main;

use 5.020;
use strict;
use warnings;

use Test2::V0;
use Math::RiceMath::Dynamics      qw(rayleigh_ratio srss);
use Math::RiceMath::Dynamics::FFI ();

# Given each platform name, when names are listed, then the filenames match.
is( [ Math::RiceMath::Dynamics::FFI::library_names('MSWin32') ],
    [ 'ricemath_dynamics_capi.dll', 'libricemath_dynamics_capi.dll' ],
    'Windows names'
);
is( [ Math::RiceMath::Dynamics::FFI::library_names('darwin') ],
    ['libricemath_dynamics_capi.dylib'],
    'macOS name'
);
is( [ Math::RiceMath::Dynamics::FFI::library_names('linux') ],
    ['libricemath_dynamics_capi.so'],
    'Linux name'
);

# Given a missing override, when the library is found, then LibraryNotFound names the sources.
{
    local $ENV{RICEMATH_DYNAMICS_LIB} = '/nonexistent/ricemath-missing-library';
    my $error = dies { Math::RiceMath::Dynamics::FFI::find_library() };
    isa_ok( $error, ['Math::RiceMath::Dynamics::Error::LibraryNotFound'] );
    like( "$error", qr/RICEMATH_DYNAMICS_LIB/xms, 'message names the variable' );
    like(
        "$error",
        qr{https://github[.]com/ricemath/ricemath-dynamics/releases}xms,
        'message names the release page'
    );
}

# Given a found library, when public functions run, then results are correct.
my $found = eval { Math::RiceMath::Dynamics::FFI::find_library() };
if ($found) {
    is( srss( [ 3, 4 ] ), 5, 'srss of 3 and 4 is 5' );
    my $ratio = rayleigh_ratio( 0.5, 0.01, 2 );
    ok( defined $ratio, 'rayleigh_ratio returns a value' );
}
else {
    diag('No native library found: live FFI calls skipped.');
}

done_testing;

1;
