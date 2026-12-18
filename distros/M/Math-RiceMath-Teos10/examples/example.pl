package main;

use 5.020;
use strict;
use warnings;
use Carp                   qw(croak);
use Math::RiceMath::Teos10 qw(sa_from_sp rho_t ct_from_t t_freezing rho_ice);

my $sa = sa_from_sp( 35, 0 );
printf "Absolute Salinity: %.5f g/kg\n",     $sa;
printf "Density: %.6f kg/m^3\n",             rho_t( $sa, 10, 1000 );
printf "Conservative Temperature: %.6f C\n", ct_from_t( $sa, 10, 1000 );
printf "Freezing temperature: %.6f C\n",     t_freezing( $sa, 1000 );
printf "Ice density: %.6f kg/m^3\n",         rho_ice( -10, 0 );

my $ok = eval { rho_t( -1, 10, 1000 ); 1; };
if ( !$ok ) {
    my $error = $@;
    croak $error if !ref $error || !$error->isa("Math::RiceMath::Teos10::Error::InvalidInput");
    printf "Caught %s: field=%s, position=%d\n", $error->kind_name, $error->field, $error->position;
}

1;
