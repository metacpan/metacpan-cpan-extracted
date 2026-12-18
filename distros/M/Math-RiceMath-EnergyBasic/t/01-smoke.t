package main;
use strict;
use warnings;
use Test2::V0;
use FindBin qw($Bin);
use lib "$Bin/lib";
use Native;
BEGIN { Native::skip_all_without_library() }
use version                          ();
use Math::RiceMath::EnergyBasic      qw(balance_point degree_day_energy);
use Math::RiceMath::EnergyBasic::FFI ();

# Given each platform, when file names are asked, then the names follow the platform.
is( [ Math::RiceMath::EnergyBasic::FFI::library_names('MSWin32') ],
    [qw(ricemath_energy_basic_capi.dll libricemath_energy_basic_capi.dll)],
    'Windows names'
);
is( [ Math::RiceMath::EnergyBasic::FFI::library_names('darwin') ],
    ['libricemath_energy_basic_capi.dylib'],
    'macOS name'
);
is( [ Math::RiceMath::EnergyBasic::FFI::library_names('linux') ],
    ['libricemath_energy_basic_capi.so'],
    'Linux name'
);

# Given a missing path in the variable, when the library is searched, then LibraryNotFound is thrown.
{
    local $ENV{RICEMATH_ENERGYBASIC_LIB} = '/missing/ricemath-library';
    my $error = dies { Math::RiceMath::EnergyBasic::FFI::find_library() };
    isa_ok( $error, ['Math::RiceMath::EnergyBasic::Error::LibraryNotFound'], 'error class' );
    like( "$error", qr{RICEMATH_ENERGYBASIC_LIB}xms, 'message names the variable' );
    like(
        "$error",
        qr{https://github[.]com/ricemath/ricemath-energy-basic/releases}xms,
        'message names the release page'
    );
}

# Given a found library, when core functions run, then they return the known values.
my $found = eval { Math::RiceMath::EnergyBasic::FFI::find_library() };
if ($found) {
    is( balance_point( 20, 200, 100 ), 18, 'balance_point' );
    ok( degree_day_energy( 100, 10, 1 ) > 0, 'degree_day_energy is positive' );
}
else {
    diag('No native library found: live FFI calls skipped.');
}
ok( version::is_strict($Math::RiceMath::EnergyBasic::VERSION), 'strict version' );
done_testing;
1;
