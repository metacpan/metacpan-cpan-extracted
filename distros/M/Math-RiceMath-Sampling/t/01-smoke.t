package main;

use 5.020;
use strict;
use warnings;
use Test2::V0;

require Math::RiceMath::Sampling::Library;

# Given each platform name, when the file names are read, then they match the platform.
for my $case (
    [ MSWin32 => [qw(ricemath_sampling_capi.dll libricemath_sampling_capi.dll)] ],
    [ darwin  => ['libricemath_sampling_capi.dylib'] ],
    [ linux   => ['libricemath_sampling_capi.so'] ],
    )
{
    is( [ Math::RiceMath::Sampling::Library::file_names( $case->[0] ) ], $case->[1], $case->[0] );
}

# Given a missing RICEMATH_SAMPLING_LIB, when the library is sought, then LibraryNotFound names it.
my $error = dies {
    local $ENV{RICEMATH_SAMPLING_LIB} = '/nonexistent/lib.so';
    Math::RiceMath::Sampling::Library::find();
};
isa_ok( $error, ['Math::RiceMath::Sampling::Error::LibraryNotFound'], 'error class' );
like( "$error", qr/RICEMATH_SAMPLING_LIB/msx, 'error names the variable' );
like(
    "$error",
    qr{https://github[.]com/ricemath/ricemath-sampling/releases}msx,
    'error names the URL'
);

# Given the version, when checked, then it is strict.
require version;
ok( version::is_strict($Math::RiceMath::Sampling::Library::VERSION), 'strict version' );

# Given a library, when loaded, then core functions work; else skip the live calls.
my $found = eval { Math::RiceMath::Sampling::Library::find() };
SKIP: {
    skip 'no native library installed: live FFI calls skipped', 3 if !$found;
    skip 'FFI::Platypus is not installed', 3 if !eval { require FFI::Platypus; 1 };
    require Math::RiceMath::Sampling;
    my $u = Math::RiceMath::Sampling::uniform_open( 1 << 63 );
    ok( $u > 0 && $u < 1, 'uniform_open is in (0, 1)' );
    my $rng = sub { return 1 << 63 };
    my $e   = Math::RiceMath::Sampling::exponential( 2, $rng );
    ok( $e > 0, 'exponential is positive' );
    my $n = Math::RiceMath::Sampling::normal( 10, 2, $rng );
    ok( $n > 0, 'normal is a number' );
}

done_testing;

1;
