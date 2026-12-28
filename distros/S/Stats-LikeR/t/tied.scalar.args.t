#!/usr/bin/env perl
# A tied scalar, or an element of a tied hash, as an argument.
#
# Up to 0.3508 a function in C that tested its argument with SvROK() before it
# ran the get magic refused a frame passed as $t{df}, where %t is a tied hash.
# xs_args_hold() in LikeR.xs now copies such an argument for every XSUB, which
# FETCHes it once.  Each call below is made with the plain argument and with the
# tied one, freshly tied since a value once FETCHed stays readable, and must give
# the same answer.  There is no reference to compare with: R and Python have no
# tied variables.
require 5.010;
use strict;
use warnings FATAL => 'all';
use Test::More;
use Stats::LikeR qw(:all);
require Tie::Hash;

{
	package OnceScalar;
	our $n;
	sub TIESCALAR { my ($c, $v) = @_; return bless [$v], $c }
	sub FETCH { $n++; return $_[0][0] }
	sub STORE { die "the argument was written to\n" }
}
my $hoa = { x => [ 3, 1, 2, 2 ], y => [ 1, 2, 4, 5 ], g => [qw(a b a b)] };
my $aoh = [ map { my $i = $_; +{ map { ($_ => $hoa->{$_}[$i]) } keys %$hoa } } 0 .. 3 ];
my $hoh = { map { ("r$_" => $aoh->[$_]) } 0 .. 3 };
my $num = { x => [ 3, 1, 2, 2 ], y => [ 1, 2, 4, 5 ] };

my %call = (
	'cfilter'             => [ $hoa, sub { cfilter($_[0], keep => ['x']) } ],
	'cfilter keep'        => [ ['x'], sub { cfilter($hoa, keep => $_[0]) } ],
	'filter HoA'          => [ $hoa, sub { filter($_[0], col('x') > 1) } ],
	'filter AoH'          => [ $aoh, sub { filter($_[0], sub { $_->{x} > 1 }) } ],
	'csort HoA'           => [ $hoa, sub { csort($_[0], 'x') } ],
	'csort by'            => [ 'y', sub { csort($hoa, $_[0]) } ],
	'aoh2hoa'             => [ $aoh, sub { aoh2hoa($_[0]) } ],
	'hoa2aoh'             => [ $hoa, sub { hoa2aoh($_[0]) } ],
	'hoh2hoa'             => [ $hoh, sub { hoh2hoa($_[0]) } ],
	'transpose'           => [ $hoh, sub { transpose($_[0]) } ],
	'vals'                => [ $hoa, sub { vals($_[0], 'x') } ],
	'vals column'         => [ 'x', sub { vals($hoa, $_[0]) } ],
	'value_counts'        => [ $hoa, sub { value_counts($_[0], 'g') } ],
	'group_by'            => [ $hoa, sub { group_by($_[0], 'y', 'g') } ],
	'agg'                 => [ $hoa, sub { agg($_[0], by => 'g', agg => { y => 'mean' }) } ],
	'merge left'          => [ $hoa, sub { merge($_[0], { g => [qw(a b)], z => [ 7, 8 ] }, on => 'g') } ],
	'merge right'         => [ { g => [qw(a b)], z => [ 7, 8 ] }, sub { merge($hoa, $_[0], on => 'g') } ],
	'merge on'            => [ 'g', sub { merge($hoa, { g => [qw(a b)], z => [ 7, 8 ] }, on => $_[0]) } ],
	'col2col'             => [ $num, sub { col2col($_[0], 'cor') } ],
	'col2col function'    => [ 'cor', sub { col2col($num, $_[0]) } ],
	'sample'              => [ $aoh, sub { [ sort { $a->{y} <=> $b->{y} } @{ sample($_[0], 4) } ] } ],
	'mean'                => [ [ 1, 2, 6 ], sub { mean($_[0]) } ],
	'mean of scalars'     => [ 6, sub { mean(1, 2, $_[0]) } ],
	'sd'                  => [ [ 1, 2, 6 ], sub { sd($_[0]) } ],
	'cor'                 => [ [ 1, 2, 6 ], sub { cor([ 1, 2, 3 ], $_[0]) } ],
	'cor method'          => [ 'spearman', sub { cor([ 1, 2, 3 ], [ 1, 9, 6 ], $_[0]) } ],
	'quantile'            => [ [ 1, 2, 6 ], sub { quantile($_[0], probs => [0.5]) } ],
	't_test'              => [ [ 1, 2, 6 ], sub { t_test($_[0], mu => 1)->{'p_value'} } ],
	'lm'                  => [ $num, sub { lm(formula => 'y ~ x', data => $_[0])->{coefficients} } ],
	'lm formula'          => [ 'y ~ x', sub { lm(formula => $_[0], data => $num)->{coefficients} } ],
	'rnorm n'             => [ 3, sub { srand 1; rnorm(n => $_[0]) } ],
	'seq'                 => [ 5, sub { [ seq(1, $_[0]) ] } ],
	'select_cols'         => [ $hoa, sub { select_cols($_[0], 'x') } ],
	'nrow'                => [ $hoa, sub { nrow($_[0]) } ],
);
for my $name (sort keys %call) {
	my ($arg, $f) = @{ $call{$name} };
	my $want = eval { $f->($arg) };
	is($@, '', "$name: the plain argument is taken") or next;
	ok(defined $want, "$name: ... and gives an answer");
	{
		tie my $t, 'OnceScalar', $arg;
		$OnceScalar::n = 0;
		my $got = eval { $f->($t) };
		is($@, '', "$name: a tied scalar is taken");
		is_deeply($got, $want, "$name: ... with the same answer");
		is($OnceScalar::n, 1, "$name: ... FETCHed once");
	}
	{
		tie my %t, 'Tie::StdHash';
		$t{df} = $arg;
		is_deeply(eval { $f->($t{df}) }, $want, "$name: an element of a tied hash gives the same answer") or diag($@);
	}
}
# A FETCH that assigns to, or frees, the other arguments: they are read as they
# were when the call was made.
{
	package Doer;
	sub TIESCALAR { my ($c, $f) = @_; return bless { f => $f }, $c }
	sub FETCH { return $_[0]{f}->() }
	sub STORE { }
}
{
	my ($by, @opt) = ('x', 'y');
	my $junk = sub { my @j = map { "junk$_" } 1 .. 200; return scalar @j };
	tie my $t, 'Doer', sub { $by = 'nosuch'; undef $by; $junk->(); $hoa };
	is_deeply(csort($t, $by), csort($hoa, 'x'), 'a FETCH that changes a later argument');
	tie my $u, 'Doer', sub { @opt = (); $junk->(); $hoa };
	is_deeply(csort($u, $opt[0]), csort($hoa, 'y'), 'a FETCH that frees a later argument');
	my @both;
	tie $both[0], 'Doer', sub { $#both = 0; $junk->(); $hoa };
	tie $both[1], 'Doer', sub { 'y' };
	is_deeply(csort($both[0], $both[1]), csort($hoa, 'y'), 'a FETCH that frees a later tied argument');
	tie my $b, 'Doer', sub { 'y' };
	my $d = { %$hoa };
	is_deeply(csort($d, $b), csort($hoa, 'y'), 'a plain argument before a tied one');
	my @w = (5, 6);
	{
		tie my $m, 'Doer', sub { $w[0] = 100; 7 };
		is(mean($w[0], $w[1], $m), 6, 'a FETCH that changes an earlier argument');
	}
}
done_testing();
