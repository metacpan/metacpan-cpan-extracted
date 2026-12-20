#!perl
use 5.14.0;
use strict;
use warnings FATAL => 'all';
use utf8;
use open ':std', ':encoding(UTF-8)';
use Test::More 0.82;
use Map::Tube::Lagos;

eval 'use Test::Map::Tube tests => 3';
plan skip_all => 'Test::Map::Tube required for this test' if $@;

my $map = new_ok( 'Map::Tube::Lagos' );

ok_map_functions($map);

my @routes = <DATA>;
ok_map_routes($map, \@routes);

done_testing;
__DATA__
Route 1|Marina|Mile 2|Marina, National Theatre, Iganmu, Alaba, Mile 2
Route 2|iju|YABA|Iju, Agege, Ikeja, Oshodi, Mushin, Yaba,
