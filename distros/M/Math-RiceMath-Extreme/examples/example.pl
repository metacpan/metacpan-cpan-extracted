package main;
use strict;
use warnings;
use Math::RiceMath::Extreme qw(gev_cdf gpd_quantile gev_l_moments mean_excess gev_pdf);

# Four typical calls, then one error caught with eval and isa.
printf "gev_cdf(0, 0, 1, 0) = %.6f\n", gev_cdf( 0, 0, 1, 0 );

printf "gpd_quantile(0.5, 0, 1, 0) = %.6f\n", gpd_quantile( 0.5, 0, 1, 0 );

my $moments = gev_l_moments( 0, 1, 0 );
printf "gev_l_moments(0, 1, 0): l1=%.6f l2=%.6f t3=%.6f\n", @{$moments}{qw(l1 l2 t3)};

printf "mean_excess([1..5], 2) = %.6f\n", mean_excess( [ 1 .. 5 ], 2 );

my $ok = eval { gev_pdf( 0, 0, -1, 0 ); 1 };

my $error = $@;
if ( !$ok && ref $error && $error->isa('Math::RiceMath::Extreme::Error') ) {
    print "caught: ", $error->kind_name, "\n";
}

1;
