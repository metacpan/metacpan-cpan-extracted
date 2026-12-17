#!/usr/bin/env perl
# Copyright (c) 2026 Kevin J. Rice
use 5.020;
use strict;
use warnings;
use Carp    qw(croak);
use English qw(-no_match_vars);
use FindBin qw($Bin);
use lib "$Bin/../lib";
use Math::RiceMath::Paraxial qw(cavity_waist rayleigh_range thin_lens thin_lens_image transform_q);

my $matrix = thin_lens(0.1);
printf "thin_lens c: %.17g\n", $matrix->{c};

my $range = rayleigh_range( 0.001, 1e-6, 1 );
printf "rayleigh_range: %.17g\n", $range;

my $q = transform_q( $matrix, { re => 0, im => $range } );
printf "transform_q: %.17g %.17g\n", $q->{re}, $q->{im};

my $waist = cavity_waist( 1, 1, 1, 1e-6 );
printf "cavity_waist: %.17g %.17g\n", $waist->{radius}, $waist->{position};

my $image = thin_lens_image( 0.1, 0.3 );
printf "thin_lens_image: %.17g %.17g\n", $image->{distance}, $image->{magnification};

my $invalid = 'Math::RiceMath::Paraxial::Error::InvalidInput';
my $caught  = eval { thin_lens(0); 1 } ? undef : $EVAL_ERROR;
if ( !ref $caught || !$caught->isa($invalid) ) {
    croak 'thin_lens did not raise InvalidInput';
}
printf "thin_lens error: %d %d %s %s\n", $caught->status, $caught->kind, $caught->kind_name,
    $caught->field;

1;
