#!/usr/bin/env perl

# pattern_info(), suggest_simpler_pattern() and the reproducibility of
# unique batches

use strict;
use warnings;

use Test::Most;

use Data::Random::String::Matches;

sub gen { return Data::Random::String::Matches->new(@_) }

# The same seed gives the same unique batch, in the same order
my $g = gen(qr/\d{4}/);
my %batches;
for (1 .. 20) {
	$g->set_seed(1);
	$batches{ join(',', $g->generate_many(5, 1)) }++;
}
is(scalar(keys %batches), 1, 'seeded unique batches are reproducible');

# Features are only reported when they are present
sub features {
	my $f = gen($_[0])->pattern_info()->{features};
	return join(' ', grep { $f->{$_} } sort keys %{$f});
}

for my $case (
	[ qr/(?<=a)b/, 'has_lookbehind' ],
	[ qr/(?<!a)b/, 'has_lookbehind' ],
	[ qr/a\++/, '' ],
	[ qr/a\?+/, '' ],
	[ qr/[?+]+/, '' ],
	[ qr/\x{12}+/, '' ],
	[ qr/\p{L}+/, 'has_unicode' ],
	[ qr/a[|]b/, '' ],
	[ qr/a\|b/, '' ],
	[ qr/[(?=)]/, '' ],
	[ qr/\(?<x>/, '' ],
	[ qr/a\\1/, '' ],
	[ qr/a++/, 'has_possessive' ],
	[ qr/a{2,3}+/, 'has_possessive' ],
	[ qr/\++a*+/, 'has_possessive' ],
	[ qr/\p{L}++/, 'has_possessive has_unicode' ],
	[ qr/[\p{L}\d]/, 'has_unicode' ],
	[ qr/a|b/, 'has_alternation' ],
	[ qr/(?<n>a)/, 'has_named_groups' ],
	[ qr/(a)\1/, 'has_backreferences' ],
	[ qr/(a)\g{-1}/, 'has_backreferences' ],
	[ qr/(?=a)(?<!b)c/, 'has_lookahead has_lookbehind' ],
) {
	is(features($case->[0]), $case->[1], "$case->[0]: features");
}

# Lengths: the pattern, then the shortest and longest strings generated
for my $case (
	[ qr/(?:ab)?/, 0, 2 ],
	[ qr/\d{3}(?=[A-Z])/, 4, 4 ],
	[ qr/(?<=PRE)\d{3}/, 6, 6 ],
	[ qr/^(?!000)\d{3}$/, 3, 3 ],
	[ qr/\d{3,7}/, 3, 7 ],
	[ qr/a+b*c?/, 1, 11 ],
	[ qr/a{2,}/, 2, 6 ],
	[ qr/(cat|horse)s?/, 3, 6 ],
	[ qr/a|bbb|/, 0, 3 ],
	[ qr/(ab){2,3}/, 4, 6 ],
	[ qr/(\w{3})-\1/, 7, 7 ],
	[ qr/(?<n>ab)\k<n>{2}\g{n}/, 8, 8 ],
	[ qr/(a)(bb)\g{-1}\g1/, 6, 6 ],
	[ qr/[a|(]{2}\|\(\x41\x{263A}\p{L}.\t/, 9, 9 ],
	[ qr/\b\Afoo\B?+\z/, 3, 3 ],
	[ qr/(?i)(?>ab)(?#note)c\{x}/, 6, 6 ],
	[ 'abc', 3, 3 ],
	# {,n} only became a quantifier in Perl 5.34, so build it at run time
	($] >= 5.034 ? [ do { my $re = 'a{,3}'; qr/$re/ }, 0, 3 ] : ()),
) {
	my ($pattern, $min, $max) = @{$case};
	my $info = gen($pattern)->pattern_info();

	is("$info->{min_length}-$info->{max_length}", "$min-$max", "$pattern: lengths");
}

# A replacement pattern must give the same strings
for my $case ([ qr/\d{3}(?=[A-Z])/, qr/\A\d{3}[A-Z]\z/ ], [ qr/(?<=\$)\d{2}/i, qr/\A\$\d{2}\z/ ], [ 'a(?=b)', qr/\Aab\z/ ]) {
	my ($pattern, $strings) = @{$case};
	my $suggestion = gen($pattern)->suggest_simpler_pattern();

	unlike($suggestion->{pattern}, qr/\(\?<?[=!]/, "$pattern: replacement has no lookaround");
	like(gen(qr/$suggestion->{pattern}/)->generate_smart(), $strings, "$pattern: replacement gives the same strings");
}

# When there is no equivalent, none is offered
for my $pattern (qr/^(?!000)\d{3}$/, qr/(?=.*\d)\w{8}/, qr/a(?=b)b/, qr/(?!x)a(?=b)/) {
	my $suggestion = gen($pattern)->suggest_simpler_pattern();

	is($suggestion->{pattern}, undef, "$pattern: no replacement");
	like($suggestion->{reason}, qr/lookahead/i, "$pattern: lookaround is explained");
}

# Backreferences are noticed however the group and reference are written
for my $pattern (qr/(\w{3})-\1/, qr/(?<n>\d)\k<n>/, qr/([ab])\g{-1}/) {
	like((gen($pattern)->suggest_simpler_pattern() || {})->{reason}, qr/backreference/i, "$pattern: suggestion");
}

done_testing();
