#!/usr/bin/env perl
#
# cor() at the edges a mutation analysis of 2026-12-24 found untested or wrong:
# answers past 1, columns whose sum overflows, tied arguments and rows, and
# references where numbers belong.  t/cor.R.scipy.t holds the reference suites.
#
# Provenance: R 4.6.1, options(digits=17), as cor(x, y) of the vectors quoted
# beside each value; the overflow cases also from mpmath at mp.dps = 60, from
# the defining sums over the same integers.  Both give:
#   cor(c(7,6,5,4),       c(1,2,4,3))         = -0.8
#   cor(c(7,-7,-7,-7),    c(1,2,4,3))         = -0.774596669241483377
#   cor(c(7,-7,-7,0),     c(1,2,4,3))         = -0.674199862463242086
#   cor(c(7,6,-4,-7),     c(1,2,4,3))         = -0.842654801264408468
#   cor(c(2,2,2,2,2,1,1), c(1,2,3,4,5,7,6))   = -0.790569415042094833
#   cor(cbind(c(1,2,3,4), c(2,1,5,1)))[1,2]   =  0.068199433947047347
# @OFFSET_R is cor() of the six columns of @OFFSET, from both as well.
# @KILLER comes from t/cor.edges.killer.pl, which is run by hand.
# R's CLAMP() in src/library/stats/src/cov.c is why |r| <= 1 there.
require 5.010;
use strict;
use warnings FATAL => 'all';
use Test::More;
use Stats::LikeR 'cor';

my $HAVE_LEAKTRACE;
BEGIN {
	$HAVE_LEAKTRACE = eval {
		require Test::LeakTrace;
		Test::LeakTrace->import('no_leaks_ok');
		1;
	};
}

{ package t::Cell; # a tied scalar that counts its FETCHes and never caches a value
  our $n = 0;
  sub TIESCALAR { my ($c, $v) = @_; return bless { v => $v }, $c }
  sub FETCH { $n++; return $_[0]{v} }
  sub STORE { die 'cor() stored into its input' } }
{ package t::Arr; # the same for an array
  our $n = 0;
  sub TIEARRAY  { my $c = shift; return bless { a => [@_] }, $c }
  sub FETCH     { $n++; return $_[0]{a}[ $_[1] ] }
  sub FETCHSIZE { return scalar @{ $_[0]{a} } } }
{ package t::Num; use overload '0+' => sub { ${ $_[0] } }, fallback => 1; }

sub tied_arr { tie my @a, 't::Arr', @_; return \@a }
# Measured worst error is 1.2e-16; 1e-14 leaves room for x87 builds.
sub near { my ($g, $w, $n) = @_; local $Test::Builder::Level = $Test::Builder::Level + 1;
	ok(defined $g && abs($g - $w) <= 1e-14, $n) or diag("got $g want $w") }
sub mat_near { my ($g, $w, $n) = @_; local $Test::Builder::Level = $Test::Builder::Level + 1;
	my $bad = @$g != @$w;
	for my $i (0 .. $#$w) {
		$bad ||= @{ $g->[$i] } != @{ $w->[$i] };
		$bad ||= grep { !(abs($g->[$i][$_] - $w->[$i][$_]) <= 1e-14) } 0 .. $#{ $w->[$i] };
	}
	ok(!$bad, $n) }
sub dies_like { my ($c, $re, $n) = @_; local $Test::Builder::Level = $Test::Builder::Level + 1;
	my $ok = eval { $c->(); 1 }; like($ok ? 'lived' : $@, $re, $n) }

my @METHODS = qw(pearson spearman kendall);

# 1. |r| <= 1.  Up to 0.3507 about one exactly linear pair in five gave 1 + 2**-52
#    or more, so sqrt(1 - r**2) was NaN.
{
	my $s = 12345;
	my $rnd = sub { $s = ($s * 1103 + 12347) % 1048576; return $s / 1048583 };
	my ($vec, $mat, $cross, $off) = (0, 0, 0, 0);
	for my $k (1 .. 400) {
		my $n = 3 + $k % 8;
		my ($a, $b) = ($rnd->() + 0.1, $rnd->());
		my @x = map { $rnd->() } 1 .. $n;
		my @up = map { $a * $_ + $b } @x;
		my @dn = map { $b - $a * $_ } @x;
		my ($ru, $rd) = (cor(\@x, \@up), cor(\@x, \@dn));
		$vec++ if $ru > 1 || $rd < -1;
		$off++ if abs($ru - 1) > 1e-13 || abs($rd + 1) > 1e-13;
		my @m = map { [ $x[$_], $up[$_], $dn[$_], $x[$_], $up[$_] ] } 0 .. $n - 1;
		$mat++   if grep { abs($_) > 1 } map { @$_ } @{ cor(\@m) };
		$cross++ if grep { abs($_) > 1 } map { @$_ } @{ cor(\@m, \@m) };
	}
	is($vec,   0, 'linear pairs: no |r| above 1, vectors');
	is($mat,   0, 'linear pairs: no |r| above 1, cor(X)');
	is($cross, 0, 'linear pairs: no |r| above 1, cor(X, Y)');
	is($off,   0, 'linear pairs: r is 1 or -1 to 1e-13');
}

# 2. Columns whose sum or deviations overflow an NV.  $top is the largest power
#    of two, so $top / 4 * 7 is finite and the sum of two of them is not, at
#    every NV width.
{
	my $inf = 9**9**9;
	my $top = 1;
	$top *= 2 while $top * 2 < $inf;
	my $u = $top / 4;
	my @y = (1, 2, 4, 3);
	for my $c ([ [ 7, 6, 5, 4 ],    -0.8,                  'sum overflows' ],
	           [ [ 7, -7, -7, -7 ], -0.774596669241483377, 'sum overflows below' ],
	           [ [ 7, -7, -7, 0 ],  -0.674199862463242086, 'only a deviation overflows' ],
	           [ [ 7, 6, -4, -7 ],  -0.842654801264408468, 'a partial sum overflows' ]) {
		my ($x, $want, $name) = @$c;
		my @big = map { $_ * $u } @$x;
		near(cor(\@big, \@y), $want, "$name: x");
		near(cor(\@y, \@big), $want, "$name: y");
		near(cor(\@big, \@big), 1, "$name: self");
		mat_near(cor([ map { [ $big[$_], $y[$_] ] } 0 .. 3 ]), [ [ 1, $want ], [ $want, 1 ] ], "$name: matrix");
	}
	# no value here is past NV_MAX / 4, yet the sum is infinite
	my $v = $top / 4;
	near(cor([ ($v) x 5, ($v / 2) x 2, ($v) x 28 ], [ 1 .. 35 ]), cor([ (2) x 5, (1) x 2, (2) x 28 ], [ 1 .. 35 ]),
		'a sum of moderate values overflows');
	for my $x ([ 1, 2, $inf, 3 ], [ -$inf, 2, $inf, 3 ], [ $top, $top, $inf, 3 ]) {
		my $r = cor($x, \@y);
		ok($r != $r, "an infinite value still gives NaN (@$x)");
	}
	# a spread far below the mean: 7 * $u plus a few units 40 bits further down
	near(cor([ map { 7 * $u + $_ * $u * 2**-40 } 0, 3, 1, 4 ], \@y), cor([ 0, 3, 1, 4 ], \@y),
		'an overflowing sum of nearly equal values');
	my $r = cor([ 7 * $u, 6 * $u, undef, 4 * $u ], \@y);
	ok($r != $r, 'an undef among overflowing values still gives NaN');
}

# 3. Tied arguments, rows and arrays.  Up to 0.3507 cor() of a tied array of
#    rows returned 1, and a tied row was read as what it held before the tie.
{
	my @M    = ([ 1, 2 ], [ 2, 1 ], [ 3, 5 ], [ 4, 1 ]);
	my $r    = 0.068199433947047347;
	my $want = [ [ 1, $r ], [ $r, 1 ] ];
	for my $where (0, 1, 3) {
		my @stale = map { [@$_] } @M;
		$stale[$where] = [ 100, -100 ];
		tie $stale[$where], 't::Cell', $M[$where];
		$t::Cell::n = 0;
		mat_near(cor(\@stale), $want, "x with row $where tied");
		is($t::Cell::n, 1, "x with row $where tied: one FETCH");
		mat_near(cor(\@M, \@stale), $want, "y with row $where tied");
	}
	my $t = tied_arr(@M);
	$t::Arr::n = 0;
	mat_near(cor($t), $want, 'a tied array of rows');
	is($t::Arr::n, 4, 'a tied array of rows: one FETCH per row');
	mat_near(cor(\@M, $t), $want, 'a tied array of rows as y');
	mat_near(cor(tied_arr(map { tied_arr(@$_) } @M)), $want, 'a tied array of tied rows');

	my ($tx, $ty) = (tied_arr(1, 2, 3, 4), tied_arr(2, 1, 5, 1));
	$t::Arr::n = 0;
	near(cor($tx, $ty), $r, 'two tied vectors');
	is($t::Arr::n, 8, 'two tied vectors: one FETCH per cell');

	tie my $x, 't::Cell', [ 1, 2, 3, 4 ];
	tie my $y, 't::Cell', [ 2, 1, 5, 1 ];
	tie my $u, 't::Cell', undef;
	tie my $m, 't::Cell', 'kendall';
	near(cor($x, $y), $r, 'tied scalars holding x and y');
	is(cor([ 1, 2, 3 ], [ 1, 3, 2 ], $m), cor([ 1, 2, 3 ], [ 1, 3, 2 ], 'kendall'), 'a tied method');
	mat_near(cor(\@M, $u), $want, 'a tied undef leaves y out');
	SKIP: {
		skip 'Test::LeakTrace not installed', 2 unless $HAVE_LEAKTRACE;
		no_leaks_ok(sub { cor($t); cor(\@M, $t); cor($tx, $ty) }, 'tied inputs: no leaks');
		no_leaks_ok(sub { eval { cor([ [ 1, 2 ], [ 2, 1 ], 3 ]) }; eval { cor([ {}, {} ]) } }, 'refused inputs: no leaks');
	}
}

# 4. References where numbers belong.  An array of hashes, and rows after an
#    undef, were taken for a vector, and cor() of a lone vector is 1.
{
	my $re = sub { my $i = shift; qr/^cor: x must be a vector of numbers or a matrix \(array ref of array refs\), but element $i is a reference/ };
	dies_like(sub { cor([ { a => 1, b => 2 }, { a => 2, b => 1 } ]) }, $re->(0), 'an array of hashes is refused');
	dies_like(sub { cor([ undef, [ 1, 2 ], [ 3, 4 ] ]) }, $re->(1), 'rows after an undef are refused');
	dies_like(sub { cor([ 1, 2, \3 ], undef, 'kendall') }, $re->(2), 'a reference at the end is refused');
	is(cor([ 3, 1, 2 ]), 1, 'cor of one vector is 1');
	is(cor([ 3, undef, 'a' ]), 1, 'cor of one vector is 1 whatever it holds');
	is(cor([ map { my $v = $_; bless \$v, 't::Num' } 3, 1, 2 ]), 1, 'cor of one vector of overloaded numbers is 1');
	my $r = cor([ 1, [2], 3 ], [ 1, 2, 4 ]);
	ok($r != $r, 'a reference in x beside a y is not a number: NaN');
}

# 5. A mean that an NV cannot hold.  Each column sits on an offset of 1 / epsilon,
#    where the NVs are the integers, so its mean is off by up to half a unit and
#    r is right only if the sum of the deviations is taken back out.  Six columns
#    reach all four lanes of cor_row_pearson() and its tail.
{
	my @OFFSET = ([ 0, 1, 1, 3, 0, 2, 5 ], [ 1, 0, 0, 2, 7, 1, 1 ], [ 4, 4, 1, 0, 0, 3, 1 ],
	              [ 0, 0, 1, 0, 0, 2, 1 ], [ 3, 1, 4, 1, 5, 9, 2 ], [ 6, 5, 3, 5, 8, 9, 7 ]);
	my @OFFSET_R = (
		[ 1, -0.288589532738233779, -0.328394788714592669, 0.369970036697971857, -0.225215641644363018, 0.104010193498468752 ],
		[ -0.288589532738233779, 1, -0.552697110356727342, -0.336241449936034580, 0.198050426437346204, 0.481392739065583422 ],
		[ -0.328394788714592669, -0.552697110356727342, 1, 0.0682788741998918872, 0.0857259499023664220, 0.0527871721643263891 ],
		[ 0.369970036697971857, -0.336241449936034580, 0.0682788741998918872, 1, 0.729707828181555589, 0.356820620070031552 ],
		[ -0.225215641644363018, 0.198050426437346204, 0.0857259499023664220, 0.729707828181555589, 1, 0.622219190511412358 ],
		[ 0.104010193498468752, 0.481392739065583422, 0.0527871721643263891, 0.356820620070031552, 0.622219190511412358, 1 ]);
	my $eps = 1;
	$eps /= 2 while 1 + $eps / 2 > 1;
	my $base = 1 / $eps;
	my @col  = map { [ map { $base + $_ } @$_ ] } @OFFSET;
	my @rows = map { my $i = $_; [ map { $_->[$i] } @col ] } 0 .. 6;
	mat_near(cor(\@rows), \@OFFSET_R, 'offset columns: cor(X)');
	mat_near(cor(\@rows, \@rows), \@OFFSET_R, 'offset columns: cor(X, X)');
	mat_near([ map { my $x = $_; [ map { cor($x, $_) } @col ] } @col ], \@OFFSET_R, 'offset columns: vectors');
	# the same columns scaled until the square of a deviation underflows, which
	# makes cor_centre() rescale them; every value itself is a normal number
	my $top = 1;
	$top *= 2 while $top * 2 < 9**9**9;
	my @tiny = map { [ map { $_ * (4 / $top) } @$_ ] } @col;
	mat_near([ map { my $x = $_; [ map { cor($x, $_) } @tiny ] } @tiny ], \@OFFSET_R, 'tiny offset columns: vectors');
}

# 6. The sorts' heapsort, which takes over when introsort's partitions go badly.
{
	my @KILLER = (
		0, 24, 2, 25, 4, 26, 6, 27, 8, 28, 10, 29, 12, 30, 14, 31, 16, 32, 18, 33, 20, 34,
		22, 35, 36, 37, 38, 39, 40, 41, 42, 43, 44, 45, 46, 47, 48, 49, 50, 51, 52, 53,
		54, 55, 56, 57, 58, 59, 60, 61, 1, 3, 5, 7, 9, 11, 13, 15, 17, 19, 21, 23, 62, 63,
		64, 65, 66, 67, 68, 69, 70, 71, 72, 73, 74, 75, 76, 77, 78, 79, 80, 81, 82, 83,
		84, 85, 86, 87, 88, 89, 90, 91, 92, 93, 94, 95, 96, 97, 98, 99);
	my @y = map { ($_ * 37) % 100 } 0 .. 99;
	is(scalar(@KILLER), 100, 'the killer sequence has 100 values');
	my $s = 0; # concordant less discordant pairs, by definition
	for my $i (1 .. 99) {
		$s += ($KILLER[$i] <=> $KILLER[$_]) * ($y[$i] <=> $y[$_]) for 0 .. $i - 1;
	}
	my @rows = map { [ $KILLER[$_], $y[$_] ] } 0 .. 99;
	my $rho = cor(\@KILLER, \@y); # both are permutations of 0 .. 99, so Pearson's r is rho
	near(cor(\@KILLER, \@y, 'spearman'), $rho, 'heapsort: spearman');
	near(cor(\@KILLER, \@y, 'kendall'), $s / 4950, 'heapsort: kendall');
	near(cor(\@rows, undef, 'spearman')->[0][1], $rho, 'heapsort: spearman matrix');
	near(cor(\@rows, undef, 'kendall')->[0][1], $s / 4950, 'heapsort: kendall matrix');
}

# 7. A row that changes length while the matrix is read: its missing cells are
#    NaN and its extra ones ignored.
{
	package t::Hook;
	sub TIESCALAR { my ($c, $v, $f) = @_; return bless { v => $v, f => $f }, $c }
	sub FETCH { $_[0]{f}->(); return $_[0]{v} }
	sub STORE { }
	package main;
	my $r0 = 0.068199433947047347;
	my $fresh = sub {
		my $f = shift;
		my @m = ([ 0, 2 ], [ 2, 1 ], [ 3, 5 ], [ 4, 1 ]);
		tie $m[0][0], 't::Hook', 1, sub { $f->(\@m) };
		return \@m;
	};
	my $r = cor($fresh->(sub { $#{ $_[0][2] } = 0 }));
	ok($r->[0][0] == 1 && $r->[0][1] != $r->[0][1], 'a row cut to one cell gives NaN');
	$r = cor($fresh->(sub { $_[0][1] = [ 9 ]; @{ $_[0][2] } = () }), [ map { [$_] } 1, 2, 3, 4 ]);
	ok($r->[0][0] != $r->[0][0] && $r->[1][0] != $r->[1][0], 'a row emptied gives NaN');
	mat_near(cor($fresh->(sub { push @{ $_[0][2] }, (99) x 50 })), [ [ 1, $r0 ], [ $r0, 1 ] ], 'a row that grew is read to its old width');
}

# 8. Refusals no other test reaches.
{
	my @M = ([ 1, 2, 3 ], [ 2, 1, 3 ], [ 3, 5, 3 ], [ 4, 1, 3 ]);
	dies_like(sub { &cor() }, qr/^cor: error: expected 1 to 3 arguments, got 0/m, 'no arguments');
	dies_like(sub { &cor([ 1, 2 ], [ 2, 1 ], 'pearson', 1) }, qr/^cor: error: expected 1 to 3 arguments, got 4/m, 'four arguments');
	dies_like(sub { cor(\@M) }, qr/^cor: standard deviation is 0 in x column 2/, 'a constant last x column');
	dies_like(sub { cor([ map { [ @$_[0, 1] ] } @M ], \@M) }, qr/^cor: standard deviation is 0 in y column 2/, 'a constant last y column');
	# An undef method is refused by decision (2026-12-26): it is more likely a
	# mistake than a request for the default.  R's match.arg() takes NULL as
	# "pearson".  Reading the undef also warns, which FATAL would make the error.
	no warnings 'uninitialized';
	my $re = qr/^cor: error: unknown method ''/m;
	dies_like(sub { cor([ 1, 2, 3 ], [ 1, 2, 4 ], undef) }, $re, 'an undef method: vectors');
	dies_like(sub { cor([ map { [ @$_[0, 1] ] } @M ], undef, undef) }, $re, 'an undef method: a matrix');
	tie my $undef, 't::Cell', undef;
	dies_like(sub { cor([ 1, 2, 3 ], [ 1, 2, 4 ], $undef) }, $re, 'an undef method: a tied scalar');
}

# 9. cor(X, Y) with X the wider, and with Y the longer.  Every cross matrix
#    tested before had no fewer columns in y than in x, and every y of the wrong
#    length was too short, so two mutants lived through the whole suite on
#    2026-12-26 (Kimi K3.1 Pro proposed both): storing the diagonal of 1s of
#    cor(X) in cor(X, Y) as well, which leaves extra cells in the rows past y's
#    width, and `ny != nrows' written `ny < nrows', which drops y's extra rows.
#
#    Values: R 4.6.2, options(digits=17), cor(x, y, method = m) with
#      x <- cbind(1:4, 4:1, c(2,3,4,5.5), c(3,2,1,5)); y <- cbind(c(1,2,4,3), c(2,1,1,7))
#    R says "incompatible dimensions" for the shapes refused here.
{
	my @X = ([ 1, 4, 2, 3 ], [ 2, 3, 3, 2 ], [ 3, 2, 4, 1 ], [ 4, 1, 5.5, 5 ]);
	my @Y = ([ 1, 2 ], [ 2, 1 ], [ 4, 1 ], [ 3, 7 ]);
	my %R = (
		pearson  => [ [ 0.80000000000000004, 0.67419986246324204 ], [ -0.80000000000000004, -0.67419986246324204 ],
		              [ 0.73497409198409880, 0.74813718123899753 ], [ -0.22677868380553634, 0.93435318430231351 ] ],
		spearman => [ [ 0.80000000000000004, 0.31622776601683794 ], [ -0.80000000000000004, -0.31622776601683794 ],
		              [ 0.80000000000000004, 0.31622776601683794 ], [ -0.40000000000000002, 0.94868329805051388 ] ],
		kendall  => [ [ 0.66666666666666674, 0.18257418583505536 ], [ -0.66666666666666674, -0.18257418583505536 ],
		              [ 0.66666666666666674, 0.18257418583505536 ], [ -0.33333333333333337, 0.91287092917527690 ] ],
	);
	for my $m (@METHODS) {
		for my $q (1, 2) { # columns of y
			my @y    = map { [ @$_[ 0 .. $q - 1 ] ] } @Y;
			my $want = [ map { [ @$_[ 0 .. $q - 1 ] ] } @{ $R{$m} } ];
			my $got  = cor(\@X, \@y, $m);
			is(join(',', map { scalar @$_ } @$got), join(',', ($q) x 4), "$m: 4 columns by $q: each row has $q cell(s)");
			mat_near($got, $want, "$m: 4 columns by $q: the values");
		}
		dies_like(sub { cor([ @X[ 0 .. 2 ] ], \@Y, $m) }, qr/^cor: x and y must have the same number of rows \(3 vs 4\)/,
			"$m: a y with one row more than x is refused");
		dies_like(sub { cor([ @X[ 0, 1 ] ], [ @Y, @Y ], $m) }, qr/^cor: x and y must have the same number of rows \(2 vs 8\)/,
			"$m: a y with many rows more than x is refused");
	}
}

done_testing;
