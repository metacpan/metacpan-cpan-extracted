# Math::RiceMath::Dynamics

This module calculates structural dynamics results: free response, damping, Newmark integration, response spectra and modal combination. It calls the ricemath-dynamics C library through FFI::Platypus.

## Install

```
cpanm Math::RiceMath::Dynamics
```

The module needs the native C library. Download a prebuilt archive from https://github.com/ricemath/ricemath-dynamics/releases. Set `RICEMATH_DYNAMICS_LIB` to the path of the library file.

## Example

```perl
use Math::RiceMath::Dynamics qw(free_response);
my $r = free_response( { omega => 2, zeta => 0.05 }, 1, 0, 0.1 );
printf "u=%.6f\n", $r->{u};
```

See docs/perl.md in the repository for the full guide: https://github.com/ricemath/ricemath-dynamics/blob/HEAD/docs/perl.md

License: MIT OR Apache-2.0.
