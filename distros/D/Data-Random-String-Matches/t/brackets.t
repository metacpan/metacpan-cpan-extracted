#!/usr/bin/env perl

# Finding where character classes and groups end, using generate_smart()
# so that the brute force fallback of generate() cannot hide parser errors

use strict;
use warnings;

use Test::Most;

use Data::Random::String::Matches;

# Every result must match, and every listed string must eventually appear
sub check {
	my ($pattern, @expected) = @_;

	my $gen = Data::Random::String::Matches->new($pattern);
	my %seen;
	$seen{$gen->generate_smart()}++ for (1 .. 500);

	is_deeply([ grep { !/^(?:$pattern)\z/ } sort keys %seen ], [], "$pattern: all results match");
	is_deeply([ sort keys %seen ], [ sort @expected ], "$pattern: all choices are generated") if @expected;
}

# An escaped backslash does not escape the bracket which follows it
check(qr/[a\\]x/, 'ax', '\\x');
check(qr/[\\]/, '\\');
check(qr/[^\\]]/);	# A class, then a literal ]
check(qr/(a\\)b/, 'a\\b');
check(qr/(\\)\1/, '\\\\');

# Parentheses within a class do not open or close groups
check(qr/([)]|a)b/, ')b', 'ab');
check(qr/([(]|a)b/, '(b', 'ab');
check(qr/([)(])\1/, '))', '((');
check(qr/(?:x[)]){2}/, 'x)x)');
check(qr/((a)[)])\2/, 'a)a');

# A ] at the start of a class is literal
check(qr/[]a]x/, ']x', 'ax');
check(qr/[^]a]/);
check(qr/([]()]|b)c/, ']c', '(c', ')c', 'bc');

# Other brackets within classes
check(qr/[[]a/, '[a');
check(qr/[\]]{2}/, ']]');
check(qr/([[:digit:])])x/, map { "${_}x" } 0 .. 9, ')');
check(qr/\[(a)\]\1/, '[a]a');
check(qr/\((a|[|)])\)/, '(a)', '(|)', '())');

done_testing();
