# Math::RiceMath::EllipticModular

This module calculates elliptic functions and modular functions in pure Perl.
It covers complete and incomplete elliptic integrals, Jacobi functions, the nome,
theta functions, the eta function, Eisenstein series, the Klein j invariant and
Weierstrass functions.
It needs no module outside the Perl core.

## Install

    cpanm Math::RiceMath::EllipticModular

## Example

    use Math::RiceMath::EllipticModular qw(ellipk);
    printf "%.15f\n", ellipk(0.5);

## Documentation

Read the guide at
<https://github.com/ricemath/ricemath-elliptic-modular/blob/HEAD/docs/perl.md>.

## Licence

MIT or Apache-2.0, at your choice. See the file LICENSE.
