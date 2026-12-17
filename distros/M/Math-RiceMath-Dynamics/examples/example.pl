package main;

use 5.020;
use strict;
use warnings;

use Carp qw(croak);

use Math::RiceMath::Dynamics qw(
    free_response harmonic_response newmark response_spectrum srss
);

my $sys  = { omega => 2, zeta => 0.05 };
my $free = free_response( $sys, 1, 0, 0.1 );
printf "free: u=%.6f v=%.6f a=%.6f\n", @{$free}{qw(u v a)};
my $harmonic = harmonic_response( 0.05, 1 );
printf "harmonic: rd=%.6f phase=%.6f\n", @{$harmonic}{qw(rd phase)};
my @load    = ( 0, 1, 0 );
my @history = (0) x ( 3 * @load );
newmark( $sys, 0.5, 0.25, 0.1, \@load, [ 0, 0 ], \@history );
printf "newmark: final u=%.6f v=%.6f a=%.6f\n", @history[ 6 .. 8 ];
my @spectrum = (0) x 3;
response_spectrum( \@load, 0.1, 0.05, [1], \@spectrum );
printf "spectrum: SD=%.6f PSV=%.6f PSA=%.6f\n", @spectrum;
printf "srss: %.6f\n",                          srss( [ 3, 4 ] );

my $ok = eval { free_response( { omega => 0, zeta => 0.05 }, 1, 0, 0.1 ); 1; };
if ( !$ok ) {
    my $error = $@;
    croak $error if !ref $error || !$error->isa('Math::RiceMath::Dynamics::Error::InvalidInput');
    printf "error: %s field=%s position=%d\n", $error->kind_name, $error->field, $error->position;
}

1;
