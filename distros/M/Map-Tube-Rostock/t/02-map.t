#!perl
use 5.14.0;
use strict;
use warnings FATAL => 'all';
use utf8;
use open ':std', ':encoding(UTF-8)';
use Test::More 0.82;
use Map::Tube::Rostock;

eval 'use Test::Map::Tube tests => 3';
plan skip_all => 'Test::Map::Tube required for this test' if $@;

my $map = new_ok( 'Map::Tube::Rostock' );

ok_map_functions($map);

my @routes = <DATA>;
ok_map_routes($map, \@routes);

done_testing;
__DATA__
Route 1|Goetheplatz|Majakowskistraße|Goetheplatz, Erich-Schlesinger-Straße, Südstadt-Center, Majakowskistraße
Route 2|hinrichsdorfer straße|KURT-SCHUMACHER-RING|Hinrichsdorfer Straße, Kurt-Schumacher-Ring
