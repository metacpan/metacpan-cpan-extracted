#!/usr/bin/env perl

# Strings generated from patterns with lookaheads and lookbehinds must
# match the regex in Perl and be accepted by validate()

use strict;
use warnings;

use Test::Most;

use Data::Random::String::Matches;

# Each result of both generation methods must match $strict, which is
# an independent description of what is expected
sub check {
	my ($pattern, $strict) = @_;

	my $gen = Data::Random::String::Matches->new($pattern);

	for my $method ('generate', 'generate_smart') {
		my @bad;
		for (1 .. 200) {
			my $s = $gen->$method();
			push @bad, $s unless ($s =~ $pattern) && ($s =~ $strict) && $gen->validate($s);
		}
		is_deeply(\@bad, [], "$pattern: $method");
	}
}

# Lookahead at the end and lookbehind at the start add the text they need
check(qr/\d{3}(?=[A-Z])/, qr/^\d{3}[A-Z]$/);
check(qr/(?<=a)b/, qr/^ab$/);
check(qr/(?<=\$)\d{2}/, qr/^\$\d{2}$/);
check(qr/(?<=<)[a-z]{3}(?=>)/, qr/^<[a-z]{3}>$/);
check(qr/\d(?=px|em)/, qr/^\d(?:px|em)$/);
check(qr/a(?=1)|b(?=2)/, qr/^(?:a1|b2)$/);
check(qr/(?<prefix>\p{Lu}{2})\d++\k<prefix>(?=[A-Z])/, qr/^(\p{Lu}{2})\d+\1[A-Z]$/);
check(qr/(a)(?=(b))/i, qr/^ab$/i);

# Lookarounds within the pattern restrict what is generated
check(qr/\d{3}(?=[A-Z])[A-Z]/, qr/^\d{3}[A-Z]$/);
check(qr/^(?=.*[a-z])(?=.*[A-Z])(?=.*\d)[A-Za-z\d]{8,}$/, qr/^[A-Za-z\d]{8,}$/);
check(qr/^(?!000)\d{3}$/, qr/^\d{3}$/);
check(qr/^(?!cat)(cat|dog)$/, qr/^dog$/);
check(qr/[ab](?<!a)c/, qr/^bc$/);
check(qr/(?!(.)\1)[ab]{2}(x)\2/, qr/^(?:ab|ba)xx$/);

# validate() requires the text which a lookaround at the edge asks for
my $gen = Data::Random::String::Matches->new(qr/\d{3}(?=[A-Z])/);
ok($gen->validate('123A'), 'text required by the lookahead is accepted');
ok(!$gen->validate('123'), 'missing lookahead text is rejected');
ok(!$gen->validate('123AB'), 'extra text is rejected');

# A pattern given as a string
my $str = Data::Random::String::Matches->new('(?:a)|(?:b)')->generate_smart();
like($str, qr/^[ab]$/, 'string pattern which starts and ends with a group');

# Patterns which nothing can match are reported
for my $method ('generate', 'generate_smart') {
	throws_ok { Data::Random::String::Matches->new(qr/a(?!b)b/)->$method() }
		qr/Failed to generate/, "$method croaks when there is no solution";
}

done_testing();
