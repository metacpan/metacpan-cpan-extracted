#!perl -w

use strict;
use warnings;

use Test::DescribeMe qw(author);

# all_cover_ok reruns the whole suite and fails for every test file that skips,
# so it cannot pass on a CI image that lacks the optional modules
BEGIN {
	if($ENV{'AUTOMATED_TESTING'}) {
		print "1..0 # SKIP coverage check is for local author runs\n";
		exit(0);
	}
}

use Test::Needs 'Test::Strict', 'Devel::Cover::DB';	# not Devel::Cover: loading it starts coverage

Test::Strict->import();
# Shipped code only: t/ files that skip at compile time, and the generated
# stubs in xt/, cannot pass a syntax check
all_perl_files_ok('lib', 'bin');
all_cover_ok(80);	# at least 80% coverage
