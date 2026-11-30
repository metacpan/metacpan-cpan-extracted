#!/usr/bin/env perl

# Group numbering and alternation, using generate_smart() so that the
# brute force fallback of generate() cannot hide parser errors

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

	is_deeply([ grep { !/^(?:$pattern)$/ } sort keys %seen ], [], "$pattern: all results match");
	is_deeply([ sort keys %seen ], [ sort @expected ], "$pattern: all choices are generated") if @expected;
}

# Groups are numbered by their opening parenthesis
check(qr/(a(b)c)\2/, 'abcb');
check(qr/(a(b)c)\1/, 'abcabc');
check(qr/((x)(y))\3\2\1/, 'xyyxxy');
check(qr/(?<outer>a(?<inner>b))\k<inner>\2/, 'abbb');
check(qr/(?:(a)(?:(b)))\2/, 'abb');

# Groups in branches which are not chosen still take a number
check(qr/(?:(a)|b)(c)\2/, 'acc', 'bcc');
check(qr/(x|(y))(z)\3/, 'xzz', 'yzz');

# Parentheses which do not capture
check(qr/[(](a)\1/, '(aa');
check(qr/\((a)\1/, '(aa');

# Alternation outside any group
check(qr/a|b/, 'a', 'b');
check(qr/cat|dog|bird/, 'cat', 'dog', 'bird');
check(qr/^cat$|^dog$/, 'cat', 'dog');
check('^cat|dog$', 'cat', 'dog');
check(qr/(a)\1|(b)\2/, 'aa', 'bb');
check(qr/ab|/, 'ab', '');

# A | which is escaped or in a class is not alternation
check(qr/a\|b/, 'a|b');
check(qr/[|]x/, '|x');
check(qr/(\||c)/, '|', 'c');
check(qr/([|]|c)/, '|', 'c');

# An escaped $ is not an anchor
check(qr/\$5|6\$/, '$5', '6$');

done_testing();
