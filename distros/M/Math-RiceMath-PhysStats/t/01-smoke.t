package main;
use 5.020;
use strict;
use warnings;
require Test2::V0;
Test2::V0->import;
use autodie    qw(open close);
use File::Path qw(make_path);
use File::Spec;
use File::Temp                qw(tempdir);
use Math::RiceMath::PhysStats ();

my $package  = 'Math::RiceMath::PhysStats';
my $releases = 'https://github.com/ricemath/ricemath-phys-stats/releases';

# Given each platform, when names are selected, then native suffixes are used.
for my $case (
    [ MSWin32 => [qw(ricemath_phys_stats_capi.dll libricemath_phys_stats_capi.dll)] ],
    [ darwin  => ['libricemath_phys_stats_capi.dylib'] ],
    [ linux   => ['libricemath_phys_stats_capi.so'] ],
    )
{
    my ( $os, $names ) = @{$case};
    is( [ Math::RiceMath::PhysStats::library_names($os) ], $names, "$os filenames" );
}

sub touch_library {
    my ($path) = @_;
    open my $fh, '>', $path;
    close $fh;
    return $path;
}

# Given a missing explicit path, when resolved, then discovery fails immediately.
{
    local $ENV{RICEMATH_PHYSSTATS_LIB} = 'missing-native-library';
    my $error = dies( sub { Math::RiceMath::PhysStats::FFI::library_path() } );
    isa_ok( $error, ['Math::RiceMath::PhysStats::Error::LibraryNotFound'] );
    like( "$error", qr/RICEMATH_PHYSSTATS_LIB=missing-native-library/xms, 'explicit variable' );
    like( "$error", qr/\Q$releases\E/xms, 'prebuilt archive guidance' );
}

# Given installed candidates, when resolved, then the first existing source wins.
{
    local $ENV{RICEMATH_PHYSSTATS_LIB}  = q{};
    local $ENV{RICEMATH_PHYS_STATS_LIB} = q{};
    my $temp   = tempdir( CLEANUP => 1, TMPDIR => 1 );
    my ($name) = Math::RiceMath::PhysStats::library_names($^O);
    my $share  = File::Spec->catdir( $temp, qw(auto share dist Math-RiceMath-PhysStats) );
    make_path($share);
    my $shared    = touch_library( File::Spec->catfile( $share, $name ) );
    my $alien     = touch_library( File::Spec->catfile( $temp,  'alien-library' ) );
    my $system    = touch_library( File::Spec->catfile( $temp,  $name ) );
    my $providers = mock(
        $package => (
            override => [
                _alien_library => sub { return $alien; },
                _check_library => sub { return $system; },
            ]
        )
    );
    local @INC = ( $temp, @INC );
    is( Math::RiceMath::PhysStats::FFI::library_path(), $alien, 'Alien precedes share' );
    $providers->override( _alien_library => sub { return; } );
    is( Math::RiceMath::PhysStats::FFI::library_path(), $shared, 'share precedes system' );
    local @INC = grep { ref $_ || $_ ne $temp } @INC;
    is( Math::RiceMath::PhysStats::FFI::library_path(), $system, 'optional CheckLib path' );
    $providers->override( _check_library => sub { return; } );
    my $dirs = mock( $package => ( override => [ _system_dirs => sub { return $temp; } ] ) );
    is( Math::RiceMath::PhysStats::FFI::library_path(), $system, 'core system scan' );
    local $ENV{RICEMATH_PHYSSTATS_LIB} = $alien;
    is( Math::RiceMath::PhysStats::FFI::library_path(), $alien, 'explicit path wins' );
}

# Given optional provider modules, when installed, then their paths are checked.
{
    my $temp   = tempdir( CLEANUP => 1, TMPDIR => 1 );
    my $native = touch_library( File::Spec->catfile( $temp, 'native' ) );
    local $INC{'Alien/RiceMath.pm'} = __FILE__;
    local $INC{'FFI/CheckLib.pm'}   = __FILE__;
    my $alien = mock( 'Alien::RiceMath' =>
            ( add => [ dynamic_libs => sub { return 'absent-provider-file', $native; }, ] ) );
    my $check = mock( 'FFI::CheckLib' => ( add => [ find_lib => sub { return $native; } ] ) );
    is( $package->can('_alien_library')->(), $native, 'Alien existing dynamic library' );
    is( $package->can('_check_library')->(), $native, 'CheckLib existing library' );
    $check->override( find_lib => sub { return 'absent-provider-file'; } );
    is( $package->can('_check_library')->(), undef, 'missing provider path is ignored' );
}

# Given search path variables, when scanned, then order and separators are stable.
{
    local $ENV{LD_LIBRARY_PATH}   = '/first:/second';
    local $ENV{DYLD_LIBRARY_PATH} = '/third';
    local $ENV{PATH}              = 'C:\first;D:\second';
    is( [ $package->can('_system_dirs')->('linux') ],
        [qw(/first /second /third /usr/local/lib /usr/lib /opt/homebrew/lib)],
        'Unix search paths'
    );
    is( [ $package->can('_system_dirs')->('MSWin32') ],
        [ 'C:\first', 'D:\second', qw(/usr/local/lib /usr/lib /opt/homebrew/lib) ],
        'Windows search paths'
    );
    my $none = mock( $package => ( override => [ _first_library => sub { return; } ] ) );
    local $ENV{RICEMATH_PHYSSTATS_LIB}  = q{};
    local $ENV{RICEMATH_PHYS_STATS_LIB} = q{};
    my $error = dies( sub { Math::RiceMath::PhysStats::FFI::library_path() } );
    isa_ok( $error, ['Math::RiceMath::PhysStats::Error::LibraryNotFound'] );
    like( "$error", qr/\Q$releases\E/xms, 'default failure gives download URL' );
    my ($name) = Math::RiceMath::PhysStats::library_names($^O);
    like( "$error", qr/\Q$name\E/xms, 'default failure gives platform filename' );
}

# Given a native installation, when public functions run, then basic identities hold.
my $path  = eval { Math::RiceMath::PhysStats::FFI::library_path() };
my $error = $@;
SKIP: {
    if ( !$path ) {
        diag("native library unavailable: $error");
        skip( 'native library is not installed', 3 );
    }
    is( Math::RiceMath::PhysStats::normal_sf(0),        0.5, 'normal upper tail at zero' );
    is( Math::RiceMath::PhysStats::normal_cdf(0),       0.5, 'normal CDF at zero' );
    is( Math::RiceMath::PhysStats::poisson_pmf( 0, 0 ), 1,   'zero mean has zero events' );
}
done_testing();
1;
