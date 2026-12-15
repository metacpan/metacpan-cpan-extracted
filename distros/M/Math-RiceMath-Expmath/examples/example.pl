package main;

use 5.020;
use strict;
use warnings;

use Math::RiceMath::Expmath qw(best_rational pell sqrt_cf cf_value pade_eval);

my ( $p, $q ) = best_rational( 0.75, 100 );
say "best_rational(0.75, 100) = $p/$q";

my @terms = (0) x 4;
my ( $root, $period ) = sqrt_cf( 23, \@terms );
say "sqrt_cf(23) root=$root period=$period terms=@terms";

my ( $x, $y ) = pell(61);
say "pell(61) x=$x y=$y";

say 'cf_value([1, 2, 2, 2]) = ' . cf_value( [ 1, 2, 2, 2 ] );
say 'pade_eval([1, 1], [1, -1], 0.5) = ' . pade_eval( [ 1, 1 ], [ 1, -1 ], 0.5 );

my $ok  = eval { pell(49); 1 };
my $err = $@;
if ( !$ok && ref $err && $err->isa('Math::RiceMath::Expmath::Error') ) {
    say 'error: ' . $err->kind . ' ' . $err->name;
}

1;
