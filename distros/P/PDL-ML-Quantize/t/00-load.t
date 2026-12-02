use strict;
use warnings;
use Test::More;
use_ok('PDL::ML::Quantize', qw(to_bf16 from_bf16 quantize_nvfp4 dequantize_nvfp4));
done_testing;
