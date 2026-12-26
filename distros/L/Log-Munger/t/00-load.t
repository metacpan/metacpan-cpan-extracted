#!perl
use 5.006;
use strict;
use warnings;
use Test::More;

# in a BEGIN so the plan comes out ahead of the use_ok below
BEGIN {
    plan tests => 2;
}

BEGIN {
    use_ok( 'Log::Munger' ) || print "Bail out!\n";
}

# log_munger --version prints the version of Log::Munger::App
require Log::Munger::App;
is( $Log::Munger::App::VERSION, $Log::Munger::VERSION, 'log_munger --version matches the distribution' );

diag( "Testing Log::Munger $Log::Munger::VERSION, Perl $], $^X" );
