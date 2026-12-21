#!perl
use 5.14.0;
use strict;
use warnings FATAL => 'all';
use utf8;
use open ':std', ':encoding(UTF-8)';
use Test::More tests => 19;
use Map::Tube::Lagos;

my $map = new_ok( 'Map::Tube::Lagos' );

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

is( $map->name( ), 'Lagos tube', 'Name of map does not match' );

eval { $map->get_node_by_name('XYZ'); };
like( $@, qr/\QMap::Tube::get_node_by_name(): ERROR: Invalid Station Name [XYZ]\E/, 'Node XYZ should not exist' );

{
  my $station_name = 'Alaba';
  my $ret = $map->get_node_by_name($station_name);
  isa_ok( $ret,      'Map::Tube::Node' );
  is( $ret->id( ),   'lg_blue04',   "Node id not correct for station '$station_name'" );
  is( $ret->name( ), $station_name, "Node name not correct for station '$station_name'" );
  is( $ret->link( ), 'lg_blue03,lg_blue05', "Links not correct for station '$station_name'" );
  is( join( ',', sort map { $_->name( ) } @{ $ret->line( ) } ), 'Blue', "Lines not correct for station '$station_name'" );
}

{
  my $station_id = 'lg_blue01';
  my $ret = $map->get_node_by_id($station_id);
  isa_ok( $ret,      'Map::Tube::Node' );
  is( $ret->id( ),   $station_id, "Node id not correct for id '$station_id'" );
  is( $ret->name( ), 'Marina',    "Node name not correct for id '$station_id'" );
}

{
  my $stationref = $map->get_stations( );
  isa_ok( $stationref, 'ARRAY' );
  my @stations = @{ $stationref };
  isa_ok( ref($stations[0]), 'Map::Tube::Node' );
  is( scalar(@stations), 13, 'Number of stations incorrect for map' );
  like( join( ',', sort { uc($a) cmp uc($b) } map { $_->name( ) } @stations ), qr(^Agbado/Depot.*Yaba$), 'Stations not correct for map' );
}

{
  my $station_name = 'Oshodi';
  my $stationref = $map->get_next_stations($station_name);
  isa_ok( $stationref, 'ARRAY' );
  my @stations = @{ $stationref };
  isa_ok( $stations[0],     'Map::Tube::Node' );
  is( scalar(@stations), 2, "Number of neighbouring stations incorrect for station '$station_name'" );
  is( join( ',', sort map { $_->name( ) } @stations ), 'Ikeja,Mushin', "Neighbouring stations not correct for station '$station_name'" );
}

