package PDL::ML::Quantize;

use 5.016;
use strict;
use warnings;
use Carp qw(croak);
use Exporter qw(import);
use PDL::LiteF;

our $VERSION = '0.012';
our @EXPORT_OK = qw(
  to_bf16 from_bf16
  to_fp16 from_fp16
  quantize_int8 dequantize_int8
  quantize_fp8_e4m3 dequantize_fp8_e4m3
  quantize_nvfp4 dequantize_nvfp4
  quantize_mxfp4 dequantize_mxfp4
  quantize_q4_0 dequantize_q4_0
  quantize_q8_0 dequantize_q8_0
);

# --- BF16 (IEEE 754 bfloat16: upper 16 bits of float32) ---
sub to_bf16 {
  my ($p) = @_;
  my $f = float($p)->sever;
  my @vals = $f->flat->list;
  my @u16;
  for my $v (@vals) {
    my $bits = unpack('L', pack('f', $v));
    # Round-to-nearest-even
    my $lsb = ($bits >> 16) & 1;
    $bits += 0x7FFF + $lsb;
    push @u16, ($bits >> 16) & 0xFFFF;
  }
  return ushort(\@u16)->reshape($f->dims);
}

sub from_bf16 {
  my ($u) = @_;
  my @u16 = ushort($u)->flat->list;
  my @f32 = map { unpack('f', pack('L', ($_ & 0xFFFF) << 16)) } @u16;
  return float(\@f32)->reshape($u->dims);
}

# --- FP16 (IEEE 754 binary16) ---
sub _f32_to_f16_bits {
  my ($v) = @_;
  my $b = unpack('L', pack('f', $v));
  my $sign = ($b >> 16) & 0x8000;
  my $exp  = (($b >> 23) & 0xFF) - 127 + 15;
  my $mant = $b & 0x007FFFFF;
  return $sign | 0x7E00 if (($b >> 23) & 0xFF) == 0xFF && $mant != 0; # NaN
  return $sign | 0x7C00 if $exp >= 31; # Inf / overflow
  return $sign          if $exp <= 0;  # Zero / underflow
  return $sign | ($exp << 10) | (($mant + 0x1000) >> 13);
}

sub _f16_bits_to_f32 {
  my ($h) = @_;
  my $sign = ($h & 0x8000) << 16;
  my $exp  = ($h >> 10) & 0x1F;
  my $mant = $h & 0x03FF;
  return unpack('f', pack('L', $sign)) if $exp == 0 && $mant == 0;
  if ($exp == 31) {
    return unpack('f', pack('L', $sign | 0x7F800000 | ($mant << 13)));
  }
  if ($exp == 0) {
    # subnormal
    my $val = ($mant / 1024.0) * (2.0 ** -14);
    return ($h & 0x8000) ? -$val : $val;
  }
  my $f32 = $sign | (($exp - 15 + 127) << 23) | ($mant << 13);
  return unpack('f', pack('L', $f32));
}

sub to_fp16 {
  my ($p) = @_;
  my $f = float($p)->sever;
  my @h = map { _f32_to_f16_bits($_) } $f->flat->list;
  return ushort(\@h)->reshape($f->dims);
}

sub from_fp16 {
  my ($u) = @_;
  my @f = map { _f16_bits_to_f32($_) } ushort($u)->flat->list;
  return float(\@f)->reshape($u->dims);
}

# --- Symmetric INT8 ---
sub quantize_int8 {
  my ($p) = @_;
  my $f = float($p);
  my $amax = $f->abs->max->sclr;
  my $scale = ($amax > 0) ? ($amax / 127.0) : 1.0;
  my $q = sbyte(($f / $scale)->rint->clip(-127, 127));
  return {
    format => 'int8',
    data   => $q,
    scale  => float($scale),
    shape  => [ $f->dims ],
  };
}

sub dequantize_int8 {
  my ($qt) = @_;
  return float($qt->{data}) * float($qt->{scale});
}

# --- FP8 E4M3 (1 sign, 4 exp bias=7, 3 mant, max=448.0) ---
sub _f32_to_fp8_e4m3 {
  my ($v) = @_;
  my $sign = $v < 0 ? 0x80 : 0;
  my $av = abs($v);
  return $sign if $av == 0;
  $av = 448.0 if $av > 448.0;
  my $exp = int(log($av) / log(2));
  my $biased = $exp + 7;
  if ($biased <= 0) {
    my $m = int($av / (2.0 ** -9) + 0.5);
    $m = 7 if $m > 7;
    return $sign | $m;
  }
  $biased = 15 if $biased > 15;
  my $m = int((($av / (2.0 ** $exp)) - 1.0) * 8.0 + 0.5);
  if ($m >= 8) { $m = 0; $biased++; }
  if ($biased > 15 || ($biased == 15 && $m > 6)) { $biased = 15; $m = 6; }
  return $sign | ($biased << 3) | ($m & 0x7);
}

sub _fp8_e4m3_to_f32 {
  my ($b) = @_;
  my $sign = ($b & 0x80) ? -1.0 : 1.0;
  my $exp  = ($b >> 3) & 0x0F;
  my $mant = $b & 0x07;
  return 0.0 if $exp == 0 && $mant == 0;
  if ($exp == 0) {
    return $sign * ($mant / 8.0) * (2.0 ** -6);
  }
  return $sign * (1.0 + $mant / 8.0) * (2.0 ** ($exp - 7));
}

sub quantize_fp8_e4m3 {
  my ($p) = @_;
  my $f = float($p);
  my $amax = $f->abs->max->sclr;
  my $scale = ($amax > 0) ? ($amax / 448.0) : 1.0;
  my @q = map { _f32_to_fp8_e4m3($_ / $scale) } $f->flat->list;
  return {
    format => 'fp8_e4m3',
    data   => byte(\@q)->reshape($f->dims),
    scale  => float($scale),
    shape  => [ $f->dims ],
  };
}

sub dequantize_fp8_e4m3 {
  my ($qt) = @_;
  my $scale = $qt->{scale}->sclr;
  my @f = map { _fp8_e4m3_to_f32($_) * $scale } $qt->{data}->flat->list;
  return float(\@f)->reshape(@{ $qt->{shape} });
}

# --- FP4 E2M1 table (shared by NVFP4 and MXFP4) ---
my @FP4_E2M1 = (0.0, 0.5, 1.0, 1.5, 2.0, 3.0, 4.0, 6.0);

sub _f32_to_fp4_e2m1 {
  my ($v) = @_;
  my $sign = $v < 0 ? 0x8 : 0;
  my $av = abs($v);
  my ($best_i, $best_d) = (0, 1e30);
  for my $i (0..7) {
    my $d = abs($av - $FP4_E2M1[$i]);
    if ($d < $best_d) { $best_d = $d; $best_i = $i; }
  }
  return $sign | $best_i;
}

sub _fp4_e2m1_to_f32 {
  my ($n) = @_;
  my $v = $FP4_E2M1[$n & 0x7];
  return ($n & 0x8) ? -$v : $v;
}

# --- NVFP4 (Blackwell / Thor: E2M1 nibbles + FP8 E4M3 per-16-elem scales + FP32 tensor scale) ---
sub quantize_nvfp4 {
  my ($p) = @_;
  my $f = float($p);
  my @vals = $f->flat->list;
  my $n = scalar @vals;
  my $blk = 16;
  my $global_amax = $f->abs->max->sclr;
  my $tensor_scale = ($global_amax > 0) ? ($global_amax / (6.0 * 448.0)) : 1.0;

  my (@packed, @block_scales);
  for (my $i = 0; $i < $n; $i += $blk) {
    my $end = ($i + $blk - 1 < $n) ? ($i + $blk - 1) : ($n - 1);
    my $bamax = 0;
    for my $j ($i .. $end) {
      my $av = abs($vals[$j]);
      $bamax = $av if $av > $bamax;
    }
    my $bscale_f = ($bamax > 0) ? ($bamax / (6.0 * $tensor_scale)) : 1.0;
    my $bscale_fp8 = _f32_to_fp8_e4m3($bscale_f);
    my $eff_scale = _fp8_e4m3_to_f32($bscale_fp8) * $tensor_scale;
    $eff_scale = 1.0 if $eff_scale == 0;
    push @block_scales, $bscale_fp8;

    for (my $j = $i; $j <= $end; $j += 2) {
      my $lo = _f32_to_fp4_e2m1($vals[$j] / $eff_scale);
      my $hi = ($j + 1 <= $end) ? _f32_to_fp4_e2m1($vals[$j + 1] / $eff_scale) : 0;
      push @packed, ($lo & 0xF) | (($hi & 0xF) << 4);
    }
  }
  return {
    format       => 'nvfp4',
    block_size   => $blk,
    data         => byte(\@packed),
    block_scales => byte(\@block_scales),
    tensor_scale => float($tensor_scale),
    nelem        => $n,
    shape        => [ $f->dims ],
  };
}

sub dequantize_nvfp4 {
  my ($qt) = @_;
  my @packed = $qt->{data}->list;
  my @bscales = $qt->{block_scales}->list;
  my $tscale = $qt->{tensor_scale}->sclr;
  my $blk = $qt->{block_size} || 16;
  my $n = $qt->{nelem};
  my @out;
  my $pidx = 0;
  for (my $b = 0; $b < @bscales; $b++) {
    my $eff = _fp8_e4m3_to_f32($bscales[$b]) * $tscale;
    for (my $k = 0; $k < $blk && @out < $n; $k += 2) {
      my $byte = $packed[$pidx++];
      push @out, _fp4_e2m1_to_f32($byte & 0xF) * $eff;
      push @out, _fp4_e2m1_to_f32(($byte >> 4) & 0xF) * $eff if @out < $n;
    }
  }
  return float(\@out)->reshape(@{ $qt->{shape} });
}

# --- MXFP4 (OCP Microscaling: E2M1 + E8M0 per-32-elem power-of-two scale) ---
sub quantize_mxfp4 {
  my ($p) = @_;
  my $f = float($p);
  my @vals = $f->flat->list;
  my $n = scalar @vals;
  my $blk = 32;
  my (@packed, @e8m0);
  for (my $i = 0; $i < $n; $i += $blk) {
    my $end = ($i + $blk - 1 < $n) ? ($i + $blk - 1) : ($n - 1);
    my $bamax = 0;
    for my $j ($i .. $end) {
      my $av = abs($vals[$j]);
      $bamax = $av if $av > $bamax;
    }
    my $exp = ($bamax > 0) ? int(log($bamax / 6.0) / log(2) + 0.999999) : 0;
    my $biased = $exp + 127;
    $biased = 0   if $biased < 0;
    $biased = 254 if $biased > 254;
    push @e8m0, $biased;
    my $eff = 2.0 ** ($biased - 127);
    for (my $j = $i; $j <= $end; $j += 2) {
      my $lo = _f32_to_fp4_e2m1($vals[$j] / $eff);
      my $hi = ($j + 1 <= $end) ? _f32_to_fp4_e2m1($vals[$j + 1] / $eff) : 0;
      push @packed, ($lo & 0xF) | (($hi & 0xF) << 4);
    }
  }
  return {
    format     => 'mxfp4',
    block_size => $blk,
    data       => byte(\@packed),
    scales     => byte(\@e8m0),
    nelem      => $n,
    shape      => [ $f->dims ],
  };
}

sub dequantize_mxfp4 {
  my ($qt) = @_;
  my @packed = $qt->{data}->list;
  my @e8m0 = $qt->{scales}->list;
  my $blk = $qt->{block_size} || 32;
  my $n = $qt->{nelem};
  my @out;
  my $pidx = 0;
  for (my $b = 0; $b < @e8m0; $b++) {
    my $eff = 2.0 ** ($e8m0[$b] - 127);
    for (my $k = 0; $k < $blk && @out < $n; $k += 2) {
      my $byte = $packed[$pidx++];
      push @out, _fp4_e2m1_to_f32($byte & 0xF) * $eff;
      push @out, _fp4_e2m1_to_f32(($byte >> 4) & 0xF) * $eff if @out < $n;
    }
  }
  return float(\@out)->reshape(@{ $qt->{shape} });
}

# --- GGML Q4_0 (32-elem block: FP16 scale + 16 packed 4-bit unsigned nibbles offset by 8) ---
sub quantize_q4_0 {
  my ($p) = @_;
  my $f = float($p);
  my @vals = $f->flat->list;
  my $n = scalar @vals;
  my $blk = 32;
  my (@packed, @scales);
  for (my $i = 0; $i < $n; $i += $blk) {
    my $end = ($i + $blk - 1 < $n) ? ($i + $blk - 1) : ($n - 1);
    my $bamax = 0;
    for my $j ($i .. $end) {
      my $av = abs($vals[$j]);
      $bamax = $av if $av > $bamax;
    }
    my $d = ($bamax > 0) ? ($bamax / 7.0) : 1.0;
    my $d16 = _f32_to_f16_bits($d);
    push @scales, $d16;
    my $eff = _f16_bits_to_f32($d16) || 1.0;
    for (my $j = $i; $j <= $end; $j += 2) {
      my $q0 = int($vals[$j] / $eff + ($vals[$j] >= 0 ? 0.5 : -0.5)) + 8;
      $q0 = 0 if $q0 < 0; $q0 = 15 if $q0 > 15;
      my $q1 = 8;
      if ($j + 1 <= $end) {
        $q1 = int($vals[$j + 1] / $eff + ($vals[$j + 1] >= 0 ? 0.5 : -0.5)) + 8;
        $q1 = 0 if $q1 < 0; $q1 = 15 if $q1 > 15;
      }
      push @packed, ($q0 & 0xF) | (($q1 & 0xF) << 4);
    }
  }
  return {
    format     => 'q4_0',
    block_size => $blk,
    data       => byte(\@packed),
    scales     => ushort(\@scales),
    nelem      => $n,
    shape      => [ $f->dims ],
  };
}

sub dequantize_q4_0 {
  my ($qt) = @_;
  my @packed = $qt->{data}->list;
  my @scales = $qt->{scales}->list;
  my $blk = $qt->{block_size} || 32;
  my $n = $qt->{nelem};
  my @out;
  my $pidx = 0;
  for (my $b = 0; $b < @scales; $b++) {
    my $eff = _f16_bits_to_f32($scales[$b]);
    for (my $k = 0; $k < $blk && @out < $n; $k += 2) {
      my $byte = $packed[$pidx++];
      push @out, (($byte & 0xF) - 8) * $eff;
      push @out, ((($byte >> 4) & 0xF) - 8) * $eff if @out < $n;
    }
  }
  return float(\@out)->reshape(@{ $qt->{shape} });
}

# --- GGML Q8_0 (32-elem block: FP16 scale + 32 int8 values) ---
sub quantize_q8_0 {
  my ($p) = @_;
  my $f = float($p);
  my @vals = $f->flat->list;
  my $n = scalar @vals;
  my $blk = 32;
  my (@qvals, @scales);
  for (my $i = 0; $i < $n; $i += $blk) {
    my $end = ($i + $blk - 1 < $n) ? ($i + $blk - 1) : ($n - 1);
    my $bamax = 0;
    for my $j ($i .. $end) {
      my $av = abs($vals[$j]);
      $bamax = $av if $av > $bamax;
    }
    my $d = ($bamax > 0) ? ($bamax / 127.0) : 1.0;
    my $d16 = _f32_to_f16_bits($d);
    push @scales, $d16;
    my $eff = _f16_bits_to_f32($d16) || 1.0;
    for my $j ($i .. $end) {
      my $q = int($vals[$j] / $eff + ($vals[$j] >= 0 ? 0.5 : -0.5));
      $q = -127 if $q < -127; $q = 127 if $q > 127;
      push @qvals, $q;
    }
  }
  return {
    format     => 'q8_0',
    block_size => $blk,
    data       => sbyte(\@qvals),
    scales     => ushort(\@scales),
    nelem      => $n,
    shape      => [ $f->dims ],
  };
}

sub dequantize_q8_0 {
  my ($qt) = @_;
  my @qvals = $qt->{data}->list;
  my @scales = $qt->{scales}->list;
  my $blk = $qt->{block_size} || 32;
  my $n = $qt->{nelem};
  my @out;
  my $idx = 0;
  for (my $b = 0; $b < @scales; $b++) {
    my $eff = _f16_bits_to_f32($scales[$b]);
    for (my $k = 0; $k < $blk && $idx < $n; $k++, $idx++) {
      push @out, $qvals[$idx] * $eff;
    }
  }
  return float(\@out)->reshape(@{ $qt->{shape} });
}

1;

__END__

=head1 NAME

PDL::ML::Quantize - Post-training quantization (BF16, FP16, FP8, NVFP4, MXFP4, INT8, Q4_0/Q8_0) for PDL ndarrays

=head1 SYNOPSIS

    use PDL;
    use PDL::ML::Quantize qw(
      to_bf16 from_bf16 to_fp16 from_fp16
      quantize_nvfp4 dequantize_nvfp4
      quantize_q4_0 dequantize_q4_0
    );

    my $w = grandom(float, 64, 32);
    my $nv = quantize_nvfp4($w);
    my $w_hat = dequantize_nvfp4($nv);

=head1 DESCRIPTION

C<PDL::ML::Quantize> implements post-training quantization and
dequantization for L<PDL> ndarrays across modern ML/LLM formats:
C<BF16>, C<FP16>, C<FP8 E4M3>, NVIDIA Blackwell C<NVFP4> (E2M1 with
FP8 E4M3 micro-block scales), OCP C<MXFP4> (E2M1 with E8M0 scales),
symmetric C<INT8>, and GGML C<Q4_0>/C<Q8_0>.

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 by Google LLC.
This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
