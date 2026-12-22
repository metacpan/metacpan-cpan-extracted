package Database::BI::Controller::Geo;

use strict;
use warnings;

our $VERSION = '0.028.0';

use Mojo::Base 'Database::BI::Controller::Dashboard', -strict, -signatures;

use Carp		qw(croak carp);
use Cwd			qw(realpath);
use List::Util		qw(all min max sum);
use CGI::Info;
use CGI::Lingua;
use Database::BI::I18N ();
use Unicode::Normalize ();
use Database::BI::Tutorial;
use Database::BI::Util;
use Database::BI::Filter ();
use Mojo::File;
use Mojo::JSON		qw(encode_json decode_json from_json to_json);
use Mojo::Parameters;
use Mojo::URL;
use Encode ();
use Mojo::Transaction::HTTP ();
use Database::BI::Alert ();
use Mojo::Util		qw(url_escape encode xml_escape secure_compare);
use Digest::SHA		qw(hmac_sha256_hex);
use Scalar::Util ();
use Database::BI::Password ();
use File::Path		qw(remove_tree);
use File::Spec;
use Fcntl		qw(:flock);
use File::Temp		qw(tempfile tempdir);
use Time::HiRes		();
use Readonly;
use Sub::Protected;

# Shared with the base class by alias: one value, one definition.
our ($MAX_WHOLE_NUMBER_DIGITS, %SCATTER_SCHEMES);
BEGIN {
	no warnings 'once';
	*MAX_WHOLE_NUMBER_DIGITS = \$Database::BI::Controller::Dashboard::MAX_WHOLE_NUMBER_DIGITS;
	*SCATTER_SCHEMES = \%Database::BI::Controller::Dashboard::SCATTER_SCHEMES;
}

Readonly my $DEFAULT_MAP_GEOCODE_MAX => 500;   # new lookups per request (map_geocode_max)

# Places looked up online (OpenStreetMap's Nominatim) per request.  Nominatim
# allows one request a second, so this is roughly the seconds a page can wait
# for it: twenty keeps a page well inside hypnotoad's 50-second heartbeat, and
# script/bi-geocode, which has no page to hold, asks without a limit.
Readonly my $DEFAULT_MAP_GEOCODE_ONLINE_MAX => 20;   # map_geocode_online_max

Readonly my $DEFAULT_MAP_MAX_MARKERS => 2_000; # markers drawn per request (map_max_markers)

Readonly my $DEFAULT_MAP_POPUP_ROWS  => 10;    # rows listed in one marker's popup (map_popup_rows)

Readonly my $DEFAULT_MARKER_COLOR  => '#3388ff'; # Leaflet default blue

# A bubble map's size key: the bubbles' own colour when they have one, and
# this grey when the colour says something else (a colour column)
Readonly my $MAP_SIZE_KEY_COLOR  => '#888888';

Readonly my %NAMED_COLORS          => map { $_ => 1 } qw(
	red orange yellow green teal cyan blue navy purple
	magenta pink brown maroon olive silver gray grey gold lime white black
);

# Categorical palettes for map series colouring, matching the D3 schemes the
# chart pages offer.  The map draws per-marker icons rather than D3 marks, so
# the hexes live here instead of in a template.
Readonly my %CATEGORY_PALETTES => (
	tableau10  => [ '#4e79a7', '#f28e2c', '#e15759', '#76b7b2', '#59a14f',
	                '#edc949', '#af7aa1', '#ff9da7', '#9c755f', '#bab0ab' ],
	category10 => [ '#1f77b4', '#ff7f0e', '#2ca02c', '#d62728', '#9467bd',
	                '#8c564b', '#e377c2', '#7f7f7f', '#bcbd22', '#17becf' ],
	set2       => [ '#66c2a5', '#fc8d62', '#8da0cb', '#e78ac3', '#a6d854',
	                '#ffd92f', '#e5c494', '#b3b3b3' ],
	set3       => [ '#8dd3c7', '#ffffb3', '#bebada', '#fb8072', '#80b1d3',
	                '#fdb462', '#b3de69', '#fccde5', '#d9d9d9', '#bc80bd',
	                '#ccebc5', '#ffed6f' ],
	paired     => [ '#a6cee3', '#1f78b4', '#b2df8a', '#33a02c', '#fb9a99',
	                '#e31a1c', '#fdbf6f', '#ff7f00', '#cab2d6', '#6a3d9a',
	                '#ffff99', '#b15928' ],
);

# add_circle_marker() accepts only hex colours, while the icon path also takes
# the named colours _parse_color() allows.  Map the names once, here.
Readonly my %NAMED_COLOR_HEX => (
	red     => '#ff0000', orange  => '#ffa500', yellow  => '#ffff00',
	green   => '#008000', teal    => '#008080', cyan    => '#00ffff',
	blue    => '#0000ff', navy    => '#000080', purple  => '#800080',
	magenta => '#ff00ff', pink    => '#ffc0cb', brown   => '#a52a2a',
	maroon  => '#800000', olive   => '#808000', silver  => '#c0c0c0',
	gray    => '#808080', grey    => '#808080', gold    => '#ffd700',
	lime    => '#00ff00', white   => '#ffffff', black   => '#000000',
);

# geo_save: POST /geo/save?l=<spec>&col=<col>&kind=lat|lon|location|location_suffix[&replace=1][&loc_text=<text>]
# location_suffix is the column whose cells follow the place's, after ", "
# (a country after an address).  loc_text= is the text the map adds to the end
# of each place ("Virginia, USA"); it is not a column, so it is kept beside
# them, as geo.<spec>.loc_text, and replace=1 forgets it too.
# col= and kind= may repeat, in pairs, so a latitude and a longitude are saved
# in one request.  replace=1 forgets the spec's saved columns first: the map
# panel's "Remember" sends it, so a new choice replaces the old one rather than
# leaving, say, a place-name column beside the latitude chosen after it.
sub geo_save ($self) {
	my $lock = $self->_models_lock;	# read, change and write as one step
	my $spec  = Database::BI::Controller::Dashboard::canonical_spec($self->param('l') // '');
	my @cols  = @{ $self->every_param('col')  // [] };
	my @kinds = @{ $self->every_param('kind') // [] };

	return $self->render(json => { error => 'l= required' }, status => 400)
		unless length $spec;
	return $self->render(json => { error => 'col= required' }, status => 400)
		unless @cols && !grep { !length } @cols;
	return $self->render(json => { error => 'kind must be lat, lon, location or location_suffix' }, status => 400)
		unless @kinds == @cols && !grep { !/\A(?:lat|lon|location|location_suffix)\z/ } @kinds;
	my $loc_text_raw = $self->param('loc_text') // '';
	my ($loc_text) = _map_loc_text($loc_text_raw);
	return $self->render(json => { error => $self->_i18n('error_map_loc_text', $Database::BI::Model::Geocode::PLACE_TEXT_MAX, $loc_text_raw) }, status => 400)
		unless defined $loc_text;

	my $models = $self->_read_models;
	if ($self->param('replace')) {
		delete $models->{geo}{$spec}{columns};
		delete $models->{geo}{$spec}{loc_text};
	}
	$models->{geo}{$spec}{columns}{ $cols[$_] } = { kind => $kinds[$_] } for 0 .. $#cols;
	$models->{geo}{$spec}{loc_text} = $loc_text if length $loc_text;
	$self->_write_models($models);
	$self->render(json => { ok => 1 });
}

# geo_delete: POST /geo/delete?l=<spec>&col=<col>
# Omit col= to clear all column preferences for the spec, and its loc_text.
sub geo_delete ($self) {
	my $lock = $self->_models_lock;	# read, change and write as one step
	my $spec = Database::BI::Controller::Dashboard::canonical_spec($self->param('l')   // '');
	my $col  = $self->param('col') // '';

	return $self->render(json => { error => 'l= required' }, status => 400)
		unless length $spec;

	my $models = $self->_read_models;
	if (length $col) {
		delete $models->{geo}{$spec}{columns}{$col};
	} else {
		delete $models->{geo}{$spec}{columns};
		delete $models->{geo}{$spec}{loc_text};
	}
	$self->_write_models($models);
	$self->render(json => { ok => 1 });
}

# geo_list: GET /geo/list?l=<spec>
# Returns { columns: { col: { kind: "lat"|"lon"|"location"|"location_suffix" }, ... } },
# with loc_text: "<text>" when that is remembered too.
sub geo_list ($self) {
	my $spec = Database::BI::Controller::Dashboard::canonical_spec($self->param('l') // '');
	return $self->render(json => { error => 'l= required' }, status => 400)
		unless length $spec;

	my $models = $self->_read_models;
	my $loc_text = $models->{geo}{$spec}{loc_text};
	$self->render(json => {
		columns => $models->{geo}{$spec}{columns} // {},
		(defined($loc_text) && !ref($loc_text) && length($loc_text) ? (loc_text => $loc_text) : ()),
	});
}

# ---------------------------------------------------------------------------
# Scatter chart  (GET /scatter)
# ---------------------------------------------------------------------------

# _map_loc_columns($loc) -> @columns
#
# The place-name columns of a map, in order, from loc: one name (a canvas card
# saved before a place could span columns), or a list of them (loc= repeated,
# or a card's encode.loc array).  Empty and non-string entries are dropped, and
# a column named twice is used once.
sub _map_loc_columns {
	my $loc = shift;
	my @names = ref($loc) eq 'ARRAY' ? @{$loc} : ($loc);
	my %seen;
	return grep { defined($_) && !ref($_) && length($_) && !$seen{$_}++ } @names;
}

# _map_loc_text($value) -> ($text) | ()
#
# The text added to the end of each place (loc_text=, a card's
# encode.loc_text): "Virginia, USA" for a column of county names, tidied by
# Geocode->place_text, as bi-geocode's --text is.  Nothing is returned for a
# value that is not one short line, which the map page refuses and a card,
# stored unchecked, leaves out.
sub _map_loc_text {
	my ($value) = @_;
	require Database::BI::Model::Geocode;
	return Database::BI::Model::Geocode->place_text($value);
}

# How many outlines holding several markers the map page lists, the fullest
# first; a map of shops has thousands, and the list is for looking into a few.
Readonly my $MAP_OUTLINE_GROUPS_MAX => 50;

# _map_outline_groups($outlines, \@markers, \@records, \@columns) -> @groups
#
# Purpose: Why a map has fewer outlines than markers, for the reader to look
#          into: which outlines hold more than one marker, and which markers
#          are in no outline.  Geocoded places that land in the wrong county
#          show up here, as two places in one outline.
# Entry:   $outlines as Boundary's outlines() returns it; each marker has
#          lat, lon, row_indexes (or first_row) and, when it was geocoded,
#          value (the place); the columns that tell rows apart, for the links.
# Exit:    One entry for each outline holding two markers or more, the
#          fullest first, at most $MAP_OUTLINE_GROUPS_MAX of them, then one
#          with none => 1 for the markers in no outline, when there are any:
#          { name, markers, places => [text, ...], rows, filters }.  A marker
#          still waiting for its outline is in neither.  () when every marker
#          has an outline to itself.
# Side effects: none.
sub _map_outline_groups {
	my ($outlines, $markers, $records, $columns) = @_;

	require Database::BI::Model::Boundary;
	my $inside  = $outlines->{inside} // {};
	my %waiting = map { $_ => 1 } @{ $outlines->{pending} // [] };
	my (%held, @none);
	for my $marker (@{$markers}) {
		my $key = Database::BI::Model::Boundary->point_key($marker->{lat}, $marker->{lon});
		next if !defined($key) || $waiting{$key};
		if (defined(my $osm = $inside->{$key})) { push @{ $held{$osm} }, $marker }
		else                                    { push @none, $marker }
	}

	my $group = sub {
		my ($name, $in, %more) = @_;
		my @rows = map { @{ $_->{row_indexes} // [ $_->{first_row} ] } } @{$in};
		return {
			name    => $name,
			markers => scalar(@{$in}),
			# A geocoded marker is known by its place, another by where it is
			places  => [ map {
				(defined($_->{value}) && !ref($_->{value}) && length($_->{value}))
					? $_->{value} : "$_->{lat}, $_->{lon}"
			} @{$in} ],
			rows    => scalar(@rows),
			filters => [ _map_rows_filters($records, \@rows, $columns) ],
			%more,
		};
	};

	my @shared = grep { @{ $held{ $_->{properties}{osm} // '' } // [] } > 1 } @{ $outlines->{features} };
	@shared = sort {
		@{ $held{ $b->{properties}{osm} } } <=> @{ $held{ $a->{properties}{osm} } }
	} @shared;
	splice(@shared, $MAP_OUTLINE_GROUPS_MAX) if @shared > $MAP_OUTLINE_GROUPS_MAX;

	return (
		(map { $group->($_->{properties}{name} // '', $held{ $_->{properties}{osm} }) } @shared),
		(@none ? $group->('', \@none, none => 1) : ()),
	);
}

# _map_rows_filters(\@records, \@row_indexes, \@columns) -> @filters
#
# Purpose: Filters that select exactly the given rows, for a link from the
#          map to them in the table.
# Entry:   Indexes into @records; the columns that tell the rows apart (the
#          place columns, or latitude and longitude).
# Exit:    One "col:in:[...]" filter a column, listing the cells those rows
#          hold.  () when together they would select another row too (two
#          columns' lists can pair up into a row that was not asked for), or
#          when no row or column is given: a link must not show the wrong rows.
# Side effects: none.
sub _map_rows_filters {
	my ($records, $indexes, $columns) = @_;

	my @rows = grep { ref($_) eq 'HASH' } map { $records->[$_] } @{$indexes};
	return () unless @rows && @{$columns};

	my @filters = map {
		my $col = $_;
		my %cells = map { my $cell = $_->{$col}; ((defined($cell) && !ref($cell)) ? $cell : '') => 1 } @rows;
		"$col:in:" . to_json([ sort keys %cells ]);
	} @{$columns};

	# Tried on every row: the filters are kept only if they find just these
	my $hit = [ grep { ref($_) eq 'HASH' } @{$records} ];
	$hit = Database::BI::Controller::Dashboard::_apply_filter_spec($hit, $_) for @filters;
	return scalar(@{$hit}) == scalar(@rows) ? @filters : ();
}

# _map_unplotted(\@records, \@places, $loc_col, \@loc_cols, \%resolved)
#     -> (\@entries, \@all_filters)
#
# The places a geocoded map could not plot, so that the page can say which
# they are: one entry for each, in the order of the first row that names it,
# as { place, rows, reason, filters }.  reason is 'empty' (no place in the
# row), 'refused' (not a place name: a bare number), 'not_found', or 'later'
# (not looked up yet: past a cap, or waiting for OpenStreetMap).  filters are
# f= specs that select the place's rows in the table, built from the cells of
# its first row: one for each place column, eq that cell, or empty.
#
# @all_filters select every unplotted row at once: for each place column, in
# the list of its cells in those rows.  Columns filtered apart can pair a cell
# of one row with a cell of another, which may name a place that was plotted,
# so the filters are tried on the rows and kept only when they select exactly
# the unplotted ones; otherwise @all_filters is empty.
sub _map_unplotted {
	my ($records, $places, $loc_col, $loc_cols, $resolved) = @_;

	my %reason;
	for my $value (@{ $resolved->{skipped} // [] }) {
		my $key = (defined($value) && !ref($value)) ? $value : '';
		$reason{$key} = length($key) ? 'refused' : 'empty';
	}
	$reason{$_} = 'not_found' for grep { defined } @{ $resolved->{unresolved}    // [] };
	$reason{$_} = 'later'     for grep { defined } @{ $resolved->{not_attempted} // [] };

	my (%rows, %first, %cells);
	my $total = 0;
	for my $index (0 .. $#{$places}) {
		my $place = $places->[$index];
		my $value = ref($place) eq 'HASH' ? $place->{$loc_col} : undef;
		my $key   = (defined($value) && !ref($value)) ? $value : '';
		next unless exists $reason{$key};
		$rows{$key}++;
		$total++;
		$first{$key} //= $index;

		my $row = $records->[$index];
		for my $col (@{$loc_cols}) {
			my $cell = ref($row) eq 'HASH' ? $row->{$col} : undef;
			$cells{$col}{ (defined($cell) && !ref($cell)) ? $cell : '' } = 1;
		}
	}

	my @all_filters;
	if ($total) {
		@all_filters = map { "$_:in:" . to_json([ sort keys %{ $cells{$_} } ]) } @{$loc_cols};
		# Only rows can be filtered; one that is not is never selected.
		my $hit = [ grep { ref($_) eq 'HASH' } @{$records} ];
		$hit = Database::BI::Controller::Dashboard::_apply_filter_spec($hit, $_) for @all_filters;
		@all_filters = () unless scalar(@{$hit}) == $total;
	}

	my @entries = map {
		my $row = $records->[ $first{$_} ];
		$row = {} unless ref($row) eq 'HASH';
		+{
			place   => $_,
			rows    => $rows{$_},
			reason  => $reason{$_},
			filters => [ map {
				my $cell = $row->{$_};
				(defined($cell) && !ref($cell) && length($cell)) ? "$_:eq:$cell" : "$_:empty";
			} @{$loc_cols} ],
		};
	} sort { $first{$a} <=> $first{$b} } keys %first;

	return (\@entries, \@all_filters);
}

# _map_region($config) -> $region or undef
#
# The country hint for the local geocoder: config map_region when it is two
# letters, else none.
sub _map_region {
	my $cfg = shift;
	my $region = $cfg->{map_region};

	return (defined($region) && !ref($region) && $region =~ /\A[A-Za-z]{2}\z/) ? $region : undef;
}

# _map_geocoder($self, $online) -> Database::BI::Model::Geocode
#
# The geocoder a map asks, built from the config the same way for the map page,
# a canvas card and /geo/lookup.  The geocoder is a config seam first and a
# recommended dependency second: a deployment may hand in an object, and a test
# does exactly that.  With neither, the model reports the module as unavailable
# and the map is still the map.
#
# map_geocode_online => 0 keeps every lookup on this machine: a place the local
# data does not know is then not sent to OpenStreetMap.  A false $online does
# the same for one request (the progress run, once Nominatim has failed).
# Geo::Coder::List keeps its answers in files, so a place Nominatim found is not
# asked again by another request, worker or restart.  Geocode->new chooses the
# directory (Object::Configure, CACHEDIR, CACHE_DIR, cache_dir in this config,
# then <model_dir>/geocode-cache).  A model_dir that is refused (inside
# data_dir) gives no default, and with nothing else set the module falls back
# on a cache in this process's memory.
sub _map_geocoder :Protected ($self, $online) {
	require Database::BI::Model::Geocode;

	my $cfg         = $self->app->config;
	my $models_path = $self->_calc_models_path;
	my $injected    = $cfg->{geocoder};

	return Database::BI::Model::Geocode->new(
		(defined($models_path)
			? (model_dir => Mojo::File->new($models_path)->dirname->to_string)
			: ()),
		config => $cfg,
		home   => $self->app->home->to_string,
		(defined($injected) && ref($injected) && $injected->can('geocode_many')
			? (geocoder => $injected) : ()),
		(defined($cfg->{openaddr}) && length($cfg->{openaddr})
			? (openaddr => $cfg->{openaddr}) : ()),
		online     => (($online && ($cfg->{map_geocode_online} // 1)) ? 1 : 0),
		online_max => _map_limit($cfg->{map_geocode_online_max}, $DEFAULT_MAP_GEOCODE_ONLINE_MAX),
	);
}

# _map_boundary($self, $level, $online) -> Database::BI::Model::Boundary
#
# What finds the outline around each marker, for the map and /geo/boundary
# alike.  It asks OpenStreetMap only when the operator allows the geocoder to
# (map_geocode_online), and at most map_geocode_online_max times a request.
# Its answers are kept beside the geocode cache, under model_dir, so they
# outlive the process and are shared by every worker; with no model_dir it
# keeps them in memory.  Config map_bounds_ranks adds or changes the place rank
# that is a county in a country (checked at startup).
sub _map_boundary :Protected ($self, $level, $online) {
	require Database::BI::Model::Boundary;

	my $cfg         = $self->app->config;
	my $models_path = $self->_calc_models_path;
	my $cache;
	if (defined $models_path) {
		my $dir = Mojo::File->new($models_path)->dirname->to_string;
		$cache = eval { Database::BI::Model::Boundary->file_cache($dir) };
	}

	return Database::BI::Model::Boundary->new(
		level      => $level,
		online     => (($online && ($cfg->{map_geocode_online} // 1)) ? 1 : 0),
		online_max => _map_limit($cfg->{map_geocode_online_max}, $DEFAULT_MAP_GEOCODE_ONLINE_MAX),
		(defined($cache) ? (cache => $cache) : ()),
		(ref($cfg->{map_bounds_ranks}) eq 'HASH' ? (ranks => $cfg->{map_bounds_ranks}) : ()),
	);
}

# The colours of the outlines on a heat map, low to high: green, amber,
# red, as the top of the heat layer's own gradient (lime, yellow, red).  An
# outline's colour is one of $OUTLINE_STEPS steps between them, so outlines of
# about the same total share a layer.
Readonly my @OUTLINE_STOPS => ([ 0x1a, 0x98, 0x50 ], [ 0xf5, 0xa6, 0x23 ], [ 0xd7, 0x30, 0x27 ]);
Readonly my $OUTLINE_STEPS => 9;
# How an outline is drawn: thin and grey on a plain map, heavier when its
# colour carries a meaning, so the colour can be told apart on a busy map.
Readonly my %OUTLINE_PLAIN => (colour => '#555555', weight => 1.5, opacity => 0.8);
Readonly my %OUTLINE_HEAT  => (weight => 2.5, opacity => 0.9);
# Colour shade (shade=): each outline filled in a shade of one colour, darker
# for a larger total, as a census map is.  $SHADE_STEPS shades, the lightest
# $SHADE_LIGHTEST of the way from white to the colour so that it still shows;
# the fill lets the map underneath through.
Readonly my $SHADE_STEPS         => 5;
Readonly my $SHADE_LIGHTEST      => 0.15;
Readonly my $SHADE_OPACITY       => 0.65;
Readonly my $DEFAULT_SHADE_COLOR => '#d94801';
# A key's totals are rounded to $KEY_FIGURES significant figures, from
# $KEY_ROUND_FROM up; smaller ones are short enough as they are.
Readonly my $KEY_FIGURES    => 2;
Readonly my $KEY_ROUND_FROM => 100;

# _map_outline_layers($self, $outlines, \@markers, $records, $weight_col)
#     -> list of { features, colour, weight, opacity }
#
# The county outlines as layers for add_geojson.  Without the heat layer
# ($weight_col undef) they are one grey layer.  With it, each outline is
# coloured by the total of what is in it: the weight column summed over every
# row of every marker inside it (a cell that is not a number adds nothing), or,
# with no weight column (''), its rows counted.  _outline_shares places each
# total between green and red.  A lone outline, or totals all alike, stays
# grey with no key, having nothing to be compared with; $noun is what an
# outline is called there, for the key's title.  The layers go from low to high, so where two
# outlines share a border the higher is drawn on top; the first carries the
# key to the colours, high to low with the totals each covers.  Each popup names the
# outline and its total.  Leaflet reads a popup as HTML, and a name from
# OpenStreetMap is text, so it is escaped.
sub _map_outline_layers :Protected ($self, $outlines, $markers, $records, $weight_col, $noun) {
	return () unless $outlines && @{ $outlines->{features} };

	my @features = @{ $outlines->{features} };
	my $named = sub {
		my ($feature, $text) = @_;
		# osm stays, so the fill (shade=) can find the outline's total
		return { %{$feature}, properties => { name => xml_escape($text), osm => $feature->{properties}{osm} } };
	};

	# No heat layer: nothing to total, so one grey layer and no key.
	unless (defined $weight_col) {
		return {
			features => [ map { $named->($_, $_->{properties}{name} // '') } @features ],
			%OUTLINE_PLAIN,
		};
	}

	my $total  = _map_outline_totals($self, $outlines->{inside} // {}, $markers, $records, $weight_col);
	my @totals = map { $total->{ $_->{properties}{osm} } // 0 } @features;

	my %seen;
	my @distinct = grep { !$seen{$_}++ } sort { $a <=> $b } @totals;

	# One outline, or totals all alike: there is nothing to compare, so a
	# colour would mean nothing.  Grey, with no key, but the popups still
	# give the totals.
	if (@distinct < 2) {
		return {
			features => [ map {
				$named->($features[$_], _map_outline_popup($self, 
					$features[$_]{properties}{name} // '', $totals[$_], $weight_col))
			} 0 .. $#features ],
			%OUTLINE_PLAIN,
		};
	}
	my $share_of = _outline_shares(\@distinct);

	# Lowest first: a layer is made the first time its step is met, so the
	# layers come out in the order they must be drawn.
	my (%layer_of, @layers);
	for my $i (sort { $totals[$a] <=> $totals[$b] } 0 .. $#features) {
		my $share = $share_of->{ $totals[$i] };
		my $step  = int($share * ($OUTLINE_STEPS - 1) + 0.5);
		my $layer = $layer_of{$step} //= do {
			push @layers, { features => [], totals => [],
				colour => _outline_colour($step / ($OUTLINE_STEPS - 1)), %OUTLINE_HEAT };
			$layers[-1];
		};
		# Sorted already, so each layer's totals are low to high for the key.
		push @{ $layer->{totals} }, $totals[$i];
		my $feature = $features[$i];
		push @{ $layer->{features} }, $named->($feature,
			_map_outline_popup($self, $feature->{properties}{name} // '', $totals[$i], $weight_col));
		# Drawn inside its own edge (HTML::OSM 0.17's bands), so a neighbour of
		# another colour is beside it, not over it.
		$layer->{features}[-1]{properties}{colours} = [ $layer->{colour} ];
		$layer->{bands} = 1;
	}

	# HTML::OSM 0.16 shows one key a layer name and hides it with the layer;
	# an older copy ignores it.  The totals were only for the key.
	$layers[0]{key} = _map_outline_key($self, \@layers, $weight_col, $noun);
	delete $_->{totals} for @layers;
	return @layers;
}

# _map_outline_marker_layers($self, $outlines, \@markers)
#     -> list of { features, colour, weight, opacity, bands }
#
# Purpose: The outlines coloured as the markers in them, for a map whose
#          markers are coloured by a column.
# Entry:   $outlines as Boundary's outlines() returns it, or undef; each
#          coloured marker has lat, lon and colour (#rgb or #rrggbb).
# Exit:    One layer for each distinct list of colours, the outlines of one
#          colour first.  An outline whose markers differ lists every colour,
#          the one most of its markers have first (the earliest on a tie), in
#          its feature's "colours" property.  A coloured layer has bands set:
#          HTML::OSM 0.17 then draws each outline just inside its own edge, a
#          line of each colour side by side, the first outermost, so
#          neighbours of different colours are beside each other; "colour"
#          (the first) is what an older HTML::OSM draws, along the edge.  () when there is nothing to draw or no marker has a
#          colour, so the caller can fall back.
# Side effects: none.
sub _map_outline_marker_layers :Protected ($self, $outlines, $markers) {
	return () unless $outlines && @{ $outlines->{features} };

	require Database::BI::Model::Boundary;
	my $inside = $outlines->{inside} // {};
	# How many markers of each colour are in each outline, in the order the
	# colours were first met there.
	my (%count, %order);
	for my $marker (@{$markers}) {
		my $colour = $marker->{colour} // next;
		# The script takes #rrggbb only, so #rgb is written out in full
		$colour =~ s/\A#(.)(.)(.)\z/#$1$1$2$2$3$3/;
		my $key = Database::BI::Model::Boundary->point_key($marker->{lat}, $marker->{lon});
		my $osm = defined($key) ? $inside->{$key} : undef;
		next unless defined $osm;
		push @{ $order{$osm} }, $colour unless $count{$osm}{$colour}++;
	}
	return () unless %count;

	my (%layer_of, @layers);
	for my $feature (@{ $outlines->{features} }) {
		my $osm  = $feature->{properties}{osm} // '';
		my $seen = $order{$osm} // [];
		my %place = map { $seen->[$_] => $_ } 0 .. $#{$seen};
		my @colours = sort { $count{$osm}{$b} <=> $count{$osm}{$a} || $place{$a} <=> $place{$b} } @{$seen};
		# An outline none of whose markers is coloured stays grey
		my $style = @colours ? { colour => $colours[0], %OUTLINE_HEAT } : { %OUTLINE_PLAIN };
		my $layer = $layer_of{"@colours"} //= do {
			push @layers, { features => [], %{$style}, bands => (@colours ? 1 : 0), mixed => (@colours > 1 ? 1 : 0) };
			$layers[-1];
		};
		# Leaflet reads a popup as HTML, and a name from OpenStreetMap is text
		push @{ $layer->{features} }, {
			%{$feature},
			properties => { name => xml_escape($feature->{properties}{name} // ''), colours => \@colours, osm => $osm },
		};
	}
	# Those of several colours last: only an older HTML::OSM, which draws every
	# outline along its edge, can draw one over another, and then they show.
	return sort { $a->{mixed} <=> $b->{mixed} } @layers;
}

# _map_outline_shade($self, \@layers, $outlines, \@markers, $records, $col, $colour, $noun, $lower)
#     -> list of layers, each with fill
#
# Purpose: Colour shade: fill each outline in a shade of a colour, by the
#          total of $col in it.
# Entry:   @layers as _map_outline_layers or _map_outline_marker_layers made
#          them (each feature keeps its osm and an escaped name); $col is a
#          column of $records.  $colour is the one colour to shade, as
#          _parse_color takes one, or undef for the default.  $lower, when a
#          hashref, says the markers are coloured and no colour was asked for:
#          each outline is then shaded in its own line colour (its markers'),
#          and $lower->{<#rrggbb>} is true for a colour whose rule is "less
#          than", where the smaller total is the stronger.
# Exit:    Each layer split by shade, so every part has one line style and
#          one "fill" (#rrggbb), in the order given.  One colour: darker for a
#          larger total, across every outline.  The markers' colours: each
#          colour is a scale of its own over the outlines of that colour,
#          stronger the further the total is into what the colour stands for
#          (larger, or smaller for a "less than" colour), so a county well
#          under a "below 20,000" rule is greener than one just under it; a
#          colour with one total is its middle shade.  The shade follows
#          _outline_shares, as the heat colours do.  Each popup names the
#          outline and its total; the first layer carries the key, every
#          shade in use by size, the largest totals first, drawn as boxes (HTML::OSM 0.18; an older copy
#          draws lines).  () with one colour when fewer than two totals
#          differ: nothing to compare, so the caller leaves the outlines
#          unfilled.
# Side effects: none.
sub _map_outline_shade :Protected ($self, $layers, $outlines, $markers, $records, $col, $colour, $noun, $lower) {
	return () unless $outlines && @{$layers};

	my $total  = _map_outline_totals($self, $outlines->{inside} // {}, $markers, $records, $col);
	my $amount = sub { return $total->{ $_[0]{properties}{osm} // '' } // 0 };
	my $one    = _color_hex(_parse_color($colour // '') // $DEFAULT_SHADE_COLOR);

	# The colour each layer is shaded in: the one colour, or its own line's.
	# Written out as #rrggbb, which _shade_colour reads.
	my $hue_of = sub {
		my $hue = $lower ? $_[0]{colour} : $one;
		$hue =~ s/\A#(.)(.)(.)\z/#$1$1$2$2$3$3/;
		return lc $hue;
	};

	# Each colour's totals, then where each sits on that colour's scale.
	my (%totals_of, @hues);
	for my $layer (@{$layers}) {
		my $hue = $hue_of->($layer);
		push @hues, $hue unless $totals_of{$hue};
		$totals_of{$hue}{ $amount->($_) } = 1 for @{ $layer->{features} };
	}
	return () if !$lower && keys(%{ $totals_of{ $hues[0] } }) < 2;
	my %share_of;
	for my $hue (@hues) {
		my @distinct = sort { $a <=> $b } keys %{ $totals_of{$hue} };
		my $shares   = @distinct > 1 ? _outline_shares(\@distinct) : { $distinct[0] => 0.5 };
		# A "less than" colour is the stronger the smaller the total
		$shares = { map { $_ => 1 - $shares->{$_} } keys %{$shares} } if $lower && $lower->{$hue};
		$share_of{$hue} = $shares;
	}

	my (@shaded, %amounts);
	for my $layer (@{$layers}) {
		my $hue = $hue_of->($layer);
		my (%part, @steps);
		for my $feature (@{ $layer->{features} }) {
			my $sum  = $amount->($feature);
			my $step = int($share_of{$hue}{$sum} * ($SHADE_STEPS - 1) + 0.5);
			push @steps, $step unless $part{$step};
			push @{ $amounts{$hue}{$step} }, $sum;
			# The name is escaped already; the column is text of the reader's
			push @{ $part{$step} }, {
				%{$feature},
				properties => {
					%{ $feature->{properties} },
					name => $self->_i18n('map_bounds_total',
						$feature->{properties}{name} // '', _map_total_text($sum), xml_escape($col)),
				},
			};
		}
		push @shaded, map {
			+{ %{$layer}, features => $part{$_}, fill => _shade_colour($hue, $_ / ($SHADE_STEPS - 1)) }
		} sort { $a <=> $b } @steps;
	}

	# One key for the fills, in place of any the lines had: for each colour
	# the shades in use, strongest first as _map_outline_key lists them,
	# drawn as boxes.
	delete $_->{key} for @shaded;
	# They are listed by size whatever their colour, the largest totals at the
	# top, so a key of red above 100,000 and green below 20,000 runs from the
	# strongest red down to the strongest green.
	my @in_use = sort { $a->{totals}[-1] <=> $b->{totals}[-1] || $a->{totals}[0] <=> $b->{totals}[0] } map {
		my $hue = $_;
		map {
			+{ colour => _shade_colour($hue, $_ / ($SHADE_STEPS - 1)),
				totals => [ sort { $a <=> $b } @{ $amounts{$hue}{$_} } ] }
		} keys %{ $amounts{$hue} };
	} @hues;
	$shaded[0]{key} = { %{ _map_outline_key($self, \@in_use, $col, $noun) }, shape => 'box' };
	return @shaded;
}

# _shade_colour($hex, $share) -> '#rrggbb': $hex (#rrggbb) at its full
# strength for a share of 1, down to $SHADE_LIGHTEST of the way from white for
# a share of 0.
sub _shade_colour {
	my ($hex, $share) = @_;
	$share = 0 if $share < 0;
	$share = 1 if $share > 1;
	my $strength = $SHADE_LIGHTEST + (1 - $SHADE_LIGHTEST) * $share;
	return sprintf('#%02x%02x%02x',
		map { int(255 + (hex($_) - 255) * $strength + 0.5) } $hex =~ /\A#(..)(..)(..)\z/);
}

# _map_outline_totals($self, \%inside, \@markers, $records, $weight_col) -> \%total
#
# Purpose: What is in each outline, for its colour.
# Entry:   %inside maps a point key to the osm of the outline it is in (from
#          Boundary's outlines()); each marker has lat, lon and row_indexes
#          (or first_row); $weight_col is a column, or '' to count rows.
# Exit:    { osm => total }; an outline no marker is in has no entry.
# Side effects: none.  Rows are only read, so locked SQL rows are safe.
sub _map_outline_totals :Protected ($self, $inside, $markers, $records, $weight_col) {
	require Database::BI::Model::Boundary;
	my %total;
	for my $marker (@{$markers}) {
		my $key = Database::BI::Model::Boundary->point_key($marker->{lat}, $marker->{lon});
		my $osm = defined($key) ? $inside->{$key} : undef;
		next unless defined $osm;
		# A marker stands for every row at its place, not only the first.
		for my $index (@{ $marker->{row_indexes} // [ $marker->{first_row} ] }) {
			my $row = $records->[$index];
			next unless ref($row) eq 'HASH';
			# A cell that is not a number adds nothing, as on the heat layer.
			$total{$osm} += length($weight_col) ? (Database::BI::Controller::Dashboard::_numeric_cell($row->{$weight_col} // '') // 0) : 1;
		}
	}
	return \%total;
}

# _map_outline_popup($self, $name, $total, $weight_col) -> $text
#
# Purpose: The text of a coloured outline's popup: its name and its total.
# Entry:   $weight_col is the column totalled, or '' when rows were counted.
# Exit:    Plain text (the caller escapes it); one row is "1 row", not "1 rows".
# Side effects: none.
sub _map_outline_popup :Protected ($self, $name, $total, $weight_col) {
	return $self->_i18n('map_bounds_total', $name, _map_total_text($total), $weight_col) if length $weight_col;
	return $total == 1
		? $self->_i18n('map_bounds_row', $name)
		: $self->_i18n('map_bounds_rows', $name, _map_total_text($total));
}

# _map_outline_key($self, \@layers, $weight_col) -> { title, entries }
#
# Purpose: The key to the outline colours, for add_geojson's key option.
# Entry:   Each layer has its colour and its totals, low to high; the layers
#          are low to high too, and there is at least one.
# Exit:    The entries are the highest colour first, each labelled with the
#          total it covers, or the range when it covers unequal totals.
# Side effects: none.
sub _map_outline_key :Protected ($self, $layers, $weight_col, $noun) {
	my @entries = map {
		my ($low, $high) = @{ $_->{totals} }[0, -1];
		+{
			colour => $_->{colour},
			# Round figures: a key is read at a glance, and the popups
			# give each outline's exact total.
			label  => (_map_key_number($low) eq _map_key_number($high) ? _map_key_number($low)
				: $self->_i18n('map_bounds_key_range', _map_key_number($low), _map_key_number($high))),
		};
	} reverse @{$layers};
	return {
		title   => (length($weight_col)
			? $self->_i18n('map_bounds_key_total', $weight_col, $noun)
			: $self->_i18n('map_bounds_key_rows', $noun)),
		entries => \@entries,
	};
}

# _outline_shares(\@distinct) -> { total => share }
#
# Purpose: Where each total sits between the lowest (0) and the highest (1),
#          which decides its colour.
# Entry:   At least two distinct totals, sorted low to high.
# Exit:    When every total is above zero, the share is by size on a log
#          scale: each step up the colours is the same multiple, so totals
#          close in size share a colour and totals far apart do not.  A
#          straight scale would leave most outlines green, because such totals
#          are skewed (Fairfax County has 500 times the people of Highland).
#          A total of zero or less has no logarithm, so then the share is by
#          rank: evenly spread in order, whatever the sizes.
# Side effects: none.
sub _outline_shares {
	my ($distinct) = @_;
	my %share;
	if ($distinct->[0] > 0) {
		my ($low, $high) = (log $distinct->[0], log $distinct->[-1]);
		# The ends are set exactly, so rounding cannot push them off the scale.
		%share = map { $_ => (log($_) - $low) / ($high - $low) } @{$distinct};
		@share{ $distinct->[0], $distinct->[-1] } = (0, 1);
	} else {
		%share = map { $distinct->[$_] => $_ / $#{$distinct} } 0 .. $#{$distinct};
	}
	return \%share;
}

# _map_outline_noun($self, $outlines, $level) -> $word
#
# Purpose: What the outlines drawn are called ("county", "district"), for the
#          layer's checkbox, the key, the summary line and the notes about
#          outlines not had yet.
# Entry:   $outlines as Boundary's outlines() returns it, or undef; $level
#          the bounds= level they were asked at, or undef.
# Exit:    The word for the one kind drawn; "area" when the map mixes kinds
#          (a county and a province); what the level is called by default
#          ("state", "town") when nothing is drawn, since no country is known
#          then; "county" with no level.
# Side effects: none.
sub _map_outline_noun :Protected ($self, $outlines, $level = undef) {
	require Database::BI::Model::Boundary;
	my $usual  = Database::BI::Model::Boundary->level_name($level) // 'county';
	my %called = map { ($_->{properties}{called} // $usual) => 1 } @{ $outlines ? $outlines->{features} : [] };
	my @kinds = keys %called;
	my $kind  = @kinds > 1 ? 'area' : ($kinds[0] // $usual);
	return $self->_i18n("map_bounds_noun_$kind");
}

# _outline_colour($share) -> '#rrggbb' at $share (0..1) along @OUTLINE_STOPS
sub _outline_colour {
	my ($share) = @_;
	$share = 0 if $share < 0;
	$share = 1 if $share > 1;
	my $at   = $share * $#OUTLINE_STOPS;
	my $from = int($at);
	$from = $#OUTLINE_STOPS - 1 if $from >= $#OUTLINE_STOPS;
	my $part = $at - $from;
	my ($lo, $hi) = @OUTLINE_STOPS[ $from, $from + 1 ];
	return sprintf('#%02x%02x%02x', map { int($lo->[$_] + ($hi->[$_] - $lo->[$_]) * $part + 0.5) } 0 .. 2);
}

# _map_key_number($n) -> a total as a key shows it: rounded to two figures
# ("330,000" for 330,818, "1,200,000" for 1,150,309), since a key gives ranges
# to be read at a glance.  A total under 100 is given as it is.
sub _map_key_number {
	my ($n) = @_;
	return _map_total_text($n) if abs($n) < $KEY_ROUND_FROM;
	my $unit = 10 ** (POSIX::floor(log(abs($n)) / log(10)) - ($KEY_FIGURES - 1));
	return _map_total_text(POSIX::floor($n / $unit + 0.5) * $unit);
}

# _map_total_text($n) -> the total as a popup shows it: thousands separated,
# and at most two decimal places ("1,150,309", "12.5").
sub _map_total_text {
	my ($n) = @_;
	my $text = sprintf('%.2f', $n);
	$text =~ s/\.?0+\z// if $text =~ /\./;
	# A small negative total rounds to nothing; say 0, not "-0".
	$text = '0' if $text eq '-0';
	my ($whole, $fraction) = split /\./, $text, 2;
	1 while $whole =~ s/^(-?\d+)(\d{3})/$1,$2/;
	return defined($fraction) ? "$whole.$fraction" : $whole;
}

# _map_bounds_level($value) -> the level, or undef when $value names none
#
# bounds= on the map page, and a map card's options.bounds, which is stored
# unchecked.
sub _map_bounds_level {
	my ($value) = @_;
	return unless defined($value) && !ref($value) && length($value);
	require Database::BI::Model::Boundary;
	return (grep { $_ eq $value } Database::BI::Model::Boundary->levels) ? $value : undef;
}

# _map_data($self, \@records, \@columns, \%encode, \%options, $spec_key, $id_suffix)
#     -> \%result
#
# Resolve a map's markers and draw its HTML.  The map page and a map card on a
# canvas both come through here: a map spec names either loc=<column> (places
# to geocode) or lat=/lon= (coordinates already in the data), and everything
# else - the marker cap, popups, the geocode cache and HTML::OSM - is the same
# in both places.  %result has { map_body, map_head, title, messages, ... } on success
# or { error, status } when the spec cannot be drawn.  $id_suffix makes the
# Leaflet element ids unique when several maps share one page; undef leaves the
# map page's own ids alone.
sub _map_data ($self, $records, $columns, $encode, $options, $spec_key, $id_suffix) {
	$spec_key = Database::BI::Controller::Dashboard::canonical_spec($spec_key);
	$encode  //= {};
	$options //= {};

	# loc may name several columns, in order: the place is their cells joined
	# with ", " (an address and then its country).  $loc_col is that list's
	# name, which is what the page and the geocoder are told.
	my @loc_cols = _map_loc_columns($encode->{loc});
	my $loc_col = join(', ', @loc_cols);
	my $lat_col = $encode->{lat} // '';
	my $lon_col = $encode->{lon} // '';
	my $by_location = length $loc_col;
	my ($loc_text) = _map_loc_text($encode->{loc_text});
	$loc_text = '' unless defined($loc_text) && $by_location;

	return { error => $self->_i18n('error_map_source'), status => 400 }
		unless $by_location || length($lat_col) || length($lon_col);
	return { error => $self->_i18n('error_map_coordinates'), status => 400 }
		if !$by_location && (!length($lat_col) || !length($lon_col));

	my %col_set = map { $_ => 1 } @$columns;
	my $cfg     = $self->app->config;

	my %loc_set = map { $_ => 1 } @loc_cols;
	my @popup = grep {
		defined($_) && !ref($_) && length($_) && !$loc_set{$_} && $col_set{$_}
	} @{ ref($options->{popup}) eq 'ARRAY' ? $options->{popup} : [] };

	# Default: when no popup columns are requested, show every column that is
	# not a coordinate column so the marker tooltip is informative out of the box.
	unless (@popup) {
		my %coord_set = map { $_ => 1 }
			grep { defined($_) && length($_) } (@loc_cols, $lat_col, $lon_col);
		@popup = grep { !$coord_set{$_} } @$columns;
	}

	my ($backend, $plotted_rows) = (undef, 0);
	my (@markers, @messages, @unplotted, @unplotted_filters, @pending);

	# How many rows a popup lists, and where the rest are: the map page passes
	# rows_url, which makes a table link from filters; a canvas card has none.
	my $popup_rows = _map_limit($cfg->{map_popup_rows}, $DEFAULT_MAP_POPUP_ROWS);
	my $rows_url   = ref($options->{rows_url}) eq 'CODE' ? $options->{rows_url} : undef;

	if ($by_location) {
		for my $col (@loc_cols) {
			return { error => $self->_i18n('error_map_loc_column', $col), status => 400 }
				unless $col_set{$col};
		}

		require Database::BI::Model::Geocode;

		# What the geocoder is given: one cell a row, under $loc_col, in the
		# rows' own order, so a marker's first_row still indexes $records.
		my ($places) = Database::BI::Model::Geocode->place_rows($records, \@loc_cols, $loc_text);

		my $geocode = _map_geocoder($self, 1);

		# A place name means the same place whichever file's column holds it, so
		# the answers live in one shared cache: the second dataset that names a
		# place plots it without asking the geocoder.  A per-dataset entry from an
		# older model store is folded in as well; the shared answer wins if both
		# have the name, and places only the old entry knows about are moved into
		# the shared cache below, so the next dataset benefits from them too.
		my $cache_spec = ($spec_key // '') . '|loc=' . $loc_col;
		my $models     = $self->_read_models;
		my $legacy     = Database::BI::Model::Geocode->cache_from_models($models, $cache_spec);
		my $shared     = Database::BI::Model::Geocode->shared_cache_from_models($models);
		my %cache      = (%$legacy, %$shared);
		my $to_share   = grep { !exists $shared->{$_} } keys %$legacy;
		my $region     = _map_region($cfg);

		# lookup => 0 (the map page in a browser) asks nothing here: the
		# places not cached yet come back as pending, and the page looks them
		# up one at a time through /geo/lookup, with a progress bar.
		my $result = $geocode->resolve_column(
			$places, $loc_col,
			cache => \%cache,
			(defined($region) ? (region => $region) : ()),
			max   => _map_limit($cfg->{map_geocode_max}, $DEFAULT_MAP_GEOCODE_MAX),
			lookup => ((defined($options->{lookup}) && !$options->{lookup}) ? 0 : 1),
		);
		@pending = @{ $result->{pending} // [] };

		push @messages, @{ $result->{messages} };
		$backend      = $result->{backend};
		$plotted_rows = $result->{counts}{plotted};
		my ($entries, $all) = _map_unplotted($records, $places, $loc_col, \@loc_cols, $result);
		@unplotted         = @{$entries};
		@unplotted_filters = @{$all};

		# Only a request that asked something new, or found old answers to move
		# into the shared cache, has something new to remember: rewriting the
		# store for a page answered entirely from the shared cache would be a
		# write per view.  $to_share empties after the migration, so an old store
		# is written once per dataset rather than on every view.
		if ($result->{counts}{attempted} || $to_share) {
			my $updated = Database::BI::Model::Geocode->models_with_shared_cache(
				$models, $result->{cache},
				(defined($backend) ? (backend => $backend) : ()),
				built => Database::BI::Controller::Dashboard::_iso8601_utc(),
			);
			my $written = $self->_write_models($updated);

			# A failed migration is not worth a page message: the answers are
			# still in the old entry, so this dataset is unaffected.  A failed
			# new lookup is, because the next visit pays for it again.
			if (!$written && $result->{counts}{attempted}) {
				push @messages, {
					key  => 'warn_map_cache_unwritten',
					text => $self->_i18n('warn_map_cache_unwritten'),
				};
			}
		}

		# Every row at a place, keyed as the geocoder keyed the place, so its
		# popup can list them all and not only the first.
		my %rows_at;
		for my $index (0 .. $#{$places}) {
			my $place = $places->[$index];
			my $value = ref($place) eq 'HASH' ? $place->{$loc_col} : undef;
			push @{ $rows_at{ (defined($value) && !ref($value)) ? $value : '' } }, $index;
		}

		for my $marker (@{ $result->{markers} }) {
			my @at  = @{ $rows_at{ $marker->{value} } // [] };
			my $row = $records->[ $at[0] // $marker->{first_row} ];
			$row = {} unless ref($row) eq 'HASH';
			my $more_url = $rows_url ? $rows_url->([ map {
				my $cell = $row->{$_};
				(defined($cell) && !ref($cell) && length($cell)) ? "$_:eq:$cell" : "$_:empty";
			} @loc_cols ]) : '';
			push @markers, {
				%{ $marker },
				'row_indexes' => \@at,
				'label' => _map_popup(
					$marker->{value}, [ @{$records}[@at] ], \@popup, $popup_rows, $more_url,
				),
			};
		}

	} else {
		return { error => "Column not found: $lat_col", status => 400 }
			unless $col_set{$lat_col};
		return { error => "Column not found: $lon_col", status => 400 }
			unless $col_set{$lon_col};

		my (%by_key, %rows_at, $out_of_lat, $out_of_lon, $unusable);

		for my $index (0 .. $#$records) {
			my $row = $records->[$index];
			my $lat = Database::BI::Controller::Dashboard::_numeric_cell($row->{$lat_col} // '');
			my $lon = Database::BI::Controller::Dashboard::_numeric_cell($row->{$lon_col} // '');

			# A row is never plotted at (0,0): a fake point in the Gulf of
			# Guinea is worse than a missing one.  A whole column outside its
			# range is named instead, because a transposed pair is the error a
			# user makes here.
			if (defined($lat) && ($lat < -90 || $lat > 90)) { $out_of_lat++; next }
			if (defined($lon) && ($lon < -180 || $lon > 180)) { $out_of_lon++; next }
			unless (defined($lat) && defined($lon)) { $unusable++; next }

			# Rows at one coordinate are one marker: that is what makes a large
			# file renderable, and "how many are here?" is the question a map
			# answers.
			my $key   = sprintf('%.6f,%.6f', $lat, $lon);
			push @{ $rows_at{$key} }, $index;
			my $point = $by_key{$key};
			if ($point) { $point->{rows}++; next }

			$point = $by_key{$key} = {
				'lat' => $lat, 'lon' => $lon, 'rows' => 1, 'first_row' => $index,
			};
			push @markers, $point;
		}

		return { error => $self->_i18n('error_map_coordinate_range', $lat_col, 'latitude'),
			status => 400 } if !@markers && $out_of_lat;
		return { error => $self->_i18n('error_map_coordinate_range', $lon_col, 'longitude'),
			status => 400 } if !@markers && $out_of_lon;
		return { error => $self->_i18n('error_map_coordinate_numeric', $lat_col, $lon_col),
			status => 400 } if !@markers && @$records;

		$plotted_rows += $_->{rows} for @markers;

		push @messages, {
			key  => 'warn_map_coordinate_rows',
			text => $self->_i18n('warn_map_coordinate_rows', $plotted_rows,
				scalar(@$records), scalar(@$records) - $plotted_rows),
		} if $plotted_rows < scalar @$records;

		for my $marker (@markers) {
			my $key = sprintf('%.6f,%.6f', $marker->{lat}, $marker->{lon});
			$marker->{row_indexes} = $rows_at{$key};
			my $row = $records->[ $marker->{first_row} ];
			my $more_url = $rows_url ? $rows_url->([
				"$lat_col:eq:" . ($row->{$lat_col} // ''),
				"$lon_col:eq:" . ($row->{$lon_col} // ''),
			]) : '';
			$marker->{label} = _map_popup(
				sprintf('%.6f, %.6f', $marker->{lat}, $marker->{lon}),
				[ @{$records}[ @{ $rows_at{$key} } ] ], \@popup, $popup_rows, $more_url,
			);
		}
	}

	my $title = $by_location ? "Map of $loc_col" : "$lat_col and $lon_col";
	my $cap   = _map_limit($options->{max},
		_map_limit($cfg->{map_max_markers}, $DEFAULT_MAP_MAX_MARKERS));

	if (@markers > $cap) {
		push @messages, {
			key  => 'warn_map_markers_capped',
			text => $self->_i18n('warn_map_markers_capped', $cap, scalar @markers),
		};
		@markers = @markers[0 .. $cap - 1];
	}

	push @messages, {
		key  => 'error_map_no_markers',
		text => $self->_i18n('error_map_no_markers'),
	} unless @markers;

	# The outline of the area around each marker (bounds=county, or another
	# of Boundary's levels: bounds=state, bounds=city).  Those
	# not known yet are looked up here, up to the online limit, unless the
	# caller said lookup => 0: the map page in a browser lists them for its
	# progress bar instead, as it does places.
	my $bounds_level = _map_bounds_level($options->{bounds});
	my ($outlines, @bounds_pending);
	my $bounds_coloured = 0;	# set when the outlines are coloured by their totals
	my $bounds_as_markers = 0;	# set when they take their markers' colours
	my $bounds_shade = '';	# the column they are filled by (shade=), when they are
	my $bounds_shade_as = '';	# 'one' colour, or the 'markers' colours
	my (@bounds_left_filters, $bounds_left_rows);	# the rows whose marker has no outline
	my @bounds_groups;	# why there are fewer outlines than markers (_map_outline_groups)
	if (defined($bounds_level) && @markers) {
		my $lookup = (defined($options->{lookup}) && !$options->{lookup}) ? 0 : 1;
		$outlines = _map_boundary($self, $bounds_level, 1)->outlines(
			[ map { [ $_->{lat}, $_->{lon} ] } @markers ],
			lookup => $lookup,
		);
		@bounds_pending = @{ $outlines->{pending} };
		if (@bounds_pending) {
			# The rows behind the markers left without an outline, for a link
			# to them in the table, as the rows not plotted have.
			require Database::BI::Model::Boundary;
			my %left = map { $_ => 1 } @bounds_pending;
			my @rows = map { @{ $_->{row_indexes} // [ $_->{first_row} ] } } grep {
				my $key = Database::BI::Model::Boundary->point_key($_->{lat}, $_->{lon});
				defined($key) && $left{$key};
			} @markers;
			$bounds_left_rows    = scalar @rows;
			@bounds_left_filters = _map_rows_filters($records, \@rows,
				[ $by_location ? @loc_cols : ($lat_col, $lon_col) ]);
			my $key = $outlines->{offline} ? 'warn_map_bounds_offline'
				: $outlines->{failed}      ? 'warn_map_bounds_failed'
				:                            'warn_map_bounds_pending';
			push @messages, {
				key  => $key,
				# One place "has" no outline; the key stays the plural's
				text => $self->_i18n($key . (@bounds_pending == 1 ? '_one' : ''),
					scalar(@bounds_pending), $outlines->{counts}{points},
					_map_outline_noun($self, $outlines, $bounds_level)),
			};
		}
		@bounds_groups = _map_outline_groups($outlines, \@markers, $records,
			[ $by_location ? @loc_cols : ($lat_col, $lon_col) ]);
	}

	# Leaflet's CSS and JS belong in the head, which the layout owns; the rest of
	# the map - the search box, the buttons, the div and its script - goes in the
	# body where the map should appear.
	my ($map_head, $map_body);
	if (@markers) {
		# HTML::OSM is a recommended dependency, so its absence - or an install
		# older than the options below - is a state the page reports and
		# survives: the markers are still counted, nothing is drawn, and the
		# rest of the application is untouched.  The version check is not
		# optional: HTML::OSM rejects unknown constructor keys, so passing
		# search/max_zoom to an older copy would croak and turn the page into a
		# 500 rather than the warning this branch produces.
		#
		# The installed version comes back with the answer so the warning can
		# say which problem it is: "not installed" and "installed but older than
		# 0.12" have different fixes, and the old wording called both of them
		# "could not be loaded".  The probe is a method (see
		# _map_renderer_version) so the tests can produce either state without
		# installing or removing the module.
		my ($osm_ok, $osm_version) = $self->_map_renderer_version;
		if ($osm_ok) {
			# Markers go in a cluster group rather than straight onto the map.
			# A card may plot up to map_max_markers (2000 by default), and at a
			# low zoom that many pins overlap into noise; markercluster draws a
			# count instead and splits it as the reader zooms in.  A sparse map
			# looks the same - the plugin leaves markers that are far apart on
			# their own - but the plugin is only fetched once the map itself is.
			# The Leaflet assets are a config seam too.  A deployment with no
			# outbound network access serves them from its own origin; any key
			# the operator leaves out keeps HTML::OSM's pinned CDN URL.  The tile
			# layer has its own key, since a local tile server removes the last
			# outbound request the page makes.
			my %leaflet_assets;
			for my $asset (
				[ 'leaflet_js_url',                  'js_url' ],
				[ 'leaflet_css_url',                 'css_url' ],
				[ 'leaflet_cluster_js_url',          'cluster_js_url' ],
				[ 'leaflet_cluster_css_url',         'cluster_css_url' ],
				[ 'leaflet_cluster_default_css_url', 'cluster_default_css_url' ],
			) {
				my ($key, $param) = @$asset;
				my $url = $cfg->{$key};
				$leaflet_assets{$param} = $url
					if defined $url && !ref $url && length $url;
			}

			my $tile_url = $cfg->{tile_url};
			$tile_url = undef
				unless defined($tile_url) && !ref($tile_url) && length($tile_url);

			# options{tile_url} wins over the global config tile_url when set.
			# HTML::OSM >= 0.12 is the minimum, so tile_url is always accepted.
			my $eff_tile_url = $options->{tile_url} // $tile_url;
			$eff_tile_url = undef
				unless defined($eff_tile_url) && !ref($eff_tile_url) && length($eff_tile_url);

			my %osm_args = (
				height   => '560px',
				width    => '100%',
				cluster  => 1,
				search   => 0,
				($eff_tile_url                  ? (tile_url => $eff_tile_url)        : ()),
				(defined($options->{zoom})      ? (zoom     => $options->{zoom})     : ()),
				(defined($options->{max_zoom})  ? (max_zoom => $options->{max_zoom}) : ()),
				%leaflet_assets,
			);
			# The renderer is a third-party module: whatever it does, the page
			# reports it and survives, as it does when the module is absent.
			# The map page passes the colour and size columns as options; a
			# canvas card has them in its encode, as the page saved them.  A
			# card's are stored unchecked, so one that names no column is
			# left out rather than refused.
			my $color_col = $options->{color_col} // $encode->{color} // '';
			$color_col = '' if ref($color_col) || !$col_set{$color_col};
			# A card's rules are stored unchecked: one that is not a rule is
			# left out rather than read as one.
			my $color_rules   = [ grep { ref($_) eq 'HASH' }
				@{ ref($options->{color_rules}) eq 'ARRAY' ? $options->{color_rules} : [] } ];
			my $color_default = $options->{color_default} // $DEFAULT_MARKER_COLOR;
			my $size_col = $options->{size} // $encode->{size} // '';
			$size_col = '' if ref($size_col) || !$col_set{$size_col};

			# The scale bar, and the key on the map: colours and bubble sizes.
			my $size_range = [ _map_size_range($records, \@markers, $size_col) ];
			# When the outlines are shaded in the markers' colours by the column
			# the colours read, the shade key lists every colour with its totals,
			# so a second key of the same colours would only repeat it.  Shaded by
			# another column, or in one colour, the marker key is still the only
			# place the colours are explained.  Bubble sizes are listed either way.
			my $shade_covers = length($color_col) && $outlines && @{ $outlines->{features} }
				&& !ref($options->{shade} // '') && ($options->{shade} // '') eq $color_col
				&& !defined($options->{shade_color});
			# So the colour entries are left out of the key while the outlines
			# are shown, and come back when the reader hides them (HTML::OSM
			# 0.19's unless_layer), so the markers are never left without a key.
			my %key = _map_key($self, $color_col, $color_rules,
				$color_default, defined($options->{scheme}), $size_col, $size_range);
			if ($shade_covers) {
				my $layer = $self->_i18n('map_bounds_layer', ucfirst _map_outline_noun($self, $outlines, $bounds_level));
				$_->{unless_layer} = $layer for grep { defined $_->{group} } @{ $key{legend} // [] };
			}
			$osm_args{scale} = 1;
			# Every <script> the map writes carries the page's nonce.
			$osm_args{nonce} = $self->csp_nonce;
			# Without a zoom the map opens on every marker, as the panel promises
			$osm_args{fit} = 1 unless defined $options->{zoom};
			%osm_args = (%osm_args, %key) if @{ $key{legend} // [] };

			my $drawn = eval {
				my $map = HTML::OSM->new(%osm_args);

				# Bubble maps: one radius per marker, scaled across the plotted
				# values.  Circle markers keep their pixel size as the reader
				# zooms, which is what makes them comparable.
				my ($size_min, $size_max) = @{$size_range};

				for my $marker (@markers) {
					my $row = $records->[ $marker->{first_row} ];
					my ($color, $group);
					if (length $color_col) {
						my $cval = (defined($row) ? $row->{$color_col} : undef) // '';
						$color = _apply_color_rule($cval, $color_rules, $color_default);
						# Which key entry the marker belongs to, so the key lists
						# only what is in view
						my $index = _color_rule_index($cval, $color_rules);
						$group = defined($index) ? "rule$index" : 'other';
						# Kept for the outline round it, which is drawn to match
						$marker->{colour} = _color_hex($color);
					}
					if (length $size_col) {
						my $sv = defined($row)
							? Database::BI::Controller::Dashboard::_numeric_cell($row->{$size_col} // '') : undef;
						$map->add_circle_marker(
							[ $marker->{lat}, $marker->{lon} ],
							html   => $marker->{label},
							radius => _map_radius($sv, $size_min, $size_max),
							(defined($color) ? (colour => _color_hex($color)) : ()),
							(defined($group) ? (group  => $group)            : ()),
						);
					} else {
						$map->add_marker(
							[ $marker->{lat}, $marker->{lon} ],
							html => $marker->{label},
							(defined($color) ? (icon => _marker_icon($color)) : ()),
							(defined($group) ? (group => $group)              : ()),
						);
					}
				}

				# Heat map overlay: when heat=1 is requested, plot a density
				# heatmap in addition to the regular markers.  The weight column
				# (weight=<col>) drives the intensity of each point; absent the
				# column every point has equal weight 1.0.  Normalisation to [0,1]
				# ensures the heatmap library gets values in the expected range.
				if ($options->{heat}) {
					my $weight_col  = $options->{weight} // '';
					my @heat_pts;
					for my $marker (@markers) {
						my $row = $records->[ $marker->{first_row} ];
						my $w;
						if (length $weight_col && defined $row) {
							$w = Database::BI::Controller::Dashboard::_numeric_cell($row->{$weight_col} // '');
						}
						push @heat_pts, [ $marker->{lat}, $marker->{lon},
							(defined($w) ? $w : 1) ];
					}
					# Normalise weights to [0,1] when a weight column was used.
					if (length $weight_col && @heat_pts) {
						my $max_w = 0;
						$max_w = $_->[2] > $max_w ? $_->[2] : $max_w for @heat_pts;
						if ($max_w > 0) {
							$_->[2] = $_->[2] / $max_w for @heat_pts;
						}
					}
					eval { $map->add_heatmap(\@heat_pts) };
				}

				# The county outlines, under the markers, with a checkbox on
				# the map to hide them (HTML::OSM 0.15; an older copy ignores
				# name and draws them always).  Grey, or with heat=1 coloured
				# by what the heat layer weighs in each, one layer a colour
				# under one name, so one checkbox still hides them all.
				# When the markers are coloured, each outline takes the colours
				# of the markers in it, so the two never disagree; the heat
				# layer's own scale is for a map whose markers are all alike.
				my $noun = _map_outline_noun($self, $outlines, $bounds_level);
				my @outline_layers = length($color_col)
					? _map_outline_marker_layers($self, $outlines, \@markers) : ();
				$bounds_as_markers = 1 if @outline_layers;
				# Colour shade fills each outline by a column's total.  It says
				# what the heat layer's line colours would, so those stay grey.
				my $shade_col = $options->{shade} // '';
				$shade_col = '' if ref($shade_col) || !$col_set{$shade_col};
				@outline_layers = _map_outline_layers($self, $outlines, \@markers, $records,
					(($options->{heat} && !length($shade_col)) ? ($options->{weight} // '') : undef), $noun)
					unless @outline_layers;
				if (length $shade_col) {
					# Coloured markers and no colour asked for: each outline is
					# shaded in its markers' colour.  When the shade is of the
					# column the rules read, a "less than" rule's colour is the
					# stronger the smaller the total.
					my $lower;
					if ($bounds_as_markers && !defined($options->{shade_color})) {
						$lower = {};
						for my $rule ($shade_col eq $color_col ? @{$color_rules} : ()) {
							my $hue = _color_hex($rule->{color});
							$hue =~ s/\A#(.)(.)(.)\z/#$1$1$2$2$3$3/;
							$lower->{ lc $hue } //= (($rule->{op} // '') =~ /\Al[te]\z/) ? 1 : 0;
						}
					}
					my @shaded = _map_outline_shade($self, \@outline_layers, $outlines, \@markers,
						$records, $shade_col, $options->{shade_color}, $noun, $lower);
					if (@shaded) {
						@outline_layers  = @shaded;
						$bounds_shade    = $shade_col;
						$bounds_shade_as = $lower ? 'markers' : 'one';
					}
				}
				for my $layer (@outline_layers) {
					# Only a layer with a key was coloured to mean something;
					# a shaded map's key is for its fills.
					$bounds_coloured = 1 if $layer->{key} && !length($bounds_shade);
					$map->add_geojson(
						{ type => 'FeatureCollection', features => $layer->{features} },
						style => { color => $layer->{colour}, weight => $layer->{weight},
							opacity => $layer->{opacity},
							($layer->{fill}
								? (fill => \1, fillColor => $layer->{fill}, fillOpacity => $SHADE_OPACITY)
								: (fill => \0)) },
						popup => 'name',
						name  => $self->_i18n('map_bounds_layer', ucfirst $noun),
						($layer->{key} ? (key => $layer->{key}) : ()),
						# HTML::OSM 0.17 draws each colour as a line of its own,
						# inside the outline's edge; an older copy ignores this
						# and draws the first alone, along the edge.
						($layer->{bands} ? (bands => 'colours') : ()),
					);
				}

				($map_head, $map_body) = $map->onload_render();
				($map_head, $map_body) = _canvas_map_html($map_head, $map_body, $id_suffix)
					if defined($id_suffix) && length($id_suffix);
				1;
			};
			unless ($drawn) {
				$self->app->log->error('The map could not be drawn: ' . Database::BI::Controller::Dashboard::_tidy_error($@));
				($map_head, $map_body) = ();
				push @messages, {
					key  => 'error_map_renderer_failed',
					text => $self->_i18n('error_map_renderer_failed'),
				};
			}
		} elsif (defined $osm_version) {
			push @messages, {
				key  => 'error_map_renderer_old',
				text => $self->_i18n('error_map_renderer_old', $osm_version),
			};
		} else {
			push @messages, {
				key  => 'error_map_renderer_missing',
				text => $self->_i18n('error_map_renderer_missing'),
			};
		}
	}

	my %chart_spec = (
		kind   => 'map',
		title  => $title,
		encode => ($by_location
			? { loc => (@loc_cols == 1 ? $loc_cols[0] : [ @loc_cols ]),
			    (length($loc_text) ? (loc_text => $loc_text) : ()) }
			: { lat => $lat_col, lon => $lon_col }),
	);
	$chart_spec{options}{popup} = \@popup if @popup;
	$chart_spec{options}{max}   = $options->{max}
		if defined($options->{max}) && $options->{max} =~ /\A\d+\z/ && $options->{max} > 0;
	$chart_spec{options}{zoom}  = $options->{zoom}  if defined $options->{zoom};
	$chart_spec{options}{heat}  = 1                 if $options->{heat};
	$chart_spec{options}{bounds} = $bounds_level    if defined $bounds_level;
	$chart_spec{options}{shade}  = $options->{shade}
		if defined($options->{shade}) && !ref($options->{shade}) && length($options->{shade});
	$chart_spec{options}{shade_color} = $options->{shade_color}
		if defined($chart_spec{options}{shade}) && defined($options->{shade_color}) && !ref($options->{shade_color});
	$chart_spec{options}{weight} = $options->{weight}
		if defined($options->{weight}) && length($options->{weight});
	if (defined($options->{size}) && length($options->{size})) {
		$chart_spec{encode}{size} = $options->{size};
	}
	if (defined($options->{scheme}) && length($options->{scheme})) {
		$chart_spec{options}{scheme} = $options->{scheme};
	}
	if (defined($options->{color_col}) && length($options->{color_col})) {
		$chart_spec{encode}{color}         = $options->{color_col};
		$chart_spec{options}{color_rules}  = $options->{color_rules}
			if defined($options->{color_rules}) && @{ $options->{color_rules} };
		$chart_spec{options}{color_default} = $options->{color_default}
			if defined($options->{color_default});
	}

	return {
		title        => $title,
		map_head     => $map_head,
		map_body     => $map_body,
		messages     => \@messages,
		marker_count => scalar @markers,
		row_count    => $plotted_rows,
		source_rows  => scalar @$records,
		loc_col      => ($by_location ? $loc_col : undef),
		loc_text     => $loc_text,
		lat_col      => ($by_location ? undef    : $lat_col),
		lon_col      => ($by_location ? undef    : $lon_col),
		backend      => $backend,
		chart        => \%chart_spec,
		unplotted    => \@unplotted,
		unplotted_filters => \@unplotted_filters,
		pending      => \@pending,
		bounds_level   => $bounds_level,
		bounds_pending => \@bounds_pending,
		bounds_drawn   => ($outlines ? $outlines->{counts}{drawn} : 0),
		bounds_noun    => _map_outline_noun($self, $outlines, $bounds_level),
		# Coloured by the heat layer's weight column, or its rows when it has
		# none; not when the outlines had nothing to compare and stayed grey.
		bounds_heat    => $bounds_coloured,
		bounds_weight  => ($bounds_coloured ? ($options->{weight} // '') : ''),
		bounds_as_markers => $bounds_as_markers,
		bounds_shade   => $bounds_shade,
		bounds_shade_as => $bounds_shade_as,
		bounds_left_filters => \@bounds_left_filters,
		bounds_groups  => \@bounds_groups,
		bounds_left_rows    => $bounds_left_rows // 0,
	};
}

sub _canvas_map_html {
	my ($head, $body, $id_suffix) = @_;

	my $suffix = $id_suffix // 'map';
	$suffix =~ s/[^A-Za-z0-9_-]//g;
	$suffix = 'map' unless length $suffix;

	my %ids = (
		'map'                 => "map-$suffix",
		'search-box'          => "search-box-$suffix",
		'reset-button'        => "reset-button-$suffix",
		'clear-search-button' => "clear-search-button-$suffix",
	);
	for my $old (sort keys %ids) {
		my $new = $ids{$old};
		$body =~ s/id="\Q$old\E"/id="$new"/g;
		$body =~ s{getElementById\('\Q$old\E'\)}{getElementById('$new')}g;
		$body =~ s{L\.map\('\Q$old\E'\)}{L.map('$new')}g;
	}
	$body =~ s{<div id="$ids{map}"></div>}{<div id="$ids{map}" class="canvas-map"></div>};

	# The card owns the map's size, so the page-wide #map rule is noise here.
	$head =~ s{<style>.*?</style>}{}s;

	# The scope around the map's script is not put on here: every card is
	# scoped once, by _render_visual_html, whichever kind it is.
	return ($head, $body);
}

sub map_view ($self) {
	my @loc_cols  = _map_loc_columns($self->every_param('loc'));
	my $loc_col   = join(', ', @loc_cols);
	my $lat_col   = $self->param('lat') // '';
	my $lon_col   = $self->param('lon') // '';
	my $back      = Database::BI::Controller::Dashboard::_safe_back_url($self->param('back')) // '/';
	my $back2     = Database::BI::Controller::Dashboard::_safe_back_url($self->param('back2'));
	my $back2_lbl = $self->param('back2_label') // '';

	# Optional display params
	my $zoom_raw     = $self->param('zoom')     // '';
	my $max_zoom_raw = $self->param('max_zoom') // '';
	my $tiles_name   = $self->param('tiles')    // '';
	my $heat         = $self->param('heat')     // 0;
	my $bounds_raw   = $self->param('bounds')   // '';
	my $loc_text_raw = $self->param('loc_text') // '';
	my $weight_col   = $self->param('weight')   // '';
	my $shade_col    = $self->param('shade')    // '';
	my $shade_color  = _parse_color($self->param('shade_color') // '');
	my $size_col     = $self->param('size')     // '';
	my $series_col   = $self->param('series')   // '';
	my $scheme       = $self->param('scheme')   // 'tableau10';

	# tiles= names a source from tile_sources in config; an arbitrary URL is
	# never accepted so a crafted share link cannot redirect tiles fetches.
	my $tile_url_override;
	if (length $tiles_name) {
		my $sources = $self->app->config('tile_sources') // {};
		unless (exists $sources->{$tiles_name}) {
			return $self->render(
				text   => $self->_i18n('error_map_tiles_unknown', $tiles_name),
				status => 400,
			);
		}
		$tile_url_override = $sources->{$tiles_name}{url};
	}

	my $zoom_val;
	if (length $zoom_raw && $zoom_raw =~ /\A\d+\z/) {
		$zoom_val = int $zoom_raw;
		$zoom_val = 0  if $zoom_val < 0;
		$zoom_val = 19 if $zoom_val > 19;
	}

	my $max_zoom_val;
	if (length $max_zoom_raw && $max_zoom_raw =~ /\A\d+\z/) {
		$max_zoom_val = int $max_zoom_raw;
		$max_zoom_val = 0  if $max_zoom_val < 0;
		$max_zoom_val = 28 if $max_zoom_val > 28;
	} else {
		my $cfg_max_zoom = $self->app->config('map_max_zoom');
		$max_zoom_val = int($cfg_max_zoom)
			if defined($cfg_max_zoom) && $cfg_max_zoom =~ /\A\d+\z/;
	}

	my $by_location = length $loc_col;

	my ($loc_text) = _map_loc_text($loc_text_raw);
	return $self->render(text => $self->_i18n('error_map_loc_text', $Database::BI::Model::Geocode::PLACE_TEXT_MAX, $loc_text_raw), status => 400)
		unless defined $loc_text;

	my $bounds_level;
	if (length $bounds_raw) {
		$bounds_level = _map_bounds_level($bounds_raw);
		return $self->render(text => $self->_i18n('error_map_bounds_unknown',
			join(', ', Database::BI::Model::Boundary->levels), $bounds_raw), status => 400)
			unless defined $bounds_level;
	}

	return $self->render(text => $self->_i18n('error_map_source'), status => 400)
		unless $by_location || length($lat_col) || length($lon_col);
	return $self->render(text => $self->_i18n('error_map_coordinates'), status => 400)
		if !$by_location && (!length($lat_col) || !length($lon_col));

	my ($src, $records, $columns) = $self->_run_pipeline_source;
	return $self->render(text => 'Could not open data source', status => 404)
		unless defined $records;

	eval { ($records, $columns) = $self->_apply_calc_fields($records, $columns) };
	if ($@) {
		(my $e = $@) =~ s/ at \S+ line \d+\.?\n?$//;
		return $self->render(text => $e, status => 400);
	}

	# geocode= says when the places not in the cache yet are looked up: 'wait'
	# in this request, before the page is sent; 'cached' not at all, so the map
	# shows what the cache knows (where Cancel leads).  Without it, a page a
	# browser navigated to (a GET whose Accept names text/html, which fetch()
	# and scripts do not send) asks nothing here: it lists the places for the
	# page, which looks them up one at a time with a progress bar.  Any other
	# client waits, as every client did before.
	my $geocode_mode = $self->param('geocode') // '';
	return $self->render(text => $self->_i18n('error_map_geocode_mode', $geocode_mode), status => 400)
		unless $geocode_mode =~ /\A(?:wait|cached|)\z/;
	my $progress = ($by_location || defined($bounds_level)) && !length($geocode_mode)
		&& $self->req->method eq 'GET'
		&& ($self->req->headers->accept // '') =~ m{\btext/html\b};

	return unless $self->_reduce_or_render(\$records, \$columns);

	my %col_set = map { $_ => 1 } @{ $columns };
	my %loc_set = map { $_ => 1 } @loc_cols;
	my @popup = grep { length($_) && !$loc_set{$_} && $col_set{$_} }
		@{ $self->every_param('popup') };

	# Marker colour params.  color= applies explicit threshold rules;
	# series= colours one value per distinct category from scheme=, which is the
	# categorical form the other chart pages already offer.
	my $color_col     = $self->param('color') // '';
	my $color_def_raw = $self->param('color_default') // '';
	my ($color_rules, $color_default) =
		_parse_color_rules($self->every_param('color_rule'), $color_def_raw);

	if (length($color_col) && !$col_set{$color_col}) {
		return $self->render(text => "Column not found: $color_col", status => 400);
	}
	return $self->render(text => 'Use either color= or series=, not both', status => 400)
		if length($color_col) && length($series_col);
	return $self->render(text => "Column not found: $size_col", status => 400)
		if length($size_col) && !$col_set{$size_col};

	my (@series_cats, $series_palette);
	if (length $series_col) {
		return $self->render(text => "Column not found: $series_col", status => 400)
			unless $col_set{$series_col};
		return $self->render(text => "Unknown colour scheme: $scheme", status => 400)
			unless $SCATTER_SCHEMES{$scheme};

		$series_palette = $CATEGORY_PALETTES{$scheme} // $CATEGORY_PALETTES{tableau10};
		my %seen;
		@series_cats = grep { !$seen{$_}++ } map {
			my $value = $_->{$series_col};
			defined($value) ? "$value" : '';
		} @$records;

		# A legend longer than two cycles of the palette helps nobody; the
		# remaining values keep a palette colour but are not listed.
		my $limit = @$series_palette * 2;
		@series_cats = @series_cats[0 .. $limit - 1] if @series_cats > $limit;

		$color_col   = $series_col;
		$color_rules = [
			map {
				{
					op    => 'eq',
					val   => $series_cats[$_],
					color => $series_palette->[ $_ % @$series_palette ],
				}
			} 0 .. $#series_cats
		];
		$color_default = $series_palette->[0];
	}

	my %options;
	$options{popup}         = \@popup       if @popup;
	$options{color_col}     = $color_col    if length $color_col;
	$options{color_rules}   = $color_rules  if @$color_rules;
	$options{color_default} = $color_default;
	$options{size}          = $size_col     if length $size_col;
	$options{scheme}        = $scheme       if length $series_col;
	my $max = $self->param('max');
	$options{max}      = $max            if defined($max) && $max =~ /\A\d+\z/ && $max > 0;
	$options{zoom}     = $zoom_val       if defined $zoom_val;
	$options{max_zoom} = $max_zoom_val   if defined $max_zoom_val;
	$options{tile_url} = $tile_url_override if defined $tile_url_override;
	$options{heat}     = 1               if $heat;
	$options{bounds}   = $bounds_level   if defined $bounds_level;
	$options{weight}   = $weight_col     if length($weight_col) && $col_set{$weight_col};
	# Colour shade: a column to fill the outlines by, and the colour to shade
	$options{shade}    = $shade_col      if length($shade_col) && $col_set{$shade_col};
	$options{shade_color} = $shade_color if defined($shade_color) && defined($options{shade});
	$options{lookup}   = 0               if $progress || $geocode_mode eq 'cached';

	# Each place that could not be plotted, and each marker with more rows
	# than its popup lists, links to its rows in the table, as a bar drills
	# into its category: the table this map came from, with
	# the place's filters added, and back2= to return here.
	my $rows_base = ($back =~ m{\A(?:https?://[^/]+)?/(?:open\?|view/)}) ? $back
		: $self->_spec_to_url($self->param('l') // '');
	my $here = $self->req->url->path_query;
	my $rows_url = sub {
		my ($filters) = @_;
		return '' if $rows_base eq '/' || !@{$filters};
		my $sep = ($rows_base =~ /\?/) ? '&' : '?';
		return $rows_base . $sep . join('&',
			(map { 'f=' . url_escape(encode('UTF-8', $_)) } @{$filters}),
			'back2=' . url_escape($here),
			'back2_label=' . url_escape('Back to map'),
		);
	};
	$options{rows_url} = $rows_url;

	my $result = _map_data($self, 
		$records, $columns,
		($by_location ? { loc => [ @loc_cols ], loc_text => $loc_text } : { lat => $lat_col, lon => $lon_col }),
		\%options,
		$self->param('l') // '',
		undef,
	);

	return $self->render(text => $result->{error}, status => $result->{status})
		if $result->{error};

	my ($source_url, $source_accessed) = $self->_url_attribution;
	my ($platform, $language) = $self->_resolve_template;

	my @unplotted = map {
		my $entry = { %{$_} };
		$entry->{url} = $rows_url->($entry->{filters});
		$entry;
	} @{ $result->{unplotted} // [] };
	my $unplotted_rows = 0;
	$unplotted_rows += $_->{rows} for @unplotted;

	# This page with geocode= set to $mode, or without it for undef.
	my $here_with = sub {
		my ($mode) = @_;
		my $url = $self->req->url->clone;
		$url->query->remove('geocode');
		$url->query->append(geocode => $mode) if defined $mode;
		return $url->path_query;
	};

	# The places to look up, each signed so that /geo/lookup asks only what a
	# map page listed: without that, any page on the web could post a string
	# for this server to send to OpenStreetMap.
	my @pending = $progress ? @{ $result->{pending} // [] } : ();
	# The points whose outline is not known yet go on the same list,
	# after the places, each signed with its level for /geo/boundary.
	my @bounds_pending = $progress ? @{ $result->{bounds_pending} // [] } : ();
	my @messages = @{ $result->{messages} };
	@messages = grep { $_->{key} ne 'warn_map_bounds_pending' } @messages if @bounds_pending;
	my %progress;
	if (@pending || @bounds_pending) {
		my $json = to_json([
			(map { { place => $_, sig => _geo_lookup_sig($self, $_) } } @pending),
			(map { {
				point => $_,
				level => $result->{bounds_level},
				sig   => _geo_boundary_sig($self, $result->{bounds_level}, $_),
			} } @bounds_pending),
		]);
		$json =~ s{</}{<\\/}g;
		%progress = (
			geocode_pending      => scalar(@pending) + scalar(@bounds_pending),
			geocode_places       => scalar @pending,
			geocode_outlines     => scalar @bounds_pending,
			geocode_pending_json => $json,
			geocode_done_url     => $here_with->(undef),
			geocode_cached_url   => $here_with->('cached'),
			geocode_wait_url     => $here_with->('wait'),
		);
	}

	# After Cancel, the places left are offered again.
	$progress{geocode_retry_url} = $here_with->(undef)
		if $geocode_mode eq 'cached' && grep { $_->{reason} eq 'later' } @unplotted;

	$self->render(
		handler         => 'tt',
		template        => "$platform/$language/map",
		%progress,
		unplotted       => \@unplotted,
		unplotted_rows  => $unplotted_rows,
		unplotted_url   => $rows_url->($result->{unplotted_filters} // []),
		# Where the outlines and the markers do not pair off, each with a link
		# to its rows
		bounds_groups   => [ map { +{ %{$_}, url => $rows_url->($_->{filters}) } } @{ $result->{bounds_groups} // [] } ],
		# The rows whose place has no outline, and this page again to
		# look those outlines up (as it was opened: waiting, or with progress)
		bounds_left_url  => $rows_url->($result->{bounds_left_filters} // []),
		bounds_left_rows => $result->{bounds_left_rows},
		bounds_left      => scalar(@{ $result->{bounds_pending} // [] }),
		bounds_retry_url => $here_with->($geocode_mode eq 'wait' ? 'wait' : undef),
		format          => 'html',
		title           => $result->{title},
		extra_head      => $result->{map_head},
		map_body        => $result->{map_body},
		messages        => \@messages,
		marker_count    => $result->{marker_count},
		bounds_drawn    => $result->{bounds_drawn},
		bounds_heat     => $result->{bounds_heat},
		bounds_noun     => $result->{bounds_noun},
		bounds_as_markers => $result->{bounds_as_markers},
		bounds_shade    => $result->{bounds_shade},
		bounds_shade_as => $result->{bounds_shade_as},
		bounds_weight   => $result->{bounds_weight},
		row_count       => $result->{row_count},
		source_rows     => $result->{source_rows},
		loc_col         => $result->{loc_col},
		loc_many        => (@loc_cols > 1 ? 1 : 0),
		loc_text        => $result->{loc_text},
		lat_col         => $result->{lat_col},
		lon_col         => $result->{lon_col},
		backend         => $result->{backend},
		chart           => $result->{chart},
		chart_json      => $self->_chart_json($result->{chart}),
		back_url        => ($back2 // $back),
		back_label      => ($back2 ? ($back2_lbl || 'Back') : 'Back to table'),
		($back2 ? (back2_url => $back, back2_label => 'Back to table') : ()),
		source_url      => $source_url,
		source_accessed => $source_accessed,
		language        => $language,
	);
}

# _geo_lookup_sig($self, $place) -> $hex
#
# What the map page signs each place it lists with, and /geo/lookup checks.
# The key is the application's secret, which BI.pm makes at random for each
# start unless the config names one, so a list outlives neither a restart nor
# another installation.
sub _geo_lookup_sig :Protected ($self, $place) {
	return hmac_sha256_hex(encode('UTF-8', "geo-lookup\0$place"), $self->app->secrets->[0]);
}

# _geo_boundary_sig($self, $level, $point) -> $hex
#
# The same for a point whose outline the map page lists.  Its own prefix, so a
# place's signature is never a point's.
sub _geo_boundary_sig :Protected ($self, $level, $point) {
	return hmac_sha256_hex(encode('UTF-8', "geo-boundary\0$level\0$point"), $self->app->secrets->[0]);
}

# ---------------------------------------------------------------------------
# POST /geo/boundary  point=<lat,lon>&level=<level>&sig=<sig>[&online=0]
#
# One point's outline, for the map page's progress bar: found as the map would
# find it, and remembered at once, so a run that is cancelled keeps what it
# found.  The point must carry the signature the map page gave it, or any page
# on the web could have this server send coordinates to OpenStreetMap.
# online=0 asks nothing, after OpenStreetMap has failed once.
#
# Replies 200 JSON:
#   { point, status => 'found' | 'nowhere' | 'held', stored => 0|1,
#     online_failed => 0|1, name }
# 'nowhere' is a point in no area of the level (at sea); 'held' could not be settled now
# and is asked again next time.
# 400 JSON { error } without point= or sig=, or with an unknown level=;
# 403 JSON { error } for a bad sig=.
# ---------------------------------------------------------------------------
sub geo_boundary ($self) {
	my $point = $self->param('point') // '';
	my $sig   = $self->param('sig')   // '';
	my $level = _map_bounds_level($self->param('level') // 'county');

	return $self->render(json => { error => $self->_i18n('error_geo_boundary_point') }, status => 400)
		unless length($point) && length($sig) && defined($level);
	return $self->render(json => { error => $self->_i18n('error_geo_boundary_unsigned') }, status => 403)
		unless secure_compare($sig, _geo_boundary_sig($self, $level, $point));

	my $online = ($self->param('online') // 1) ? 1 : 0;
	my $answer = eval { _map_boundary($self, $level, $online)->lookup_point($point) };
	return $self->render(json => { error => $self->_i18n('error_geo_boundary_point') }, status => 400)
		unless $answer;

	return $self->render(json => {
		point         => $point,
		status        => $answer->{status},
		stored        => ($answer->{status} eq 'held' ? 0 : 1),
		online_failed => (($answer->{status} eq 'held' && $answer->{asked}) ? 1 : 0),
		name          => $answer->{name},
	});
}

# ---------------------------------------------------------------------------
# POST /geo/lookup  place=<place>&sig=<sig>[&online=0]
#
# One place, for the map page's progress bar: looked up as the map would, and
# its answer saved in the shared place cache straight away, so a run that is
# cancelled or interrupted keeps every place it found.  The place must carry the
# signature the map page gave it.  online=0 keeps the lookup on this machine;
# the page sends it once OpenStreetMap has failed, so that each place left does
# not wait for it again.
#
# Replies 200 JSON:
#   { place, status => 'found' | 'not_found' | 'held' | 'refused',
#     stored => 0|1, online_failed => 0|1, messages => [ text ... ] }
# 'held' is a place that could not be looked up now (OpenStreetMap did not
# answer, or the geocoder is missing); it is not remembered, so the next map
# asks again.  stored says that the answer is in the cache: a found or
# not-found place the store refused to keep is 0.
# 400 JSON { error } without place= or sig=; 403 JSON { error } for a bad sig=.
# ---------------------------------------------------------------------------
sub geo_lookup ($self) {
	my $place = $self->param('place') // '';
	my $sig   = $self->param('sig')   // '';

	return $self->render(json => { error => $self->_i18n('error_geo_lookup_place') }, status => 400)
		unless length($place) && length($sig);
	return $self->render(json => { error => $self->_i18n('error_geo_lookup_unsigned') }, status => 403)
		unless secure_compare($sig, _geo_lookup_sig($self, $place));

	my $cfg     = $self->app->config;
	my $geocode = _map_geocoder($self, ($self->param('online') // 1) ? 1 : 0);
	my $models  = $self->_read_models;
	my $region  = _map_region($cfg);

	my $result = $geocode->resolve_values(
		[ $place ],
		cache => Database::BI::Model::Geocode->shared_cache_from_models($models),
		(defined($region) ? (region => $region) : ()),
		max   => 1,
	);

	my $status = $result->{points}{$place}		? 'found'
		: (grep { $_ eq $place } @{ $result->{unresolved} })	? 'not_found'
		: (grep { $_ eq $place } @{ $result->{skipped} })	? 'refused'
		:							  'held';

	# A place another tab answered meanwhile is in the cache already.
	my $stored = ($status eq 'found' || $status eq 'not_found') && !$result->{counts}{attempted};

	if ($result->{counts}{attempted} && $status ne 'held') {
		my $backend = $result->{backend};
		$stored = $self->_write_models(Database::BI::Model::Geocode->models_with_shared_cache(
			$models, { $place => $result->{cache}{$place} },
			(defined($backend) ? (backend => $backend) : ()),
			built => Database::BI::Controller::Dashboard::_iso8601_utc(),
		)) ? 1 : 0;
	}

	my @messages = map { $_->{text} } grep {
		$_->{key} ne 'warn_map_geocoder_unavailable_data'
	} @{ $result->{messages} };

	return $self->render(json => {
		place         => $place,
		status        => $status,
		stored        => $stored ? 1 : 0,
		online_failed => (grep { $_->{key} eq 'warn_map_geocoder_online_failed' } @{ $result->{messages} }) ? 1 : 0,
		messages      => \@messages,
	});
}

# _map_popup($heading, \@rows, \@columns, $limit, $more_url) -> $html
#
# The popup for one marker: what it is, how many rows it stands for, and the
# rows themselves.  A value every row shares is said once, as "Column: value";
# the columns that differ are a small table of at most $limit rows, in a box
# that scrolls, so a place with many rows does not cover the map.  The rest
# are counted, with a link to them in the table when $more_url is given.
# Leaflet treats a popup string as HTML, and a value out of a user's file is
# not markup, so every value is escaped here.
sub _map_popup {
	my ($heading, $rows, $columns, $limit, $more_url) = @_;

	my @rows = grep { ref($_) eq 'HASH' } @{ ref($rows) eq 'ARRAY' ? $rows : [] };
	my @cols = grep { defined($_) && !ref($_) && length($_) } @{ ref($columns) eq 'ARRAY' ? $columns : [] };
	$limit = _map_limit($limit, $DEFAULT_MAP_POPUP_ROWS);
	my $cell = sub { my $v = $_[0]->{ $_[1] }; (defined($v) && !ref($v)) ? $v : '' };

	my @lines = '<strong>' . xml_escape($heading // '') . '</strong>';
	push @lines, scalar(@rows) . ' rows' if @rows > 1;

	# The same in every row, or not.
	my (@shared, @differ);
	for my $col (@cols) {
		my %seen = map { $cell->($_, $col) => 1 } @rows;
		if (keys(%seen) > 1) { push @differ, $col }
		elsif (@rows)        { push @shared, [ $col, $cell->($rows[0], $col) ] }
	}
	push @lines, map { xml_escape($_->[0]) . ': ' . xml_escape($_->[1]) }
		grep { length $_->[1] } @shared;

	my $html = join('<br>', @lines);
	return $html unless @differ;

	# The box keeps its size and scroll inline, one style a marker, so a page
	# without the stylesheet still cannot be covered; the cells' spacing is
	# .bi-map-popup-rows in the page's stylesheet, not repeated in every cell.
	my @shown = @rows > $limit ? @rows[0 .. $limit - 1] : @rows;
	$html .= '<div class="bi-map-popup-rows" style="max-height:14em;overflow:auto">'
		. '<table><tr>' . join('', map { '<th>' . xml_escape($_) . '</th>' } @differ) . '</tr>'
		. join('', map {
			my $row = $_;
			'<tr>' . join('', map { '<td>' . xml_escape($cell->($row, $_)) . '</td>' } @differ) . '</tr>';
		} @shown)
		. '</table></div>';

	if (my $more = @rows - @shown) {
		$html .= "<div>and $more more"
			. ((defined($more_url) && length($more_url))
				? ': <a href="' . xml_escape($more_url) . '">show all ' . scalar(@rows) . ' in the table</a>'
				: '')
			. '</div>';
	}

	return $html;
}

# _map_size_range($records, \@markers, $col) -> ($min, $max)
#
# The numeric range of the bubble-size column across the markers that will be
# drawn, or an empty list when the column is absent or has no numeric values.
sub _map_size_range {
	my ($records, $markers, $col) = @_;
	return () unless defined($col) && length($col);

	my ($min, $max);
	for my $marker (@$markers) {
		my $row = $records->[ $marker->{first_row} ];
		next unless defined $row;
		my $value = Database::BI::Controller::Dashboard::_numeric_cell($row->{$col} // '');
		next unless defined $value;
		$min = $value if !defined($min) || $value < $min;
		$max = $value if !defined($max) || $value > $max;
	}

	return ($min, $max);
}

# _map_radius($value, $min, $max) -> $pixels
#
# A bubble radius for one marker: 6..30 px across the plotted range, and the
# midpoint for a column that is constant or has no numeric value.  Pixels, not
# metres: a circle over the same place must not grow as the reader zooms in.
sub _map_radius {
	my ($value, $min, $max) = @_;

	return 10 unless defined $value;
	return 10 unless defined($min) && defined($max) && $max > $min;

	my $fraction = ($value - $min) / ($max - $min);
	$fraction = 0 if $fraction < 0;
	$fraction = 1 if $fraction > 1;

	return int(6 + $fraction * 24 + 0.5);
}

# _map_limit($value, $default) -> $integer
#
# A positive integer from a config value or request parameter, or the default.
# An absent, empty or nonsensical map setting is an operator's typo, not a data
# error, so the page falls back instead of refusing.
sub _map_limit {
	my ($value, $default) = @_;

	return $default unless defined($value) && ($value =~ /\A\d{1,$MAX_WHOLE_NUMBER_DIGITS}\z/) && ($value > 0);

	return $value + 0;
}

# _parse_color($str) -> $color_or_undef
#
# Accepts a lowercase CSS named color from a fixed whitelist, or a hex color
# string in #rgb or #rrggbb form.  Returns the normalised lowercase string or
# undef when the input is invalid.
sub _parse_color {
	my ($c) = @_;
	return undef unless defined($c) && length($c);
	$c = lc $c;
	return $c if $NAMED_COLORS{$c};
	return $c if $c =~ /\A#[0-9a-f]{3}\z/;
	return $c if $c =~ /\A#[0-9a-f]{6}\z/;
	return undef;
}

# _parse_color_rules(\@raw_rules, $default_raw) -> (\@rules, $default_color)
#
# Parses the ?color_rule=op:threshold:color repeatable param list and the
# optional ?color_default=color param into a structured rules array and a
# fallback colour.  Invalid rule entries are silently dropped.
sub _parse_color_rules {
	my ($raw_rules, $default_raw) = @_;
	my $default_color = _parse_color($default_raw // '') // $DEFAULT_MARKER_COLOR;
	my @rules;
	for my $raw (@{ $raw_rules // [] }) {
		my ($op, $val, $color_str) = split /:/, $raw, 3;
		next unless defined($op) && defined($val) && defined($color_str);
		$op = lc $op;
		next unless $op =~ /\A(?:gt|ge|lt|le|eq|ne)\z/;
		my $color = _parse_color($color_str);
		next unless defined $color;
		push @rules, { op => $op, val => $val, color => $color };
	}
	return (\@rules, $default_color);
}

# _map_colour_entries($color_col, \@rules, $default, $is_series) -> @entries
#
# The colour key of a map, as { color, label, group }: one entry for each rule,
# and Other for the default colour.  A series (series= with a scheme) is
# listed by value, with no Other: its values past the palette's two cycles
# take a palette colour but are not listed.  group names the entry for
# _color_rule_index's answer ("rule<N>", or "other"), which is how HTML::OSM
# lists only the entries in view.
sub _map_colour_entries {
	my ($color_col, $rules, $default, $is_series) = @_;

	my %op_label = (gt => '>', ge => '>=', lt => '<', le => '<=', eq => '=', ne => '!=');
	my @entries;
	$rules = [] unless ref($rules) eq 'ARRAY';
	for my $index (0 .. $#{$rules}) {
		my $rule = $rules->[$index];
		next unless ref($rule) eq 'HASH';
		my $val  = $rule->{val} // '';
		push @entries, {
			color => $rule->{color},
			label => $is_series
				? (length($val) ? $val : '(blank)')
				: "$color_col " . ($op_label{ $rule->{op} // '' } // $rule->{op} // '') . " $val",
			group => "rule$index",
		};
	}
	push @entries, { color => $default, label => 'Other', group => 'other' }
		if @entries && !$is_series;
	return @entries;
}

# _map_key($self, $color_col, \@rules, $default, $is_series, $size_col, \@range)
#     -> (legend => \@entries, legend_title => $title, legend_empty => $text)
#
# What HTML::OSM is given to draw a map's key: the colour entries, each with
# its group so the key lists only what is in view, then two or three bubble
# sizes when a size column is set (those are always listed: they say what a
# size means, wherever the reader is).  The title is the colour column, or
# the size column when there is no colour; with both, each size is labelled
# with its column.  The colours go to HTML::OSM as hex, which is all it takes.
sub _map_key :Protected ($self, $color_col, $rules, $default, $is_series, $size_col, $range) {
	my @legend = map {
		{ label => $_->{label}, colour => _color_hex($_->{color}), group => $_->{group} }
	} (length($color_col) ? _map_colour_entries($color_col, $rules, $default, $is_series) : ());

	my ($min, $max) = @{ $range // [] };
	if (length($size_col) && defined($min)) {
		my @values = ($max > $min) ? ($min, ($min + $max) / 2, $max) : ($min);
		for my $value (@values) {
			my $text = 0 + sprintf('%.4g', $value);
			push @legend, {
				label  => (@legend && length($color_col) ? "$size_col $text" : "$text"),
				colour => (length($color_col) ? $MAP_SIZE_KEY_COLOR : _color_hex($default)),
				radius => _map_radius($value, $min, $max),
			};
		}
	}

	return () unless @legend;
	return (
		legend       => \@legend,
		legend_title => (length($color_col) ? $color_col : $size_col),
		legend_empty => $self->_i18n('map_legend_empty'),
	);
}

# _color_rule_index($value, \@rules) -> $index | undef
#
# The index of the first rule that matches $value, or undef when none does
# (the marker takes the default colour).  _apply_color_rule says the colour.
sub _color_rule_index {
	my ($value, $rules) = @_;
	$value //= '';
	$rules = [] unless ref($rules) eq 'ARRAY';
	for my $index (0 .. $#{$rules}) {
		next unless ref($rules->[$index]) eq 'HASH';
		my ($op, $threshold) = @{ $rules->[$index] }{qw(op val)};
		$op        //= '';
		$threshold //= '';
		my $match;
		if (	$value     =~ /\A-?\d+(?:\.\d+)?\z/ &&
			$threshold =~ /\A-?\d+(?:\.\d+)?\z/) {
			my ($num_val, $num_thr) = ($value + 0, $threshold + 0);
			$match = ($op eq 'gt' && $num_val >  $num_thr)
			      || ($op eq 'ge' && $num_val >= $num_thr)
			      || ($op eq 'lt' && $num_val <  $num_thr)
			      || ($op eq 'le' && $num_val <= $num_thr)
			      || ($op eq 'eq' && $num_val == $num_thr)
			      || ($op eq 'ne' && $num_val != $num_thr);
		} else {
			$match = ($op eq 'eq' && lc($value) eq lc($threshold))
			      || ($op eq 'ne' && lc($value) ne lc($threshold));
		}
		return $index if $match;
	}
	return undef;
}

# _apply_color_rule($value, \@rules, $default_color) -> $color
#
# Returns the first colour whose rule matches $value, or $default_color.
# Numeric comparisons are used when both sides look like plain numbers.
sub _apply_color_rule {
	my ($value, $rules, $default) = @_;
	my $index = _color_rule_index($value, $rules);
	return defined($index) ? $rules->[$index]{color} : $default;
}

# _marker_icon($color) -> $data_uri
#
# Returns a data:image/svg+xml URI for a 32x32 teardrop pin icon whose fill is
# $color.  The icon anchor is [16,32] (HTML::OSM's hardcoded default), so the
# path tip lands at the bottom centre of the bounding box.
sub _marker_icon {
	my ($color) = @_;
	$color //= $DEFAULT_MARKER_COLOR;

	# Commas in path data avoid spaces that would need percent-encoding.
	my $svg =
		"<svg xmlns='http://www.w3.org/2000/svg' width='32' height='32' viewBox='0 0 32 32'>" .
		"<path d='M16,0C10,0,5,5,5,12C5,21,16,32,16,32C16,32,27,21,27,12C27,5,22,0,16,0Z'" .
		" fill='$color' stroke='#444' stroke-width='1.5'/>" .
		"<circle cx='16' cy='12' r='5' fill='white' opacity='0.65'/>" .
		"</svg>";

	# Minimal percent-encoding for a data: URI (RFC 2397).
	$svg =~ s/#/%23/g;
	$svg =~ s/</%3C/g;
	$svg =~ s/>/%3E/g;
	$svg =~ s/ /%20/g;

	return "data:image/svg+xml,$svg";
}

# _color_hex($color) -> $hex
#
# add_circle_marker() accepts hex colours only, while _parse_color() also
# allows a fixed set of CSS names for the icon path.  Translate the names so a
# colour rule means the same thing on a bubble map as on a pin map.
sub _color_hex {
	my ($color) = @_;

	return $DEFAULT_MARKER_COLOR unless defined($color) && length($color);
	return $color if $color =~ /\A#[0-9a-f]{3}(?:[0-9a-f]{3})?\z/;

	return $NAMED_COLOR_HEX{$color} // $DEFAULT_MARKER_COLOR;
}


1;

__END__

=encoding utf8

=head1 NAME

Database::BI::Controller::Geo - maps and places

=head1 VERSION

0.028.0

=head1 DESCRIPTION

The map page, its markers, outlines and key, and the stored geocoding choices.

This class inherits L<Database::BI::Controller::Dashboard>, which holds the data pipeline and the
helpers every page shares.  The routes that reach its actions are in
L<Database::BI>.  What each action takes and returns is documented in
L<Database::BI::Controller::Dashboard>.

=head1 AUTHOR

Nigel Horne C<< <njh@nigelhorne.com> >>

=head1 LICENCE AND COPYRIGHT

Copyright 2026 Nigel Horne.

Usage is subject to the GPL2 licence terms.
If you use it,
please let me know.

=cut
