# Math::RiceMath::Gum

`Math::RiceMath::Gum` calculates measurement uncertainty. It follows the
JCGM 100 (GUM) method. It gives the combined standard uncertainty, the
sensitivity coefficients, the effective degrees of freedom, the coverage
factor and the Monte Carlo summary.

## Install

    cpanm Math::RiceMath::Gum

## Example

    use strict;
    use warnings;
    use Math::RiceMath::Gum qw(combined_standard_uncertainty);

    my $u = combined_standard_uncertainty( [ 3, 2 ], [ 0.1, 0.2 ] );
    print "$u\n";

The full guide is at
<https://github.com/ricemath/ricemath-gum/blob/HEAD/docs/perl.md>.

## Licence

MIT or Apache-2.0, at your choice.
