#!perl
use 5.14.0;
use strict;
use warnings FATAL => 'all';
use utf8;
use open ':std', ':encoding(UTF-8)';
use Test::More tests => 23;
use Map::Tube::Medellin;

my $map = new_ok( 'Map::Tube::Medellin' );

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

is( $map->name( ), 'Medellín Metro, Cable y Tranvía', 'Name of map does not match' );

eval { $map->get_node_by_name('XYZ'); };
like( $@, qr/\QMap::Tube::get_node_by_name(): ERROR: Invalid Station Name [XYZ]\E/, 'Node XYZ should not exist' );

{
  my $ret = $map->get_node_by_name('Acevedo');
  isa_ok( $ret,      'Map::Tube::Node' );
  is( $ret->id( ),   'med_a04', 'Node id not correct for Acevedo' );
  is( $ret->name( ), 'Acevedo', 'Node name not correct for Acevedo' );
  is( $ret->link( ), 'med_a03,med_a05,med_k02,med_p03', 'Links not correct for Acevedo' );
  is( join( ',', sort map { $_->name( ) } @{ $ret->line( ) } ),  'A,K,P', 'Lines not correct for Acevedo' );
}

{
  my $ret = $map->get_node_by_id('med_a04');
  isa_ok( $ret,      'Map::Tube::Node' );
  is( $ret->id( ),   'med_a04', 'Node id not correct for id med_a04' );
  is( $ret->name( ), 'Acevedo', 'Node name not correct for id med_a04' );
}

{
  my $stationref = $map->get_stations( );
  isa_ok( $stationref, 'ARRAY' );
  my @stations = @{ $stationref };
  isa_ok( ref($stations[0]), 'Map::Tube::Node' );
  is( scalar(@stations), 49, 'Number of stations incorrect for map' );
  like( join( ',', sort map { $_->name( ) } @stations ),  qr(^Acevedo.*Villa Sierra$), 'Stations not correct for map' );
}

{
  my $stationref = $map->get_stations('A');
  isa_ok( $stationref, 'ARRAY' );
  my @stations = @{ $stationref };
  isa_ok( ref($stations[0]), 'Map::Tube::Node' );
  is( scalar(@stations), 21, 'Number of stations incorrect for line A' );
  like( join( ',', sort map { $_->name( ) } @stations ),  qr(^Acevedo.*Universidad$), 'Stations not correct for line A' );
}

{
  my $stationref = $map->get_next_stations( 'Acevedo' );
  isa_ok( $stationref, 'ARRAY' );
  my @stations = @{ $stationref };
  isa_ok( $stations[0], 'Map::Tube::Node' );
  is( scalar(@stations), 4, 'Number of neighbouring stations incorrect for Acevedo' );
  is( join( ',', sort map { $_->name( ) } @stations ), 'Andalucía,Madera,SENA,Tricentenario', 'Neighbouring stations not correct for Acevedo' );
}

