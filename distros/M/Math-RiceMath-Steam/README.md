# Math::RiceMath::Steam

This module calculates the properties of water and steam (IAPWS-IF97) through
the ricemath-steam C library.

## Install

Get a prebuilt C archive from <https://github.com/ricemath/ricemath-steam/releases>.
Then install the module:

    cpanm Math::RiceMath::Steam

Set `RICEMATH_STEAM_LIB` to the full path of the shared library.
The file is `libricemath_steam_capi.so` on Linux, `libricemath_steam_capi.dylib` on macOS
and `ricemath_steam_capi.dll` on Windows.

## Example

    use Math::RiceMath::Steam qw(saturation_pressure);
    printf "%.6f MPa\n", saturation_pressure(373.15);

See `docs/perl.md` in the repository for the full guide.

## Licence

MIT OR Apache-2.0.
