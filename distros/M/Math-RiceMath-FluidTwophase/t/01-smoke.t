package main;
use strict;
use warnings;
use Carp       qw(croak);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use Test2::V0;
use Math::RiceMath::FluidTwophase::FFI;

my $releases = 'https://github.com/ricemath/ricemath-fluid-twophase/releases';

# Given a platform, when filenames are selected, then its native suffix is used.
for my $case (
    [ MSWin32 => qw(ricemath_fluid_twophase_capi.dll libricemath_fluid_twophase_capi.dll) ],
    [ darwin  => 'libricemath_fluid_twophase_capi.dylib' ],
    [ linux   => 'libricemath_fluid_twophase_capi.so' ],
    )
{
    my ( $platform, @names ) = @{$case};
    is( [ Math::RiceMath::FluidTwophase::FFI::library_names($platform) ], \@names, $platform );
}

# Given an explicit missing override, when resolved, then no fallback masks the error.
{
    local $ENV{RICEMATH_FLUIDTWOPHASE_LIB} = 'missing-smoke-library';
    my $error = dies { Math::RiceMath::FluidTwophase::FFI::load() };
    isa_ok( $error, ['Math::RiceMath::FluidTwophase::Error::LibraryNotFound'] );
    like( "$error", qr/RICEMATH_FLUIDTWOPHASE_LIB=missing-smoke-library/x, 'override is named' );
    like( "$error", qr/\Q$releases\E/x, 'prebuilt archive location is named' );
}

# Given competing installed locations, when resolved, then the documented order wins.
{
    my $temp = tempdir( CLEANUP => 1 );
    local $ENV{RICEMATH_FLUIDTWOPHASE_LIB}  = q{};
    local $ENV{RICEMATH_FLUID_TWOPHASE_LIB} = q{};
    local $ENV{DYLD_LIBRARY_PATH}           = q{};
    local @INC                              = ($temp);
    my ( $alien, $checklib );
    local $INC{'Alien/RiceMath.pm'}      = __FILE__;
    local $INC{'FFI/CheckLib.pm'}        = __FILE__;
    local *Alien::RiceMath::dynamic_libs = sub { return ( 'missing-alien-library', $alien ) };
    local *FFI::CheckLib::find_lib       = sub { return $checklib };

    for my $platform (qw(linux darwin MSWin32)) {
        my ($name) = Math::RiceMath::FluidTwophase::FFI::library_names($platform);
        my @directories = (
            "$temp/alien",    "$temp/auto/share/dist/Math-RiceMath-FluidTwophase",
            "$temp/checklib", "$temp/system",
            "$temp/target/release"
        );
        for my $directory (@directories) {
            make_path($directory);
            open my $file, '>', "$directory/$name" or croak "cannot create library: $!";
            close $file or croak "cannot close library: $!";
        }
        local $ENV{LD_LIBRARY_PATH} = "$temp/system";
        local $ENV{PATH}            = "$temp/system";
        my @paths = map { File::Spec->catfile( $_, $name ) } @directories;
        ( $alien, $checklib ) = @paths[ 0, 2 ];
        local $ENV{RICEMATH_FLUIDTWOPHASE_LIB} = $paths[4];
        is( Math::RiceMath::FluidTwophase::FFI::find_library( $platform, $temp ),
            $paths[4], "$platform explicit override first" );
        local $ENV{RICEMATH_FLUIDTWOPHASE_LIB} = q{};

        for my $index ( 0 .. 4 ) {
            is( Math::RiceMath::FluidTwophase::FFI::find_library( $platform, $temp ),
                $paths[$index], "$platform discovery stage $index" );
            unlink $paths[$index] or croak "cannot remove temporary library: $!";
            $alien    = undef if $index == 0;
            $checklib = undef if $index == 2;
        }
        my $error = dies { Math::RiceMath::FluidTwophase::FFI::find_library( $platform, $temp ) };
        like( "$error", qr/\Q$name\E/x, "$platform absent library names its filename" );
        like( "$error", qr/RICEMATH_FLUIDTWOPHASE_LIB/x, 'absent library names override' );
    }
    local *Alien::RiceMath::dynamic_libs = sub { croak 'provider unavailable' };
    local *FFI::CheckLib::find_lib       = sub { return 'missing-checklib-library' };
    is( Math::RiceMath::FluidTwophase::FFI::alien_library(), undef, 'broken Alien falls through' );
    is( Math::RiceMath::FluidTwophase::FFI::checklib_library(),
        undef, 'missing CheckLib falls through' );
}

# Given a bare CPAN host, when the native library is absent, then only live calls skip.
my $missing = dies { Math::RiceMath::FluidTwophase::FFI::find_library() };
SKIP: {
    if ($missing) {
        isa_ok( $missing, ['Math::RiceMath::FluidTwophase::Error::LibraryNotFound'] );
        diag "$missing";
        skip 'native library is not installed', 3;
    }
    require Math::RiceMath::FluidTwophase;
    my $phases = { rho_liquid => 1000, rho_gas => 1, mu_liquid => 0.001, mu_gas => 0.00001 };
    is( Math::RiceMath::FluidTwophase::homogeneous_density( 0, $phases ),
        $phases->{rho_liquid}, 'liquid endpoint density' );
    is( Math::RiceMath::FluidTwophase::homogeneous_void_fraction( 1, $phases ),
        1, 'gas endpoint void fraction' );
    is( Math::RiceMath::FluidTwophase::equilibrium_quality( 10, 10, 20 ),
        0, 'liquid endpoint quality' );
}
done_testing;
1;
