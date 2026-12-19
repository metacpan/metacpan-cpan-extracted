#!perl
use 5.14.0;
use strict;
use warnings FATAL => 'all';
use utf8;
use open ':std', ':encoding(UTF-8)';
use Test::More 0.82;
use Map::Tube::Algiers;

eval 'use Test::Map::Tube tests => 3';
plan skip_all => 'Test::Map::Tube required for this test' if $@;

my $map = new_ok( 'Map::Tube::Algiers' );

ok_map_functions($map);

my @routes = <DATA>;
ok_map_routes($map, \@routes);

done_testing;
__DATA__
Route 1|Oued Smar|Bellevue|Oued Smar, El Harrach Gare, Caroubier, La Glacière, Pont El Harrach, Bellevue
Route 2|hussein dey|Tripoli-Makaria|Hussein Dey, Caroubier, Tripoli-Makaria
