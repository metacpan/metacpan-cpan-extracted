#!/usr/bin/env perl
# fisher_test(): the defects and the test gaps that the 2026-12-23 mutation
# analysis of its C code found, fixed in 0.3508.
#
# 1. Hash keys were C strings.  A column key past Latin-1 was reported missing,
#    and of two keys alike up to a NUL the first was read twice, for a wrong
#    p-value.  The expected value is the same table given as an array.
# 2. A tied scalar holding the table was refused, and a tied element holding a
#    row was not FETCHed: the row it held before it was tied was read.
# 3. A tied cell whose FETCH dropped the row being read was a segfault.
# 4. An odds ratio past 1/DBL_EPSILON = 4503599627370496 has no root in the
#    bracket it is searched for in, and the search went on without one.
# 5. nrow * ncol wrapped a 32-bit size_t.
# 6. r x c tables with more than 512 nodes at one stage, where the node table
#    grows: only tests under EXTENDED_TESTING had one.
# 7. The messages of most refusals, which tests matched only as "it died".
#
# Provenance of the numbers:
#   * @rxc: the "exact" column is a rational sum printed to 25 digits, by
#     t/fisher_test.rxc.exact.py 3.45254e-7 (that file says how to re-run it).
#     The 2 x 3 table of total 1e7 is the same sum over the 55 tables with its
#     margins, by Python's math.comb and fractions.  The two 5 x 6 tables are
#     too large for either and have R 4.6.1's
#     fisher.test(x, workspace = 2e7)$p.value at 17 digits.
#   * Section 4: R 4.6.1 stops on this table for two.sided and less ("f() values
#     at end points not of opposite sign"), and for greater gives
#     conf.int = 8736.787, Inf and the estimate 4.5036e+15.
#   * @two: R 4.6.1, as said there.
# R and SciPy have no tied values, so sections 2, 3 and 5 are this module's own.

require 5.010;
use strict;
use warnings FATAL => 'all';
use Config;
use Test::More;
use Test::LeakTrace 'no_leaks_ok';
use Stats::LikeR 'fisher_test';

sub close_to {
	my ($got, $exp, $tol, $name) = @_;
	my $err = abs($got - $exp) / abs $exp;
	ok($err <= $tol, $name) or diag("got $got, expected $exp, relative error $err > $tol");
}

{
	package Tied;
	sub TIESCALAR { my ($class, $value, $code) = @_; return bless { v => $value, code => $code, n => 0 }, $class }
	sub FETCH {
		my $self = shift;
		$self->{n}++;
		if (my $code = delete $self->{code}) { $code->() }
		return $self->{v};
	}
}

# 1. hash keys
{
	my $wide = chr 0x263A; # sorts after 'y'
	my $latin = "caf\xE9";
	(my $upgraded = $latin) .= $wide;
	chop $upgraded; # the same string as $latin, held in UTF-8
	my @cases = (
		[ 'a column key past Latin-1', 'y', $wide, 'y', $wide ],
		[ 'a Latin-1 column key', $latin, 'y', $latin, 'y' ],
		[ 'a Latin-1 column key held in UTF-8', $upgraded, 'y', $upgraded, 'y' ],
		[ 'a Latin-1 column key held both ways', $latin, 'y', $upgraded, 'y' ],
		[ 'column keys that differ after a NUL', "x\0a", "x\0b", "x\0a", "x\0b" ],
		[ 'a column key that is another up to a NUL', 'x', "x\0a", 'x', "x\0a" ],
	);
	my $want = fisher_test([ [10, 2], [3, 15] ]);
	for my $c (@cases) {
		my ($name, @k) = @$c;
		my %t = (a => { $k[0] => 10, $k[1] => 2 }, b => { $k[2] => 3, $k[3] => 15 });
		is_deeply(scalar eval { fisher_test(\%t) }, $want, $name) or diag $@;
	}
	is_deeply(fisher_test({ "r\0a" => { x => 10, y => 2 }, "r\0b" => { x => 3, y => 15 } }), $want,
		'row keys that differ after a NUL');
	is_deeply(fisher_test({ $wide => { x => 3, y => 15 }, r => { x => 10, y => 2 } }), $want,
		'a row key past Latin-1');
	ok(!eval { fisher_test({ a => { x => 1, $wide => 2 }, $wide => { x => 1, y => 2 } }); 1 }, 'a missing wide key croaks');
	my $e = quotemeta $wide;
	like($@, qr/^Row '$e' is missing column key '$e'/, 'the message has both keys as characters');
}

# 2. tied values
{
	my $want = fisher_test([ [30, 1], [4, 9] ], alternative => 'less', conf_level => 0.9);
	my @opt = (alternative => 'less', conf_level => 0.9);
	my $obj = tie my $table, 'Tied', [ [30, 1], [4, 9] ];
	is_deeply(scalar eval { fisher_test($table, @opt) }, $want, 'a tied scalar holding an array') or diag $@;
	is($obj->{n}, 1, '... is FETCHed once');
	tie my $hash, 'Tied', { a => { x => 30, y => 1 }, b => { x => 4, y => 9 } };
	is_deeply(scalar eval { fisher_test($hash, @opt) }, $want, 'a tied scalar holding a hash') or diag $@;

	my @a = ([1, 1], [4, 9]); # the tie hides [1, 1]
	$obj = tie $a[0], 'Tied', [30, 1];
	is_deeply(fisher_test(\@a, @opt), $want, 'a tied element holding an array row');
	is($obj->{n}, 1, '... is FETCHed once');
	my %h = (a => { x => 1, y => 1 }, b => { x => 4, y => 9 });
	$obj = tie $h{a}, 'Tied', { x => 30, y => 1 };
	is_deeply(fisher_test(\%h, @opt), $want, 'a tied element holding a hash row');
	is($obj->{n}, 1, '... is FETCHed once');

	my @c = ([30, 1], [4, 9]);
	$obj = tie $c[1][1], 'Tied', '9'; # a string: read twice on perl 5.10 and 5.12
	is_deeply(fisher_test(\@c, @opt), $want, 'a tied cell holding a string');
	is($obj->{n}, 1, '... is FETCHed once');
	tie my $alt, 'Tied', 'less';
	tie my $level, 'Tied', 0.9;
	is_deeply(fisher_test([ [30, 1], [4, 9] ], alternative => $alt, conf_level => $level), $want, 'tied options');
}

# 3. a FETCH that drops the row, or the table, being read
{
	my $want = fisher_test([ [10, 2], [3, 15] ]);
	my $t = [ [10, 2], [3, 15] ];
	my @junk;
	tie $t->[0][0], 'Tied', 10, sub { $t->[0] = undef; @junk = map { [1 .. 9] } 1 .. 50 };
	is_deeply(scalar eval { fisher_test($t) }, $want, 'a FETCH that drops its array row') or diag $@;
	my $u = [ [10, 2], [3, 15] ];
	tie $u->[0][0], 'Tied', 10, sub { undef $u; @junk = map { [1 .. 9] } 1 .. 50 };
	is_deeply(scalar eval { fisher_test($u) }, $want, 'a FETCH that drops the table') or diag $@;
	my $h = { a => { x => 10, y => 2 }, b => { x => 3, y => 15 } };
	tie $h->{a}{x}, 'Tied', 10, sub { delete $h->{a}; @junk = map { [1 .. 9] } 1 .. 50 };
	is_deeply(scalar eval { fisher_test($h) }, $want, 'a FETCH that drops its hash row') or diag $@;
}

# 4. an odds ratio past 1/DBL_EPSILON.  The support is 3e6 points, but the
# windows looked at are a few thousand terms: 0.07 s here for the slowest.
{
	my $top = 4503599627370496;
	my @t = ([3000000, 1], [1, 2147480000]); # sample odds ratio 6.4e15
	for my $alt (qw(two.sided less greater)) {
		my $r = fisher_test(\@t, alternative => $alt);
		close_to($r->{estimate}{'odds ratio'}, $top, 1e-12, "past 1/DBL_EPSILON, $alt: the estimate is the largest that can be named");
		# 1e-4: the interval's tolerance in t/fisher_test.R.scipy.t; R prints 7 digits
		close_to($r->{conf_int}[0], 8736.787, 1e-4, '... the lower limit is R\'s') if $alt eq 'greater';
		close_to($r->{conf_int}[1], $top, 1e-12, "... $alt: the upper limit is too") if $alt ne 'greater';
	}
	# every limit past it: the interval was [1.50, 1]
	SKIP: {
		# window of 2e6 terms: 0.3 s here, 300 times that on the slowest smoker
		skip 'set EXTENDED_TESTING to run the 2^31 table', 2
			unless $ENV{EXTENDED_TESTING} || $ENV{AUTHOR_TESTING} || $ENV{RELEASE_TESTING};
		my $r = fisher_test([ [2147483647, 1], [1, 2147483647] ]);
		close_to($r->{conf_int}[0], $top, 1e-12, 'odds ratio 4.6e18: lower limit');
		close_to($r->{conf_int}[1], $top, 1e-12, 'odds ratio 4.6e18: upper limit');
	}
}

# 5. one short row many times over: 65536 x 65537 cells is 2^32 + 65536
SKIP: {
	# with a 64-bit size_t the refusal would be the machine's decision
	skip 'size_t is wider than 32 bits', 1 unless $Config{sizesize} == 4;
	my $row = [ (1) x 65537 ];
	ok(!eval { fisher_test([ ($row) x 65536 ]); 1 } && $@ =~ /65536x65537 table is too large/,
		'a cell count that wraps size_t croaks');
}

# 6. r x c p-values.  Tolerances: 1e-12 against the exact values (observed 8.1e-13
# on double, for 28,50,15/50,44,60/27,23,24, and 2.3e-13 for the rest), as
# $TOL_EXACT in t/fisher_test.R.scipy.t; 1e-11 against R, whose
# FEXACT merges path weights to 3.45e-7 (observed 1.3e-12), as its $TOL_RXC; and
# 1e-7 for the table of total 1e7, where rounding of the log weights alone is
# 2.9e-8 at worst (see FT_RXC_TOTAL_MAX in LikeR.xs; observed 5.2e-10).
# The 28,50,15 table was 1.1e-12 off in 0.3508 with illumos's lgamma() (perl 5.18.3
# on OmniOS): the log factorials now come from log().  With log(), exp(), log1p()
# and lgamma() each moved at random by up to an ulp it is 8.8e-13 at worst in 200
# runs, and was past 1e-12 in 43 of 200 before.
my @rxc = (
	[ [ [58,15,2], [14,31,47], [27,22,23] ], 3.14468178102603259941818e-17, 1e-12, 'exact' ],
	[ [ [28,50,15], [50,44,60], [27,23,24] ], 0.0002589123678012884328406367, 1e-12, 'exact' ],
	[ [ [3,4,1,2,3,4], [3,1,4,1,3,4], [4,1,0,2,3,1], [0,3,4,1,0,1] ], 0.2203459053802768705341601, 1e-12, 'exact' ],
	[ [ [2,3], [5,0], [6,0], [7,1] ], 0.04470167513644774515339733, 1e-12, 'exact' ],
	[ [ [5,9,0,0,10,6], [5,9,0,0,10,6] ], 1, 1e-12, 'exact' ],
	[ [ [0,5,0], [0,3,2], [0,0,0] ], 4 / 9, 1e-12, 'exact' ],
	[ [ map { [ (1) x 6 ] } 1 .. 4 ], 1, 1e-12, 'exact' ],
	[ [ [5000000,4999990,1], [4,4,1] ], 0.0000017999992799999279999928, 1e-7, 'exact' ],
	[ [ [4,2,1,1,4,1], [3,0,0,3,0,1], [0,4,3,0,1,4], [2,0,1,2,2,2], [1,1,4,4,3,1] ], 0.059125384997959808, 1e-11, 'R' ],
	[ [ [1,1,0,0,2,4], [4,4,2,3,3,4], [3,1,4,4,4,4], [4,4,3,2,1,0], [2,0,0,1,0,2] ], 0.44030423248330891, 1e-11, 'R' ],
);
for my $c (@rxc) {
	my ($t, $want, $tol, $src) = @$c;
	my $name = join '/', map { join ',', @$_ } @$t;
	close_to(fisher_test($t)->{p_value}, $want, $tol, "$name: p-value ($src)");
	my @tr = map { my $j = $_; [ map { $_->[$j] } @$t ] } 0 .. $#{ $t->[0] };
	close_to(fisher_test(\@tr)->{p_value}, $want, $tol, "$name, transposed: p-value ($src)");
}
# the sum of a one-sided p-value rounds to 1 + 2^-52 on a double build
cmp_ok(fisher_test([ [1, 192], [168, 177] ], alternative => 'greater')->{p_value}, '<=', 1, 'a p-value is never above 1');

# 2 x 2 tables whose window is cut from a wider support, from R 4.6.1's
# fisher.test(matrix(c(a, b, c, d), 2, byrow = TRUE), alternative = ., conf.level = .)
# at 17 digits.  Tolerances are $TOL_P and $TOL_CI of t/fisher_test.R.scipy.t,
# with 1e-4 for the estimate too: it is a root found to the same uniroot
# tolerance, and its last digits follow the search's path.
my $INF = 9**9**9;
my @two = (
	[ [ [94946,93250], [49789,97048] ], 'two.sided', 0.95, 0, 1.9846504695272174, 1.9568388313849627, 2.012829305944948 ],
	[ [ [120,3426], [2298,1793] ], 'less', 0.01, 0, 0.027338298089798246, 0, 0.021751397612993439 ],
	[ [ [165,0], [1197,4695] ], 'two.sided', 0.95, 3.5195948288576818e-111, $INF, 172.31617073775135, $INF ],
	[ [ [4620,3163], [142,1618] ], 'greater', 0.5, 0, 16.640197805047411, 16.549150926356404, $INF ],
	[ [ [2565,184], [3711,3343] ], 'two.sided', 0.95, 0, 12.554176719353725, 10.723907488024427, 14.764279058327197 ],
	[ [ [1,0], [3,0] ], 'greater', 0.5, 1, 0, 0, $INF ],
	[ [ [91337,3788], [9093,32712] ], 'greater', 0.01, 0, 86.74239083757189, 90.638000485274247, $INF ],
	[ [ [172,236], [3,12] ], 'less', 0.01, 0.98047963949770556, 2.9088429808868059, 0, 0.86566116259573322 ],
	[ [ [1,192], [168,177] ], 'greater', 0.9, 1, 0.00552058362824202, 0.0005445245073955325, $INF ],
);
for my $c (@two) {
	my ($t, $alt, $level, @want) = @$c;
	my $r = fisher_test($t, alternative => $alt, conf_level => $level);
	my @got = ($r->{p_value}, $r->{estimate}{'odds ratio'}, @{ $r->{conf_int} });
	for my $i (0 .. 3) {
		my $name = join(',', map { @$_ } @$t) . " $alt $level: " . (qw(p-value estimate lower upper))[$i];
		# p-values of 0 in R underflowed; a wider NV has them, below 1e-300
		if ($want[$i] == $INF) { cmp_ok($got[$i], '==', $INF, $name) }
		elsif ($want[$i] == 0) { cmp_ok($got[$i], '<', 1e-300, $name) }
		else { close_to($got[$i], $want[$i], $i ? 1e-4 : 1e-11, $name) }
	}
}
# an r x c p-value under the smallest double is 0, not a refusal
{
	my $r = eval { fisher_test([ [2000, 0, 0], [0, 2000, 1] ]) };
	ok($r && $r->{p_value} < 1e-300, 'an r x c p-value that underflows is returned') or diag $@;
}

# 7. every refusal, by its message
{
	my $ok = [ [1, 2], [3, 4] ];
	my @bad = (
		[ [], qr/a data reference is required/ ],
		[ [3], qr/the data must be a reference to a 2D array or hash/ ],
		[ [\1], qr/the data must be a 2D array or 2D hash/ ],
		[ [$ok, 'conf_level'], qr/odd number of named arguments/ ],
		[ [$ok, conf_level => 0], qr/conf_level must be between 0 and 1/ ],
		[ [$ok, conf_level => 1], qr/conf_level must be between 0 and 1/ ],
		[ [$ok, alternative => 'x'], qr/alternative must be 'two\.sided', 'less' or 'greater'/ ],
		[ [$ok, foo => 1], qr/unknown argument 'foo'/ ],
		[ [ [ [1, 2] ] ], qr/^Outer array must have at least 2 rows/ ],
		[ [ [ [1], [2] ] ], qr/^Each row must have at least 2 columns/ ],
		[ [ [ [1, 2], [3] ] ], qr/^All rows must have the same number of columns \(2\)/ ],
		[ [ [ [1, 2], {} ] ], qr/^Invalid 2D array structure/ ],
		[ [ [ {}, [1, 2] ] ], qr/^Invalid 2D array structure/ ],
		[ [ [ 5, [1, 2] ] ], qr/^Invalid 2D array structure/ ],
		[ [ { a => { x => 1, y => 2 } } ], qr/^Outer hash must have at least 2 keys/ ],
		[ [ { a => { x => 1 }, b => { x => 2 } } ], qr/^Inner hashes must have at least 2 keys/ ],
		[ [ { a => { x => 1, y => 2 }, b => { x => 2, y => 2, z => 2 } } ], qr/^All rows must have the same 2 column keys/ ],
		[ [ { a => { x => 1, y => 2 }, b => { x => 2, z => 2 } } ], qr/^Row 'b' is missing column key 'y'/ ],
		[ [ { a => [1, 2], b => { x => 1, y => 1 } } ], qr/^Inner elements must be hash refs/ ],
		[ [ { a => { x => 1, y => 1 }, b => [1, 2] } ], qr/^Inner elements must be hash refs/ ],
		[ [ { a => { x => 1, y => 1 }, b => 7 } ], qr/^Inner elements must be hash refs/ ],
		[ [ [ [0, 0, 0], [0, 0, 0] ] ], qr/all elements of the 2x3 table are zero/ ],
		[ [ [ [5000000, 5000000, 0], [0, 0, 1] ] ], qr/the 2x3 table's total, 10000001, is too large/ ],
	);
	for my $c (@bad) {
		my ($args, $re) = @$c;
		eval { fisher_test(@$args) };
		like($@, $re, "refused: $re");
	}
}
# R's all.equal() tolerance, 1.5e-8, decides whether rounding is warned of
{
	my @w;
	local $SIG{__WARN__} = sub { push @w, @_ };
	fisher_test([ [3 + 1e-9, 3], [4, 5] ]);
	is(scalar @w, 0, 'no warning for a cell 3e-10 from an integer, relative');
	fisher_test([ [1e-7, 3], [4, 5] ]);
	is(scalar @w, 1, 'a warning for a cell of 1e-7');
}

# leaks: each new path, answered and refused
{
	my $wide = chr 0x263A;
	my %h = (a => { x => 10, $wide => 2 }, b => { x => 3, $wide => 15 });
	my %bad = (a => { x => 10, $wide => 2 }, b => { x => 3, $wide => 'z' });
	my %short = (a => { x => 10, $wide => 2 }, b => { x => 3, y => 15 });
	my @rows = ([1, 1], [4, 9]);
	tie $rows[0], 'Tied', [30, 1];
	tie my $table, 'Tied', [ [30, 1], [4, 9] ];
	no_leaks_ok { fisher_test(\%h) } 'no leak: wide column keys';
	no_leaks_ok { eval { fisher_test(\%bad) } } 'no leak: a bad hash cell';
	no_leaks_ok { eval { fisher_test(\%short) } } 'no leak: a missing column key';
	no_leaks_ok { fisher_test(\@rows) } 'no leak: a tied row';
	no_leaks_ok { fisher_test($table) } 'no leak: a tied table';
}
done_testing;
