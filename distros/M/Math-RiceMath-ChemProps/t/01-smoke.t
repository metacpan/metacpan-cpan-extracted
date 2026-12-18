package main;

use strict;
use warnings;
use Test2::V0;
use Carp       qw(croak);
use File::Path qw(make_path);
use File::Spec ();
use File::Temp qw(tempdir);
use FindBin    ();
use lib File::Spec->catdir( $FindBin::Bin, File::Spec->updir, 'lib' );
use Math::RiceMath::ChemProps      ();
use Math::RiceMath::ChemProps::FFI ();

my $releases = 'https://github.com/ricemath/ricemath-chem-props/releases';

# Given a platform name, when the file names are listed, then they follow the platform.
is( [ Math::RiceMath::ChemProps::FFI::library_names('MSWin32') ],
    [ 'ricemath_chem_props_capi.dll', 'libricemath_chem_props_capi.dll' ],
    'Windows names'
);
is( [ Math::RiceMath::ChemProps::FFI::library_names('darwin') ],
    ['libricemath_chem_props_capi.dylib'],
    'macOS name'
);
is( [ Math::RiceMath::ChemProps::FFI::library_names('linux') ],
    ['libricemath_chem_props_capi.so'],
    'Linux name'
);

# Given RICEMATH_CHEM_PROPS_LIB names a missing file, when the path is resolved, then it throws.
{
    my $dir = tempdir( CLEANUP => 1 );
    local $ENV{RICEMATH_CHEM_PROPS_LIB} = File::Spec->catfile( $dir, 'missing.so' );
    my $error = dies { Math::RiceMath::ChemProps::FFI::library_path() };
    isa_ok( $error, ['Math::RiceMath::ChemProps::Error::LibraryNotFound'], 'error class' );
    like( "$error", qr/RICEMATH_CHEM_PROPS_LIB/msx, 'message names the variable' );
    like( "$error", qr/\Q$releases\E/msx,           'message names the releases page' );
}

# Given a file in the variable, when the path is resolved, then that file wins.
{
    my $dir  = tempdir( CLEANUP => 1 );
    my $file = File::Spec->catfile( $dir, 'lib.so' );
    open my $out, '>', $file or croak "$file: $!";
    close $out or croak "close $file: $!";
    local $ENV{RICEMATH_CHEM_PROPS_LIB} = $file;
    is( Math::RiceMath::ChemProps::FFI::library_path(), $file, 'variable path is used' );
}

# Given competing discovery routes, when resolving, then Alien, share and CheckLib win in order.
{
    my $dir   = tempdir( CLEANUP => 1 );
    my $share = File::Spec->catdir( $dir, 'auto', 'share', 'dist', 'Math-RiceMath-ChemProps' );
    make_path($share);
    my $file = File::Spec->catfile( $share, Math::RiceMath::ChemProps::FFI::library_names() );
    open my $out, '>', $file or croak "$file: $!";
    close $out or croak "close $file: $!";
    local @INC = ($dir);
    local $ENV{RICEMATH_CHEM_PROPS_LIB} = q{};
    my $alien    = $file;
    my $optional = mock 'Math::RiceMath::ChemProps::FFI' =>
        ( override => [ _optional_path => sub { return $_[0] ? $alien : 'checklib' } ], );
    is( Math::RiceMath::ChemProps::FFI::library_path(), $file, 'Alien wins' );
    $alien = undef;
    is( Math::RiceMath::ChemProps::FFI::library_path(), $file, 'share wins over CheckLib' );
    unlink $file or croak "unlink $file: $!";
    is( Math::RiceMath::ChemProps::FFI::library_path(), 'checklib', 'CheckLib wins over system' );
}

# Given the native library, when core functions run, then they return numbers.
my $lib = eval { Math::RiceMath::ChemProps::FFI::library_path() };
if ( defined $lib && -f $lib ) {
    ok( Math::RiceMath::ChemProps::is_inchikey('BQJCRHHNABKAKU-KBQPJGBKSA-N'), 'is_inchikey' );
    my $p = Math::RiceMath::ChemProps::antoine_pressure( 10.0, 1500.0, 230.0, 350.0 );
    ok( $p > 0, 'antoine_pressure is positive' );
    my $v = Math::RiceMath::ChemProps::joback_tb(100.0);
    ok( $v > 0, 'joback_tb is positive' );
}
else {
    diag('no native library: live FFI calls skipped');
}

done_testing;

1;
