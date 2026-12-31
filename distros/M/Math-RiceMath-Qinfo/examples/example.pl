#!/usr/bin/env perl
use strict;
use warnings;
use Carp                  qw(croak);
use Math::RiceMath::Qinfo qw(density_from_ket purity depolarize von_neumann_entropy bloch_vector);

my $rho = [ (0) x 8 ];
density_from_ket( 2, [ 1, 0, 0, 0 ], $rho );
printf "pure state purity: %.6g\n", purity( 2, $rho );
my $mixed = [ (0) x 8 ];
depolarize( 2, 1, $rho, $mixed );
printf "mixed state entropy (bits): %.6g\n",         von_neumann_entropy( 2, $mixed, [ (0) x 8 ] );
printf "mixed state Bloch vector: %.6g %.6g %.6g\n", @{ bloch_vector($mixed) };

eval { purity( 0, [] ); 1 } or do {
    my $error = $@;
    croak $error if !ref $error || !$error->isa('Math::RiceMath::Qinfo::Error::InvalidInput');
    printf "caught error: %s field=%s\n", $error->kind_name, $error->field;
};
