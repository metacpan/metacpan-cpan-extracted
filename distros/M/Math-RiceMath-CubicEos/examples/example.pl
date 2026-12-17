package main;

use strict;
use warnings;

use English      qw( -no_match_vars );
use Scalar::Util qw( blessed );

use Math::RiceMath::CubicEos qw( omega_a z_roots wilson_k rachford_rice translated_volume alpha );

printf "omega_a PR: %.4f\n", omega_a(2);
my $roots = z_roots( 2, 0.1, 0.01 );
printf "PR root count: %d\n", $roots->{count};
printf "Wilson K: %.4f\n",    wilson_k( { tc => 190.0, pc => 4.0e6, omega => 0.1 }, 250.0, 1.0e6 );
printf "rachford_rice: %.4f\n",     rachford_rice( [ 0.5, 0.5 ], [ 2.0, 0.5 ] );
printf "translated volume: %.3e\n", translated_volume( [ 0.5, 0.5 ], [ 1.0e-6, 2.0e-6 ], 1.0e-3 );

# A negative reduced temperature is not valid input.
my $error;
if ( !eval { alpha( 2, 0.1, -1.0 ); 1 } ) {
    $error = $EVAL_ERROR;
}
if ( blessed $error && $error->isa('Math::RiceMath::CubicEos::Error') ) {
    printf "caught %s: %s, field %s\n", ref $error, $error->kind_name, $error->field;
}
else {
    print "no error\n";
}

1;
