# Math::RiceMath::Combustion

This module calculates ideal-gas combustion thermochemistry.
It finds equilibrium states, flame temperatures, detonation states and rocket performance.
It calls the ricemath-combustion C library through FFI::Platypus.

## Install

Get the prebuilt C archive from <https://github.com/ricemath/ricemath-combustion/releases>.
Then install the module:

    cpanm Math::RiceMath::Combustion

Set `RICEMATH_COMBUSTION_LIB` to the path of the native library.
Use `libricemath_combustion_capi.so` on Linux, `libricemath_combustion_capi.dylib` on macOS
and `ricemath_combustion_capi.dll` on Windows.

## Example

    use strict;
    use warnings;
    use Math::RiceMath::Combustion qw(cj_detonation);
    my $state = cj_detonation( 1.4, 2 );
    print join( q{,}, sort keys %{$state} ), "\n";

## Documents

See [docs/perl.md](https://github.com/ricemath/ricemath-combustion/blob/HEAD/docs/perl.md).
