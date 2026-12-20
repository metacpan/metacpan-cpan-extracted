#!perl
use 5.14.0;
use strict;
use warnings FATAL => 'all';
use Test::More tests => 1;

BEGIN { use_ok('Map::Tube::Lagos') || print "Bail out!\n"; }

diag( "Testing Map::Tube::Lagos $Map::Tube::Lagos::VERSION, Perl $], $^X" );
