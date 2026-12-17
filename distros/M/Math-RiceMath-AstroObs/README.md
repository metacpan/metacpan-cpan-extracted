# Math::RiceMath::AstroObs

Calculate airmass, refraction, extinction, magnitudes, flux densities, camera exposure times,
plate scales and observer geometry from Perl. Angles are in radians.
The module needs Perl 5.20, FFI::Platypus 2.00 and the RiceMath C library.

Download and extract a native C archive from the [release page](https://github.com/ricemath/ricemath-astro-obs/releases).
Install the Perl module when it is available on CPAN:

```sh
cpanm Math::RiceMath::AstroObs
export RICEMATH_ASTRO_OBS_LIB=/absolute/path/libricemath_astro_obs_capi.so
```

Use `.so` on Linux, `.dylib` on macOS, or `.dll` on Windows. No native library is bundled.

```perl
use strict;
use warnings;
use Math::RiceMath::AstroObs qw(airmass_plane_parallel);
printf "Zenith airmass: %.1f\n", airmass_plane_parallel(0);
```

See the [Perl guide](https://github.com/ricemath/ricemath-astro-obs/blob/HEAD/docs/perl.md) for function details.
See `LICENSE` for the MIT OR Apache-2.0 terms.
