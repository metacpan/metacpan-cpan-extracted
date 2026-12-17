# Math::RiceMath::Stability v0.1.2

Calculate elastic column loads, beam moments and plate buckling stresses.
Use consistent units.
Functions support double and single precision through FFI::Platypus.
Get a native C archive from [GitHub Releases](https://github.com/ricemath/ricemath-stability/releases).
Extract it. Set `RICEMATH_STABILITY_LIB` to the absolute path of its shared library.
Use `.so` on Linux, `.dylib` on macOS or `.dll` on Windows.
Install the Perl module with `cpanm Math::RiceMath::Stability`.

```perl
use 5.020;
use strict;
use warnings;
use Math::RiceMath::Stability qw(euler_load);
printf "critical load = %.1f N\n", euler_load(200_000, 1.0e6, 3000);
```

The example prints `critical load = 219324.5 N`.
See [the Perl guide](https://github.com/ricemath/ricemath-stability/blob/HEAD/docs/perl.md).
See `LICENSE` for the MIT OR Apache-2.0 terms.
