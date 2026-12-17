## no critic (Modules::ProhibitMultiplePackages) -- C records share this internal loader file.
package Math::RiceMath::Qmc::FFI;

package Math::RiceMath::Qmc::FFI::Detail;
use 5.020;
use strict;
use warnings;
use FFI::Platypus::Record;

sub initialize {
    return record_layout_1(
        qw(sint32 code uint32 set uint64 expected uint64 found uint64 index
            double expected_value double found_value string(32) field string(128) reason)
    );
}

package Math::RiceMath::Qmc::FFI::Fraction;
use FFI::Platypus::Record;

sub initialize {
    return record_layout_1(qw(uint64 num_lo uint64 num_hi uint64 den_lo uint64 den_hi));
}

package Math::RiceMath::Qmc::FFI::Table;
use FFI::Platypus::Record;

sub initialize {
    return record_layout_1( 'uint64[4097]' => '_storage' );
}

package Math::RiceMath::Qmc::FFI;
use Carp qw(croak);
use FFI::Platypus 2.00;
use FFI::Platypus::Buffer qw(scalar_to_buffer);
use File::Basename        qw(dirname);
use File::Spec;
use Math::RiceMath::Qmc::Error;
my $ffi;

sub library_names {
    my ($os) = @_;
    $os //= $^O;
    return ( 'ricemath_qmc_capi.dll', 'libricemath_qmc_capi.dll' ) if $os eq 'MSWin32';
    return ('libricemath_qmc_capi.dylib')                          if $os eq 'darwin';
    return ('libricemath_qmc_capi.so');
}

sub search_dirs {
    my ($os) = @_;
    $os //= $^O;
    my $separator = $os eq 'MSWin32' ? qr/;/xms : qr/:/xms;
    my @dirs      = grep { defined && length }
        map { split $separator, $_ // q{} }
        ( $ENV{LD_LIBRARY_PATH}, $ENV{DYLD_LIBRARY_PATH}, $os eq 'MSWin32' ? $ENV{PATH} : undef );
    return ( @dirs, qw(/usr/local/lib /usr/lib /opt/homebrew/lib) );
}

sub first_file {
    my ( $dirs, $names ) = @_;
    for my $dir ( @{$dirs} ) {
        for my $name ( @{$names} ) {
            my $path = File::Spec->catfile( $dir, $name );
            return $path if -f $path;
        }
    }
    return;
}

sub find_library {
    my ($os)  = @_;
    my @names = library_names($os);
    my $root  = dirname(
        dirname( dirname( dirname( dirname( dirname( File::Spec->rel2abs(__FILE__) ) ) ) ) ) );
    my $default = File::Spec->catfile( $root, 'target', 'release', $names[-1] );
    my $given   = $ENV{RICEMATH_QMC_LIB};
    if ( defined $given && length $given ) {
        return $given if -f $given;
        Math::RiceMath::Qmc::Error->library_not_found(
            "C library missing: RICEMATH_QMC_LIB ($given) is not a file; repository default ($default);"
                . ' prebuilt archives: https://github.com/ricemath/ricemath-qmc/releases' );
    }
    my $found;
    if ( eval { require Alien::RiceMath; 1 } ) {
        my @dirs = eval { Alien::RiceMath->dynamic_libs };
        ($found) = grep {-f} @dirs;
    }
    $found
        //= first_file(
        [ map { File::Spec->catdir( $_, 'auto', 'share', 'dist', 'Math-RiceMath-Qmc' ) } @INC ],
        \@names );
    if ( !$found && eval { require FFI::CheckLib; 1 } ) {
        $found = eval { FFI::CheckLib::find_lib( lib => 'ricemath_qmc_capi' ) };
    }
    $found //= first_file( [ search_dirs($os) ],                                 \@names );
    $found //= first_file( [ File::Spec->catdir( $root, 'target', 'release' ) ], \@names );
    return $found if $found;
    Math::RiceMath::Qmc::Error->library_not_found(
              "C library missing: set RICEMATH_QMC_LIB to $names[0]; repository default ($default);"
            . ' prebuilt archives: https://github.com/ricemath/ricemath-qmc/releases' );
    return;
}

sub library {
    my $path    = find_library();
    my $library = FFI::Platypus->new( api => 2 );
    $library->lib($path);
    Math::RiceMath::Qmc::FFI::Detail::initialize();
    Math::RiceMath::Qmc::FFI::Fraction::initialize();
    Math::RiceMath::Qmc::FFI::Table::initialize();
    $library->type( 'record(Math::RiceMath::Qmc::FFI::Detail)*'   => 'detail' );
    $library->type( 'record(Math::RiceMath::Qmc::FFI::Fraction)*' => 'fraction' );
    $library->type( 'record(Math::RiceMath::Qmc::FFI::Table)*'    => 'table' );
    return $library;
}
my %types   = ( u => 'uint64',   z => 'size_t', b => 'uint32', f => 'double', t => 'table' );
my %pack    = ( u => 'Q',        b => 'L', f => 'd' );
my %records = ( r => 'Fraction', t => 'Table' );

sub binding {
    my ( $class, $cname, $signature, $result, $single ) = @_;
    my @tokens = split /[ ]/xms, $signature;
    my %native = ( %types, f => $single ? 'float' : 'double' );
    my @abi;
    for my $token (@tokens) {
        my ( $name, $type ) = split /:/xms, $token;
        push @abi, $type =~ /\[\]/xms ? ( 'opaque', 'size_t' ) : $native{$type};
    }
    push @abi, $records{$result} ? lc $records{$result} : 'opaque' if $result ne 'void';
    my $function;
    return sub {
        $ffi      //= library();
        $function //= $ffi->function( $cname => [ @abi, 'detail' ] => 'sint32' );
        return invoke( $function, \@tokens, $result, $single, @_ );
    };
}

sub invoke {
    my ( $function, $tokens, $result, $single, @args ) = @_;
    croak 'Wrong argument count' if @args != @{$tokens};
    my ( @abi, @buffers, @copies );
    my %format = ( %pack, f => $single ? 'f' : 'd' );
    for my $index ( 0 .. $#args ) {
        my ( $name, $type ) = split /:/xms, $tokens->[$index];
        if ( $type !~ /\[\]/xms ) { push @abi, $args[$index]; next; }
        my $array = $args[$index];
        croak "$name must be an array reference" if ref $array ne 'ARRAY';
        my $fmt = $format{ substr $type, 0, 1 };
        push @buffers, pack "$fmt*", @{$array} ? @{$array} : (0);
        my ($pointer) = scalar_to_buffer( $buffers[-1] );
        push @abi, $pointer, scalar @{$array};
        push @copies, [ $array, $#buffers, $fmt ] if $name eq 'out' || $name eq 'work';
    }
    my $record_class = $records{$result};
    my $output
        = $record_class
        ? ( 'Math::RiceMath::Qmc::FFI::' . $record_class )->new
        : pack $format{ $result eq 'void' ? 'f' : $result }, 0;
    if ( $result ne 'void' ) {
        my ($pointer) = $record_class ? ($output) : scalar_to_buffer($output);
        push @abi, $pointer;
    }
    my $detail = Math::RiceMath::Qmc::FFI::Detail->new;
    my $status = $function->call( @abi, $detail );
    Math::RiceMath::Qmc::Error->throw($detail) if $status;
    for my $copy (@copies) {
        my ( $array, $index, $fmt ) = @{$copy};
        @{$array} = unpack "$fmt*", substr $buffers[$index], 0,
            scalar( @{$array} ) * length( pack $fmt, 0 );
    }
    return         if $result eq 'void';
    return $output if $record_class;
    return unpack $format{$result}, $output;
}
1;
__END__
=head1 NAME

Math::RiceMath::Qmc::FFI - Internal C ABI loader and records

=head1 DESCRIPTION

Searches RICEMATH_QMC_LIB first. Then checks optional Alien::RiceMath, installed
share directories, optional FFI::CheckLib, system paths and the repository build.
Uses .so on Linux, .dylib on macOS and .dll on Windows.
Detail and Fraction records follow the C header. binding creates a wrapper;
invoke owns buffers and a separate error detail for each call.

=head1 LICENSE

Copyright Kevin J. Rice. Licensed under MIT OR Apache-2.0.
=cut
