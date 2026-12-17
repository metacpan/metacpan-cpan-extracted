package main;
use 5.020;
use strict;
use warnings;
use autodie;
use File::Spec;
use File::Temp qw(tempdir);
use version    ();
use Test2::V0;
use Math::RiceMath::Qmc qw(van_der_corput lattice_point);

ok( version::is_strict($Math::RiceMath::Qmc::VERSION),
    'Given the module, when its version is checked, then it is a strict CPAN version' );
is( $Math::RiceMath::Qmc::VERSION, 'v0.1.2',
    'Given the module, when read, then the version is v0.1.2' );

my $ffi = 'Math::RiceMath::Qmc::FFI';
is( [ $ffi->can('library_names')->('MSWin32') ],
    [ 'ricemath_qmc_capi.dll', 'libricemath_qmc_capi.dll' ],
    'Given MSWin32, when names are listed, then both dll names appear'
);
is( [ $ffi->can('library_names')->('darwin') ],
    ['libricemath_qmc_capi.dylib'],
    'Given darwin, when names are listed, then the dylib name appears'
);
is( [ $ffi->can('library_names')->('linux') ],
    ['libricemath_qmc_capi.so'],
    'Given linux, when names are listed, then the so name appears'
);

{
    my $dir  = tempdir( CLEANUP => 1 );
    my $file = File::Spec->catfile( $dir, 'present.so' );
    open my $handle, '>', $file;
    close $handle;
    local $ENV{RICEMATH_QMC_LIB} = $file;
    is( $ffi->can('find_library')->(),
        $file, 'Given RICEMATH_QMC_LIB names a file, when searched, then that file wins' );
}
{
    local $ENV{RICEMATH_QMC_LIB} = '/missing/ricemath-qmc-library';
    my $error = dies { $ffi->can('find_library')->() };
    isa_ok( $error, ['Math::RiceMath::Qmc::Error::LibraryNotFound'] );
    like( $error->{message}, qr/RICEMATH_QMC_LIB/xms, 'The message names RICEMATH_QMC_LIB' );
    like(
        $error->{message},
        qr{https://github[.]com/ricemath/ricemath-qmc/releases}xms,
        'Given a missing override, when searched, then the error gives the release URL'
    );
    like( $error->{message}, qr/libricemath_qmc_capi/xms,
        'Given a missing override, when searched, then the error names the platform library' );
}
{
    local $ENV{RICEMATH_QMC_LIB} = undef;
    delete $ENV{RICEMATH_QMC_LIB};
    local $ENV{LD_LIBRARY_PATH}   = q{};
    local $ENV{DYLD_LIBRARY_PATH} = q{};
    my $path = eval { $ffi->can('find_library')->() };
    if ( !defined $path ) {
        like(
            $@->{message},
            qr{ https://github[.]com/ricemath/ricemath-qmc/releases }xms,
            'Given no library, when searched, then the message gives the release URL'
        );
    }
}

{
    local $ENV{LD_LIBRARY_PATH}   = q{};
    local $ENV{DYLD_LIBRARY_PATH} = q{};
    local $ENV{PATH}              = 'C:\native;D:\libraries';
    is( [ $ffi->can('search_dirs')->('MSWin32') ],
        [ 'C:\native', 'D:\libraries', '/usr/local/lib', '/usr/lib', '/opt/homebrew/lib' ],
        'Given Windows drive paths, when searched, then drive letters remain intact'
    );
}

my $have = eval { $ffi->can('find_library')->(); 1 };
if ($have) {
    is( van_der_corput(3), 0.75, 'Given index 3, when van_der_corput runs, then it is 0.75' );
    my $point = [ 0, 0 ];
    lattice_point( 1, 8, [ 1, 3 ], $point );
    is( $point, [ 0.125, 0.375 ], 'Given a lattice, when point 1 is made, then it matches' );
}
else {
    diag('No native library found: live FFI calls skipped');
}
done_testing();
1;
