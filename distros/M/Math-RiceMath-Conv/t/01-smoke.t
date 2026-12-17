#!/usr/bin/env perl

use 5.020;
use strict;
use warnings;
use Test2::V0;
use FindBin qw($RealBin);
use lib "$RealBin/../lib";
use Math::RiceMath::Conv      qw(output_len convolve);
use Math::RiceMath::Conv::FFI ();

subtest 'Given the OS name, when file names are listed, then they fit the platform' => sub {
    is [ Math::RiceMath::Conv::FFI::library_names('MSWin32') ],
        [qw(ricemath_conv_capi.dll libricemath_conv_capi.dll)], 'Windows .dll names';
    is [ Math::RiceMath::Conv::FFI::library_names('darwin') ], ['libricemath_conv_capi.dylib'],
        'macOS .dylib name';
    is [ Math::RiceMath::Conv::FFI::library_names('linux') ], ['libricemath_conv_capi.so'],
        'Linux .so name';
};

subtest 'Given a missing RICEMATH_CONV_LIB, when the path is resolved, then it throws' => sub {
    local $ENV{RICEMATH_CONV_LIB} = "$RealBin/does-not-exist.so";
    my $error = dies { Math::RiceMath::Conv::FFI::library_path() };
    isa_ok $error, ['Math::RiceMath::Conv::Error::LibraryNotFound'], 'LibraryNotFound';
    like "$error", qr/RICEMATH_CONV_LIB/x, 'message names the variable';
    like "$error", qr{https://github\.com/ricemath/ricemath-conv/releases}x,
        'message names releases';
};

subtest 'Given the version, when checked, then it is strict' => sub {
    require version;
    ok version::is_strict($Math::RiceMath::Conv::VERSION), 'strict version';
};

my $found = eval { Math::RiceMath::Conv::FFI::library_path() };
if ( !defined $found || !eval { require FFI::Platypus; 1 } ) {
    diag 'No native library or FFI::Platypus found; skipping live FFI calls.';
}
else {
    subtest 'Given the library, when called, then results are right' => sub {
        is output_len( 3, 3, 0 ), 5, 'full length is 5';
        my @out   = ( 0, 0, 0, 0, 0 );
        my $count = convolve( [ 1, 2, 3 ], [ 0, 1, 0.5 ], 0, \@out );
        is $count, 5,                     'five values written';
        is \@out,  [ 0, 1, 2.5, 4, 1.5 ], 'convolution values';
    };
}

done_testing;
