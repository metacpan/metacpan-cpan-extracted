#!perl
use 5.14.0;
use strict;
use warnings FATAL => 'all';
use utf8;
use open ':std', ':encoding(UTF-8)';
use Test::More 0.82;
use Map::Tube::Medellin;

eval 'use Test::Map::Tube tests => 3';
plan skip_all => 'Test::Map::Tube required for this test' if $@;

my $map = new_ok( 'Map::Tube::Medellin' );

ok_map_functions($map);

my @routes = <DATA>;
ok_map_routes($map, \@routes);

done_testing;
__DATA__
Route 1|Niquía|Arví|Niquía, Bello, Madera, Acevedo, Andalucía, Popular, Santo Domingo, Arví
Route 2|juan xxiii|ALPUJARRA|Juan XXIII, San Javier, Santa Lucía, Floresta, Estadio, Suramericana, Cisneros, San Antonio, Alpujarra
