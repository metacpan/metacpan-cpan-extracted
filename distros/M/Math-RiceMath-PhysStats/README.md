# Math::RiceMath::PhysStats

Calculate Poisson probabilities, Gaussian tails, significances, and confidence limits.
The module uses FFI::Platypus and Perl 5.20 or later.

Install the Perl module with `cpanm Math::RiceMath::PhysStats`.
Get a [prebuilt C archive](https://github.com/ricemath/ricemath-phys-stats/releases).
Set `RICEMATH_PHYSSTATS_LIB` to the full path of its `.so`, `.dylib`, or `.dll` file.

```perl
use strict;
use warnings;
use Math::RiceMath::PhysStats qw(normal_sf poisson_pmf);
printf "normal_sf(3) = %.15g\n", normal_sf(3);
printf "poisson_pmf(10, 3.2) = %.15g\n", poisson_pmf(10, 3.2);
```

See the [Perl guide](https://github.com/ricemath/ricemath-phys-stats/blob/HEAD/docs/perl.md).
Licensed under MIT OR Apache-2.0. See `LICENSE`.
