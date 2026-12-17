package main;
use strict;
use warnings;
use Test2::V0;
use File::Temp                   qw(tempdir);
use File::Spec                   ();
use File::Path                   qw(make_path);
use Carp                         qw(croak);
use version                      ();
use Math::RiceMath::FluidNetwork ();

# Given the distribution version, when parsed, then it is strict CPAN v0.1.2.
is( $Math::RiceMath::FluidNetwork::VERSION, 'v0.1.2', 'release version' );
ok( version::is_strict($Math::RiceMath::FluidNetwork::VERSION), 'strict version' );

# Given each platform, when filenames are selected, then native suffixes agree.
for my $case (
    [ linux   => ['libricemath_fluid_network_capi.so'] ],
    [ darwin  => ['libricemath_fluid_network_capi.dylib'] ],
    [ MSWin32 => [ 'ricemath_fluid_network_capi.dll', 'libricemath_fluid_network_capi.dll' ] ],
    )
{
    is( [ Math::RiceMath::FluidNetwork::library_names( $case->[0] ) ], $case->[1], $case->[0] );
}

# Given a missing explicit override, when discovery runs, then it fails immediately.
{
    local $ENV{RICEMATH_FLUIDNETWORK_LIB} = '/nonexistent/ricemath-fluidnetwork';
    my $error = dies { Math::RiceMath::FluidNetwork::library_path() };
    isa_ok( $error, 'Math::RiceMath::FluidNetwork::Error::LibraryNotFound' );
    like( "$error", qr/RICEMATH_FLUIDNETWORK_LIB/msx, 'override is named' );
    like(
        "$error",
        qr{https://github.com/ricemath/ricemath-fluid-network/releases}msx,
        'prebuilt archive location'
    );
}

# Given an existing override, when discovery runs, then it wins over all scans.
my $temp = tempdir( TMPDIR => 1, CLEANUP => 1 );
my $file = File::Spec->catfile( $temp, 'native' );
open my $handle, '>', $file or croak "create native candidate: $!";
close $handle or croak "close native candidate: $!";
{
    local $ENV{RICEMATH_FLUIDNETWORK_LIB} = $file;
    is( Math::RiceMath::FluidNetwork::library_path(), $file, 'explicit path wins' );
}

# Given optional providers and share paths, when discovery runs, then priority is stable.
{
    local $ENV{RICEMATH_FLUIDNETWORK_LIB}  = q{};
    local $ENV{RICEMATH_FLUID_NETWORK_LIB} = q{};
    local $INC{'Alien/RiceMath.pm'}        = __FILE__;
    local $INC{'FFI/CheckLib.pm'}          = __FILE__;
    my $alien;
    my $checked;
    my $alien_mock
        = mock 'Alien::RiceMath' => ( add => [ dynamic_libs => sub { return $alien; } ], );
    my $check_mock = mock 'FFI::CheckLib' => ( add => [ find_lib => sub { return $checked; } ], );
    local @INC = ( $temp, @INC );
    my ($name) = Math::RiceMath::FluidNetwork::library_names($^O);
    my $share = File::Spec->catdir( $temp, 'auto', 'share', 'dist', 'Math-RiceMath-FluidNetwork' );
    make_path($share);
    my $shared = File::Spec->catfile( $share, $name );
    open my $out, '>', $shared or croak "share candidate: $!";
    close $out or croak "share candidate: $!";
    $alien   = $file;
    $checked = $file;
    is( Math::RiceMath::FluidNetwork::library_path(), $file, 'Alien wins over share' );
    $alien = undef;
    is( Math::RiceMath::FluidNetwork::library_path(), $shared, 'share wins over CheckLib' );
    local @INC = ();
    is( Math::RiceMath::FluidNetwork::library_path(), $file, 'CheckLib candidate' );
    $checked = undef;
    my $variable
        = $^O eq 'MSWin32' ? 'PATH'
        : $^O eq 'darwin'  ? 'DYLD_LIBRARY_PATH'
        :                    'LD_LIBRARY_PATH';
    local $ENV{$variable} = $share;
    is( Math::RiceMath::FluidNetwork::library_path(), $shared, 'platform environment scan' );
    my $scan_mock = mock 'Math::RiceMath::FluidNetwork' =>
        ( override => [ _scan_libraries => sub { return; } ], );
    my $error = dies { Math::RiceMath::FluidNetwork::library_path() };
    isa_ok( $error, 'Math::RiceMath::FluidNetwork::Error::LibraryNotFound' );
    like( "$error", qr/\Q$name\E/msx,                 'missing library names platform filename' );
    like( "$error", qr/RICEMATH_FLUIDNETWORK_LIB/msx, 'missing library names override' );
    like(
        "$error",
        qr{https://github.com/ricemath/ricemath-fluid-network/releases}msx,
        'missing library names prebuilt archives'
    );

}

# Given a native library, when public functions run, then core results agree.
my $native = eval { Math::RiceMath::FluidNetwork::library_path() };
SKIP: {
    skip 'native library is not installed; set RICEMATH_FLUIDNETWORK_LIB', 3 if !$native;
    is( Math::RiceMath::FluidNetwork::work_len( 1, 1 ),        4, 'work length' );
    is( Math::RiceMath::FluidNetwork::reynolds( 0, 1, 1 ),     0, 'zero flow Reynolds number' );
    is( Math::RiceMath::FluidNetwork::emitter_flow( 1, 1, 2 ), [ 2, 1 ], 'linear emitter' );
}
diag('Native calls skipped on this host') if !$native;
done_testing;
1;
