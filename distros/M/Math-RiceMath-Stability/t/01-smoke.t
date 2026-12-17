package main;
use 5.020;
use strict;
use warnings;
use Test2::V0;
use File::Spec;
use Cwd                       qw(abs_path);
use File::Path                qw(make_path);
use FindBin                   qw($Bin);
use Symbol                    qw(qualify_to_ref);
use File::Temp                qw(tempdir);
use autodie                   qw(open close);
use version                   ();
use Math::RiceMath::Stability ();

# Given a CPAN version, when checked, then it is strict and matches this release.
is( $Math::RiceMath::Stability::VERSION, 'v0.1.2', 'release version' );
ok( version::is_strict($Math::RiceMath::Stability::VERSION), 'strict version' );

# Given each platform, when names are selected, then native suffixes and order match.
for my $case (
    [ MSWin32 => [qw(ricemath_stability_capi.dll libricemath_stability_capi.dll)] ],
    [ darwin  => ['libricemath_stability_capi.dylib'] ],
    [ linux   => ['libricemath_stability_capi.so'] ],
    )
{
    is( [ Math::RiceMath::Stability::library_names( $case->[0] ) ],
        $case->[1], "$case->[0] filenames" );
}

# Given a missing override, when resolved, then no fallback hides the typed failure.
{
    local $ENV{RICEMATH_STABILITY_LIB} = File::Spec->catfile( tempdir( CLEANUP => 1 ), 'absent' );
    my $error = dies { Math::RiceMath::Stability::FFI::library() };
    isa_ok( $error, ['Math::RiceMath::Stability::Error::LibraryNotFound'] );
    like( "$error", qr/RICEMATH_STABILITY_LIB.*absent/xms, 'override named' );
    like(
        "$error",
        qr{https://github.com/ricemath/ricemath-stability/releases}xms,
        'prebuilt archive help'
    );
}

sub touch {
    my ($path) = @_;
    open my $file, '>', $path;
    close $file;
    return $path;
}

# Given competing sources, when resolved, then each earlier stage wins.
subtest 'ordered discovery' => sub {
    my $temporary = tempdir( CLEANUP => 1 );
    my ($name)    = Math::RiceMath::Stability::library_names($^O);
    my $override  = touch( File::Spec->catfile( $temporary, 'override' ) );
    my $alien     = touch( File::Spec->catfile( $temporary, 'alien' ) );
    my $system    = touch( File::Spec->catfile( $temporary, 'system' ) );
    my $share_dir = File::Spec->catdir( $temporary, qw(auto share dist Math-RiceMath-Stability) );
    make_path($share_dir);
    my $share = touch( File::Spec->catfile( $share_dir, $name ) );
    local @INC                                                            = ( $temporary, @INC );
    local $ENV{RICEMATH_STABILITY_LIB}                                    = $override;
    local *{ qualify_to_ref('Math::RiceMath::Stability::alien_library') } = sub { return $alien; };
    local *{ qualify_to_ref('Math::RiceMath::Stability::system_library') }
        = sub { return $system; };
    is( Math::RiceMath::Stability::library(), $override, 'override before Alien' );
    local $ENV{RICEMATH_STABILITY_LIB} = q{};
    is( Math::RiceMath::Stability::library(), $alien, 'Alien before share' );
    $alien = undef;
    is( Math::RiceMath::Stability::library(), $share, 'share before system' );
    local @INC = grep { !ref && $_ ne $temporary } @INC;
    is( Math::RiceMath::Stability::library(), $system, 'system before repository' );
    $system = undef;
    my $repo = File::Spec->rel2abs( File::Spec->catfile( $Bin, qw(.. .. target release), $name ) );

    if ( -f $repo ) {
        is( abs_path( Math::RiceMath::Stability::library() ),
            abs_path($repo), 'repository fallback' );
    }
    local *{ qualify_to_ref('Math::RiceMath::Stability::first_library') } = sub { return; };
    my $error = dies { Math::RiceMath::Stability::library() };
    isa_ok( $error, ['Math::RiceMath::Stability::Error::LibraryNotFound'] );
    like( "$error", qr/\Q$name\E/xms, 'failure names native filename' );
};

# Given optional providers, when absent or broken, then core scans still work.
subtest 'optional providers and system paths' => sub {
    my $temporary = tempdir( CLEANUP => 1 );
    my $provided  = touch( File::Spec->catfile( $temporary, 'provided' ) );
    local $INC{'Alien/RiceMath.pm'}                            = __FILE__;
    local $INC{'FFI/CheckLib.pm'}                              = __FILE__;
    local *{ qualify_to_ref('Alien::RiceMath::dynamic_libs') } = sub { return $provided; };
    local *{ qualify_to_ref('FFI::CheckLib::find_lib') }       = sub { return $provided; };
    is( Math::RiceMath::Stability::alien_library(),     $provided, 'optional Alien path' );
    is( Math::RiceMath::Stability::system_library($^O), $provided, 'optional CheckLib path' );
    {
        local *{ qualify_to_ref('Alien::RiceMath::dynamic_libs') }
            = sub { die "provider failed\n"; };
        is( Math::RiceMath::Stability::alien_library(), undef, 'broken Alien ignored' );
    }
    local *{ qualify_to_ref('FFI::CheckLib::find_lib') } = sub { die "provider failed\n"; };
    for my $case (
        [ linux   => 'LD_LIBRARY_PATH' ],
        [ darwin  => 'DYLD_LIBRARY_PATH' ],
        [ MSWin32 => 'PATH' ]
        )
    {
        my ( $platform, $variable ) = @{$case};
        my @names     = Math::RiceMath::Stability::library_names($platform);
        my $alternate = touch( File::Spec->catfile( $temporary, $names[-1] ) );
        local $ENV{$variable} = $temporary;
        is( Math::RiceMath::Stability::system_library($platform),
            $alternate, "$platform environment scan" );
        my $first = touch( File::Spec->catfile( $temporary, $names[0] ) );
        is( Math::RiceMath::Stability::system_library($platform),
            $first, "$platform filename precedence" );
    }
};

# Given a native library, when called, then public functions obey core properties.
my $found = eval { Math::RiceMath::Stability::FFI::library(); 1 };
SKIP: {
    diag('No native library installed; live FFI checks skipped') if !$found;
    skip 'native library required', 3 if !$found;
    my $load = Math::RiceMath::Stability::euler_load( 200_000, 1, 100 );
    cmp_ok( $load, '>', 0, 'positive Euler load' );
    my $slenderness = Math::RiceMath::Stability::euler_slenderness( 200_000, $load );
    cmp_ok( abs( $slenderness - 100 ), '<', 1e-10, 'Euler inverse' );
    is( Math::RiceMath::Stability::amplification_point_load(0), 1, 'zero-load limit' );
}
done_testing;
1;
