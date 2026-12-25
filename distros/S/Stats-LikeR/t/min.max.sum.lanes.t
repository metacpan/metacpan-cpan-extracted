#!/usr/bin/env perl
# sum(), min() and max() on an array ref, at every position of the four-lane
# scans (av_scan_sum(), av_scan_min(), av_scan_max() in LikeR.xs) and of the
# one-at-a-time tail and slow loop that finish what a scan leaves.
#
# The scans fold four elements per step and stop at the first element they
# cannot read without running perl code: a hole, undef, a string, a reference.
# A mutation run on 2026-12-21 showed that nothing tested such an element at
# lane positions 1-3 of a group: mutants that skipped the NULL test segfaulted
# on a hole there, and mutants that skipped the plain-number test folded an
# uninitialized value and returned it, and the suite passed both.  It also
# showed no test of an empty array ref, of an overloaded object in the slow
# loop, of a lane whose extreme is a zero beside an infinity, or of the fold
# of the last two lanes' rounding errors.
#
# Hand-written, with no R or Python reference: the cases are about where an
# element sits in a C scan, which neither has.  Expected values are perl's own
# arithmetic on small integers (exact on every NV width), croak messages,
# and IEEE 754-2019 maximum()/minimum() for the signed zeros, as in
# t/min.max.signed_zero.t.
require 5.010;
use strict;
use warnings FATAL => 'all';
use Config;
use Test::More;
use Test::Exception;
use Stats::LikeR qw(sum min max);

{
	package Num;
	use overload '0+' => sub { ${ $_[0] } }, fallback => 1;
	sub new { my ($c, $v) = @_; return bless \$v, $c }
}
my %F = (sum => \&sum, min => \&min, max => \&max);
sub want {
	my ($fn, @v) = @_;
	my $r = shift @v;
	for my $v (@v) {
		$r = $fn eq 'sum' ? $r + $v : $fn eq 'min' ? ($v < $r ? $v : $r) : ($v > $r ? $v : $r);
	}
	return $r;
}

# An empty array ref has no value to reduce.
throws_ok { sum([]) } qr/^sum needs >= 1 element/, 'sum([]) croaks';
throws_ok { min([]) } qr/^min needs >= 1 numeric element/, 'min([]) croaks';
throws_ok { max([]) } qr/^max needs >= 1 numeric element/, 'max([]) croaks';
is($F{$_}->([], 3, []), 3, "$_: empty array refs beside a value add nothing") for qw(sum min max);

# undef and a string as a list argument, before and after a number.
for my $fn (qw(sum min max)) {
	throws_ok { $F{$fn}->(1, undef) } qr/^\Q$fn\E: undefined value at argument index 1/, "$fn: an undef argument croaks";
	throws_ok { $F{$fn}->(undef, 1) } qr/^\Q$fn\E: undefined value at argument index 0/, "$fn: an undef first argument croaks";
	throws_ok { $F{$fn}->(1, 'abc') } qr/^\Q$fn\E: non-numeric value at argument index 1/, "$fn: a string argument croaks";
}

# Every length from 1 to 13 and every position: each lane of a full group, the
# tail, and (for min and max) the first element, which seeds the lanes.
for my $len (1 .. 13) {
	my @a = map { ($_ * 7 % 11) - 3 } 1 .. $len;
	for my $pos (0 .. $len - 1) {
		for my $fn (qw(sum min max)) {
			my $f = $F{$fn};
			my $at = "$fn, length $len, position $pos";
			# delete leaves a hole only before the last element
			if ($pos < $len - 1) {
				my @h = @a;
				delete $h[$pos];
				throws_ok { $f->(\@h) } qr/^\Q$fn\E: undefined value at array ref index $pos \(argument 0\)/, "$at: a hole croaks";
				ok(!exists $h[$pos], "$at: the hole is not filled in by reading it");
			}
			my @u = @a;
			$u[$pos] = undef;
			throws_ok { $f->(\@u) } qr/^\Q$fn\E: undefined value at array ref index $pos \(argument 0\)/, "$at: undef croaks";
			my @s = @a;
			$s[$pos] = 'abc';
			throws_ok { $f->(\@s) } qr/^\Q$fn\E: non-numeric value at array ref index $pos \(argument 0\)/, "$at: a string croaks";
			# A fresh numeric string each time: once read, a string carries its
			# number and the scan takes it as a plain one.
			my @n = @a;
			$n[$pos] = '' . (-100 - $pos);
			is($f->(\@n), want($fn, @a[0 .. $pos - 1], -100 - $pos, @a[$pos + 1 .. $len - 1]), "$at: a numeric string");
			my @o = @a;
			$o[$pos] = Num->new(200 + $pos);
			is($f->(\@o), want($fn, @a[0 .. $pos - 1], 200 + $pos, @a[$pos + 1 .. $len - 1]), "$at: an overloaded object");
		}
	}
}

# Overloaded objects as arguments and as array elements, all in the slow loop:
# the count it keeps decides which value seeds the extreme.
is(min(Num->new(5), [Num->new(-7), 2]), -7, 'min of overloaded objects in and out of an array');
is(max(Num->new(-5), [Num->new(7), -2]), 7, 'max of the same');
is(sum(Num->new(5), [Num->new(-7), 2]), 0, 'sum of the same');

# A lane whose extreme is a zero and which also holds an infinity: v * 0 is NaN
# for the infinity, so the zero's sign is unknown and the scan recomputes the
# range one element at a time.  The first element seeds every lane, so the
# zero and the infinity go at every pair of later positions.
my ($nz, $pz, $inf) = (-0.0, 0.0, 9**9**9);
sub sgn {
	my $x = shift;
	return 'NaN' if $x != $x;
	return "$x" if $x != 0;
	return sprintf('%g', $x) =~ /^-/ ? '-0' : '+0';
}
for my $len (3 .. 11) {
	for my $zpos (1 .. $len - 1) {
		for my $ipos (grep { $_ != $zpos } 1 .. $len - 1) {
			for my $z ([$nz, '-0'], [$pz, '+0']) {
				my @x = (-1) x $len;
				@x[$zpos, $ipos] = ($z->[0], -$inf);
				is(sgn(max(\@x)), $z->[1], "max, length $len, $z->[1] at $zpos, -Inf at $ipos");
				my @y = (1) x $len;
				@y[$zpos, $ipos] = ($z->[0], $inf);
				is(sgn(min(\@y)), $z->[1], "min, length $len, $z->[1] at $zpos, Inf at $ipos");
			}
		}
	}
}

# The fold of the four lanes' rounding errors: an integer just past 2**53 in
# each lane in turn, among small odd integers, so that each lane's own error
# term is nonzero.  sum() reads each value as an NV, which on a double build
# rounds 2**53 + 1 to 2**53, and its total is the exact sum of those NVs
# rounded once: here the exact sum is an IV sum with the big value replaced by
# its NV's own digits, and %.0f rounds that IV to an NV as sum() must.
SKIP: {
	skip 'needs 64-bit IVs', 16 if $Config{ivsize} < 8;
	my $big_nv = sprintf('%.0f', 9007199254740993) + 0; # the NV's integer value, as an IV
	for my $len (8, 12) {
		for my $pos (0 .. 7) {
			my @x = map { 2 * $_ + 1 } 0 .. $len - 1;
			$x[$pos] = 9007199254740993;
			my $exact = $big_nv;
			$exact += $x[$_] for grep { $_ != $pos } 0 .. $len - 1; # an IV sum, exact
			is(sprintf('%.0f', sum(\@x)), sprintf('%.0f', $exact), "sum, length $len, 2**53 + 1 at $pos");
		}
	}
}
done_testing();
