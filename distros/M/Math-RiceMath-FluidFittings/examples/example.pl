package main;
use strict;
use warnings;
use Carp                          qw(croak);
use Math::RiceMath::FluidFittings qw(cv_to_kv expansion_sudden pressure_drop_f32
    orifice_coefficient mass_flow k_to_kv);

printf "cv_to_kv(10) = %.12g\n",                     cv_to_kv(10);
printf "expansion_sudden(0.05, 0.1) = %.12g\n",      expansion_sudden( 0.05, 0.1 );
printf "pressure_drop_f32(2, 1000, 3) = %.12g Pa\n", pressure_drop_f32( 2, 1000, 3 );
printf "orifice_coefficient = %.12g\n",              orifice_coefficient( 0.1, 0.05, 100_000, 0 );
printf "mass_flow = %.12g kg/s\n",                   mass_flow( 0, 0.1, 0.05, 100, 1000, 0.001, 1 );

my $ok = eval { k_to_kv( -1, 0.1 ); 1 };
if ( !$ok ) {
    my $error = $@;
    croak $error
        if !ref $error || !$error->isa('Math::RiceMath::FluidFittings::Error::InvalidInput');
    printf "k_to_kv(-1, 0.1): status=%d kind=%s position=%d field=%s\n",
        $error->status, $error->kind_name, $error->position, $error->field;
    printf "reason=%s\n", $error->reason;
}

1;
