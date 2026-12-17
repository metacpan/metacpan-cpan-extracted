package main;

use 5.020;
use strict;
use warnings;
use Test2::V0;
use Carp       qw(croak);
use File::Path qw(make_path);
use File::Spec;
use File::Temp            qw(tempdir);
use Math::RiceMath::Solar ();
use Math::RiceMath::Solar::FFI;

my $releases = 'https://github.com/ricemath/ricemath-solar/releases';

# Given each platform, when names are asked, then the filename matches the platform.
for my $case (
    [ MSWin32 => [qw(ricemath_solar_capi.dll libricemath_solar_capi.dll)] ],
    [ darwin  => ['libricemath_solar_capi.dylib'] ],
    [ linux   => ['libricemath_solar_capi.so'] ],
    )
{
    is( [ Math::RiceMath::Solar::FFI::library_names( $case->[0] ) ], $case->[1], $case->[0] );
}

# Given a missing RICEMATH_SOLAR_LIB path, when discovery runs, then it throws LibraryNotFound.
{
    local $ENV{RICEMATH_SOLAR_LIB} = '/nonexistent/path/libricemath_solar_capi.so';
    my $error = dies { Math::RiceMath::Solar::FFI::find_library() };
    isa_ok( $error, ['Math::RiceMath::Solar::Error::LibraryNotFound'], 'error class' );
    like( "$error", qr/RICEMATH_SOLAR_LIB/xms, 'message names the variable' );
    like( "$error", qr/\Q$releases\E/xms,      'message names the releases URL' );
}

# Given multiple installed locations, when discovery runs, then the first existing file wins.
{
    my $temporary = tempdir( CLEANUP => 1 );
    my $name      = 'libricemath_solar_capi.so';
    my $share = File::Spec->catdir( $temporary, 'auto', 'share', 'dist', 'Math-RiceMath-Solar' );
    make_path($share);
    my @paths = map { File::Spec->catfile( $_, $name ) } ( $temporary, $share );
    for my $path (@paths) {
        open my $file, '>', $path or croak "Cannot create $path: $!";
        close $file or croak "Cannot close $path: $!";
    }
    local $ENV{RICEMATH_SOLAR_LIB} = $paths[0];
    {
        local *Math::RiceMath::Solar::FFI::alien_library = sub { return $paths[1] };
        is( Math::RiceMath::Solar::FFI::find_library(), $paths[0], 'override precedes Alien' );
        local $ENV{RICEMATH_SOLAR_LIB} = q{};
        is( Math::RiceMath::Solar::FFI::find_library(), $paths[1], 'empty override permits Alien' );
        {
            local *Math::RiceMath::Solar::FFI::alien_library    = sub {return};
            local *Math::RiceMath::Solar::FFI::checklib_library = sub { return $paths[0] };
            local @INC                                          = ($temporary);
            is( Math::RiceMath::Solar::FFI::find_library(), $paths[1], 'share precedes CheckLib' );
            local @INC = ();
            is( Math::RiceMath::Solar::FFI::find_library(),
                $paths[0], 'CheckLib precedes directory scan' );
            local *Math::RiceMath::Solar::FFI::checklib_library = sub {return};
            local $ENV{LD_LIBRARY_PATH}                         = $temporary;
            local $ENV{DYLD_LIBRARY_PATH}                       = q{};
            is( Math::RiceMath::Solar::FFI::find_library('linux'),
                $paths[0], 'environment directory scan' );
            is( Math::RiceMath::Solar::FFI::first_file( [ $share, $temporary ], [$name] ),
                $paths[1], 'directory order is deterministic' );
            local *Math::RiceMath::Solar::FFI::first_file = sub {return};
            my $error = dies { Math::RiceMath::Solar::FFI::find_library('MSWin32') };
            isa_ok( $error, ['Math::RiceMath::Solar::Error::LibraryNotFound'] );
            like( "$error", qr/ricemath_solar_capi[.]dll/xms, 'failure names platform file' );
            like( "$error", qr/\Q$releases\E/xms,             'failure names releases' );
            like( "$error", qr/RICEMATH_SOLAR_LIB/xms,        'failure names override' );
        }
    }

    # Given optional helpers, when their first result is missing, then later existing files work.
    {
        local $INC{'Alien/RiceMath.pm'} = __FILE__;
        local *Alien::RiceMath::dynamic_libs
            = sub { return ( '/missing/native/library', $paths[0] ) };
        ok( defined &Alien::RiceMath::dynamic_libs, 'optional Alien helper installed for test' );
        is( Math::RiceMath::Solar::FFI::alien_library(),
            $paths[0], 'Alien finds first existing result' );
    }
    {
        local $INC{'FFI/CheckLib.pm'} = __FILE__;
        local *FFI::CheckLib::find_lib = sub { return $paths[0] };
        is( Math::RiceMath::Solar::FFI::checklib_library(), $paths[0], 'optional CheckLib result' );
    }
}
{
    local $ENV{PATH} = 'C:\native;D:\native';
    is( [ Math::RiceMath::Solar::FFI::search_directories('MSWin32') ],
        [ 'C:\native', 'D:\native' ],
        'Windows PATH uses semicolons'
    );
    local $ENV{LD_LIBRARY_PATH}   = '/first:/second';
    local $ENV{DYLD_LIBRARY_PATH} = '/third';
    is( [ Math::RiceMath::Solar::FFI::search_directories('darwin') ],
        [qw(/first /second /third /usr/local/lib /usr/lib /opt/homebrew/lib)],
        'Unix paths precede standard directories'
    );
}

# Given a found library, when public functions run, then they return numbers.
my $path = eval { Math::RiceMath::Solar::FFI::find_library() };
if ( defined $path ) {
    ok( Math::RiceMath::Solar::relative_air_mass(30) > 1,               'relative_air_mass' );
    ok( Math::RiceMath::Solar::haurwitz_ghi(30) > 0,                    'haurwitz_ghi' );
    ok( Math::RiceMath::Solar::julian_day( 2024, 6, 21.5 ) > 2_000_000, 'julian_day' );
}
else {
    diag('No native library found; live FFI calls skipped.');
}
done_testing;
1;
