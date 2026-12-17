package main;

use strict;
use warnings;
use Carp                  qw(croak);
use Math::RiceMath::Steam qw(state_pt saturation_pressure region3 viscosity surface_tension);

my $water = state_pt( 3, 300 );
printf "Water enthalpy: %.6f kJ/kg\n", $water->{h};
printf "Boiling pressure: %.6f MPa\n", saturation_pressure(373.15);
my $dense = region3( 500, 650 );
printf "Dense water pressure: %.6f MPa\n", $dense->{p};
printf "Viscosity: %.9f Pa s\n",           viscosity( 1000, 300 );
printf "Surface tension: %.6f N/m\n",      surface_tension(300);

my $ok    = eval { state_pt( 0, 300 ); 1; };
my $error = $@;
if ( !$ok ) {
    croak $error if !ref $error || !$error->isa('Math::RiceMath::Steam::Error::InvalidInput');
    printf "Caught %s on %s\n", $error->kind_name, $error->field;
}

1;
