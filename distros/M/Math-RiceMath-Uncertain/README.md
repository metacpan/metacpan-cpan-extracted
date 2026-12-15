# Math::RiceMath::Uncertain

This module calculates with uncertain numbers.
Each number has a nominal value and a standard deviation.
The module carries the error through each operation.

## Install

    cpanm Math::RiceMath::Uncertain

## Example

    use Math::RiceMath::Uncertain qw(Uncertain erf);
    my $x = Uncertain()->new( 2, 0.5 );
    printf "x: nominal=%.1f std_dev=%.1f\n", $x->nominal(), $x->std_dev();
    printf "erf(x): nominal=%.4f\n", erf($x)->nominal();

## Documentation

See https://github.com/ricemath/ricemath-uncertain/blob/HEAD/docs/perl.md

## Licence

MIT or Apache-2.0, at your option.
