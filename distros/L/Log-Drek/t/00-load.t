#!perl
use 5.010;
use strict;
use warnings;
use Test::More;

plan tests => 1;

BEGIN {
	use_ok('Log::Drek') || print "Bail out!\n";
}

diag("Testing Log::Drek $Log::Drek::VERSION, Perl $], $^X");
