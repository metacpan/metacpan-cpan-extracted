package main;

use strict;
use warnings;
use Test2::V0;
use Math::RiceMath::Mie      qw(terms q_ext size_parameter);
use Math::RiceMath::Mie::FFI ();

my $url = 'https://github.com/ricemath/ricemath-mie/releases';

my %names = (
    MSWin32 => [ 'ricemath_mie_capi.dll', 'libricemath_mie_capi.dll' ],
    darwin  => ['libricemath_mie_capi.dylib'],
    linux   => ['libricemath_mie_capi.so'],
);
for my $os ( sort keys %names ) {
    is( [ Math::RiceMath::Mie::FFI::library_names($os) ], $names{$os}, "File names for $os" );
}

{
    local $ENV{RICEMATH_MIE_LIB} = '/nonexistent/libricemath_mie_capi.so';
    my $err = dies { Math::RiceMath::Mie::FFI::library_path() };
    isa_ok(
        $err,
        ['Math::RiceMath::Mie::Error::LibraryNotFound'],
        'A missing RICEMATH_MIE_LIB throws'
    );
    like( "$err", qr/RICEMATH_MIE_LIB/xms, 'The message names RICEMATH_MIE_LIB' );
    like( "$err", qr/\Q$url\E/xms,         'The message names the release URL' );
}

my $lib = eval { require FFI::Platypus; Math::RiceMath::Mie::FFI::library_path() };
if ( !defined $lib ) {
    diag 'No native library found: skip the live calls';
}
else {
    my $x = size_parameter( 0.5, 0.55, 1.0 );
    ok( $x > 5 && $x < 6, 'size_parameter returns a plausible value' );
    ok( terms($x) > 0,    'terms is positive' );
    my $q = q_ext( $x, [ 1.33, 0 ] );
    ok( $q > 0 && $q < 5, 'q_ext is in range' );
}

done_testing();

1;
