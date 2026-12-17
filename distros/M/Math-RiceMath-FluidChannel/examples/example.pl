package main;
use 5.020;
use strict;
use warnings;
use Carp                         qw(croak);
use English                      qw(-no_match_vars);
use Math::RiceMath::FluidChannel qw(
    flow_area manning_discharge froude_number specific_energy rectangular_weir_discharge
);

# SI inputs: lengths in metres, discharge in cubic metres per second, k = 1.
my $section = { kind => 0, width => 3 };
my $depth   = 1;
my $g       = 9.81;
printf "Area: %.3f m^2\n", flow_area( $section, $depth );
my $discharge = manning_discharge( $section, $depth, 0.03, 0.001, 1 );
printf "Manning discharge: %.6f m^3/s\n", $discharge;
printf "Froude number: %.6f\n",           froude_number( $section, $depth, $discharge, $g );
printf "Specific energy: %.6f m\n",       specific_energy( $section, $depth, $discharge, $g );
printf "Rectangular weir discharge: %.6f m^3/s\n", rectangular_weir_discharge( 2, 0.5, 0.6, $g );

my $success = eval { flow_area( $section, -1 ); 1 };
my $error   = $EVAL_ERROR;
if ( !$success ) {
    croak $error
        if !ref $error || !$error->isa('Math::RiceMath::FluidChannel::Error::InvalidInput');
    printf "Caught %s for %s\n", $error->kind_name, $error->field;
}

1;
