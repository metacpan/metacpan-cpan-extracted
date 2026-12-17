#!/usr/bin/perl
use strict;
use warnings;
use Math::RiceMath::Orthopoly qw(
    legendre_p chebyshev_t_with_derivative hermite_he_all gauss_legendre
    recurrence_coefficients
);

my $legendre = legendre_p( 3, 0.5 );
printf "legendre_p(3, 0.5) = %.6f\n", $legendre;

my $pair = chebyshev_t_with_derivative( 4, 0.5 );
printf "chebyshev_t_with_derivative(4, 0.5) = %.6f, %.6f\n", $pair->{value}, $pair->{derivative};

my @hermite = (0) x 4;
hermite_he_all( 2.0, \@hermite );
printf "hermite_he_all(2, 4) = %s\n", join q{ }, map { sprintf '%.1f', $_ } @hermite;

my @nodes   = (0) x 3;
my @weights = (0) x 3;
gauss_legendre( \@nodes, \@weights );
printf "gauss_legendre weight sum = %.6f\n", $weights[0] + $weights[1] + $weights[2];

my $coef = recurrence_coefficients( 'legendre', 2 );
printf "recurrence_coefficients(legendre, 2) beta = %.6f\n", $coef->{beta};

my $ok = eval { gauss_legendre( [ 0, 0, 0 ], [ 0, 0 ] ); 1 };
if ( !$ok ) {
    my $error = $@;
    if ( ref $error && $error->isa('Math::RiceMath::Orthopoly::Error::LengthMismatch') ) {
        printf "caught LengthMismatch on %s: found %d, expected %d\n",
            $error->field, $error->found, $error->expected;
    }
}
