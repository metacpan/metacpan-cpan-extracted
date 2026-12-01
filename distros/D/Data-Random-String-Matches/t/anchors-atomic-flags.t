#!/usr/bin/env perl

# \A, \z, atomic groups and inline flags, using generate_smart() so that
# the brute force fallback of generate() cannot hide parser errors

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

# Anchors
check(qr/\Aab\z/, 'ab');
check(qr/\Aab/, 'ab');
check(qr/ab\z/, 'ab');
check(qr/\Aa\z|\Ab\z/, 'a', 'b');
check(qr/(?:\Aa|b)c\z/, 'ac', 'bc');

# Atomic groups
check(qr/(?>ab)c/, 'abc');
check(qr/(?>a|b){2}/, 'aa', 'ab', 'ba', 'bb');
check(qr/x(?>a+)b/, map { 'x' . ('a' x $_) . 'b' } 1 .. 5);
check(qr/(?>a|ab)c/, 'ac');
check(qr/(?>(a))\1/, 'aa');

# Inline flags
check(qr/(?i)ab/, 'ab');
check(qr/(?i)^ab$/, 'ab');
check(qr/\A(?i)ab\z/, 'ab');
check(qr/a(?i)b(?-i)c/, 'abc');
check(qr/(?i)(a)\1/, 'aa');
check(qr/(?i)[^a-y]/);
check('(?i)abc', 'abc');

# A lookbehind after a flag still adds its text, which is outside the match
my $s = Data::Random::String::Matches->new(qr/(?i)(?<=a)b/)->generate_smart();
is($s, 'ab', 'lookbehind after an inline flag');

# validate() honours the flag
ok(Data::Random::String::Matches->new(qr/(?i)ab/)->validate('AB'), 'validate is case insensitive');

# Patterns which nothing can match
for my $pattern (qr/a\Ab/, qr/a\zb/, qr/(?>a+)a/) {
	throws_ok { Data::Random::String::Matches->new($pattern)->generate_smart() }
		qr/Failed to generate/, "$pattern: croaks";
}

done_testing();
