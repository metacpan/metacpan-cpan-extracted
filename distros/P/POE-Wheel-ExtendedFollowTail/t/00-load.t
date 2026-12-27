#!perl
use 5.006;
use strict;
use warnings;
use Test::More tests => 1;

BEGIN {
	use_ok('POE::Wheel::ExtendedFollowTail') || print "Bail out!\n";
}

diag("Testing POE::Wheel::ExtendedFollowTail $POE::Wheel::ExtendedFollowTail::VERSION, Perl $], $^X");
