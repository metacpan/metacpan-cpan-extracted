#!/usr/bin/env perl

# Lazy quantifiers and quantified backreferences, using generate_smart()
# so that the brute force fallback of generate() cannot hide parser errors

use strict;
use warnings;

use Test::Most;

use Data::Random::String::Matches;

no warnings 'regexp';	# a{2}? is valid, but Perl says that the ? is useless

# Every result must match, and every listed string must eventually appear
sub check {
	my ($pattern, @expected) = @_;

	my $gen = Data::Random::String::Matches->new($pattern);
	my %seen;
	$seen{$gen->generate_smart()}++ for (1 .. 500);

	is_deeply([ grep { !/^(?:$pattern)$/ } sort keys %seen ], [], "$pattern: all results match");
	is_deeply([ sort keys %seen ], [ sort @expected ], "$pattern: all lengths are generated") if @expected;
}

# Lazy quantifiers
check(qr/a+?b/, map { ('a' x $_) . 'b' } 1 .. 5);
check(qr/a*?b/, map { ('a' x $_) . 'b' } 0 .. 5);
check(qr/a??b/, 'b', 'ab');
check(qr/a{2}?b/, 'aab');
check(qr/a{1,3}?b/, 'ab', 'aab', 'aaab');
check(qr/a{2,}?b/, map { ('a' x $_) . 'b' } 2 .. 6);
check(qr/-+?x/, map { ('-' x $_) . 'x' } 1 .. 5);
check(qr/(ab)+?c/, map { ('ab' x $_) . 'c' } 1 .. 5);
check(qr/\d+?[a-z]*?.??\.{1,2}?\p{Lu}+?\s*?\w??\D+?\W*?/);

# Quantified backreferences
check(qr/(a)\1{2}/, 'aaa');
check(qr/(a)\1?b/, 'ab', 'aab');
check(qr/(a)\1+/, map { 'a' x $_ } 2 .. 6);
check(qr/(-)\1*x/, map { ('-' x $_) . 'x' } 1 .. 6);
check(qr/(?<n>a)\k<n>+/, map { 'a' x $_ } 2 .. 6);
check(qr/(?<n>ab)\k<n>{1,2}c/, 'ababc', 'abababc');

# Lazy and possessive quantified backreferences, followed by more pattern
check(qr/(a)\1+?b/, map { ('a' x $_) . 'b' } 2 .. 6);
check(qr/(a)\1{2}+b/, 'aaab');
check(qr/(?<n>a)\k<n>??b/, 'ab', 'aab');

# A backreference to a group which was left out cannot match
check(qr/(a)?\1/, 'aa');
check(qr/(a)*\1b/, map { ('a' x $_) . 'b' } 2 .. 6);
check(qr/(a){0,1}\1/, 'aa');
check(qr/(?<n>a)?\k<n>/, 'aa');
check(qr/((a))?\2/, 'aa');
check(qr/(?:(a))?\1/, 'aa');
check(qr/(?:(a)|b)\1/, 'aa');

# Unless the backreference is optional or left out too
check(qr/(a)?\1?/, '', 'a', 'aa');
check(qr/x(a)?(?:\1b)?/, 'x', 'xa', 'xaab');
check(qr/(a)?(?:\1)?c/, 'c', 'ac', 'aac');

# An empty group is not the same as one which was left out
check(qr/(a?)\1b/, 'b', 'aab');

# Groups after one which was left out keep their numbers
check(qr/(?:(x)(y))?(z)\3/, 'zz', 'xyzz');

# A backreference which can never be satisfied is still an error
for my $method ('generate', 'generate_smart') {
	dies_ok { Data::Random::String::Matches->new(qr/(a){0}\1/)->$method() } "$method dies when the group is never used";
}

done_testing();
