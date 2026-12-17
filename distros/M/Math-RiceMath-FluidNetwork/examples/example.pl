package main;
use strict;
use warnings;
use Carp                         qw(croak);
use Math::RiceMath::FluidNetwork qw(
    hazen_williams_loss reynolds emitter_flow pump_curve_one_point pattern_factor
);

my $loss = hazen_williams_loss( 0.05, 100, 0.3, 130 );
printf "hazen_williams_loss: loss %.6f slope %.6f\n", @{$loss};
printf "reynolds: %.6f\n",                            reynolds( 0.05, 0.3, 1e-6 );
my $emitter = emitter_flow( 0.5, 0.5, 20 );
printf "emitter_flow: flow %.6f slope %.6f\n", @{$emitter};
my $pump = pump_curve_one_point( 0.02, 30 );
printf "pump_curve_one_point: h0 %.6f r %.6f c %.6f\n", @{$pump};
printf "pattern_factor: %.6f\n", pattern_factor( [ 0.8, 1.2, 1 ], 3600, 5000 );

my $ok = eval { reynolds( 0.05, 0, 1e-6 ); 1; };
if ( !$ok ) {
    my $error = $@;
    croak $error
        if !ref $error || !$error->isa('Math::RiceMath::FluidNetwork::Error::InvalidInput');
    printf "caught %s: %s: %s\n", $error->kind_name, $error->field, $error->reason;
}
1;
