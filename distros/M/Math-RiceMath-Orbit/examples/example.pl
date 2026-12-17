package main;

use 5.020;
use strict;
use warnings;
use FindBin qw($Bin);
use lib "$Bin/../lib";

# Load at runtime so perl -c works before optional dependencies are installed.
require Math::RiceMath::Orbit;
Math::RiceMath::Orbit->import(
    qw(true_from_mean true_from_mean_f32 classical_to_state propagate hohmann lambert eccentric_from_true)
);

my $mu = 398600.4418;

sub show {
    my ( $label, @values ) = @_;
    return print "$label: ", join( q{ }, map { sprintf '%.15g', $_ } @values ), "\n";
}

printf "true_from_mean: %.15g\n",    true_from_mean( 1.0, 0.3 );
printf "true_from_mean_f32: %.6g\n", true_from_mean_f32( 1.0, 0.3 );
my $state
    = classical_to_state( { p => 7000.0, e => 0.1, i => 0.5, raan => 1.0, argp => 2.0, nu => 0.3 },
    $mu );
show( 'classical_to_state r', @{ $state->{r} } );
show( 'classical_to_state v', @{ $state->{v} } );
my $next = propagate( $state, 600.0, $mu );
show( 'propagate r', @{ $next->{r} } );
show( 'propagate v', @{ $next->{v} } );
my $transfer = hohmann( 7000.0, 42164.0, $mu );
show( 'hohmann', @{$transfer}{qw(dv1 dv2 tof)} );
my $velocities = lambert( [ 1.0, 0.0, 0.0 ], [ 0.0, 1.0, 0.0 ], 1.0, 1.0, 0 );
show( 'lambert v1', @{ $velocities->{v1} } );
show( 'lambert v2', @{ $velocities->{v2} } );
my $done  = eval { eccentric_from_true( 1.0, 1.0 ); 1 };
my $error = $@;

if ( !$done && ref $error && $error->isa('Math::RiceMath::Orbit::Error') ) {
    printf "eccentric_from_true error: code=%d kind=%d name=%s position=%d field=%s\n",
        $error->status, $error->kind, $error->kind_name, $error->position, $error->field;
}
else {
    print "eccentric_from_true: no error\n";
}

1;
