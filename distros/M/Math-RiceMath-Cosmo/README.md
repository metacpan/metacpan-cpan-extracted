# Math::RiceMath::Cosmo

This module calculates cosmology quantities: distances, ages, volumes, growth
and density parameters. It binds the ricemath C library with FFI::Platypus.

## Install

1. Get the prebuilt C archive from <https://github.com/ricemath/ricemath-cosmo/releases>.
2. Put the shared library in a known place.
3. Set `RICEMATH_COSMO_LIB` to the path of the library.
4. Run `cpanm Math::RiceMath::Cosmo`.

The library file is `libricemath_cosmo_capi.so` on Linux,
`libricemath_cosmo_capi.dylib` on macOS and `ricemath_cosmo_capi.dll` on Windows.

## Example

```perl
use strict;
use warnings;
use Math::RiceMath::Cosmo qw(luminosity_distance age);

my $c = { h0 => 70, om0 => 0.3 };
printf "%.3f Mpc\n", luminosity_distance( $c, 0.5 );
printf "%.3f Gyr\n", age( $c, 0 );
```

See [docs/perl.md](https://github.com/ricemath/ricemath-cosmo/blob/HEAD/docs/perl.md)
for the full API.

## License

MIT OR Apache-2.0.
