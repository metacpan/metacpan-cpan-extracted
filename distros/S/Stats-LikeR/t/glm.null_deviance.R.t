#!/usr/bin/env perl
# glm() warns when the deviance is larger than the null deviance.
#
# A fit nests its null model, so at the minimum its deviance is no larger.  It
# is larger when a column that is all but collinear is kept, or when the
# iterations stop early.  R fits both the same way and says nothing, so the
# warning has no reference; the deviances it is about do.
#
# Provenance: %E is R 4.6.2's glm(y ~ x, family = poisson(), control =
# glm.control(maxit = k)), written by t/glm.null_deviance.R.R.  The nearly
# collinear designs are made as jd2 of t/lm.fixes.R.t was, with a group of 2 or 3
# rows, by the generator below.  R exceeds the null deviance on 38 of 200 such
# designs and glm() on 30 (x86-64, SSE), but not on the same ones: the deviance
# is rounding error, so which ones differs with the arithmetic, and the test
# only asks that the warning and the two deviances agree.
require 5.010;
use strict;
use warnings FATAL => 'all';
use Config;
use Test::More;
use Stats::LikeR qw(glm);

my $rx = qr/^glm: the deviance \(\S+\) is larger than the null deviance \(\S+\), so this fit is worse than one with no predictors/;

sub fit {
	my @w;
	local $SIG{__WARN__} = sub { push @w, @_ };
	my $r = glm(@_);
	return ($r, @w);
}

# ---- iterations that stop early: R
my %E = (
	'dip, 1 step' => [5340.680540168, 2506.46393714852],
	'spike, 1 step' => [297.890597766426, 4158.88308335967],
	'spike, 4 steps' => [19.2630623768094, 4158.88308335967],
);
my @x     = (1 .. 8);
my %early = (
	'dip, 1 step'    => [[500, 0, 0, 0, 0, 0, 0, 400], 1],
	'spike, 1 step'  => [[0, 0, 0, 0, 0, 0, 0, 1000], 1],
	'spike, 4 steps' => [[0, 0, 0, 0, 0, 0, 0, 1000], 4],
);
for my $k (sort keys %early) {
	my ($y, $maxit) = @{ $early{$k} };
	my ($r, @w) = fit(formula => 'y ~ x', family => 'poisson', maxit => $maxit, data => { x => \@x, y => $y });
	# 1e-12 relative: the worst seen was 3.3e-15 with a double, 6.2e-15 with a __float128, which is the 15 digits kept of R's value
	cmp_ok(abs($r->{deviance} / $E{$k}[0] - 1), '<', 1e-12, "$k: R's deviance");
	cmp_ok(abs($r->{null_deviance} / $E{$k}[1] - 1), '<', 1e-12, "$k: R's null deviance");
	if ($E{$k}[0] > $E{$k}[1]) {
		is(scalar(@w), 1, "$k: one warning");
		like($w[0], $rx, "$k: which says what is wrong");
		like($w[0], qr/deviance \(5341\) .*null deviance \(2506\).*; the iterations did not converge/, "$k: with both deviances and why");
	} else {
		is_deeply(\@w, [], "$k: no warning");
	}
}

# ---- columns that are all but collinear
{
	my $seed = 11;
	# Park and Miller's minimal standard generator by Schrage's method, which
	# stays inside 32 bits; an integer from 0 to $_[0] - 1
	my $int = sub {
		$seed = 16807 * ($seed % 127773) - 2836 * int($seed / 127773);
		$seed += 2147483647 if $seed <= 0;
		return $seed % $_[0];
	};
	my ($over, $close, @wrong) = (0, 0);
	for my $k (1 .. 200) {
		my ($n, $small, %d) = (18 + $int->(12), 2 + $int->(2));
		for my $i (1 .. $n) {
			push @{ $d{x} }, 2.46e6 + $int->(4000) / 1000;
			push @{ $d{w} }, $int->(300) / 100;
			push @{ $d{g} }, $i <= $small ? 'a' : (qw(b c))[$int->(2)];
			push @{ $d{y} }, 2 + $int->(300) / 100;
		}
		my ($r, @w) = fit(formula => 'y ~ x*g*w', data => \%d);
		my $ratio = $r->{deviance} / $r->{null_deviance};
		if (abs($ratio - 1) < 1e-4) { $close++; next }	# too near for this test to say which side it is on
		$over++ if $ratio > 1;
		my $ok = $ratio > 1 ? (@w == 1 && $w[0] =~ $rx && $w[0] =~ /all but collinear/) : !@w;
		push @wrong, "design $k, ratio $ratio: @w" unless $ok;
	}
	is_deeply(\@wrong, [], 'nearly collinear designs: a warning exactly when the null deviance is passed');
	cmp_ok($close, '<', 20, '... and few of them too near to tell');
	SKIP: {
		skip 'a wider NV tells the collinear columns from the rest', 1 if $Config{nvsize} > 8;
		cmp_ok($over, '>', 0, "... which happened ($over of 200)");
	}
}

# ---- fits that equal their null model, or come near it, do not warn
my @z  = (2, 7, 1, 8, 2, 8, 1, 8);
my @nb = (0, 3, 1, 20, 5, 2, 9, 40);
for my $c (
	['a constant response',            formula => 'y ~ x + z', data => { x => \@x, z => \@z, y => [ (0.1) x 8 ] }],
	['a large constant response',      formula => 'y ~ x*z', data => { x => \@x, z => \@z, y => [ (1e9 + 0.1) x 8 ] }],
	['a response of 0',                formula => 'y ~ x', data => { x => \@x, y => [ (0) x 8 ] }],
	['an intercept alone',             formula => 'y ~ 1', data => { y => \@z }],
	['no intercept',                   formula => 'y ~ x - 1', data => { x => \@x, y => \@z }],
	['a large offset',                 formula => 'y ~ 1', offset => 'o', data => { y => \@z, o => [ map { $_ * 1e6 } @x ] }],
	['weights',                        formula => 'y ~ 1', weights => 'x', data => { y => \@z, x => \@x }],
	['an absorbed factor',             formula => 'y ~ x | g', data => { x => \@x, y => \@z, g => [ qw(a a b b c c d d) ] }],
	['poisson, an intercept alone',    formula => 'y ~ 1', family => 'poisson', data => { y => \@z }],
	['poisson, with an offset',        formula => 'y ~ 1', family => 'poisson', offset => 'o', data => { y => \@z, o => [ map { log } @x ] }],
	['poisson, a loose epsilon',       formula => 'y ~ 1', family => 'poisson', epsilon => 0.01, data => { y => $early{'spike, 1 step'}[0] }],
	['negbin, an intercept alone',     formula => 'y ~ 1', family => 'negbin', data => { y => \@nb }],
	['binomial, every outcome 1',      formula => 'y ~ x', family => 'binomial', data => { x => \@x, y => [ (1) x 8 ] }],
	['binomial, separated',            formula => 'y ~ x', family => 'binomial', data => { x => \@x, y => [ 0, 0, 0, 0, 1, 1, 1, 1 ] }],
) {
	my ($name, @args) = @$c;
	my ($r, @w) = fit(@args);
	is_deeply(\@w, [], "no warning: $name");
}

SKIP: {
	eval { require Test::LeakTrace; 1 } or skip 'Test::LeakTrace not installed', 2;
	my $d = { x => \@x, y => $early{'dip, 1 step'}[0] };
	my @a = (formula => 'y ~ x', family => 'poisson', maxit => 1, data => $d);
	local $SIG{__WARN__} = sub { };
	my $warns = sub { glm(@a); return };
	$warns->() for 1 .. 3;	# caches and pad allocations
	is(Test::LeakTrace::leaked_count($warns), 0, 'no leak when it warns');
	local $SIG{__WARN__} = sub { die 'stop' };
	my $dies = sub { eval { glm(@a) }; return };
	$dies->() for 1 .. 3;
	is(Test::LeakTrace::leaked_count($dies), 0, 'nor when the warning is made fatal');
}

done_testing;
