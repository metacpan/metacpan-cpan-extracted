#!/usr/bin/env perl

use 5.020;
use strict;
use warnings;
use Carp qw(croak);

use Math::RiceMath::Stability qw(
    euler_load secant_yield_stress plate_k_compression k_sway ltb_moment
);

# N and mm throughout: moduli in N/mm^2, second moments in mm^4.
printf "euler_load: %.15g N\n", euler_load( 200_000, 1.0e6, 3000 ) or croak "print: $!";
printf "secant_yield_stress: %.15g N/mm^2\n", secant_yield_stress( 250, 200_000, 100, 0.2 )
    or croak "print: $!";
my $plate = plate_k_compression(2.4);
printf "plate_k_compression: k=%.15g m=%.15g\n", $plate->{k}, $plate->{m} or croak "print: $!";
printf "k_sway: %.15g\n", k_sway( 1, 1 ) or croak "print: $!";
printf "ltb_moment: %.15g N mm\n", ltb_moment( 200_000, 77_000, 1.0e6, 1.0e4, 1.0e9, 3000, 1, 1 )
    or croak "print: $!";

my $success = eval { euler_load( -1, 1, 1 ); 1; };
if ( !$success ) {
    my $error = $@;
    croak $error if !ref $error || !$error->isa('Math::RiceMath::Stability::Error::InvalidInput');
    printf "error: code=%d kind=%s position=%d field=%s\n",
        $error->status, $error->kind_name, $error->position, $error->field
        or croak "print: $!";
}

1;
