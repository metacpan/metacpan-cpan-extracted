#!/usr/bin/env perl
# Copyright (c) 2026 Kevin J. Rice
use strict;
use warnings;
use Carp                             qw(croak);
use Math::RiceMath::MaterialsOptical qw(
    sellmeier cauchy permittivity_from_nk photon_energy_ev group_index
);

# Test coefficients, not a material fit; wavelengths are in micrometres.
printf "sellmeier n = %.6f\n", sellmeier( 2, 0, [ 1.25, 1 ] );
printf "cauchy n = %.6f\n",    cauchy( 2, 1.5, [ 0.04, -2 ] );
my $eps = permittivity_from_nk( 1.5, 0.1 );
printf "permittivity = %.6f + %.6fi\n", $eps->{re}, $eps->{im};
printf "photon energy = %.6f eV\n",     photon_energy_ev(0.5);
printf "group index = %.6f\n",          group_index( 2, 1.5, -0.01 );

my $ok = eval { photon_energy_ev(0); 1 };
if ( !$ok ) {
    my $error = $@;
    croak $error
        if !ref $error || !$error->isa('Math::RiceMath::MaterialsOptical::Error::InvalidInput');
    printf "error = %s (%s)\n", $error->kind_name, $error->field;
}
