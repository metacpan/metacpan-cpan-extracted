#!perl
use 5.14.0;
use strict;
use warnings FATAL => 'all';
use utf8;
use open ':std', ':encoding(UTF-8)';
use Test::More tests => 19;
use Map::Tube::Dresden;

my $map = new_ok( 'Map::Tube::Dresden' );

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

is( $map->name( ), 'Dresden area S-Bahn and Tram', 'Name of map does not match' );

eval { $map->get_node_by_name('XYZ'); };
like( $@, qr/\QMap::Tube::get_node_by_name(): ERROR: Invalid Station Name [XYZ]\E/, 'Node XYZ should not exist' );

{
  my $station_name = 'Bf Mitte';
  my $ret = $map->get_node_by_name($station_name);
  isa_ok( $ret,      'Map::Tube::Node' );
  is( $ret->id( ),   'dd_s114',     "Node id not correct for station '$station_name'" );
  is( $ret->name( ), $station_name, "Node name not correct for station '$station_name'" );
  is( $ret->link( ), 'dd_1007,dd_103,dd_105,dd_216,dd_610,dd_s113,dd_s115', "Links not correct for station '$station_name'" );
  is( join( ',', sort map { $_->name( ) } @{ $ret->line( ) } ),  '1,10,2,6,S1,S2,S8', "Lines not correct for station '$station_name'" );
}

{
  my $station_id = 'dd_s114';
  my $ret = $map->get_node_by_id($station_id);
  isa_ok( $ret,      'Map::Tube::Node' );
  is( $ret->id( ),   $station_id, "Node id not correct for id '$station_id'" );
  is( $ret->name( ), 'Bf Mitte',  "Node name not correct for id '$station_id'" );
}

{
  my $stationref = $map->get_stations( );
  isa_ok( $stationref, 'ARRAY' );
  my @stations = @{ $stationref };
  isa_ok( ref($stations[0]), 'Map::Tube::Node' );
  is( scalar(@stations), 330, 'Number of stations incorrect for map' );
  like( join( ',', sort map { $_->name( ) } @stations ),  qr(^Abzweig nach Reick.*Zwinglistra.e$), 'Stations not correct for map' );
}

{
  my $station_name = 'Bf Mitte';
  my $stationref = $map->get_next_stations($station_name);
  isa_ok( $stationref, 'ARRAY' );
  my @stations = @{ $stationref };
  isa_ok( $stations[0],     'Map::Tube::Node' );
  is( scalar(@stations), 7, "Number of neighbouring stations incorrect for station '$station_name'" );
  like( join( ',', sort map { $_->name( ) } @stations ), qr(^Bf Mitte A.*Wei.eritzstra.e$), "Neighbouring stations not correct for station '$station_name'" );
}

