#!perl
use 5.14.0;
use strict;
use warnings FATAL => 'all';
use utf8;
use open ':std', ':encoding(UTF-8)';
use Test::More tests => 16;
use Map::Tube::Cairo;

my $map = new_ok( 'Map::Tube::Cairo' );

eval { $map->get_line_by_name('XYZ'); };
like($@, qr/\QMap::Tube::get_line_by_name(): ERROR: Invalid Line Name [XYZ]\E/, 'Line XYZ should not exist' );

{
  my $line_name = '1';
  my $ret = $map->get_line_by_name($line_name);
  isa_ok( $ret,       'Map::Tube::Line' );
  is( $ret->id( ),    'QH_1',     "Line id not correct for line named '$line_name'" );
  is( $ret->name( ),  $line_name, "Line name not correct for line named '$line_name'" );
  is( $ret->color( ), '#003399',  "Colour not correct for line named '$line_name'" );
  my $stationref = $ret->get_stations( );
  isa_ok( $stationref, 'ARRAY' );
  my @stations = @{ $stationref };
  isa_ok( ref($stations[0]), 'Map::Tube::Node' );
  is( scalar(@stations), 35, "Number of stations incorrect for line named '$line_name'" );
  like( join( ',', sort { uc($a) cmp uc($b) } map { $_->name( ) } @stations ),
        qr(^Ain Helwan.*Wadi Hof$),
        "Stations not correct for line named '$line_name'"
      );
}

{
  my $line_id = 'qh_3';
  my $ret = $map->get_line_by_id($line_id);
  isa_ok( $ret,      'Map::Tube::Line' );
  is( $ret->id( ),   uc($line_id), "Line id not correct for line id '$line_id'" );
  is( $ret->name( ), '3',          "Line name not correct for line id '$line_id'" );
}

{
  my $ret = $map->get_lines( );
  isa_ok( $ret,      'ARRAY' );
  my @lines = @{ $ret };
  isa_ok( $lines[0],  'Map::Tube::Line' );
  is( scalar(@lines), 3, 'Number of lines incorrect' );
}

