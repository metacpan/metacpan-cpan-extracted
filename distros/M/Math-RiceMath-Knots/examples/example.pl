package main;
use strict;
use warnings;
use Carp                  qw(croak);
use Math::RiceMath::Knots qw(BraidWord braid_closure jones_polynomial
    knot_determinant fox_coloring_count is_alternating linking_number);

my $word  = BraidWord->new( 2, [ 1, 1, 1 ] );
my $pd    = braid_closure($word);
my $jones = jones_polynomial($pd);
printf "Jones (s=t^(1/2)): low=%d coeffs=%s\n", $jones->low_exponent,
    join q{,}, @{ $jones->coefficients };
printf "determinant: %s\n", knot_determinant($pd);
printf "Fox p=3: %s\n",     fox_coloring_count( $pd, 3 );
printf "alternating: %d\n", is_alternating($pd);

my $ok    = eval { linking_number( $pd, 0, 1 ); 1 };
my $error = $@;
if ( !$ok ) {
    croak $error if !ref($error) || !$error->isa('Math::RiceMath::Knots::Error::InvalidInput');
    printf "error: %s name=%s\n", $error->kind, $error->name;
}

1;
