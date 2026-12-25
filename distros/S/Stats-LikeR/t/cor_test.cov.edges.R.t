#!/usr/bin/env perl
#
# cor_test(method => 'pearson') and cov() of columns so large or so small that
# their sums, or the squares or products of their deviations, leave the range
# of an NV; and tied scalars holding either function's arguments.  Up to 0.3507
# cor_test() gave estimate 0 with p = 1 around 1e160 and NaN around 1e-170,
# and cov() gave NaN.  The later blocks are cases a mutation run of 2026-12-24
# found no test for.
#
# Provenance: R 4.6.1, options(digits=17).  With x = c(7,6,5,4) and
# y = c(1,2,4,3), cor.test(s * x, y) gives the same for s = 1, 1e160, 1e-170
# and 2^1021: estimate -0.80000000000000004, t -1.8856180831641276, p
# 0.19999999999999979, conf.int -0.99560025046658562 0.69695344529932213.
# The first three are exactly -4/5, -sqrt(32)/3 and 1/5.  cov(x, y) is -4/3,
# and cov(2^1021 * x, y) is -2.9961552247705263e+307, which is 2^1021 times
# that; cov(2^1021 * x, 2^1021 * y) is -Inf, and cov(c(1,2,Inf), 1:3) is NaN.
# The values of the later blocks are R's as well, from the calls quoted there.
require 5.010;
use strict;
use warnings FATAL => 'all';
use Test::More;
use Stats::LikeR qw(cor cor_test cov);

{ package t::Cell; # a tied scalar that never caches its value
  sub TIESCALAR { my ($c, $v) = @_; return bless [$v], $c }
  sub FETCH { return $_[0][0] }
  sub STORE { } }

sub dies_like { my ($c, $re, $n) = @_; local $Test::Builder::Level = $Test::Builder::Level + 1;
	my $ok = eval { $c->(); 1 }; like($ok ? 'lived' : $@, $re, $n) }

# Measured worst relative error over ten 64-bit perls of all three NV widths is
# 7.4e-16, so 1e-13 leaves a factor of 130 for x87 builds and other libms.
sub near { my ($g, $w, $n) = @_; local $Test::Builder::Level = $Test::Builder::Level + 1;
	ok(defined $g && abs($g - $w) <= 1e-13 * abs($w), $n) or diag('got ' . (defined $g ? $g : 'undef') . " want $w") }

my $inf = 9**9**9;
my $top = 1; # the largest power of two an NV holds
$top *= 2 while $top * 2 < $inf;
my $root = 1; # its square overflows, and the square of 1 / $root underflows
$root *= 2 while $root * $root < $inf;

my @x = (7, 6, 5, 4);
my @y = (1, 2, 4, 3);
sub times_ { my $s = shift; return [ map { $_ * $s } @_ ] }

for my $c ([ 1, 'ordinary' ], [ $top / 4, 'the sum overflows' ], [ $root * 8, 'squares overflow' ],
           [ 1 / $root / 8, 'squares underflow' ], [ 4 / $top, 'near the smallest normal number' ]) {
	my ($s, $name) = @$c;
	for my $side (qw(x y)) {
		my ($a, $b) = $side eq 'x' ? (times_($s, @x), \@y) : (\@y, times_($s, @x));
		my $r = cor_test($a, $b);
		near($r->{estimate},    -0.8,          "cor_test, $name in $side: estimate");
		near($r->{statistic},   -sqrt(32) / 3, "cor_test, $name in $side: t");
		near($r->{p_value},     0.2,           "cor_test, $name in $side: p");
		near($r->{conf_int}[0], -0.99560025046658562, "cor_test, $name in $side: lower limit");
		near($r->{conf_int}[1],  0.69695344529932213, "cor_test, $name in $side: upper limit");
		cmp_ok($r->{estimate}, '==', cor($a, $b), "cor_test, $name in $side: cor()'s value to the last bit");
	}
}
for my $c ([ [ (0.1) x 6 ], 'a constant column' ], [ [ 1, 2, $inf, 3, 5, 4 ], 'an infinite value' ], [ [ ($top) x 6 ], 'a huge constant column' ]) {
	my ($a, $name) = @$c;
	for my $r (cor_test($a, [ 1, 2, 4, 3, 6, 5 ]), cor_test([ 1, 2, 4, 3, 6, 5 ], $a)) {
		ok(!(grep { $_ == $_ } @$r{qw(estimate statistic p_value)}, @{ $r->{conf_int} }), "cor_test, $name: NaN throughout");
	}
}

{
	my $u = $top / 4;
	near(cov(\@x, \@y), -4 / 3, 'cov: ordinary');
	near(cov(times_($u, @x), \@y) / $u, -4 / 3, 'cov: the sum of x overflows');
	near(cov(\@y, times_($u, @x)) / $u, -4 / 3, 'cov: the sum of y overflows');
	near(cov(times_($u, @x), times_(1 / $u, @y)), -4 / 3, 'cov: huge against tiny');
	# mean -7/4: dx = (35, -21, -21, 7) / 4, dy = (-3, -1, 3, 1) / 2, sum -140/8, over 3
	near(cov(times_($u, 7, -7, -7, 0), \@y) / $u, -35 / 6, 'cov: only a deviation overflows');
	near(cov(times_($top / 2, (1, -1) x 4), [ (1, -1) x 4 ]) / $top, 4 / 7, 'cov: only the sum of products overflows');
	cmp_ok(cov(times_($u, @x), times_($u, @y)), '==', -$inf, 'cov: a covariance past the largest NV is -Inf');
	cmp_ok(cov(times_($u, @x), times_($u, @x)), '==', $inf, 'cov: a variance past the largest NV is Inf');
	cmp_ok(cov([ ($top) x 4 ], \@y), '==', 0, 'cov: a huge constant column has covariance 0');
	cmp_ok(cov([ ($top) x 4 ], [ (0) x 4 ]), '==', 0, 'cov: a huge constant column against zeros');
	for my $r (cov([ 1, 2, $inf ], [ 1, 2, 3 ]), cov([ 1, 2, 3 ], [ 1, 2, -$inf ]), cov([ $top, $top, $inf ], [ 1, 2, 3 ])) {
		ok($r != $r, 'cov: an infinite value gives NaN');
	}
}

# Tied scalars.  A tied scalar keeps the last value it FETCHed, so each call
# gets ones that have not been read.
{
	my $fresh = sub { my @t; $#t = $#_; tie $t[$_], 't::Cell', $_[$_] for 0 .. $#_; return \@t };
	my $t = $fresh->(\@x, \@y);
	near(cov($t->[0], $t->[1]), -4 / 3, 'cov: tied scalars holding x and y');
	$t = $fresh->('kendall');
	near(cov(\@x, \@y, $t->[0]), -8, 'cov: a tied method');
	$t = $fresh->(\@x, \@y);
	near(cor_test($t->[0], $t->[1])->{estimate}, -0.8, 'cor_test: tied scalars holding x and y');
	$t = $fresh->(\@x, \@y);
	near(cor_test(x => $t->[0], y => $t->[1])->{estimate}, -0.8, 'cor_test: the same, named');
	$t = $fresh->('method', 'kendall');
	is(cor_test(\@x, \@y, $t->[0] => $t->[1])->{method}, 'kendall', 'cor_test: a tied option name and value');
}

# cov() by each method: x <- c(3,1,4,1,5,9,2); y <- c(2,7,1,8,2,8,1).
{
	my @u = (3, 1, 4, 1, 5, 9, 2);
	my @v = (2, 7, 1, 8, 2, 8, 1);
	near(cov(\@u, \@v), 0.90476190476190477, 'cov: pearson'); # 19/21
	near(cov(\@u, \@v, 'spearman'), -0.375, 'cov: spearman');
	near(cov(\@u, \@v, 'kendall'), -2, 'cov: kendall');
	for my $m (qw(pearson spearman kendall)) {
		for my $c (cov([ 3, undef, 4, 1 ], [ 2, 7, 1, 8 ], $m), cov([ 2, 7, 1, 8 ], [ 3, 1, 4, undef ], $m)) {
			ok($c != $c, "cov: an undef on one side gives NaN, $m");
		}
		my $r = cor_test([ 7, 6, 5, 4, 9 ], [ 1, 2, 4, 3, undef ], method => $m);
		is($r->{estimate}, cor_test(\@x, \@y, method => $m)->{estimate}, "cor_test: a pair with an undef y is dropped, $m");
		$r = cor_test([ 7, 9, 6, 5, 4 ], [ 1, 'abc', 2, 4, 3 ], method => $m);
		is($r->{estimate}, cor_test(\@x, \@y, method => $m)->{estimate}, "cor_test: a pair with a non-numeric y is dropped, $m");
	}
	# On an offset of 1 / epsilon the mean is not an NV, and the sum of the
	# deviations has to be taken back out.  cov() of the integers is -53/42.
	my $eps = 1;
	$eps /= 2 while 1 + $eps / 2 > 1;
	my $base = 1 / $eps;
	near(cov([ map { $base + $_ } 0, 1, 1, 3, 0, 2, 5 ], [ map { $base + $_ } 1, 0, 0, 2, 7, 1, 1 ]), -53 / 42, 'cov: means an NV cannot hold');
}

# A perfect correlation: cor.test(1:6, 2 * 1:6)$conf.int is 1 1, p 0, t Inf.
for my $s (1, -1) {
	my $r = cor_test([ 1 .. 6 ], [ map { 2 * $s * $_ } 1 .. 6 ]);
	near($r->{conf_int}[$_], $s, "cor_test, r = $s: limit $_") for 0, 1;
	is($r->{p_value}, 0, "cor_test, r = $s: p");
	cmp_ok($r->{statistic}, '==', $s * $inf, "cor_test, r = $s: t");
}

# Spearman's two-sided tail just past rho = 0, S = 58 against 56:
# cor.test(1:7, c(7,2,3,5,1,4,6), method = "spearman")$p.value.  And the last n
# with an exact p: z <- (1:1290 * 37) %% 1291; cor.test(1:1290, z, ...), whose
# asymptotic p is 0.30536551648216925.
{
	my $r = cor_test([ 1 .. 7 ], [ 7, 2, 3, 5, 1, 4, 6 ], method => 'spearman');
	near($r->{p_value}, 0.96349206349206351, 'cor_test, spearman: the tail S lies in');
	$r = cor_test([ 1 .. 1290 ], [ map { ($_ * 37) % 1291 } 1 .. 1290 ], method => 'spearman');
	near($r->{p_value}, 0.30532168291065287, 'cor_test, spearman: n = 1290 is exact');
	my @z = map { ($_ * 37) % 1297 } 1 .. 1291;
	is(cor_test([ 1 .. 1291 ], \@z, method => 'spearman')->{p_value},
		cor_test([ 1 .. 1291 ], \@z, method => 'spearman', exact => 0)->{p_value}, 'cor_test, spearman: n = 1291 is not');
}

# Refusals.
{
	my $re = qr/^cor_test: error: x and y must be array references/m;
	dies_like(sub { cor_test(\@x, $_) }, $re, 'cor_test: a y that is not an array') for undef, 3, {};
	dies_like(sub { cor_test($_, \@y) }, $re, 'cor_test: an x that is not an array') for undef, {};
	dies_like(sub { cov(\@x, $_) }, qr/^cov: error: second argument 'y' must be an ARRAY reference/m, 'cov: a y that is not an array') for undef, 3, {};
	dies_like(sub { cov($_, \@y) }, qr/^cov: error: first argument 'x' must be an ARRAY reference/m, 'cov: an x that is not an array') for undef, 3, {};
	dies_like(sub { cor_test(\@x, [ 1, 2, 3 ]) }, qr/^incompatible dimensions/, 'cor_test: unequal lengths');
	dies_like(sub { cor_test([ 1, 2, undef ], [ 3, 1, 2 ], method => $_) }, qr/^not enough finite observations/, "cor_test: two complete pairs, $_") for qw(pearson spearman kendall);
}

done_testing;
