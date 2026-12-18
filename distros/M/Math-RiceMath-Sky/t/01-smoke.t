package main;

use strict;
use warnings;
use Carp qw(croak);
use Test2::V0;
use File::Spec               ();
use File::Temp               qw(tempdir);
use Math::RiceMath::Sky::FFI qw(library_names find_library library_path);
use Math::RiceMath::Sky::Error;

# Given a platform name, the loader must give that platform's library file names.
is( [ library_names('MSWin32') ],
    [ 'ricemath_sky_capi.dll', 'libricemath_sky_capi.dll' ],
    'Windows names'
);
is( [ library_names('darwin') ], ['libricemath_sky_capi.dylib'], 'macOS name' );
is( [ library_names('linux') ],  ['libricemath_sky_capi.so'],    'Linux name' );

# Given RICEMATH_SKY_LIB with a missing path, loading must throw LibraryNotFound.
{
    local $ENV{RICEMATH_SKY_LIB}
        = File::Spec->catfile( File::Spec->tmpdir, 'no-such-ricemath-lib' );
    is( find_library(), undef, 'a missing RICEMATH_SKY_LIB gives no library' );
    my $error = dies { library_path() };
    isa_ok( $error, ['Math::RiceMath::Sky::Error::LibraryNotFound'], 'error class' );
    like( "$error", qr/RICEMATH_SKY_LIB/msx, 'message names RICEMATH_SKY_LIB' );
    my $url = 'https://github.com/ricemath/ricemath-sky/releases';
    ok( index( "$error", $url ) >= 0, 'message names the release page' );
}

# Given RICEMATH_SKY_LIB with an existing file, that file is the library.
{
    my $dir  = tempdir( 'ricemath-smoke-XXXXXX', TMPDIR => 1, CLEANUP => 1 );
    my $file = File::Spec->catfile( $dir, 'libricemath_sky_capi.so' );
    open my $fh, '>', $file or croak "create $file: $!";
    close $fh or croak "close $file: $!";
    local $ENV{RICEMATH_SKY_LIB} = $file;
    is( find_library(), $file, 'an existing RICEMATH_SKY_LIB wins' );
}

# Given a native library, core public functions must work.
my $found = find_library();
if ( !defined $found ) {
    diag('no native library found: live FFI calls skipped');
}
else {
    require Math::RiceMath::Sky;
    my $jd = Math::RiceMath::Sky::julian_day( 2000, 1, 1.5 );
    is( $jd, 2451545, 'julian_day of J2000' );
    my $obliquity = Math::RiceMath::Sky::mean_obliquity($jd);
    ok( $obliquity > 0.40 && $obliquity < 0.41, 'mean_obliquity is near 23.4 degrees in radians' )
        or diag("got $obliquity");
    is( Math::RiceMath::Sky::day_of_week($jd), 6, 'day_of_week of J2000 is Saturday' );
}

done_testing;

1;
