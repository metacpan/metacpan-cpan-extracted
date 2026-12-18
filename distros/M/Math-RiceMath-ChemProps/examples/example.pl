package main;

use strict;
use warnings;

use Carp                      qw(croak);
use Math::RiceMath::ChemProps qw(
    antoine_pressure dippr_100 group_sum rackett_volume nasa7_cp_r
);

# Invented inputs illustrate the API; they are not property data for a fluid.
printf "Antoine pressure: %.6f (coefficient units)\n", antoine_pressure( 4.5, 1500, -60, 400 );
printf "DIPPR 100: %.6f (coefficient units)\n",        dippr_100( [ 1, 0.01, 0, 0, 0 ], 300 );
printf "Group sum: %.6f\n",                            group_sum( [ 2, 1 ], [ 10, 5 ] );
printf "Rackett volume: %.9f m^3/mol\n",               rackett_volume( 600, 5e6, 0.25, 300 );
printf "NASA 7 cp/R: %.6f\n",                          nasa7_cp_r( [ 3.5, 0, 0, 0, 0, 0, 0 ], 300 );

my $ok    = eval { antoine_pressure( 4.5, 1500, -60, 0 ); 1 };
my $error = $@;
croak 'expected an invalid-input error'
    if $ok || !ref $error || !$error->isa('Math::RiceMath::ChemProps::Error::InvalidInput');
printf "Caught %s: %s\n", $error->kind_name, $error->field;

1;
