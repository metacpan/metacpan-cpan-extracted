#!perl
use 5.010;
use strict;
use warnings;
use Test::More;

plan tests => 1;

BEGIN {
    use_ok( 'Video::Kaleidoscope' ) || print "Bail out!\n";
}

diag( "Testing Video::Kaleidoscope $Video::Kaleidoscope::VERSION, Perl $], $^X" );
