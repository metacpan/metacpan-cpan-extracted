#!/usr/bin/env perl
# Copyright 2026 Kevin J. Rice
package main;
use 5.020;
use strict;
use warnings;
use Carp                      qw(croak);
use Math::RiceMath::PhysStats qw(
    normal_sf asimov_discovery_z poisson_pmf discovery_p_value sidak_p_global_f32
);

printf "normal_sf(3) = %.15g\n",                normal_sf(3);
printf "asimov_discovery_z(10, 100) = %.15g\n", asimov_discovery_z( 10, 100 );
printf "poisson_pmf(10, 3.2) = %.15g\n",        poisson_pmf( 10, 3.2 );
my $observed = discovery_p_value( 10, 3.2 );
printf "discovery_p_value(10, 3.2) = [%.15g, %.15g]\n", @{$observed};
printf "sidak_p_global_f32(0.01, 5) = %.6g\n",          sidak_p_global_f32( 0.01, 5 );

my $success = eval { asimov_discovery_z( 1, 0 ); 1 };
my $error   = $@;
croak 'expected an InvalidInput exception'
    if $success || !ref $error || !$error->isa('Math::RiceMath::PhysStats::Error::InvalidInput');
printf "error: code=%d kind=%d name=%s position=%d field=%s reason=%s\n",
    $error->status, $error->kind, $error->kind_name, $error->position,
    $error->field, $error->reason;
