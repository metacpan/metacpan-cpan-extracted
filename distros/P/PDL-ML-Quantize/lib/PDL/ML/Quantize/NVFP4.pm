package PDL::ML::Quantize::NVFP4;

use 5.016;
use strict;
use warnings;
use Carp qw(croak);
use Exporter 'import';
use PDL::LiteF;

our $VERSION = '0.015';

our @EXPORT_OK = qw(
    quantize_nvfp4
    dequantize_nvfp4
    nvfp4_tensor_scale
);

# Blackwell NVFP4 E2M1 positive codebook: {0, 0.5, 1.0, 1.5, 2.0, 3.0, 4.0, 6.0}
my $E2M1_MAX   = 6.0;
my $FP8_E4M3_MAX = 448.0;
my $BLOCK_SIZE = 16;

=head1 NAME

PDL::ML::Quantize::NVFP4 - Vectorized Blackwell NVFP4 (E2M1 + dual-level scaling) in PDL

=head1 DESCRIPTION

Implements NVIDIA Blackwell NVFP4 quantization with per-tensor FP32
macro-scaling, block-16 FP8-range micro-scales, E2M1 codebook mapping,
and 2-values-per-byte nibble packing using vectorized C<PDL> ops.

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
    my ($tensor, %opts) = @_;
    croak 'PDL ndarray required' unless defined $tensor && ref($tensor) && $tensor->isa('PDL');

    my @orig_dims = $tensor->dims;
    my $flat      = $tensor->float->flat;
    my $nelem     = $flat->nelem;
    croak 'non-empty PDL ndarray required' unless $nelem > 0;
    my $n_blocks  = int(($nelem + $BLOCK_SIZE - 1) / $BLOCK_SIZE);
    my $pad       = $n_blocks * $BLOCK_SIZE - $nelem;
    my $padded    = $pad > 0 ? $flat->append(zeroes(float, $pad)) : $flat;

    my $amax         = $opts{amax} // abs($padded)->max->sclr;
    my $tensor_scale = nvfp4_tensor_scale($amax);
    $tensor_scale    = 1e-12 if $tensor_scale < 1e-12;

    my $blocks      = $padded->reshape($BLOCK_SIZE, $n_blocks);
    my $blk_amax    = abs($blocks)->maximum; # (n_blocks)
    my $block_scale = ($blk_amax / ($E2M1_MAX * $tensor_scale))->clip(1e-6, $FP8_E4M3_MAX);
    my $eff_scale   = ($block_scale * $tensor_scale)->dummy(0, 1);

    my $scaled = $blocks / $eff_scale;
    my $sign   = ($scaled < 0)->byte << 3;
    my $mag    = _encode_e2m1_mag(abs($scaled));
    my $nibble = ($sign | $mag)->reshape($n_blocks * $BLOCK_SIZE);

    my $lo     = $nibble->slice('0:-1:2');
    my $hi     = $nibble->slice('1:-1:2');
    my $packed = ($lo | ($hi << 4))->sever;

    return {
        data         => $packed,
        block_scales => $block_scale->float->sever,
        tensor_scale => $tensor_scale,
        block_size   => $BLOCK_SIZE,
        orig_dims    => \@orig_dims,
        nelem        => $nelem,
    };
}

sub dequantize_nvfp4 {
    my ($qobj) = @_;
    my $packed       = $qobj->{data};
    my $block_scales = $qobj->{block_scales};
    my $tensor_scale = $qobj->{tensor_scale};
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
    my $out    = ($blocks * ($block_scales * $tensor_scale)->dummy(0, 1))->flat;
    $out = $out->slice([0, $nelem - 1])->sever if $out->nelem > $nelem;
    return $out->reshape(@$orig_dims)->sever;
}

1;
