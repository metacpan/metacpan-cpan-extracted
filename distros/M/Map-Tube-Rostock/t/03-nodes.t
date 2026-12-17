#!perl
use 5.14.0;
use strict;
use warnings FATAL => 'all';
use utf8;
use open ':std', ':encoding(UTF-8)';
use Test::More tests => 19;
use Map::Tube::Rostock;

my $map = new_ok( 'Map::Tube::Rostock' );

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

is( $map->name( ), 'Rostock area S-Bahn and Tram', 'Name of map does not match' );

eval { $map->get_node_by_name('XYZ'); };
like( $@, qr/\QMap::Tube::get_node_by_name(): ERROR: Invalid Station Name [XYZ]\E/, 'Node XYZ should not exist' );

{
  my $station_name = 'Goetheplatz';
  my $ret = $map->get_node_by_name($station_name);
  isa_ok( $ret,      'Map::Tube::Node' );
  is( $ret->id( ),   'hro_210',     "Node id not correct for station '$station_name'" );
  is( $ret->name( ), $station_name, "Node name not correct for station '$station_name'" );
  is( $ret->link( ), 'hro_209,hro_211,hro_405', "Links not correct for station '$station_name'" );
  is( join( ',', sort map { $_->name( ) } @{ $ret->line( ) } ),  '2,3,4', "Lines not correct for station '$station_name'" );
}

{
  my $station_id = 'hro_210';
  my $ret = $map->get_node_by_id($station_id);
  isa_ok( $ret,      'Map::Tube::Node' );
  is( $ret->id( ),   $station_id,   "Node id not correct for id '$station_id'" );
  is( $ret->name( ), 'Goetheplatz', "Node name not correct for id '$station_id'" );
}

{
  my $stationref = $map->get_stations( );
  isa_ok( $stationref, 'ARRAY' );
  my @stations = @{ $stationref };
  isa_ok( ref($stations[0]), 'Map::Tube::Node' );
  is( scalar(@stations), 84, 'Number of stations incorrect for map' );
  like( join( ',', sort { uc($a) cmp uc($b) } map { $_->name( ) } @stations ),
        qr(^Bertolt-Brecht-Stra.*Zoo$),
        'Stations not correct for map'
      );
}

{
  my $station_name = 'Goetheplatz';
  my $stationref = $map->get_next_stations($station_name);
  isa_ok( $stationref, 'ARRAY' );
  my @stations = @{ $stationref };
  isa_ok( $stations[0],     'Map::Tube::Node' );
  is( scalar(@stations), 3, "Number of neighbouring stations incorrect for station '$station_name'" );
  is( join( ',', sort map { $_->name( ) } @stations ), 'Erich-Schlesinger-Straße,Schröderplatz,Stadthalle', "Neighbouring stations not correct for station '$station_name'" );
}

