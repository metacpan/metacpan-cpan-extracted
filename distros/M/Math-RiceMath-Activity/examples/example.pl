package main;

use strict;
use warnings;
use Math::RiceMath::Activity
    qw(margules_ln_gamma van_laar_gibbs_excess regular_gibbs_excess nrtl_ln_gamma margules_stability);

my $margules = margules_ln_gamma( 1.0, 1.5, 0.4 );
printf "margules ln gamma: %.6f %.6f\n", @{$margules};

printf "van Laar gE/RT: %.6f\n", van_laar_gibbs_excess( 1.0, 1.5, 0.4 );

printf "regular gE/RT: %.6f\n",
    regular_gibbs_excess( [ 50.0, 80.0 ], [ 15.0, 18.0 ], 300.0, [ 0.4, 0.6 ] );

my $tau = { n => 2, a => [ 0.0, 0.5, 0.3, 0.0 ] };
my $nrtl
    = nrtl_ln_gamma( $tau, [ 0.0, 0.3, 0.3, 0.0 ], 300.0, [ 0.4, 0.6 ], [ (0) x 4 ], [ (0) x 2 ] );
printf "nrtl ln gamma: %.6f %.6f\n", @{$nrtl};

printf "margules stability: %.6f\n", margules_stability( 1.0, 1.5, 0.4 );

my $error = eval { margules_ln_gamma( 1.0, 1.5, 2.0 ); 0 } || $@;
if ( ref $error && $error->isa('Math::RiceMath::Activity::Error') ) {
    print "caught error: ", $error->kind_name // 'none', "\n";
}
else {
    print "no error\n";
}

1;
