package main;
use 5.020;
use strict;
use warnings;
use File::Spec;
use File::Temp qw(tempdir tempfile);
use File::Path qw(make_path);
use Carp       qw(croak);
use version    ();
require Test2::V0;
Test2::V0->import();
require Math::RiceMath::Orbit;

# Given the release, when parsed, then its version uses strict CPAN syntax.
ok( version::is_strict($Math::RiceMath::Orbit::VERSION), 'strict version' );
is( $Math::RiceMath::Orbit::VERSION, 'v0.1.2', 'release version' );

# Given a platform, when filenames are requested, then native suffixes are used.
for my $case (
    [ MSWin32 => qw(ricemath_orbit_capi.dll libricemath_orbit_capi.dll) ],
    [ darwin  => 'libricemath_orbit_capi.dylib' ],
    [ linux   => 'libricemath_orbit_capi.so' ]
    )
{
    my ( $platform, @names ) = @{$case};
    is( [ Math::RiceMath::Orbit::library_names($platform) ], \@names, "$platform filenames" );
}

my $temp    = tempdir( CLEANUP => 1 );
my $missing = File::Spec->catfile( $temp, 'missing' );
{
    local $ENV{RICEMATH_ORBIT_LIB} = $missing;
    my $error = dies( sub { Math::RiceMath::Orbit::find_library() } );
    isa_ok( $error, ['Math::RiceMath::Orbit::Error::LibraryNotFound'] );
    like( "$error", qr/RICEMATH_ORBIT_LIB/xms, 'override is named' );
    like( "$error", qr{https://github[.]com/ricemath/ricemath-orbit/releases}xms, 'archives' );
}
my ( $file, $fake ) = tempfile( DIR => $temp );
close $file or croak "Cannot close $fake: $!";

# Given optional providers and search paths, when resolved, then precedence is stable.
{
    local $ENV{RICEMATH_ORBIT_LIB}  = q{};
    local $ENV{LD_LIBRARY_PATH}     = $temp;
    local $ENV{DYLD_LIBRARY_PATH}   = q{};
    local $ENV{PATH}                = $temp;
    local $INC{'Alien/RiceMath.pm'} = __FILE__;
    local $INC{'FFI/CheckLib.pm'}   = __FILE__;
    my $alien  = $fake;
    my $system = $fake;
    local *Alien::RiceMath::dynamic_libs = sub { return [$alien]; };
    local *FFI::CheckLib::find_lib       = sub { return $system; };
    local @INC                           = ($temp);
    my $share = File::Spec->catdir( $temp, 'auto', 'share', 'dist', 'Math-RiceMath-Orbit' );
    make_path($share);
    my ($name)   = Math::RiceMath::Orbit::library_names($^O);
    my $shared   = File::Spec->catfile( $share, $name );
    my $env_path = File::Spec->catfile( $temp,  $name );

    for my $path ( $shared, $env_path ) {
        open my $handle, '>', $path or croak "Cannot create $path: $!";
        close $handle or croak "Cannot close $path: $!";
    }
    is( Math::RiceMath::Orbit::find_library(), $fake, 'Alien precedes share and system' );
    $alien = $missing;
    is( Math::RiceMath::Orbit::find_library(), $shared, 'share precedes system' );
    local @INC = ();
    is( Math::RiceMath::Orbit::find_library(), $fake, 'optional system search precedes paths' );
    $system = $missing;
    is( Math::RiceMath::Orbit::find_library(), $env_path, 'core environment scan works' );
    local $ENV{RICEMATH_ORBIT_LIB} = $fake;
    is( Math::RiceMath::Orbit::find_library(), $fake, 'existing override wins' );

}

# Given a native installation, when public calls run, then exact identities hold.
my $path = eval { Math::RiceMath::Orbit::find_library() };
SKIP: {
    if ( !$path ) {
        note("Native library unavailable: $@");
        skip( 'native library is not installed', 3 );
    }
    is( Math::RiceMath::Orbit::stumpff_c2(0),               0.5, 'c2 at zero' );
    is( Math::RiceMath::Orbit::eccentric_from_mean( 0, 0 ), 0,   'circular origin' );
    is( Math::RiceMath::Orbit::norm( [ 3, 4, 0 ] ),         5,   'vector norm' );
}
done_testing();
1;
