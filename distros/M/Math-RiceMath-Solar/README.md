# Math::RiceMath::Solar

This module calculates solar position, air mass, irradiance, module temperature,
incidence angle and tracker geometry. It calls the RiceMath C library through FFI::Platypus.

## Install

    cpanm Math::RiceMath::Solar

The module needs the native C library. Get a prebuilt archive from
<https://github.com/ricemath/ricemath-solar/releases>.
Set `RICEMATH_SOLAR_LIB` to the full path of the library file.

## Example

    use Math::RiceMath::Solar qw(relative_air_mass);
    print relative_air_mass(60), "\n";

See [docs/perl.md](https://github.com/ricemath/ricemath-solar/blob/HEAD/docs/perl.md).

Licence: MIT OR Apache-2.0.
