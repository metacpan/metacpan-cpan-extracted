# Math::RiceMath::EnergyBasic

This module calculates building energy values: balance point, degree days,
air change rates, wind and stack pressure, and simple thermal models.
It calls the `ricemath-energy-basic` C library through FFI::Platypus.

## Install

1. Download the prebuilt C archive from
   <https://github.com/ricemath/ricemath-energy-basic/releases>.
2. Unpack the archive.
3. Set `RICEMATH_ENERGYBASIC_LIB` to the full path of the shared library.
4. Run `cpanm Math::RiceMath::EnergyBasic`.

The library file is `libricemath_energy_basic_capi.so` on Linux,
`libricemath_energy_basic_capi.dylib` on macOS and
`ricemath_energy_basic_capi.dll` on Windows.

## Example

```perl
use strict;
use warnings;
use Math::RiceMath::EnergyBasic qw(balance_point);

print balance_point( 20, 200, 100 ), "\n";    # 18
```

## More

See `docs/perl.md` in the repository for all functions.

Licence: MIT OR Apache-2.0.
