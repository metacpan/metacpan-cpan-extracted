# Math::RiceMath::Orthopoly

Calculate Legendre, Chebyshev, Hermite, Laguerre, Gegenbauer and Jacobi polynomials, Gauss rules and recurrence coefficients through FFI::Platypus.
Install with `cpanm Math::RiceMath::Orthopoly`. Download the native C library from https://github.com/ricemath/ricemath-orthopoly/releases.
Set `RICEMATH_ORTHOPOLY_LIB` to the library file path before you load the module.

```perl
use strict;
use warnings;
use Math::RiceMath::Orthopoly qw(legendre_p);
printf "legendre_p(3, 0.5) = %.6f\n", legendre_p( 3, 0.5 );
```

See [docs/perl.md](https://github.com/ricemath/ricemath-orthopoly/blob/HEAD/docs/perl.md). Licence: MIT OR Apache-2.0.
