#!/usr/bin/perl
use 5.020;
use strict;
use warnings;

use Math::RiceMath::Special qw(erf gamma beta_inc student_t_cdf zeta erf_inv);

# Five typical calls of different functions, with fixed output.
printf "erf(0.5) = %.10f\n",            erf(0.5);
printf "gamma(5) = %.10f\n",            gamma(5);
printf "beta_inc(2, 3, 0.4) = %.10f\n", beta_inc( 2, 3, 0.4 );
printf "student_t_cdf(1, 1) = %.10f\n", student_t_cdf( 1, 1 );
printf "zeta(2) = %.10f\n",             zeta(2);

# An input outside the domain throws an object that tells the reason.
my $ok  = eval { erf_inv(2); 1 };
my $err = $@;
if ( !$ok && ref $err && $err->isa('Math::RiceMath::Special::Error::InvalidInput') ) {
    say 'caught: ',    ref $err;
    say 'kind_name: ', $err->kind_name;
}
