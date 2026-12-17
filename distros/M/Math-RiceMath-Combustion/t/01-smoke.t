package main;
use 5.020;
use strict;
use warnings;
use English qw(-no_match_vars);
use Test2::V0;
use File::Spec;
use version                         ();
use File::Temp                      qw(tempdir);
use Math::RiceMath::Combustion      qw(cj_detonation stoichiometric_ratio);
use Math::RiceMath::Combustion::FFI ();

my $releases = 'https://github.com/ricemath/ricemath-combustion/releases';

# Given the version, when checked, then it is a strict CPAN version.
ok( version::is_strict($Math::RiceMath::Combustion::VERSION), 'version is strict' );
is( $Math::RiceMath::Combustion::VERSION, 'v0.1.2', 'version is v0.1.2' );

# Given each platform, when the names are listed, then they match the platform.
is( [ Math::RiceMath::Combustion::FFI::library_names('MSWin32') ],
    [ 'ricemath_combustion_capi.dll', 'libricemath_combustion_capi.dll' ],
    'Windows names'
);
is( [ Math::RiceMath::Combustion::FFI::library_names('darwin') ],
    ['libricemath_combustion_capi.dylib'],
    'macOS name'
);
is( [ Math::RiceMath::Combustion::FFI::library_names('linux') ],
    ['libricemath_combustion_capi.so'],
    'Linux name'
);

# Given a missing path in RICEMATH_COMBUSTION_LIB, when located, then LibraryNotFound is thrown.
{
    my $missing = File::Spec->catfile( tempdir( CLEANUP => 1 ), 'absent.so' );
    local $ENV{RICEMATH_COMBUSTION_LIB} = $missing;
    my $error = dies { Math::RiceMath::Combustion::FFI::locate_library() };
    isa_ok( $error, ['Math::RiceMath::Combustion::Error::LibraryNotFound'], 'error class' );
    like( "$error", qr/RICEMATH_COMBUSTION_LIB/xms, 'message names the variable' );
    like( "$error", qr/\Q$releases\E/xms,           'message names the releases page' );
}

# Given a library path in RICEMATH_COMBUSTION_LIB, when located, then that path is returned.
{
    my $dir  = tempdir( CLEANUP => 1 );
    my $file = File::Spec->catfile( $dir, 'lib.so' );
    open my $handle, '>', $file or die "Cannot write $file: $ERRNO\n";
    close $handle or die "Cannot close $file: $ERRNO\n";
    local $ENV{RICEMATH_COMBUSTION_LIB} = $file;
    is( Math::RiceMath::Combustion::FFI::locate_library(), $file, 'environment path wins' );
}

# Given the native library, when core functions are called, then they return values.
my $found = eval {
    local $ENV{RICEMATH_COMBUSTION_LIB} = $ENV{RICEMATH_COMBUSTION_LIB};
    Math::RiceMath::Combustion::FFI::locate_library();
};
if ( !$found ) {
    diag('No native library found: live FFI calls skipped.');
}
else {
    my $state = cj_detonation( 1.4, 2 );
    is( ref $state, 'HASH', 'cj_detonation returns a hash' );
    my $error = dies { stoichiometric_ratio( [], [], [] ) };
    ok( defined $error, 'invalid input throws' );
}
done_testing();

1;
