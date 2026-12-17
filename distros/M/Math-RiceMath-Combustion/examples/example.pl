package main;
use 5.020;
use strict;
use warnings;
use Carp qw(croak);
require Math::RiceMath::Combustion;
Math::RiceMath::Combustion->import(
    qw(
        solve_dense stoichiometric_ratio arrhenius_rate normal_shock area_ratio_from_mach
    )
);

my @matrix = ( 2, 1, 1, 3 );
my @rhs    = ( 5, 10 );
solve_dense( 2, \@matrix, \@rhs );
printf "Linear solution: %.6f %.6f\n", @rhs;
printf "Oxidizer/fuel ratio: %.6f\n",  stoichiometric_ratio( [ 1, -1 ], [ 2, 0 ], [ 0, 1 ] );
printf "Rate constant: %.6f\n",        arrhenius_rate( 1_000, 0, 500, 1_000 );
my $shock = normal_shock( 1.4, 2 );
printf "Shock pressure ratio: %.6f\n", $shock->{p_ratio};
printf "Nozzle area ratio: %.6f\n",    area_ratio_from_mach( 1.4, 2 );

my $ok = eval { area_ratio_from_mach( 1, 2 ); 1; };
if ( !$ok ) {
    my $error = $@;
    croak $error if !ref $error || !$error->isa('Math::RiceMath::Combustion::Error::InvalidInput');
    printf "Caught %s for %s\n", $error->kind_name, $error->field;
}

1;
