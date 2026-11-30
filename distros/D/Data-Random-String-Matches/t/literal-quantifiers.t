#!/usr/bin/env perl

# Quantifiers after punctuation and escaped literals, using generate_smart()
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

	is_deeply([ grep { !/^(?:$pattern)$/ } sort keys %seen ], [], "$pattern: all results match");
	is_deeply([ sort keys %seen ], [ sort @expected ], "$pattern: all lengths are generated") if @expected;
}

# Punctuation
check(qr/a-?b/, 'ab', 'a-b');
check(qr/:{2}/, '::');
check(qr/x={1,3}/, 'x=', 'x==', 'x===');
check(qr/a,*b/, map { 'a' . (',' x $_) . 'b' } 0 .. 5);
check(qr/!+/, map { '!' x $_ } 1 .. 5);
check(qr/#{2,}/, map { '#' x $_ } 2 .. 6);

# Escaped literals
check(qr/\.{3}x/, '...x');
check(qr/\+?1/, '1', '+1');
check(qr/\(?\d{3}\)?[- ]?\d{4}/);
check(qr/a\\{2}b/, 'a\\\\b');
check(qr/\${2}/, '$$');
check(qr/\t{2}\n?\r{1}/, "\t\t\r", "\t\t\n\r");

# Possessive
check(qr/-?+a/, 'a', '-a');
check(qr/\.++/, map { '.' x $_ } 1 .. 5);
check(qr/:{2}+x/, '::x');

# Within groups and alternations
check(qr/(-{2})x\1/, '--x--');
check(qr/\.{2}|:{3}/, '..', ':::');

done_testing();
