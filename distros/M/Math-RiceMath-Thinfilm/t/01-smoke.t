package main;

use strict;
use warnings;

use Carp       qw(croak);
use English    qw( -no_match_vars );
use File::Path qw(make_path);
use File::Spec ();
use File::Temp qw(tempdir);
use FindBin    qw($Bin);
use lib "$Bin/../lib";
use version ();

require Test2::V0;
Test2::V0->import;
require Math::RiceMath::Thinfilm;

# Given the release, when parsed, then all module versions are strict dotted versions.
for my $module (qw(Thinfilm Thinfilm::FFI Thinfilm::Error)) {
    my $value = "Math::RiceMath::$module"->VERSION;
    ok( version::is_strict($value), 'strict CPAN version' );
    is( $value, 'v0.1.2', 'release version' );
}
for my $case (
    [ linux   => ['libricemath_thinfilm_capi.so'] ],
    [ darwin  => ['libricemath_thinfilm_capi.dylib'] ],
    [ MSWin32 => [qw(ricemath_thinfilm_capi.dll libricemath_thinfilm_capi.dll)] ]
    )
{
    is( [ Math::RiceMath::Thinfilm::platform_libraries( $case->[0] ) ], $case->[1], $case->[0] );
}
{
    local $INC{'Alien/RiceMath.pm'}      = __FILE__;
    local $INC{'FFI/CheckLib.pm'}        = __FILE__;
    local *Alien::RiceMath::dynamic_libs = sub { return qw(first second) };
    local *FFI::CheckLib::find_lib       = sub {
        is( [@_], [ lib => 'ricemath_thinfilm_capi' ], 'CheckLib library name' );
        return 'checked';
    };
    is( [ Math::RiceMath::Thinfilm::alien_libraries() ],
        [qw(first second)], 'Alien dynamic libraries' );
    is( [ Math::RiceMath::Thinfilm::check_libraries() ], ['checked'], 'CheckLib result' );
    {
        local *Alien::RiceMath::dynamic_libs = sub { croak 'Alien is unavailable' };
        local *FFI::CheckLib::find_lib       = sub { croak 'CheckLib is unavailable' };
        is( [ Math::RiceMath::Thinfilm::alien_libraries() ], [], 'Alien failure is optional' );
        is( [ Math::RiceMath::Thinfilm::check_libraries() ], [], 'CheckLib failure is optional' );
    }
}
{
    local $ENV{LD_LIBRARY_PATH}   = '/first::/second';
    local $ENV{DYLD_LIBRARY_PATH} = '/third';
    local $ENV{PATH}              = 'C:/first;;C:/second';
    my @standard = qw(/usr/local/lib /usr/lib /opt/homebrew/lib);
    is( [ Math::RiceMath::Thinfilm::library_directories('linux') ],
        [ qw(/first /second /third), @standard ],
        'Unix path order and empty entries'
    );
    is( [ Math::RiceMath::Thinfilm::library_directories('MSWin32') ],
        [ 'C:/first', 'C:/second', @standard ],
        'Windows path separator'
    );
}

sub touch_library {
    my ( $directory, $name ) = @_;
    make_path($directory);
    my $path = File::Spec->catfile( $directory, $name );
    open my $handle, '>', $path or croak "Cannot create $path: $OS_ERROR";
    close $handle or croak "Cannot close $path: $OS_ERROR";
    return $path;
}
{
    my $temp   = tempdir( CLEANUP => 1 );
    my ($name) = Math::RiceMath::Thinfilm::platform_libraries($OSNAME);
    my @paths  = map { touch_library( "$temp/$_", $name ) } qw(env alien share check system repo);
    local $ENV{RICEMATH_THINFILM_LIB} = $paths[0];
    local @INC = ( "$temp/share", @INC );
    my $share = touch_library( "$temp/share/auto/share/dist/Math-RiceMath-Thinfilm", $name );
    local *Math::RiceMath::Thinfilm::alien_libraries      = sub { return $paths[1] };
    local *Math::RiceMath::Thinfilm::check_libraries      = sub { return $paths[3] };
    local *Math::RiceMath::Thinfilm::library_directories  = sub { return "$temp/system" };
    local *Math::RiceMath::Thinfilm::repository_directory = sub { return "$temp/repo" };
    is( Math::RiceMath::Thinfilm::FFI->library_path, $paths[0], 'environment wins' );
    local $ENV{RICEMATH_THINFILM_LIB} = q{};
    is( Math::RiceMath::Thinfilm::FFI->library_path, $paths[1], 'Alien precedes share' );
    {
        local *Math::RiceMath::Thinfilm::alien_libraries = sub { return "$temp/missing" };
        is( Math::RiceMath::Thinfilm::FFI->library_path, $share, 'share precedes CheckLib' );
        local @INC = ();
        is( Math::RiceMath::Thinfilm::FFI->library_path, $paths[3], 'CheckLib precedes scan' );
        local *Math::RiceMath::Thinfilm::check_libraries = sub {return};
        is( Math::RiceMath::Thinfilm::FFI->library_path, $paths[4], 'system scan precedes repo' );
        local *Math::RiceMath::Thinfilm::library_directories = sub {return};
        is( Math::RiceMath::Thinfilm::FFI->library_path, $paths[5], 'repository fallback' );
        local *Math::RiceMath::Thinfilm::repository_directory = sub { return "$temp/missing" };
        my $error = eval { Math::RiceMath::Thinfilm::FFI->library_path; 1 } ? undef : $EVAL_ERROR;
        isa_ok( $error, ['Math::RiceMath::Thinfilm::Error::LibraryNotFound'] );
        like( "$error", qr/\Q$name\E/xms, 'failure names platform library' );
    }
    local $ENV{RICEMATH_THINFILM_LIB} = "$temp/missing";
    my $error = eval { Math::RiceMath::Thinfilm::FFI->library_path; 1 } ? undef : $EVAL_ERROR;
    isa_ok( $error, ['Math::RiceMath::Thinfilm::Error::LibraryNotFound'] );
    like( "$error", qr/RICEMATH_THINFILM_LIB/xms, 'invalid override fails immediately' );
    like(
        "$error",
        qr{https://github[.]com/ricemath/ricemath-thinfilm/releases}xms,
        'failure gives prebuilt archive location'
    );
}

subtest(
    'native public calls' => sub {
        my $path = eval { Math::RiceMath::Thinfilm::FFI->library_path };
        if ( !$path ) {
            diag("No native library installed: $EVAL_ERROR");
            skip_all('native library is not installed');
        }
        my $angle = Math::RiceMath::Thinfilm::brewster_angle( 1, 1 );
        ok( abs( $angle - atan2( 1, 1 ) ) < 1e-14, 'Brewster angle for equal indices' );
        is( Math::RiceMath::Thinfilm::quarter_wave_thickness( 2, 800, 0 ),
            100, 'quarter-wave thickness' );
        is( Math::RiceMath::Thinfilm::interface_reflectance( 's', 1, 1, 0 ),
            0, 'equal indices have zero reflectance' );
    }
);

done_testing();

1;
