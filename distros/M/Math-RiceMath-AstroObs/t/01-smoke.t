package main;
use strict;
use warnings;
use Test2::V0;
use File::Spec               ();
use File::Temp               qw(tempdir);
use File::Path               qw(make_path);
use Symbol                   qw(qualify_to_ref);
use Carp                     qw(croak);
use version                  ();
use Math::RiceMath::AstroObs qw(airmass_plane_parallel distance_modulus flux_ratio_from_magnitude);

ok( version::is_strict($Math::RiceMath::AstroObs::VERSION), 'strict CPAN version' );
is( $Math::RiceMath::AstroObs::VERSION, 'v0.1.2', 'release version' );
for my $case (
    [ linux   => ['libricemath_astro_obs_capi.so'] ],
    [ darwin  => ['libricemath_astro_obs_capi.dylib'] ],
    [ MSWin32 => [qw(ricemath_astro_obs_capi.dll libricemath_astro_obs_capi.dll)] ],
    )
{
    my ( $platform, $names ) = @{$case};
    is( [ Math::RiceMath::AstroObs::library_names($platform) ], $names, "$platform filenames" );
}
{
    local $ENV{RICEMATH_ASTRO_OBS_LIB} = '/nonexistent/astroobs-library';
    my $error = dies { Math::RiceMath::AstroObs::library_path() };
    isa_ok( $error, ['Math::RiceMath::AstroObs::Error::LibraryNotFound'] );
    like( "$error", qr/RICEMATH_ASTRO_OBS_LIB/xms, 'missing override is named' );
    my ($expected_name) = Math::RiceMath::AstroObs::library_names($^O);
    like( "$error", qr/\Q$expected_name\E/xms, 'missing library names platform filename' );
    like(
        "$error",
        qr{https://github.com/ricemath/ricemath-astro-obs/releases}xms,
        'error gives prebuilt archive URL'
    );
}
my $directory  = tempdir( CLEANUP => 1, TMPDIR => 1 );
my ($filename) = Math::RiceMath::AstroObs::library_names($^O);
my $file       = File::Spec->catfile( $directory, $filename );
open my $handle, '>', $file or croak "Cannot create library probe: $!";
close $handle or croak "Cannot close library probe: $!";
{
    local $ENV{RICEMATH_ASTRO_OBS_LIB} = $file;
    is( Math::RiceMath::AstroObs::library_path(), $file, 'existing override wins' );
}

# Given all discovery routes, when candidates exist, then the earliest route wins.
sub discovery_order {
    my ( $probe_directory, $probe_file, $probe_filename ) = @_;
    local $ENV{RICEMATH_ASTRO_OBS_LIB} = q{};
    local *{ qualify_to_ref( 'dynamic_libs', 'Alien::RiceMath' ) } = sub { return $probe_file };
    local *{ qualify_to_ref( 'find_lib', 'FFI::CheckLib' ) }       = sub { return $probe_file };
    local $INC{'Alien/RiceMath.pm'} = __FILE__;
    local $INC{'FFI/CheckLib.pm'}   = __FILE__;
    local @INC                      = ( $probe_directory, @INC );
    my $share
        = File::Spec->catdir( $probe_directory, 'auto', 'share', 'dist', 'Math-RiceMath-AstroObs' );
    make_path($share);
    my $shared = File::Spec->catfile( $share, $probe_filename );
    open my $probe, '>', $shared or croak "Cannot create share probe: $!";
    close $probe or croak "Cannot close share probe: $!";
    is( Math::RiceMath::AstroObs::library_path(), $probe_file, 'Alien precedes share directory' );
    {
        local *{ qualify_to_ref( 'dynamic_libs', 'Alien::RiceMath' ) } = sub {return};
        is( Math::RiceMath::AstroObs::library_path(), $shared, 'share precedes CheckLib' );
        local @INC = ();
        is( Math::RiceMath::AstroObs::library_path(),
            $probe_file, 'CheckLib precedes system paths' );
        local *{ qualify_to_ref( 'find_lib', 'FFI::CheckLib' ) } = sub {return};
        local $ENV{LD_LIBRARY_PATH}   = $probe_directory;
        local $ENV{DYLD_LIBRARY_PATH} = $probe_directory;
        local $ENV{PATH}              = $probe_directory;
        is( Math::RiceMath::AstroObs::library_path(),
            $probe_file, 'core environment scan finds library' );

    }
    return;
}
discovery_order( $directory, $file, $filename );

my $error = dies { Math::RiceMath::AstroObs::library_path() };
SKIP: {
    if ($error) {
        croak $error if ref $error ne 'Math::RiceMath::AstroObs::Error::LibraryNotFound';
        croak $error if $ENV{RICEMATH_ASTRO_OBS_LIB};
        diag "$error";
        skip 'native library is not installed', 3;
    }
    is( airmass_plane_parallel(0),    1, 'zenith airmass' );
    is( distance_modulus(10),         0, 'ten parsec distance modulus' );
    is( flux_ratio_from_magnitude(0), 1, 'equal magnitude flux ratio' );
}
done_testing;
1;
