use strict;
use warnings;
use Test::More;

use PDL::LiteF;
use PDL::DSP::Iir qw( moving_average );
use PDL::Constants qw( PI );

my $x = sequence(1000);
my $x1 = sin(2*PI*$x/$x->nelem);
my $x2 = $x1 + 0.1 * sin(20*PI*$x/$x->nelem);
my $hw = 20;
my $y = $x2->moving_average($hw,5);
my $diff = $y-$x1;

ok ( abs($diff)->sum  < 20);

done_testing;
