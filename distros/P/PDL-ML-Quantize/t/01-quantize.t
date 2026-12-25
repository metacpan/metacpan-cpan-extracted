use strict;
use warnings;
use Test::More;
use PDL::LiteF;

sub is_pdl {
  my ($got, $exp, $opts) = @_;
  my $atol = $opts->{atol} // 1e-6;
  my $name = $opts->{test_name} // 'ndarrays match';
  ok(all(abs($got - $exp) <= $atol), $name);
}
use PDL::ML::Quantize qw(
  to_bf16 from_bf16 to_fp16 from_fp16
  quantize_int8 dequantize_int8
  quantize_fp8_e4m3 dequantize_fp8_e4m3
  quantize_nvfp4 dequantize_nvfp4
  quantize_mxfp4 dequantize_mxfp4
  quantize_q4_0 dequantize_q4_0
  quantize_q8_0 dequantize_q8_0
);

my $x = float([
  [ -3.5, -1.25, -0.5, 0.0, 0.25, 1.0, 2.5, 5.75 ],
  [ -4.0, -2.0,  -0.1, 0.5, 1.5,  3.0, 4.5, 6.0  ],
]);

subtest 'BF16 and FP16 round-trips' => sub {
  my $bf = to_bf16($x);
  is $bf->type, ushort, 'to_bf16 returns ushort';
  is_pdl from_bf16($bf), $x, { atol => 0.05, test_name => 'BF16 round-trip' };

  my $fp = to_fp16($x);
  is $fp->type, ushort, 'to_fp16 returns ushort';
  is_pdl from_fp16($fp), $x, { atol => 0.01, test_name => 'FP16 round-trip' };

  # Exact IEEE 754 binary16 RTNE, mantissa carry-out, overflow, and subnormals
  my @cases = (
    [ unpack('f', pack('L', 0x3FFFFFFF)), 0x4000, '1.9999999 carries out to 2.0 (odd exp)' ],
    [ unpack('f', pack('L', 0xBFFFFFFF)), 0xC000, '-1.9999999 carries out to -2.0' ],
    [ unpack('f', pack('L', 0x477FE000)), 0x7BFF, '65504.0 is max finite FP16' ],
    [ unpack('f', pack('L', 0x477FF000)), 0x7C00, '65520.0 overflows via carry to +Inf' ],
    [ unpack('f', pack('L', 0x3F801000)), 0x3C00, 'RTNE tie-to-even (1 + 2^-11 -> 1.0)' ],
    [ unpack('f', pack('L', 0x3F803000)), 0x3C02, 'RTNE tie-to-even (1 + 3*2^-11 -> 0x3C02)' ],
    [ 2.0 ** -15,                         0x0200, 'subnormal 2^-15 -> 0x0200' ],
    [ 2.0 ** -24,                         0x0001, 'smallest subnormal 2^-24 -> 0x0001' ],
    [ unpack('f', pack('L', 0x80000000)), 0x8000, 'negative zero -> 0x8000' ],
  );
  for my $c (@cases) {
    my ($val, $exp_bits, $label) = @$c;
    my $got = to_fp16(float([$val]))->at(0);
    is sprintf('0x%04X', $got), sprintf('0x%04X', $exp_bits), $label;
  }
};

subtest 'INT8 and FP8 E4M3 round-trips' => sub {
  my $q8 = quantize_int8($x);
  is $q8->{format}, 'int8', 'int8 format tag';
  is_pdl dequantize_int8($q8), $x, { atol => 0.06, test_name => 'INT8 round-trip' };

  my $f8 = quantize_fp8_e4m3($x);
  is $f8->{format}, 'fp8_e4m3', 'fp8_e4m3 format tag';
  is_pdl dequantize_fp8_e4m3($f8), $x, { atol => 0.3, test_name => 'FP8 E4M3 round-trip' };
};

subtest 'NVFP4 and MXFP4 round-trips' => sub {
  my $nv = quantize_nvfp4($x);
  is $nv->{format}, 'nvfp4', 'nvfp4 format tag';
  is $nv->{data}->nelem, 8, '16 elements packed into 8 bytes';
  is_pdl dequantize_nvfp4($nv), $x, { atol => 0.6, test_name => 'NVFP4 round-trip' };

  my $mx = quantize_mxfp4($x);
  is $mx->{format}, 'mxfp4', 'mxfp4 format tag';
  is_pdl dequantize_mxfp4($mx), $x, { atol => 0.8, test_name => 'MXFP4 round-trip' };
};

subtest 'GGML Q4_0 and Q8_0 round-trips' => sub {
  my $q4 = quantize_q4_0($x);
  is $q4->{format}, 'q4_0', 'q4_0 format tag';
  is_pdl dequantize_q4_0($q4), $x, { atol => 0.6, test_name => 'Q4_0 round-trip' };

  my $q8 = quantize_q8_0($x);
  is $q8->{format}, 'q8_0', 'q8_0 format tag';
  is_pdl dequantize_q8_0($q8), $x, { atol => 0.06, test_name => 'Q8_0 round-trip' };
};

done_testing;
