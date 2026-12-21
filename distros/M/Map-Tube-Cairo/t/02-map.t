#!perl
use 5.14.0;
use strict;
use warnings FATAL => 'all';
use utf8;
use open ':std', ':encoding(UTF-8)';
use Test::More 0.82;
use Map::Tube::Cairo;

eval 'use Test::Map::Tube tests => 3';
plan skip_all => 'Test::Map::Tube required for this test' if $@;

my $map = new_ok( 'Map::Tube::Cairo' );

ok_map_functions($map);

my @routes = <DATA>;
ok_map_routes($map, \@routes);

done_testing;
__DATA__
Route 1|Maspero|Faisal|Maspero, Safaa Hegazy, Kit Kat, Tawfikia, Wadi El-Nile, Gamat El-Dowal, Boulak El-Dakrour, Cairo University, Faisal
Route 2|el-geish|MASARRA|El-Geish, Bab El-Shaariya, Attaba, Al-Shohadaa, Masarra
