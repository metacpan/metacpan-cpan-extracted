use strict;
use warnings;
use Test::More;
use PDL::ML::Quantize;

my $nan = unpack('f', pack('L', 0x7FC00000));
my $inf = unpack('f', pack('L', 0x7F800000));
my $ninf = unpack('f', pack('L', 0xFF800000));

is(PDL::ML::Quantize::_f32_to_fp8_e4m3($nan),  0x7F, 'NaN encodes to 0x7F');
is(PDL::ML::Quantize::_f32_to_fp8_e4m3($inf),  0x7F, '+Inf encodes to 0x7F (e4m3fn NaN)');
is(PDL::ML::Quantize::_f32_to_fp8_e4m3($ninf), 0xFF, '-Inf encodes to 0xFF (e4m3fn -NaN)');

my $dec_pos_nan = PDL::ML::Quantize::_fp8_e4m3_to_f32(0x7F);
my $dec_neg_nan = PDL::ML::Quantize::_fp8_e4m3_to_f32(0xFF);
ok($dec_pos_nan != $dec_pos_nan, '0x7F decodes to NaN (not 480.0)');
ok($dec_neg_nan != $dec_neg_nan, '0xFF decodes to NaN (not -480.0)');

is(PDL::ML::Quantize::_f32_to_fp8_e4m3(448.0), 0x7E, 'max finite 448.0 encodes to 0x7E');
is(PDL::ML::Quantize::_fp8_e4m3_to_f32(0x7E),  448.0, '0x7E decodes to 448.0');

done_testing();
