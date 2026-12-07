#!perl
use 5.010;
use strict;
use warnings;
use Test::More;

plan tests => 1;

BEGIN {
    use_ok( 'Video::Frames' ) || print "Bail out!\n";
}

diag( "Testing Video::Frames $Video::Frames::VERSION, Perl $], $^X" );
