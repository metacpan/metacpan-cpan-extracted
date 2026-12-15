# Math::RiceMath::FiniteMath

This module calculates finite mathematics: annuities, loan payments,
amortization schedules, depreciation, interest rates and absorbing Markov chains.
It is pure Perl and has no runtime dependency outside the Perl core.

## Install

    cpanm Math::RiceMath::FiniteMath

## Example

    use Math::RiceMath::FiniteMath qw(pmt);
    my $end     = Math::RiceMath::FiniteMath::When->end;
    my $payment = pmt( 0.05 / 12, 360, 200_000, 0, $end );
    printf "payment: %.2f\n", $payment;

## Documents

See <https://github.com/ricemath/ricemath-finite-math/blob/HEAD/docs/perl.md>.

## Licence

MIT or Apache-2.0, at your choice.
