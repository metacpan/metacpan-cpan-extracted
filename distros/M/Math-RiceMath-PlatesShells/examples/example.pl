#!/usr/bin/env perl

use 5.020;
use strict;
use warnings;

use Carp                         qw(croak);
use English                      qw(-no_match_vars);
use Math::RiceMath::PlatesShells qw(
    circular_uniform navier_uniform spherical_dome_weight sphere_pressure_f32
);

my $plate  = { e => 2.0e11, h => 0.02, nu => 0.3 };
my $circle = circular_uniform( $plate, 0, 1, 1000, 0 );
printf "circular: w=%.15g mr=%.15g\n", $circle->{w}, $circle->{mr};
my $rectangle = navier_uniform( $plate, [ 2, 3 ], 1000, [ 1, 1.5 ], 25 );
printf "navier: w=%.15g mx=%.15g\n", $rectangle->{w}, $rectangle->{mx};
my $dome = spherical_dome_weight( 1000, 10, 0.5 );
printf "dome: meridian=%.15g hoop=%.15g\n", $dome->{n_meridian}, $dome->{n_hoop};
my $sphere = sphere_pressure_f32( 1.0e5, 2 );
printf "sphere_f32: meridian=%.6g hoop=%.6g\n", $sphere->{n_meridian}, $sphere->{n_hoop};

my $success = eval { sphere_pressure_f32( 1.0e5, 0 ); 1 };
my $error   = $EVAL_ERROR;
croak 'Expected an invalid radius error'
    if $success || !ref $error || !$error->isa('Math::RiceMath::PlatesShells::Error::InvalidInput');
printf "error: code=%d kind=%d name=%s position=%d field=%s reason=%s\n", $error->status,
    $error->kind, $error->kind_name, $error->position, $error->field, $error->reason;
