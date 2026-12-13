#!perl
use 5.14.0;
use strict;
use warnings FATAL => 'all';
use utf8;
use open ':std', ':encoding(UTF-8)';
use Test::More 0.82;
use Map::Tube::Dresden;

eval 'use Test::Map::Tube tests => 3';
plan skip_all => 'Test::Map::Tube required for this test' if $@;

my $map = new_ok( 'Map::Tube::Dresden' );

ok_map_functions($map);

my @routes = <DATA>;
ok_map_routes($map, \@routes);

done_testing;
__DATA__
Route 1|Karcherallee|Carolaplatz|Karcherallee, Lipsiusstraße, Comeniusplatz, Dt. Hygiene-Museum, Pirnaischer Platz, Altmarkt, Postplatz, Theaterplatz, Neustädter Markt, Carolaplatz
Route 2|altcotta|ALAUNPLATZ|Altcotta, Birkenhainer Straße, Pennricher Straße, Burgkstraße, Semmelweisstraße, Cottaer Straße, Koreanischer Platz, Bf Mitte, Bf Neustadt, Bischofsplatz, Bischofsweg, Alaunplatz
