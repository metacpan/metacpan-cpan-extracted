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

# Quantifiers in braces, and braces which are not quantifiers.  What is valid
# depends on the version of Perl, so build these at run time
local $SIG{__WARN__} = sub { warn @_ unless $_[0] =~ /^Unescaped left brace/ };

for my $re ('a{,3}', 'a{ 1 , 3 }', 'a{2 }', 'a{ ,2}+', 'ac{x}', 'a{}', 'a{,}', 'a{1', 'a{x}{2}', '(a){b}?', 'x|y{,z}') {
	SKIP: {
		my $pattern = eval { qr/$re/ };
		skip "this Perl does not accept $re", 3 unless $pattern;

		my $gen = Data::Random::String::Matches->new($pattern);
		my (%seen, %lengths);
		for (1 .. 300) {
			my $str = $gen->generate_smart();
			$seen{$str}++;
			$lengths{length($str)}++;
		}
		my @lengths = sort { $a <=> $b } keys %lengths;
		my $info = $gen->pattern_info();

		is_deeply([ grep { !/\A$pattern\z/ } sort keys %seen ], [], "$re: all results match");
		is($info->{min_length}, $lengths[0], "$re: minimum length is generated");
		is($info->{max_length}, $lengths[-1], "$re: maximum length is generated");
	}
}

# Every number of repetitions that Perl allows is generated
if($] >= 5.034) {
	for my $case ([ 'a{,3}', '', 'a', 'aa', 'aaa' ], [ 'a{ 1 , 3 }', 'a', 'aa', 'aaa' ]) {
		my ($re, @expected) = @{$case};
		check(qr/$re/, @expected);
	}
}

done_testing();
