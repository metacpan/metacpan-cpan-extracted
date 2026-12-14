#!perl
use 5.14.0;
use strict;
use warnings FATAL => 'all';
use utf8;
use open ':std', ':encoding(UTF-8)';
use Test::More 0.82;
use Map::Tube::Magdeburg;

eval 'use Test::Map::Tube tests => 3';
plan skip_all => 'Test::Map::Tube required for this test' if $@;

my $map = new_ok( 'Map::Tube::Magdeburg' );

ok_map_functions($map);

my @routes = <DATA>;
ok_map_routes($map, \@routes);

done_testing;
__DATA__
Route 1|Goethestraße|Landgericht|Goethestraße, Magdeburg Hbf/Kölner Platz, Magdeburg Hbf, Hasselbachplatz, Landgericht
Route 2|askanischer platz|AM CRACAUER TOR|Askanischer Platz, Gartenstraße, Turmschanzenstraße/Friedensbrücke, Jerichower Platz, Arenen, Heumarkt, Am Cracauer Tor
