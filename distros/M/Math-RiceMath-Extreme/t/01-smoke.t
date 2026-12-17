package main;
use strict;
use warnings;
use Test2::V0;
use File::Spec;
use File::Temp              qw(tempdir);
use File::Path              qw(make_path);
use Carp                    qw(croak);
use Math::RiceMath::Extreme ();

# Given a platform, when filenames are requested, then native suffixes and order agree.
is( [ Math::RiceMath::Extreme::library_names(q{linux}) ],
    [q{libricemath_extreme_capi.so}], q{Linux} );
is( [ Math::RiceMath::Extreme::library_names(q{darwin}) ],
    [q{libricemath_extreme_capi.dylib}], q{macOS} );
is( [ Math::RiceMath::Extreme::library_names(q{MSWin32}) ],
    [qw(ricemath_extreme_capi.dll libricemath_extreme_capi.dll)], q{Windows} );

# Given an explicit missing file, when discovered, then no fallback hides the error.
{
    local $ENV{RICEMATH_EXTREME_LIB} = File::Spec->catfile( tempdir( CLEANUP => 1 ), q{missing} );
    my $error = dies { Math::RiceMath::Extreme::find_library() };
    isa_ok( $error, [q{Math::RiceMath::Extreme::Error::LibraryNotFound}] );
    like( "$error", qr/RICEMATH_EXTREME_LIB/xms, q{override named} );
    like(
        "$error",
        qr{https://github.com/ricemath/ricemath-extreme/releases}xms,
        q{prebuilt archive URL}
    );
}

sub touch_library {
    my ($dir) = @_;
    make_path($dir);
    my ($name) = Math::RiceMath::Extreme::library_names();
    my $path = File::Spec->catfile( $dir, $name );
    open my $fh, q{>}, $path or croak $!;
    close $fh or croak $!;
    return $path;
}

{
    my $temp  = tempdir( CLEANUP => 1 );
    my %paths = map { $_ => touch_library( File::Spec->catdir( $temp, $_ ) ) }
        qw(override alien check system repo);
    my $share
        = touch_library( File::Spec->catdir( $temp, qw(auto share dist Math-RiceMath-Extreme) ) );
    local @INC                                = ( $temp, @INC );
    local $ENV{RICEMATH_EXTREME_LIB}          = $paths{override};
    local $INC{'Alien/RiceMath.pm'}           = __FILE__;
    local $INC{'FFI/CheckLib.pm'}             = __FILE__;
    local *Alien::RiceMath::dynamic_libs      = sub { return $paths{alien} };
    local *Alien::RiceMath::dist_dir          = sub {return};
    local *FFI::CheckLib::find_lib            = sub { return $paths{check} };
    local $ENV{LD_LIBRARY_PATH}               = File::Spec->catdir( $temp, q{system} );
    local $ENV{DYLD_LIBRARY_PATH}             = $ENV{LD_LIBRARY_PATH};
    local $ENV{PATH}                          = $ENV{LD_LIBRARY_PATH};
    local *Math::RiceMath::Extreme::repo_dirs = sub { return File::Spec->catdir( $temp, q{repo} ) };

    for my $tier (qw(override alien share check system)) {
        is( Math::RiceMath::Extreme::find_library(),
            $tier eq q{share} ? $share : $paths{$tier},
            "$tier discovery order"
        );
        if    ( $tier eq q{override} ) { delete $ENV{RICEMATH_EXTREME_LIB}; }
        elsif ( $tier eq q{share} )    { splice @INC; }
        else                           { $paths{$tier} = undef; }
    }
    local *Math::RiceMath::Extreme::system_dirs = sub { return () };
    is( Math::RiceMath::Extreme::find_library(), $paths{repo}, q{repository fallback} );
    local *Math::RiceMath::Extreme::repo_dirs = sub { return () };
    my $error = dies { Math::RiceMath::Extreme::find_library() };
    isa_ok( $error, [q{Math::RiceMath::Extreme::Error::LibraryNotFound}] );
    my ($name) = Math::RiceMath::Extreme::library_names();
    like( "$error", qr/\Q$name\E/xms, q{missing platform filename} );
}

# Given an installed native library, when public calls run, then core identities hold.
subtest q{live FFI} => sub {
    my $path = eval { Math::RiceMath::Extreme::find_library() };
    if ( !$path ) {
        diag q{No native library installed; discovery tests still run.};
        plan skip_all => q{native library not installed};
    }
    my $cdf = Math::RiceMath::Extreme::gev_cdf( 0, 0, 1, 0 );
    my $sf  = Math::RiceMath::Extreme::gev_sf( 0, 0, 1, 0 );
    ok( abs( $cdf + $sf - 1 ) < 1e-14, q{CDF and survival sum to one} );
    my $x = Math::RiceMath::Extreme::gev_quantile( $cdf, 0, 1, 0 );
    ok( abs($x) < 1e-14, q{quantile round trip} );
    done_testing;
};
done_testing;
1;
