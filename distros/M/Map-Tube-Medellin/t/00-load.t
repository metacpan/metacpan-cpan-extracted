#!perl
use 5.14.0;
use strict;
use warnings FATAL => 'all';
use Test::More tests => 1;

BEGIN { use_ok('Map::Tube::Medellin') || print "Bail out!\n"; }

diag( "Testing Map::Tube::Medellin $Map::Tube::Medellin::VERSION, Perl $], $^X" );
