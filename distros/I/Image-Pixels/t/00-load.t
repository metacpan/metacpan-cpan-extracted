#!perl
use 5.010;
use strict;
use warnings;
use Test::More;

plan tests => 1;

BEGIN {
    use_ok( 'Image::Pixels' ) || print "Bail out!\n";
}

diag( "Testing Image::Pixels $Image::Pixels::VERSION, Perl $], $^X" );
