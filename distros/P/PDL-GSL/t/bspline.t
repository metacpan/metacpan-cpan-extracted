use strict;
use warnings;
use PDL;
use PDL::GSL::Bspline;
use Test::More;
use Test::PDL;

my $N = 10;
my $x = zeroes($N)->xlinvals(0,15.0);
my $y0 = cos($x) * exp(-0.1*$x);
my $dy = pdl '[-0.229311 -0.009766 0.070400 0.010120 -0.018662 0.020986 0.025500 0.029003 0.026447 0.002115]';
my $y = $y0 + $dy;

my $res = bspline_fit($x,$y, { yderiv => 1, ncoeffs => 6, k => 4 });

is_pdl $res->{yderiv}, pdl '[-1.328339 -0.236205 0.262256 0.167047 -0.106917 -0.144721 0.053635 0.193123 -0.021286 -0.589593]';
is_pdl $res->{yfit}, pdl '[0.842696 -0.378636 -0.274473 0.165734 0.183042 -0.059457 -0.168162 0.086621 0.278971 -0.180942]';

eval { bspline_fit($x,$y, { yderiv => 1, ncoeffs => 12, k => 4 }) };
like $@, qr/svd of MxN matrix/i;

done_testing;
