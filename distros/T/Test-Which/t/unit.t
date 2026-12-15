#!/usr/bin/env perl

# Black-box tests of which_ok, as its POD describes it

use strict;
use warnings;

use Test::Most;

use Test::Which qw(which_ok);

# $^X is the running Perl, so it is a program that certainly exists
subtest '"=" means an exact version' => sub {
	my $version = sprintf('%vd', $^V);
	my $extractor = sub { return $version };

	ok(which_ok($^X, { version => "=$version", extractor => $extractor }), 'hashref constraint');
};

# A timeout in one constraint must not change later checks
subtest 'timeout is not carried over' => sub {
	my $before = $Test::Which::TIMEOUT;

	ok(which_ok($^X, { version => '>=5', timeout => $before + 5 }), 'check with its own timeout');
	is($Test::Which::TIMEOUT, $before, 'global timeout unchanged');
};

subtest 'verbose output reports the extracted version' => sub {
	local $ENV{TEST_WHICH_VERBOSE} = 1;
	my @diag;

	{
		no warnings 'redefine';
		local *Test::Builder::diag = sub { push @diag, $_[1]; return 0 };
		which_ok($^X, { version => '>=1', extractor => sub { return '9.8.7' } });
	}

	is_deeply(\@diag, ["$^X: version 9.8.7"]);
};

subtest 'timeout must be a whole number of seconds' => sub {
	for my $bad ('soon', -1, 1.5, "3\n") {
		my @skips;
		my $result;
		{
			no warnings 'redefine';
			local *Test::Builder::skip = sub { push @skips, $_[1]; return 1 };
			$result = which_ok($^X, { version => '>=5', timeout => $bad });
		}
		is($result, 0, 'rejected');
		is_deeply(\@skips, ["Version issue for $^X: invalid timeout '$bad' (expected a whole number of seconds)"], 'reason');
	}

	ok(which_ok($^X, { version => '>=5', timeout => 0 }), '0 means no limit');
	ok(which_ok($^X, { version => '>=5', timeout => undef }), 'undef means the default');
};

done_testing();
