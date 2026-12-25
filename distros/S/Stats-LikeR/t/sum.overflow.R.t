#!/usr/bin/env perl
# sum() whose running total overflows although the true sum is finite.
#
# Provenance: R 4.6.1 (long double accumulator) gives
# sum(c(1e308, 1e308, -1e308)) = 1e308 and sum(c(1e308, 1e308, -1e308, 5e307))
# = 1.5e308 (options(digits=17)); this module returned Inf for both.  A sum
# that truly exceeds the NV range stays Inf as in R (sum(c(1e308,1e308)) is
# Inf).  The scaling is by an exact power of two, so the results are exact
# and compared with is().
#
# A total that overflows to NaN rather than to an infinity is recovered the
# same way since 0.3508.  The four lanes of the array scan fold one lane at
# +Inf with another at -Inf into NaN, and a running +Inf meeting a -Inf
# argument does the same; the module returned NaN for each case below.
# R 4.6.2 (options(digits=17)) gives:
#   x <- c(1e308,-1e308,0,0,1e308,-1e308,0,0,1e308,-1e308)
#   sum(x) = 0, mean(x) = 0, sd(x) = Inf, var(x) = Inf
#   sum(c(1e308,1e308,-Inf)) = -Inf, mean(c(1e308,1e308,-Inf)) = -Inf
#   sum(c(-1.7e308,1e308,-1.7e308,Inf)) = Inf, and mean() the same
#   sum(c(NaN,1e308,1e308)) = NaN, sum(c(Inf,-Inf,1e308)) = NaN
# x does not overflow on a long double or __float128 NV, so each case is also
# run with $big, the largest power of two the NV holds, which overflows on
# every width; the true answers are the same.  sd() and var() of x square
# deviations of 1e308, which overflow a double (R's Inf) and not a wider NV,
# so their expectation is this perl's own arithmetic on the same deviations.
require 5.010;
use strict;
use warnings FATAL => 'all';
use Stats::LikeR qw(:all);
use Test::More;

my $inf = 9**9**9;
is(sum(1e308, 1e308, -1e308), 1e308, 'list form');
is(sum([1e308, 1e308, -1e308]), 1e308, 'array ref form');
is(sum([1e308, 1e308, -1e308, 5e307]), 1.5e308, 'four values');
is(sum([1e308, 1e308, -1e308, -1e308]), 0, 'cancels to 0');
# 2e308 is past a double and inside a long double or __float128, so what a
# true overflow gives is whatever this perl's own arithmetic gives: Inf on a
# double build, 2e308 on the wider ones.
is(sum([1e308, 1e308]), 1e308 + 1e308, 'a sum past the NV range is what perl\'s own + gives');
is(sum([-1e308, -1e308]), -1e308 - 1e308, 'and so is the negative one');
is(sum([$inf, 1]), $inf, 'infinite input');
is(sum([$inf, -$inf]) != sum([$inf, -$inf]) ? 'nan' : 'num', 'nan', 'Inf - Inf is NaN');
is(sum([1, 2, 3]), 6, 'ordinary path');

sub is_nan { my $x = shift; return $x != $x }
my $big = 1;
$big *= 2 until $big * 2 == $inf;
for my $m ([1e308, '1e308'], [$big, '$big']) {
	my ($b, $name) = @$m;
	my @x = ($b, -$b, 0, 0, $b, -$b, 0, 0, $b, -$b);
	is(sum(\@x), 0, "lanes at +Inf and -Inf ($name): sum is 0");
	is(sum(@x), 0, "the same as a list ($name)");
	is(mean(\@x), 0, "lanes at +Inf and -Inf ($name): mean is 0");
	# var() sums six squared deviations and divides by 9; the expectation
	# multiplies once and divides once.  For $big every step is exact but the
	# division, so they agree to the bit; for 1e308 on a wide NV the squares
	# round, and the two orders differ by a few ulps.  1e-12 relative leaves
	# over 1e3 times that headroom even at a double's 2.2e-16 ulp.
	my $want_var = (6 * $b * $b) / 9;
	for my $r ([var => var(\@x), $want_var], [sd => sd(\@x), sqrt($want_var)]) {
		my ($fn, $got, $want) = @$r;
		if ($want == $inf) { is($got, $inf, "$fn ($name) is Inf, as in R") }
		else { cmp_ok(abs($got - $want), '<=', 1e-12 * $want, "$fn ($name) is this NV's own answer") }
	}
	is(sum($b, $b, -$inf), -$inf, "running +Inf meets -Inf ($name): sum is -Inf");
	is(sum([$b, $b, -$inf]), -$inf, "the same in an array ($name)");
	is(mean([$b, $b, -$inf]), -$inf, "the same, mean ($name)");
	is(sum([-1.7 * $b, $b, -1.7 * $b, $inf]), $inf, "a lane at -Inf meets an Inf argument ($name): sum is Inf");
	is(mean([-1.7 * $b, $b, -1.7 * $b, $inf]), $inf, "the same, mean ($name)");
	ok(is_nan(sum([$inf / $inf, $b, $b])), "a NaN argument still gives NaN ($name)");
	ok(is_nan(sum([$inf, -$inf, $b])), "Inf and -Inf arguments still give NaN ($name)");
	ok(is_nan(mean([$b, $b, $inf / $inf, -$b])), "and mean of a NaN with an overflow is NaN ($name)");
}
done_testing();
