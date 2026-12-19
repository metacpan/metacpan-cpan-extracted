#!perl
use 5.14.0;
use strict;
use warnings FATAL => 'all';
use utf8;
use open ':std', ':encoding(UTF-8)';
use Test::More tests => 19;
use Map::Tube::Algiers;

my $map = new_ok( 'Map::Tube::Algiers' );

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

is( $map->name( ), 'Algiers métro, RER, tram et téléphériques', 'Name of map does not match' );

eval { $map->get_node_by_name('XYZ'); };
like( $@, qr/\QMap::Tube::get_node_by_name(): ERROR: Invalid Station Name [XYZ]\E/, 'Node XYZ should not exist' );

{
  my $station_name = 'El Harrach Gare';
  my $ret = $map->get_node_by_name($station_name);
  isa_ok( $ret,      'Map::Tube::Node' );
  is( $ret->id( ),   'al_m115',     "Node id not correct for station '$station_name'" );
  is( $ret->name( ), $station_name, "Node name not correct for station '$station_name'" );
  is( $ret->link( ), 'al_algier102,al_algier107,al_algier108,al_algier109,al_m114,al_m116,al_m118,al_t107',
      "Links not correct for station '$station_name'"
    );
  is( join( ',', sort map { $_->name( ) } @{ $ret->line( ) } ),
      'Agha-Houari Boumédiène Airport,Agha-Zéralda,Agha/Thénia-Oued Aïssi,Algiers-Thénia,M1',
      "Lines not correct for station '$station_name'"
    );
}

{
  my $station_id = 'al_m115';
  my $ret = $map->get_node_by_id($station_id);
  isa_ok( $ret,      'Map::Tube::Node' );
  is( $ret->id( ),   $station_id,       "Node id not correct for id '$station_id'" );
  is( $ret->name( ), 'El Harrach Gare', "Node name not correct for id '$station_id'" );
}

{
  my $stationref = $map->get_stations( );
  isa_ok( $stationref, 'ARRAY' );
  my @stations = @{ $stationref };
  isa_ok( ref($stations[0]), 'Map::Tube::Node' );
  is( scalar(@stations), 111, 'Number of stations incorrect for map' );
  like( join( ',', sort { uc($a) cmp uc($b) } map { $_->name( ) } @stations ), qr(^1er Mai.*Zéralda$), 'Stations not correct for map' );
}

{
  my $station_name = 'Haï El Badr';
  my $stationref = $map->get_next_stations($station_name);
  isa_ok( $stationref, 'ARRAY' );
  my @stations = @{ $stationref };
  isa_ok( $stations[0],     'Map::Tube::Node' );
  is( scalar(@stations), 3, "Number of neighbouring stations incorrect for station '$station_name'" );
  is( join( ',', sort map { $_->name( ) } @stations ), 'Bachdjarah - Tennis,Cité Mer et Soleil,Les Ateliers', "Neighbouring stations not correct for station '$station_name'" );
}

