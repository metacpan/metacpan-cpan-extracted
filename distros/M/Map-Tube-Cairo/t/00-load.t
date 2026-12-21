#!perl
use 5.14.0;
use strict;
use warnings FATAL => 'all';
use Test::More tests => 1;

BEGIN { use_ok('Map::Tube::Cairo') || print "Bail out!\n"; }

diag( "Testing Map::Tube::Cairo $Map::Tube::Cairo::VERSION, Perl $], $^X" );
