# Math::RiceMath::FluidFittings

This module calculates loss coefficients (K), pressure drops and flow
coefficients for pipe fittings, orifices, nozzles and venturi meters.
It binds the C library of ricemath-fluid-fittings with FFI::Platypus.

## Install

    cpanm Math::RiceMath::FluidFittings

The module needs the native C library.
Download a prebuilt archive from
https://github.com/ricemath/ricemath-fluid-fittings/releases.
Set `RICEMATH_FLUIDFITTINGS_LIB` to the full path of the library file.

## Example

    use Math::RiceMath::FluidFittings qw(cv_to_kv pressure_drop);
    printf "kv = %.6g\n", cv_to_kv(10);
    printf "dp = %.6g Pa\n", pressure_drop( 2, 1000, 3 );

See docs/perl.md in the repository for the full list of functions.
