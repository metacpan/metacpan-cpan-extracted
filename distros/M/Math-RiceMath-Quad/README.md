# Math::RiceMath::Quad

This module calculates numerical integrals. It binds the ricemath-quad C library through FFI::Platypus.

Install the module with `cpanm Math::RiceMath::Quad`.

The module needs the native C library. Get a prebuilt archive at
<https://github.com/ricemath/ricemath-quad/releases>.
Set `RICEMATH_QUAD_LIB` to the path of the library file.

```perl
use strict;
use warnings;
use Math::RiceMath::Quad qw(gauss_legendre);
print gauss_legendre( sub { $_[0] ** 2 }, 0, 1, 8 ), "\n";
```

See [docs/perl.md](https://github.com/ricemath/ricemath-quad/blob/HEAD/docs/perl.md) for the full guide.

License: MIT OR Apache-2.0.
