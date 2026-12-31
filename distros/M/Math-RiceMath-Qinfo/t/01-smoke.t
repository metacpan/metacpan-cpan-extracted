#!/usr/bin/env perl
use strict;
use warnings;
use Test2::V0;
use version               ();
use Math::RiceMath::Qinfo ();
use Math::RiceMath::Qinfo::FFI;

# Given the platform names, when the file names are asked, then each platform has its own.
is( [ Math::RiceMath::Qinfo::FFI::library_filenames('MSWin32') ],
    [qw(ricemath_qinfo_capi.dll libricemath_qinfo_capi.dll)],
    'Windows names'
);
is( [ Math::RiceMath::Qinfo::FFI::library_filenames('darwin') ],
    ['libricemath_qinfo_capi.dylib'],
    'macOS name'
);
is( [ Math::RiceMath::Qinfo::FFI::library_filenames('linux') ],
    ['libricemath_qinfo_capi.so'],
    'Linux name'
);
ok( version::is_strict($Math::RiceMath::Qinfo::VERSION), 'VERSION is strict' );

# Given RICEMATH_QINFO_LIB names a missing file, when the path is asked, then it throws at once.
{
    local $ENV{RICEMATH_QINFO_LIB} = '/nonexistent/libricemath_qinfo_capi.so';
    my $error = dies { Math::RiceMath::Qinfo::FFI::library_path() };
    isa_ok( $error, ['Math::RiceMath::Qinfo::Error::LibraryNotFound'], 'error class' );
    like( "$error", qr/RICEMATH_QINFO_LIB/msx, 'message names the variable' );
}

# Given no variable and no library, when the path is asked, then the message names the release URL.
{
    local $ENV{RICEMATH_QINFO_LIB} = undef;
    delete $ENV{RICEMATH_QINFO_LIB};
    my $path = eval { Math::RiceMath::Qinfo::FFI::library_path() };
    if ( !defined $path ) {
        like(
            "$@",
            qr{https://github[.]com/ricemath/ricemath-qinfo/releases}msx,
            'message names URL'
        );
    }
}

# Given the library, when core functions run, then they give the known values.
my $have = eval { Math::RiceMath::Qinfo::FFI::library_path(); 1 };
if ( !$have || !eval { require FFI::Platypus; 1 } ) {
    diag('no native library or FFI::Platypus: live calls skipped');
}
else {
    my $rho = [ (0) x 8 ];
    Math::RiceMath::Qinfo::density_from_ket( 2, [ 1, 0, 0, 0 ], $rho );
    is( Math::RiceMath::Qinfo::purity( 2, $rho ), float(1), 'pure state purity is 1' );
    my $mixed = [ (0) x 8 ];
    Math::RiceMath::Qinfo::depolarize( 2, 1, $rho, $mixed );
    is( Math::RiceMath::Qinfo::purity( 2, $mixed ), float(0.5), 'depolarized purity is 0.5' );
}

done_testing;

1;
