#!/usr/bin/env perl
# value_counts(): the cases a mutation run on 2026-12-21 found untested (659 C
# mutants of the XSUB, increment_count(), vc_row_at() and the nk_* renderers).
#
# A key is the value's perl stringification (README), so every expected hash
# below is spec(), the hash `$h{"$copy"}++` builds on the running perl, and not
# a literal: perl writes infinities, NaN, -0.0 and wide-NV digits differently
# across the support matrix (inf before 5.22, -0 on 5.10 and 5.12, 33 digits
# on quadmath).  Where the inputs come from pandas, the case names its test:
#   pandas 3.0.4, pandas/tests/test_algos.py, TestValueCounts:
#     test_value_counts_uint64  (np.array([2**63]); np.array([-1, 2**63]))
#     test_value_counts_dropna  ([10.3, 5.0, 5.0]; [10.3, 10.3, 5.0, 5.0, 5.0, None])
# pandas keys those by value, so 5.0 and 5 are one key there and "5" here, as
# perl prints both; on a 32-bit IV perl 2**63 is a float and is keyed as perl
# prints that float.  The rest is perl surface with no pandas analogue: tied
# containers, holes, each() iterators, array-of-arrays positions.
#
# Number keys.  increment_count() renders a bare integer, and on a double build
# a bare double (nk_num_pv(), nk_nv_pv()), into its own buffer instead of
# asking perl.  So each number below reaches value_counts() as a fresh copy
# with no cached string, which is the path a mutant changed unnoticed:
# negative integers and UVs, the 15-digit carry to 1e+15, a one-digit
# mantissa in exponent form, infinities and NaN.

require 5.010;
use strict;
use warnings FATAL => 'all';
use Config;
use Stats::LikeR qw(value_counts);
use Test::Exception; # throws_ok
use Test::More;
use Test::LeakTrace 'no_leaks_ok';
use Tie::Array;
use Tie::Hash;

#Expected counts: what a perl hash keyed by each defined value's string gives.
sub spec {
	my %h;
	for my $v (@_) {
		next unless defined $v;
		my $c = $v; # the copy takes the cached string, not the caller's value
		$h{"$c"}++;
	}
	return \%h;
}
#A list of fresh copies, so no string cached by an earlier call is reused.
sub fresh { return map { my $c = $_; $c } @_ }

my $inf = 9**9**9;
my $nan = $inf - $inf;
my $zero = 0.5;
my $negzero = -($zero - 0.5); # -0.0, computed so that it is not folded to an integer
my $iv_max = ~0 >> 1;
my $iv_min = -$iv_max - 1;

#--------
# number keys, each through the list and the array-ref forms
#--------
my @NUM = (
	[ 'pandas test_value_counts_uint64 [2**63]', [ 9223372036854775808 ] ],
	[ 'pandas test_value_counts_uint64 [-1, 2**63]', [ -1, 9223372036854775808 ] ],
	[ 'pandas test_value_counts_dropna [10.3, 5.0, 5.0]', [ 10.3, 5.0, 5.0 ] ],
	[ 'pandas test_value_counts_dropna [10.3, 10.3, 5.0, 5.0, 5.0, None]', [ 10.3, 10.3, 5.0, 5.0, 5.0, undef ] ],
	[ 'negative integers', [ -1, -3, -3, -10, -1000000007, -1 ] ],
	[ 'IV_MIN, IV_MAX and UV_MAX', [ $iv_min, $iv_max, ~0, $iv_min, ~0 ] ],
	[ 'infinities and NaN', [ $inf, -$inf, $nan, $inf, 1 ] ],
	[ 'zero and -0.0', [ 0.0, $negzero, 0 ] ],
	[ '15 nines, below and at the carry', [ 999999999999999.0, 999999999999999.75, 0.999999999999999, 0.9999999999999997, 9.999999999999996e-5 ] ],
	[ 'one-digit mantissa in exponent form', [ 1e15, 2e-5, 1e-300, 3e100, 1e21, 5e-324 ] ],
	[ 'several digits in exponent form', [ 1.5e15, 1.25e-5, 1.2345e-300, 6.02214076e23 ] ],
);
for my $case (@NUM) {
	my ($name, $vals) = @$case;
	is_deeply( value_counts( fresh(@$vals) ), spec(@$vals), "$name: list" );
	is_deeply( value_counts( [ fresh(@$vals) ] ), spec(@$vals), "$name: array ref" );
	is_deeply( value_counts( [ map { +{ v => $_ } } fresh(@$vals) ], 'v' ), spec(@$vals), "$name: AoH" );
}

#--------
# 3000 seeded doubles, a third of them within 0.004 of a 15-digit tie,
# a third integral and at or beyond 1e15, the rest spread over 40 decades
#--------
{
	srand 20261221;
	my (@vals, $bad);
	for my $k (1 .. 3000) {
		my $x;
		if ($k % 3 == 0) {
			my $n = int( rand 9e14 ) + 1e14;
			$x = ( $n + 0.5 + ( rand() - 0.5 ) * 0.008 ) * 10**( int( rand 30 ) - 25 );
		} elsif ($k % 3 == 1) {
			# the left operand is not integral, so perl multiplies as doubles and
			# the integral result stays a double, not an integer
			$x = ( int( rand 9e15 ) + 0.5 ) * ( rand() < 0.5 ? -2 : 2 );
		} else {
			$x = ( rand() - 0.5 ) * 10**( int( rand 40 ) - 20 );
		}
		push @vals, $x;
	}
	my $got = value_counts( [ fresh(@vals) ] );
	my $want = spec(@vals);
	is_deeply( $got, $want, '3000 doubles near ties, integral and spread: keyed as perl prints them' );
}

#--------
# tied containers: a tied array of values, and a tied scalar argument whose
# FETCH returns what was never stored in it
#--------
{
	tie my @t, 'Tie::StdArray';
	@t = ( 'a', 'b', 'a', undef, 2, 2.5 );
	is_deeply( value_counts( \@t ), spec( 'a', 'b', 'a', undef, 2, 2.5 ), 'tied array of values' );
	tie my @rows, 'Tie::StdArray';
	@rows = ( { v => 'x' }, { v => 'y' }, { v => 'x' } );
	is_deeply( value_counts( \@rows, 'v' ), { x => 2, y => 1 }, 'tied array of hashes, by key' );
}
{
	package FetchOnly;
	sub TIESCALAR { my ($class, $v) = @_; return bless { v => $v }, $class }
	sub FETCH { return $_[0]{v} }
	sub STORE { }
}
{
	tie my $s, 'FetchOnly', [ 1, 1, 2 ];
	is_deeply( value_counts($s), { 1 => 2, 2 => 1 }, 'tied scalar argument: an array ref only FETCH gives' );
	tie my $t, 'FetchOnly', 'a';
	is_deeply( value_counts($t), { a => 1 }, 'tied scalar argument: a value only FETCH gives' );
	tie my $u, 'FetchOnly', undef;
	throws_ok { value_counts($u) } qr/first argument is undefined/, 'tied scalar argument that FETCHes undef: croaks';
	tie my $k, 'FetchOnly', 'v';
	is_deeply( value_counts( [ { v => 3 }, { v => 3 } ], $k ), { 3 => 2 }, 'tied scalar key: the name only FETCH gives' );
}

#--------
# undef rows and holes, when a key or position is given
#--------
{
	my @aoh = ( { v => 'a' }, undef, { v => 'b' }, { v => 'a' }, 'gone', { v => 'b' } );
	delete $aoh[4]; # a hole
	is_deeply( value_counts( \@aoh, 'v' ), { a => 2, b => 2 }, 'AoH: an undef row and a hole are skipped' );
	my @aoa = ( [ 1, 'p' ], undef, [ 2, 'q' ] );
	delete $aoa[0];
	is_deeply( value_counts( \@aoa, 1 ), { q => 1 }, 'AoA: an undef row and a deleted row are skipped' );
	is_deeply( value_counts( [ undef, undef ], 'v' ), {}, 'AoH of undef rows only: {}, no row to lack the key' );
}

#--------
# the croaks a key or position can reach
#--------
throws_ok { value_counts( [ [ 1, 2 ], [ 3, 4 ] ], 'x' ) }
	qr/array element 0 is an ARRAY ref but index 'x' is not numeric/, 'AoA with a name for a position: croaks';
throws_ok { value_counts( [ { v => 1 }, [ 1 ], { v => 2 } ], 'v' ) }
	qr/array element 1 is an ARRAY ref but index 'v' is not numeric/, 'a row of the wrong kind, named by its position';
throws_ok { value_counts( [ { v => 1 }, \1 ], 'v' ) }
	qr/unsupported nested reference type in array element 1/, 'AoH with a scalar ref row: croaks';
throws_ok { value_counts( [ { v => 1 }, sub { 1 } ], 'v' ) }
	qr/unsupported nested reference type in array element 1/, 'AoH with a code ref row: croaks';
throws_ok { value_counts( [ 'a', { v => 1 } ], 'v' ) }
	qr/array element 0 is not a reference/, 'AoH with a plain value as a row: croaks';
throws_ok { value_counts( { a => \1 } ) }
	qr/Unsupported nested reference type/, 'hash with a scalar ref value, no key: croaks';

#--------
# positions in an AoA and in a row-oriented hash of arrays: the bounds of
# "column not found", from the first and from the last element
#--------
{
	my @POS = (
		# position, rows, expected counts or undef for "column not found"
		[ 0,  [ [ 1, 2 ] ], { 1 => 1 } ],
		[ 1,  [ [ 1, 2 ] ], { 2 => 1 } ],
		[ 2,  [ [ 1, 2 ] ], undef ],
		[ -1, [ [ 1, 2 ] ], { 2 => 1 } ],
		[ -2, [ [ 1, 2 ] ], { 1 => 1 } ],
		[ -3, [ [ 1, 2 ] ], undef ],
		[ 2,  [ [ 1 ], [ 1, 2, 3 ] ], { 3 => 1 } ],
		[ -3, [ [ 1 ], [ 1, 2, 3 ] ], { 1 => 1 } ],
		[ 1,  [ [ 1, undef ] ], {} ],   # the row has position 1, holding undef: found, nothing counted
		[ 0,  [ [] ], undef ],
		[ $iv_min, [ [ 1, 2 ] ], undef ], # -$iv_min overflowed before 0.3508 and returned {}
		[ -$iv_max, [ [ 1, 2 ] ], undef ],
		[ $iv_max, [ [ 1, 2 ] ], undef ],
		[ -1e30, [ [ 1, 2 ] ], undef ],   # perl reads it as IV_MIN, as $a[-1e30]
		[ '1.5', [ [ 1, 2 ] ], { 2 => 1 } ], # perl truncates a fractional position, as $a[1.5]
	);
	# 2**32 + 1 was narrowed to position 1 on a 32-bit perl with 64-bit integers;
	# with a 32-bit IV perl reads it as -1, as $a[2**32 + 1] there
	push @POS, [ 4294967297, [ [ 1, 2 ] ], undef ] if $Config{ivsize} == 8;
	for my $p (@POS) {
		my ($i, $rows, $want) = @$p;
		my $hoa = { map { ( "r$_" => $rows->[$_] ) } 0 .. $#$rows };
		for my $shape ( [ 'AoA', $rows ], [ 'HoA rows', $hoa ] ) {
			my $got = eval { value_counts( $shape->[1], $i ) };
			if ( defined $want ) {
				is_deeply( $got, $want, "$shape->[0] position $i of rows of " . join( ',', map { scalar @$_ } @$rows ) )
					or diag($@);
			} else {
				like( $@, qr/column '\Q$i\E' not found/, "$shape->[0] position $i: column not found" );
			}
		}
	}
}

#--------
# the caller's data is left as it was: no row is extended, no hole filled
#--------
{
	my @rows = ( [ 1 ], [ 1, 2, 3, 4 ] );
	value_counts( \@rows, 3 );
	value_counts( \@rows, -4 );
	is( scalar @{ $rows[0] }, 1, 'AoA: a short row is not extended to the position read' );
	my %hr = ( a => [ 1 ], b => [ 1, 2, 3, 4 ] );
	value_counts( \%hr, 3 );
	is( scalar @{ $hr{a} }, 1, 'HoA rows: a short row is not extended to the position read' );
	my @a = ( 1, 2, 3 );
	delete $a[1];
	value_counts( \@a );
	ok( !exists $a[1], 'array ref: a hole stays a hole' );
	my %col = ( c => [ 1, 2, 3 ] );
	delete $col{c}[1];
	value_counts( \%col, 'c' );
	ok( !exists $col{c}[1], 'HoA column: a hole stays a hole' );
	my %all = ( c => [ 1, 2, 3 ] );
	delete $all{c}[1];
	value_counts( \%all );
	ok( !exists $all{c}[1], 'HoA without a key: a hole stays a hole' );
	my @holey = ( [ 'x', 'y' ] );
	$holey[0][3] = 'z'; # a hole at 2
	value_counts( \@holey, 2 );
	ok( !exists $holey[0][2], 'AoA: a hole at the position read stays a hole' );
}

#--------
# a hash the caller is part-way through with each(): every value is counted.
# Each total is 30, so a walk that starts from the caller's place misses one.
#--------
{
	my %hoh = map { ( "r$_" => { v => $_ % 3 } ) } 1 .. 30;
	my $total = sub { my $n = 0; $n += $_ for values %{ $_[0] }; $n };
	keys %hoh; each %hoh;
	is( $total->( value_counts( \%hoh, 'v' ) ), 30, 'HoH by key, mid-each: all 30 rows counted' );
	keys %hoh; each %hoh;
	is( $total->( value_counts( \%hoh ) ), 30, 'HoH without a key, mid-each: all 30 rows counted' );
	my %inner = map { ( "k$_" => $_ % 2 ) } 1 .. 30;
	keys %inner; each %inner;
	is( $total->( value_counts( { r => \%inner } ) ), 30, 'an inner hash mid-each: all 30 cells counted' );
	my %hs = map { ( "s$_" => $_ % 4 ) } 1 .. 30;
	keys %hs; each %hs;
	is( $total->( value_counts( \%hs ) ), 30, 'a hash of scalars mid-each: all 30 values counted' );
	my %hoa = map { ( "r$_" => [ $_ % 5, 'z' ] ) } 1 .. 30;
	keys %hoa; each %hoa;
	is( $total->( value_counts( \%hoa, 0 ) ), 30, 'HoA rows by position, mid-each: all 30 rows counted' );
}

#--------
# leaks, on the paths above that only this file reaches
#--------
SKIP: {
	skip 'Devel::Cover perturbs refcounts', 4 if $INC{'Devel/Cover.pm'};
	no_leaks_ok { value_counts( -1, ~0, 1e15, 0.999999999999999, 9**9**9 ) } 'no leaks: number keys';
	no_leaks_ok { eval { value_counts( [ [ 1, 2 ] ], -9 ) } } 'no leaks: column not found by position';
	no_leaks_ok { eval { value_counts( [ { v => 1 }, \1 ], 'v' ) } } 'no leaks: unsupported row type';
	tie my @t, 'Tie::StdArray';
	@t = ( 'a', 'b', 'a' );
	no_leaks_ok { value_counts( \@t ) } 'no leaks: tied array of values';
}

done_testing();
