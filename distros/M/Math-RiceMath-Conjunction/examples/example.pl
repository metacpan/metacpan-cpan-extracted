package main;
use strict;
use warnings;
use Carp                        qw(croak);
use Math::RiceMath::Conjunction qw(closest_approach encounter_plane pc_foster
    normal_interval encounter_duration);

# Positions and radii are in km, times in seconds, covariances in km squared.
my $s1       = { r => [ 7000, 0, 0 ], v => [ 0, 7.5, 0 ] };
my $s2       = { r => [ 7000, 1, 0.2 ], v => [ 0, -7.4, 0 ] };
my $cov      = { xx => 1, xy => 0, xz => 0, yy => 1, yz => 0, zz => 1 };
my $approach = closest_approach( $s1, $s2 );
printf "closest_approach: %.12g %.12g %.12g\n", @{$approach}{qw(t miss speed)};
my $encounter = encounter_plane( $s1, $s2, $cov, $cov );
printf "encounter_plane: %.12g %.12g %.12g %.12g %.12g\n", @{$encounter}{qw(xm zm sxx sxz szz)};
printf "pc_foster: %.12g\n",                               pc_foster( $encounter, 0.1 );
printf "normal_interval: %.12g\n",                         normal_interval( -1, 1 );
printf "encounter_duration: %.12g\n",
    encounter_duration( $approach->{miss}, $approach->{speed}, 1 );

my $success = eval { pc_foster( $encounter, 0 ); 1; };
my $error   = $@;
croak 'Expected InvalidInput for zero radius'
    if $success || !ref $error || !$error->isa('Math::RiceMath::Conjunction::Error::InvalidInput');
printf "error: %d %s %d %s\n", $error->status, $error->kind_name, $error->position, $error->field;

1;
