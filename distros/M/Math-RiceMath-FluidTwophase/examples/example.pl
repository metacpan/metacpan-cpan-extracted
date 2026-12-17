# Copyright (c) 2026 Kevin J. Rice
package main;
use strict;
use warnings;
use Carp                          qw(croak);
use Math::RiceMath::FluidTwophase qw(
    homogeneous_void_fraction zivi_void_fraction friction_gradient
    hydrostatic_gradient superficial_gas_velocity_f32
);

# Illustrative SI properties: densities in kg/m^3, dynamic viscosities in Pa s.
my $phases  = { rho_liquid => 1000, rho_gas => 1, mu_liquid => 0.001, mu_gas => 0.000018 };
my $quality = 0.01;
printf "homogeneous void fraction: %.6f\n", homogeneous_void_fraction( $quality, $phases );
printf "Zivi void fraction: %.6f\n",        zivi_void_fraction( $quality, $phases );
printf "friction gradient: %.6f Pa/m\n",    friction_gradient( 0.02, 100, 0.05, 1000 );
printf "hydrostatic gradient: %.6f Pa/m\n", hydrostatic_gradient( 0.5, $phases, 9.81, 1 );
printf "superficial gas velocity (f32): %.6f m/s\n",
    superficial_gas_velocity_f32( $quality, $phases, 100 );

my $ok = eval { homogeneous_void_fraction( -0.1, $phases ); 1 };
if ( !$ok ) {
    my $error = $@;
    croak $error
        if !ref $error || !$error->isa('Math::RiceMath::FluidTwophase::Error::InvalidInput');
    printf "caught %s: field=%s position=%d\n", $error->kind_name, $error->field, $error->position;
}
1;
