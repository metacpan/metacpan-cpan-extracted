# Math::RiceMath::Qmc

This module calculates quasi-Monte Carlo point sets and their discrepancy.
It binds the C library of ricemath-qmc with FFI::Platypus.

## Install

1. Get a prebuilt C archive from https://github.com/ricemath/ricemath-qmc/releases.
2. Unpack it. Set `RICEMATH_QMC_LIB` to the path of the shared library.
3. Run `cpanm Math::RiceMath::Qmc`.

## Example

```perl
use Math::RiceMath::Qmc qw(van_der_corput);
printf "%.6f\n", van_der_corput(3);
```

Read the full guide: https://github.com/ricemath/ricemath-qmc/blob/HEAD/docs/perl.md
