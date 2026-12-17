package Math::RiceMath::CubicEos::FFI;

use strict;
use warnings;
use Cwd            qw( abs_path );
use English        qw( -no_match_vars );
use File::Basename qw( dirname );
use File::Spec     ();
use FFI::Platypus 2.00;
use Math::RiceMath::CubicEos::Error;

our $VERSION = 'v0.1.2';

my $FFI;
my %TYPE = (
    f => ['sint32'],
    p => ['sint32'],
    c => ['opaque'],
    C => [ 'opaque', 'size_t' ],
    m => ['opaque'],
    v => [ 'opaque', 'size_t' ],
    w => [ 'opaque', 'size_t' ],
    o => ['opaque'],
    O => [ 'opaque', 'size_t' ],
    i => [],
);
my %RECORD = ( mp => 'MixParams', roots => 'Roots', flash => 'Flash' );

my $RELEASES = 'https://github.com/ricemath/ricemath-cubic-eos/releases';
my $LIB_BASE = 'ricemath_cubic_eos_capi';

sub library_names {
    my ($os) = @_;
    $os //= $OSNAME;
    return ( "$LIB_BASE.dll", "lib$LIB_BASE.dll" ) if $os eq 'MSWin32';
    return ("lib$LIB_BASE.dylib")                  if $os eq 'darwin';
    return ("lib$LIB_BASE.so");
}

sub _first_in {
    my ( $dirs, $names ) = @_;
    for my $dir ( grep { defined && length } @{$dirs} ) {
        for my $name ( @{$names} ) {
            my $path = File::Spec->catfile( $dir, $name );
            return $path if -f $path;
        }
    }
    return;
}

sub _env_override {
    for my $var (qw( RICEMATH_CUBICEOS_LIB RICEMATH_CUBIC_EOS_LIB )) {
        return ( $var, $ENV{$var} ) if defined $ENV{$var} && length $ENV{$var};
    }
    return;
}

sub _alien_path {
    my @dirs = eval {
        require Alien::RiceMath;
        Alien::RiceMath->dynamic_libs;
    };
    my ($path) = grep { defined && length && -f $_ } @dirs;
    return $path;
}

sub _checklib_path {
    my $path = eval {
        require FFI::CheckLib;
        FFI::CheckLib::find_lib( lib => $LIB_BASE );
    };
    return defined $path && -f $path ? $path : undef;
}

sub _search_dirs {
    my ($os) = @_;
    my $sep  = $os eq 'MSWin32' ? q{;} : q{:};
    my @dirs = map { split /\Q$sep\E/xms, $ENV{$_} // q{} } qw( LD_LIBRARY_PATH DYLD_LIBRARY_PATH );
    push @dirs, split /\Q$sep\E/xms, $ENV{PATH} // q{} if $os eq 'MSWin32';
    push @dirs, qw( /usr/local/lib /usr/lib /opt/homebrew/lib );
    return @dirs;
}

sub library_candidates {
    my ($os)    = @_;
    my @names   = library_names($os);
    my $root    = abs_path( File::Spec->catdir( dirname(__FILE__), ('..') x 5 ) );
    my @sources = (
        sub { return _alien_path() },
        sub {
            return _first_in(
                [   map {
                        File::Spec->catdir( $_, 'auto', 'share', 'dist', 'Math-RiceMath-CubicEos' )
                    } @INC
                ],
                \@names
            );
        },
        sub { return _checklib_path() },
        sub { return _first_in( [ _search_dirs( $os // $OSNAME ) ],                   \@names ) },
        sub { return _first_in( [ File::Spec->catdir( $root, 'target', 'release' ) ], \@names ) },
    );
    return @sources;
}

sub find_library {
    my ($os) = @_;
    $os //= $OSNAME;
    my @names = library_names($os);
    my ( $var, $value ) = _env_override();
    if ( defined $var ) {
        return $value if -f $value;
        _not_found("$var names a missing file: $value");
    }
    for my $source ( library_candidates($os) ) {
        my $path = $source->();
        return $path if defined $path && length $path;
    }
    return _not_found("no file named @names found");
}

sub _not_found {
    my ($why) = @_;
    my @names = library_names();
    Math::RiceMath::CubicEos::Error::LibraryNotFound->throw(
        kind_name => 'library_not_found',
        reason    => "library not found: $why. Set RICEMATH_CUBICEOS_LIB to the full path of "
            . "@names. Prebuilt archives: $RELEASES",
    );
    return;
}

sub ffi {
    return $FFI if $FFI;
    my $path = find_library();
    $FFI = FFI::Platypus->new( api => 2, lib => [$path] );
    return $FFI;
}

sub function {
    my ( $name, $kinds, $out, $is_f32 ) = @_;
    my $real  = $is_f32 ? 'float' : 'double';
    my @types = map { $_ eq 'r' ? $real : @{ $TYPE{$_} } } @{$kinds};
    my $class = __PACKAGE__;
    push @types,
          ( $out eq 'r' || $out eq 'pair' ) ? 'opaque'
        : $RECORD{$out}                     ? 'record(' . record_class( $out, $is_f32 ) . ')*'
        :                                     ();
    push @types, "record(${class}::Detail)*";
    return ffi()
        ->function( 'rm_cubiceos_' . $name . ( $is_f32 ? '_f32' : q{} ) => \@types => 'sint32' );
}

sub record_class {
    my ( $out, $is_f32 ) = @_;
    return __PACKAGE__ . "::$RECORD{$out}" . ( $is_f32 ? '32' : '64' );
}

sub kind_name {
    my ($code) = @_;
    return ffi()->function( rm_cubiceos_error_kind_name => ['sint32'] => 'string' )->call($code);
}

## no critic (Modules::ProhibitMultiplePackages) -- one record class per C struct
package Math::RiceMath::CubicEos::FFI::Detail;
use FFI::Platypus::Record;
record_layout_1(
    sint32        => 'code',
    uint32        => 'set',
    uint64        => 'expected',
    uint64        => 'found',
    uint64        => 'index',
    double        => 'expected_value',
    double        => 'found_value',
    'string(32)'  => 'field',
    'string(128)' => 'reason',
);

package Math::RiceMath::CubicEos::FFI::MixParams64;
use FFI::Platypus::Record;
record_layout_1( double => 'a', double => 'b', double => 'da_dt' );

package Math::RiceMath::CubicEos::FFI::MixParams32;
use FFI::Platypus::Record;
record_layout_1( float => 'a', float => 'b', float => 'da_dt' );

package Math::RiceMath::CubicEos::FFI::Roots64;
use FFI::Platypus::Record;
record_layout_1( uint64 => 'count', 'double[3]' => 'z' );

package Math::RiceMath::CubicEos::FFI::Roots32;
use FFI::Platypus::Record;
record_layout_1( uint64 => 'count', 'float[3]' => 'z', uint32 => 'pad' );

package Math::RiceMath::CubicEos::FFI::Flash64;
use FFI::Platypus::Record;
record_layout_1(
    double => 'v',
    double => 'z_liquid',
    double => 'z_vapor',
    sint32 => 'phase',
    uint32 => 'iterations'
);

package Math::RiceMath::CubicEos::FFI::Flash32;
use FFI::Platypus::Record;
record_layout_1(
    float  => 'v',
    float  => 'z_liquid',
    float  => 'z_vapor',
    sint32 => 'phase',
    uint32 => 'iterations'
);

1;

__END__

=head1 NAME

Math::RiceMath::CubicEos::FFI - Internal: the C library and its records

=head1 DESCRIPTION

Internal module. It finds the library (the path in C<RICEMATH_CUBICEOS_LIB>, then
Alien::RiceMath, the share directory, FFI::CheckLib, the system directories and
C<target/release> under the repository root; the file is C<.so>, C<.dylib> or
C<.dll>) and defines the records of the C structs. A missing
library throws C<Math::RiceMath::CubicEos::Error::LibraryNotFound>.

=cut
