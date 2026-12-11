#!perl
use 5.14.0;
use strict;
use warnings FATAL => 'all';
use utf8;
use open ':std', ':encoding(UTF-8)';
use Test::More tests => 16;
use Map::Tube::Bremen;

my $map = new_ok( 'Map::Tube::Bremen' );

eval { $map->get_line_by_name('XYZ'); };
like($@, qr/\QMap::Tube::get_line_by_name(): ERROR: Invalid Line Name [XYZ]\E/, 'Line XYZ should not exist' );

{
  my $line_name = 'RS2';
  my $ret = $map->get_line_by_name($line_name);
  isa_ok( $ret,       'Map::Tube::Line' );
  is( $ret->id( ),    'HB_RS2',   "Line id not correct for line named '$line_name'" );
  is( $ret->name( ),  $line_name, "Line name not correct for line named '$line_name'" );
  is( $ret->color( ), '#F59C00',  "Colour not correct for line named '$line_name'" );
  my $stationref = $ret->get_stations( );
  isa_ok( $stationref, 'ARRAY' );
  my @stations = @{ $stationref };
  isa_ok( ref($stations[0]), 'Map::Tube::Node' );
  is( scalar(@stations), 20, "Number of stations incorrect for line named '$line_name'" );
  like( join( ',', sort map { $_->name( ) } @stations ),  qr(^Barrien.*Twistringen$), "Stations not correct for line named '$line_name'" );
}

{
  my $line_id = 'hb_rs2';
  my $ret = $map->get_line_by_id($line_id);
  isa_ok( $ret,      'Map::Tube::Line' );
  is( $ret->id( ),   uc($line_id), "Line id not correct for line id '$line_id'" );
  is( $ret->name( ), 'RS2',        "Line name not correct for line id '$line_id'" );
}

{
  my $ret = $map->get_lines( );
  isa_ok( $ret,      'ARRAY' );
  my @lines = @{ $ret };
  isa_ok( $lines[0],  'Map::Tube::Line' );
  is( scalar(@lines), 15, 'Number of lines incorrect' );
}

