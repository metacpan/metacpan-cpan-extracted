# Math::RiceMath::Activity

This module calculates activity coefficients and excess Gibbs energy.
It covers the UNIFAC, UNIQUAC, Wilson, NRTL, Margules, van Laar and regular solution models.
It calls the ricemath C library through FFI::Platypus.

## Install

Get the prebuilt C archive from <https://github.com/ricemath/ricemath-activity/releases>.
Then install the module:

    cpanm Math::RiceMath::Activity

Set `RICEMATH_ACTIVITY_LIB` to the path of the native library.
The file is `libricemath_activity_capi.so` on Linux, `libricemath_activity_capi.dylib` on macOS
and `ricemath_activity_capi.dll` on Windows.

## Example

    use strict;
    use warnings;
    use Math::RiceMath::Activity qw(margules_ln_gamma);

    my $ln_gamma = margules_ln_gamma( 1.0, 1.5, 0.4 );
    printf "margules ln gamma: %.6f %.6f\n", @{$ln_gamma};

## Documentation

See [docs/perl.md](https://github.com/ricemath/ricemath-activity/blob/HEAD/docs/perl.md).

The licence is MIT OR Apache-2.0.
