#!/usr/bin/perl
use strict;
use warnings;

use Math::RiceMath::FluidParticles qw(
    particle_reynolds_number stokes_drag_coefficient settling_velocity
    ergun_pressure_gradient wen_yu_minimum_fluidization_reynolds_f32
);

printf "Particle Reynolds number: %.6f\n", particle_reynolds_number( 0.01, 0.0001, 1000, 0.001 );
printf "Stokes drag coefficient: %.6f\n",  stokes_drag_coefficient(0.25);
printf "Settling velocity (m/s): %.6f\n",
    settling_velocity( 'schiller_naumann', 0.0001, 2650, 1000, 0.001, 9.80665 );
printf "Ergun pressure gradient (Pa/m): %.6f\n",
    ergun_pressure_gradient( 0.001, 0.4, 0.01, 1000, 0.001 );
printf "Wen-Yu minimum fluidization Re (f32): %.6f\n",
    wen_yu_minimum_fluidization_reynolds_f32(1000);

my $unexpected = eval { stokes_drag_coefficient(10) };
my $error      = $@;
if (  !defined $unexpected
    && ref $error
    && $error->isa('Math::RiceMath::FluidParticles::Error::OutOfRange') )
{
    printf "Caught error: %s (%s)\n", $error->kind_name, $error->field;
}
else {
    die "Expected an OutOfRange error\n";
}
