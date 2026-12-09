#!perl
use 5.010;
use strict;
use warnings;
use Test::More;

plan tests => 1;

BEGIN {
	use_ok('Crypt::JSON::Sign') || print "Bail out!\n";
}

diag("Testing Crypt::JSON::Sign $Crypt::JSON::Sign::VERSION, Perl $], $^X");
