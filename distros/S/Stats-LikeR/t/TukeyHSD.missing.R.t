#!/usr/bin/env perl
# TukeyHSD() on data with missing values, for a model of two variables or more.
#
# The fit leaves out a row with a missing value in any variable of the model.
# Up to 0.3509 TukeyHSD() went back to the data and counted every row that had
# the response and the factor being compared, so its means were of other rows
# than its residual mean square.
#
# PROVENANCE
# ----------
# The data are R 4.6.2's datasets::warpbreaks, TukeyHSD.Rd's own example, with
# cells set to NA as t/TukeyHSD.missing.R.R does; that script generated the
# values in reference() under R 4.6.2, and says how to regenerate them.  In
# 'balanced' the rows left are balanced, so every factor agrees with R; the
# other models compare their first factor only (see KNOWN DIVERGENCE in
# t/TukeyHSD.twoway.R.t).
#
# TOLERANCE
# ---------
# Relative 1e-10, as in t/TukeyHSD.twoway.R.t, whose worst is 3.8e-13.  A limit
# is taken relative to diff when it is the smaller, since it is then diff less
# most of itself; a p below 0.01 is taken relative to 0.01, since R and this
# module both have it as 1 - ptukey(), whose error is absolute.  The worst here
# on perl-5.44.0 (double) is 6.99e-13.
require 5.010;
use strict;
use warnings FATAL => 'all';
use Test::More;
use Stats::LikeR qw(aov lm glm TukeyHSD);
require Tie::Array;
require Tie::Hash;

BEGIN {
	if (eval { require Test::LeakTrace; 1 } && !$INC{'Devel/Cover.pm'}) {
		Test::LeakTrace->import('no_leaks_ok');
	} else {
		*no_leaks_ok = sub (&;$) { SKIP: { skip 'Test::LeakTrace not usable', 1 } };
	}
}
my $TOL = 1e-10; # relative; see TOLERANCE above
my $worst = 0;
my @warned;
$SIG{__WARN__} = sub { push @warned, $_[0] };

my @breaks = (
	26, 30, 54, 25, 70, 52, 51, 26, 67, 18, 21, 29, 17, 12, 18, 35, 30, 36,
	36, 21, 24, 18, 10, 43, 28, 15, 26, 27, 14, 29, 19, 29, 31, 41, 20, 44,
	42, 26, 19, 16, 39, 28, 21, 39, 29, 20, 21, 24, 17, 13, 15, 15, 16, 28
);
# warpbreaks, with undef in the column => [R's 1-based rows] given
sub data_with {
	my (%na) = @_;
	my %d = (
		breaks  => [ @breaks ],
		wool    => [ ('A') x 27, ('B') x 27 ],
		tension => [ map { ($_) x 9 } qw(L M H L M H) ],
		x       => [ -1, 2 .. 54 ],
	);
	for my $c (keys %na) { $d{$c}[ $_ - 1 ] = undef for @{ $na{$c} } }
	return \%d;
}
sub rows_of { my ($d) = @_; return [ map { my $i = $_; +{ map { $_ => $d->{$_}[$i] } keys %$d } } 0 .. $#{ $d->{breaks} } ] }
# the same data in every shape; the names of the HoH sort in another order than its rows
sub shapes {
	my ($d) = @_;
	my $aoh = rows_of($d);
	my @name = map { "row $_" } reverse 1 .. @$aoh;
	tie my @t, 'Tie::StdArray';
	@t = map { tie my %h, 'Tie::StdHash'; %h = %$_; \%h } @$aoh;
	return (
		[ HoA => $d ], [ AoH => $aoh ], [ 'tied AoH' => \@t ],
		[ HoH => { map { $name[$_] => $aoh->[$_] } 0 .. $#name } ],
		[ 'HoA with row names' => { %$d, row_names => \@name } ],
		[ 'HoA, one row without a name' => { %$d, row_names => [ @name[ 0 .. 3 ], undef, @name[ 5 .. $#name ] ] } ],
		[ 'AoH with row names' => [ map { +{ %{ $aoh->[$_] }, _row => "\x{394}$name[$_]" } } 0 .. $#name ] ],
	);
}
sub compare {
	my ($got, $want, $name) = @_;
	is_deeply([ map { $_->{comparison} } @$got ], [ map { $_->[0] } @$want ], "$name: comparisons");
	my $bad = 0;
	for my $i (0 .. $#$want) {
		my @k = qw(diff lwr upr);
		for my $j (0 .. 3) {
			my $g = $got->[$i]{ $k[$j] || 'p adj' };
			my $scale = abs($want->[$i][ $j + 1 ]);
			$scale = 0.01 if $j == 3 && $scale < 0.01;
			$scale = abs($want->[$i][1]) if $scale < abs($want->[$i][1]) && $j < 3;
			my $err = abs($g - $want->[$i][ $j + 1 ]) / $scale;
			$worst = $err if $err > $worst;
			$bad++ unless $err <= $TOL;
		}
	}
	is($bad, 0, "$name: diff, lwr, upr and p adj are R's");
}

my %ref = reference();
my %na = ( # as in t/TukeyHSD.missing.R.R
	balanced  => { wool => [ 1, 10, 19, 28, 37, 46 ] },
	factor    => { tension => [ 1, 2, 3, 20, 40 ], breaks => [ 41 ] },
	covariate => { x => [ 5, 6, 30 ] },
	log       => { x => [ 5, 6, 30 ] },	# and row 1, whose log(-1) is NaN
);
my %formula = (
	balanced  => 'breaks ~ wool + tension',
	factor    => 'breaks ~ wool + tension',
	covariate => 'breaks ~ wool + x',
	log       => 'breaks ~ tension + log(x)',
);
for my $m (sort keys %ref) {
	for my $s (shapes(data_with(%{ $na{$m} }))) {
		my ($shape, $d) = @$s;
		my $fit = aov($d, $formula{$m});
		@warned = ();
		my $h = TukeyHSD($fit, data => $d, response => 'breaks');
		is_deeply(\@warned, [], "$m, $shape: no warning");
		compare($h->{$_}, $ref{$m}{$_}, "$m, $shape, $_") for sort keys %{ $ref{$m} };
	}
	my $d = data_with(%{ $na{$m} });
	for my $f ([ lm => \&lm ], [ glm => \&glm ]) {
		my $h = TukeyHSD($f->[1]->(formula => $formula{$m}, data => $d), data => $d, formula => $formula{$m});
		compare($h->{$_}, $ref{$m}{$_}, "$m, $f->[0](), $_") for sort keys %{ $ref{$m} };
	}
}

# data that is not the frame of the fit
{
	my $d = data_with(wool => [ 1, 10, 19, 28, 37, 46 ]);
	my $fit = aov($d, 'breaks ~ wool + tension');
	my $aoh = rows_of($d);
	my $hoh = { map { ("r$_" => $aoh->[$_]) } 0 .. $#$aoh };
	@warned = ();
	my $h = TukeyHSD($fit, data => $hoh, response => 'breaks', which => 'tension');
	is_deeply(\@warned, [ "TukeyHSD: the model was fitted to 48 rows, but 54 rows of data have both 'breaks' and 'tension', "
		. "and all of them are used; data should be the frame the model was fitted to\n" ], 'rows of other names: a warning');
	my $diff = 0;
	$diff += $breaks[$_] / 18 for 0 .. 8, 27 .. 35;
	$diff -= $breaks[$_] / 18 for 18 .. 26, 45 .. 53;
	cmp_ok(abs($h->{tension}[0]{diff} - $diff), '<', 1e-12, '... and the means of every row'); # L-H, about 14.7

	@warned = ();
	compare(TukeyHSD($fit, data => $hoh, response => 'breaks', which => 'wool')->{wool}, $ref{balanced}{wool},
		'rows of other names, but only rows of the fit have this factor');
	is_deeply(\@warned, [], '... so no warning');

	my @keep = grep { defined $d->{wool}[$_] } 0 .. $#breaks;
	my $less = { map { my $c = $_; ($c => [ @{ $d->{$c} }[@keep] ]) } keys %$d };
	compare(TukeyHSD($fit, data => $less, response => 'breaks')->{tension}, $ref{balanced}{tension}, 'the complete rows alone, numbered anew');
	is_deeply(\@warned, [], '... without a warning');

	my %old = %$fit;
	delete $old{fitted_values};
	TukeyHSD(\%old, data => $d, response => 'breaks');
	is_deeply(\@warned, [], 'a fit with no fitted_values is not checked');
}

for my $s (shapes(data_with(wool => [ 1, 10, 19, 28, 37, 46 ]))) {
	my ($shape, $d) = @$s;
	my $fit = aov($d, 'breaks ~ wool + tension');
	TukeyHSD($fit, data => $d, response => 'breaks'); # a first call may fill a cache
	no_leaks_ok { TukeyHSD($fit, data => $d, response => 'breaks') } "no leak: $shape";
}
{
	my $fit = aov(data_with(x => [5]), 'breaks ~ wool + x');
	my $d = { map { my $r = $_; ("r$r" => { breaks => $breaks[$r], wool => $r < 27 ? 'A' : 'B' }) } 0 .. 53 };
	local $SIG{__WARN__} = sub { die "stop\n" };
	eval { TukeyHSD($fit, data => $d, response => 'breaks') };
	is($@, "stop\n", 'a warning made fatal');
	no_leaks_ok { eval { TukeyHSD($fit, data => $d, response => 'breaks') } } '... leaks nothing';
}
diag(sprintf('worst relative disagreement with R: %.3g (limit %g)', $worst, $TOL));
done_testing;

sub reference {
	return (
	'balanced' => {
		wool => [
			['B-A', -6.875000000000000000, -13.597804485733551161, -0.152195514266448839, 0.045244386750295518],
		],
		tension => [
			['L-H', 1.6750000000000014e+01, 6.8407701614848051e+00, 2.6659229838515223e+01, 5.0548776952707986e-04],
			['M-H', 5.0625000000000000, -4.8467298385152091, 14.9717298385152091, 0.4368928119149792],
			['M-L', -11.68750000000001421, -21.59672983851522332, -1.77827016148480510, 0.01736692277541152],
		],
	},
	'factor' => {
		wool => [
			['B-A', -5.659130434782614572, -12.424959142643615451, 1.106698273078385419, 0.098931725396631864],
		],
	},
	'covariate' => {
		wool => [
			['B-A', -3.5246153846153838, -9.8360787678345538, 2.7868479986037862, 0.2670937562495580],
		],
	},
	'log' => {
		tension => [
			['L-H', 12.4761904761904531824, 3.0927025725480596918, 21.8596783798328466730, 0.0065322739883791892],
			['M-H', 4.72222222222222143, -4.05522698486965005, 13.49967142931409292, 0.40081869037854667],
			['M-L', -7.7539682539682317, -17.1374561576106252, 1.6295196496741617, 0.1233172428658883],
		],
	},
	);
}
