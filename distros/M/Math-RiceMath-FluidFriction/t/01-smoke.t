package main;

use strict;
use warnings;
use Test2::V0;
use version 0.9913;
use Math::RiceMath::FluidFriction;
use Math::RiceMath::FluidFriction::FFI;

my $FFI     = 'Math::RiceMath::FluidFriction::FFI';
my $RELEASE = 'https://github.com/ricemath/ricemath-fluid-friction/releases';

# Given a platform name, then the library file names follow the platform.
is( [ $FFI->can('library_names')->('MSWin32') ],
    [qw(ricemath_fluid_friction_capi.dll libricemath_fluid_friction_capi.dll)],
    'MSWin32 file names'
);
is( [ $FFI->can('library_names')->('darwin') ],
    ['libricemath_fluid_friction_capi.dylib'],
    'darwin file name'
);
is( [ $FFI->can('library_names')->('linux') ],
    ['libricemath_fluid_friction_capi.so'],
    'linux file name'
);
ok( version::is_strict($Math::RiceMath::FluidFriction::VERSION), 'VERSION is strict' );

# Given the variable names a missing file, then the loader throws at once.
{
    local $ENV{RICEMATH_FLUID_FRICTION_LIB} = '/nonexistent/ricemath/lib.so';
    my $error = dies { $FFI->can('library_path')->() };
    isa_ok( $error, ['Math::RiceMath::FluidFriction::Error::LibraryNotFound'], 'error class' );
    like( "$error", qr{RICEMATH_FLUID_FRICTION_LIB}xms, 'message names the variable' );
    like( "$error", qr{\Q$RELEASE\E}xms,                'missing override names the releases' );
}

# Given no file at all, then the message names the variable, the file and the release page.
{
    local $ENV{RICEMATH_FLUID_FRICTION_LIB} = undef;
    delete $ENV{RICEMATH_FLUID_FRICTION_LIB};
    local $ENV{LD_LIBRARY_PATH} = q{};
    my $path = eval { $FFI->can('library_path')->( os => 'MSWin32' ) };
    if ( !defined $path ) {
        my $error = $@;
        like( "$error", qr{RICEMATH_FLUID_FRICTION_LIB}xms,        'not found names the variable' );
        like( "$error", qr{ricemath_fluid_friction_capi[.]dll}xms, 'not found names the file' );
        like( "$error", qr{\Q$RELEASE\E}xms,                       'not found names the releases' );
    }
    else {
        ok( -f $path, 'a library was found' );
    }
}

# Given a found library, then the public functions work.
my $found = eval { $FFI->can('library_path')->() };
SKIP: {
    skip( 'no native library installed; set RICEMATH_FLUID_FRICTION_LIB for live calls', 3 )
        if !defined $found;
    my $f = Math::RiceMath::FluidFriction::colebrook( 1e5, 1e-4 );
    ok( $f > 0.01 && $f < 0.05, 'colebrook returns a plausible friction factor' );
    my $g = Math::RiceMath::FluidFriction::haaland_f32( 1e5, 1e-4 );
    ok( $g > 0.01 && $g < 0.05, 'haaland_f32 returns a plausible friction factor' );
    is( Math::RiceMath::FluidFriction::laminar(1000),
        float( 0.064, tolerance => 1e-12 ), 'laminar' );
}

done_testing;

1;
