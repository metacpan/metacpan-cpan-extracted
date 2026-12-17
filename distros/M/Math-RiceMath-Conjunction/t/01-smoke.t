package main;
use strict;
use warnings;
use Test2::V0;
use File::Spec;
use File::Path                  qw(make_path);
use Carp                        qw(croak);
use File::Temp                  qw(tempdir);
use Math::RiceMath::Conjunction ();
use version                     ();

# Given the release, When checking its version, Then CPAN accepts the strict v-string.
ok( version::is_strict($Math::RiceMath::Conjunction::VERSION), 'strict CPAN version' );
is( $Math::RiceMath::Conjunction::VERSION, 'v0.1.2', 'release version' );

# Given each platform, When selecting filenames, Then its native suffix is used.
for my $case (
    [ MSWin32 => [qw(ricemath_conjunction_capi.dll libricemath_conjunction_capi.dll)] ],
    [ darwin  => ['libricemath_conjunction_capi.dylib'] ],
    [ linux   => ['libricemath_conjunction_capi.so'] ]
    )
{
    is( [ Math::RiceMath::Conjunction::library_names( $case->[0] ) ],
        $case->[1], "$case->[0] filenames" );
}

# Given an explicit override, When resolving, Then it wins or fails without fallback.
{
    local $ENV{RICEMATH_CONJUNCTION_LIB} = __FILE__;
    is( Math::RiceMath::Conjunction::library_path(), __FILE__, 'existing override wins' );
    $ENV{RICEMATH_CONJUNCTION_LIB} .= '.missing';
    my $error = dies { Math::RiceMath::Conjunction::library_path() };
    isa_ok( $error, 'Math::RiceMath::Conjunction::Error::LibraryNotFound' );
    like( "$error", qr/RICEMATH_CONJUNCTION_LIB/xms, 'override named' );
    my ($name) = Math::RiceMath::Conjunction::library_names($^O);
    like( "$error", qr/\Q$name\E/xms, 'platform filename named' );
    like(
        "$error",
        qr{https://github.com/ricemath/ricemath-conjunction/releases}xms,
        'prebuilt archives named'
    );
}

# Given competing sources, When resolving, Then providers, share and system paths are ordered.
subtest 'discovery order and optional providers' => sub {
    local $INC{'Alien/RiceMath.pm'} = __FILE__;
    local $INC{'FFI/CheckLib.pm'}   = __FILE__;
    my $temp   = tempdir( TMPDIR => 1, CLEANUP => 1 );
    my ($name) = Math::RiceMath::Conjunction::library_names($^O);
    my $share  = File::Spec->catdir( $temp, 'auto', 'share', 'dist', 'Math-RiceMath-Conjunction' );
    make_path($share);
    my $shared = File::Spec->catfile( $share, $name );
    open my $fh, '>', $shared or croak "Cannot create share library: $!";
    close $fh or croak "Cannot close share library: $!";
    my ( $alien, $checked ) = ( __FILE__, __FILE__ );
    my $alien_mode = Alien::RiceMath->can('dynamic_libs') ? 'override' : 'add';
    my $check_mode = FFI::CheckLib->can('find_lib')       ? 'override' : 'add';
    my $alien_mock = mock 'Alien::RiceMath' => (
        $alien_mode => [
            dynamic_libs => sub {
                croak 'optional provider failed' if !defined $alien;
                return ( undef, $alien );
            }
        ]
    );
    my $check_mock
        = mock 'FFI::CheckLib' => ( $check_mode => [ find_lib => sub { return $checked; } ] );
    local $ENV{RICEMATH_CONJUNCTION_LIB} = q{};
    local @INC = ($temp);
    is( Math::RiceMath::Conjunction::library_path(), __FILE__, 'Alien wins over share' );
    $alien = undef;
    is( Math::RiceMath::Conjunction::library_path(),
        $shared, 'provider failure falls through to share' );
    local @INC = ();
    is( Math::RiceMath::Conjunction::library_path(), __FILE__, 'CheckLib after share' );
    $checked .= '.missing';
    my $variable
        = $^O eq 'MSWin32' ? 'PATH' : $^O eq 'darwin' ? 'DYLD_LIBRARY_PATH' : 'LD_LIBRARY_PATH';
    local $ENV{$variable} = $share;
    is( Math::RiceMath::Conjunction::library_path(),
        $shared, 'absent CheckLib file falls through to platform path' );
};

# Given a native library, When calling the public API, Then exact geometric cases agree.
subtest 'live FFI' => sub {
    my $path = eval { Math::RiceMath::Conjunction::library_path() };
    if ( !$path ) {
        diag "$@";
        plan skip_all => 'native C library is not installed';
    }
    is( Math::RiceMath::Conjunction::normal_interval( 0, 0 ),       0, 'empty normal interval' );
    is( Math::RiceMath::Conjunction::encounter_duration( 0, 2, 4 ), 4, 'central sphere crossing' );
};
done_testing;
1;
