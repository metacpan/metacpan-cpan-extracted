package main;

use strict;
use warnings;
use Carp                  qw(croak);
use Math::RiceMath::Cosmo qw(
    luminosity_distance age omega_matter comoving_volume hubble_parameter_f32 distance_modulus
);

my $c = { h0 => 70, om0 => 0.3 };
printf "luminosity distance at z 1: %.6f Mpc\n",       luminosity_distance( $c, 1 );
printf "age at z 1: %.6f Gyr\n",                       age( $c, 1 );
printf "matter density at z 1: %.6f\n",                omega_matter( $c, 1 );
printf "comoving volume at z 1: %.6e Mpc^3\n",         comoving_volume( $c, 1 );
printf "f32 Hubble parameter at z 1: %.6f km/s/Mpc\n", hubble_parameter_f32( $c, 1 );

my $ok = eval { distance_modulus( $c, 0 ); 1 };
if ( !$ok ) {
    my $error = $@;
    croak $error if !ref $error || !$error->isa('Math::RiceMath::Cosmo::Error::NoValue');
    printf "distance modulus at z 0: %s: %s\n", $error->kind_name, $error->reason;
}

1;
