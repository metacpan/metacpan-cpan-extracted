# Math::RiceMath::Conv

Math::RiceMath::Conv calculates discrete convolution, correlation, FFT convolution
and Wiener deconvolution. It calls a native C library through FFI::Platypus.

## Install

1. Get a prebuilt C archive from <https://github.com/ricemath/ricemath-conv/releases>.
2. Run `cpanm Math::RiceMath::Conv`.
3. Set `RICEMATH_CONV_LIB` to the path of the native library.
   The names are `libricemath_conv_capi.so` (Linux), `libricemath_conv_capi.dylib` (macOS)
   and `ricemath_conv_capi.dll` (Windows).

## Example

```perl
use Math::RiceMath::Conv qw(output_len convolve);

my @x = ( 1, 2, 3 );
my @k = ( 0, 1, 0.5 );
my @out = (0) x output_len( scalar @x, scalar @k, 0 );
my $count = convolve( \@x, \@k, 0, \@out );
print "@out[0 .. $count - 1]\n";
```

See [docs/perl.md](https://github.com/ricemath/ricemath-conv/blob/HEAD/docs/perl.md).

License: MIT OR Apache-2.0.
