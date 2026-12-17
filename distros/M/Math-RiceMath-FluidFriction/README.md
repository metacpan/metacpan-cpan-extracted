# Math::RiceMath::FluidFriction

This module calculates the Darcy friction factor of pipe flow with more than 30
correlations (Colebrook, Haaland, Swamee-Jain and others). It also calculates
pressure drop. It binds the C library of ricemath-fluid-friction with
FFI::Platypus. Each function has an `_f32` twin for single precision.

## Install

```
cpanm Math::RiceMath::FluidFriction
```

The module needs the native C library. Download a prebuilt archive from
<https://github.com/ricemath/ricemath-fluid-friction/releases>. Then set
`RICEMATH_FLUID_FRICTION_LIB` to the full path of the library file
(`.so` on Linux, `.dylib` on macOS, `.dll` on Windows).

## Example

```perl
use strict;
use warnings;
use Math::RiceMath::FluidFriction qw(colebrook haaland_f32);

printf "colebrook: %.8f\n", colebrook( 1e5, 1e-4 );
printf "haaland_f32: %.8f\n", haaland_f32( 1e5, 1e-4 );
```

## More

See [docs/perl.md](https://github.com/ricemath/ricemath-fluid-friction/blob/HEAD/docs/perl.md).
The licence is MIT OR Apache-2.0.
