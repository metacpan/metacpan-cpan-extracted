#!perl
use 5.014;
use strict;
use warnings;
use Test::More;

use_ok('Rocket::Touchdown') or BAIL_OUT('Rocket::Touchdown does not load');

like($Rocket::Touchdown::VERSION, qr/^\d+\.\d+$/, 'it has a plain version');

for my $class (map { "Rocket::Touchdown::$_" } qw(
    Fixed Vehicle Solver Flight Record Session View CLI CLI::Panel CLI::Raster CLI::Scene
)) {
    use_ok($class) or next;
    no strict 'refs';
    is(${"${class}::VERSION"}, $Rocket::Touchdown::VERSION, "$class carries the dist's version");
}

is(Rocket::Touchdown::engine_version(), 1, 'the engine says which it is');

my $c = Rocket::Touchdown::constants();
is($c->{nodes}, 60, 'the horizon is 60 nodes');
is($c->{frames}, 32, 'a second is 32 frames');
is($c->{steps}, 256, 'and 256 steps');
is($c->{dry}, 24_000, 'the vehicle is 24 t dry');

diag("Testing Rocket::Touchdown $Rocket::Touchdown::VERSION, Perl $], $^X");

done_testing;
