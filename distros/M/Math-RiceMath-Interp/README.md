# Math::RiceMath::Interp

This module calls the ricemath-interp C library.
It finds interpolation slopes (Akima, makima, PCHIP, cubic spline).
It also evaluates bilinear and bicubic grids.

## Install

Get a prebuilt C library from https://github.com/ricemath/ricemath-interp/releases.
Then run `cpanm Math::RiceMath::Interp`.
Set `RICEMATH_INTERP_LIB` to the path of the library file.

## Example

```perl
use Math::RiceMath::Interp qw(find_interval);
my $i = find_interval( [ 0, 1, 2, 3 ], 1.5 );
print "$i\n";
```

For more, see docs/perl.md in the repository.
