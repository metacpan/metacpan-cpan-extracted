package main;

use strict;
use warnings;

use Carp    qw(croak);
use English qw( -no_match_vars );

# Load at run time, so that `perl -c` needs no FFI library.
require Math::RiceMath::Thinfilm;
Math::RiceMath::Thinfilm->import(
    qw(film_reflectance normal_index brewster_angle chromaticity quarter_wave_thickness
        critical_angle)
);

# Lengths are nanometres; angles are radians. Indices and power fractions have no unit.
my $film = { index => 1.38, thickness => 100 };
printf "film S: %.6f\n", film_reflectance( 's', 1, $film, 1.52, 550, 0 );
my $normal = normal_index( [ 1.5, 0 ], 0 );
printf "normal index: %.6f %+.6fi\n", $normal->{re}, $normal->{im};
printf "Brewster: %.6f rad\n", brewster_angle( 1, 1.5 );
my $xy = chromaticity( [ 20, 30, 50 ] );
printf "chromaticity: %.6f %.6f\n", @{$xy};
printf "quarter wave: %.6f nm\n",   quarter_wave_thickness( 1.5, 550, 0 );

my $ok = eval { critical_angle( 1, 1.5 ); 1 };
if ( !$ok ) {
    my $error = $EVAL_ERROR;
    croak $error if !ref $error || !$error->isa('Math::RiceMath::Thinfilm::Error::NoValue');
    printf "critical: %s: %s\n", $error->kind_name, $error->reason;
}

1;
