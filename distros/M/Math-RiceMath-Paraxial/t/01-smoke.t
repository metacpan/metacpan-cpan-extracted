package main;
use 5.020;
use strict;
use warnings;
use Carp       qw(croak);
use English    qw(-no_match_vars);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin    qw($Bin);
use lib "$Bin/../lib";
require Test2::V0;
Test2::V0->import;
require Math::RiceMath::Paraxial;

# Given the CPAN version, when inspected, then it is the release version.
is( $Math::RiceMath::Paraxial::VERSION, 'v0.1.2', 'release version' );

# Given each platform, when names are requested, then its native suffix is used.
for my $case (
    [ MSWin32 => [qw(ricemath_paraxial_capi.dll libricemath_paraxial_capi.dll)] ],
    [ darwin  => ['libricemath_paraxial_capi.dylib'] ],
    [ linux   => ['libricemath_paraxial_capi.so'] ],
    )
{
    is( [ Math::RiceMath::Paraxial::library_names( $case->[0] ) ], $case->[1], $case->[0] );
}

# Given an invalid override, when discovery runs, then it fails without fallback.
{
    local $ENV{RICEMATH_PARAXIAL_LIB} = File::Spec->catfile( tempdir( CLEANUP => 1 ), 'missing' );
    my $found = eval { Math::RiceMath::Paraxial::find_library() };
    my $error = $EVAL_ERROR;
    ok( !defined $found, 'missing override has no result' );
    isa_ok( $error, 'Math::RiceMath::Paraxial::Error::LibraryNotFound' );
    like( "$error", qr/RICEMATH_PARAXIAL_LIB/xms, 'names override' );
    like( "$error", qr{https://github[.]com/ricemath/ricemath-paraxial/releases}xms,
        'release help' );
}

# Given several installed locations, when discovery runs, then precedence is stable.
{
    my $temp  = tempdir( CLEANUP => 1 );
    my @names = Math::RiceMath::Paraxial::library_names($^O);
    my %paths;
    for my $location (qw(override alien share checked environment)) {
        my $dir
            = $location eq 'share'
            ? File::Spec->catdir( $temp, qw(auto share dist Math-RiceMath-Paraxial) )
            : File::Spec->catdir( $temp, $location );
        make_path($dir);
        $paths{$location} = File::Spec->catfile( $dir, $names[0] );
        open my $fh, '>', $paths{$location} or croak "Cannot create library: $OS_ERROR";
        close $fh or croak "Cannot close library: $OS_ERROR";
    }
    my $alien     = $paths{alien};
    my $checked   = $paths{checked};
    my $providers = mock(
        'Math::RiceMath::Paraxial' => (
            override => [
                alien_library    => sub { return $alien },
                checklib_library => sub { return $checked },
            ],
        )
    );
    local $ENV{RICEMATH_PARAXIAL_LIB} = $paths{override};
    local $ENV{LD_LIBRARY_PATH}       = File::Spec->catdir( $temp, 'environment' );
    local $ENV{DYLD_LIBRARY_PATH}     = $ENV{LD_LIBRARY_PATH};
    local $ENV{PATH}                  = $ENV{LD_LIBRARY_PATH};
    local @INC                        = ( $temp, @INC );
    is( Math::RiceMath::Paraxial::find_library(), $paths{override}, 'override wins' );
    local $ENV{RICEMATH_PARAXIAL_LIB} = q{};
    is( Math::RiceMath::Paraxial::find_library(), $paths{alien}, 'Alien wins over share' );
    $alien = undef;
    is( Math::RiceMath::Paraxial::find_library(), $paths{share}, 'share wins over CheckLib' );
    shift @INC;
    is( Math::RiceMath::Paraxial::find_library(), $paths{checked}, 'CheckLib wins over paths' );
    $checked = undef;
    is( Math::RiceMath::Paraxial::find_library(), $paths{environment}, 'core environment scan' );
}

# Given optional discovery modules, when present or broken, then they stay optional.
{
    my $temp = tempdir( CLEANUP => 1 );
    my $file = File::Spec->catfile( $temp, 'native' );
    open my $fh, '>', $file or croak "Cannot create library: $OS_ERROR";
    close $fh or croak "Cannot close library: $OS_ERROR";
    local $INC{'Alien/RiceMath.pm'} = __FILE__;
    local $INC{'FFI/CheckLib.pm'}   = __FILE__;
    my $alien = mock( 'Alien::RiceMath' => ( add => [ dynamic_libs => sub { return ($file) } ] ) );
    my $check = mock(
        'FFI::CheckLib' => (
            ( defined &FFI::CheckLib::find_lib ? 'override' : 'add' ) =>
                [ find_lib => sub { return $file } ]
        )
    );
    is( Math::RiceMath::Paraxial::alien_library(),    $file, 'optional Alien dynamic libraries' );
    is( Math::RiceMath::Paraxial::checklib_library(), $file, 'optional CheckLib result' );
    $alien->override( dynamic_libs => sub { croak 'unavailable' } );
    $check->override( find_lib     => sub { croak 'unavailable' } );
    is( Math::RiceMath::Paraxial::alien_library(),    undef, 'Alien failure is optional' );
    is( Math::RiceMath::Paraxial::checklib_library(), undef, 'CheckLib failure is optional' );
}

# Given an installed library, when public functions run, then optical identities hold.
my $library = eval { Math::RiceMath::Paraxial::find_library() };
my $error   = $EVAL_ERROR;
SKIP: {
    if ( !defined $library ) {
        isa_ok( $error, 'Math::RiceMath::Paraxial::Error::LibraryNotFound' );
        diag("Native smoke calls skipped: $error");
        skip( 'native library is not installed', 3 );
    }
    my $matrix = Math::RiceMath::Paraxial::propagation(2);
    is( $matrix, { a => 1, b => 2, c => 0, d => 1 },       'free propagation' );
    is( Math::RiceMath::Paraxial::determinant($matrix), 1, 'unit determinant' );
    is( Math::RiceMath::Paraxial::trace_ray( $matrix, { height => 1, slope => 0 } ),
        { height => 1, slope => 0 },
        'parallel ray keeps height'
    );
}
done_testing();
1;
