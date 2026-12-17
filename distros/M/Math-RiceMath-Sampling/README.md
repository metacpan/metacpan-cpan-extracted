# Math::RiceMath::Sampling

This module draws random numbers from many distributions.
It also does shuffles, alias tables, reservoir sampling and stratified designs.
It calls the ricemath-sampling C library through FFI::Platypus.

## Install

    cpanm Math::RiceMath::Sampling

The module needs the C library.
Get a prebuilt archive at <https://github.com/ricemath/ricemath-sampling/releases>.
Set `RICEMATH_SAMPLING_LIB` to the path of the library file.

## Example

    use Math::RiceMath::Sampling qw(uniform_open);
    printf "%.6f\n", uniform_open( 1 << 63 );

Read [docs/perl.md](https://github.com/ricemath/ricemath-sampling/blob/HEAD/docs/perl.md) for the full API.
