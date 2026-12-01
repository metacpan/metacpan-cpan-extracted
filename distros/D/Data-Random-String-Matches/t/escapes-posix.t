#!/usr/bin/env perl

# \S, \b, \B, \x and POSIX classes, using generate_smart() so that the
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
		push @invalid, $s unless $s =~ /^(?:$pattern)\z/ && $gen->validate($s);
	}

	is_deeply(\@invalid, [], "$pattern: all results match");
	is_deeply([ sort keys %seen ], [ sort @expected ], "$pattern: all choices are generated") if @expected;
}

# Non-whitespace
check(qr/\S{3}/);
check(qr/\S+@\S+/);
check(qr/[\S]{5}/);
check(qr/[^\S]/);

# Other negated escapes within a class
check(qr/[\D]{5}/);
check(qr/[\W]{5}/);
check(qr/[^\W\d]{5}/);

# Word boundaries
check(qr/\bfoo\b/, 'foo');
check(qr/a\Bb/, 'ab');
check(qr/x\b[-y]/, 'x-');
check(qr/x\B[-y]/, 'xy');
check(qr/[\b]/, "\x08");

# Hexadecimal characters
check(qr/\x41/, 'A');
check(qr/\x41{2}b/, 'AAb');
check(qr/\x{263A}+/, map { "\x{263A}" x $_ } 1 .. 5);
check(qr/\x4a\x{4B}/, 'JK');
check(qr/[\x41\x42]/, 'A', 'B');
check(qr/[\x41-\x43]/, 'A', 'B', 'C');
check(qr/[\x{41}-C]/, 'A', 'B', 'C');
check(qr/[^\x21-\x7d]/, '~');

# Ranges and literal dashes still work
check(qr/[a-c]/, 'a', 'b', 'c');
check(qr/[-a]/, '-', 'a');
check(qr/[a-]/, '-', 'a');
check(qr/[a\-c]/, '-', 'a', 'c');
check(qr/[\d\-z]/, '-', 'z', 0 .. 9);

# POSIX classes
for my $name (qw(alnum alpha ascii blank cntrl digit graph lower print punct space upper word xdigit)) {
	check(qr/[[:$name:]]{3}/);
	check(qr/[[:^$name:]]{3}/) unless $name eq 'ascii';
}
check(qr/[[:digit:]a]{4}/);
check(qr/[^[:alpha:][:punct:]]{4}/);

# Assertions which can never be satisfied
throws_ok { Data::Random::String::Matches->new(qr/a\bb/)->generate_smart() }
	qr/Failed to generate/, 'impossible word boundary';

done_testing();
