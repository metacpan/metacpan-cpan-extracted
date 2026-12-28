#!/usr/bin/env perl
# Perl code that runs while a test reads its data, and changes what the test
# has still to use.  Found on 2026-12-26, before 0.3509 shipped, from a review
# of LikeR.xs by Kimi (likerr.kimi3.1pro.check.py), whose two reports were on
# t_test(); probing the other functions found the rest.
#
# 1. t_test(), cor_test(), var_test(), fisher_test(), ks_test(), wilcox_test(),
#    prop_test() and power_t_test() kept a pointer into the caller's
#    alternative (and cor_test()'s method, power_t_test()'s type) and compared
#    or reported it after reading the data.  A FETCH, or an overloaded number,
#    that wrote to that scalar changed the test: "less" gave the two-sided
#    p-value.  One that undefined it left the pointer in freed memory.
# 2. The paired t_test() took x's and y's element before the FETCH of either,
#    so a FETCH that emptied the other array left it a freed scalar, whose next
#    value was read as data.
#
# The cases are this module's own: R has no tied values.  In 1 the expected
# result is that of the same call on plain data, whose values the *.R.t files
# check against R; in 2 the means are worked out by hand.  Without the fix
# every subtest of 1 except the leak checks fails, and so does every mean
# difference of 2 (perl 5.44.0).

require 5.010;
use strict;
use warnings FATAL => 'all';
use Test::More;
use Test::LeakTrace 'no_leaks_ok';
use Stats::LikeR qw(t_test cor_test var_test fisher_test ks_test wilcox_test prop_test power_t_test);

our ($option, $change); # the caller's string, and the code each FETCH runs

{
	package Sample; # a tied array
	sub TIEARRAY { my ($class, @v) = @_; return bless [@v], $class }
	sub FETCHSIZE { return scalar @{ $_[0] } }
	sub FETCH { $main::change->(); return $_[0][ $_[1] ] }
}
{
	package Number; # an object that is a number
	use overload '0+' => sub { $main::change->(); return $_[0]{v} }, fallback => 1;
	sub new { my ($class, $v) = @_; return bless { v => $v }, $class }
}
sub sample { tie my @t, 'Sample', @_; return \@t }

# Set $option to a string in a buffer of its own: one that perl shares with a
# constant (copy on write) would be left behind intact when $option changes.
sub set_option {
	my ($v) = @_;
	$option = substr $v, 0, 2;
	$option .= substr $v, 2;
	return;
}

my %change = (
	# the same length, so that it is written over the old bytes
	'is overwritten' => sub { substr($option, 0, length $option) = 'z' x length $option if defined $option },
	'is undefined'   => sub { undef $option },
);
my @x = (1, 2.5, 4, 8, 9);
my @y = (3, 1, 7, 6, 12);
my @case = (
	[ 't_test, alternative', [qw(less greater)], sub { t_test(sample(@x), \@y, alternative => $option) } ],
	[ 't_test of one sample, alternative', [qw(less greater)], sub { t_test(sample(@x), alternative => $option) } ],
	[ 't_test of pairs, alternative', [qw(less greater)], sub { t_test(sample(@x), \@y, paired => 1, alternative => $option) } ],
	[ 'cor_test, alternative', [qw(less greater)], sub { cor_test(sample(@x), \@y, alternative => $option) } ],
	[ 'cor_test, method', [qw(kendall spearman)], sub { cor_test(sample(@x), \@y, method => $option) } ],
	[ 'var_test, alternative', [qw(less greater)], sub { var_test(sample(@x), \@y, alternative => $option) } ],
	[ 'fisher_test, alternative', [qw(less greater)], sub { fisher_test([ sample(3, 1), [ 2, 6 ] ], alternative => $option) } ],
	[ 'ks_test, alternative', [qw(less greater)], sub { ks_test(sample(@x), \@y, alternative => $option) } ],
	[ 'wilcox_test, alternative', [qw(less greater)], sub { wilcox_test(sample(@x), \@y, alternative => $option) } ],
	[ 'prop_test, alternative', [qw(less greater)], sub { prop_test(sample(15, 25), [ 50, 50 ], alternative => $option) } ],
	[ 'power_t_test, alternative', [qw(one.sided less)], sub { power_t_test(n => Number->new(20), delta => 1, alternative => $option) } ],
	[ 'power_t_test, type', [qw(one.sample paired)], sub { power_t_test(n => Number->new(20), delta => 1, type => $option) } ],
);
for my $case (@case) {
	my ($name, $values, $call) = @$case;
	for my $value (@$values) {
		$change = sub { };
		set_option($value);
		my $expected = $call->();
		for my $how (sort keys %change) {
			$change = $change{$how};
			set_option($value);
			is_deeply(eval { $call->() } || $@, $expected, "$name => '$value' $how during the call");
		}
	}
}

# 2. pairs whose FETCH empties the other sample, then makes new scalars, which
# perl puts where the freed ones were
{
	package Empties; # a tied scalar
	my @new;
	sub TIESCALAR { my ($class, $v, $other) = @_; return bless { v => $v, other => $other }, $class }
	sub FETCH {
		my $self = shift;
		@{ $self->{other} } = ();
		@new = map { 1000 + $_ } 1 .. 40;
		return $self->{v};
	}
}
# x is 1, 2, 4, 8 and y four zeros, so the estimate is the mean of the x kept.
# Emptying y loses the pair in hand; emptying x does not, as x was read first.
for my $c ([ 'x', 2, 1.5, 1 ], [ 'x', 3, 7 / 3, 2 ], [ 'y', 2, 7 / 3, 2 ], [ 'y', 3, 3.75, 3 ]) {
	my ($tied, $at, $mean, $df) = @$c;
	my %s = (x => [ 1, 2, 4, 8 ], y => [ 0, 0, 0, 0 ]);
	tie $s{$tied}[$at], 'Empties', $s{$tied}[$at], $s{ $tied eq 'x' ? 'y' : 'x' };
	my $r = t_test($s{x}, $s{y}, paired => 1);
	is($r->{df}, $df, "paired t_test: ${tied}[$at] empties the other sample: the pairs kept");
	# 1e-14 is 20 ulps of a double at 3.75; the sums are of small integers
	cmp_ok(abs($r->{estimate} - $mean), '<', 1e-14, "paired t_test: ${tied}[$at] empties the other sample: the mean difference");
}

unless ($INC{'Devel/Cover.pm'}) {
	for my $case (@case) {
		my ($name, $values, $call) = @$case;
		$change = sub { };
		set_option($values->[0]);
		no_leaks_ok { $call->() } "no leaks: $name";
	}
	no_leaks_ok { eval { t_test(\@x, \@y, alternative => 'bogus') } } 'no leaks: a croak on the alternative';
}
done_testing();
