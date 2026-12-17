package main;
use strict;
use warnings;
use Test2::V0;
use Carp                           qw(croak);
use File::Path                     qw(make_path);
use File::Spec                     ();
use File::Temp                     ();
use Math::RiceMath::Orthopoly::FFI ();

my $loader = 'Math::RiceMath::Orthopoly::FFI';
for my $case (
    [ MSWin32 => [qw(ricemath_orthopoly_capi.dll libricemath_orthopoly_capi.dll)] ],
    [ darwin  => ['libricemath_orthopoly_capi.dylib'] ],
    [ linux   => ['libricemath_orthopoly_capi.so'] ],
    )
{
    is( [ $loader->can('library_names')->( $case->[0] ) ], $case->[1], "$case->[0] names" );
}
my $tmp   = File::Temp->newdir;
my $name  = ( Math::RiceMath::Orthopoly::FFI::library_names() )[0];
my $share = File::Spec->catdir( $tmp->dirname, 'auto', 'share', 'dist', 'Math-RiceMath-Orthopoly' );
make_path($share);
my $file = File::Spec->catfile( $share, $name );
open my $fh, '>', $file or croak "create placeholder: $!";
close $fh or croak "close placeholder: $!";
{
    ## no critic (Subroutines::ProtectPrivateSubs) -- Isolate discovery providers without loading placeholder libraries.
    ## no critic (Variables::ProtectPrivateVars) -- Replace optional providers to test discovery order deterministically.
    local $ENV{RICEMATH_ORTHOPOLY_LIB}   = q{};
    local $INC{'Alien/RiceMath.pm'}      = __FILE__;
    local $INC{'FFI/CheckLib.pm'}        = __FILE__;
    local *Alien::RiceMath::dynamic_libs = sub { return ( '/missing/alien', $file ) };
    local *FFI::CheckLib::find_lib       = sub { return $file };
    is( Math::RiceMath::Orthopoly::FFI::_alien(), $file, 'Alien selects an existing file' );
    is( Math::RiceMath::Orthopoly::FFI::_checklib( [$name] ), $file, 'CheckLib finds a file' );
    local *Alien::RiceMath::dynamic_libs = sub { croak 'unavailable' };
    is( Math::RiceMath::Orthopoly::FFI::_alien(), undef,
        'optional Alien failure permits fallback' );
    local @INC                                    = ( $tmp->dirname );
    local *Math::RiceMath::Orthopoly::FFI::_alien = sub { return __FILE__ };
    local $ENV{RICEMATH_ORTHOPOLY_LIB}            = $file;
    is( Math::RiceMath::Orthopoly::FFI::find_library(), $file, 'override precedes Alien' );
    local $ENV{RICEMATH_ORTHOPOLY_LIB} = q{};
    is( Math::RiceMath::Orthopoly::FFI::find_library(), __FILE__, 'Alien precedes share scan' );
    local *Math::RiceMath::Orthopoly::FFI::_alien    = sub {return};
    local *Math::RiceMath::Orthopoly::FFI::_checklib = sub { croak 'share must precede CheckLib' };
    is( Math::RiceMath::Orthopoly::FFI::find_library(), $file, 'share precedes CheckLib' );
    local @INC                                       = ();
    local *Math::RiceMath::Orthopoly::FFI::_checklib = sub { return $file };
    is( Math::RiceMath::Orthopoly::FFI::find_library(), $file, 'CheckLib precedes directory scan' );
    local *Math::RiceMath::Orthopoly::FFI::_checklib = sub {return};
    local $ENV{LD_LIBRARY_PATH}                      = $share;
    local $ENV{DYLD_LIBRARY_PATH}                    = $tmp->dirname;
    my @dirs = Math::RiceMath::Orthopoly::FFI::_search_dirs();
    is( [ @dirs[ 0, 1 ] ],     [ $share, $tmp->dirname ], 'environment directory order' );
    is( [ @dirs[ -3 .. -1 ] ], [qw(/usr/local/lib /usr/lib /opt/homebrew/lib)], 'standard dirs' );
    is( Math::RiceMath::Orthopoly::FFI::find_library(), $file, 'core scan finds a file' );
    local *Math::RiceMath::Orthopoly::FFI::_first_file = sub {return};

    for my $override ( q{}, File::Spec->catfile( $tmp->dirname, 'missing' ) ) {
        local $ENV{RICEMATH_ORTHOPOLY_LIB} = $override;
        my $err = dies { Math::RiceMath::Orthopoly::FFI::find_library() };
        isa_ok( $err, ['Math::RiceMath::Orthopoly::Error::LibraryNotFound'] );
        for my $text (
            'RICEMATH_ORTHOPOLY_LIB',
            'https://github.com/ricemath/ricemath-orthopoly/releases',
            $override || $name
            )
        {
            like( "$err", qr/\Q$text\E/xms, "discovery error names $text" );
        }
    }
}
subtest 'live FFI calls' => sub {
    if ( !eval { Math::RiceMath::Orthopoly::FFI::find_library() } ) {
        diag 'no native library installed; live FFI calls skipped';
        plan( skip_all => 'native library not found' );
    }
    require Math::RiceMath::Orthopoly;
    is( Math::RiceMath::Orthopoly::legendre_p( 2, 1.0 ),   1.0, 'legendre_p(2, 1)' );
    is( Math::RiceMath::Orthopoly::chebyshev_t( 2, 0.5 ), -0.5, 'chebyshev_t(2, 0.5)' );
    done_testing;
};
done_testing;
1;
