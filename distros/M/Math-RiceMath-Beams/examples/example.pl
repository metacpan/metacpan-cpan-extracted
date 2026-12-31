#!/usr/bin/env perl
use 5.020;
use strict;
use warnings;
use Carp                  qw(croak);
use Math::RiceMath::Beams qw(
    influence_moment influence_reaction_a_f32 moving_max_moment_at
    search_extremes continuous_at
);

# Lengths in m, forces in kN, e in kN/m^2 and i in m^4.
printf "influence moment %.6f\n", influence_moment( 6, 3, 2 );
printf "reaction_f32 %.6f\n",     influence_reaction_a_f32( 6, 2 );
my $moving = moving_max_moment_at( 20, 5, [ 10, 10 ], [2] );
printf "moving %.6f at %.6f front %.6f\n", @{$moving}{qw(value section front)};
my $extremes = search_extremes( { kind => 1, args => [ 6, 10, 0, 0 ] }, 210.0e6, 8.0e-5, [] );
printf "extremes %.6f at %.6f deflection %.6f at %.6f\n",
    @{$extremes}{qw(moment_value moment_x deflection_value deflection_x)};
my $spans    = [ { length => 3, w => 2, p => 0, a => 0 }, { length => 3, w => 2, p => 0, a => 0 } ];
my $response = continuous_at( $spans, 0, 1.5, 210.0e6, 8.0e-5 );
printf "continuous moment %.6f deflection %.6f\n", @{$response}{qw(moment deflection)};

my $success = eval { influence_moment( 0, 0, 0 ); 1; };
if ( !$success ) {
    my $error = $@;
    if ( ref $error && $error->isa('Math::RiceMath::Beams::Error::InvalidInput') ) {
        printf "error %s field %s position %d\n", $error->kind_name, $error->field,
            $error->position;
    }
    else { croak $error; }
}
