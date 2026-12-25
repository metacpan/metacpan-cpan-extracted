#!/usr/bin/env perl
# var() and sd() where the first-pass mean is not representable, where the
# first-pass total overflows in a flat argument list, and where a tied array
# changes between the two passes.
#
# A mutation run on 2026-12-21 found these untested. Negating the correction
# term in var_from_dev() (LikeR.xs), or dropping a list argument's deviation
# from it, passed the suite: every case in t/var_sd_cov.R.t has an exactly
# representable mean, so the sum of the deviations is 0 there. Replacing x / n
# with x + n in args_mean_of()'s overflow pass passed too, since only an array
# ref reached that pass. And a tied array whose length changed between the
# passes gave a silently wrong answer; it now croaks, as args_mean_of() does.
#
# PROVENANCE
#
# %EXACT: Python 3.14.4 statistics.variance() and statistics.stdev()
# (Lib/statistics.py), which sum the squared deviations in exact Fraction
# arithmetic, so each value is the exact sample variance rounded once to a
# double. t/var_sd.edges.R.python.py prints the table; re-run it with
#     python3 t/var_sd.edges.R.python.py
# This test never runs it.
#
# Divergence from R and NumPy, recorded so that matching them later is a
# deliberate choice. Both get these variances wrong by design:
#
#   case             exact (here)   R 4.6.2 var()   NumPy 2.3.5 var(ddof=1)
#   one_two_ulps     e^2/3          e^2/2           e^2
#   two_three_ulps   0.3 e^2        0.5 e^2         0.75 e^2
#
# with e = 2**-52. R's src/library/stats/src/cov.c (MEAN macro) refines the
# mean in long double, then stores it as a double, and sums the squared
# deviations about that double with no correction; the rounding error of the
# stored mean, squared and times n, lands in the sum of squares. NumPy
# subtracts a double mean that it never refines. LikeR.xs carries the sum of
# the deviations alongside the sum of their squares, and var_from_dev()
# subtracts (sum d)^2/n, which removes that error.
#
# The overflow cases: R 4.6.2, options(digits = 17),
#     x <- 2^1023; mean(c(x, x)); var(c(x, x)); sd(c(x, x)); var(c(x, x, x))
# gives 8.9884656743115795e+307 (2**1023), 0, 0, 0. The data are powers of two
# because perl 5.10's atof misreads decimal literals near 1e308.
#
# The tied-array and croak cases are hand-written: R and Python have no tied
# arrays, and the messages are this module's own.
require 5.010;
use strict;
use warnings FATAL => 'all';
use Test::More;
use Test::Exception;
use Test::LeakTrace 'no_leaks_ok';
use Stats::LikeR qw(mean sd var);

my $e = 2**-52;
my %DATA = (
	one_two_ulps   => [ 1, 1 + $e, 1 + $e ],
	two_three_ulps => [ 1, 1, 1 + $e, 1 + $e, 1 + $e ],
);
my %EXACT = (
	one_two_ulps => { var => 1.6434602192104412e-32, sd => 1.2819751242557092e-16 },
	two_three_ulps => { var => 1.479114197289397e-32, sd => 1.2161883888976234e-16 },
);

# Relative tolerance: four double ulps. The expected values are doubles, while a
# long-double or quadmath perl computes nearer the exact variance, so they
# may differ by half a double ulp whatever the NV. Worst observed across
# ./test.all.perls.pl on 2026-12-21: 3.33e-16 on perl-5.10.1 and 5.18.4,
# 1.92e-16 on 5.44.0 (double), 9.42e-17 on long double and quadmath, 0 on
# the x87 and i686 builds; the limit is 8.88e-16. The mutants this file was
# written for miss by a factor of 2 or more.
my $TOL = 2**-50;
my $worst = 0;
sub close_to {
	my ($got, $want, $name) = @_;
	my $r = abs($got - $want) / abs($want);
	$worst = $r if $r > $worst;
	ok($r <= $TOL, $name) or diag(sprintf "got %.17g, want %.17g, relative error %.3g", $got, $want, $r);
}

{
	package TA;
	sub TIEARRAY { my ($c, @v) = @_; return bless { v => [@v] }, $c }
	sub FETCH { return $_[0]{v}[ $_[1] ] }
	sub FETCHSIZE { return scalar @{ $_[0]{v} } }
}

for my $name (sort keys %DATA) {
	my $x = $DATA{$name};
	my $want = $EXACT{$name};
	my %F = (var => \&var, sd => \&sd);
	for my $fn (qw(var sd)) {
		close_to($F{$fn}->(@$x), $want->{$fn}, "$name: $fn of a flat list");
		close_to($F{$fn}->($x), $want->{$fn}, "$name: $fn of an array ref");
		tie my @t, 'TA', @$x;
		close_to($F{$fn}->(\@t), $want->{$fn}, "$name: $fn of a tied array");
		close_to($F{$fn}->([ $x->[0] ], @$x[ 1 .. $#$x ]), $want->{$fn}, "$name: $fn of an array ref and a list");
	}
}
diag(sprintf 'worst relative error %.3g (limit %.3g)', $worst, $TOL);

# A first-pass total that overflows, given as a flat list and mixed with an
# array ref, so that args_mean_of()'s second pass reads list arguments.
my $big = 2**1023;
is(mean($big, $big), $big, 'mean(2**1023, 2**1023) is 2**1023');
is(mean(-$big, -$big), -$big, 'mean(-2**1023, -2**1023) is -2**1023');
is(var($big, $big), 0, 'var(2**1023, 2**1023) is 0');
is(sd($big, $big), 0, 'sd(2**1023, 2**1023) is 0');
is(sd(-$big, -$big), 0, 'sd(-2**1023, -2**1023) is 0');
is(var($big, [$big], $big), 0, 'var of 2**1023 three times, list and array ref, is 0');
is(sd([$big], $big, [$big]), 0, 'sd of 2**1023 three times, two array refs around a list value, is 0');
is(var([$big], [$big, $big]), 0, 'var of 2**1023 three times in two array refs is 0');

# An undef that leaves fewer than two values is reported as the undef, not as
# a short sample.
for my $fn (qw(sd var)) {
	my $f = $fn eq 'sd' ? \&sd : \&var;
	throws_ok { $f->(undef, 1) } qr/^\Q$fn\E: undefined value at argument index 0 /,
		"$fn(undef, 1) croaks on the undef";
	throws_ok { $f->([undef, 1]) } qr/^\Q$fn\E: undefined value at array ref index 0 \(argument 0\)/,
		"$fn([undef, 1]) croaks on the undef";
}

# A tied array read twice, once per pass. FETCHSIZE and FETCH answer from the
# first list until the first FETCHSIZE of the second pass, which switches them
# to the second list.
{
	package TwoReads;
	sub TIEARRAY { my ($c, $first, $second) = @_; return bless { l => [ $first, $second ], k => 0, sizes => 0 }, $c }
	sub reset { $_[0]{k} = 0; $_[0]{sizes} = 0 }
	sub FETCHSIZE { my $s = shift; $s->{k} = 1 if $s->{sizes}++; return scalar @{ $s->{l}[ $s->{k} ] } }
	sub FETCH { return $_[0]{l}[ $_[0]{k} ][ $_[1] ] }
}
for my $fn (qw(sd var)) {
	my $f = $fn eq 'sd' ? \&sd : \&var;
	tie my @grow, 'TwoReads', [1, 2, 3], [1, 2, 3, 100];
	throws_ok { $f->(\@grow) } qr/^\Q$fn\E: a tied array changed its length between reads/,
		"$fn: a tied array that grows between the passes croaks";
	tie my @shrink, 'TwoReads', [1, 2, 3, 4], [1, 2];
	throws_ok { $f->(5, \@shrink) } qr/^\Q$fn\E: a tied array changed its length between reads/,
		"$fn: a tied array that shrinks between the passes croaks";
	tie my @undef, 'TwoReads', [1, 2, 3], [1, undef, 3];
	throws_ok { $f->(\@undef) } qr/^\Q$fn\E: undefined value at array ref index 1 \(argument 0\)/,
		"$fn: a tied array whose element turns undef in the second pass croaks";
	tie my @same, 'TwoReads', [1, 2, 3], [1, 2, 3];
	is($f->(\@same), 1, "$fn: a tied array that reads the same twice gives the variance of 1, 2, 3");
	no_leaks_ok { (tied @grow)->reset; eval { $f->(\@grow) } } "$fn: no leaks when the resized array croaks";
}

done_testing();
