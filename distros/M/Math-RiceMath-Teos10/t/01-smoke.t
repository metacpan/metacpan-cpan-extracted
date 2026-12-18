package main;

use 5.020;
use strict;
use warnings;
require Test2::V0;
Test2::V0->import;
require version;
require Math::RiceMath::Teos10;
require Math::RiceMath::Teos10::FFI;

# Given each platform, when the file names are asked, then the extension matches the platform.
is( [ Math::RiceMath::Teos10::FFI::library_names('MSWin32') ],
    [qw(ricemath_teos10_capi.dll libricemath_teos10_capi.dll)],
    'Windows names'
);
is( [ Math::RiceMath::Teos10::FFI::library_names('darwin') ],
    ['libricemath_teos10_capi.dylib'],
    'macOS name'
);
is( [ Math::RiceMath::Teos10::FFI::library_names('linux') ],
    ['libricemath_teos10_capi.so'],
    'Linux name'
);

# Given the module version, when checked, then it is a strict version.
ok( version::is_strict($Math::RiceMath::Teos10::VERSION), 'version is strict' );

# Given a missing library path in the environment, when the path is resolved, then it throws.
{
    local $ENV{RICEMATH_TEOS10_LIB} = '/nonexistent/ricemath/library';
    my $error = Test2::V0::dies( sub { Math::RiceMath::Teos10::FFI::library_path() } );
    isa_ok( $error, ['Math::RiceMath::Teos10::Error::LibraryNotFound'], 'error class' );
    like( $error->reason, qr{RICEMATH_TEOS10_LIB}xms, 'message names the variable' );
    like(
        $error->reason,
        qr{https://github[.]com/ricemath/ricemath-teos10/releases}xms,
        'message names the releases page'
    );
}

# Given an installed library, when public functions run, then they return numbers.
my $path = eval { Math::RiceMath::Teos10::FFI::library_path() };
if ( !defined $path ) {
    note('no native library found: live FFI calls skipped');
}
else {
    my $sa = Math::RiceMath::Teos10::sa_from_sp( 35, 0 );
    cmp_ok( $sa, q{>}, 35, 'sa_from_sp gives a value above the practical salinity' );
    my $rho = Math::RiceMath::Teos10::rho_t( $sa, 10, 1000 );
    cmp_ok( $rho, q{>}, 1000, 'rho_t gives a sea water density' );
    my $ct = Math::RiceMath::Teos10::ct_from_t( $sa, 10, 1000 );
    cmp_ok( $ct, q{>}, 0, 'ct_from_t gives a number' );
}
done_testing();
1;
