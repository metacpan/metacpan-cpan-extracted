#!/usr/bin/env perl
# min() and max() when the answer is at or beyond 2**53, where an integer
# argument and a floating-point one can be equal as NVs and still differ.
#
# Provenance: each expectation is the exact extreme of its arguments read as
# real numbers, as in t/csort.int64.t, written as the decimal digits of that
# number.  R has no 64-bit integers to take a reference from, and List::Util
# 1.70 is not one: it compares as NVs, so its min(9007199254740992.0,
# 9007199254740993) and max(-9007199254740992.0, -9007199254740993) are both
# whichever argument comes first.
#
# Up to 0.3507 minmax_exact_sv() looked only at integer arguments, so a
# non-integer one that tied with the best integer as an NV was passed over:
# min(9007199254740992.0, 9007199254740993) returned 9007199254740993 and
# max(18446744073709551615, 2**64) returned 18446744073709551615 on a double
# build.  A value it cannot read again (a tied array, an overloaded object)
# makes the answer the NV when it ties; a numeric string that is not an
# integer counts as its NV.  The boundary, UV/IV and non-tying cases below are
# those mutation runs (2026-12-21) showed no test held.
require 5.010;
use strict;
use warnings FATAL => 'all';
use Config;
use B ();
use Test::More;
use Stats::LikeR qw(min max);

# The value of x as decimal digits: an integer SV's own digits, or an NV through
# perl's own %.0f, which rounds the same on every platform and is exact for
# the integer-valued NVs here.  perl writes only values below 2**64 itself and
# hands the rest to the C library, and the MSVCRT stops at 17 digits: it wrote
# 2**64 as 18446744073709552000 on Strawberry 5.24 (0.3509).  So 2**64 is named.
sub exact_str {
	my $x = shift;
	return "$x" if B::svref_2object(\$x)->FLAGS & B::SVf_IOK();
	return '2**64' if $x == 18446744073709551616.0;
	return sprintf('%.0f', $x);
}
sub is_iok { return B::svref_2object(\$_[0])->FLAGS & B::SVf_IOK() ? 1 : 0 }

{
	package OneTie;
	sub TIEARRAY  { return bless [ $_[1] ], $_[0] }
	sub FETCH     { return $_[0][0] }
	sub FETCHSIZE { return 1 }
}
{
	package Num;
	use overload '0+' => sub { ${ $_[0] } }, fallback => 1;
	sub new { my ($c, $v) = @_; return bless \$v, $c }
}

# The literals with ".0" are NVs; the premise of every tie below.
my ($p53, $m53, $p64) = (9007199254740992.0, -9007199254740992.0, 18446744073709551616.0);
ok(!is_iok($p53) && !is_iok($m53) && !is_iok($p64), 'the ".0" literals are NVs, not integers');

SKIP: {
	skip 'needs 64-bit IVs', 37 if $Config{ivsize} < 8;
	# A non-integer NV that is the true extreme.
	is(exact_str(min($p53, 9007199254740993)), '9007199254740992', 'min: 2**53 as an NV beats 9007199254740993');
	is(exact_str(min([9007199254740993, $p53])), '9007199254740992', 'min: the same in an array, NV last');
	is(exact_str(max($m53, -9007199254740993)), '-9007199254740992', 'max: -2**53 as an NV beats -9007199254740993');
	is(exact_str(max(18446744073709551615, $p64)), '2**64', 'max: 2**64 as an NV beats UV_MAX');
	# An integer that is the true extreme despite the tie.
	is(exact_str(max($p53, 9007199254740993)), '9007199254740993', 'max: 9007199254740993 beats 2**53 as an NV');
	is(exact_str(min(18446744073709551615, $p64)), '18446744073709551615', 'min: UV_MAX beats 2**64 as an NV');
	is(exact_str(max([9007199254740992, $p53])), '9007199254740992', 'max: an integer equal to the NV');
	# Values minmax_exact_sv() cannot read exactly; a tie gives the NV answer.
	tie my @t, 'OneTie', 9007199254740992;
	is(exact_str(min(\@t, 9007199254740993)), '9007199254740992', 'min: a tied element that ties');
	is(exact_str(max(\@t, 9007199254740993)), sprintf('%.0f', 9007199254740993),
		'max: a tied element that ties gives the NV answer, 2**53 on a double build');
	is(exact_str(min(Num->new(9007199254740992), 9007199254740993)), '9007199254740992', 'min: an overloaded object that ties');
	is(exact_str(min(['9.007199254740992e15'], 9007199254740993)), '9007199254740992', 'min: a numeric string that ties');
	# Ties at 2**63, where IV_MAX's NV is past the IV range, and below 2**64.
	is(exact_str(min(9223372036854775807, 9223372036854775808.0)), '9223372036854775807', 'min: IV_MAX below 2**63 as an NV');
	is(exact_str(max(9223372036854775807, 9223372036854775808.0)), '9223372036854775808', 'max: 2**63 as an NV above IV_MAX');
	is(exact_str(max(9223372036854775809, 9223372036854775808.0)), '9223372036854775809', 'max: a UV above 2**63 as an NV');
	is(exact_str(min(9223372036854775809, 9223372036854775808.0)), '9223372036854775808', 'min: 2**63 as an NV below that UV');
	# Values not read again that do not tie leave the integer answer alone, and
	# the one that ties decides whichever comes first.
	is(exact_str(max(Num->new(1), 9007199254740993)), '9007199254740993', 'max: an overloaded object that does not tie');
	is(exact_str(max(Num->new(9007199254740992), 9007199254740993)), sprintf('%.0f', 9007199254740993),
		'max: an overloaded object that ties gives the NV answer');
	is(exact_str(max(Num->new(9007199254740992), Num->new(1), 9007199254740993)), sprintf('%.0f', 9007199254740993),
		'max: the same with a smaller overloaded object after it');
	is(exact_str(max([Num->new(9007199254740992), Num->new(1)], 9007199254740993)), sprintf('%.0f', 9007199254740993),
		'max: the same in an array');
	# An integer that rounds up or down to an NV argument, in the UV and IV
	# ranges: the NV is the answer when it is beyond the integer.
	is(exact_str(max(9223372036854776833, 9223372036854777856.0)), '9223372036854777856', 'max: 2**63 + 2048 as an NV above 2**63 + 1025');
	is(exact_str(max(4611686018427388417, 4611686018427388928.0)), '4611686018427388928', 'max: 2**62 + 1024 as an NV above 2**62 + 513');
	is(exact_str(min(4611686018427388415, 4611686018427387904.0)), '4611686018427387904', 'min: 2**62 as an NV below 2**62 + 511');
	# An integer equal to the NV argument is returned as that integer.
	ok(is_iok(max([9007199254740992, $p53])), 'max: an IV equal to the NV is returned as an integer');
	ok(is_iok(max([9223372036854775808, 9223372036854775808.0])), 'max: a UV equal to the NV is returned as an integer');
	is(exact_str(min(Num->new(1e20), 9007199254740993)), '9007199254740993', 'min: an overloaded object that does not tie');
	# A non-integer that does not tie leaves the integer answer alone.
	is(exact_str(max([2.5, 18446744073709551615])), '18446744073709551615', 'max: a fraction far below does not tie');
	# An integer read from a string is exact like any other.
	is(exact_str(max(['9007199254740993', 9007199254740992])), '9007199254740993', 'max: an integer string is read exactly');
	is(exact_str(min(['-9007199254740993', -9007199254740992])), '-9007199254740993', 'min: the same, negative');
	# The 2**53 gate is inclusive at both ends, for both functions: each of
	# these answers is an integer whose NV is exactly +-2**53 on a double build.
	is(exact_str(min([-9007199254740993, -9007199254740992])), '-9007199254740993', 'min at -2**53');
	is(exact_str(max([9007199254740993, 9007199254740992])), '9007199254740993', 'max at +2**53');
	is(exact_str(min([9007199254740993, 9007199254740995])), '9007199254740993', 'min at +2**53');
	is(exact_str(max([-9007199254740993, -9007199254740995])), '-9007199254740993', 'max at -2**53');
	is(exact_str(max([-9223372036854775808, -9223372036854775807])), '-9223372036854775807', 'max of two negatives at -2**63');
	# Ties between two UVs, and between a UV and an IV at 2**63.
	is(exact_str(min(18446744073709551615, 18446744073709551614)), '18446744073709551614', 'min of two UVs');
	is(exact_str(min([18446744073709551614, 18446744073709551615])), '18446744073709551614', 'min of two UVs, smaller first');
	is(exact_str(min(9223372036854775808, 9223372036854775807)), '9223372036854775807', 'min: IV_MAX below 2**63 as a UV');
	is(exact_str(min(9223372036854775807, 9223372036854775808)), '9223372036854775807', 'min: the same, IV first');
}

# An NV extreme beyond 2**53 with no integer argument stays that NV.
for my $c ([min => \&min, [-1e300, 1, 2], -1e300], [max => \&max, [1e20, 3, -5], 1e20]) {
	my ($fn, $f, $x, $want) = @$c;
	my $got = $f->($x);
	ok($got == $want && !is_iok($got), "$fn: an NV extreme beyond 2**53 is that NV");
	$got = $f->(@$x);
	ok($got == $want && !is_iok($got), "$fn: the same as a list");
}
done_testing();
