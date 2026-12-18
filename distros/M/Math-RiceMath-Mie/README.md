# Math::RiceMath::Mie

This module calculates Mie scattering of light by a sphere.
It gives the efficiencies, the amplitudes, the phase function and the Mueller terms.
It calls the RiceMath C library through FFI::Platypus.

## Install

```sh
cpanm Math::RiceMath::Mie
```

The module needs the native C library.
Get a prebuilt archive from <https://github.com/ricemath/ricemath-mie/releases>.
Set `RICEMATH_MIE_LIB` to the path of the library file.

## Example

```perl
use Math::RiceMath::Mie qw(q_ext terms);
my $q = q_ext( 1.5, [ 1.5, 0.25 ] );
print "q_ext = $q\n";
```

See [docs/perl.md](https://github.com/ricemath/ricemath-mie/blob/HEAD/docs/perl.md) for the full guide.
