#!/usr/bin/env perl

# The x and xx modifiers and the inline (?x) flag.  Patterns are built from
# strings at run time, since older Perls differ in what they accept, and
# generate_smart() is used so that generate() cannot hide parser errors

use strict;
use warnings;

use Test::Most;

use Data::Random::String::Matches;

# Perl warns about some of these, on some versions
local $SIG{__WARN__} = sub { warn @_ unless $_[0] =~ /^(?:Unescaped left brace|Non-hex character|Illegal hexadecimal|Having more than one)/ };

sub build {
	my $source = shift;

	return eval $source;	## no critic (ProhibitStringyEval)
}

# Every string generated must match, as Perl sees the pattern
sub check {
	my ($source, @expected) = @_;

	SKIP: {
		my $pattern = build($source);
		skip "this Perl does not accept $source", 2 unless $pattern;

		my $gen = Data::Random::String::Matches->new($pattern);
		my (%seen, %lengths);
		for (1 .. 300) {
			my $str = $gen->generate_smart();
			$seen{$str}++;
			$lengths{length($str)}++;
		}
		(my $name = $source) =~ s/\n/\\n/g;

		is_deeply([ grep { !/\A$pattern\z/ } sort keys %seen ], [], "$name: all results match");
		if(@expected) {
			is_deeply([ sort keys %seen ], [ sort @expected ], "$name: all choices are generated");
		} else {
			my @lengths = sort { $a <=> $b } keys %lengths;
			my $info = $gen->pattern_info();
			ok($info->{min_length} <= $lengths[0] && $info->{max_length} >= $lengths[-1], "$name: lengths");
		}
	}
}

# Whitespace and comments generate nothing
check('qr/ a \d b /x');
check('qr/ a b /x', 'ab');
check("qr/a\\d # a comment with (?= \\b | [ in it\n z /x");
check('qr/a # at the end/x', 'a');
check('qr/a (?# comment ) b/x', 'ab');
check("qr/\n\t(a | b)\n\tc\n/x", 'ac', 'bc');

# Escaped and classed whitespace and hashes are literal
check('qr/a\ b \# [ #]/x', 'a b# ', 'a b##');

# Quantifiers may be apart from what they repeat
check('qr/a {2} b/x', 'aab');
check('qr/a + b/x');
check('qr/a + ? b/x');
check('qr/(?: a b ) {2} +/x', 'abab');

# Removing space must not join things together
check('qr/(a) \1 0/x', 'aa0');
check('qr/(a) \g1 0/x', 'aa0');
check('qr/\x4 1/x', "\x{4}1");
check('qr/a{1 0}/x', 'a{10}');
check('qr/a { x } /x', 'a{x}');
check('qr/a \x{41} \p{N} {2}/x');
check('qr/a { 2 }/x');	# Literal before Perl 5.34

# xx also ignores spaces and tabs within classes
check('qr/[ a b ]/xx', $] >= 5.026 ? ('a', 'b') : (' ', 'a', 'b'));
check('qr/[ a - c ]{2} z/xx');
check('qr/[ ^ a ]/xx');

# Inline flags apply to the rest of the group which holds them
check('qr/a(?x) b c/', 'abc');
check('qr/(?x: a b ) c/', 'ab c');
check('qr/(?:(?x) a ) b/', 'a b');
check('qr/ a (?-x: b ) c /x', 'a b c');
check('qr/ (?i) a b /x', 'ab');
check('qr/ ^ a b $ /x', 'ab');
check('qr/ a (?= b ) b /x', 'ab');
check('qr/ (?<n> \d ) - \k<n> /x');
check('"(?x) a \\\\d # comment"');

# Comments must not affect the analysis
{
	my $gen = Data::Random::String::Matches->new(build("qr/ a b # (x)|\\\\1 \\\\p{L} ++ (?= \n/x"));
	my $info = $gen->pattern_info();

	is_deeply([ grep { $info->{features}{$_} } sort keys %{$info->{features}} ], [], 'no features from a comment');
	is("$info->{min_length}-$info->{max_length}", '2-2', 'no length from a comment');
	is($info->{complexity}, 'simple', 'no complexity from a comment');
	like($info->{pattern}, qr/#/, 'the pattern is reported as given');
	is($gen->generate(), 'ab', 'generate()');
	ok($gen->validate('ab'), 'validate()');
}

done_testing();
