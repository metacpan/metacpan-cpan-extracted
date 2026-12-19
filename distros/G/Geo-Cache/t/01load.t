use strict;
use warnings;
use Test::More;

use_ok('Geo::Cache');
use_ok('Geo::Cache::File');
use_ok('Geo::Cache::Log');
ok( Geo::Cache->VERSION >= 0.23, 'version is above the old module version, 0.22' );
is( Geo::Cache::File->VERSION, Geo::Cache->VERSION, 'both modules have the same version' );
is( Geo::Cache::Log->VERSION, Geo::Cache->VERSION, 'Geo::Cache::Log has the same version' );
isa_ok( Geo::Cache->new, 'Geo::Cache' );

my $wpt = Geo::Cache->new(
    code => 'GC1234',
    name => 'Sample cache',
    lat  => '37',
    lon  => '-85',
    sym  => 'Geocache',
    type => 'Traditional Cache',
);
is( $wpt->lat,  37,             'lat' );
is( $wpt->lon,  -85,            'lon' );
is( $wpt->code, 'GC1234',       'code' );
is( $wpt->name, 'Sample cache', 'name' );
$wpt->lon(-84.8934);
is( $wpt->lon, -84.8934, 'setting a value' );

# The old writers wrote broken XML; #9 brings a proper one
for my $method (qw(gpx xml loc gpsdrive)) {
    ok( !Geo::Cache->can($method), "old $method() writer is gone" );
}

done_testing();
