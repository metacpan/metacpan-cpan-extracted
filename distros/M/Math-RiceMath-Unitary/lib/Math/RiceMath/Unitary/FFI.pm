## no critic (Modules::ProhibitMultiplePackages) -- ABI record classes belong to this internal loader.
package Math::RiceMath::Unitary::FFI;
use strict;
use warnings;
use FFI::Platypus 2.00;
use Cwd            qw(abs_path);
use File::Basename qw(dirname);
use File::Spec;
use Math::RiceMath::Unitary::Error;
our $FFI;

my $RELEASES = 'https://github.com/ricemath/ricemath-unitary/releases';

sub library_names {
    my ($os) = @_;
    $os //= $^O;
    return qw(ricemath_unitary_capi.dll libricemath_unitary_capi.dll) if $os eq 'MSWin32';
    return qw(libricemath_unitary_capi.dylib)                         if $os eq 'darwin';
    return qw(libricemath_unitary_capi.so);
}

sub _first_in_dirs {
    my ( $names, @dirs ) = @_;
    for my $dir ( grep { defined && $_ ne q{} } @dirs ) {
        for my $name ( @{$names} ) {
            my $file = File::Spec->catfile( $dir, $name );
            return $file if -f $file;
        }
    }
    return;
}

sub _env_dirs {
    my ($os) = @_;
    my $sep  = $os eq 'MSWin32' ? q{;}     : q{:};
    my @vars = $os eq 'MSWin32' ? qw(PATH) : qw(LD_LIBRARY_PATH DYLD_LIBRARY_PATH);
    my @dirs = map { split /\Q$sep\E/x, $ENV{$_} // q{} } @vars;
    return @dirs;
}

sub find_library {
    my ($os) = @_;
    $os //= $^O;
    my @names = library_names($os);
    my $env   = $ENV{RICEMATH_UNITARY_LIB};
    if ( defined $env && $env ne q{} ) {
        return $env if -f $env;
        Math::RiceMath::Unitary::Error::LibraryNotFound->throw(
            {   message => "Library missing: RICEMATH_UNITARY_LIB=$env is not a file; see $RELEASES"
            }
        );
    }
    my $found;
    if ( eval { require Alien::RiceMath; 1 } ) {
        my @dirs = eval { Alien::RiceMath->dynamic_libs } // ();
        ($found) = grep {-f} @dirs;
        return $found if $found;
    }
    $found = _first_in_dirs( \@names, map {"$_/auto/share/dist/Math-RiceMath-Unitary"} @INC );
    return $found if $found;
    if ( eval { require FFI::CheckLib; 1 } ) {
        $found = eval { FFI::CheckLib::find_lib( lib => 'ricemath_unitary_capi' ) };
        return $found if $found && -f $found;
    }
    $found
        = _first_in_dirs( \@names, _env_dirs($os), qw(/usr/local/lib /usr/lib /opt/homebrew/lib) );
    return $found if $found;
    my $root = dirname( dirname( dirname( dirname( dirname( dirname( abs_path(__FILE__) ) ) ) ) ) );
    $found = _first_in_dirs( \@names, "$root/target/release" );
    return $found if $found;
    Math::RiceMath::Unitary::Error::LibraryNotFound->throw(
        {         message => 'Library missing: set RICEMATH_UNITARY_LIB to the path of '
                . $names[0]
                . "; prebuilt archives: $RELEASES"
        }
    );
    return;
}

sub instance {
    return $FFI if $FFI;
    return $FFI = FFI::Platypus->new( api => 2, lib => find_library() );
}

package Math::RiceMath::Unitary::FFI::Mat264;
use FFI::Platypus::Record;
record_layout_1( 'double[8]' => 'm' );

package Math::RiceMath::Unitary::FFI::Mat464;
use FFI::Platypus::Record;
record_layout_1( 'double[32]' => 'm' );

package Math::RiceMath::Unitary::FFI::Euler64;
use FFI::Platypus::Record;
record_layout_1(
    'double' => 'theta',
    'double' => 'phi',
    'double' => 'lambda',
    'double' => 'phase'
);

package Math::RiceMath::Unitary::FFI::Chamber64;
use FFI::Platypus::Record;
record_layout_1(
    'double[4]'  => 'theta',
    'double[3]'  => 'raw',
    'double[3]'  => 'c',
    'sint32[30]' => 'moves',
    'uint32'     => 'count'
);

package Math::RiceMath::Unitary::FFI::Local64;
use FFI::Platypus::Record;
record_layout_1( 'double' => 'phase', 'double[8]' => 'a', 'double[8]' => 'b' );

package Math::RiceMath::Unitary::FFI::Mat232;
use FFI::Platypus::Record;
record_layout_1( 'float[8]' => 'm' );

package Math::RiceMath::Unitary::FFI::Mat432;
use FFI::Platypus::Record;
record_layout_1( 'float[32]' => 'm' );

package Math::RiceMath::Unitary::FFI::Euler32;
use FFI::Platypus::Record;
record_layout_1( 'float' => 'theta', 'float' => 'phi', 'float' => 'lambda', 'float' => 'phase' );

package Math::RiceMath::Unitary::FFI::Chamber32;
use FFI::Platypus::Record;
record_layout_1(
    'float[4]'   => 'theta',
    'float[3]'   => 'raw',
    'float[3]'   => 'c',
    'sint32[30]' => 'moves',
    'uint32'     => 'count'
);

package Math::RiceMath::Unitary::FFI::Local32;
use FFI::Platypus::Record;
record_layout_1( 'float' => 'phase', 'float[8]' => 'a', 'float[8]' => 'b' );

package Math::RiceMath::Unitary::FFI::Complex64;
use FFI::Platypus::Record;
record_layout_1( 'double' => 're', 'double' => 'im' );

package Math::RiceMath::Unitary::FFI::Eigen64;
use FFI::Platypus::Record;
record_layout_1( 'double[4]' => 'phases', 'double[16]' => 'o' );

package Math::RiceMath::Unitary::FFI::Kak64;
use FFI::Platypus::Record;
record_layout_1(
    'double' => 'phase',
    map { ( 'double[' . ( $_ eq 'c' ? 3 : 8 ) . ']', $_ ) } qw(a0 a1 c b0 b1)
);

package Math::RiceMath::Unitary::FFI::Complex32;
use FFI::Platypus::Record;
record_layout_1( 'float' => 're', 'float' => 'im' );

package Math::RiceMath::Unitary::FFI::Eigen32;
use FFI::Platypus::Record;
record_layout_1( 'float[4]' => 'phases', 'float[16]' => 'o' );

package Math::RiceMath::Unitary::FFI::Kak32;
use FFI::Platypus::Record;
record_layout_1(
    'float' => 'phase',
    map { ( 'float[' . ( $_ eq 'c' ? 3 : 8 ) . ']', $_ ) } qw(a0 a1 c b0 b1)
);

package Math::RiceMath::Unitary::FFI::Detail;
use FFI::Platypus::Record;
record_layout_1(
    'sint32'      => 'code',
    'uint32'      => 'set',
    'uint64'      => 'expected',
    'uint64'      => 'found',
    'uint64'      => 'index',
    'double'      => 'expected_value',
    'double'      => 'found_value',
    'string(32)'  => 'field',
    'string(128)' => 'reason'
);
1;
__END__
=head1 NAME

Math::RiceMath::Unitary::FFI - Internal ABI loader and records

=head1 DESCRIPTION

Loads RICEMATH_UNITARY_LIB or the repository release library. Numeric arrays
in records store contiguous C scalars; matrices interleave real and imaginary parts.

=cut
