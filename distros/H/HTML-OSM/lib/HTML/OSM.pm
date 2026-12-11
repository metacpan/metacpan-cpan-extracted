package HTML::OSM;

use strict;
use warnings;

use autodie qw(:all);
use B ();
use Carp qw(carp croak);
use CHI;
use JSON::MaybeXS qw(decode_json encode_json);
use LWP::UserAgent;
use Object::Configure 0.15;
use Params::Get 0.13;
use Params::Validate::Strict 0.28;
use POSIX qw(localeconv setlocale LC_NUMERIC);
use Readonly;
use Scalar::Util qw(blessed);
use Time::HiRes qw(time);
use URI::Escape qw(uri_escape_utf8);

=head1 NAME

HTML::OSM - Generate an interactive OpenStreetMap with Leaflet.js

=head1 VERSION

Version 0.20

=cut

our $VERSION = '0.20';

# CDN URLs pinned to tested versions.  Override via constructor params to use
# a self-hosted copy or a different version.
Readonly::Scalar my $LEAFLET_CSS_URL         => 'https://unpkg.com/leaflet@1.9.4/dist/leaflet.css';
Readonly::Scalar my $LEAFLET_JS_URL          => 'https://unpkg.com/leaflet@1.9.4/dist/leaflet.js';
Readonly::Scalar my $CLUSTER_JS_URL          => 'https://unpkg.com/leaflet.markercluster@1.5.3/dist/leaflet.markercluster.js';
Readonly::Scalar my $CLUSTER_CSS_URL         => 'https://unpkg.com/leaflet.markercluster@1.5.3/dist/MarkerCluster.css';
Readonly::Scalar my $CLUSTER_DEFAULT_CSS_URL => 'https://unpkg.com/leaflet.markercluster@1.5.3/dist/MarkerCluster.Default.css';
Readonly::Scalar my $HEATMAP_JS_URL          => 'https://unpkg.com/leaflet.heat@0.2.0/dist/leaflet-heat.js';
Readonly::Scalar my $GPX_JS_URL              => 'https://cdnjs.cloudflare.com/ajax/libs/leaflet-gpx/1.7.0/gpx.min.js';
Readonly::Scalar my $TILE_URL                => 'https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png';
Readonly::Scalar my $TILE_ATTRIBUTION        => '&copy; <a href="https://www.openstreetmap.org/copyright">OpenStreetMap</a> contributors';
Readonly::Scalar my $NOMINATIM_HOST          => 'nominatim.openstreetmap.org/search';
# A Content-Security-Policy nonce: base64 or base64url, so it cannot end the
# attribute it is written into.
Readonly::Scalar my $NONCE_RE                => qr{\A[A-Za-z0-9+/_=-]+\z};

# Rendering defaults, also used when a stored value is unusable at render time
Readonly::Scalar my $DEFAULT_ZOOM   => 12;
Readonly::Scalar my $DEFAULT_HEIGHT => '400px';
Readonly::Scalar my $DEFAULT_WIDTH  => '600px';
Readonly::Scalar my $DEFAULT_RADIUS => 25;
Readonly::Scalar my $DEFAULT_BLUR   => 15;

# A CSS length: a number with an optional unit, or 'auto'
Readonly::Scalar my $CSS_LENGTH => qr/\A(?:auto|[0-9]+(?:\.[0-9]+)?(?:px|%|em|rem|ex|ch|vh|vw|vmin|vmax|pt|pc|cm|mm|in)?)\z/;

# WGS-84 valid ranges
Readonly::Scalar my $LAT_MIN => -90;
Readonly::Scalar my $LAT_MAX =>  90;
Readonly::Scalar my $LON_MIN => -180;
Readonly::Scalar my $LON_MAX =>  180;
Readonly::Scalar my $ZOOM_MIN =>  0;
Readonly::Scalar my $ZOOM_MAX => 19;

# The highest maxZoom Leaflet supports on a tile layer
Readonly::Scalar my $MAX_ZOOM_LIMIT => 28;

# Circle markers: Leaflet's default path colour, and a hex colour check
Readonly::Scalar my $DEFAULT_CIRCLE_RADIUS => 8;
Readonly::Scalar my $DEFAULT_CIRCLE_COLOUR => '#3388ff';
Readonly::Scalar my $HEX_COLOUR            => qr/\A#(?:[0-9a-fA-F]{3}|[0-9a-fA-F]{6})\z/;

# The key (legend): the corners Leaflet puts a control in, where it goes by
# default, what it says when nothing it lists is in view, and the largest
# swatch it draws for an entry with a radius, in pixels
Readonly::Array  my @LEGEND_POSITIONS        => qw(topright topleft bottomright bottomleft);
Readonly::Scalar my $DEFAULT_LEGEND_POSITION => 'topright';
Readonly::Scalar my $DEFAULT_LEGEND_EMPTY    => 'Nothing in this view';
Readonly::Scalar my $LEGEND_SWATCH_MAX       => 25;
# Where a GeoJSON layer's key goes: away from the marker key and the layer
# control, which are top right.
Readonly::Scalar my $DEFAULT_KEY_POSITION    => 'bottomright';
# How a layer key draws an entry's colour: a line, as an outline, or a filled
# box, as a filled area.  The first is the default.
Readonly::Array my @KEY_SHAPES => qw(line box);

=head1 SYNOPSIS

    use HTML::OSM;

    my $map = HTML::OSM->new(
        coordinates => [
            [37.7749, -122.4194, 'San Francisco'],
            [undef,   undef,     'Paris'],
        ],
        zoom => 10,
    );
    my ($head, $body) = $map->onload_render();

=over 4

=item * Caching

Geocode results are cached via L<CHI> (default: in-memory, 1-day TTL).
Supply your own C<cache> object to persist across processes.

=item * Rate-Limiting

Set C<min_interval> (seconds) to throttle outbound Nominatim calls
and comply with the API fair-use policy.

=item * Tile server

C<tile_url> replaces the OpenStreetMap tile layer, so a map can use an
internal tile server or run on an air-gapped network.  It accepts the same
Leaflet placeholders as the default, for example
C<http://tiles.internal/{z}/{x}/{y}.png>.  The attribution remains the
OpenStreetMap credit, which is the usual requirement for OSM-derived tiles.
The in-page search box still calls Nominatim when a reader uses it; set
C<< search => 0 >> to leave it out.

=item * Maximum zoom

C<max_zoom> (0 to 28) stops readers zooming in further than the tile server
has tiles for.  Without it, Leaflet allows zooming past the server's coverage
and the map shows empty grey tiles.  When it is not given, no limit is set.

=item * Tile attribution

C<tile_attribution> replaces the credit shown in the corner of the map.
Set it when the tiles come from a provider that asks for a different
credit.  The value is HTML that Leaflet renders as it is, so pass only
trusted text.

=item * Nominatim contact address

C<email> is added to every Nominatim request the module makes, as the
Nominatim usage policy asks of heavy users.  It is not put into the rendered
page, so the in-page search box sends no address.

=item * Content-Security-Policy

C<nonce> puts C<nonce="..."> on every C<< <script> >> that C<onload_render()>
writes, the Leaflet and plugin scripts in the head as well as the map's own,
so a page whose policy allows scripts only by nonce draws the map without
C<'unsafe-inline'>.  It must be base64 or base64url (C<A-Z a-z 0-9 + / _ - =>),
so it cannot end the attribute; C<onload_render()> checks it again, because a
config file or a clone skips C<new()>'s check.  Give a fresh one for each
response.  The C<< <style> >> blocks carry none: the policy's C<style-src>
needs C<'unsafe-inline'> anyway for the styles Leaflet sets.

=item * Search box

By default the rendered page has a search box that sends whatever the reader
types to Nominatim, and a button that clears the markers it adds.  Set
C<< search => 0 >> to leave both out, so that nothing typed on the page leaves
the reader's machine.  The "Reset Map" button is always included.

=item * Fitting the markers

By default the map opens at C<zoom> (12) around the middle of the markers,
which can leave them all out of view.  C<< fit => 1 >> opens it on every
pin and circle marker instead, zooming in no further than C<zoom>, and the
"Reset Map" button returns there.  A centre set with C<center()> wins.

=item * Scale and key

C<< scale => 1 >> adds a scale bar, and C<legend> a key that lists only what
is in view.  Both change as the reader zooms; see L</Scale and key>.

=back

=head1 DESCRIPTION

C<HTML::OSM> builds an interactive map from OpenStreetMap tiles and the
Leaflet.js library.  Give it points as latitude and longitude, as place
names, or as geocoder result objects.  It can also draw GeoJSON shapes,
heatmaps, GPX tracks and choropleth (colour-filled region) layers, and can
group nearby markers into clusters.  A named GeoJSON layer gets a checkbox on
the map, so the reader can turn it on and off.

Place names are turned into coordinates by an injected geocoder or, without
one, by the Nominatim service.  The answers are cached, and requests can be
spaced out with C<min_interval>.

C<onload_render()> returns two HTML fragments: one for the page's
C<< <head> >> and one for its C<< <body> >>.  The interface follows
L<HTML::GoogleMaps::V3>, so code written for that module needs few changes.

=head2 Scale and key

    my $map = HTML::OSM->new(
        scale        => 1,
        legend_title => 'Country',
        legend       => [
            { label => 'England', colour => '#e41a1c', group => 'en' },
            { label => 'France',  colour => '#377eb8', group => 'fr' },
            { label => '100 people', colour => '#888888', radius => 14 },
        ],
    );
    $map->add_marker([51.5074, -0.1278], html => 'London', group => 'en');
    $map->add_circle_marker([48.8566, 2.3522], html => 'Paris', group => 'fr',
        colour => '#377eb8');

C<< scale => 1 >> adds Leaflet's scale bar, in kilometres and miles, to the
bottom left corner.  It is redrawn whenever the map moves or zooms.  The
default is no scale bar.

C<legend> draws a key in a corner of the map: C<legend_position> is
C<topright> (the default), C<topleft>, C<bottomright> or C<bottomleft>.
C<legend_title> is printed above the entries.  Each entry is a hashref:

=over 4

=item C<label>

The text, required.  It is written as text, never as HTML.

=item C<colour>

A hex colour, C<#rgb> or C<#rrggbb>, for the round swatch.  The default is
C<#3388ff>, Leaflet's own blue.

=item C<radius>

The swatch's radius in pixels, for a key to the sizes of circle markers.
Without it the swatch is 12 pixels across.  A large radius is drawn at
most 50 pixels across.

=item C<group>

The entry is listed only while a marker given the same C<group> (through
C<add_marker> or C<add_circle_marker>) is inside the map's view.  Each time
the reader pans or zooms, the key is drawn again, so it shows only the
entries for what can be seen.  A marker hidden in a cluster still counts.
An entry without a group is always listed.

=item C<unless_layer>

The name of a GeoJSON layer (C<add_geojson>'s C<name>).  The entry is listed
only while that layer is hidden: for an entry the layer's own C<key> stands in
for while the layer is shown, so the reader is not given the same colours
twice.  When the reader unticks the layer, its key goes and the entry comes
back.  A name no layer has leaves the entry always listed.

=back

When no entry is listed, the key says C<legend_empty>, by default
"Nothing in this view".  When every entry is left out for a layer that is
shown (C<unless_layer>), the key is not drawn at all.

C<new()> croaks on an entry it cannot use, and on an unknown position.
Values from a config file or a clone skip that check, so C<onload_render()>
checks them again.  It leaves out a bad entry and uses C<topright> for a bad
position, with a warning.

=head1 SUBROUTINES/METHODS

=head2 new

Construct a new C<HTML::OSM> object.

    my $map = HTML::OSM->new(%params);
    my $map = HTML::OSM->new(\%params);

Both method-style (C<< HTML::OSM->new(...) >>) and function-style
(C<HTML::OSM::new(...)>) calls are supported.
Calling C<< $existing_obj->new(%overrides) >> performs a shallow clone,
merging C<%overrides> onto the existing object's state without re-validating.

=head3 API SPECIFICATION

=head4 INPUT

  {
    cache                   => { type => object, can => [get, set], optional },
    cluster                 => { type => boolean,                   optional },
    cluster_css_url         => { type => string,                    optional },
    cluster_default_css_url => { type => string,                    optional },
    cluster_js_url          => { type => string,                    optional },
    config_file             => { type => string,                    optional },
    coordinates             => { type => arrayref,                  optional },
    css_url                 => { type => string,                    optional },
    email                   => { type => string,                    optional },
    fit                     => { type => boolean,                   optional },
    geocoder                => { type => object, can => geocode,    optional },
    gpx_js_url              => { type => string,                    optional },
    heatmap_js_url          => { type => string,                    optional },
    height                  => { type => string,                    optional },
    host                    => { type => string,                    optional },
    js_url                  => { type => string,                    optional },
    legend                  => { type => arrayref,                  optional },
    legend_empty            => { type => string,                    optional },
    legend_position         => { type => string, enum => [topright, topleft, bottomright, bottomleft], optional },
    legend_title            => { type => string,                    optional },
    logger                  => { type => object,                    optional },
    max_zoom                => { type => integer, min => 0, max => 28, optional },
    min_interval            => { type => number,  min => 0,         optional },
    nonce                   => { type => string, matches => qr/\A[A-Za-z0-9+\/_=-]+\z/, optional },
    scale                   => { type => boolean,                   optional },
    search                  => { type => boolean,                   optional },
    tile_attribution        => { type => string,                    optional },
    tile_url                => { type => string,                    optional },
    ua                      => { type => object,                    optional },
    width                   => { type => string,                    optional },
    zoom                    => { type => integer, min => 0, max => 19, optional },
  }

=head4 OUTPUT

  { type => object, isa => 'HTML::OSM' }

=head3 MESSAGES

  | Message                                        | Meaning / Resolution                          |
  |------------------------------------------------|-----------------------------------------------|
  | (validation error from Params::Validate::Strict) | A param has the wrong type or is out of range |
  | new(): invalid legend_position: VALUE          | Not one of topright, topleft, bottomright, bottomleft |
  | new(): legend entry N: ...                     | An entry of legend is unusable; see L</Scale and key> |

=head3 PSEUDOCODE

  1. If $class is neither a package name nor a blessed ref, treat as
     function-style call: prepend $class back onto @_ and use __PACKAGE__.
  2. If $class is a blessed ref (clone call): merge override params onto a
     shallow copy and return immediately, bypassing schema validation.
  3. Validate all supplied args against the declared schema.
  4. Merge config-file settings via Object::Configure.
  5. Resolve the cache: caller-supplied object, or in-memory CHI instance.
  6. Bless and return with Readonly CDN constants as defaults.

=cut

sub new
{
	my $class = shift;

	# Function-style call: HTML::OSM::new(key => val).
	# Perl places the first argument where the class name should be,
	# so we put it back and set the class explicitly.
	if(defined($class) && !blessed($class) && !UNIVERSAL::isa($class, __PACKAGE__)) {
		unshift @_, $class;
		$class = __PACKAGE__;
	}

	# Clone path: $obj->new(%overrides) — shallow-merge onto the existing
	# object without re-running schema validation so subclasses can extend.
	if(blessed($class)) {
		my $extra = Params::Get::get_params(undef, \@_) || {};
		return bless { %{$class}, %{$extra} }, ref($class);
	}

	$class //= __PACKAGE__;

	my $params = Params::Validate::Strict::validate_strict({
		args   => Params::Get::get_params(undef, \@_) || {},
		schema => {
			cache                   => { type => 'object',  can => [qw(get set)], optional => 1 },
			cluster                 => { type => 'boolean',                        optional => 1 },
			cluster_css_url         => { type => 'string',                         optional => 1 },
			cluster_default_css_url => { type => 'string',                         optional => 1 },
			cluster_js_url          => { type => 'string',                         optional => 1 },
			config_file             => { type => 'string',                         optional => 1 },
			coordinates             => { type => 'arrayref',                       optional => 1 },
			css_url                 => { type => 'string',                         optional => 1 },
			email                   => { type => 'string',                         optional => 1 },
			fit                     => { type => 'boolean',                        optional => 1 },
			geocoder                => { type => 'object',  can => 'geocode',      optional => 1 },
			gpx_js_url              => { type => 'string',                         optional => 1 },
			heatmap_js_url          => { type => 'string',                         optional => 1 },
			height                  => { type => 'string',                         optional => 1 },
			host                    => { type => 'string',                         optional => 1 },
			js_url                  => { type => 'string',                         optional => 1 },
			legend                  => { type => 'arrayref',                       optional => 1 },
			legend_empty            => { type => 'string',                         optional => 1 },
			legend_position         => { type => 'string',                         optional => 1 },
			legend_title            => { type => 'string',                         optional => 1 },
			logger                  => { type => 'object',                         optional => 1 },
			max_zoom                => { type => 'integer', min => $ZOOM_MIN, max => $MAX_ZOOM_LIMIT, optional => 1 },
			min_interval            => { type => 'number',  min => 0,              optional => 1 },
			nonce                   => { type => 'string',  matches => $NONCE_RE,  optional => 1 },
			scale                   => { type => 'boolean',                        optional => 1 },
			search                  => { type => 'boolean',                        optional => 1 },
			tile_attribution        => { type => 'string',                         optional => 1 },
			tile_url                => { type => 'string',                         optional => 1 },
			ua                      => { type => 'object',                         optional => 1 },
			width                   => { type => 'string',                         optional => 1 },
			zoom                    => { type => 'integer', min => $ZOOM_MIN, max => $ZOOM_MAX, optional => 1 },
		},
	});

	# The key is checked here so a mistake is reported where it was made;
	# onload_render() checks it again, for values from a config file or a clone
	if(defined(my $position = $params->{'legend_position'})) {
		unless(grep { $_ eq $position } @LEGEND_POSITIONS) {
			croak "new(): invalid legend_position: $position";
		}
	}
	_legend_entries($params->{'legend'}, 'new()') if defined($params->{'legend'});

	# Config file values override programmatic defaults (separation of config and code).
	$params = Object::Configure::configure($class, $params);

	# Inject the resolved cache so the bless hash spreads it correctly.
	$params->{cache} //= CHI->new(
		driver     => 'Memory',
		global     => 1,
		expires_in => '1 day',
	);

	return bless {
		# Defaults — spread of %{$params} below overrides each one when supplied.
		coordinates             => [],
		height                  => $DEFAULT_HEIGHT,
		host                    => $NOMINATIM_HOST,
		width                   => $DEFAULT_WIDTH,
		zoom                    => $DEFAULT_ZOOM,
		min_interval            => 0,
		last_request            => 0,
		cluster                 => 0,
		search                  => 1,
		scale                   => 0,
		fit                     => 0,
		legend_position         => $DEFAULT_LEGEND_POSITION,
		legend_empty            => $DEFAULT_LEGEND_EMPTY,
		css_url                 => $LEAFLET_CSS_URL,
		js_url                  => $LEAFLET_JS_URL,
		cluster_js_url          => $CLUSTER_JS_URL,
		cluster_css_url         => $CLUSTER_CSS_URL,
		cluster_default_css_url => $CLUSTER_DEFAULT_CSS_URL,
		heatmap_js_url          => $HEATMAP_JS_URL,
		gpx_js_url              => $GPX_JS_URL,
		tile_url                => $TILE_URL,
		tile_attribution        => $TILE_ATTRIBUTION,
		%{$params},
	}, $class;
}

=head2 add_marker

Add a point marker to the map.

    $map->add_marker([51.5074, -0.1278], html => 'London');
    $map->add_marker('Paris, France',    html => 'Paris');
    $map->add_marker($geo_coder_result);

Returns 1 on success, 0 if the point cannot be resolved or is out of range.
An empty address, or an arrayref that does not hold exactly two elements,
also returns 0.

=head3 API SPECIFICATION

=head4 INPUT

  point : arrayref [lat, lon] | string address | object with latitude()/longitude()
  html  : string   (optional popup label)
  icon  : string   (optional icon URL)
  group : string   (optional; the key entry this marker belongs to, see L</Scale and key>)

=head4 OUTPUT

  { type => integer, enum => [0, 1] }

=head3 MESSAGES

  | Message                                 | Meaning / Resolution                        |
  |-----------------------------------------|---------------------------------------------|
  | add_marker(): unknown point type: TYPE | Point is a ref type with no lat/lon methods |
  | add_marker(): group must be a string    | group is a reference                        |
  | Skipping invalid coordinate: (LAT, LON) | Warning: the point is not numeric or is out of range; 0 is returned |

=head3 EXAMPLES

    # Coordinate array with a popup label
    $map->add_marker([51.5074, -0.1278], html => 'London');

    # String address geocoded via the injected geocoder or Nominatim
    $map->add_marker('Paris, France', html => 'Paris');

    # Custom icon URL with a popup
    $map->add_marker(
        [40.7128, -74.0060],
        html => 'New York',
        icon => 'https://example.com/pin.png',
    );

    # Geo::Coder result object that implements latitude()/longitude()
    my $result = $geocoder->geocode('Berlin, Germany');
    $map->add_marker($result, html => 'Berlin');

    # Accumulate several markers, warn on geocode failure
    for my $city (@cities) {
        $map->add_marker($city->{coords}, html => $city->{name})
            or warn "Could not place $city->{name}";
    }

=cut

sub add_marker
{
	my $self = shift;

	my ($lat, $lon, $params) = $self->_point_args('add_marker', @_);
	my $group = $self->_group_arg('add_marker', $params);
	return 0 unless defined($lat);

	# The group is stored only when given, so a marker without one keeps its old shape
	push @{$self->{coordinates}}, [$lat, $lon, $params->{'html'}, $params->{'icon'}, (defined($group) ? $group : ())];
	return 1;
}

=head2 add_circle_marker

Add a filled circle whose size in pixels can show a quantity, such as the
population of a town.

    $map->add_circle_marker([51.5074, -0.1278],
        html   => 'London',
        radius => 12,
        colour => '#e45c3a',
    );

The point may be anything C<add_marker()> accepts.  The radius is in screen
pixels, so a circle stays the same size as the reader zooms in and out.
With C<< cluster => 1 >>, circles join the same cluster group as the pin
markers.

Returns 1 on success, 0 if the point cannot be resolved or is out of range.

=head3 API SPECIFICATION

=head4 INPUT

  point  : arrayref [lat, lon] | string address | object with latitude()/longitude()
  html   : string   (optional popup label)
  radius : number > 0 and < 1e6   (optional, default 8)
  colour : string   hex #rrggbb or #rgb, any case   (optional, default '#3388ff')
  group  : string   (optional; the key entry this circle belongs to, see L</Scale and key>)

=head4 OUTPUT

  { type => integer, enum => [0, 1] }

=head3 MESSAGES

  | Message                                             | Meaning / Resolution                        |
  |-----------------------------------------------------|---------------------------------------------|
  | add_circle_marker(): radius must be a positive number | radius is 0, negative, 1e6 or more, or not a plain number |
  | add_circle_marker(): invalid colour: VALUE          | colour is not a #rgb or #rrggbb hex string  |
  | add_circle_marker(): unknown point type: TYPE       | Point is a ref type with no lat/lon methods |
  | add_circle_marker(): group must be a string         | group is a reference                        |
  | Skipping invalid coordinate: (LAT, LON)             | Warning: the point is not numeric or is out of range; 0 is returned |

=head3 EXAMPLES

    # Bubble whose area shows the population
    $map->add_circle_marker([$lat, $lon],
        html   => "$city ($pop)",
        radius => sqrt($pop / $max_pop) * 30,
        colour => '#e45c3a',
    );

    # Mixed map: pins for offices, circles for market size
    $map->add_marker([$lat1, $lon1], html => 'HQ');
    $map->add_circle_marker([$lat2, $lon2], html => 'Market A', radius => 20);

=cut

sub add_circle_marker
{
	my $self = shift;

	my ($lat, $lon, $params) = $self->_point_args('add_circle_marker', @_);

	# Check the options even when the point is unusable, so a bad radius or
	# colour is reported whatever the data
	my $radius = $params->{'radius'} // $DEFAULT_CIRCLE_RADIUS;
	my $checked = _positive_number($radius, undef);
	if(!defined($checked)) {
		my $msg = 'add_circle_marker(): radius must be a positive number';
		$self->{logger}->error($msg) if $self->{logger};
		croak $msg;
	}

	my $colour = $params->{'colour'} // $DEFAULT_CIRCLE_COLOUR;
	if(ref($colour) || $colour !~ $HEX_COLOUR) {
		my $msg = "add_circle_marker(): invalid colour: $colour";
		$self->{logger}->error($msg) if $self->{logger};
		croak $msg;
	}

	my $group = $self->_group_arg('add_circle_marker', $params);

	return 0 unless defined($lat);

	push @{$self->{circle_markers}}, [$lat, $lon, $params->{'html'}, $checked, lc($colour), (defined($group) ? $group : ())];
	return 1;
}

=head2 add_geojson

Add a GeoJSON layer to the map.

    $map->add_geojson(\%data, style => { color => '#ff0000' }, popup => 'name');

The first argument may be a hashref/arrayref (GeoJSON structure) or a JSON string.
Give it a C<name> and the reader can hide and show it (see L</LAYER CONTROL>).
Returns 1 on success.

=head3 API SPECIFICATION

=head4 INPUT

  data  : hashref | arrayref | string (JSON)
  style : hashref   Leaflet path-style options (color, weight, fillColor, fillOpacity)
  popup : string    Feature property name whose value becomes the popup text
  name  : string    Label of the layer's checkbox in the map's layer control
  show  : boolean   Whether a named layer is drawn when the map opens (default 1)
  key   : hashref   A key to the layer's colours, shown while the layer is
                    (see L</LAYER KEY>):
                    { entries => [ { label, colour }, ... ], title?, position?,
                      shape? }
  bands : string    Feature property holding a list of colours, each drawn
                    as a line of its own just inside the outline, side by side
                    (see L</BANDS>)

=head4 OUTPUT

  { type => integer, value => 1 }

=head3 MESSAGES

  | Message                                   | Meaning / Resolution            |
  |-------------------------------------------|---------------------------------|
  | (JSON parse error)                        | data string is not valid JSON   |
  | add_geojson: name must be a string        | name is a reference or empty    |
  | add_geojson: show must not be a reference | show is a reference             |
  | add_geojson: key ...                      | key is unusable; the message    |
  |                                           | says which part                 |
  | add_geojson: bands must be a string       | bands is a reference or empty   |

=head3 LAYER CONTROL

Give a layer a C<name> and the map gains Leaflet's layer control, a box of
checkboxes in its top right corner, one for each name, so the reader can hide
and show that layer.  C<< show => 0 >> starts it hidden: the reader turns it
on.  As with C<search>, the strings C<false>, C<no> and C<off> are false.

Layers given the same name share one checkbox, which is ticked when any of
them has C<show> on.  A layer with no name is always drawn, whatever C<show>
says, because nothing could turn it on.  The control is written once, after
the last GeoJSON layer, and is left open (not collapsed into an icon), so the
reader can see what can be turned on.

The name is shown as text: Leaflet writes it into the page as HTML, so it is
escaped first, and C<< <b> >> is shown as written.

=head3 LAYER KEY

    $map->add_geojson(\%busy,  style => { color => '#d73027' }, name => 'Counties',
        key => {
            title   => 'Population',
            entries => [
                { label => '100,000 or more', colour => '#d73027' },
                { label => 'under 100,000',   colour => '#1a9850' },
            ],
        });
    $map->add_geojson(\%quiet, style => { color => '#1a9850' }, name => 'Counties');

C<key> draws a key to a layer's colours in a corner of the map: a short line
of each colour, as an outline is drawn, beside its label.  It is shown while
the layer is: unticking the layer's checkbox hides the key too, and ticking it
shows it again.  A layer with no name is always drawn, so its key always
shows.

=over 4

=item C<entries>

Required, at least one: hashrefs of C<label> (text, required) and C<colour>
(C<#rgb> or C<#rrggbb>, required), listed in the order given.

=item C<title>

Text printed above the entries.

=item C<position>

C<bottomright> (the default), C<bottomleft>, C<topright> or C<topleft>.  The
marker key (C<legend>) and the layer control are top right by default.

=item C<shape>

C<line> (the default) draws each entry's colour as a short line, for a layer
of outlines; C<box> draws a filled box, for a layer whose areas are filled.

=back

Layers that share a name share one key: the first C<key> given for that name.
Every text reaches the page as text, never as HTML.

=head3 BANDS

    # Kent's outline is red with blue inside it; Surrey's is all green
    $kent->{properties}{colours}   = [ '#d73027', '#4575b4' ];
    $surrey->{properties}{colours} = [ '#1a9850' ];
    $map->add_geojson({ type => 'FeatureCollection', features => [ $kent, $surrey ] },
        style => { weight => 2, fill => 0 }, bands => 'colours');

C<bands> names a feature property that holds a list of colours (C<#rrggbb>).
A polygon's outline is then drawn just inside its edge, not along the middle
of it, in a line of the width C<style> gives.  So where two polygons share a
border, each one's colour is on its own side: the border reads as a line twice
as wide, a different colour either side, and neither hides the other.

A polygon with several colours, for an area that belongs to more than one
group, gets a line of each, side by side: the first against the edge, each
further one further inside.  A feature without the property, or with no colour
that can be used, is drawn as C<style> says.  Only polygons are banded; a line
or point takes the first colour.

The lines are cut to the inside of the polygon, which needs Leaflet's default
SVG drawing.  A map drawn on a canvas shows them uncut, along the middle of the
edge, the first colour on top.  A popup opens from the outline as before.
Neighbours' lines meet exactly only where their shared border is the same in
both polygons; outlines simplified one at a time leave small gaps or overlaps.

=head3 EXAMPLES

    # Pre-parsed GeoJSON structure with style and popup property
    $map->add_geojson(
        { type => 'FeatureCollection', features => \@features },
        style => { color => '#ff0000', weight => 2, fillOpacity => 0.4 },
        popup => 'name',
    );

    # Raw JSON string - decoded automatically
    $map->add_geojson('{"type":"FeatureCollection","features":[]}');

    # Multiple GeoJSON layers with different styles on the same map
    $map->add_geojson(\%country_borders, style => { color => '#333333', fillOpacity => 0 });
    $map->add_geojson(\%river_data,      style => { color => '#0099ff', weight => 1    });

    # County outlines the reader can turn on: hidden at first
    $map->add_geojson(
        { type => 'FeatureCollection', features => \@counties },
        style => { color => '#555555', weight => 1, fill => 0 },
        popup => 'name',
        name  => 'County boundaries',
        show  => 0,
    );

=cut

sub add_geojson
{
	my $self   = shift;
	my $data   = shift;
	my $params = Params::Get::get_params(undef, \@_) || {};

	# Accept either a pre-parsed structure or a raw JSON string
	$data = decode_json($data) if !ref($data);

	# The name labels a checkbox, so it must be text; show is a flag.
	if(defined(my $name = $params->{name})) {
		croak 'add_geojson: name must be a string' if ref($name) || !length($name);
	}
	croak 'add_geojson: show must not be a reference' if ref($params->{show});
	# bands names a feature property, as popup does
	if(defined(my $bands = $params->{bands})) {
		croak 'add_geojson: bands must be a string' if ref($bands) || !length($bands);
	}
	$params = { %{$params}, key => _layer_key($params->{key}) } if defined($params->{key});

	push @{$self->{geojson}}, { data => $data, opts => $params };
	return 1;
}

=head2 add_heatmap

Add a heatmap layer to the map.

    $map->add_heatmap([[51.5, -0.1, 0.8], [51.6, -0.2, 0.5]], radius => 25);

Each point is C<[$lat, $lon]> or C<[$lat, $lon, $intensity]> (intensity: 0-1).
Requires the Leaflet.heat plugin (C<heatmap_js_url>).
Returns 1 on success.

=head3 API SPECIFICATION

=head4 INPUT

  points : arrayref of ([lat, lon] | [lat, lon, intensity])
  radius : number  default 25 (a value that is not a positive number uses the default)
  blur   : number  default 15 (a value that is not a positive number uses the default)

=head4 OUTPUT

  { type => integer, value => 1 }

=head3 MESSAGES

  | Message                                 | Meaning / Resolution              |
  |-----------------------------------------|-----------------------------------|
  | add_heatmap: points must be an arrayref | First argument is not an arrayref |

=head3 EXAMPLES

    # Basic heatmap - [lat, lon] per point
    $map->add_heatmap([
        [51.5074, -0.1278],
        [51.6000, -0.2000],
        [51.4000,  0.0000],
    ]);

    # With intensity values (0..1) and custom radius/blur
    $map->add_heatmap(
        [ [51.5, -0.1, 0.9], [51.6, -0.2, 0.5], [51.4, 0.0, 0.2] ],
        radius => 30,
        blur   => 20,
    );

=cut

sub add_heatmap
{
	my $self   = shift;
	my $points = shift;
	my $params = Params::Get::get_params(undef, \@_) || {};

	croak 'add_heatmap: points must be an arrayref' unless ref($points) eq 'ARRAY';

	push @{$self->{heatmap_layers}}, { points => $points, opts => $params };
	return 1;
}

=head2 add_gpx

Add a GPX track to the map from a URL.

    $map->add_gpx('https://example.com/track.gpx');

The map view is auto-fitted to the track bounds after loading.
Requires the leaflet-gpx plugin (C<gpx_js_url>).
Returns 1 on success.

=head3 API SPECIFICATION

=head4 INPUT

  url : string  URL of the GPX file (required)

=head4 OUTPUT

  { type => integer, value => 1 }

=head3 MESSAGES

  | Message                  | Meaning / Resolution     |
  |--------------------------|--------------------------|
  | add_gpx: url is required | No URL argument supplied |

=head3 EXAMPLES

    # Add a GPX track from a public URL; the map auto-fits to its bounds
    $map->add_gpx('https://example.com/route.gpx');

    # Multiple tracks on the same map
    $map->add_gpx('https://example.com/morning-run.gpx');
    $map->add_gpx('https://example.com/evening-walk.gpx');

=cut

sub add_gpx
{
	my $self   = shift;
	my $params = Params::Get::get_params('url', \@_);
	my $url    = $params->{'url'};

	croak 'add_gpx: url is required' unless $url;

	push @{$self->{gpx_tracks}}, $url;
	return 1;
}

=head2 add_choropleth

Add a choropleth (data-driven colour fill) layer to the map.

    $map->add_choropleth(
        \@geojson_features,
        { England => 100, Scotland => 80, Wales => 60 },
        key   => 'name',
        scale => ['#ffffcc', '#a1dab4', '#41b6c4', '#2c7fb8', '#253494'],
    );

Colours are pre-computed in Perl and baked into the emitted JavaScript.
No extra browser plugin is required.
Returns 1 on success.

=head3 API SPECIFICATION

=head4 INPUT

  features : arrayref of GeoJSON Feature hashrefs  (required)
  values   : hashref  { feature_property_value => numeric_value }  (required)
  key      : string   feature property to match against values  (default: 'name')
  scale    : arrayref hex-colour strings low-to-high  (default: 5-step YlGnBu)

=head4 OUTPUT

  { type => integer, value => 1 }

=head3 MESSAGES

  | Message                                     | Meaning / Resolution              |
  |---------------------------------------------|-----------------------------------|
  | add_choropleth: features must be an arrayref | First argument is not an arrayref |
  | add_choropleth: values must be a hashref     | Second argument is not a hashref  |

=head3 EXAMPLES

    # Default 5-step YlGnBu scale, key property "name"
    $map->add_choropleth(
        \@geojson_features,
        { England => 100, Scotland => 80, Wales => 60 },
    );

    # Custom 3-step scale and a different GeoJSON property as the key
    $map->add_choropleth(
        \@geojson_features,
        { England => 100, Scotland => 80, Wales => 60 },
        key   => 'country',
        scale => ['#f7fbff', '#6baed6', '#08519c'],
    );

    # choropleth-only map - center() must be called explicitly
    $map->center([54.0, -2.0]);
    $map->add_choropleth(\@uk_features, \%population_by_region);
    my ($head, $body) = $map->onload_render();

=cut

sub add_choropleth
{
	my $self     = shift;
	my $features = shift;
	my $values   = shift;
	my $params   = Params::Get::get_params(undef, \@_) || {};

	croak 'add_choropleth: features must be an arrayref' unless ref($features) eq 'ARRAY';
	croak 'add_choropleth: values must be a hashref'     unless ref($values)   eq 'HASH';

	my $key   = $params->{key}   || 'name';
	my $scale = $params->{scale} || ['#ffffcc', '#a1dab4', '#41b6c4', '#2c7fb8', '#253494'];

	# Compute colour index for each feature in Perl so the browser needs no
	# extra maths — the resulting lookup object is baked into the JS.
	my @sorted_vals = sort { $a <=> $b } values %{$values};
	my ($min, $max) = ($sorted_vals[0] // 0, $sorted_vals[-1] // 0);
	$max = $min + 1 if $max == $min;    # avoid division by zero for single-value sets

	my %colors;
	while(my ($k, $v) = each %{$values}) {
		my $idx = int(($v - $min) / ($max - $min) * $#{$scale});
		$idx = $#{$scale} if $idx > $#{$scale};
		$colors{$k} = $scale->[$idx];
	}

	push @{$self->{choropleth_layers}}, {
		features => $features,
		values   => $values,
		colors   => \%colors,
		key      => $key,
	};
	return 1;
}

=head2 center

Set the map centre to a given point.

    $map->center([40.7128, -74.0060]);
    $map->center($geo_object);
    $map->center('Berlin, Germany');

Returns 1 on success, 0 if the point cannot be resolved or is out of range.
An empty address also returns 0.

=head3 API SPECIFICATION

=head4 INPUT

  point : arrayref [lat, lon] | object with latitude()/longitude() | string address

=head4 OUTPUT

  { type => integer, enum => [0, 1] }

=head3 MESSAGES

  | Message                                            | Meaning / Resolution            |
  |----------------------------------------------------|---------------------------------|
  | center(): usage: point => [ latitude, longitude ]  | No point argument supplied      |
  | center(): point must have latitude and longitude   | Arrayref has != 2 elements      |
  | center(): unknown point type: TYPE                 | Ref type has no lat/lon methods |
  | Skipping invalid coordinate: (LAT, LON)            | Warning: point is not numeric or is out of range; 0 is returned |

=head3 EXAMPLES

    # Coordinate array
    $map->center([40.7128, -74.0060]);

    # Object that implements latitude()/longitude() (e.g. a Geo::Coder result)
    $map->center($geocoder->geocode('Berlin, Germany'));

    # String address resolved via the injected geocoder or Nominatim
    $map->center('Eiffel Tower, Paris, France');

    # Required when rendering without point markers (GeoJSON-only, choropleth, etc.)
    $map->center([54.0, -2.0]);
    $map->add_geojson(\%uk_regions, popup => 'name');
    my ($head, $body) = $map->onload_render();

=cut

sub center
{
	my $self   = shift;
	my $params = Params::Get::get_params('point', \@_);
	my $point  = $params->{'point'};

	croak 'center(): usage: point => [ latitude, longitude ]' unless defined($point);

	my ($lat, $lon);

	if(ref($point) eq 'ARRAY') {
		croak 'center(): point must have latitude and longitude'
			if scalar(@{$point}) != 2;
		($lat, $lon) = @{$point};
	} elsif(ref($point) && $point->can('latitude')) {
		($lat, $lon) = ($point->latitude(), $point->longitude());
	} elsif(!ref($point)) {
		# An empty address cannot be resolved
		return 0 unless length($point);
		($lat, $lon) = $self->_fetch_coordinates($point);
	} else {
		my $msg = 'center(): unknown point type: ' . ref($point);
		$self->{logger}->error($msg) if $self->{logger};
		croak $msg;
	}

	return 0 unless defined($lat) && defined($lon);

	# Store the text form with a '.' decimal point, whatever the locale
	($lat, $lon) = (_num_str($lat), _num_str($lon));
	return 0 unless _validate($lat, $lon);

	$self->{'center'} = [$lat, $lon];
	return 1;
}

=head2 zoom

Get or set the zoom level (0 = world, 19 = building).

    $map->zoom(10);
    my $z = $map->zoom();

=head3 API SPECIFICATION

=head4 INPUT

  { zoom => { type => integer, min => 0, max => 19, optional => 1 } }

=head4 OUTPUT

  { type => integer, min => 0, max => 19 }

=head3 MESSAGES

  | Message                      | Meaning / Resolution                      |
  |------------------------------|-------------------------------------------|
  | (Params::Validate::Strict)   | zoom is not an integer or is out of range |

=head3 EXAMPLES

    # Setter: store the zoom level
    $map->zoom(14);

    # Getter: retrieve the current level
    my $level = $map->zoom();
    print "Current zoom: $level\n";    # 14

    # Setter return value equals the new level
    my $confirmed = $map->zoom(10);
    die 'unexpected' unless $confirmed == 10;

    # Chain: set via new(), read back via zoom()
    my $m = HTML::OSM->new(zoom => 6);
    $m->zoom($m->zoom() + 2);   # nudge up by 2

=cut

sub zoom
{
	my $self = shift;

	if(scalar(@_)) {
		my $params = Params::Validate::Strict::validate_strict({
			args   => Params::Get::get_params('zoom', \@_),
			schema => {
				zoom => { optional => 1, type => 'integer', min => $ZOOM_MIN, max => $ZOOM_MAX },
			},
		});
		$self->{'zoom'} = $params->{'zoom'} if defined($params->{'zoom'});
	}

	return $self->{'zoom'};
}

=head2 onload_render

Render the map and return a two-element list suitable for embedding in HTML.

    my ($head_html, $body_html) = $map->onload_render();

C<$head_html> contains the Leaflet CSS, JavaScript, and plugin assets.
Place it inside C<< <head>...</head> >>.

C<$body_html> contains the search box (unless C<< search => 0 >>), control
buttons, map C<< <div> >>, and the initialisation C<< <script> >>.
Place it inside C<< <body>...</body> >> where the map should appear.

The rendered page provides:

=over 4

=item * A Nominatim-powered search box that adds temporary markers.
Left out when C<< search => 0 >>.

=item * A "Clear search markers" button that removes those temporary markers,
leaving static markers (added via C<add_marker>) intact.
Left out when C<< search => 0 >>.

=item * A "Reset Map" button that returns the view to the initial centre and zoom,
or to every marker when C<< fit => 1 >>.

=item * A scale bar, when C<< scale => 1 >>.

=item * A key, when C<legend> has entries, that lists only the groups in view.

=back

Values that reach the object without going through C<new()>'s checks (from a
config file or a clone) are checked again here.  A C<zoom> that is not an
integer from 0 to 19 is replaced by 12, and a C<width> or C<height> that is
not a CSS length (such as C<600px>, C<100%> or C<auto>) is replaced by the
default.  A C<max_zoom> that is not an integer from 0 to 28 is ignored.  Each
replacement gives a warning.

=head3 API SPECIFICATION

=head4 INPUT

  (none - uses object state)

=head4 OUTPUT

  { type => list, elements => [string, string] }

=head3 MESSAGES

  | Message                                          | Meaning / Resolution                        |
  |--------------------------------------------------|---------------------------------------------|
  | No map data provided                             | No markers, circle markers, GeoJSON, heatmap, GPX, or choropleth added yet |
  | center() must be called when no point markers are provided | Non-marker-only render needs explicit centre |
  | Skipping invalid coordinate: (LAT, LON)          | Warning: a marker is not numeric or out of range; it is left off the map |
  | onload_render: invalid nonce                     | nonce from a config file or clone is not base64 or base64url |
  | onload_render: invalid zoom 'Z', using 12        | Warning: zoom from a config file or clone is out of range |
  | onload_render: invalid max_zoom 'Z', ignoring it | Warning: max_zoom from a config file or clone is not an integer from 0 to 28 |
  | onload_render: invalid width 'W', using 600px    | Warning: width is not a CSS length |
  | onload_render: invalid height 'H', using 400px   | Warning: height is not a CSS length |
  | onload_render: invalid legend_position 'P', using topright | Warning: legend_position from a config file or clone is not a corner |
  | onload_render: legend entry N: ...; leaving it out of the key | Warning: a legend entry from a config file or clone is unusable |
  | onload_render: legend must be an arrayref; leaving it out of the key | Warning: legend from a config file or clone is not an arrayref; no key is drawn |
  | _fetch_coordinates: failed to decode Nominatim response: ERROR | Warning: Nominatim returned something that is not JSON; the marker is skipped |
  | _fetch_coordinates: unrecognised geocoder result type: TYPE | Warning: the injected geocoder returned an unknown type; the marker is skipped |

=head3 EXAMPLES

    # Minimal: one marker, embed in a CGI response
    use HTML::OSM;
    my $map = HTML::OSM->new(zoom => 12);
    $map->add_marker([51.5074, -0.1278], html => 'London');
    my ($head, $body) = $map->onload_render();
    print "Content-Type: text/html\n\n";
    print "<html><head>$head</head><body>$body</body></html>\n";

    # Mixed layers: markers + GeoJSON, explicit center
    $map->center([51.5, -0.1]);
    $map->add_geojson(\%borough_data, popup => 'name', style => { color => '#333' });
    $map->add_marker([51.5074, -0.1278], html => 'City of London');
    my ($head_html, $body_html) = $map->onload_render();

    # Template Toolkit integration
    $tt->process('map.tt', {
        map_head => scalar(($map->onload_render())[0]),
        map_body => scalar(($map->onload_render())[1]),
    });

=head3 PSEUDOCODE

  1. Gather all data layers; croak if none populated.
  2. Geocode/validate each coordinate tuple; discard invalids with a warning.
     A tuple with no coordinates and no address is discarded.
     Check circle markers the same way.
     Re-check zoom, max_zoom, width and height; fall back with a warning.
  3. Determine map centre: caller-supplied > computed midpoint of the bounds
     of the pin and circle markers.  With fit and no caller centre, also
     fit the view to those bounds, at most at zoom, on load and on reset.
     Croak if neither is available.
  4. Build <head>: Leaflet CSS + JS; inject cluster/heatmap/GPX plugin assets
     only when the corresponding layer type is present.
  5. Build <body>: search box and clear-search button (when search is on),
     reset button, map <div>.
  6. Initialise Leaflet map, tile layer (with maxZoom when max_zoom is set),
     and the searchMarkers array when search is on.
  7. Emit JS for each pin and circle marker (via one clusterGroup when
     cluster is set), then the scale bar when scale is set, then the key
     when legend has entries: its entries, the groups and where each
     grouped marker is, redrawn on every moveend.
  8. Emit JS for each GeoJSON, heatmap, GPX, and choropleth layer.
  9. Attach event listeners: reset-view, and when search is on,
     clear-search-markers and search-on-Enter.
  10. Return ($head, $body).

=cut

sub onload_render
{
	my $self = shift;

	my $height            = _css_length('height', $self->{'height'}, $DEFAULT_HEIGHT);
	my $width             = _css_length('width',  $self->{'width'},  $DEFAULT_WIDTH);
	my $zoom              = $self->{'zoom'};
	my $coordinates       = $self->{coordinates}        || [];
	my $geojson_layers    = $self->{geojson}             || [];
	my $heatmap_layers    = $self->{heatmap_layers}      || [];
	my $gpx_tracks        = $self->{gpx_tracks}          || [];
	my $choropleth_layers = $self->{choropleth_layers}   || [];
	my $circle_markers    = $self->{circle_markers}      || [];

	unless(@$coordinates || @$geojson_layers || @$heatmap_layers
	                     || @$gpx_tracks     || @$choropleth_layers
	                     || @$circle_markers) {
		$self->{logger}->error('No map data provided') if $self->{logger};
		croak 'No map data provided';
	}

	# A nonce from a config file or a clone skipped new()'s check, and is
	# written into an attribute.
	my $nonce_attr = '';
	if(defined(my $nonce = $self->{'nonce'})) {
		croak 'onload_render: invalid nonce' if ref($nonce) || $nonce !~ $NONCE_RE;
		$nonce_attr = qq{ nonce="$nonce"};
	}

	# Config-file and clone values skip new()'s schema, so check zoom again
	# before it is put into the JavaScript.
	if(!defined($zoom) || $zoom !~ /\A[0-9]+\z/ || $zoom < $ZOOM_MIN || $zoom > $ZOOM_MAX) {
		carp sprintf("onload_render: invalid zoom '%s', using %d", $zoom // 'undef', $DEFAULT_ZOOM);
		$zoom = $DEFAULT_ZOOM;
	}

	# Geocode address strings; validate and discard bad numeric pairs.
	my @valid_coordinates;
	for my $coord (@$coordinates) {
		my ($lat, $lon, $label, $icon_url, $group) = @$coord;
		if(!defined $lat || !defined $lon) {
			# No coordinates and no address: nothing to look up
			next unless defined($label) && length($label);
			($lat, $lon) = $self->_fetch_coordinates($label);
		}
		# Validate ALL coordinates here — including geocoder-returned ones.
		# A compromised geocoder or Nominatim response could return a crafted
		# lat/lon string that would inject JS if embedded without validation.
		next unless defined($lat) && defined($lon);
		($lat, $lon) = (_num_str($lat), _num_str($lon));
		next unless _validate($lat, $lon);
		push @valid_coordinates, [$lat, $lon, $label, $icon_url, _group_value($group)];
	}

	# add_circle_marker checked these, but a clone can bring in anything
	my @valid_circles;
	for my $circle (@$circle_markers) {
		my ($lat, $lon, $label, $radius, $colour, $group) = @$circle;
		next unless defined($lat) && defined($lon);
		($lat, $lon) = (_num_str($lat), _num_str($lon));
		next unless _validate($lat, $lon);
		$radius = _positive_number($radius, $DEFAULT_CIRCLE_RADIUS);
		$colour = $DEFAULT_CIRCLE_COLOUR unless defined($colour) && !ref($colour) && $colour =~ $HEX_COLOUR;
		push @valid_circles, [$lat, $lon, $label, $radius, lc($colour), _group_value($group)];
	}

	# Only an integer in Leaflet's range is put into the tile layer options
	my $max_zoom = $self->{'max_zoom'};
	if(defined($max_zoom) && ($max_zoom !~ /\A[0-9]+\z/ || $max_zoom > $MAX_ZOOM_LIMIT)) {
		carp "onload_render: invalid max_zoom '$max_zoom', ignoring it";
		undef $max_zoom;
	}
	my $max_zoom_js = defined($max_zoom) ? ",\n\t\t\t\tmaxZoom: $max_zoom" : '';

	# A config file can give the words 'false', 'no' or 'off'
	my $search = $self->{'search'};
	$search = 0 if defined($search) && $search =~ /\A(?:false|no|off)\z/i;

	# The scale bar and the key, checked again like the rest
	my $scale = $self->{'scale'};
	$scale = 0 if defined($scale) && $scale =~ /\A(?:false|no|off)\z/i;
	my @legend = defined($self->{'legend'}) ? _legend_entries($self->{'legend'}) : ();
	my $legend_position = $self->{'legend_position'} // $DEFAULT_LEGEND_POSITION;
	unless(!ref($legend_position) && grep { $_ eq $legend_position } @LEGEND_POSITIONS) {
		carp "onload_render: invalid legend_position '$legend_position', using $DEFAULT_LEGEND_POSITION";
		$legend_position = $DEFAULT_LEGEND_POSITION;
	}

	# fit => 1 opens the map on every marker rather than at zoom around their
	# midpoint; a centre the caller set wins over it
	my $fit = $self->{'fit'};
	$fit = 0 if defined($fit) && $fit =~ /\A(?:false|no|off)\z/i;
	my $fit_js;

	# Determine map centre: caller-set wins; else compute from marker bounds.
	my ($center_lat, $center_lon);
	if($self->{'center'}) {
		($center_lat, $center_lon) = @{$self->{'center'}};
	} elsif(@valid_coordinates || @valid_circles) {
		my ($min_lat, $min_lon, $max_lat, $max_lon) = (90, 180, -90, -180);
		for my $c (@valid_coordinates, @valid_circles) {
			# Convert with _num_val: some perls read '51.5074' as 51 under de_DE
			my ($lat, $lon) = (_num_val($c->[0]), _num_val($c->[1]));
			$min_lat = $lat if $lat < $min_lat;
			$max_lat = $lat if $lat > $max_lat;
			$min_lon = $lon if $lon < $min_lon;
			$max_lon = $lon if $lon > $max_lon;
		}
		$center_lat = ($min_lat + $max_lat) / 2;
		$center_lon = ($min_lon + $max_lon) / 2;
		# The zoom is the most it may zoom in, so one marker is not shown
		# at street level
		if($fit) {
			my ($south, $west, $north, $east) = map { _num_str($_) } ($min_lat, $min_lon, $max_lat, $max_lon);
			$fit_js = "map.fitBounds([[$south, $west], [$north, $east]], { padding: [30, 30], maxZoom: $zoom });";
		}
	} else {
		croak 'center() must be called when no point markers are provided';
	}
	# The midpoint is a new number, so it needs the same treatment as markers
	($center_lat, $center_lon) = (_num_str($center_lat), _num_str($center_lon));

	# --- <head> ---
	my %url = map { $_ => _html_attr($self->{$_}) }
		qw(css_url js_url cluster_css_url cluster_default_css_url cluster_js_url heatmap_js_url gpx_js_url);
	my $head = qq{
		<link rel="stylesheet" href="$url{css_url}" />
		<script$nonce_attr src="$url{js_url}"></script>
	};

	if($self->{cluster}) {
		$head .= qq{
		<link rel="stylesheet" href="$url{cluster_css_url}" />
		<link rel="stylesheet" href="$url{cluster_default_css_url}" />
		<script$nonce_attr src="$url{cluster_js_url}"></script>
		};
	}
	$head .= qq{\t\t<script$nonce_attr src="$url{heatmap_js_url}"></script>\n} if @$heatmap_layers;
	$head .= qq{\t\t<script$nonce_attr src="$url{gpx_js_url}"></script>\n}     if @$gpx_tracks;

	if($search) {
		$head .= qq{
		<style>
			#map { width: $width; height: $height; }
			#search-box { margin: 10px; padding: 5px; }
			#reset-button, #clear-search-button { margin: 10px; padding: 5px; cursor: pointer; }
		</style>
		};
	} else {
		$head .= qq{
		<style>
			#map { width: $width; height: $height; }
			#reset-button { margin: 10px; padding: 5px; cursor: pointer; }
		</style>
		};
	}

	# --- <body> ---
	my $tile_url         = _js_string($self->{tile_url});
	my $tile_attribution = _js_string($self->{tile_attribution});
	my $body = '';
	if($search) {
		$body .= qq{
		<input type="text" id="search-box" placeholder="Enter location">
		<button id="clear-search-button">Clear search markers</button>};
	}
	$body .= qq{
		<button id="reset-button">Reset Map</button>
		<div id="map"></div>
		<script$nonce_attr>
			var map = L.map('map').setView([$center_lat, $center_lon], $zoom);
			L.tileLayer('$tile_url', {
				attribution: '$tile_attribution'$max_zoom_js
			}).addTo(map);
	};
	$body .= _one_world_js();
	$body .= "\t\t\t$fit_js\n" if $fit_js;
	$body .= "\n\t\t\tvar searchMarkers = [];\n" if $search;

	# Point and circle markers — optionally grouped into one cluster layer.
	my $clustered = $self->{cluster} && (@valid_coordinates || @valid_circles);
	$body .= "\t\t\tvar clusterGroup = L.markerClusterGroup();\n" if $clustered;
	if(@valid_coordinates) {

		for my $coord (@valid_coordinates) {
			my ($lat, $lon, $label, $icon_url) = @$coord;
			my $js_label = _js_string($label);
			if($icon_url) {
				my $js_icon = _js_string($icon_url);
				my $add_cmd = $self->{cluster}
					? 'clusterGroup.addLayer(m);'
					: 'm.addTo(map);';
				$body .= qq{
			(function() {
				var icon = L.icon({ iconUrl: '$js_icon', iconAnchor: [16,32], popupAnchor: [0,-32] });
				var m = L.marker([$lat, $lon], { icon: icon }).bindPopup('$js_label');
				$add_cmd
			})();
				};
			} elsif($self->{cluster}) {
				$body .= "\t\t\tclusterGroup.addLayer(L.marker([$lat, $lon]).bindPopup('$js_label'));\n";
			} else {
				$body .= "\t\t\tL.marker([$lat, $lon]).addTo(map).bindPopup('$js_label');\n";
			}
		}
	}

	for my $circle (@valid_circles) {
		my ($lat, $lon, $label, $radius, $colour) = @$circle;
		my $popup = (defined($label) && length($label))
			? ".bindPopup('" . _js_string($label) . "')"
			: '';
		my $circle_js = "L.circleMarker([$lat, $lon], { radius: $radius, color: '$colour', fillColor: '$colour', fillOpacity: 0.7 })$popup";
		if($self->{cluster}) {
			$body .= "\t\t\tclusterGroup.addLayer($circle_js);\n";
		} else {
			$body .= "\t\t\t$circle_js.addTo(map);\n";
		}
	}

	$body .= "\t\t\tmap.addLayer(clusterGroup);\n" if $clustered;

	# Leaflet's scale bar redraws itself as the map moves and zooms
	$body .= "\t\t\tL.control.scale().addTo(map);\n" if $scale;

	# The key lists what is in view, so it needs where each grouped marker is
	if(@legend) {
		my @points = (
			(map { [ @{$_}[0, 1, 4] ] } @valid_coordinates),
			(map { [ @{$_}[0, 1, 5] ] } @valid_circles),
		);
		$body .= $self->_legend_js(\@legend, $legend_position, \@points, _layers_shown($geojson_layers));
	}

	# GeoJSON layers.
	$body .= _geojson_js($geojson_layers);

	# Heatmap layers.
	for my $layer (@$heatmap_layers) {
		my $pts    = _html_json($layer->{points});
		my $opts   = $layer->{opts} || {};
		# Only plain positive numbers reach the JavaScript
		my $radius = _positive_number($opts->{radius}, $DEFAULT_RADIUS);
		my $blur   = _positive_number($opts->{blur},   $DEFAULT_BLUR);
		$body .= "\t\t\tL.heatLayer($pts, { radius: $radius, blur: $blur }).addTo(map);\n";
	}

	# GPX tracks — browser fetches the file; fitBounds called on load.
	for my $url (@$gpx_tracks) {
		my $js_url = _js_string($url);
		$body .= "\t\t\tnew L.GPX('$js_url', { async: true }).on('loaded', function(e){ map.fitBounds(e.target.getBounds()); }).addTo(map);\n";
	}

	# Choropleth layers — colours are pre-baked; no browser-side scale maths.
	for my $layer (@$choropleth_layers) {
		my $fc_json     = _html_json({ type => 'FeatureCollection', features => $layer->{features} });
		my $colors_json = _html_json($layer->{colors});
		my $values_json = _html_json($layer->{values});
		my $js_key      = _js_string($layer->{key});
		$body .= qq{
			(function() {
				var choroplethColors = $colors_json;
				var choroplethValues = $values_json;
				L.geoJSON($fc_json, {
					style: function(f) {
						var k = f.properties && f.properties['$js_key'];
						return { fillColor: choroplethColors[k] || '#cccccc',
						         weight: 2, opacity: 1, color: 'white',
						         dashArray: '3', fillOpacity: 0.7 };
					},
					onEachFeature: function(f, l) {
						var k = f.properties && f.properties['$js_key'];
						if(k && choroplethValues[k] !== undefined) {
							l.bindPopup(k + ': ' + choroplethValues[k]);
						}
					}
				}).addTo(map);
			})();
		};
	}

	# Event handlers.
	$body .= qq{
			document.getElementById('reset-button').addEventListener('click', function() {
				${\ ($fit_js // "map.setView([$center_lat, $center_lon], $zoom);") }
			});
	};

	if($search) {
		$body .= qq{
			document.getElementById('clear-search-button').addEventListener('click', function() {
				searchMarkers.forEach(function(m) { map.removeLayer(m); });
				searchMarkers = [];
			});

			document.getElementById('search-box').addEventListener('keyup', function(event) {
				if(event.key === 'Enter') {
					var query = event.target.value.trim();
					if(!query) { alert('Please enter a valid location.'); return; }
					fetch('https://nominatim.openstreetmap.org/search?format=json&q=' + encodeURIComponent(query))
					.then(function(r) { return r.json(); })
					.then(function(data) {
						if(data.length > 0) {
							var lat = data[0].lat, lon = data[0].lon;
							map.setView([lat, lon], 14);
							searchMarkers.push(L.marker([lat, lon]).addTo(map).bindPopup(query).openPopup());
						} else {
							alert('No results found. Try a different location.');
						}
					})
					.catch(function(err) {
						console.error('Search error:', err);
						alert('Failed to fetch location. Please check your internet connection.');
					});
				}
			});
		};
	}
	$body .= "\t\t</script>\n";

	return ($head, $body);
}

# _point_args: Split a marker method's arguments into a point and options,
#          and resolve the point to coordinates.
# Purpose: add_marker and add_circle_marker take the same kinds of point.
# Entry:   $self, $caller (method name for messages), then the caller's @_.
# Exit:    ($lat, $lon, \%params) with dot-decimal, range-checked coordinates;
#          (undef, undef, \%params) when the point cannot be used.
# Side Effects: May call the geocoder; croaks on an unknown point type; _validate carps.
sub _point_args
{
	my ($self, $caller, @args) = @_;
	my ($params, $point);

	if(ref($args[0]) eq 'ARRAY') {
		$point  = shift @args;
		$params = Params::Get::get_params(undef, \@args) || {};
		# Single-element arrayref is a wrapped address string
		$point  = $point->[0] if scalar(@{$point}) == 1;
	} elsif(blessed($args[0]) && $args[0]->can('latitude')) {
		# Geo object as first positional arg: extract before Params::Get sees it,
		# otherwise Params::Get mistakes the blessed hashref for the params hash.
		$point  = shift @args;
		$params = Params::Get::get_params(undef, \@args) || {};
	} elsif(defined($args[0]) && !ref($args[0]) && scalar(@args) % 2 != 0) {
		# Plain string as first positional arg, optionally followed by key-value pairs.
		# An odd total count signals a leading positional; even count means all key-value.
		$point  = shift @args;
		$params = Params::Get::get_params(undef, \@args) || {};
	} else {
		$params = Params::Get::get_params('point', @args);
		$point  = $params->{'point'};
	}
	$params ||= {};

	my ($lat, $lon);

	if(ref($point) eq 'ARRAY') {
		return (undef, undef, $params) if scalar(@{$point}) != 2;
		($lat, $lon) = @{$point};
	} elsif(!ref($point)) {
		# An empty or missing address cannot be resolved
		return (undef, undef, $params) unless defined($point) && length($point);
		($lat, $lon) = $self->_fetch_coordinates($point);
	} elsif($point->can('latitude')) {
		($lat, $lon) = ($point->latitude(), $point->longitude());
	} else {
		my $msg = "$caller(): unknown point type: " . ref($point);
		$self->{logger}->error($msg) if $self->{logger};
		croak $msg;
	}

	return (undef, undef, $params) unless defined($lat) && defined($lon);

	# Store the text form with a '.' decimal point, whatever the locale
	($lat, $lon) = (_num_str($lat), _num_str($lon));
	return (undef, undef, $params) unless _validate($lat, $lon);

	return ($lat, $lon, $params);
}

# _group_arg: Read a marker method's group option.
# Purpose: add_marker and add_circle_marker both take group, the name of the
#          key entry a marker belongs to.
# Entry:   $self, $caller (method name for messages), \%params.
# Exit:    The group as a string, or undef when none was given.
# Side Effects: Croaks (and logs) when group is a reference.
sub _group_arg
{
	my ($self, $caller, $params) = @_;

	my $group = $params->{'group'};
	return undef unless defined($group);
	if(ref($group)) {
		my $msg = "$caller(): group must be a string";
		$self->{logger}->error($msg) if $self->{logger};
		croak $msg;
	}
	return "$group";
}

# _group_value: A stored marker's group, as onload_render() embeds it.
# Purpose: A clone can bring in anything, so a group that is not a plain
#          value is dropped rather than embedded.
# Entry:   Any scalar.
# Exit:    A string, or undef.
sub _group_value
{
	my $group = shift;

	return (defined($group) && !ref($group)) ? "$group" : undef;
}

# _legend_entries: Check the entries of the key.
# Purpose: new() reports a bad entry where it was made; onload_render() sees
#          values from a config file or a clone too, so it skips them instead.
# Entry:   $entries (the legend option); $caller, given only by new(), makes
#          a bad entry croak.
# Exit:    A list of hashrefs { label, colour, radius?, group? }, colour a
#          lower-case hex string and radius from _positive_number.
# Side Effects: Croaks when $caller is given, else carps, for each bad entry.
sub _legend_entries
{
	my ($entries, $caller) = @_;

	my $fail = sub {
		my $msg = shift;
		croak "$caller: $msg" if defined($caller);
		carp "onload_render: $msg; leaving it out of the key";
		return;
	};

	if(ref($entries) ne 'ARRAY') {
		$fail->('legend must be an arrayref');
		return ();
	}

	my @checked;
	for my $n (1 .. scalar(@{$entries})) {
		my $entry = $entries->[$n - 1];
		if(ref($entry) ne 'HASH') {
			$fail->("legend entry $n is not a hashref");
			next;
		}
		my ($label, $colour, $radius, $group) = @{$entry}{qw(label colour radius group)};
		if(!defined($label) || ref($label) || !length($label)) {
			$fail->("legend entry $n: label is required");
			next;
		}
		$colour //= $DEFAULT_CIRCLE_COLOUR;
		if(ref($colour) || $colour !~ $HEX_COLOUR) {
			$fail->("legend entry $n: invalid colour: $colour");
			next;
		}
		my %out = (label => "$label", colour => lc($colour));
		if(defined($radius)) {
			my $checked = _positive_number($radius, undef);
			if(!defined($checked)) {
				$fail->("legend entry $n: radius must be a positive number");
				next;
			}
			$out{'radius'} = $checked;
		}
		if(defined($group)) {
			if(ref($group)) {
				$fail->("legend entry $n: group must be a string");
				next;
			}
			$out{'group'} = "$group";
		}
		if(defined(my $layer = $entry->{unless_layer})) {
			if(ref($layer) || !length($layer)) {
				$fail->("legend entry $n: unless_layer must be a layer's name");
				next;
			}
			$out{'unless_layer'} = "$layer";
		}
		push @checked, \%out;
	}
	return @checked;
}

# _layers_shown: The names of the GeoJSON layers drawn when the map opens.
# Purpose: The marker key leaves out an entry while its unless_layer is
#          shown, so it must know which are shown before any checkbox is used.
# Entry:   The GeoJSON layers, as add_geojson stored them.
# Exit:    An arrayref of names, as _geojson_js decides them: a named layer
#          is shown unless every layer of that name has show off.
# Side effects: none.
sub _layers_shown
{
	my $layers = shift;

	my %shown;
	for my $layer (@{ $layers // [] }) {
		my $opts = $layer->{opts} || {};
		my $name = $opts->{name};
		next if !defined($name) || ref($name) || !length($name);
		my $show = $opts->{show};
		$shown{$name} = 1 if !defined($show) || ($show && $show !~ /\A(?:false|no|off)\z/i);
	}
	return [ sort keys %shown ];
}

# _legend_js: The script that draws the key and keeps it to what is in view.
# Purpose: An entry with a group is listed only while a marker of that group
#          is inside the map's bounds, so the key follows the reader's zoom
#          and pan.  Markers inside a cluster count: the check is on where a
#          marker is, not on whether Leaflet is drawing it on its own.
# Entry:   $self; \@entries from _legend_entries; $position (a Leaflet
#          corner, already checked); \@points of [lat, lon, group] with
#          validated coordinates.
# Exit:    JavaScript for inside the map's <script> block.  Every text reaches
#          the page through textContent, never as markup.
sub _legend_js
{
	my ($self, $entries, $position, $points, $shown) = @_;

	# An entry may wait on a layer being hidden.  The layer control reports a
	# layer by its label, which is the name escaped as HTML, so that is what
	# the script compares; the entries are copied, not changed.
	$entries = [ map {
		defined($_->{unless_layer}) ? { %{$_}, unless_layer => _html_attr($_->{unless_layer}) } : $_
	} @{$entries} ];
	my $shown_json = _html_json({ map { _html_attr($_) => \1 } @{ $shown // [] } });

	# Groups are numbered, so each marker adds two numbers and an index
	my (%index, @groups);
	my @point_js;
	for my $p (@{$points}) {
		my ($lat, $lon, $group) = @{$p};
		next unless defined($group);
		$index{$group} //= do { push @groups, $group; $#groups };
		push @point_js, "[$lat,$lon,$index{$group}]";
	}

	my $entries_json = _html_json($entries);
	my $groups_json  = _html_json(\@groups);
	my $points_js    = join(',', @point_js);
	my $title        = _js_string($self->{'legend_title'});
	my $empty        = _js_string($self->{'legend_empty'} // $DEFAULT_LEGEND_EMPTY);

	return qq{
			(function() {
				var legendEntries = $entries_json;
				var legendGroups = $groups_json;
				var legendPoints = [$points_js];
				var legendTitle = '$title';
				var legendEmpty = '$empty';
				var layerShown = $shown_json;
				var legend = L.control({ position: '$position' });
				legend.onAdd = function() {
					var div = L.DomUtil.create('div', 'html-osm-legend');
					div.style.cssText = 'background: rgba(255,255,255,0.9); color: #222; padding: 6px 8px; border-radius: 4px; box-shadow: 0 1px 4px rgba(0,0,0,0.3); font: 12px/1.5 sans-serif; max-height: 40vh; overflow-y: auto;';
					L.DomEvent.disableClickPropagation(div);
					L.DomEvent.disableScrollPropagation(div);
					return div;
				};
				legend.addTo(map);
				function drawLegend() {
					var div = legend.getContainer();
					var bounds = map.getBounds();
					var inView = {};
					legendPoints.forEach(function(p) {
						if(bounds.contains(L.latLng(p[0], p[1]))) { inView[legendGroups[p[2]]] = true; }
					});
					while(div.firstChild) { div.removeChild(div.firstChild); }
					if(legendTitle.length) {
						var title = document.createElement('strong');
						title.style.display = 'block';
						title.textContent = legendTitle;
						div.appendChild(title);
					}
					var shown = 0;
					var waiting = 0;
					legendEntries.forEach(function(e) {
						if(e.unless_layer !== undefined && layerShown[e.unless_layer]) { waiting++; return; }
						if(e.group !== undefined && !inView[e.group]) { return; }
						var row = document.createElement('div');
						row.className = 'html-osm-legend-entry';
						var size = e.radius ? Math.min(2 * e.radius, 2 * $LEGEND_SWATCH_MAX) : 12;
						var swatch = document.createElement('span');
						swatch.style.cssText = 'display: inline-block; vertical-align: middle; margin-right: 6px; border-radius: 50%; opacity: 0.85;';
						swatch.style.width = size + 'px';
						swatch.style.height = size + 'px';
						swatch.style.background = e.colour;
						swatch.style.border = '1px solid ' + e.colour;
						row.appendChild(swatch);
						row.appendChild(document.createTextNode(e.label));
						div.appendChild(row);
						shown++;
					});
					// Every entry stood in for by a layer's own key: no key here
					div.style.display = (waiting && waiting === legendEntries.length) ? 'none' : '';
					if(!shown) {
						var none = document.createElement('em');
						none.textContent = legendEmpty;
						div.appendChild(none);
					}
				}
				drawLegend();
				map.on('moveend', drawLegend);
				map.on('overlayadd', function(e) { layerShown[e.name] = true; drawLegend(); });
				map.on('overlayremove', function(e) { layerShown[e.name] = false; drawLegend(); });
			})();
};
}

# _fetch_coordinates: Resolve a place-name string to a (lat, lon) pair.
# Purpose: Centralise all geocoding logic — try the injected geocoder first,
#          fall back to a direct Nominatim HTTP call with caching and rate-limiting.
# Entry:   $self, $location (non-empty string).
# Exit:    ($lat, $lon) strings on success; (undef, undef) on failure.
# Side Effects: May sleep to honour min_interval; writes to $self->{cache}.
sub _fetch_coordinates
{
	my ($self, $location) = @_;

	croak 'address not given to _fetch_coordinates' unless $location;

	# Prefer an injected geocoder (e.g. Geo::Coder::List) to avoid HTTP.
	if(my $geocoder = $self->{'geocoder'}) {
		my $rc = $geocoder->geocode($location);
		return (undef, undef) unless defined $rc;

		if(blessed($rc) && $rc->can('latitude')) {
			return ($rc->latitude(), $rc->longitude());
		}
		if(ref($rc) eq 'HASH') {
			return ($rc->{lat}, $rc->{lon})
				if defined($rc->{lat}) && defined($rc->{lon});
			return ($rc->{geometry}{location}{lat}, $rc->{geometry}{location}{lng})
				if defined($rc->{geometry}{location}{lat});
		}
		# Some geocoders return a flat [lat, lon] arrayref
		return @{$rc} if ref($rc) eq 'ARRAY';

		# Unrecognised return type — treat as failure
		carp '_fetch_coordinates: unrecognised geocoder result type: ' . ref($rc);
		return (undef, undef);
	}

	# Direct Nominatim path: apply caching and rate-limiting.
	my $cache_key = 'osm:' . uri_escape_utf8($location);
	if(my $cached = $self->{cache}->get($cache_key)) {
		return ($cached->{lat}, $cached->{lon});
	}

	# Honour the minimum interval between outbound requests.
	my $elapsed = time() - $self->{last_request};
	if($elapsed < $self->{min_interval}) {
		Time::HiRes::sleep($self->{min_interval} - $elapsed);
	}

	# Configure only a UA we create; a caller's UA is used as supplied
	my $ua = $self->{'ua'};
	if(!$ua) {
		$ua = LWP::UserAgent->new(agent => __PACKAGE__ . "/$VERSION");
		$ua->default_header(accept_encoding => 'gzip,deflate');
		$ua->env_proxy(1);
	}

	my $url = 'https://' . $self->{'host'} . '?format=json&q=' . uri_escape_utf8($location);
	$url .= '&email=' . uri_escape_utf8($self->{'email'}) if $self->{'email'};
	my $response = $ua->get($url);
	$self->{'last_request'} = time();

	if($response->is_success()) {
		# eval guard: Nominatim normally returns valid JSON, but a maintenance
		# page or rate-limit response could return HTML with a 200 OK.  Dying
		# inside _fetch_coordinates would bubble uncaught to add_marker / onload_render.
		my $data = eval { decode_json($response->decoded_content()) };
		if($@) {
			carp "_fetch_coordinates: failed to decode Nominatim response: $@";
			return (undef, undef);
		}
		$data = $data->[0] if ref($data) eq 'ARRAY';
		if(ref($data) eq 'HASH' && defined($data->{lat})) {
			$self->{'cache'}->set($cache_key, $data);
			return ($data->{lat}, $data->{lon});
		}
	}

	return (undef, undef);
}

# _validate: Check that a (lat, lon) pair is numeric and within WGS-84 bounds.
# Purpose: Single guard point for all coordinate ingestion; emits a carp when
#          both values are defined but wrong so the caller can log without dying.
# Entry:   ($lat, $lon) — any scalar, including undef.
# Exit:    1 if valid, 0 if not.
# Side Effects: carp when coordinates are defined but out-of-range/non-numeric.
sub _validate
{
	my ($lat, $lon) = map { _num_str($_) } @_;

	# Require at least one digit (rejects empty string — unlike \d* which matches '').
	# Leading-decimal notation (e.g. -.5167) is valid per Changes 0.05.
	# \z (not $) prevents a trailing \n from sneaking through: $ matches before
	# a final newline, which would make "0\n" valid and embed a newline in JS.
	my $numeric = qr/^-?(?:\d+(?:\.\d+)?|\.\d+)\z/;

	# Range checks use _num_val, which does not depend on the locale
	my $ok = defined($lat) && defined($lon)
	      && $lat =~ $numeric && $lon =~ $numeric
	      && _num_val($lat) >= $LAT_MIN && _num_val($lat) <= $LAT_MAX
	      && _num_val($lon) >= $LON_MIN && _num_val($lon) <= $LON_MAX;

	carp(sprintf 'Skipping invalid coordinate: (%s, %s)',
	     $lat // 'undef', $lon // 'undef')
		if !$ok && defined($lat) && defined($lon);

	return $ok ? 1 : 0;
}

# _html_json: Encode data as JSON and make the result safe for embedding in a
# <script> block.  JSON encoders do not escape '/' by default, so a value like
# '</script>' would close the enclosing script tag and allow HTML injection.
# Escaping every '</' as '<\/' prevents this without altering the decoded value.
# Encoding runs under the C numeric locale: some encoders print numbers through
# the C library or Perl's own stringification, and under a locale such as
# de_DE 0.5 could come out as 0,5, which JSON reads as two numbers.
# Entry:   Any Perl data structure accepted by encode_json.
# Exit:    JSON string safe for direct insertion inside a <script> block.
# Side Effects: LC_NUMERIC is switched to 'C' for the encode and then restored.
sub _html_json
{
	my $data = shift;

	my $saved_error  = $@;
	my $saved_locale = setlocale(LC_NUMERIC);
	setlocale(LC_NUMERIC, 'C');
	my $j   = eval { encode_json($data) };
	my $err = $@;
	setlocale(LC_NUMERIC, $saved_locale) if defined($saved_locale);
	die $err unless defined($j);
	$@ = $saved_error;

	$j =~ s|</|<\\/|g;
	return $j;
}

# The JavaScript function that draws a layer's key and shows it while the
# layer is shown: layerKey(layer, key), key as _layer_key returns it.  Every
# text goes in through textContent.  It is written into a function's scope,
# never the page's.
Readonly::Scalar my $LAYER_KEY_JS => <<'JS';
				function layerKey(layer, k) {
					var key = L.control({ position: k.position });
					key.onAdd = function() {
						var div = L.DomUtil.create('div', 'html-osm-legend html-osm-layer-key');
						div.style.cssText = 'background: rgba(255,255,255,0.9); color: #222; padding: 6px 8px; border-radius: 4px; box-shadow: 0 1px 4px rgba(0,0,0,0.3); font: 12px/1.5 sans-serif; max-height: 40vh; overflow-y: auto;';
						L.DomEvent.disableClickPropagation(div);
						L.DomEvent.disableScrollPropagation(div);
						if(k.title) {
							var title = document.createElement('strong');
							title.style.display = 'block';
							title.textContent = k.title;
							div.appendChild(title);
						}
						k.entries.forEach(function(e) {
							var row = document.createElement('div');
							row.className = 'html-osm-legend-entry';
							var swatch = document.createElement('span');
							if(k.shape === 'box') {
								swatch.style.cssText = 'display: inline-block; vertical-align: middle; margin-right: 6px; width: 16px; height: 12px; border: 1px solid rgba(0,0,0,0.35);';
								swatch.style.background = e.colour;
							} else {
								swatch.style.cssText = 'display: inline-block; vertical-align: middle; margin-right: 6px; width: 18px; height: 0;';
								swatch.style.borderTop = '3px solid ' + e.colour;
							}
							row.appendChild(swatch);
							row.appendChild(document.createTextNode(e.label));
							div.appendChild(row);
						});
						return div;
					};
					if(map.hasLayer(layer)) { key.addTo(map); }
					map.on('overlayadd', function(e) { if(e.layer === layer) { key.addTo(map); } });
					map.on('overlayremove', function(e) { if(e.layer === layer) { key.remove(); } });
				}
JS

# The JavaScript functions that draw a banded layer: bandLayer(data, style,
# each, prop) is L.geoJSON(data, ...) with every polygon's outline drawn once
# for each colour in its property prop, every line inside the polygon.  The
# polygon's own line is made invisible: it stays to take clicks and to be the
# shape the others are cut to.  Each colour is a second polygon over it, cut to
# the inside of the first by an SVG clip path, so a line 2*j widths wide shows
# j widths inside the edge; the widest is added first, so each narrower one
# covers all but the innermost width of the one before, and the first colour
# ends up against the edge.  The clip path refers to the first polygon's own
# path element, so it follows the map as it is zoomed.  Leaflet makes a new
# path element each time a layer is put back on the map, hence the 'add'
# handlers.  A colour reaches the page only when it is #rrggbb.  It is written
# into a function's scope, never the page's.
Readonly::Scalar my $BAND_JS => <<'JS';
				function bandInside(base, style, colour, weight) {
					var opts = {};
					for(var k in style) { opts[k] = style[k]; }
					opts.color = colour;
					opts.weight = weight;
					opts.fill = false;
					opts.interactive = false;
					var inner = L.polygon(base.getLatLngs(), opts);
					var id = 'html-osm-band-' + L.stamp(base);
					base.on('add', function() {
						var under = base.getElement && base.getElement();
						if(under && under.ownerSVGElement) {
							under.setAttribute('id', id);
							under.setAttribute('clip-rule', 'evenodd');
						}
					});
					inner.on('add', function() {
						var path = inner.getElement && inner.getElement();
						var svg = path && path.ownerSVGElement;
						if(!svg) { return; }
						var ns = 'http://www.w3.org/2000/svg';
						if(!svg.querySelector('#' + id + '-clip')) {
							var defs = svg.querySelector('defs');
							if(!defs) {
								defs = document.createElementNS(ns, 'defs');
								svg.insertBefore(defs, svg.firstChild);
							}
							var clip = document.createElementNS(ns, 'clipPath');
							clip.setAttribute('id', id + '-clip');
							var use = document.createElementNS(ns, 'use');
							use.setAttribute('href', '#' + id);
							clip.appendChild(use);
							defs.appendChild(clip);
						}
						path.setAttribute('clip-path', 'url(#' + id + '-clip)');
					});
					return inner;
				}
				function bandLayer(data, style, each, prop) {
					var inside = [];
					var width = (style && style.weight) || 3;
					var layer = L.geoJSON(data, { style: style, onEachFeature: function(f, base) {
						if(each) { each(f, base); }
						var list = f.properties && f.properties[prop];
						var cols = Array.isArray(list)
							? list.filter(function(c) { return typeof c === 'string' && /^#[0-9a-fA-F]{6}$/.test(c); }) : [];
						if(!cols.length || !base.setStyle) { return; }
						if(!(base instanceof L.Polygon)) {
							base.setStyle({ color: cols[0] });
							return;
						}
						base.setStyle({ color: cols[0], opacity: 0, weight: 2 * cols.length * width });
						for(var j = cols.length - 1; j >= 0; j--) {
							inside.push(bandInside(base, style || {}, cols[j], 2 * (j + 1) * width));
						}
					} });
					inside.forEach(function(l) { layer.addLayer(l); });
					return layer;
				}
JS

# _geojson_js: The JavaScript that draws the GeoJSON layers, and the layer
#          control when any of them has a name.
# Purpose: Unnamed layers are drawn as before, one statement each.  Named
#          layers are gathered by name into one L.layerGroup per name, in the
#          order the names first appear, so one checkbox shows or hides every
#          layer of that name; a group is on the map at first when any of its
#          layers has show on.
# Entry:   Arrayref of { data, opts } from add_geojson.
# Exit:    JavaScript text ('' when there are no layers).  Named layers are
#          wrapped in a function so their variables stay out of the page's
#          global scope; only 'map' is read from it.
# Notes:   Leaflet sets a control's label with innerHTML, so the name is
#          HTML-escaped before it is made a JavaScript string.  Values from a
#          config file or a clone skip add_geojson's checks, so a name that is
#          not a non-empty string is dropped here, and the layer drawn unnamed.
sub _geojson_js
{
	my $layers = shift;

	my $out = '';
	my (@names, %group_of, %shown, %key_of);
	my $named_bands = 0;	# whether a named layer is banded
	for my $layer (@$layers) {
		my $json     = _html_json($layer->{data});
		my $opts     = $layer->{opts} || {};
		my $style_js = '';
		my $popup_js = '';
		my $each_js  = '';
		if(my $style = $opts->{style}) {
			$style_js = 'style: ' . _html_json($style) . ',';
		}
		if(my $prop = $opts->{popup}) {
			my $js_prop = _js_string($prop);
			$each_js  = "function(f,l){ if(f.properties && f.properties['$js_prop']){ l.bindPopup(String(f.properties['$js_prop'])); } }";
			$popup_js = "onEachFeature: $each_js,";
		}
		my $js = "L.geoJSON($json, { $style_js $popup_js })";
		# A banded layer is drawn by bandLayer, which needs the style and
		# the popup function apart, to give them to its inner lines too
		my $bands = $opts->{bands};
		$bands = undef if ref($bands) || !length($bands // '');
		if(defined $bands) {
			$js = "bandLayer($json, " . ($opts->{style} ? _html_json($opts->{style}) : 'null')
				. ', ' . ($each_js || 'null') . ", '" . _js_string($bands) . "')";
		}

		my $name = $opts->{name};
		my $key  = ref($opts->{key}) eq 'HASH' ? $opts->{key} : undef;
		if(!defined($name) || ref($name) || !length($name)) {
			if($key) {
				# Always drawn, so its key always shows
				$out .= "\t\t\t(function() {\n$LAYER_KEY_JS" . (defined($bands) ? $BAND_JS : '')
					. "\t\t\t\tlayerKey($js.addTo(map), " . _html_json($key) . ");\n\t\t\t})();\n";
			} elsif(defined $bands) {
				# Its functions are kept out of the page's scope
				$out .= "\t\t\t(function() {\n$BAND_JS\t\t\t\t$js.addTo(map);\n\t\t\t})();\n";
			} else {
				$out .= "\t\t\t$js.addTo(map);\n";
			}
			next;
		}
		$key_of{$name} //= $key if $key;
		$named_bands = 1 if defined $bands;
		unless(exists $group_of{$name}) {
			push @names, $name;
			$group_of{$name} = [];
			$shown{$name} = 0;
		}
		push @{$group_of{$name}}, $js;
		my $show = $opts->{show};
		$shown{$name} = 1 if !defined($show) || ($show && $show !~ /\A(?:false|no|off)\z/i);
	}
	return $out unless @names;

	$out .= "\t\t\t(function() {\n\t\t\t\tvar overlays = {};\n\t\t\t\tvar group;\n";
	$out .= $LAYER_KEY_JS if %key_of;
	$out .= $BAND_JS if $named_bands;
	for my $name (@names) {
		my $label = _js_string(_html_attr($name));
		$out .= "\t\t\t\tgroup = L.layerGroup([" . join(', ', @{$group_of{$name}}) . "]);\n";
		$out .= "\t\t\t\tgroup.addTo(map);\n" if $shown{$name};
		$out .= "\t\t\t\toverlays['$label'] = group;\n";
		$out .= "\t\t\t\tlayerKey(group, " . _html_json($key_of{$name}) . ");\n" if $key_of{$name};
	}
	$out .= "\t\t\t\tL.control.layers(null, overlays, { collapsed: false }).addTo(map);\n\t\t\t})();\n";
	return $out;
}

# _layer_key: Check add_geojson's key.
# Purpose: A key is written into the page's script, so only checked text,
#          colours and a known corner may reach it.
# Entry:   The key option.
# Exit:    { entries => [ { label, colour } ], position, title? }, colours in
#          lower case; croaks naming what is wrong.
sub _layer_key
{
	my $key = shift;

	croak 'add_geojson: key must be a hashref' unless ref($key) eq 'HASH';
	my $entries = $key->{entries};
	croak 'add_geojson: key entries must be a non-empty arrayref'
		unless ref($entries) eq 'ARRAY' && @{$entries};

	my @checked;
	for my $n (1 .. scalar(@{$entries})) {
		my $entry = $entries->[$n - 1];
		croak "add_geojson: key entry $n is not a hashref" unless ref($entry) eq 'HASH';
		my ($label, $colour) = @{$entry}{qw(label colour)};
		croak "add_geojson: key entry $n: label is required"
			if !defined($label) || ref($label) || !length($label);
		croak "add_geojson: key entry $n: invalid colour: " . ($colour // 'undef')
			if !defined($colour) || ref($colour) || $colour !~ $HEX_COLOUR;
		push @checked, { label => "$label", colour => lc($colour) };
	}

	my $position = $key->{position} // $DEFAULT_KEY_POSITION;
	croak 'add_geojson: key position must be one of ' . join(', ', @LEGEND_POSITIONS)
		unless !ref($position) && grep { $_ eq $position } @LEGEND_POSITIONS;

	my $shape = $key->{shape} // $KEY_SHAPES[0];
	croak 'add_geojson: key shape must be one of ' . join(', ', @KEY_SHAPES)
		unless !ref($shape) && grep { $_ eq $shape } @KEY_SHAPES;

	my %out = (entries => \@checked, position => $position, shape => $shape);
	if(defined(my $title = $key->{title})) {
		croak 'add_geojson: key title must be text' if ref($title);
		$out{title} = "$title" if length($title);
	}
	return \%out;
}

# _js_string: Escape a Perl string for safe embedding in a JS single-quoted literal.
# Purpose: Prevent JS injection via user-supplied labels, URLs, or property names.
# Entry:   Any scalar (undef becomes '').
# Exit:    Escaped string safe for insertion between JS single quotes.
sub _js_string
{
	my $s = shift // '';
	$s =~ s/\\/\\\\/g;    # escape backslash first to avoid double-escaping
	$s =~ s/'/\\'/g;      # escape our JS string delimiter
	$s =~ s/\r?\n/\\n/g;  # newlines would break the JS string
	$s =~ s/\r/\\r/g;     # a lone carriage return also ends a JS string
	$s =~ s|</|<\\/|g;    # prevent </script> injection
	return $s;
}

# _html_attr: Escape a Perl string for safe embedding in a double-quoted HTML attribute.
# Purpose: Stop a configured CDN URL from closing the attribute or the tag.
# Entry:   Any scalar (undef becomes '').
# Exit:    String with &, <, > and " replaced by entities.
sub _html_attr
{
	my $s = shift // '';
	$s =~ s/&/&amp;/g;    # escape ampersand first to avoid double-escaping
	$s =~ s/</&lt;/g;
	$s =~ s/>/&gt;/g;
	$s =~ s/"/&quot;/g;
	return $s;
}

# _one_world_js: The script that keeps the map to one copy of the world.
#
# The world is 256 * 2**zoom pixels wide, so below the zoom at which it is as
# wide as the map, Leaflet draws it again beside itself: a wide map fitted to
# markers all over the world showed it three and a half times.  The map may not
# zoom out past that zoom, nor be dragged off the world's sides, and both are
# worked out again whenever the map changes size.  The least zoom is a
# fraction, so zooms are not snapped to whole numbers (the buttons still step
# by one).  Leaflet notices only the
# window's resizing, so a ResizeObserver tells it when the map's own box
# changes (a panel or a resizable card), which also redraws the tiles there.
# Runs before any fitBounds, which then keeps to the least zoom.
sub _one_world_js
{
	return <<'JS';
			(function() {
				function oneWorld() {
					var w = map.getSize().x;
					// Exactly as wide as the map: a whole zoom would be up to
					// twice as wide, and cut off both ends of the world.
					var least = w > 0 ? Math.max(0, Math.log(w / 256) / Math.LN2) : 0;
					map.setMinZoom(least);
					if (map.getZoom() < least) map.setZoom(least);
				}
				// Leaflet rounds every zoom to zoomSnap (1), which would turn
				// the least zoom, a fraction, into the next whole one.
				map.options.zoomSnap = 0;
				map.options.maxBoundsViscosity = 1.0;
				map.setMaxBounds([[-85.0511, -180], [85.0511, 180]]);
				oneWorld();
				map.on('resize', oneWorld);
				if (window.ResizeObserver) {
					new ResizeObserver(function() { map.invalidateSize(); }).observe(map.getContainer());
				}
			})();
JS
}

# _css_length: Check a width or height before it is put into the <style> block.
# Purpose: Values from a config file or a clone skip new()'s schema, so a value
#          such as '1px}</style><script>' could otherwise reach the page.
# Entry:   ($name, $value, $default) - name is used only in the warning.
# Exit:    $value when it is a CSS length; otherwise $default.
# Side Effects: carp when a non-empty value is replaced.
sub _css_length
{
	my ($name, $value, $default) = @_;

	return $default unless defined($value) && length($value);
	return $value if $value =~ $CSS_LENGTH;

	carp "onload_render: invalid $name '$value', using $default";
	return $default;
}

# _positive_number: Return $value as text when it is a positive number.
# Purpose: Heatmap options go straight into the JavaScript, so anything that
#          is not a plain number must not reach it.  The check works on the
#          text form so it does not depend on the locale (see _num_val).
# Entry:   ($value, $default).
# Exit:    $value as a dot-decimal string, or $default when $value is missing,
#          not a plain decimal number, <= 0 or >= 1e6.
sub _positive_number
{
	my ($value, $default) = @_;

	return $default unless defined($value) && !ref($value);

	my $str = _num_str($value);
	$str =~ s/\A\s+|\s+\z//g;
	# Plain decimals only: rejects signs, exponents, 'Inf' and 'NaN'
	return $default unless $str =~ /\A(?:[0-9]+(?:\.[0-9]+)?|\.[0-9]+)\z/;

	my $number = _num_val($str);
	return $default unless $number > 0 && $number < 1e6;
	return _num_str($number);
}

# _num_str: Return a number as text with '.' as the decimal point.
# Purpose: Perl should print numbers with a '.' whatever the locale, but some
#          builds (seen with Perl 5.38.0 on macOS) use the LC_NUMERIC decimal
#          point, so 51.5074 prints as '51,5074' under de_DE.  That fails
#          _validate, and in JavaScript '[51,5074, -0,1278]' is four numbers.
# Entry:   Any scalar.
# Exit:    A value Perl holds as a number comes back as text with a '.'
#          decimal point; anything else (strings, undef, refs) is unchanged.
sub _num_str
{
	my $value = shift;

	return $value if !defined($value) || ref($value);

	# Only a value Perl holds as a number can have been printed with a locale
	# decimal point; a string such as '51,5' never gets these flags.
	my $flags = B::svref_2object(\$value)->FLAGS;
	return $value unless $flags & (B::SVf_IOK() | B::SVf_NOK());

	my $str   = "$value";
	my $radix = (localeconv() || {})->{decimal_point};
	$str =~ s/\Q$radix\E/./ if defined($radix) && length($radix) && $radix ne '.';
	$str =~ tr/,/./;    # Perl never groups digits, so a comma can only be a decimal point
	return $str;
}

# _num_val: Convert a decimal string such as '-0.1278' to a number.
# Purpose: The perls that print numbers with the locale's decimal point also
#          read them that way, so under de_DE '51.5074' + 0 is 51.  Building
#          the value from its whole and fractional digit strings uses only
#          integer conversion, which no locale affects.
# Entry:   A number, or a string in the form _validate accepts.
# Exit:    The numeric value.  Anything else falls back to Perl's own conversion.
sub _num_val
{
	my $str = _num_str(shift);

	my ($sign, $whole, $frac) = $str =~ /\A(-?)([0-9]*)(?:\.([0-9]+))?\z/;
	if(!defined($sign) || (!length($whole) && !defined($frac))) {
		no warnings 'numeric';
		return 0 + $str;
	}

	my $value = length($whole) ? 0 + $whole : 0;
	$value += $frac / (10 ** length($frac)) if defined($frac);
	return $sign ? -$value : $value;
}

=head1 LIMITATIONS

=over 4

=item * B<Per-marker removal>: Markers added via C<add_marker()> cannot yet be
removed individually by clicking them.  The "Clear search markers" button only
removes markers added by the in-page Nominatim search box.

=item * B<Clone validation>: The clone path (C<< $obj->new(%overrides) >>)
bypasses the Params::Validate::Strict schema so subclasses and internal callers
can merge arbitrary state.  Callers are responsible for passing valid overrides.

=item * B<Config-file params unvalidated>: Keys injected by
L<Object::Configure> from a config file are not re-run through the schema, so
a malformed config file can introduce invalid types at runtime.
C<onload_render()> checks C<zoom>, C<max_zoom>, C<width> and C<height> again and
HTML-escapes the CDN URLs, so a bad value cannot inject markup into the page.

=item * B<One map per page>: The rendered HTML uses fixed element IDs
(C<map>, C<search-box>, C<clear-search-button> and C<reset-button>), so two
maps on the same page will clash.

=item * B<Clustered circle markers>: With C<< cluster => 1 >>, circle markers
are grouped with the pin markers, so at low zoom levels a cluster count is
shown in place of the circles' sizes.  Leave C<cluster> off for a bubble map
whose sizes should always be visible.

=item * B<Private-method encapsulation>: C<_fetch_coordinates>, C<_validate>,
and C<_js_string> are named with a leading underscore by convention only.
Using L<Sub::Private> in C<enforce> mode would make the contract explicit, but
that module is not yet listed as a dependency to avoid breaking white-box tests
in C<t/mock.t>.

=item * B<Routing>: Turn-by-turn routing (Leaflet Routing Machine / OSRM) is
explicitly out of scope for this module and will not be added here.

=back

=head1 AUTHOR

Nigel Horne, C<< <njh at nigelhorne.com> >>

=head1 BUGS

Please report bugs at L<https://github.com/nigelhorne/HTML-OSM/issues>.

=head1 SEE ALSO

=over 4

=item * L<https://wiki.openstreetmap.org/wiki/API>

=item * L<HTML::GoogleMaps::V3> - the interface this module mirrors for compatibility.

=item * L<https://leafletjs.com/>

=item * L<Configure an Object at Runtime|Object::Configure>

=item * L<Test Dashboard|https://nigelhorne.github.io/HTML-OSM/coverage/>

=back

=head1 SUPPORT

This module is provided as-is without any warranty.

Please report problems and ask questions at
L<https://github.com/nigelhorne/HTML-OSM/issues>.

You can find documentation for this module with the perldoc command.

    perldoc HTML::OSM

You can also look for information at MetaCPAN:
L<https://metacpan.org/dist/HTML-OSM>.

=head2 TODO

Allow per-marker removal via clicking on a marker.

=encoding utf-8

=head1 FORMAL SPECIFICATION

=head2 new

  HTML_OSM
    coordinates     : iseq (ℝ x ℝ x S x S x (S ∪ {∅}))
    zoom            : Z
    cluster         : B
    scale           : B
    legend          : iseq LegendEntry
    legend_position : {topright, topleft, bottomright, bottomleft}
  ----------------------------------------
    ZOOM_MIN <= zoom <= ZOOM_MAX

  LegendEntry
    label  : S | label ≠ ''
    colour : HexColour
    radius : ℝ ∪ {∅} | radius = ∅ ∨ 0 < radius < 10^6
    group  : S ∪ {∅}

  new ≙
    params? : Params
    osm!    : HTML_OSM
  ----------------------------------------
    osm!.zoom     = params?.zoom     ∨ 12
    osm!.cluster  = params?.cluster  ∨ false
    osm!.scale    = params?.scale    ∨ false
    osm!.fit      = params?.fit      ∨ false
    osm!.legend_position = params?.legend_position ∨ topright

=head2 add_marker

  AddMarker
    ΔHTML_OSM
    point? : (ℝ x ℝ) ∪ S ∪ GeoObject
    result! : {0, 1}
  -----------------------------------------
    result! = 1 ⟺ point? resolves to (lat, lon) ∈ ValidCoord
    result! = 1 ⟹ coordinates' = coordinates ⌢ ⟨(lat, lon, label, icon, group)⟩

=head2 add_geojson

  AddGeoJSON
    ΔHTML_OSM
    data?  : GeoJSONStruct ∪ S
    style? : StyleMap ∪ {∅}
    popup? : S ∪ {∅}
    name?  : S ∪ {∅}
    show?  : 𝔹 ∪ {∅}
    key?   : LayerKey ∪ {∅}
  -----------------------------------------
    name? ≠ ∅ ⇒ name? ≠ ""
    key? ≠ ∅ ⇒ #key?.entries ≥ 1 ∧ key?.position ∈ Corner
    geojson' = geojson ⌢ ⟨{data, style, popup, name, show, key}⟩

=head2 add_heatmap

  AddHeatmap
    ΔHTML_OSM
    points? : iseq (ℝ x ℝ x [0,1])
  -----------------------------------------
    heatmap_layers' = heatmap_layers ⌢ ⟨{points, radius, blur}⟩

=head2 add_gpx

  AddGPX
    ΔHTML_OSM
    url? : S | url? ≠ ''
  -----------------------------------------
    gpx_tracks' = gpx_tracks ⌢ ⟨url?⟩

=head2 add_choropleth

  AddChoropleth
    ΔHTML_OSM
    features? : iseq GeoFeature
    values?   : S --> ℝ
    key?      : S
    scale?    : iseq S
  -----------------------------------------
    Let min = min(ran values?), max = max(ran values?) ∪ {min+1}
    ∀ k ∈ dom values? •
      color(k) = scale?[floor((values?(k)-min)/(max-min) * (#scale?-1))]
    choropleth_layers' = choropleth_layers ⌢ ⟨{features, values, colors, key}⟩

=head2 center

  Center
    ΔHTML_OSM
    point? : (ℝ x ℝ) ∪ S ∪ GeoObject
    result! : {0, 1}
  -----------------------------------------
    result! = 1 ⟺ point? resolves to (lat, lon) ∈ ValidCoord
    result! = 1 ⟹ center' = (lat, lon)

=head2 zoom

  Zoom
    ΔHTML_OSM
    zoom? : Z ∪ {∅}
    zoom! : Z
  -----------------------------------------
    zoom? ≠ ∅ ⟹ ZOOM_MIN <= zoom? <= ZOOM_MAX
    zoom! = (zoom? ≠ ∅ ∧ zoom' = zoom?) ∨ zoom

=head2 onload_render

  OnloadRender
    HTML_OSM
    head! : S
    body! : S
  -----------------------------------------
    (#coordinates + #geojson + #heatmap_layers + #gpx_tracks + #choropleth_layers) > 0
    center ≠ ∅  ∨  ∃ valid ∈ coordinates • valid ∈ ValidCoord
    Let InView(b) = { m.group | m ∈ coordinates ∪ circle_markers • (m.lat, m.lon) ∈ b }
    fit ∧ center = ∅ ⟹ the initial view contains every (m.lat, m.lon), at zoom ≤ zoom
    ∀ bounds b reached by a move or zoom •
      listed(b) = ⟨ e ∈ legend | e.group = ∅ ∨ e.group ∈ InView(b) ⟩

=head1 LICENSE AND COPYRIGHT

Copyright 2025-2026 Nigel Horne.

This program is released under the following licence: GPL2
If you use it,
please let me know.

=cut

1;

__END__
