package Math::RiceMath::Teos10::FFI;

use 5.020;
use strict;
use warnings;
use Carp                          qw(croak);
use Cwd                           qw(abs_path);
use File::Spec                    ();
use Math::RiceMath::Teos10::Error ();

our $VERSION = 'v0.1.2';

my $DETAIL = 'Math::RiceMath::Teos10::FFI::Detail';
my $ERROR  = 'Math::RiceMath::Teos10::Error';
my @CLASS  = ( q{}, qw(InvalidInput NoValue NoConvergence NullPointer Panic) );
my ( $ffi, $kind_name );

sub _repo_root {
    my $here = abs_path(__FILE__);
    my @dir  = File::Spec->splitdir( ( File::Spec->splitpath($here) )[1] );
    pop @dir while @dir && $dir[-1] eq q{};
    splice @dir, -5;
    return File::Spec->catdir(@dir);
}

sub library_names {
    my ($os) = @_;
    $os //= $^O;
    return qw(ricemath_teos10_capi.dll libricemath_teos10_capi.dll) if $os eq 'MSWin32';
    return 'libricemath_teos10_capi.dylib'                          if $os eq 'darwin';
    return 'libricemath_teos10_capi.so';
}

sub _first_file {
    my ( $dirs, $names ) = @_;
    for my $dir ( @{$dirs} ) {
        for my $name ( @{$names} ) {
            my $file = File::Spec->catfile( $dir, $name );
            return $file if -f $file;
        }
    }
    return;
}

sub _from_alien {
    my @libs = eval { require Alien::RiceMath; Alien::RiceMath->dynamic_libs };
    return ( grep { defined && -f } @libs )[0];
}

sub _from_share {
    my ($names) = @_;
    my @dirs = map { File::Spec->catdir( $_, qw(auto share dist Math-RiceMath-Teos10) ) }
        grep { !ref } @INC;
    return _first_file( \@dirs, $names );
}

sub _from_checklib {
    my $file
        = eval { require FFI::CheckLib; FFI::CheckLib::find_lib( lib => 'ricemath_teos10_capi' ) };
    return defined $file && -f $file ? $file : undef;
}

sub _from_system {
    my ($names) = @_;
    my $found = _from_checklib();
    return $found if defined $found;
    my @dirs;
    for my $var (qw(LD_LIBRARY_PATH DYLD_LIBRARY_PATH)) {
        push @dirs, split /:/xms, $ENV{$var} // q{};
    }
    push @dirs, split /;/xms, $ENV{PATH} // q{} if $^O eq 'MSWin32';
    push @dirs, qw(/usr/local/lib /usr/lib /opt/homebrew/lib);
    return _first_file( [ grep {length} @dirs ], $names );
}

sub _not_found {
    my ( $names, $detail ) = @_;
    my $file = join q{ or }, @{$names};
    "${ERROR}::LibraryNotFound"->throw(
        status    => 0,
        kind      => 0,
        kind_name => 'library_not_found',
        field     => 'RICEMATH_TEOS10_LIB',
        reason    => "$detail. Set RICEMATH_TEOS10_LIB to the file $file."
            . ' Prebuilt archives: https://github.com/ricemath/ricemath-teos10/releases',
        position => -1,
    );
    return;
}

sub library_path {
    my $env   = $ENV{RICEMATH_TEOS10_LIB};
    my @names = library_names();
    if ( defined $env && length $env ) {
        return $env if -f $env;
        return _not_found( \@names, "RICEMATH_TEOS10_LIB ($env) is not a library file" );
    }
    my $found = _from_alien() // _from_share( \@names ) // _from_system( \@names );
    $found //= _first_file( [ File::Spec->catdir( _repo_root(), 'target', 'release' ) ], \@names );
    return $found if defined $found;
    return _not_found( \@names, 'RICEMATH_TEOS10_LIB is unset and no library was found' );
}

sub ffi {
    return $ffi if $ffi;
    my $path = library_path();
    require FFI::Platypus;
    FFI::Platypus->VERSION('2.00');
    $DETAIL->layout;
    $ffi = FFI::Platypus->new( api => 2, lib => $path );
    $ffi->type( "record($DETAIL)*" => 'detail_t' );
    $kind_name = $ffi->function( rm_teos10_error_kind_name => ['sint32'] => 'string' );
    return $ffi;
}

sub new_detail { ffi(); return $DETAIL->new }

sub bind_function {
    my ( $c_name, $types, $out_type, $outputs ) = @_;
    $outputs //= 1;
    my $pointer = $outputs == 1 ? "$out_type*" : "${out_type}[$outputs]";
    my $function
        = ffi()->function( $c_name => [ @{$types}, $pointer, 'detail_t' ] => 'sint32' );
    return sub { return $function->call(@_) };
}

sub profile_sub {
    my ( $name, $suffix ) = @_;
    my $float    = $suffix ? 'float' : 'double';
    my $buoyancy = $name eq 'n_squared_profile';
    my $count    = 6;
    my @fields   = $buoyancy ? qw(sa ct p grav n2 p_mid) : qw(sa ct p tu rsubrho p_mid);
    return sub {
        croak "$name$suffix needs $count arguments (@fields)" if @_ != $count;
        my @args = @_;
        my $n    = ref $args[0] eq 'ARRAY' ? scalar @{ $args[0] } : 0;
        for my $i ( 0 .. 5 ) {
            next if $buoyancy && $i == 3;
            my $length = $i < 3 ? $n : $n - 1;
            next if ref $args[$i] eq 'ARRAY' && @{ $args[$i] } == $length && $n >= 2;
            "${ERROR}::InvalidInput"->throw(
                status    => 1 + 256 * ( $i + ( $i < 3 ? 1 : 2 ) ),
                kind      => 1,
                kind_name => 'invalid_input',
                field     => $fields[$i],
                position  => $i + ( $i < 3 ? 0 : 1 ),
                reason    => $n < 2 ? 'must contain at least two bottles'
                : $i < 3 ? 'length must equal sa length'
                : 'length must equal sa length minus one',
                map { $_ => 0 } qw(set expected found index expected_value found_value),
            );
        }
        my @types = (
            ("$float\[\]") x 3,
            'size_t',
            $buoyancy ? $float : "$float\[\]",
            ("$float\[\]") x 2, 'detail_t'
        );
        my $function = ffi()->function( "rm_teos10_$name$suffix" => \@types => 'sint32' );
        my $detail   = new_detail();

        # Platypus copies array arguments back, including f32 input rounding.
        my @input = map { [ @{$_} ] } @args[ 0 .. 2 ];
        my $code  = $function->call( @input, $n, @args[ 3 .. 5 ], $detail );
        check( $code, $detail );
        return;
    };
}

sub check {
    my ( $code, $detail ) = @_;
    return 1 if $code == 0;
    my $kind  = $code & 255;
    my $class = "${ERROR}::" . ( $CLASS[$kind] || 'UnknownError' );
    my %text  = map { $_ => ( $detail->$_ // q{} ) =~ s/\0.*//xmsr } qw(field reason);
    $class->throw(
        status    => $code,
        kind      => $kind,
        kind_name => $kind_name->call($code),
        position  => int( $code / 256 ) - 1,
        %text,
        map { $_ => $detail->$_ } qw(set expected found index expected_value found_value),
    );
    return;
}

package Math::RiceMath::Teos10::FFI::Detail;    ## no critic (Modules::ProhibitMultiplePackages) -- record class of the C detail struct

sub layout {
    require FFI::Platypus::Record;
    FFI::Platypus::Record->import('record_layout_1');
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
    return;
}

1;

__END__

=head1 NAME

Math::RiceMath::Teos10::FFI - internal FFI::Platypus plumbing of Math::RiceMath::Teos10

=head1 DESCRIPTION

Internal module. Finds the C library in this order: C<RICEMATH_TEOS10_LIB>, C<Alien::RiceMath>,
the installed share directory, C<FFI::CheckLib> with the system directories, then
C<target/release> under the repository root. The file name ends in C<.so>,
C<.dylib> or C<.dll> by platform. A missing library throws
C<Math::RiceMath::Teos10::Error::LibraryNotFound>. The module also turns a non-zero C
status into an exception.

=head1 LICENSE

MIT OR Apache-2.0 (c) Kevin J. Rice.

=cut
