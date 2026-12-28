#!/usr/bin/env perl
#
# Objects as counts in binom_test(), fisher_test(), chisq_test(), epi_2x2() and
# cmh_test().  All five refused them up to 0.3508 ("not a number"), while sum()
# and pbinom() took them.  An object is now the number it converts to.
#
# R and Python have no such calling convention, so there is no upstream test to
# take: each result is compared with the same call on plain numbers, whose own
# values are pinned to R in t/binom_test.R.scipy.t, t/fisher_test.R.scipy.t and
# t/chisq_test.R.scipy.t.

require 5.010;
use strict;
use warnings FATAL => 'all';
use Config;
use Math::BigFloat;
use Math::BigInt;
use Test::More;
use Test::LeakTrace 'no_leaks_ok';
use Stats::LikeR qw(binom_test chisq_test cmh_test epi_2x2 fisher_test);

{
	package Num; # 0+ alone, run through a sub
	use overload '0+' => sub { $_[0]{code}->() }, fallback => 1;
	package Str; # "" alone
	use overload '""' => sub { $_[0]{text} }, fallback => 1;
	package Arr; # an array-based number
	use overload '0+' => sub { $_[0][0] }, fallback => 1;
	package Add; # overloads no conversion at all
	use overload '+' => sub { 7 }, fallback => 1;
	package Deep; # converts to another object
	use overload '0+' => sub { $_[0]{inner} }, fallback => 1;
	package Self; # converts to itself
	use overload '0+' => sub { $_[0] }, '""' => sub { $_[0] }, fallback => 1;
	package Tied;
	sub TIESCALAR { my ($class, $v) = @_; return bless { v => $v }, $class }
	sub FETCH { return $_[0]{v} }
}
# small tables: chisq_test() warns about the approximation, which is not the subject here
$SIG{__WARN__} = sub { warn $_[0] unless $_[0] =~ /approximation may be incorrect/ };
my $calls = 0;
sub num { my ($v) = @_; return bless { code => sub { $calls++; $v } }, 'Num' }
sub str { return bless { text => $_[0] }, 'Str' }

# the last line of the error a call dies with, or 'lived'
sub error_of {
	my ($code) = @_;
	return 'lived' if eval { $code->(); 1 };
	my ($last) = $@ =~ /([^\n]*)\n?\z/;
	$last =~ s/ at \S+ line \d+\.\z//;
	return $last;
}
# what a test returns, less chisq_test()'s copy of the data
sub result {
	my ($r) = @_;
	return { map { $_ => $r->{$_} } grep { $_ ne 'observed' } keys %$r };
}

# 1. Every call form, with each kind of object, against plain numbers.
my %kind = (
	'Math::BigInt'   => sub { Math::BigInt->new($_[0]) },
	'Math::BigFloat' => sub { Math::BigFloat->new($_[0]) },
	'0+'             => \&num,
	'""'             => \&str,
	'nested'         => sub { bless { inner => num($_[0]) }, 'Deep' },
);
my %form = (
	'binom_test(x, n)'         => sub { my ($o) = @_; binom_test($o->(6), $o->(10), p => 0.25) },
	'binom_test([s, f])'       => sub { my ($o) = @_; binom_test([ $o->(6), $o->(4) ]) },
	'fisher_test(AoA)'         => sub { my ($o) = @_; fisher_test([ [ $o->(10), $o->(2) ], [ $o->(3), $o->(15) ] ]) },
	'fisher_test(HoH)'         => sub { my ($o) = @_; fisher_test({ a => { x => $o->(10), y => $o->(2) }, b => { x => $o->(3), y => $o->(15) } }) },
	'fisher_test(3x2)'         => sub { my ($o) = @_; fisher_test([ [ $o->(5), 3 ], [ 1, $o->(4) ], [ $o->(7), 2 ] ]) },
	'chisq_test(array)'        => sub { my ($o) = @_; chisq_test([ $o->(10), $o->(20), $o->(30) ]) },
	'chisq_test(AoA)'          => sub { my ($o) = @_; chisq_test([ [ $o->(10), $o->(20) ], [ $o->(30), $o->(25) ] ]) },
	'chisq_test(HoH)'          => sub { my ($o) = @_; chisq_test({ a => { x => $o->(10), y => $o->(20) }, b => { x => $o->(30), y => $o->(25) } }) },
	'chisq_test(array, p)'     => sub { my ($o) = @_; chisq_test([ 10, 20, 30 ], p => [ $o->(1), $o->(2), $o->(5) ], rescale_p => 1) },
	'chisq_test(hash, p)'      => sub { my ($o) = @_; chisq_test({ a => 10, b => 20, c => 30 }, p => { a => $o->(1), b => $o->(2), c => $o->(5) }, rescale_p => 1) },
	'epi_2x2(a, b, c, d)'      => sub { my ($o) = @_; epi_2x2($o->(30), $o->(70), $o->(20), $o->(80), conf_level => 0.9) },
	'epi_2x2([a, b, c, d])'    => sub { my ($o) = @_; epi_2x2([ $o->(30), $o->(70), $o->(20), $o->(80) ]) },
	'epi_2x2([[a, b], [c, d]])' => sub { my ($o) = @_; epi_2x2([ [ $o->(30), $o->(70) ], [ $o->(20), $o->(80) ] ]) },
	'cmh_test'                 => sub { my ($o) = @_; cmh_test([ [ $o->(10), $o->(3), $o->(5), $o->(12) ], [ [ $o->(20), $o->(6) ], [ $o->(8), $o->(15) ] ] ]) },
);
for my $f (sort keys %form) {
	my $want = result($form{$f}->(sub { $_[0] }));
	for my $k (sort keys %kind) {
		is_deeply(result($form{$f}->($kind{$k})), $want, "$f: $k");
	}
}
# A one-way hash: an object that overloads 0+ is a cell, though it is a hash.
{
	my $want = result(chisq_test({ a => 10, b => 20, c => 30 }));
	for my $k ('Math::BigInt', 'Math::BigFloat', '0+', 'nested') {
		my $o = $kind{$k};
		is_deeply(result(chisq_test({ a => $o->(10), b => $o->(20), c => $o->(30) })), $want, "chisq_test(hash): $k");
	}
	# ... and a row that only overloads "" is still a row
	my @row = ({ x => 10, y => 20 }, { x => 30, y => 25 });
	my %hoh = (a => bless({ %{ $row[0] }, text => 5 }, 'Str'), b => bless({ %{ $row[1] }, text => 5 }, 'Str'));
	my %plain = (a => { %{ $row[0] }, text => 5 }, b => { %{ $row[1] }, text => 5 });
	is_deeply(result(chisq_test(\%hoh)), result(chisq_test(\%plain)), 'chisq_test(HoH): row objects that overload ""');
}

# 2. Each conversion runs once, tied or not.
for my $c ([ 'binom_test(x, n)', 2 ], [ 'fisher_test(AoA)', 4 ], [ 'chisq_test(AoA)', 4 ], [ 'epi_2x2(a, b, c, d)', 4 ], [ 'cmh_test', 8 ]) {
	$calls = 0;
	$form{ $c->[0] }->(\&num);
	is($calls, $c->[1], "$c->[0]: one conversion for each count");
}
{
	my @t = (10, 2);
	tie $t[0], 'Tied', num(10);
	is_deeply(fisher_test([ \@t, [ 3, 15 ] ]), fisher_test([ [ 10, 2 ], [ 3, 15 ] ]), 'an object behind a tied cell');
	is_deeply(result(chisq_test([ \@t, [ 30, 15 ] ])), result(chisq_test([ [ 10, 2 ], [ 30, 15 ] ])), 'the same in chisq_test()');
	is_deeply(epi_2x2([ \@t, [ 3, 15 ] ]), epi_2x2([ [ 10, 2 ], [ 3, 15 ] ]), 'the same in epi_2x2()');
	is_deeply(binom_test(\@t), binom_test([ 10, 2 ]), 'the same in binom_test()');
}

# 3. A binom_test() count past 2**53 stays exact.
SKIP: {
	skip 'needs a 64-bit IV', 1 if $Config{ivsize} < 8;
	my $n = 9007199254740993; # 2**53 + 1
	is(binom_test(num($n), num($n))->{'statistic'} . '', '9007199254740993', 'an object converting to 2**53 + 1');
}

# 4. What an object converts to is held to the rule for a plain value.
my @BAD = (
	[ 'text',          str('abc') ],
	[ 'empty text',    str('') ],
	[ 'undef',         num(undef) ],
	[ 'a plain reference', num([1]) ],
	[ 'no conversion', bless({}, 'Add') ],
	[ 'itself',        bless({}, 'Self') ],
	[ 'no overloading', bless({}, 'Nothing') ],
);
for my $c (@BAD) {
	my ($name, $o) = @$c;
	is(error_of(sub { binom_test($o, 10) }), 'binom_test: error: x is not a number', "binom_test: $name");
	is(error_of(sub { binom_test(6, $o) }), 'binom_test: error: n is not a number', "binom_test n: $name");
	is(error_of(sub { fisher_test([ [ 1, $o ], [ 3, 4 ] ]) }), 'fisher_test: array cell is not a number', "fisher_test: $name");
	like(error_of(sub { chisq_test([ 1, $o, 3 ]) }), qr/element \[1\] is not a number/, "chisq_test: $name");
	like(error_of(sub { chisq_test([ 1, 2 ], p => [ 1, $o ]) }), qr/p\[1\] is not a number/, "chisq_test p: $name");
	is(error_of(sub { epi_2x2(1, $o, 3, 4) }), 'epi_2x2: cell at index 1 is not a number', "epi_2x2: $name");
	is(error_of(sub { epi_2x2([ [ 1, 2 ], [ $o, 4 ] ]) }), 'epi_2x2: row 1 cell at index 0 is not a number', "epi_2x2 nested: $name");
	is(error_of(sub { cmh_test([ [ 1, 2, 3, $o ] ]) }), 'cmh_test: cell at index 3 is not a number', "cmh_test: $name");
}
for my $v (-3, 'nan', 'inf') {
	for my $o (num($v), Math::BigInt->new($v)) {
		my $name = ref($o) . " of $v";
		is(error_of(sub { binom_test($o, 10) }), 'binom_test: error: x must be a nonnegative integer', "binom_test: $name");
		like(error_of(sub { fisher_test([ [ $o, 1 ], [ 3, 4 ] ]) }), qr/must be nonnegative and finite|too large to be integer/, "fisher_test: $name");
		isnt(error_of(sub { chisq_test([ $o, 1, 3 ]) }), 'lived', "chisq_test: $name");
		isnt(error_of(sub { epi_2x2($o, 1, 3, 4) }), 'lived', "epi_2x2: $name");
	}
}
is(error_of(sub { binom_test(num(2.5), 10) }), 'binom_test: error: x must be a nonnegative integer', 'binom_test: an object worth 2.5');
is(error_of(sub { epi_2x2(undef, 1, 2, 3) }), 'epi_2x2: cell at index 0 is undef', 'epi_2x2: an undef cell');
like(error_of(sub { epi_2x2(num(1)) }), qr/need 4 cell counts/, 'epi_2x2: one object is one cell');
like(error_of(sub { epi_2x2({}) }), qr/expected a 2x2 table as an array ref/, 'epi_2x2: a plain hash reference is no table');

# The shape checks of the 2x2 reader, and the cell each message names.
for my $c ([ [ 1, 2 ], 3 ], [ 3, [ 1, 2 ] ], [ [ 1, 2 ], {} ], [ {}, [ 1, 2 ] ], [ num(1), num(2) ]) {
	like(error_of(sub { epi_2x2($c) }), qr/2-row form must be \[\[a,b\],\[c,d\]\]/, 'epi_2x2: two elements that are not two rows');
}
for my $c ([ [ 1, 2, 3 ], [ 4, 5 ] ], [ [ 1, 2 ], [ 3 ] ]) {
	like(error_of(sub { epi_2x2($c) }), qr/each row of a 2x2 table needs exactly 2 cells/, 'epi_2x2: a row without 2 cells');
}
like(error_of(sub { epi_2x2([ 1, 2, 3 ]) }), qr/expected 4 cells \(a,b,c,d\) or 2 rows of 2 cells/, 'epi_2x2: three cells');
for my $i (0 .. 3) {
	my @cell = (1, 2, 3, 4);
	$cell[$i] = str('abc');
	my ($row, $col) = (int($i / 2), $i % 2);
	is(error_of(sub { epi_2x2([ [ @cell[0, 1] ], [ @cell[2, 3] ] ]) }),
		"epi_2x2: row $row cell at index $col is not a number", "epi_2x2: the bad cell is row $row, index $col");
	is(error_of(sub { epi_2x2(\@cell) }), "epi_2x2: cell at index $i is not a number", "epi_2x2: the bad cell is $i of 4");
}

# An array-based object in first place is still read as the array it is.
is(binom_test(bless([ 6, 4 ], 'Arr'))->{'parameter'}, 10, 'binom_test: an array-based object is [successes, failures]');
is(epi_2x2(bless([ 30, 70, 20, 80 ], 'Arr'))->{'odds_ratio'}, epi_2x2(30, 70, 20, 80)->{'odds_ratio'}, 'epi_2x2: an array-based object is the table');

# 5. A conversion that drops the caller's last reference to the table.
{
	my $t;
	my $drop = sub { my ($v) = @_; return bless { code => sub { undef $t; my @junk = map { [ $_, $_ ] } 1 .. 50; $v } }, 'Num' };
	$t = [ $drop->(6), 4 ];
	is(binom_test($t)->{'parameter'}, 10, 'binom_test: a pair freed while it is read');
	$t = [ [ $drop->(10), 2 ], [ 3, 15 ] ];
	is(fisher_test($t)->{'p_value'}, fisher_test([ [ 10, 2 ], [ 3, 15 ] ])->{'p_value'}, 'fisher_test: a table freed while it is read');
	my $want = chisq_test([ [ 10, 20 ], [ 30, 25 ] ])->{'p_value'};
	$t = [ [ $drop->(10), 20 ], [ 30, 25 ] ];
	is(chisq_test($t)->{'p_value'}, $want, 'chisq_test: an AoA freed while it is read');
	$t = { a => { x => $drop->(10), y => 20 }, b => { x => 30, y => 25 } };
	is(chisq_test($t)->{'p_value'}, $want, 'chisq_test: a HoH freed while it is read');
	$t = [ $drop->(1), 2, 5 ];
	is(chisq_test([ 10, 20, 30 ], p => $t, rescale_p => 1)->{'p_value'},
		chisq_test([ 10, 20, 30 ], p => [ 1, 2, 5 ], rescale_p => 1)->{'p_value'}, 'chisq_test: p freed while it is read');
	$t = [ [ $drop->(30), 70 ], [ 20, 80 ] ];
	is(epi_2x2($t)->{'odds_ratio'}, epi_2x2(30, 70, 20, 80)->{'odds_ratio'}, 'epi_2x2: a table freed while it is read');
	$t = [ [ $drop->(10), 3, 5, 12 ], [ 20, 6, 8, 15 ] ];
	is(cmh_test($t)->{'p_value'}, cmh_test([ [ 10, 3, 5, 12 ], [ 20, 6, 8, 15 ] ])->{'p_value'}, 'cmh_test: strata freed while they are read');
}

unless ($INC{'Devel/Cover.pm'}) {
	my @n = map { num($_) } 10, 2, 3, 15;
	my $aoa = [ [ @n[0, 1] ], [ @n[2, 3] ] ];
	my $hash = { a => $n[0], b => $n[1], c => $n[2] };
	my $bad = str('abc');
	$_->() for my @warm = ( # fills the overload tables of both classes
		sub { fisher_test($aoa) }, sub { eval { binom_test($bad, 10) } });
	no_leaks_ok { binom_test($n[1], $n[0]) } 'no leaks: binom_test';
	no_leaks_ok { fisher_test($aoa) } 'no leaks: fisher_test';
	no_leaks_ok { chisq_test($aoa) } 'no leaks: chisq_test, AoA';
	no_leaks_ok { chisq_test($hash) } 'no leaks: chisq_test, hash';
	no_leaks_ok { epi_2x2(@n) } 'no leaks: epi_2x2';
	no_leaks_ok { cmh_test([ \@n, $aoa ]) } 'no leaks: cmh_test';
	no_leaks_ok { eval { binom_test($bad, 10) } } 'no leaks: binom_test, refused';
	no_leaks_ok { eval { epi_2x2(1, $bad, 2, 3) } } 'no leaks: epi_2x2, refused';
}
done_testing();
