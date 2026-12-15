package main;

use strict;
use warnings;
use Math::RiceMath::Uncertain
    qw(Uncertain UncertainN monte_carlo UncertainError covariance correlation erf);

my $x = Uncertain()->new( 2, 0.5 );

printf "x: nominal=%.1f std_dev=%.1f\n", $x->nominal(), $x->std_dev();

printf "covariance(x, x)=%.2f\n", covariance( $x, $x );

printf "correlation(x, x)=%.1f\n", correlation( $x, $x );

printf "erf(x): nominal=%.4f\n", erf($x)->nominal();

my $p = UncertainN()->input( 2, 0, 3, 0.1 );

my $q = UncertainN()->input( 2, 1, 4, 0.2 );

my $h = $p->hypot($q);

printf "hypot(p, q): nominal=%.1f std_dev=%.4f\n", $h->nominal(), $h->std_dev();

my $mc = monte_carlo( [$x], sub { my ($v) = @_; return 2 * $v->[0] }, 100, 7 );

printf "monte_carlo samples=%d\n", $mc->{samples};

eval { Uncertain()->new( 1, -1 ); 1 } or do {
    my $err = $@;
    if ( ref $err && $err->isa( UncertainError() ) ) {
        printf "error: %s: %s\n", $err->kind(), $err->message();
    }
};

1;
