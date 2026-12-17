# Math::RiceMath::HtConv

Calculate convection Nusselt numbers, friction factors, and geometry ratios. Requires Perl 5.20 and FFI::Platypus 2.00. Get a native C archive from https://github.com/ricemath/ricemath-ht-conv/releases. After the owner publishes the module, run `cpanm Math::RiceMath::HtConv`. Set `RICEMATH_HTCONV_LIB` to the full path of the native library. Use `.so` on Linux, `.dylib` on macOS, or `.dll` on Windows.

```perl
use v5.20;
use warnings;
use Math::RiceMath::HtConv qw(hausen_nusselt);
my $result = hausen_nusselt(1000, 1, 0.008);
printf "Nu = %.6f, range = %d\n", $result->{value}, $result->{out_of_range};
```

Read the API guide at https://github.com/ricemath/ricemath-ht-conv/blob/HEAD/docs/perl.md. The license is MIT OR Apache-2.0. See LICENSE.
