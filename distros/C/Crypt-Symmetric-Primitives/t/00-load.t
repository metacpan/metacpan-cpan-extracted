#!perl
use 5.010;
use strict;
use warnings;
use Test::More;

plan tests => 1;

BEGIN {
    use_ok( 'Crypt::Symmetric::Primitives' ) || print "Bail out!\n";
}

diag( "Testing Crypt::Symmetric::Primitives $Crypt::Symmetric::Primitives::VERSION, Perl $], $^X" );
diag( "random source: " . Crypt::Symmetric::Primitives::_random_source() );
