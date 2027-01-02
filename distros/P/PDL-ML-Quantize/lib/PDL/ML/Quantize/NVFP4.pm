package PDL::ML::Quantize::NVFP4;

use 5.016;
use strict;
use warnings;
use Carp qw(croak);
use Exporter 'import';
use PDL::LiteF;
use PDL::ML::Quantize qw(to_fp8_e4m3);

our $VERSION = '0.017';

our @EXPORT_OK = qw(
    quantize_nvfp4
    dequantize_nvfp4
    nvfp4_tensor_scale
    quantize_nvfp4_modelopt
);

# Blackwell NVFP4 E2M1 positive codebook: {0, 0.5, 1.0, 1.5, 2.0, 3.0, 4.0, 6.0}
my $E2M1_MAX   = 6.0;
my $FP8_E4M3_MAX = 448.0;
my $BLOCK_SIZE = 16;

=head1 NAME

PDL::ML::Quantize::NVFP4 - Vectorized Blackwell NVFP4 (E2M1 + dual-level scaling) in PDL

=head1 DESCRIPTION

Implements NVIDIA Blackwell NVFP4 quantization with per-ndarray FP32
macro-scaling, block-16 FP8-range micro-scales, E2M1 codebook mapping,
and 2-values-per-byte nibble packing using vectorized C<PDL> ops.

=head1 FUNCTIONS

=head2 nvfp4_tensor_scale

=for ref

C<nvfp4_tensor_scale> in L<PDL::ML::Quantize::NVFP4> (Vectorized Blackwell NVFP4 (E2M1 + dual-level scaling) in PDL).

=head2 quantize_nvfp4

=for ref

C<quantize_nvfp4> in L<PDL::ML::Quantize::NVFP4> (Vectorized Blackwell NVFP4 (E2M1 + dual-level scaling) in PDL).

=head2 dequantize_nvfp4

=for ref

C<dequantize_nvfp4> in L<PDL::ML::Quantize::NVFP4> (Vectorized Blackwell NVFP4 (E2M1 + dual-level scaling) in PDL).

=head2 quantize_nvfp4_modelopt

=for ref

C<quantize_nvfp4_modelopt> in L<PDL::ML::Quantize::NVFP4> (Vectorized Blackwell NVFP4 (E2M1 + dual-level scaling) in PDL).

=cut

sub nvfp4_tensor_scale {
    my ($amax) = @_;
    return ($amax && $amax > 0) ? ($amax / ($E2M1_MAX * $FP8_E4M3_MAX)) : 1.0;
}

# Map non-negative float ndarray into E2M1 magnitude code 0..7
sub _encode_e2m1_mag {
    my ($a) = @_;
    my $code = zeroes(byte, $a->dims);
    $code += ($a >= 0.25);
    $code += ($a >= 0.75);
    $code += ($a >= 1.25);
    $code += ($a >= 1.75);
    $code += ($a >= 2.50);
    $code += ($a >= 3.50);
    $code += ($a >= 5.00);
    return $code;
}

my $E2M1_LUT = float([ 0.0, 0.5, 1.0, 1.5, 2.0, 3.0, 4.0, 6.0 ]);

sub quantize_nvfp4 {
    my ($ndarray, %opts) = @_;
    croak 'PDL ndarray required' unless defined $ndarray && ref($ndarray) && $ndarray->isa('PDL');

    my @orig_dims = $ndarray->dims;
    my $flat      = $ndarray->float->flat;
    my $nelem     = $flat->nelem;
    croak 'non-empty PDL ndarray required' unless $nelem > 0;
    my $n_blocks  = int(($nelem + $BLOCK_SIZE - 1) / $BLOCK_SIZE);
    my $pad       = $n_blocks * $BLOCK_SIZE - $nelem;
    my $padded    = $pad > 0 ? $flat->append(zeroes(float, $pad)) : $flat;

    my $amax         = $opts{amax} // abs($padded)->max->sclr;
    my $ndarray_scale = nvfp4_tensor_scale($amax);
    $ndarray_scale    = 1e-12 if $ndarray_scale < 1e-12;

    my $blocks      = $padded->reshape($BLOCK_SIZE, $n_blocks);
    my $blk_amax    = abs($blocks)->maximum; # (n_blocks)
    my $block_scale = ($blk_amax / ($E2M1_MAX * $ndarray_scale))->clip(1e-6, $FP8_E4M3_MAX);
    my $eff_scale   = ($block_scale * $ndarray_scale)->dummy(0, 1);

    my $scaled = $blocks / $eff_scale;
    my $sign   = ($scaled < 0)->byte << 3;
    my $mag    = _encode_e2m1_mag(abs($scaled));
    my $nibble = ($sign | $mag)->reshape($n_blocks * $BLOCK_SIZE);

    my $lo     = $nibble->slice('0:-1:2');
    my $hi     = $nibble->slice('1:-1:2');
    my $packed = ($lo | ($hi << 4))->sever;

    my %res = (
        data         => $packed,
        block_scales => $block_scale->float->sever,
        tensor_scale => $ndarray_scale,
        block_size   => $BLOCK_SIZE,
        orig_dims    => \@orig_dims,
        nelem        => $nelem,
    );
    if ($opts{fp8_scales}) {
        $res{block_scales_fp8} = to_fp8_e4m3($block_scale);
    }
    return \%res;
}

sub dequantize_nvfp4 {
    my ($qobj) = @_;
    my $packed       = $qobj->{data};
    my $block_scales = $qobj->{block_scales};
    my $ndarray_scale = $qobj->{tensor_scale};
    my $nelem        = $qobj->{nelem};
    my $orig_dims    = $qobj->{orig_dims};
    my $n_blocks     = $block_scales->nelem;

    my $lo = $packed & 0x0F;
    my $hi = ($packed >> 4) & 0x0F;
    my $nibbles = PDL::cat($lo, $hi)->mv(1, 0)->flat;

    my $sign = (($nibbles & 0x08) != 0);
    my $mag  = ($nibbles & 0x07)->long;
    my $vals = $E2M1_LUT->index($mag)->copy;
    $vals->where($sign) *= -1.0;

    my $blocks = $vals->reshape($BLOCK_SIZE, $n_blocks);
    my $out    = ($blocks * ($block_scales * $ndarray_scale)->dummy(0, 1))->flat;
    $out = $out->slice([0, $nelem - 1])->sever if $out->nelem > $nelem;
    return $out->reshape(@$orig_dims)->sever;
}

# ModelOpt NVFP4 checkpoint layout for 2D weight PDL (K, N) (C row-major [N, K]):
# - weight:         U8      PDL (K/2, N)  (C [N, K/2])
# - weight_scale:   F8_E4M3 PDL (K/16, N) (C [N, K/16])
# - weight_scale_2: F32     PDL scalar    (C [])
sub quantize_nvfp4_modelopt {
    my ($w, %opts) = @_;
    croak '2D weight ndarray (in_features, out_features) required'
        unless defined $w && ref($w) && $w->isa('PDL') && $w->ndims == 2;
    my ($in_f, $out_f) = $w->dims;
    croak "in_features ($in_f) must be divisible by $BLOCK_SIZE for ModelOpt NVFP4"
        if ($in_f % $BLOCK_SIZE) != 0;

    my $q = quantize_nvfp4($w, %opts, fp8_scales => 1);
    my $n_blk_in = int($in_f / $BLOCK_SIZE);
    my $weight   = $q->{data}->reshape(int($in_f / 2), $out_f)->byte->sever;
    my $wscale   = $q->{block_scales_fp8}->reshape($n_blk_in, $out_f)->byte->sever;
    $wscale->sethdr({ logical_dtype => 'fp8_e4m3' });
    my $wscale2  = float($q->{tensor_scale});

    return {
        weight         => $weight,
        weight_scale   => $wscale,
        weight_scale_2 => $wscale2,
        block_size     => $BLOCK_SIZE,
        in_features    => $in_f,
        out_features   => $out_f,
    };
}

1;
