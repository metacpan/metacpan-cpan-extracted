#!/usr/bin/env perl

# A map shows the world once.  The world is 256 * 2**zoom pixels wide, so a
# wide map fitted to markers all over the world was zoomed out past the point
# where it fills the map, and Leaflet drew it three and a half times.  Now the
# least zoom is the one at which the world is exactly as wide as the map
# (worked out again when the map's box changes size), zooms are not snapped
# to whole numbers (which would round that fraction up and cut off both ends),
# and the map cannot be dragged off the world's sides.  What Leaflet then
# draws cannot be checked here; these check the page asks for it, in order.

use strict;
use warnings;

use Test::Most;

use HTML::OSM;

sub body_of {
	my (%opts) = @_;
	my $map = HTML::OSM->new(search => 0, %opts);
	$map->add_marker([51.5074, -0.1278], html => 'London');
	$map->add_marker([-33.8688, 151.2093], html => 'Sydney');
	my (undef, $body) = $map->onload_render();
	return $body;
}

my $body = body_of(fit => 1);

like($body, qr/Math\.log\(w \/ 256\) \/ Math\.LN2/, 'the least zoom is where the world is as wide as the map');
unlike($body, qr/Math\.ceil\(Math\.log/, 'and is not rounded up to a whole zoom');
like($body, qr/map\.options\.zoomSnap = 0;/, 'zooms are not snapped, so Leaflet keeps that fraction');
like($body, qr/map\.setMinZoom\(least\)/, 'the map may not zoom out past it');
like($body, qr/map\.setMaxBounds\(\[\[-85\.0511, -180\], \[85\.0511, 180\]\]\)/, 'nor be dragged off the world');
like($body, qr/map\.on\('resize', oneWorld\)/, 'it is worked out again when the map changes size');
like($body, qr/new ResizeObserver\(function\(\) \{ map\.invalidateSize\(\); \}\)\.observe\(map\.getContainer\(\)\)/,
	'and Leaflet is told when the map\'s own box changes size');

my $one = index($body, 'oneWorld();');
my $fit = index($body, 'map.fitBounds(');
ok($one > 0 && $fit > $one, 'the least zoom is set before the map is fitted to its markers');

like(body_of(), qr/oneWorld\(\);/, 'a map that is not fitted keeps to one world too');

done_testing();
