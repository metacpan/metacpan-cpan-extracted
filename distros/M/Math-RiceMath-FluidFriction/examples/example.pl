package main;

use strict;
use warnings;
use Carp                          qw(croak);
use Math::RiceMath::FluidFriction qw(
    laminar colebrook haaland_f32 friction_factor_with one_phase_dp
);

printf "laminar: %.8f\n",            laminar(1000);
printf "colebrook: %.8f\n",          colebrook( 1e5, 1e-4 );
printf "haaland_f32: %.8f\n",        haaland_f32( 1e5, 1e-4 );
printf "selected clamond: %.8f\n",   friction_factor_with( 2, 1e5, 1e-4 );
printf "pressure drop (Pa): %.8f\n", one_phase_dp( 10, 1000, 1e-5, 0.1, 0, 1 );

my $success = eval { colebrook( -1, 1e-4 ); 1 };
if ( !$success ) {
    my $error = $@;
    if ( ref $error && $error->isa('Math::RiceMath::FluidFriction::Error::InvalidInput') ) {
        printf "caught: %s at input %d (status %d)\n", $error->kind_name, $error->position,
            $error->status;
    }
    else {
        croak $error;
    }
}

1;
