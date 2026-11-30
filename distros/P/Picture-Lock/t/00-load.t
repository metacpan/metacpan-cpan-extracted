#!perl
use 5.010;
use strict;
use warnings;
use Test::More;

plan tests => 1;

BEGIN {
    use_ok( 'Picture::Lock' ) || print "Bail out!\n";
}

diag( "Testing Picture::Lock $Picture::Lock::VERSION, Perl $], $^X" );
diag( "with Crypt::Symmetric::Primitives $Crypt::Symmetric::Primitives::VERSION" );
