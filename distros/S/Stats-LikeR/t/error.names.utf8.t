#!/usr/bin/env perl
# The name of a row, column or function in an error message.
#
# Up to 0.3508 these errors formatted the name with "%s", which takes bytes: a
# name past ASCII came out as its UTF-8 bytes one by one, and a name with a NUL
# stopped there.  t/cfilter.t has cfilter()'s own.  The wording is this module's,
# so there is no reference to take it from.
require 5.010;
use strict;
use warnings FATAL => 'all';
use Test::More;
use Stats::LikeR qw(:all);

my $d = { x => [ 1, 2, 3 ], y => [ 2, 1, 5 ] };
for my $n ("\x{394}G", "\x{e9}t\x{e9}", "a\0b", 'plain') {
	(my $show = $n) =~ s/([^ -~])/sprintf '\\x{%x}', ord $1/ge;
	for my $c (
		[ "col2col: column '$n' not found in data",       sub { col2col($d, 'cor', $n) } ],
		[ "col2col: column '$n' not found in data",       sub { col2col($d, 'cor', [ 'x', $n ]) } ],
		[ "unknown function '$n'",                        sub { col2col($d, $n) } ],
		[ "row_names column '$n' collides",               sub { hoh2hoa({ r => { $n => 1 } }, row_names => $n) } ],
		[ "hoa2hoh: duplicate row name '$n'",             sub { hoa2hoh({ id => [ $n, $n ], v => [ 1, 2 ] }, 'id') } ],
		[ "merge: left frame has no join column '$n'",    sub { merge([ { a => 1 } ], [ { $n => 1 } ], on => $n) } ],
		[ "merge: right frame has no join column '$n'",   sub { merge([ { $n => 1 } ], [ { a => 1 } ], on => $n) } ],
		[ "merge: duplicate join column '$n'",            sub { merge([ { $n => 1 } ], [ { $n => 1 } ], on => [ $n, $n ]) } ],
		[ "chisq_test: 'p' has no entry for '$n'",        sub { chisq_test({ $n => 5, b => 6 }, p => { b => 0.5, c => 0.5 }) } ],
	) {
		my ($msg, $f) = @$c;
		my $err = eval { $f->(); 1 } ? 'it lived' : $@;
		ok(index($err, $msg) >= 0, (split / '/, $msg)[0] . ": $show") or do { $err =~ s/([^ -~\n])/sprintf '\\x{%x}', ord $1/ge; diag((split /\n/, $err)[-1]) };
	}
}
# In these the bad value is only named when the hash gives a good one first, so
# more good ones are added until it does; chisq_test() sorts its rows, and the
# good keys sort before the others.
{
	my $fit = lm(formula => 'y ~ x', data => $d);
	for my $n ("\x{394}G", "a\0b") {
		(my $show = $n) =~ s/([^ -~])/sprintf '\\x{%x}', ord $1/ge;
		for my $c (
			[ "p_adjust: column '$n' of the HoA is not an ARRAY",    sub { p_adjust({ (map { ($_ => [0.1]) } @_), $n => 1 }) } ],
			[ "chisq_test: row '$n' is not a hash reference",        sub { chisq_test({ (map { ($_ => { a => 5, b => 6 }) } @_), $n => 1 }) } ],
			[ "predict: newdata HoH value for row '$n' is not a",    sub { predict($fit, { (map { ($_ => { x => 1 }) } @_), $n => 1 }) } ],
		) {
			my ($msg, $f) = @$c;
			my $found = 0;
			for my $try (1 .. 60) {
				my $err = eval { $f->(map { "0good$_" } 1 .. $try); 1 } ? '' : $@;
				$found = 1, last if index($err, $msg) >= 0;
			}
			ok($found, (split / '/, $msg)[0] . ": $show");
		}
	}
}
# a function named past ASCII is found
{
	no strict 'refs';
	my $n = "main::gr\x{f6}\x{df}e";
	*{ my $copy = $n } = sub { scalar @{ $_[0] } };
	is_deeply(col2col($d, $n), col2col($d, sub { scalar @{ $_[0] } }), 'col2col: a function named past ASCII');
}
done_testing();
