package main;
use strict;
use warnings;
use File::Temp qw(tempdir);
use File::Spec;
use Math::RiceMath::Ode ();
use Math::RiceMath::Ode::FFI;
use version ();
require Test2::V0;    # Runtime load keeps perl -c independent of test dependencies.
Test2::V0->import;

# Given the module, when its version is checked, then it is strict.
ok( version::is_strict($Math::RiceMath::Ode::VERSION), 'version is strict' );

# Given each platform, when the file names are read, then they match the platform.
is( [ Math::RiceMath::Ode::FFI::library_names('MSWin32') ],
    [qw(ricemath_ode_capi.dll libricemath_ode_capi.dll)],
    'windows names'
);
is( [ Math::RiceMath::Ode::FFI::library_names('darwin') ], ['libricemath_ode_capi.dylib'],
    'macos' );
is( [ Math::RiceMath::Ode::FFI::library_names('linux') ], ['libricemath_ode_capi.so'], 'linux' );

# Given a missing RICEMATH_ODE_LIB, when the path is resolved, then LibraryNotFound names it.
{
    local $ENV{RICEMATH_ODE_LIB} = File::Spec->catfile( tempdir( CLEANUP => 1 ), 'missing.so' );
    my $error = dies( sub { Math::RiceMath::Ode::FFI::library_path() } );
    isa_ok( $error, ['Math::RiceMath::Ode::Error::LibraryNotFound'], 'error class' );
    like( "$error", qr/RICEMATH_ODE_LIB/msx, 'names the variable' );
    like( "$error", qr{https://github[.]com/ricemath/ricemath-ode/releases}msx, 'names the URL' );
}

# Given a native library, when core functions run, then results are correct.
my $path = eval { Math::RiceMath::Ode::FFI::library_path() };
if ( !defined $path ) {
    diag('no native library installed: live FFI calls are skipped');
}
else {
    my $length = Math::RiceMath::Ode::work_len( 7, 1 );
    ok( $length > 0,                                  'work_len is positive' );
    ok( Math::RiceMath::Ode::band_len( 3, 1, 1 ) > 0, 'band_len is positive' );
    my $y = [1];
    Math::RiceMath::Ode::solve(
        'dopri5', sub { [ -$_[1][0] ] },
        0, 1, $y,
        { rtol => 1e-8, atol => 1e-10 },
        [ (0) x $length ]
    );
    ok( abs( $y->[0] - exp(-1) ) < 1e-6, 'solve of y prime = -y' );
}
done_testing();
1;
