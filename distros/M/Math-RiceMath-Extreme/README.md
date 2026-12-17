# Math::RiceMath::Extreme

This Perl module calculates GEV and GPD probabilities, quantiles, moments, fits,
and return levels. It needs Perl 5.20 and FFI::Platypus 2.00 or newer.
Get the C library from [GitHub Releases](https://github.com/ricemath/ricemath-extreme/releases).
Set `RICEMATH_EXTREME_LIB` to the full shared library path (`.so`, `.dylib`, or `.dll`).
After the CPAN release, install with `cpanm Math::RiceMath::Extreme`.
```perl
use strict;
use warnings;
use Math::RiceMath::Extreme qw(gev_cdf);
printf "CDF: %.6f\n", gev_cdf(0, 0, 1, 0);
```
See [the Perl guide](https://github.com/ricemath/ricemath-extreme/blob/HEAD/docs/perl.md).
