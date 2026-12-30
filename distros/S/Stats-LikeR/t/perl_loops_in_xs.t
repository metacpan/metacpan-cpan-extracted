#!/usr/bin/env perl
# The loops that moved from LikeR.pm to LikeR.xs in 0.3510: hosmer_lemeshow(),
# cohen_d(), smd(), cramers_v(), eta_squared(), TukeyHSD(), vif(), h2aoh(),
# concat() of HoHs, dropna(rows => ...), rename_cols() in void context, qcut(),
# interpolate(x => ...), ncol(), nrow() and col()->match.
#
# Their numbers are checked against R, SciPy and pandas in each function's own
# file (t/hosmer_lemeshow.R.t, t/vif.R.t, t/cramers_v.R.scipy.t and the rest).
# This file has what those references cannot say: perl's side of each function,
# frozen from the perl loops of 0.3509 unless a comment says the answer changed.
# Both builds were also run on the same random inputs, 1,500 or more per function,
# and differed only where a comment below says so, and in the last digit of one
# hosmer_lemeshow() statistic.
require 5.010;
use strict;
use warnings FATAL => 'all';
use utf8;
use Math::BigInt;
use Test::More;
use Stats::LikeR qw(:all);
require Tie::Array;
require Tie::Hash;

BEGIN {
	if (eval { require Test::LeakTrace; 1 } && !$INC{'Devel/Cover.pm'}) {
		Test::LeakTrace->import('no_leaks_ok');
	} else {
		*no_leaks_ok = sub (&;$) { SKIP: { skip 'Test::LeakTrace not usable', 1 } };
	}
}
sub ta { tie my @a, 'Tie::StdArray'; @a = @_; return \@a }
sub th { tie my %h, 'Tie::StdHash';  %h = @_; return \%h }
sub died { my ($f) = @_; return eval { $f->(); 1 } ? 'lived' : $@ }
my $inf = 9**9**9;
my $nan = $inf - $inf;
my $big = Math::BigInt->new(4);

# cohen_d(), smd(): which cells count, and what they leave on the caller's
{
	my $x = [ 1, '2', undef, 'word', $big, '', 7 ]; # 1, 2, 4, 7
	my $y = [ 2, 3, 5, 9 ];
	is_deeply(cohen_d($x, $y), cohen_d([ 1, 2, 4, 7 ], $y), 'cohen_d: undef and words are left out, strings and objects are numbers');
	is(smd($x, $y), smd([ 1, 2, 4, 7 ], $y), 'smd: the same');
	is(smd($x, $x), 0, 'smd: one array as both groups');
	is(smd([ 1, 2, $nan ], $y) == smd([ 1, 2, $nan ], $y) ? 1 : 0, 0, 'smd: a NaN is a number, and carries through');
	like(died(sub { cohen_d([ 1, undef ], $y) }), qr/\Acohen_d: each group needs at least two numeric observations\n\z/, 'cohen_d: too few numbers');
	like(died(sub { smd($y, 3) }), qr/^smd: error: first two arguments must be array references$/m, 'smd: not an array');
}

# hosmer_lemeshow()
{
	my @p = map { $_ / 20 } 1 .. 20;
	my @o = (0, 0, 1, 0, 0, 1, 0, 1, 0, 1, 1, 0, 1, 0, 1, 1, 1, 0, 1, 1);
	my $h = hosmer_lemeshow(\@o, \@p, g => 4);
	is($h->{groups}, 4, 'hosmer_lemeshow: groups');
	is_deeply([ map { $_->{n} } @{ $h->{table} } ], [ 5, 5, 5, 5 ], '... of five each');
	is_deeply([ map { $_->{observed} } @{ $h->{table} } ], [ 1, 3, 3, 4 ], '... and the 1s in them');
	is_deeply(hosmer_lemeshow([ @o, undef, 1, 'x' ], [ @p, .5, undef, .5 ], g => 4), $h, '... an incomplete pair is left out');
	is_deeply(hosmer_lemeshow(ta(@o), ta(map { "$_" } @p), g => 4), $h, '... tied arrays, and predictions held as strings');
	# Up to 0.3509 this died with "Use of uninitialized value in sort", or on
	# perl 5.12 and earlier returned NaN.  R's quantile() stops too.
	is(died(sub { hosmer_lemeshow([ @o, 1 ], [ @p, $nan ], g => 4) }), "hosmer_lemeshow: the prediction at index 20 is NaN\n", '... a NaN prediction is named');
	is(died(sub { hosmer_lemeshow([ 0, 1, 1 ], [ -$inf, .5, $inf ], g => 4) }), "hosmer_lemeshow: not enough complete observations for g=4 groups\n", '... too few pairs');
	like(died(sub { hosmer_lemeshow([ 0, 1, 1, 0 ], [ -$inf, -$inf, $inf, $inf ], g => 4) }), qr/both Inf and -Inf\n\z/, '... no break between the infinities');
}

# cramers_v(): levels by their text, and a table that outgrows its first 8 x 8
{
	my @a = map { $_ % 3 } 0 .. 59;
	my @b = map { $_ % 4 } 0 .. 59;
	is_deeply(cramers_v([ map { "é$_" } @a ], [ map { "Δ$_" } @b ]), cramers_v(\@a, \@b), 'cramers_v: labels past ASCII');
	is(cramers_v([ 1, '1', '1.0', 2, undef, 3 ], [ qw(a a b b c), undef ])->{df}, 2, 'cramers_v: 1 and "1" are one level, "1.0" another, and a pair with an undef is none');
	my $many = cramers_v([ 1 .. 40 ], [ map { $_ % 20 } 1 .. 40 ]);
	is_deeply([ @$many{qw(df n)} ], [ 39 * 19, 40 ], 'cramers_v: 40 x 20 levels');
	cmp_ok(abs($many->{estimate} - 1), '<', 1e-14, '... each row in one column, so V = 1');
	is(died(sub { cramers_v([ 1, 2 ], [ 1 ]) }), "cramers_v: the two vectors must have the same length\n", 'cramers_v: lengths');
}

# eta_squared(): the split into groups, and which test it goes to
{
	my @v = (1, 2, 3, 5, 6, 9);
	my @g = qw(a a b b c c);
	my $e = eta_squared(\@v, \@g);
	# aov()'s least squares and oneway_test()'s sums round differently
	for my $c ([ 'an undef value', [ @v, undef ], [ @g, 'a' ] ], [ 'a value with no group', [ @v, 4 ], [ @g, undef ] ]) {
		cmp_ok(abs(eta_squared($c->[1], $c->[2])->{eta_sq} - $e->{eta_sq}), '<', 1e-13, "eta_squared: $c->[0] is left out");
	}
	is_deeply(eta_squared([ map { "$_" } @v ], ta(@g)), $e, 'eta_squared: strings and a tied array');
	# up to 0.3509 this died, "group 'a' has fewer than 2 observations"
	is_deeply(eta_squared([ 1, $nan, 2, 3 ], [ qw(a a b b) ]), eta_squared(aov({ a => [ 1, $nan ], b => [ 2, 3 ] })), '... a NaN that leaves a group one value goes to aov()');
}

# TukeyHSD(): one answer from every shape of one data set
{
	my %d   = (y => [ 1, 2, 3, 5, 6, 9, 4 ], g => [ qw(a a b b c c), undef ], h => [ qw(u v u v u v u) ]);
	my $aoh = [ map { my $i = $_; +{ map { $_ => $d{$_}[$i] } keys %d } } 0 .. 6 ];
	my $fit = aov(\%d, 'y ~ g + h');
	my $t   = TukeyHSD($fit, data => \%d, response => 'y');
	is_deeply([ map { $_->{comparison} } @{ $t->{g} } ], [ qw(b-a c-a c-b) ], 'TukeyHSD: comparisons');
	is_deeply([ map { $_->{diff} } @{ $t->{g} } ], [ 2.5, 6, 3.5 ], '... and differences, the row with no group left out');
	is_deeply(TukeyHSD($fit, data => $aoh, response => 'y'), $t, '... AoH');
	is_deeply(TukeyHSD($fit, data => { map { ($_ + 1 => $aoh->[$_]) } 0 .. 6 }, response => 'y'), $t, '... HoH, its rows named as the fit numbered them');
	is_deeply(TukeyHSD($fit, data => ta(map { th(%$_) } @$aoh), response => 'y'), $t, '... tied AoH of tied rows');
	my %w = (a => [ 1, 2, undef ], b => [ 3, 5, 'x' ], c => [ 6, 9 ]);
	my $wf = aov({ a => [ 1, 2 ], b => [ 3, 5 ], c => [ 6, 9 ] });
	is_deeply([ map { $_->{diff} } @{ TukeyHSD($wf, data => \%w)->{group} } ], [ 2.5, 6, 3.5 ], '... wide');
	# A NaN, which aov() leaves out of the fit, was in the means up to 0.3509,
	# and made them NaN.  Values from R 4.6.2: TukeyHSD(aov(y ~ g, d)) with
	# d$y = c(1, NaN, 3, 2, 4), d$g = c("a", "a", "a", "b", "b").
	my %r = (diff => 1, lwr => -5.0796374186957944, upr => 7.0796374186957944, 'p adj' => 0.55277340634194716);
	for my $x ($nan, $inf) { # R's aov() stops at an Inf; this one leaves it out too
		my $l = { y => [ 1, $x, 3, 2, 4 ], g => [ qw(a a a b b) ] };
		my $a = { a => [ 1, $x, 3 ], b => [ 2, 4 ] };
		for my $h ([ long => TukeyHSD(aov($l, 'y ~ g'), data => $l, response => 'y')->{g}[0] ], [ wide => TukeyHSD(aov($a), data => $a)->{group}[0] ]) {
			# the studentized range is good to 1e-10 or so, R's own too
			cmp_ok(abs($h->[1]{$_} - $r{$_}), '<', 1e-8, "... $h->[0], a cell of $x: $_") for sort keys %r;
		}
	}
	like(died(sub { TukeyHSD($fit, data => \%d, response => 'nope') }), qr/^TukeyHSD: column 'nope' not found in data at /, '... no such column');
	like(died(sub { TukeyHSD($fit, data => { %d, y => [ 1, 2 ] }, response => 'y') }), qr/^TukeyHSD: response 'y' and factor 'g' differ in length at /, '... lengths');
	like(died(sub { TukeyHSD($wf, data => { %w, b => [ 'x' ] }) }), qr/^TukeyHSD: error: need the response variable/m, '... wide, with a group that holds no number');
}

# h2aoh(): the order of the rows
{
	my $order = sub { my ($h, $s) = @_; return join ' ', map { $_->{variable} } @{ h2aoh($h, sort => $s) } };
	is($order->({ map { $_ => 1 } 10, 9, 100, 2.5 }, 'key'), '2.5 9 10 100', 'h2aoh: numeric keys');
	is($order->({ map { $_ => 1 } 10, 9, 100, 'x' }, 'key'), '10 100 9 x', '... one word makes them strings');
	# up to 0.3509 two keys of one value came in the hash's order, which changes
	# from run to run
	is($order->({ map { $_ => 1 } '1.0', '1', '1.00', '0' }, 'key'), '0 1 1.0 1.00', '... keys equal as numbers go by their text');
	is($order->({ a => 3, b => undef, c => '10', d => 3, e => undef }, 'value'), 'c a d b e', '... by value, ties by key and undef last');
	is($order->({ a => 'q', b => 'p', c => 10, d => undef }, 'value'), 'c b a d', '... by value, as strings');
	is($order->({ a => 1, b => $nan, c => 2, d => undef }, 'value'), 'c a b d', '... NaN after the numbers');
	my $iv = ~0 >> 1; # IV_MAX, one more than a double can tell from its neighbor
	is($order->({ a => $iv - 1, b => $iv, c => $iv - 2 }, 'value'), 'b a c', '... integers past 2**53 exactly');
	my %h = map { $_ => 1 } 'a' .. 'z';
	is($order->(\%h, 'none'), join(' ', keys %h), "... none is keys()'s own order");
	my $r = h2aoh({ 'é' => 1, 'Δ' => 2 }, sort => 'value');
	is_deeply($r, [ { variable => 'Δ', value => 2 }, { variable => 'é', value => 1 } ], '... keys past ASCII');
	is_deeply(h2aoh({}), [], '... an empty hash');
	is(died(sub { h2aoh({ z => [], b => {}, a => 1, c => \1 }) }),
		"h2aoh: the value for key 'b' is a HASH reference; h2aoh takes a flat hash (hoa2aoh converts a hash-of-arrays, hoh2hoa a hash-of-hashes)\n",
		'... names the first key that holds a reference');
	{	package Emptier; # a name whose "" empties the hash, whose values must not be read after that
		use overload '""' => sub { %{ $_[0]{h} } = () if ++$_[0]{n} > 1; return 'v' }, fallback => 1;
	}
	my %gone = (a => 'x');
	is_deeply(h2aoh(\%gone, sort => 'none', var_name => bless({ h => \%gone, n => 0 }, 'Emptier')), [], '... a name object that empties the hash');
	my $src = { a => 1 };
	h2aoh($src)->[0]{value} = 5;
	is($src->{a}, 1, '... the values are copies');
}

# concat() of HoHs: suffixes
{
	my @w;
	local $SIG{__WARN__} = sub { push @w, $_[0] };
	my ($r1, $r2, $r3, $r4) = map { +{ v => $_ } } 1 .. 4;
	is_deeply(concat({ a => $r1 }, { a => $r2, 'a.1' => $r3 }, { a => $r4 }), { a => $r1, 'a.2' => $r2, 'a.1' => $r3, 'a.3' => $r4 },
		"concat: a suffix passes over another frame's own row name");
	is_deeply(\@w, [ "concat: duplicate HoH row name(s) made unique with a .N suffix\n" ], '... with one warning');
	my $c = concat(map { +{ a => { v => $_ }, "b$_" => {} } } 0 .. 30);
	is_deeply([ map { $_->{v} } $c->{a}, @$c{ map { "a.$_" } 1 .. 30 } ], [ 0 .. 30 ], '... 31 frames of one name, in frame order');
	is(scalar keys %$c, 62, '... and every other row');
	@w = ();
	is(concat({ 'é' => $r1 }, { 'Δ' => $r2 })->{'é'}, $r1, '... shares its rows');
	is_deeply(\@w, [], '... no warning without a duplicate');
	is_deeply([ sort keys %{ concat({ 'é' => $r1, 'Δ' => $r1 }, { 'é' => $r2, 'Δ' => $r2 }) } ], [ sort 'é', 'é.1', 'Δ', 'Δ.1' ], '... names past ASCII');
	is(died(sub { concat({ a => {} }, { d => 1, c => 'x', b => {} }) }), "concat: HoH row 'c' is not a HASH ref\n", '... names the first row that is no hash');
}

# dropna(rows => ...)
{
	my @rows = map { +{ v => $_ } } 0 .. 4;
	is_deeply(dropna(\@rows, rows => [ 3, '1', 9, -1, '2.0', '02', 'x', 3 ]), [ @rows[ 0, 2, 4 ] ], 'dropna rows, AoH: only an index as perl writes it');
	is(dropna(\@rows, rows => [ 0 ])->[0], $rows[1], '... shares its rows');
	is_deeply(dropna([ 1, undef, 2 ], rows => [ 0 ]), [ undef, 2 ], '... an element that is no row is kept');
	my $hoa = { a => [ 1 .. 5 ], b => [ 1, 2 ], c => undef };
	is_deeply(dropna($hoa, rows => [ 0, 3 ]), { a => [ 2, 3, 5 ], b => [ 2, undef, undef ], c => [ undef, undef, undef ] }, '... HoA, a short and an undef column');
	is($hoa->{c}, undef, '... and the undef column is still undef');
	is_deeply(dropna({ a => 1, b => 2, 'é' => 3, r => {} }, rows => [ 'b', 'é', 'zz' ]), { a => 1, r => {} }, '... HoH');
	is_deeply(dropna(\@rows, rows => []), \@rows, '... no rows listed');
	is(died(sub { dropna({ a => [ 1 ], b => 2 }, rows => [ 0 ]) }), "dropna: column 'b' is not an ARRAY reference\n", '... a column that is no array');
	is(died(sub { dropna($_, rows => [ 0, undef ]) }), "dropna: 'rows' holds an undef entry (index 1)\n", '... an undef entry')
		for \@rows, $hoa, { r => {} };
}

# rename_cols() in void context
{
	my $cell = [];
	my @f = ({ a => $cell, b => 2, c => 3 }, { b => 5 }, 'no row', undef, { c => 1 }, th(a => 7, b => 8));
	rename_cols(\@f, a => 'b', b => 'a', c => 'é');
	is_deeply(\@f, [ { b => $cell, a => 2, 'é' => 3 }, { a => 5 }, 'no row', undef, { 'é' => 1 }, { b => 7, a => 8 } ], 'rename_cols, AoH: swaps, a tied row among them');
	is($f[0]{b}, $cell, '... and the cells are the same');
	ok(tied %{ $f[5] }, '... the tied row is still tied');
	my $h = { x => { a => 1, 'é' => 2 }, y => { 'é' => 3 } };
	rename_cols($h, 'é' => 'Δ');
	is_deeply($h, { x => { a => 1, 'Δ' => 2 }, y => { 'Δ' => 3 } }, '... HoH, names past ASCII');
	my $s = [ { a => 1 } ];
	tie $s->[0]{a}, 'Tie::StdScalar', 4;
	rename_cols($s, a => 'z');
	is_deeply($s, [ { z => 4 } ], '... a tied cell');
	ok(!tied $s->[0]{z}, '... whose value moves, as perl copies it');
}
BEGIN { require Tie::Scalar }

# qcut(): missing values stay in their places
{
	my @v = (5, undef, 1, $nan, 3, '2', 4);
	is_deeply(scalar qcut(\@v, 2, codes => 1), [ 1, undef, 0, undef, 0, 0, 1 ], 'qcut: codes');
	is_deeply(scalar qcut(\@v, 2, labels => [ 'lo', undef ]), [ undef, undef, 'lo', undef, 'lo', 'lo', undef ], '... labels, one of them undef');
	is_deeply(scalar qcut(\@v, 2, labels => 'interval'), [ '(3, 5]', undef, '[1, 3]', undef, '[1, 3]', '[1, 3]', '(3, 5]' ], '... intervals');
	is_deeply([ qcut(\@v, 2) ], [ 1, 3, 5 ], '... edges');
	is_deeply([ qcut([ 1 .. 5 ], 2, codes => 1, edges => 1) ], [ [ 0, 0, 0, 1, 1 ], [ 1, 3, 5 ] ], '... both');
	# up to 0.3509 a tied array with no missing value was read as all zeros, and
	# died with "bin edges are not unique"
	is_deeply(scalar qcut(ta(1 .. 5), 2, codes => 1), [ 0, 0, 0, 1, 1 ], '... a tied array');
	is_deeply(scalar qcut([ 1, 2, 3, $big, 5 ], 2, codes => 1), [ 0, 0, 0, 1, 1 ], '... an object after plain numbers');
	is(died(sub { qcut([ undef, $nan ], 2) }), "qcut: no non-missing values\n", '... nothing but missing values');
	# a fatal error up to 0.3413, as documented; 0.3414 to 0.3509 read a word as 0
	for my $w ([ 'N/A', 1, 2 ], ta('N/A', 1, 2), [ 'N/A', undef, 1, 2 ]) {
		is(died(sub { qcut($w, 2) }), "qcut: the value at index 0, 'N/A', isn't numeric\n", '... a word');
	}
	is(died(sub { qcut([ 1, undef, 2, '' ], 2, codes => 1) }), "qcut: the value at index 3, '', isn't numeric\n", '... an empty string');
	my @lab = ('p', 'q');
	my $r = qcut([ 1 .. 4 ], 2, labels => \@lab);
	$r->[0] = 'changed';
	is_deeply([ @$r, @lab ], [ qw(changed p q q p q) ], '... each label is a copy');
}

# interpolate(x => ...)
{
	my $d = { x => [ 1, 2, 4 ], a => [ 1, undef, 4 ], b => [ 10, undef, 40 ] };
	for my $x ('x', [ 1, 2, 4 ], ta(1, 2, 4), [ '1', scalar($big->copy->bdiv(2)), 4 ]) {
		is_deeply(interpolate($d, x => $x, method => 'index'), { x => [ 1, 2, 4 ], a => [ 1, 2, 4 ], b => [ 10, 20, 40 ] }, 'interpolate: x');
	}
	is_deeply(interpolate($d, x => 'x')->{a}, [ 1, 2.5, 4 ], '... linear spaces the rows equally');
	is(died(sub { interpolate($d, x => $_->[0]) }), "interpolate: $_->[1]\n", "... $_->[1]") for
		[ [ 3, 2, 'w' ],  "'x' coordinates must all be defined and numeric" ],
		[ [ 3, 2, $nan ], "'x' coordinates must not be NaN" ],
		[ [ 1, 1, 2 ],    "'x' coordinates must be strictly increasing" ],
		[ [ 1, 2 ],       "'x' arrayref length (2) != column length (3)" ];
	is(died(sub { interpolate({ x => [ 1, 2 ], a => [ 1, undef, 3 ] }, x => 'x', cols => [ 'a' ]) }), "interpolate: x column 'x' length (2) != column length (3)\n", '... a short x column');
}

# ncol(), nrow()
{
	is(ncol([ { a => 1 }, bless({ b => 1, 'é' => 1 }, 'Row'), th(c => 1, a => 2) ]), 4, 'ncol: the union over plain, blessed and tied rows');
	is(ncol({ r => { a => 1 }, s => { b => 1 } }), 2, '... of a HoH');
	is(died(sub { ncol([ {}, 3 ]) }), "ncol: AoH row 1 is not a hash ref\n", '... a row that is no hash');
	is(nrow(bless { r => bless({}, 'Row'), s => {} }, 'Frame'), 2, 'nrow: blessed rows');
}

# vif(): one design, asked for each way
{
	my %d = (a => [ 1, 2, 3, 4, 5, 6, 7, 9 ], b => [ 2, 1, 4, 3, 6, 5, 8, 8 ], f => [ qw(u v w u v w u v) ]);
	my $v = vif(\%d, '~ a + b');
	cmp_ok(abs($v->{a} - $v->{b}), '<', 1e-12, 'vif: two predictors share one value');
	my $t = vif(\%d, '~ a + b + f');
	is($t->{f}{Df}, 2, '... a factor of three levels has two columns');
	my @w;
	local $SIG{__WARN__} = sub { push @w, @_ };
	my $p = vif(\%d, '~ a + b + f', type => 'predictor');
	# by Cholesky and by LU; the largest is about 17
	cmp_ok(abs($p->{$_}{GVIF} - $t->{$_}{GVIF}), '<', 1e-11, "... $_: terms and predictor agree") for qw(a b f);
}

# vif(): '.' is every column but the response, which up to 0.3509 was listed as
# a predictor of Df 0.  Values from car 3.1-5's vif(lm(y ~ ., d), type =
# "predictor"), R 4.6.2.
{
	my %d = (y => [ 1, 2, 4, 3, 6, 5, 8, 7, 9 ], a => [ 1, 2, 4, 3, 7, 8, 6, 10, 11 ], b => [ 2, 1, 3, 5, 4, 9, 7, 8, 12 ], c => [ 5, 3, 4, 2, 8, 6, 10, 7, 9 ]);
	my %car = (a => 5.67329920304006, b => 4.71985010819655, c => 1.95377236501821);
	local $SIG{__WARN__} = sub { };
	my $v = vif(\%d, 'y ~ .', type => 'predictor');
	is_deeply([ sort keys %$v ], [ qw(a b c) ], "vif: 'y ~ .' has no y among its predictors");
	cmp_ok(abs($v->{$_} - $car{$_}), '<', 1e-12, "... $_, car's value") for sort keys %car; # car's are printed to 1e-14
	is_deeply(vif(\%d, 'log(y) ~ .', type => 'predictor'), $v, "... nor has 'log(y) ~ .'");
}

# col()->match: what a pattern sees
{
	my @t = ('abc', "ab\n", '', undef, 'é', 'Δx', 12, 1.5, $big, 'ABC');
	my $f = { t => \@t, n => [ 0 .. $#t ] };
	my $n = sub { return join ' ', @{ filter($f, $_[0])->{n} } };
	is($n->(col('t')->match(qr/^ab$/)), '1', 'match: $ before a newline');
	is($n->(col('t')->match(qr/^abc\z/i)), '0 9', '... flags');
	is($n->(col('t')->match('')), '0 1 2 4 5 6 7 8 9', '... an empty pattern matches every defined cell');
	is($n->(col('t')->nomatch(qr/./s)), '2', '... nomatch, and undef is in neither');
	is($n->(col('t')->match(qr/^é\z/)), '4', '... é');
	is($n->(col('t')->match(qr/^É/i)), '4', '... É without case');
	is($n->(col('t')->match(qr/Δ/)), '5', '... Δ');
	is($n->(col('t')->match(qr/\A[\d.]+\z/)), '6 7 8', '... numbers and an object by their text');
	is($n->(col('t')->match(qr/(.)(.)\z/) & !(col('n') > 6)), '0 5 6', '... captures, in a combination');
	my $rx = qr/(\w)(\d)/;
	'k1' =~ $rx or die;
	filter({ t => [ 'z3', 'y4' ] }, col('t')->match($rx));
	is("$1$2", 'k1', "... leaves the caller's captures with the same qr// alone");
	pos($t[0]) = 2;
	is($n->(col('t')->match(qr/\Gab/)), '0 1', '... \G is the start of the cell');
	is(pos $t[0], 2, "... and the cell's pos() stays");
}

# A tied value whose FETCH deletes the entry it came from.  The loops held
# neither the value nor the entry while they looked at what was FETCHed, and a
# development build of 0.3510 crashed on the TukeyHSD() cases.
{
	{	package Vanish; # FETCH number $at deletes $h->{$k}
		sub TIESCALAR { my ($c, @a) = @_; return bless [ @a, 0 ], $c }
		sub FETCH { my $s = shift; delete $s->[0]{ $s->[1] } if ++$s->[4] == $s->[3]; return $s->[2] }
	}
	my $with = sub { # a copy of %$h whose value under $k is such a tie
		my ($h, $k, $at) = @_;
		my %c = %$h;
		my $v = delete $c{$k};
		tie $c{$k}, 'Vanish', \%c, $k, $v, $at;
		return \%c;
	};
	my %d   = (y => [ 1, 2, 3, 5, 6, 9, 4 ], g => [ qw(a a b b c c a) ], x => [ 1 .. 6, undef ], row_names => [ 'r1' .. 'r7' ]);
	my %row = map { my $i = $_; ($d{row_names}[$i] => { map { ($_ => $d{$_}[$i]) } qw(y g x) }) } 0 .. 6;
	my $fit = aov(\%d, 'y ~ g + x');
	my $t   = TukeyHSD($fit, data => \%d, response => 'y');
	is_deeply(TukeyHSD($fit, data => \%row, response => 'y'), $t, 'TukeyHSD: a HoH of the same row names');
	my $lived = 0;
	for my $at (1 .. 4) {
		for my $c ([ \%d, qw(y g row_names) ], [ \%row, qw(r1 r4 r7) ]) {
			my ($h, @k) = @$c;
			for my $k (@k) {
				# deleted before its last use, the column or row is missing, and
				# otherwise the answer is right: either way perl goes on
				my $r = eval { local $SIG{__WARN__} = sub { }; TukeyHSD($fit, data => $with->($h, $k, $at), response => 'y') };
				$lived++ if $r ? ref $r->{g} eq 'ARRAY' : $@ =~ /^TukeyHSD: (?:column|response|row) /;
			}
		}
		for my $r ({ v => 1 }) { # each: a hash of rows, one of which vanishes
			my %h = (a => $r, b => { w => 1 }, c => { v => 2 });
			$lived++ if eval { ncol($with->(\%h, 'b', $at)); 1 } || $@ =~ /^ncol: /;
			$lived++ if eval { rename_cols($with->(\%h, 'b', $at), v => 'z', w => 'q'); 1 } || $@ =~ /^rename_cols: /;
			$lived++ if eval { dropna($with->({ a => [ 1, 2 ], b => [ 3, 4 ] }, 'b', $at), rows => [ 0 ]); 1 } || $@ =~ /^dropna: /;
		}
	}
	is($lived, 4 * 9, 'a value that deletes itself: every call returns, or dies with its own message');
}

# leaks; a qr// is made before the block, since perl 5.10.0 leaks one
my $rx  = qr/^a/;
my $aoh = [ map { +{ v => $_, g => 'a' } } 1 .. 3 ];
my %hl  = (o => [ 0, 1, 0, 1, 1, 1 ], p => [ .1, .2, .3, .5, .7, .9 ]);
my %vd  = (a => [ 1, 2, 3, 4, 5, 7 ], b => [ 2, 1, 4, 3, 6, 5 ], f => [ qw(u v w u v w) ]);
my $tk  = aov(\%vd, 'a ~ f');
my @leak = (
	[ 'match',            sub { filter($aoh, col('g')->match($rx)) } ],
	[ 'hosmer_lemeshow',  sub { hosmer_lemeshow($hl{o}, $hl{p}, g => 3) } ],
	[ 'hosmer_lemeshow, dying', sub { hosmer_lemeshow([ 0, 1, 1 ], [ .5, .5, .5 ], g => 3) } ],
	[ 'cohen_d',          sub { cohen_d($vd{a}, $vd{b}) } ],
	[ 'cohen_d, dying',   sub { cohen_d($vd{a}, [ 1 ]) } ],
	[ 'cramers_v',        sub { cramers_v([ 1 .. 20 ], [ 1 .. 20 ]) } ],
	[ 'eta_squared',      sub { eta_squared($vd{a}, $vd{f}) } ],
	[ 'TukeyHSD',         sub { TukeyHSD($tk, data => \%vd, response => 'a') } ],
	[ 'TukeyHSD, dying',  sub { TukeyHSD($tk, data => \%vd, response => 'z') } ],
	[ 'vif',              sub { vif(\%vd, '~ a + b') } ],
	[ 'h2aoh by key',     sub { h2aoh({ a => 1, b => 2 }) } ],
	[ 'h2aoh by value',   sub { h2aoh({ a => 1, b => 2 }, sort => 'value') } ],
	[ 'h2aoh, dying',     sub { h2aoh({ a => 1, b => [] }) } ],
	[ 'concat',           sub { local $SIG{__WARN__} = sub { }; concat({ a => {} }, { a => {} }) } ],
	[ 'concat, dying',    sub { concat({ a => {} }, { a => {}, b => 1 }) } ],
	[ 'dropna AoH',       sub { dropna($aoh, rows => [ 1 ]) } ],
	[ 'dropna HoA',       sub { dropna(\%vd, rows => [ 1 ]) } ],
	[ 'dropna, dying',    sub { dropna({ a => [ 1 ], b => 2 }, rows => [ 0 ]) } ],
	[ 'rename_cols',      sub { my $f = [ { a => 1, b => 2 }, { a => 3 } ]; rename_cols($f, a => 'b', b => 'a'); 1 } ],
	[ 'qcut',             sub { my $r = qcut([ 1, undef, 3, 4 ], 2, labels => [ 'p', 'q' ]) } ],
	[ 'interpolate',      sub { interpolate({ a => [ 1, undef, 3 ] }, x => [ 1, 2, 4 ]) } ],
	[ 'interpolate, dying', sub { interpolate({ a => [ 1, undef, 3 ] }, x => [ 1, 2, 2 ]) } ],
	[ 'ncol',             sub { ncol($aoh) } ],
	[ 'nrow',             sub { nrow({ a => {}, b => {} }) } ],
);
for my $l (@leak) {
	my ($name, $f) = @$l;
	eval { $f->() }; # a first call may fill a cache
	no_leaks_ok { eval { $f->() } } "no leak: $name";
}

done_testing;
