package main;
use strict;
use warnings;
use Carp                             qw(croak);
use Math::RiceMath::Padic::Convert   qw(from_rational);
use Math::RiceMath::Padic::Expansion qw(digits to_rational);
use Math::RiceMath::Padic::Valuation qw(valuation);
use Math::RiceMath::Padic::Hensel    qw(hensel_lift);

my $x = from_rational( 5, 1, 3, 4 );
printf "1/3 in Q_5: valuation=%d unit=%d precision=%d\n", $x->valuation, $x->unit, $x->precision;
my @digits = (0) x $x->precision;
digits( $x, \@digits );
printf "digits (lowest first): %s\n", join q{ }, @digits;
my ( $num, $den ) = to_rational($x);
printf "reconstructed: %s/%s\n", $num, $den;
printf "v_5(250): %d\n", valuation( 5, 250 );
my $root = hensel_lift( 5, [ -1, 0, 1 ], 1, 4 );
printf "lift of x^2 - 1: unit=%d precision=%d\n", $root->unit, $root->precision;

my $succeeded = eval { valuation( 5, 0 ); 1 };
my $error     = $@;
if ( !$succeeded && ref $error && $error->isa('Math::RiceMath::Padic::Error::NoValue') ) {
    printf "caught: %s\n", $error->kind;
}
else {
    croak 'expected a NoValue error';
}

1;
