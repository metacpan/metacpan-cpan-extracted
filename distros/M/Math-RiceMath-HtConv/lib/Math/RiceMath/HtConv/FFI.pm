package Math::RiceMath::HtConv::FFI;
use 5.020;
use strict;
use warnings;
use Math::RiceMath::HtConv::Error ();
our $VERSION = 'v0.1.2';
my @KIND_CLASS
    = ( undef, 'InvalidInput', 'NoValue', 'OutOfRange', 'NullPointer', 'Panic', 'UnknownError', );

# Record layouts as the C header: detail is code, set, three u64, two doubles, field[32], reason[128].
my $DETAIL_PACK   = 'l L Q Q Q d d Z32 Z128';
my $DETAIL_SIZE   = 208;
my %ESTIMATE_PACK = ( 0 => [ 'd l', 16 ], 1 => [ 'f l', 8 ] );
my ( $ffi, %function );

sub library_path {
    require Math::RiceMath::HtConv;
    return Math::RiceMath::HtConv::library_path();
}

sub _throw_code {
    my ( $code, $detail_buffer ) = @_;
    my $kind = $code & 255;
    my $fn   = $function{kind_name}
        //= $ffi->function( rm_htconv_error_kind_name => ['sint32'] => 'string' );
    my ( undef, $mask, @rest ) = unpack $DETAIL_PACK, $detail_buffer;
    my ( $field, $reason ) = splice @rest, -2;
    my %args = (
        status    => $code,
        kind      => $kind,
        kind_name => $fn->($code),
        position  => ( $code >> 8 ) ? ( $code >> 8 ) - 1 : undef,
        field     => $field,
        reason    => $reason,
    );
    my $bit = 1;
    for my $name (qw(expected found index expected_value found_value)) {
        my $value = shift @rest;
        $args{$name} = $mask & $bit ? $value : undef;
        $bit <<= 1;
    }
    my $class = 'Math::RiceMath::HtConv::Error::' . ( $KIND_CLASS[$kind] // 'UnknownError' );
    return $class->throw(%args);
}

my %INTEGER_ARG
    = ( layout => 'sint32', heat_flow => 'sint32', assisting => 'sint32', rows => 'uint32' );

sub call_estimate {
    my ( $c_name, $is_f32, $arg_names, @args ) = @_;
    if ( !$ffi ) {

        # Loaded on first call, so the files compile where FFI::Platypus is absent.
        require FFI::Platypus;
        require FFI::Platypus::Buffer;
        $ffi = FFI::Platypus->new( api => 2, lib => library_path() );
    }
    my ( $layout, $size ) = @{ $ESTIMATE_PACK{ $is_f32 ? 1 : 0 } };
    my $out_buffer    = "\0" x $size;
    my $detail_buffer = "\0" x $DETAIL_SIZE;
    my ($out_ptr)     = FFI::Platypus::Buffer::scalar_to_buffer($out_buffer);
    my ($detail_ptr)  = FFI::Platypus::Buffer::scalar_to_buffer($detail_buffer);
    my $float         = $is_f32 ? 'float' : 'double';
    my $fn            = $function{$c_name}
        //= $ffi->function(
        $c_name => [ ( map { $INTEGER_ARG{$_} // $float } @{$arg_names} ), 'opaque', 'opaque' ] =>
            'sint32' );
    my $code = $fn->( @args, $out_ptr, $detail_ptr );
    _throw_code( $code, $detail_buffer ) if $code != 0;
    my ( $value, $out_of_range ) = unpack $layout, $out_buffer;
    return { value => $value, out_of_range => $out_of_range };
}
1;
__END__

=head1 NAME

Math::RiceMath::HtConv::FFI - Internal FFI::Platypus plumbing of Math::RiceMath::HtConv

C<library_path> resolves the native library through the main module loader.
C<call_estimate> uses caller-owned result and detail buffers laid out as the C
header structs, and throws on error.

=cut
