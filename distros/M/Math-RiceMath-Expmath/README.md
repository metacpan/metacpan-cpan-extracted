# Math::RiceMath::Expmath

This module calculates with continued fractions, Pade approximants, integer relations (PSLQ),
lattice reduction (LLL), quadratic irrationals and Pell equations, and best rational approximations.
It is the Perl port of the `ricemath-expmath` Rust crate. It has no run-time dependency.

## Install

```sh
cpanm Math::RiceMath::Expmath
```

## Example

```perl
use Math::RiceMath::Expmath qw(best_rational pell);

my ( $p, $q ) = best_rational( 0.75, 100 );
print "best_rational(0.75, 100) = $p/$q\n";

my ( $x, $y ) = pell(61);
print "pell(61) x=$x y=$y\n";
```

## Documentation

Read <https://github.com/ricemath/ricemath-expmath/blob/HEAD/docs/perl.md>.

## Licence

MIT or Apache-2.0, at your choice. See the file `LICENSE`.
