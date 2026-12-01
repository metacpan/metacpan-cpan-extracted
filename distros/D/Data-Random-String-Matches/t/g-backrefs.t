#!/usr/bin/env perl

# \g1, \g{1}, \g{-1} and \k'name', using generate_smart() so that the
# brute force fallback of generate() cannot hide parser errors

use strict;
use warnings;

use Test::Most;

use Data::Random::String::Matches;

# Every result must match, and every listed string must eventually appear
sub check {
	my ($pattern, @expected) = @_;

	my $gen = Data::Random::String::Matches->new($pattern);
	my (%seen, @invalid);
	for (1 .. 500) {
		my $s = $gen->generate_smart();
		$seen{$s}++;
		push @invalid, $s unless $s =~ /\A(?:$pattern)\z/ && $gen->validate($s);
	}

	is_deeply(\@invalid, [], "$pattern: all results match");
	is_deeply([ sort keys %seen ], [ sort @expected ], "$pattern: all choices are generated") if @expected;
}

# Absolute
check(qr/(a)\g1/, 'aa');
check(qr/(a)\g{1}/, 'aa');
SKIP: {
	# Older Perls reject this when compiling, so build the regex at run time
	skip 'Spaces within \\g{} need Perl 5.34', 2 unless $] >= 5.034;
	my $spaced = '(a)\\g{ 1 }';
	check(qr/$spaced/, 'aa');
}
check(qr/([ab])(c)\g1\g{2}/, 'acac', 'bcbc');
check(qr/(a)(b)(c)(d)(e)(f)(g)(h)(i)(j)\g10\g{10}/, 'abcdefghijjj');

# Relative: -1 is the group opened most recently
check(qr/(a)(b)\g{-1}/, 'abb');
check(qr/(a)(b)\g{-2}/, 'aba');
check(qr/(a)(b)\g-1/, 'abb');
check(qr/(a(b))\g{-1}/, 'abb');
check(qr/(a(b))\g{-2}/, 'abab');
check(qr/(a)\g{-1}(b)\g{-1}/, 'aabb');

# Groups which are not used still count
check(qr/(?:(x)|y)(z)\g{-1}/, 'xzz', 'yzz');
check(qr/(x)?(z)\g{-1}/, 'zz', 'xzz');
check(qr/(x)(?:(y))?\g{-2}/, 'xx', 'xyx');

# \k'name'
check(qr/(?<n>[ab])\k'n'/, 'aa', 'bb');

# Quantified
check(qr/(a)\g1{2}/, 'aaa');
check(qr/(a)\g{-1}+?b/, map { ('a' x $_) . 'b' } 2 .. 6);
check(qr/(?<n>a)\k'n'{2}/, 'aaa');

# Groups which were left out
check(qr/(a)?\g1/, 'aa');
check(qr/(a)?\g{-1}?/, '', 'a', 'aa');

# pattern_info reports every kind of backreference
for my $pattern (qr/(a)\g1/, qr/(a)\g{1}/, qr/(a)\g{-1}/, qr/(a)\g-1/, qr/(?<n>a)\k'n'/) {
	ok(Data::Random::String::Matches->new($pattern)->pattern_info()->{features}{has_backreferences},
		"$pattern: has_backreferences");
}

done_testing();
