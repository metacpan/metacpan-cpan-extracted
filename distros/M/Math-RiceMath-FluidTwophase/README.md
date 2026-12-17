# Math::RiceMath::FluidTwophase

Calculate gas-liquid void fractions, mixture properties, pressure gradients,
phase velocities, quality, and slip ratios through FFI::Platypus 2.00 or later.
Use Perl 5.20 or later with double-precision numbers.
Get the native C library from the [prebuilt archives](https://github.com/ricemath/ricemath-fluid-twophase/releases).
Set `RICEMATH_FLUIDTWOPHASE_LIB` to its full path (.so, .dylib, or .dll).
Install from CPAN when the release is available:
```sh
cpanm Math::RiceMath::FluidTwophase
```
```perl
use strict;
use warnings;
use Math::RiceMath::FluidTwophase qw(homogeneous_void_fraction);
my $phases = { rho_liquid => 1000, rho_gas => 1, mu_liquid => 0.001, mu_gas => 0.000018 };
printf "void fraction: %.6f\n", homogeneous_void_fraction(0.01, $phases);
```
See the [Perl guide](https://github.com/ricemath/ricemath-fluid-twophase/blob/HEAD/docs/perl.md).
Licensed under MIT OR Apache-2.0. See LICENSE.
