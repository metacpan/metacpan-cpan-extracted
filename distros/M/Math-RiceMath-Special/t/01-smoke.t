package main;
## no critic (Subroutines::ProtectPrivateSubs) -- Test the internal discovery without loading a native library.
## no critic (ErrorHandling::RequireCarping) -- Preserve structured loader exception objects.
use 5.020;
use strict;
use warnings;
use autodie;
use Test2::V0;
use File::Spec;
use File::Temp              qw(tempdir);
use File::Path              qw(make_path);
use Math::RiceMath::Special ();

# Given a platform, when names are selected, then its native filenames are used.
for my $case (
    [ 'MSWin32', qw(ricemath_special_capi.dll libricemath_special_capi.dll) ],
    [ 'darwin',  'libricemath_special_capi.dylib' ],
    [ 'linux',   'libricemath_special_capi.so' ],
    )
{
    my ( $platform, @names ) = @{$case};
    is( [ Math::RiceMath::Special::_library_names($platform) ], \@names, $platform );
}

# Given controlled search locations, when discovered, then the first existing file wins.
{
    my $tmp     = tempdir( CLEANUP => 1 );
    my $name    = 'libricemath_special_capi.so';
    my $share   = File::Spec->catdir( $tmp, qw(auto share dist Math-RiceMath-Special) );
    my $release = File::Spec->catdir( $tmp, qw(target release) );
    my $system  = File::Spec->catdir( $tmp, 'system' );
    make_path( $share, $release, $system );
    my @paths = map { File::Spec->catfile( $_, $name ) } ( $tmp, $share, $system, $release );
    for my $path (@paths) {
        open my $handle, '>', $path;
        close $handle;
    }
    local $ENV{RICEMATH_SPECIAL_LIB}     = $paths[0];
    local $ENV{LD_LIBRARY_PATH}          = $system;
    local $ENV{DYLD_LIBRARY_PATH}        = q{};
    local @INC                           = ( $tmp, @INC );
    local $INC{'Alien/RiceMath.pm'}      = __FILE__;
    local $INC{'FFI/CheckLib.pm'}        = __FILE__;
    local *Alien::RiceMath::dynamic_libs = sub { return $paths[0]; };
    local *FFI::CheckLib::find_lib       = sub { return $paths[2]; };
    my $found = sub { return Math::RiceMath::Special::_library_path( 'linux', $tmp, [] ); };
    is( $found->(), $paths[0], 'override first' );
    local $ENV{RICEMATH_SPECIAL_LIB} = "$tmp/missing";
    my $error = dies { $found->(); };
    isa_ok( $error, ['Math::RiceMath::Special::Error::LibraryNotFound'] );
    my $archives = 'https://github.com/ricemath/ricemath-special/releases';
    my $missing  = qr/RICEMATH_SPECIAL_LIB=.*missing.*\Q$name\E.*\Q$archives\E/xms;
    like( "$error", $missing, 'missing override names path, library, and archives' );
    local $ENV{RICEMATH_SPECIAL_LIB} = q{};
    is( $found->(), $paths[0], 'Alien before share' );
    {
        local *Alien::RiceMath::dynamic_libs = sub { return "$tmp/absent"; };
        is( $found->(), $paths[1], 'share before CheckLib' );
        unlink $paths[1];
        is( $found->(), $paths[2], 'CheckLib before system scan' );
        local *FFI::CheckLib::find_lib = sub { die "optional helper failed\n"; };
        is( $found->(), $paths[2], 'core system scan tolerates optional failure' );
        local $ENV{LD_LIBRARY_PATH}   = q{};
        local $ENV{DYLD_LIBRARY_PATH} = $system;
        is( $found->(), $paths[2], 'DYLD_LIBRARY_PATH is scanned' );
        local $ENV{DYLD_LIBRARY_PATH} = q{};
        is( $found->(), $paths[3], 'repository release fallback' );
        unlink $paths[3];
        $error = dies { $found->(); };
        isa_ok( $error, ['Math::RiceMath::Special::Error::LibraryNotFound'] );

        for my $platform (qw(darwin MSWin32)) {
            my @names = Math::RiceMath::Special::_library_names($platform);
            my $path  = File::Spec->catfile( $system, $names[-1] );
            open my $handle, '>', $path;
            close $handle;
            local $ENV{PATH}              = "$tmp/missing;$system";
            local $ENV{DYLD_LIBRARY_PATH} = $system;
            is( Math::RiceMath::Special::_library_path( $platform, $tmp, [] ),
                $path, "$platform core path scan" );
        }
    }
}

# Given a native library, when public functions run, then simple identities hold.
my $error = dies { Math::RiceMath::Special::_library_path(); };
SKIP: {
    if ($error) {
        die $error if $ENV{RICEMATH_SPECIAL_LIB};
        note("native FFI calls skipped: $error");
        skip 'native library not installed', 3;
    }
    is( Math::RiceMath::Special::erf(0),       0, 'erf at zero' );
    is( Math::RiceMath::Special::gamma(1),     1, 'gamma at one' );
    is( Math::RiceMath::Special::beta( 1, 1 ), 1, 'beta identity' );
}

done_testing;
1;
