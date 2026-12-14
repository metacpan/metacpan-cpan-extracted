#!perl
use 5.14.0;
use strict;
use warnings FATAL => 'all';
use utf8;
use open ':std', ':encoding(UTF-8)';
use Test::More tests => 19;
use Map::Tube::Magdeburg;

my $map = new_ok( 'Map::Tube::Magdeburg' );

# {
#   Optional additional debug output, helps to identify mistakes in per-line station indexes
#   (watch out for stations not showing up in the data -- they may have been unceremoniously dropped!)
#   my $stationref = $map->get_stations( );
#   my @stations = @{ $stationref };
#   print STDERR "\n*******\n";
#   print STDERR join("\n", sort map { $_->id( ) } @stations ), "\n";
#   print STDERR "*** ", scalar(@stations), "\n";
#   print STDERR "*******\n";
# }

is( $map->name( ), 'Magdeburg area S-Bahn and Tram', 'Name of map does not match' );

eval { $map->get_node_by_name('XYZ'); };
like( $@, qr/\QMap::Tube::get_node_by_name(): ERROR: Invalid Station Name [XYZ]\E/, 'Node XYZ should not exist' );

{
  my $station_name = 'Alter Markt';
  my $ret = $map->get_node_by_name($station_name);
  isa_ok( $ret,      'Map::Tube::Node' );
  is( $ret->id( ),   'md_116',      "Node id not correct for station '$station_name'" );
  is( $ret->name( ), $station_name, "Node name not correct for station '$station_name'" );
  is( $ret->link( ), 'md_115,md_117,md_212,md_414', "Links not correct for station '$station_name'" );
  is( join( ',', sort map { $_->name( ) } @{ $ret->line( ) } ),  '1,10,2,5,8,9,alleemarkt', "Lines not correct for station '$station_name'" );
}

{
  my $station_id = 'md_116';
  my $ret = $map->get_node_by_id($station_id);
  isa_ok( $ret,      'Map::Tube::Node' );
  is( $ret->id( ),   $station_id,   "Node id not correct for id '$station_id'" );
  is( $ret->name( ), 'Alter Markt', "Node name not correct for id '$station_id'" );
}

{
  my $stationref = $map->get_stations( );
  isa_ok( $stationref, 'ARRAY' );
  my @stations = @{ $stationref };
  isa_ok( ref($stations[0]), 'Map::Tube::Node' );
  is( scalar(@stations), 157, 'Number of stations incorrect for map' );
  like( join( ',', sort { uc($a) cmp uc($b) } map { $_->name( ) } @stations ),
        qr(^Agnetenstra.*Zoo$),
        'Stations not correct for map'
      );
}

{
  my $station_name = 'Alter Markt';
  my $stationref = $map->get_next_stations($station_name);
  isa_ok( $stationref, 'ARRAY' );
  my @stations = @{ $stationref };
  isa_ok( $stations[0],     'Map::Tube::Node' );
  is( scalar(@stations), 4, "Number of neighbouring stations incorrect for station '$station_name'" );
  is( join( ',', sort map { $_->name( ) } @stations ), 'Allee-Center,Am Katharinenturm,City Carré,Leiterstraße', "Neighbouring stations not correct for station '$station_name'" );
}

