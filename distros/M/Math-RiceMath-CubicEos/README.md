# Math::RiceMath::CubicEos

This module calculates cubic equations of state: Soave-Redlich-Kwong,
Peng-Robinson and related families. It gives alpha functions, mixture
parameters, compressibility roots, residual properties, fugacity,
saturation, stability and flash results.

The module calls a native C library through FFI::Platypus.
Prebuilt C archives are at <https://github.com/ricemath/ricemath-cubic-eos/releases>.

## Install

    cpanm Math::RiceMath::CubicEos

Set `RICEMATH_CUBICEOS_LIB` to the full path of the native library.
The file is `libricemath_cubic_eos_capi.so` on Linux,
`libricemath_cubic_eos_capi.dylib` on macOS and
`ricemath_cubic_eos_capi.dll` on Windows.

## Example

    use strict;
    use warnings;
    use Math::RiceMath::CubicEos qw( omega_a );

    printf "omega_a PR: %.4f\n", omega_a(2);

Run it with `RICEMATH_CUBICEOS_LIB` set.

## More

See [docs/perl.md](https://github.com/ricemath/ricemath-cubic-eos/blob/HEAD/docs/perl.md).
Licence: MIT OR Apache-2.0.
