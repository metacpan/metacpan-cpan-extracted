#!/usr/bin/env perl
# age_standardize() at the edges: gamma quantiles far below the old bisection's
# reach, populations of 1 and below, and every validation path.
#
# Provenance:
#   No reference suite has age standardization (see the header of
#   t/age_standardize.R.fayfeuer.t), so the expected values are the Fay-Feuer
#   formulas written out in base R, R 4.6.2, in
#   t/age_standardize.edges.R.mpmath.R, as in t/age_standardize.R.fayfeuer.R.
#   The lower limits of the "tiny" rows come instead from mpmath 1.3.0 at
#   mp.dps = 60, solving P(shape, x) = alpha / 2 by bisection, in
#   t/age_standardize.edges.R.mpmath.py.  R and mpmath agree to 1e-14 on
#   tiny.c4, tiny.c7, tiny.c6.cl and tiny.mixed.  On tiny.c10 (1.2e-823) and
#   tiny.c14 (1.8e-13127) R gives 0, the nearest double; %MPMATH holds them as
#   mantissa * 2**exponent, which is 0 on a build whose NV cannot hold them and
#   the true quantile on one that can (tiny.c10 on long double and quadmath).
# Re-run:  Rscript t/age_standardize.edges.R.mpmath.R
#          python3 t/age_standardize.edges.R.mpmath.py
# This test never runs R or Python.
#
# Every count, population and weight is a dyadic rational, so dsr, v and
# max(w / pop) are exact at every NV width and only the gamma quantiles differ
# between builds (see the exact-test-data rule in .claude/rules/tests.md).
#
# The "tiny" rows have fractional expected counts, so the gamma shape
# dsr^2 / v is below 1 and the alpha/2 quantile is tiny.  Up to 0.3507
# _qgamma() bisected from 0 for at most 300 halvings and returned hi * 2**-301
# for any quantile below hi * 2**-300: tiny.c7, tiny.c10 and tiny.c14 all gave
# 9.6e-94 (R: 6.5e-106, 0 and 0).  tiny.c4 (3.7e-16) was always in reach and is
# the control.
#
# Tolerance: 1e-9 relative, as in t/age_standardize.R.fayfeuer.t.  _qgamma
# stops when its bracket is within 1e-12 of its position.  On a double build
# the worst disagreement with R or mpmath is 8.4e-12, the upper limit of
# tiny.c6.cl: a quantile at p = 1 - 2**-21, where a lower tail that close to 1
# pins the quantile only to about 1e-11 relative.  Every other limit is within
# 3e-13.
# The smallest shape with a nonzero quantile (2**-9, tiny.c10) makes it move about
# 5e-14 relative between the double and long double values of 0.95, far
# inside the tolerance.

require 5.010;
use strict;
use warnings FATAL => 'all';
use Stats::LikeR qw(age_standardize);
use Test::Exception;
use Test::More;

sub near {
	my ($got, $want, $tol, $name) = @_;
	my $scale = abs($want) > 0 ? abs($want) : 1;
	my $ok = defined $got && abs($got - $want) <= $tol * $scale;
	ok($ok, $name) or diag("got " . (defined $got ? $got : 'undef') . ", expected $want");
}

# [name, count, pop, stdpop, conf_level, per, crude, adj, lower, upper, se]
my @CASES = (
	[ 'tiny.c4', [0.0625, 0.0625], [128, 128], [1, 1], 0.95, 1, 0.00048828125, 0.00048828125, 3.6875524212808178e-16, 0.015417399224073543, 0.0013810679320049757 ],
	[ 'tiny.c7', [0.0078125, 0.0078125], [128, 128], [1, 1], 0.95, 1, 6.103515625e-05, 6.103515625e-05, 6.5279693887697653e-106, 0.014537747884123174, 0.00048828125 ],
	[ 'tiny.c10', [0.0009765625, 0.0009765625], [128, 128], [1, 1], 0.95, 1, 7.62939453125e-06, 7.62939453125e-06, 0, 0.014425728312936139, 0.00017263349150062197 ],
	[ 'tiny.c14', [6.103515625e-05, 6.103515625e-05], [128, 128], [1, 1], 0.95, 1, 4.76837158203125e-07, 4.76837158203125e-07, 0, 0.014410688348468901, 4.3158372875155492e-05 ],
	[ 'tiny.c6.cl', [0.015625, 0.015625], [128, 128], [1, 1], 1 - 2**-20, 1, 0.0001220703125, 0.0001220703125, 1.1479347783046793e-205, 0.057262698432794371, 0.00069053396600248786 ],
	[ 'tiny.mixed', [0.00390625, 0.01171875, 0], [64, 128, 256], [1, 1, 2], 0.95, 1024, 0.035714285714285712, 0.0390625, 2.3214850013129778e-115, 14.819066590607269, 0.33071891388307384 ],
	[ 'pop.frac', [1, 2], [0.5, 0.25], [1, 3], 0.95, 1, 4, 6.5, 0.97592458827848816, 22.130034257662928, 4.2720018726587652 ],
	[ 'pop.one', [0, 1], [1, 1], [1, 1], 0.95, 1, 0.5, 0.5, 0.012658903992144949, 2.7858216954694495, 0.5 ],
);

# lower limits of the "tiny" rows, as [mantissa, binary exponent]
my %MPMATH = (
	'tiny.c4' => [ 0.8303629855194722, -51 ],
	'tiny.c7' => [ 0.74859443791845305, -349 ],
	'tiny.c10' => [ 0.63392521371529972, -2733 ],
	'tiny.c14' => [ 0.95425407124908291, -43606 ],
	'tiny.c6.cl' => [ 0.57585648918117109, -680 ],
	'tiny.mixed' => [ 0.57169479004106497, -380 ],
);

for my $c (@CASES) {
	my ($name, $count, $pop, $std, $cl, $per, $crude, $adj, $lo, $hi, $se) = @$c;
	$lo = $MPMATH{$name}[0] * 2**$MPMATH{$name}[1] if $MPMATH{$name};
	my $r = eval { age_standardize($count, $pop, $std, conf_level => $cl, per => $per) };
	if (!$r) { fail("$name: died: $@") for 1 .. 6; next }
	near($r->{crude_rate},  $crude, 1e-9, "$name: crude_rate");
	near($r->{adj_rate},    $adj,   1e-9, "$name: adj_rate");
	near($r->{se},          $se,    1e-9, "$name: se");
	near($r->{conf_int}[1], $hi,    1e-9, "$name: conf_int upper");
	if ($lo == 0) {
		is($r->{conf_int}[0], 0, "$name: conf_int lower is 0, below the smallest NV");
	} else {
		near($r->{conf_int}[0], $lo, 1e-9, "$name: conf_int lower");
	}
	# the rate form gives the same interval: count = rate * pop is exact here
	my @rate = map { $count->[$_] / $pop->[$_] } 0 .. $#$count;
	my $q = eval { age_standardize(rate => \@rate, pop => $pop, stdpop => $std,
		conf_level => $cl, per => $per) };
	is_deeply($q ? $q->{conf_int} : undef, $r->{conf_int}, "$name: rate form, same interval");
}

# every validation path, each by its whole message
my @c = (5, 20, 55, 60); my @n = (1000, 3000, 4000, 2000); my @w = (2000, 3000, 3000, 2000);
sub usage_err { my $msg = shift; qr/^age_standardize: error: \Q$msg\E\n\z/m }
sub plain_err { my $msg = shift; qr/\Aage_standardize: \Q$msg\E\n\z/ }

# conf_level is open at both ends
throws_ok { age_standardize(\@c, \@n, \@w, conf_level => 0) }
	usage_err('conf_level must be between 0 and 1'), 'conf_level 0 is refused';
throws_ok { age_standardize(\@c, \@n, \@w, conf_level => 1) }
	usage_err('conf_level must be between 0 and 1'), 'conf_level 1 is refused';
throws_ok { age_standardize(\@c, \@n, \@w, conf_level => 'high') }
	usage_err('conf_level is not a number'), 'a non-numeric conf_level is refused';
throws_ok { age_standardize(\@c, \@n, \@w, per => 'lots') }
	usage_err('per is not a number'), 'a non-numeric per is refused';
throws_ok { age_standardize(\@c, \@n, \@w, undef, 1) }
	usage_err('an option name is undefined'), 'an undefined option name is refused';

# required arguments
for my $t (
	[ 'no pop',      [ count => [1], stdpop => [1] ] ],
	[ 'no stdpop',   [ count => [1], pop => [1] ] ],
	[ 'pop a hash',  [ count => [1], pop => {}, stdpop => [1] ] ],
	[ 'only count',  [ [1] ] ],
) {
	my ($name, $args) = @$t;
	throws_ok { age_standardize(@$args) }
		usage_err("'pop' and 'stdpop' array refs are required"), "$name is refused";
}
throws_ok { age_standardize(pop => [1, 2], stdpop => [1, 1]) }
	usage_err("supply either 'count' or 'rate'"), 'neither count nor rate is refused';
throws_ok { age_standardize(count => {}, pop => [1, 2], stdpop => [1, 1]) }
	usage_err("supply either 'count' or 'rate'"), 'a count that is not an array is refused';

# lengths: each check alone, the others satisfied
throws_ok { age_standardize([1, 2], [10, 10], [1, 1, 1]) }
	plain_err('pop and stdpop must have the same length'), 'stdpop longer than pop';
throws_ok { age_standardize([1, 2, 3], [10, 10], [1, 1]) }
	plain_err('count and pop length mismatch'), 'count longer than pop';
throws_ok { age_standardize(rate => [0.1], pop => [10, 10], stdpop => [1, 1]) }
	plain_err('rate and pop length mismatch'), 'rate shorter than pop';

# totals, then strata
my $total = 'total population and standard population must be positive';
throws_ok { age_standardize([1, 2], [-10, 10], [1, 1]) } plain_err($total),
	'a population summing to 0 is refused';
throws_ok { age_standardize([1, 2], [10, 10], [0, 0]) } plain_err($total),
	'a standard population of all zeros is refused';
throws_ok { age_standardize([1, 2], [10, 10], [-1, 0]) } plain_err($total),
	'a negative standard population total is refused';
throws_ok { age_standardize([], [], []) } plain_err($total), 'no strata at all is refused';
throws_ok { age_standardize([1, 2], [0, 10], [1, 1]) }
	plain_err('stratum 0 has non-positive population'), 'a zero stratum population is refused';
throws_ok { age_standardize([1, 2, 3], [5, -1, 3], [1, 1, 1]) }
	plain_err('stratum 1 has non-positive population'), 'a negative stratum population is refused, by index';

done_testing();
