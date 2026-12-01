#!/usr/bin/env perl

# validate() checks the whole string, and generate_many() checks its count

use strict;
use warnings;

use Test::Most;

use Data::Random::String::Matches;

# A trailing newline is part of the string
for my $pattern (qr/abc/, qr/^abc$/, qr/abc(?!d)/, 'abc') {
	my $gen = Data::Random::String::Matches->new($pattern);

	ok($gen->validate('abc'), "$pattern: whole string is accepted");
	ok(!$gen->validate("abc\n"), "$pattern: trailing newline is rejected");
}
ok(Data::Random::String::Matches->new(qr/abc\n/)->validate("abc\n"), 'newline asked for is accepted');
is(Data::Random::String::Matches->new(qr/abc\n/)->generate(), "abc\n", 'newline asked for is generated');
ok(Data::Random::String::Matches->new(qr/abc\Z/)->validate('abc'), '\Z still matches');

is_deeply([ Data::Random::String::Matches->new(qr/abc/)->validate('x') ], [ 0 ], 'failure is a single false value');

# The count must be a positive integer
my $gen = Data::Random::String::Matches->new(qr/\d{4}/);
my @warnings;
{
	local $SIG{__WARN__} = sub { push @warnings, @_ };
	for my $count (undef, 0, -1, 1.5, 'abc', '', "2\n") {
		throws_ok { $gen->generate_many($count) } qr/Count must be a positive integer/,
			'count of ' . (defined($count) ? "'$count'" : 'undef') . ' dies';
	}
}
is_deeply(\@warnings, [], 'no warnings from bad counts');
is(scalar(() = $gen->generate_many(3)), 3, 'integer count');
is(scalar(() = $gen->generate_many('3')), 3, 'integer in a string');

done_testing();
