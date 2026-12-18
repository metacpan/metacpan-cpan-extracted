# Math::RiceMath::Teos10

Math::RiceMath::Teos10 calculates TEOS-10 seawater and ice properties.
It binds the ricemath-teos10 C library through FFI::Platypus.

## Install

```sh
cpanm Math::RiceMath::Teos10
```

The module needs the C library. Download a prebuilt archive from
<https://github.com/ricemath/ricemath-teos10/releases>.
Then set `RICEMATH_TEOS10_LIB` to the library file.
The file is `libricemath_teos10_capi.so` on Linux,
`libricemath_teos10_capi.dylib` on macOS and `ricemath_teos10_capi.dll` on Windows.

```sh
export RICEMATH_TEOS10_LIB=/path/to/libricemath_teos10_capi.so
```

## Example

```perl
use 5.020;
use strict;
use warnings;
use Math::RiceMath::Teos10 qw(sa_from_sp rho_t);

my $sa = sa_from_sp( 35, 0 );
printf "Density: %.6f kg/m^3\n", rho_t( $sa, 10, 1000 );
```

## More

See [docs/perl.md](https://github.com/ricemath/ricemath-teos10/blob/HEAD/docs/perl.md).

Licence: MIT OR Apache-2.0.
