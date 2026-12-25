#!/usr/bin/env perl
# table_one(): the frame shapes, the tests it runs itself, and the level order,
# each against the module's own functions on the same numbers.
#
# Provenance: a mutation run of _table_one_xs() and its helpers in LikeR.xs
# (2026-12-20, when table_one() moved into XS for 0.3508) left 97 mutants that
# changed table_one()'s output on a random corpus and that no test caught;
# each block below kills some of them.  A second run, with this file, left 13
# such mutants and the perl-side run 5; the blocks on infinite values, tied
# frame values, the rank and chi-squared tests, UV level order and the leak
# checks were added for those.  They are this module's own
# mechanics, which R's tableone does not share, so the expectations are the
# module's own mean(), sd(), t_test(), oneway_test(), aov() and the README's
# formats, as in t/table_one.t.  t/table_one.R.datasets.t holds the R values.
#
# The p-values are compared with ==: table_one() computes the t and F tests
# with the same code t_test() and oneway_test() run (t_two_sample_se(),
# c_oneway_test()), so any difference is a bug, not rounding.

require 5.010;
use strict;
use warnings FATAL => 'all';
use Config;
use Test::More;
use Test::Exception;
use Test::LeakTrace 'no_leaks_ok';
use Stats::LikeR qw(table_one mean sd t_test oneway_test aov);

# "mean (sd)" as table_one() prints it at $d places.
sub ms {
	my ($d, @x) = @_;
	return Stats::LikeR::_format_nv('f', $d, mean(\@x)) . ' ('
	     . Stats::LikeR::_format_nv('f', $d, @x > 1 ? sd(\@x) : 0) . ')';
}
sub row_for {
	my ($t, $var, $level) = @_;
	$level = '' unless defined $level;
	for my $r (@$t) { return $r if $r->{variable} eq $var && $r->{level} eq $level }
	return undef;
}
sub levels { [ map { $_->{level} } grep { $_->{level} ne '' } @{ $_[0] } ] }

# Every key of every row, in each of the four shapes.  The AoA puts the group
# column second, so neither it nor a variable is at position 0.
{
	my @x   = (1.5, 2, 4, 7, 3.25, 8);
	my @arm = qw(b a b a b a);
	my @s   = qw(m f m m f m);
	my @a = @x[1, 3, 5];
	my @b = @x[0, 2, 4];
	my $want = sub {
		my ($xv, $sv) = @_;
		return [
			{ variable => $xv, level => '', type => 'continuous',
			  a => ms(2, @a), b => ms(2, @b), Overall => ms(2, @x),
			  p_value => t_test(\@a, \@b)->{p_value}, test => 't-test' },
			{ variable => $sv, level => '', type => 'categorical',
			  p_value => undef, test => undef },
			{ variable => $sv, level => 'f', type => 'categorical',
			  a => '1 (33.3%)', b => '1 (33.3%)', Overall => '2 (33.3%)' },
			{ variable => $sv, level => 'm', type => 'categorical',
			  a => '2 (66.7%)', b => '2 (66.7%)', Overall => '4 (66.7%)' },
		];
	};
	# The 2 x 2 has expected counts under 5, so chisq_test() warns, which
	# table_one() keeps to itself; its p-value is t/table_one.t's business.
	my $strip = sub { my $t = shift; $t->[1]{p_value} = undef; $t->[1]{test} = undef; $t };
	my @aoh = map { { x => $x[$_], arm => $arm[$_], s => $s[$_] } } 0 .. $#x;
	my %hoa = (x => [@x], arm => [@arm], s => [@s]);
	my %hoh = map { (sprintf('r%d', $_) => $aoh[$_]) } 0 .. $#x;	# r0 .. r5 sort as 0 .. 5
	my @aoa = map { [ $x[$_], $arm[$_], $s[$_] ] } 0 .. $#x;
	is_deeply($strip->(table_one(\@aoh, by => 'arm', vars => [qw(x s)])), $want->('x', 's'), 'AoH: every key of every row');
	is_deeply($strip->(table_one(\%hoa, by => 'arm', vars => [qw(x s)])), $want->('x', 's'), 'HoA: every key of every row');
	is_deeply($strip->(table_one(\%hoh, by => 'arm', vars => [qw(x s)])), $want->('x', 's'), 'HoH: every key of every row');
	is_deeply($strip->(table_one(\@aoa, by => 1, vars => [0, 2])), $want->(0, 2), 'AoA, by at position 1: every key of every row');
	my $t = table_one(\@aoh, by => 'arm', vars => ['s']);
	ok(defined $t->[0]{p_value} && $t->[0]{test} eq 'chi-squared', 'the categorical row has its chi-squared p-value');

	# Without by, one Overall column and no p_value or test key at all.
	is_deeply(table_one(\@aoa, vars => [0]),
		[ { variable => 0, level => '', type => 'continuous', Overall => ms(2, @x) } ],
		'no by: Overall only, and no p_value key');
	# by with a single group: that group's column, still no test.
	is_deeply(table_one({ x => [1, 2, 3], g => [qw(k k k)] }, by => 'g', vars => ['x']),
		[ { variable => 'x', level => '', type => 'continuous', k => ms(2, 1, 2, 3), Overall => ms(2, 1, 2, 3) } ],
		'a by column of one group: no p_value key');
}

# Rows that are not rows.
{
	my $t = table_one([ { x => 1 }, undef, { x => 3 } ], vars => ['x']);
	is($t->[0]{Overall}, ms(2, 1, 3), 'AoH: an undef row is no row');
	$t = table_one([ { s => 'a' }, undef, { s => 'b' } ]);
	is_deeply(levels($t), [qw(a b)], 'AoH: an undef row is no row, not a row of NA');
	is(row_for($t, 's', 'a')->{Overall}, '1 (50.0%)', '...and is not counted');
	$t = table_one([ [1], undef, [3] ], vars => [0]);
	is($t->[0]{Overall}, ms(2, 1, 3), 'AoA: an undef row is no row');
	throws_ok { table_one([ { x => 1 }, 5 ], vars => ['x']) }
		qr/^table_one: row 1 is not a HASH reference/, 'AoH: a row that is not a hash';
	throws_ok { table_one({ r1 => { x => 1 }, r2 => undef }, vars => ['x']) }
		qr/^table_one: row 'r2' is not a HASH reference/, 'HoH: an undef row';
	throws_ok { table_one({ r1 => { x => 1 }, r2 => 5 }, vars => ['x']) }
		qr/^table_one: row 'r2' is not a HASH reference/, 'HoH: a row that is a number';
	# A HoA value that is not an array is a column of no rows.
	$t = table_one({ x => [1, 2, 3], n => 5 });
	is_deeply([ map { [ $_->{variable}, $_->{level} ] } @$t ],
		[ [ 'n', '' ], [ 'n', 'NA' ], [ 'x', '' ] ], 'HoA: a value that is not an array reads as undef');
	is($t->[2]{Overall}, ms(2, 1, 2, 3), '...beside the column that is one');
	# So is one blessed into ARRAY that is not an array: rownames() counts it
	# as no rows.  Up to 0.3507 table_one() died on it.
	$t = table_one({ x => [1, 2, 3], y => bless(\(my $s = 7), 'ARRAY') });
	is_deeply([ map { [ $_->{level}, $_->{Overall} ] } grep { $_->{variable} eq 'y' } @$t ],
		[ [ '', undef ], [ 'NA', '3 (100.0%)' ] ], 'HoA: a value blessed into ARRAY that is not one reads as undef');
}

# Columns with nothing in them.
{
	is_deeply(table_one({ x => [] }), [ { variable => 'x', level => '', type => 'categorical' } ],
		'an empty HoA column: a header and no levels');
	my $t = table_one({ x => [undef, undef], y => [1, 2] }, vars => ['x']);
	is_deeply(levels($t), ['NA'], 'a column of undef is categorical, all NA');
	is(row_for($t, 'x', 'NA')->{Overall}, '2 (100.0%)', '...every row of it');
	# A group with no numbers is an empty cell; the test runs on the rest.
	$t = table_one({ x => [1, 2, undef, 4, 5], g => [qw(a a b c c)] }, by => 'g');
	is($t->[0]{b}, '', 'a group with no numbers is an empty cell');
	is($t->[0]{p_value}, t_test([1, 2], [4, 5])->{p_value}, '...and the t test runs on the two that have some');
}

# A flat hash is one row of scalars, as rownames(), view() and write_table()
# read it, and as R's data.frame(a = 1, b = "x") recycles each scalar to one
# row (R 4.6.1, src/library/base/man/data.frame.Rd).  Up to 0.3507 table_one()
# found no rows in it.
{
	is_deeply(table_one({ a => 1, b => 'x' }), [
		{ variable => 'a', level => '', type => 'continuous', Overall => '1.00 (0.00)' },
		{ variable => 'b', level => '', type => 'categorical' },
		{ variable => 'b', level => 'x', type => 'categorical', Overall => '1 (100.0%)' },
	], 'a flat hash: one row');
	is_deeply(table_one({ a => undef }),
		[ { variable => 'a', level => '', type => 'categorical' },
		  { variable => 'a', level => 'NA', type => 'categorical', Overall => '1 (100.0%)' } ],
		'a flat hash of an undef value: one row, NA');
	my $t = table_one({ a => 2.5, g => 'k' }, by => 'g');
	is($t->[0]{k}, '2.50 (0.00)', 'a flat hash: the by value is its one group');
}

# Numbers as table_one() reads them.
{
	# A column is continuous only when every defined cell is a number, the
	# first included.
	my $c = table_one({ x => ['abc', 1, 2] });
	is($c->[0]{type}, 'categorical', 'a first cell that is not a number makes the column categorical');
	# mean() divides the total by n where it can; its last bits show at 17
	# places.
	for my $x ([0.1, 0.2, 0.4], [1 / 3, 2 / 3, 1.1, 0.7, 0.3], [map { 1 / $_ } 1 .. 9]) {
		is(table_one({ x => $x }, digits => 17)->[0]{Overall}, ms(17, @$x),
			"mean() and sd() to 17 places: @{[ scalar @$x ]} values");
	}
	# types => continuous takes the cells that look like numbers, strings
	# among them, and leaves the rest out.
	my $t = table_one({ x => ['1.5', 'abc', '2', 4, undef, ' 3 '] }, types => { x => 'continuous' });
	is($t->[0]{Overall}, ms(2, 1.5, 2, 4, 3), 'numeric strings are numbers, other strings are left out');
	# mean() rescales a total that overflows; so must table_one().
	$t = table_one({ x => [1e308, 1e308, 1e308] });
	is($t->[0]{Overall}, ms(2, 1e308, 1e308, 1e308), 'a total that overflows: the mean is still 1e308');
	# ...and a total whose lanes overflow to +Inf and -Inf, which fold to NaN.
	# $big, the largest power of two the NV holds, overflows on every width.
	my $big = 1;
	$big *= 2 until $big * 2 == 9**9**9;
	my @lanes = ($big, -$big, 0, 0, $big, -$big, 0, 0, $big, -$big);
	$t = table_one({ x => \@lanes });
	like($t->[0]{Overall}, qr/^0\.00 /, 'lanes at +Inf and -Inf: the mean is 0, not NaN');
	is($t->[0]{Overall}, ms(2, @lanes), '...as mean()\'s is');
	# mean() compensates its sum: 1e16 + 1 is 1e16 in a double.
	$t = table_one({ x => [1e16, 1, -1e16, 1] }, digits => 3);
	like($t->[0]{Overall}, qr/^0\.500 /, 'the sum is compensated, as mean()\'s is');
	is($t->[0]{Overall}, ms(3, 1e16, 1, -1e16, 1), '...and the sd is sd()\'s');
	# An sd far below its mean: sd() keeps its digits by the sum of the
	# deviations it carries.
	my @x = map { 1e9 + $_ } 0.125, 0.25, 0.5, 0.75;
	$t = table_one({ x => \@x }, digits => 9);
	is($t->[0]{Overall}, ms(9, @x), 'a spread of 1e-9 of the mean: the sd is sd()\'s');
}

# The t test: Welch's, over the two groups with numbers, NaN dropped.
{
	my $nan = 9**9**9 / 9**9**9;
	my $t = table_one({ x => [5, 1, 2, 3], g => [qw(a b b b)] }, by => 'g');
	ok(exists $t->[0]{p_value} && !defined $t->[0]{p_value}, 'the first group has one number: no t test');
	$t = table_one({ x => [1, 2, 3, 5, 8], g => [qw(a a b b b)] }, by => 'g');
	is($t->[0]{p_value}, t_test([1, 2], [3, 5, 8])->{p_value}, 'a group of two: the t test runs');
	$t = table_one({ x => [1, 2, $nan, 4, 3, 5, 8], g => [qw(a a a a b b b)] }, by => 'g');
	is($t->[0]{p_value}, t_test([1, 2, 4], [3, 5, 8])->{p_value}, 'a NaN is left out of the test');
	$t = table_one({ x => [1, 2, $nan, 3, 5, 8], g => [qw(a a b b b b)] }, by => 'g');
	is($t->[0]{p_value}, t_test([1, 2], [3, 5, 8])->{p_value}, 'a NaN in the second group too');
	$t = table_one({ x => [1, $nan, 3, 5, 8], g => [qw(a a b b b)] }, by => 'g');
	ok(!defined $t->[0]{p_value}, 'a group left with one number once its NaN goes: no test');
	# The low part of the mean t_test() adds to the difference (t_test_moments()).
	my @x = map { 2**33 + $_ * 2**-13 } 0, 1, 2, 4, 5, 9, 10;
	my @y = map { 2**33 + $_ * 2**-13 } 0, 1, 3, 5, 9;
	$t = table_one({ x => [@x, @y], g => [ ('a') x 7, ('b') x 5 ] }, by => 'g');
	is($t->[0]{p_value}, t_test(\@x, \@y)->{p_value}, 'a mean no NV holds: t_test()\'s p-value to the bit');
	# An infinite value: t_test() gives NaN, and so does table_one().
	my $inf = 9**9**9;
	for my $at ([ [1, 2, $inf], [3, 4, 5] ], [ [1, 2, 3], [4, $inf, 5] ]) {
		my ($a, $b) = @$at;
		$t = table_one({ x => [@$a, @$b], g => [qw(a a a b b b)] }, by => 'g');
		is("$t->[0]{p_value}", "" . t_test($a, $b)->{p_value}, "an infinite value: t_test()'s p-value");
	}
	# The first group with numbers need not be the first group.
	$t = table_one({ x => [undef, undef, 1, 2, 4, 3, 5, 9], g => [qw(a a b b b c c c)] }, by => 'g');
	is($t->[0]{test}, 't-test', 'an empty first group: two groups are left, a t test');
	is($t->[0]{p_value}, t_test([1, 2, 4], [3, 5, 9])->{p_value}, '...between the second and the third');
	# Only one group has numbers: nothing to test.
	$t = table_one({ x => [1, 2, undef, undef], g => [qw(a a b b)] }, by => 'g');
	ok(exists $t->[0]{p_value} && !defined $t->[0]{p_value}, 'one group with numbers: no test');
}

# The ANOVA: oneway_test(var_equal => 1) over the groups with numbers, or
# aov() when one of them has a single number.
{
	my $nan = 9**9**9 / 9**9**9;
	my %df = (x => [1, 2, 3, undef, undef, 4, 6, 5, 8, 9, 7],
	          g => [qw(a a a b b c c c d d d)]);
	my $t = table_one(\%df, by => 'g');
	is($t->[0]{test}, 'anova', 'an empty group among four: an ANOVA of the other three');
	is($t->[0]{p_value}, oneway_test([[1, 2, 3], [4, 6, 5], [8, 9, 7]], var_equal => 1)->{Group}{'Pr(>F)'},
		'...whose p-value is oneway_test()\'s');
	$t = table_one({ x => [1, 2, 3, 4, $nan, 5, 8, 9], g => [qw(a a a b b c c c)] }, by => 'g');
	ok(exists $t->[0]{p_value} && !defined $t->[0]{p_value},
		'a group left with one number once its NaN goes: oneway_test() refuses it, so no test');
	$t = table_one({ x => [1, $nan, 2, 9, 3, 4, 6, 5, 8], g => [qw(a a a a b b c c c)] }, by => 'g');
	is($t->[0]{p_value}, oneway_test([[1, 2, 9], [3, 4], [6, 5, 8]], var_equal => 1)->{Group}{'Pr(>F)'},
		'a NaN is left out of the ANOVA, and the rest of its group kept');
	my %one = (x => [1, 2, 3, 4, 6, 5, 8], g => [qw(a a a b c c c)]);
	$t = table_one(\%one, by => 'g');
	is($t->[0]{p_value}, aov({ value => [1, 2, 3, 4, 6, 5, 8], grp => [qw(a a a b c c c)] }, 'value ~ grp')->{grp}{'Pr(>F)'},
		'a group of one number: aov()\'s p-value');
}

# The rank tests and the chi-squared test, which the perl runs.
{
	# Wilcoxon over the two groups that have numbers.
	my $t = table_one({ x => [undef, undef, 1, 2, 4, 3, 5, 9], g => [qw(a a b b b c c c)] },
		by => 'g', nonparametric => 1);
	is($t->[0]{test}, 'wilcoxon', 'nonparametric, an empty first group: Wilcoxon on the other two');
	is($t->[0]{p_value}, Stats::LikeR::wilcox_test([1, 2, 4], [3, 5, 9])->{p_value}, '...whose p-value is wilcox_test()\'s');
	# A categorical variable of one level has no association to test.
	$t = table_one({ s => [qw(u u u u)], g => [qw(a a b b)] }, by => 'g');
	ok(exists $t->[0]{p_value} && !defined $t->[0]{p_value}, 'a single level: no chi-squared test');
	# chisq_test()'s warning about small expected counts stays inside.  A
	# warn() from within a __WARN__ handler goes straight to STDERR, so that
	# is where to look.
	my $err = '';
	{
		local *STDERR;
		open STDERR, '>', \$err or die "in-memory STDERR: $!";
		$t = table_one({ s => [qw(u v u v u)], g => [qw(a a b b b)] }, by => 'g');
	}
	is($t->[0]{test}, 'chi-squared', 'small expected counts: the chi-squared test runs');
	is($err, '', '...without a warning');
}
throws_ok { table_one({ x => [1] }, digits => 'abc') } qr/table_one: error: digits is not a number$/m,
	'digits that is not a number is named';
throws_ok { table_one({ x => [1] }, pct_digits => 'abc') } qr/table_one: error: pct_digits is not a number$/m,
	'pct_digits that is not a number is named';

# Level order.  Numbers sort as perl's `$a <=> $b || $a cmp $b` does, NA last;
# anything else, NaN included, as strings.
{
	my $lv = sub { levels(table_one({ s => [@_] }, types => { s => 'categorical' })) };
	is_deeply($lv->(qw(10 9 QA)), [qw(10 9 QA)], 'a level that is not a number: string order');
	is_deeply($lv->(qw(10 9 8 7 6 5 4 3 2 NaN)), [qw(10 2 3 4 5 6 7 8 9 NaN)], 'a NaN level: string order');
	is_deeply($lv->(qw(-1 -1.5 0 -0.5 2 1.5)), [qw(-1.5 -1 -0.5 0 1.5 2)], 'integers among fractions: by value, not by integer part');
	is_deeply($lv->('1.0', '1', '01', '2'), ['01', '1', '1.0', '2'], 'numerically equal levels: by string');
	is_deeply($lv->(qw(10 -3 NA 2 -1.5)), [qw(-3 -1.5 2 10 NA)], 'negative and fractional levels, NA last');
	is_deeply($lv->(reverse(1 .. 25), 'NA'), [ 1 .. 25, 'NA' ], 'NA last among 25 levels');
	# Integers compare exactly where an IV holds them and an NV does not tell
	# them apart; the strings sort the other way.
	my $iv_exact = $Config{ivsize} >= 8 || 9007199254740993 != 9007199254740992;
	is_deeply($lv->(qw(09007199254740993 9007199254740992)),
		$iv_exact ? [qw(9007199254740992 09007199254740993)] : [qw(09007199254740993 9007199254740992)],
		'2**53 and 2**53 + 1: in numeric order where an IV holds them');
	is_deeply($lv->(qw(-9007199254740992 -9007199254740993)),
		$iv_exact ? [qw(-9007199254740993 -9007199254740992)] : [qw(-9007199254740992 -9007199254740993)],
		'-2**53 and -2**53 - 1: in numeric order where an IV holds them');
	my $uv_exact = $Config{ivsize} >= 8 || 18446744073709551615 != 18446744073709551614;
	is_deeply($lv->(qw(018446744073709551615 18446744073709551614)),
		$uv_exact ? [qw(18446744073709551614 018446744073709551615)] : [qw(018446744073709551615 18446744073709551614)],
		'2**64 - 2 and 2**64 - 1: in numeric order where a UV holds them');
	is_deeply($lv->(qw(18446744073709551615 5 -1 7 18446744073709551000 0 3 -9)),
		[qw(-9 -1 0 3 5 7 18446744073709551000 18446744073709551615)], 'UVs above every IV');
}

# More groups than levels.
{
	my $t = table_one({ s => [qw(u v u v u)], g => [qw(a b c d e)] }, by => 'g');
	is_deeply([ map { $t->[1]{$_} } qw(a b c d e Overall) ],
		[ '1 (100.0%)', '0 (0.0%)', '1 (100.0%)', '0 (0.0%)', '1 (100.0%)', '3 (60.0%)' ],
		'five groups, two levels: each count in its place');
}

# Two group names that are output columns: both are named.
throws_ok { table_one({ x => [1, 2, 3], g => [qw(test Overall k)] }, by => 'g') }
	qr/^table_one: the 'g' column has a group named 'Overall', 'test', which is also the name of an output column$/m,
	'every clashing group is named';

# A frame value that is a tied scalar: FETCHed for the reference it holds.
{
	package ScalarOf;
	sub TIESCALAR { my ($c, $v) = @_; return bless \$v, $c }
	sub FETCH { return ${ $_[0] } }
}
{
	my %hoa = (y => [4, 5, 6]);
	tie $hoa{x}, 'ScalarOf', [1, 2, 3];
	is(table_one(\%hoa, vars => ['x'])->[0]{Overall}, ms(2, 1, 2, 3), 'HoA: a tied column');
	my %hoh = (r1 => { x => 1 }, r3 => { x => 3 });
	tie $hoh{r2}, 'ScalarOf', { x => 2 };
	is(table_one(\%hoh, vars => ['x'])->[0]{Overall}, ms(2, 1, 2, 3), 'HoH: a tied row');
	my %by = (x => [1, 2, 4, 8]);
	tie $by{g}, 'ScalarOf', [qw(a a b b)];
	is(table_one(\%by, by => 'g', vars => ['x'])->[0]{b}, ms(2, 4, 8), 'HoA: a tied by column');
}

# A tied cell is FETCHed once, and what FETCH returns is what is counted, not
# what the scalar held when it was tied.
{
	package CountFetch;
	our $n = 0;
	sub TIESCALAR { my ($c, $v) = @_; return bless \$v, $c }
	sub FETCH { $n++; return ${ $_[0] } }
}
for my $shape (qw(AoH HoA HoH AoA)) {
	for my $want ([ 7, 'continuous' ], [ 'w', 'categorical' ]) {
		my ($v, $kind) = @$want;
		my @col = $kind eq 'continuous' ? (1, 2, 3) : qw(u u v);
		my ($df, $var);
		if ($shape eq 'AoH') { $df = [ map { { x => $_ } } @col ]; $var = 'x' }
		elsif ($shape eq 'HoA') { $df = { x => [@col] }; $var = 'x' }
		elsif ($shape eq 'HoH') { $df = { map { ("r$_" => { x => $col[$_] }) } 0 .. $#col }; $var = 'x' }
		else { $df = [ map { [$_] } @col ]; $var = 0 }
		my $cell = $shape eq 'AoH' ? \$df->[2]{x} : $shape eq 'HoA' ? \$df->{x}[2]
		         : $shape eq 'HoH' ? \$df->{r2}{x} : \$df->[2][0];
		tie $$cell, 'CountFetch', $v;
		$CountFetch::n = 0;
		my $t = table_one($df, vars => [$var]);
		is($CountFetch::n, 1, "$shape $kind: the tied cell is FETCHed once");
		if ($kind eq 'continuous') {
			is($t->[0]{Overall}, ms(2, 1, 2, 7), "$shape $kind: its FETCHed value is the one summarized");
		} else {
			is_deeply(levels($t), [qw(u w)], "$shape $kind: its FETCHed value is the level counted");
		}
	}
}

# Every path that builds SVs: the t test and ANOVA worked out in C, the rank
# tests and aov() through the perl, the chi-squared table, and the level sort.
{
	my %df = (x => [1, 2, 4, 3, 5, 9, 6, 7, 8, 2], s => [qw(u v u w v u 3 1 2 u)],
	          g => [qw(a a a b b b c c c c)], h => [qw(p p p p p q q q q q)]);
	for my $np (0, 1) {
		for my $by (qw(g h)) {
			no_leaks_ok { table_one(\%df, by => $by, nonparametric => $np) }
				"no leaks: by $by, nonparametric => $np";
		}
	}
	no_leaks_ok { table_one({ x => [1, 2, 3, 4, 6, 5, 8], g => [qw(a a a b c c c)] }, by => 'g') }
		'no leaks: the aov() fallback';
	no_leaks_ok { eval { table_one({ x => [1, 2], g => [qw(test k)] }, by => 'g') } }
		'no leaks: a clashing group name';
}

done_testing();
