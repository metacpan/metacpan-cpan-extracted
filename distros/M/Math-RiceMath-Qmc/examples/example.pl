package main;
use 5.020;
use strict;
use warnings;
use Math::RiceMath::Qmc qw(
    van_der_corput halton_point lattice_point sobol_point
    centered_discrepancy_squared radical_inverse
);

printf "van der Corput: %.6f\n", van_der_corput(3);
my $halton = [ 0, 0 ];
halton_point( 3, $halton );
printf "Halton: %.6f %.6f\n", @{$halton};
my $lattice = [ 0, 0 ];
lattice_point( 1, 8, [ 1, 3 ], $lattice );
printf "lattice: %.6f %.6f\n", @{$lattice};
my $sobol = [ 0, 0 ];
sobol_point( 1, $sobol );
printf "Sobol: %.6f %.6f\n", @{$sobol};
printf "centered discrepancy squared: %.6f\n",
    centered_discrepancy_squared( [ @{$halton}, @{$sobol} ], 2 );

my $success = eval { radical_inverse( 1, 1 ); 1 };
my $error   = $@;
if ( !$success ) {
    if ( ref $error && $error->isa('Math::RiceMath::Qmc::Error::InvalidInput') ) {
        printf "caught: %s (%s)\n", $error->kind_name, $error->field;
    }
    else {
        ## no critic (ErrorHandling::RequireCarping) -- Rethrow unexpected exceptions with their original type.
        die $error;
    }
}
1;
