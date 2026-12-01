#!/usr/bin/env perl

# \Z, \k{name} and \g{name}, using generate_smart() so that the brute
# force fallback of generate() cannot hide parser errors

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

# \Z
check(qr/ab\Z/, 'ab');
check(qr/\Aab\Z/, 'ab');
check(qr/a\Z|b\Z/, 'a', 'b');
check(qr/a\Z\n/, "a\n");

# \k{name} and \g{name}
check(qr/(?<n>a)\k{n}/, 'aa');
check(qr/(?<n>a)\g{n}/, 'aa');
check(qr/(?<n>[ab])-\k{n}/, 'a-a', 'b-b');
check(qr/(?<n>[ab])-\g{n}/, 'a-a', 'b-b');
check(qr/(?<long_name1>x)\g{long_name1}y/, 'xxy');

# Quantified
check(qr/(?<n>a)\k{n}{2}/, 'aaa');
check(qr/(?<n>a)\g{n}+?b/, map { ('a' x $_) . 'b' } 2 .. 6);

# Groups which were left out
check(qr/(?<n>a)?\k{n}/, 'aa');
check(qr/(?<n>a)?\g{n}?/, '', 'a', 'aa');

# pattern_info reports every kind of backreference
for my $pattern (qr/(?<n>a)\k<n>/, qr/(?<n>a)\k{n}/, qr/(?<n>a)\g{n}/) {
	ok(Data::Random::String::Matches->new($pattern)->pattern_info()->{features}{has_backreferences},
		"$pattern: has_backreferences");
}

throws_ok { Data::Random::String::Matches->new(qr/a\Zb/)->generate_smart() }
	qr/Failed to generate/, 'nothing can follow \Z';

done_testing();
