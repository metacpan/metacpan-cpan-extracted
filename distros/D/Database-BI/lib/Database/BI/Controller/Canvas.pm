package Database::BI::Controller::Canvas;

use strict;
use warnings;

our $VERSION = '0.028.1';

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
our (@CROSS_ROW_MENU, $DEFAULT_JOIN_MAX_ROWS, $MARIADB_SPEC_RE, $MAX_HISTOGRAM_BINS, @MEASURE_FNS);
BEGIN {
	no warnings 'once';
	*CROSS_ROW_MENU = \@Database::BI::Controller::Dashboard::CROSS_ROW_MENU;
	*DEFAULT_JOIN_MAX_ROWS = \$Database::BI::Controller::Dashboard::DEFAULT_JOIN_MAX_ROWS;
	*MARIADB_SPEC_RE = \$Database::BI::Controller::Dashboard::MARIADB_SPEC_RE;
	*MAX_HISTOGRAM_BINS = \$Database::BI::Controller::Dashboard::MAX_HISTOGRAM_BINS;
	*MEASURE_FNS = \@Database::BI::Controller::Dashboard::MEASURE_FNS;
}

Readonly my %ANALYSIS_KEYS => map { $_ => 1 } qw(id version created updated name datasets joins combines fields measures params visuals layout bookmarks hierarchies alerts recipe);

# What a text card on a canvas may be styled with.  The fonts are ones browsers
# already have, so a card needs no CDN, and a stored card names a font by its
# key: only the CSS written here ever reaches a style attribute.
Readonly my @TEXT_FONTS => (
	{ value => '',          label => 'Same as the page', css => '' },
	{ value => 'arial',     label => 'Arial',            css => 'Arial, Helvetica, sans-serif' },
	{ value => 'georgia',   label => 'Georgia',          css => 'Georgia, "Times New Roman", serif' },
	{ value => 'times',     label => 'Times New Roman',  css => '"Times New Roman", Times, serif' },
	{ value => 'verdana',   label => 'Verdana',          css => 'Verdana, Geneva, sans-serif' },
	{ value => 'trebuchet', label => 'Trebuchet MS',     css => '"Trebuchet MS", Helvetica, sans-serif' },
	{ value => 'courier',   label => 'Courier New',      css => '"Courier New", Courier, monospace' },
);

Readonly my %TEXT_FONT_CSS  => map { $_->{value} => $_->{css} } grep { length $_->{value} } @TEXT_FONTS;

Readonly my %TEXT_ALIGNS    => map { $_ => 1 } qw(left center right);

Readonly my $MIN_TEXT_POINTS => 8;

Readonly my $MAX_TEXT_POINTS => 96;

Readonly my $MAX_TEXT_CHARS  => 20_000;

Readonly my $TEXT_TITLE_CHARS => 60;

# A canvas's combines entry: a source spec, as a view's stacked c= is.
Readonly my $CANVAS_COMBINE_RE => qr/\A(?:path|table|url|redis|mariadb):/i;

# MariaDB spec: mariadb:server/table, where server names an entry in the
# mariadb_servers configuration.  A spec travels in URLs, links and saved
# canvases, so it holds no address or password.  It has no '|', which also lets
# it be the right side of a j= join.
# A recipe longer than this is refused (Database::BI::Recipe says so too).
Readonly my $RECIPE_MAX_BYTES  => 262_144;

# The most files one "files" pattern in a recipe may name.
Readonly my $RECIPE_MAX_FILES  => 1_000;

# Default share token lifetime: 30 days in seconds.
Readonly my $SHARE_TOKEN_TTL => 30 * 86_400;

# The canvas is a 12-column CSS grid; a layout entry addresses cells in it.
# Shared by _validate_layout and by the layout precompute in canvas_render.
Readonly my $GRID_COLUMNS => 12;

# How many grid rows one visual may span.  A row is at least 15rem tall (see
# grid-auto-rows in templates/web/en/canvas.html.tt), so this is also a cap on
# how tall a single visual can be made from the canvas.
Readonly my $MAX_ROW_SPAN => 6;

# _validate_layout($self, $layout_or_undef) -> $error_string_or_undef
#
# A layout entry is { visual, x, y, w, h } -- the grid position of one visual
# on the canvas.  The canvas PATCHes these straight out of a drag, so they are
# untrusted input like every other field: reject anything that is not a whole
# number of columns or rows inside the grid, rather than store a position that
# renders as "span 0" or runs off the right-hand edge.
sub _validate_layout :Protected ($self, $layout) {
	return undef unless defined $layout;
	return 'layout must be an array' unless ref $layout eq 'ARRAY';

	my $n = 0;
	my @placed;   # the cells already spoken for, to reject an overlap
	for my $lp (@$layout) {
		$n++;
		return "layout entry $n must be a hash" unless ref $lp eq 'HASH';
		for my $f (qw( visual x y w h )) {
			return "layout entry $n is missing $f" unless defined $lp->{$f};
			return "layout entry $n: $f must be a whole number"
				if ref $lp->{$f} || $lp->{$f} !~ /\A\d+\z/;
		}
		return "layout entry $n: x must be between 1 and $GRID_COLUMNS"
			unless $lp->{x} >= 1 && $lp->{x} <= $GRID_COLUMNS;
		return "layout entry $n: y must be at least 1"
			unless $lp->{y} >= 1;
		return "layout entry $n: w must be between 1 and $GRID_COLUMNS"
			unless $lp->{w} >= 1 && $lp->{w} <= $GRID_COLUMNS;
		return "layout entry $n: h must be between 1 and $MAX_ROW_SPAN"
			unless $lp->{h} >= 1 && $lp->{h} <= $MAX_ROW_SPAN;
		return "layout entry $n: x + w - 1 must not exceed $GRID_COLUMNS"
			if $lp->{x} + $lp->{w} - 1 > $GRID_COLUMNS;

		# Two visuals cannot hold the same cell: the canvas is a grid of positions,
		# and an overlapping layout renders one visual on top of another.  The
		# canvas pushes the cards a drop lands on out of the way before it PATCHes,
		# so this rejects a hand-written or stale layout rather than a drag.
		for my $p (@placed) {
			next unless $p->{x} < $lp->{x} + $lp->{w} && $lp->{x} < $p->{x} + $p->{w};
			return "layout entry $n overlaps an earlier entry"
				if $p->{y} < $lp->{y} + $lp->{h} && $lp->{y} < $p->{y} + $p->{h};
		}
		push @placed, { x => $lp->{x}, y => $lp->{y}, w => $lp->{w}, h => $lp->{h} };
	}

	return undef;
}

# _validate_analysis($self, \%doc) -> $error_string_or_undef
#
# Structural validation of a saved-analysis document.  Called on create, on
# replace and on import; analyses_patch validates the keys it is given instead,
# so that a PATCH of one field cannot fail because of another field it never
# read.
sub _validate_analysis :Protected ($self, $doc) {
	for my $required (qw(name datasets)) {
		return "Missing required field: $required" unless defined $doc->{$required};
	}
	return _validate_analysis_parts($self, $doc);
}

# _drop_unknown_keys(\%doc) -> void
#
# Only these keys are ever read back, so anything else a client sends is not kept
# on any write: the POD promises this, and a store should not grow what nothing uses.
sub _drop_unknown_keys {
	my $doc = $_[0];

	delete @{$doc}{ grep { !$ANALYSIS_KEYS{$_} } keys %$doc };
}

# _validate_analysis_parts($self, \%doc) -> $error_string_or_undef
#
# Checks only the keys present, which is all a PATCH may be judged on.  This body
# is whatever a client sent, so nothing about the shape of a value is assumed.
sub _validate_analysis_parts :Protected ($self, $doc) {
	if (exists $doc->{name}) {
		return 'Missing required field: name'
			unless defined $doc->{name} && !ref $doc->{name} && length $doc->{name};
	}
	if (exists $doc->{datasets}) {
		return 'Missing required field: datasets'
			unless ref $doc->{datasets} eq 'ARRAY' && @{ $doc->{datasets} };
		for my $ds (@{ $doc->{datasets} }) {
			return 'Each dataset entry must have a spec field'
				unless ref $ds eq 'HASH' && defined $ds->{spec} && !ref $ds->{spec} && length $ds->{spec};
			return qq{"$ds->{spec}" is not a valid spec (must start with table:, path:, url:, or redis:, or be mariadb:server/table)}
				unless $ds->{spec} =~ m{\A(?:table:|path:|url:|redis:)} || $ds->{spec} =~ $MARIADB_SPEC_RE;
		}
	}
	if (defined $doc->{version}) {
		return sprintf(Database::BI::Controller::Dashboard::_message_text('error_analysis_version'), $doc->{version})
			unless !ref $doc->{version} && $doc->{version} =~ /\A\d+\z/ && $doc->{version} <= 1;
	}
	for my $key (qw( visuals joins measures combines bookmarks layout hierarchies )) {
		if (defined $doc->{$key}) {
			return "$key must be an array"
				unless ref $doc->{$key} eq 'ARRAY';
		}
	}
	for my $key (qw( visuals joins )) {
		next unless defined $doc->{$key};
		return "Each entry in $key must be an object"
			if grep { ref $_ ne 'HASH' } @{ $doc->{$key} };
	}
	my $lerr = _validate_layout($self, $doc->{layout});
	return $lerr if $lerr;
	if (defined $doc->{fields}) {
		return 'fields must be a hash'
			unless ref $doc->{fields} eq 'HASH';
	}
	if (defined $doc->{params}) {
		return 'params must be a hash'
			unless ref $doc->{params} eq 'HASH';
	}
	if (defined $doc->{alerts}) {
		my $aerr = _alerts_error($doc->{alerts});
		return $aerr if $aerr;
	}
	if (defined $doc->{recipe}) {
		return Database::BI::Controller::Dashboard::_message_text('error_recipe_stored') unless _stored_recipe_ok($doc->{recipe});
	}
	return undef;
}

# _stored_recipe_ok($recipe) -> $bool
#
# A canvas made by a recipe keeps it ({ title, text, set }), so Run recipe again
# can make the canvas afresh.  Only that shape is kept: the text is run again,
# so it must be text, and set holds plain values.
sub _stored_recipe_ok {
	my ($r) = @_;
	return 0 unless ref $r eq 'HASH';
	return 0 unless defined $r->{title} && !ref $r->{title} && length $r->{title};
	return 0 unless defined $r->{text} && !ref $r->{text} && length($r->{text}) <= $RECIPE_MAX_BYTES;
	return 0 if defined $r->{set} && ref $r->{set} ne 'HASH';
	return 0 if grep { ref } values %{ $r->{set} // {} };
	return 1;
}

# _analysis_to_url($self, \%analysis) -> $url_string_or_undef
#
# Reconstructs a /join?l=...&j=...&f=... URL from a saved analysis.
# Used by canvas_render to redirect when no visuals exist yet.
sub _analysis_to_url :Protected ($self, $a) {
	my @datasets = @{ $a->{datasets} // [] };
	return undef unless @datasets;

	my $left_spec = $datasets[0]{spec} or return undef;
	my @params = ('l=' . url_escape($left_spec));

	# Build an alias->spec lookup for join resolution
	my %spec_by_alias;
	for my $ds (@datasets) {
		$spec_by_alias{ $ds->{alias} // '' } = $ds->{spec} // '';
	}

	for my $j (@{ $a->{joins} // [] }) {
		next unless ref $j eq 'HASH';
		my $right_spec = $spec_by_alias{ $j->{right} // '' } // '';
		next unless $right_spec;
		push @params, 'j=' . url_escape(
			join('|', $right_spec, $j->{left_key}//'', $j->{right_key}//'')
		);
	}

	# Filters from all datasets
	for my $ds (@datasets) {
		next unless ref $ds->{filters} eq 'ARRAY';
		for my $f (@{ $ds->{filters} }) {
			push @params, 'f=' . url_escape(encode('UTF-8', $f));
		}
	}

	return '/join?' . join('&', @params);
}

# GET /api/analyses
sub analyses_list ($self) {
	my $analyses = $self->_read_analyses;
	my @list = map {
		my $a = $analyses->{$_};
		{ id => $_, name => $a->{name}, datasets => $a->{datasets},
		  updated => $a->{updated},
		  (ref $a->{recipe} eq 'HASH' && defined $a->{recipe}{title} ? (recipe => $a->{recipe}{title}) : ()) }
	} sort keys %$analyses;
	$self->render(json => { analyses => \@list });
}

# POST /api/analyses
sub analyses_create ($self) {
	my $lock = $self->_analyses_lock;	# read, change and write as one step
	my $body = eval { decode_json($self->req->body) };
	return $self->render(json => { error => Database::BI::Controller::Dashboard::_analysis_json_error($@) }, status => 400)
		unless ref $body eq 'HASH';

	my $err = _validate_analysis($self, $body);
	return $self->render(json => { error => sprintf(Database::BI::Controller::Dashboard::_message_text('error_analysis_invalid'), $err) }, status => 400)
		if $err;

	my $analyses = $self->_read_analyses;
	unless ($self->_analyses_path) {
		return $self->render(json => { error => Database::BI::Controller::Dashboard::_message_text('error_analysis_storage') }, status => 503);
	}

	my $id;
	my $tries = 0;
	do { $id = $self->_gen_analysis_id; $tries++ }
		while (exists $analyses->{$id} && $tries < 100);

	$body->{id}      = $id;
	$body->{version} //= 1;
	$body->{created} = time();
	$body->{updated} = time();

	# Strip caller-supplied immutable fields except id/version/created/updated
	_drop_unknown_keys($body);

	$analyses->{$id} = $body;
	$self->_save_analyses_or_503($analyses) or return;

	$self->res->headers->location("/api/analyses/$id");
	$self->render(json => { id => $id, created => 1 }, status => 201);
}

# GET /api/analyses/:id
sub analyses_get ($self) {
	my $id = $self->stash('id') // '';
	return $self->render(json => { error => Database::BI::Controller::Dashboard::_message_text('error_analysis_id_invalid') }, status => 400)
		unless $id =~ /\A[A-Za-z0-9]+\z/;

	my $analyses = $self->_read_analyses;
	return $self->render(json => { error => sprintf(Database::BI::Controller::Dashboard::_message_text('error_analysis_not_found'), $id) }, status => 404)
		unless exists $analyses->{$id};

	$self->render(json => $analyses->{$id});
}

# PUT /api/analyses/:id  (full replace)
sub analyses_update ($self) {
	my $lock = $self->_analyses_lock;	# read, change and write as one step
	my $id = $self->stash('id') // '';
	return $self->render(json => { error => Database::BI::Controller::Dashboard::_message_text('error_analysis_id_invalid') }, status => 400)
		unless $id =~ /\A[A-Za-z0-9]+\z/;

	my $analyses = $self->_read_analyses;
	return $self->render(json => { error => sprintf(Database::BI::Controller::Dashboard::_message_text('error_analysis_not_found'), $id) }, status => 404)
		unless exists $analyses->{$id};

	my $body = eval { decode_json($self->req->body) };
	return $self->render(json => { error => Database::BI::Controller::Dashboard::_analysis_json_error($@) }, status => 400)
		unless ref $body eq 'HASH';

	my $err = _validate_analysis($self, $body);
	return $self->render(json => { error => sprintf(Database::BI::Controller::Dashboard::_message_text('error_analysis_invalid'), $err) }, status => 400)
		if $err;

	_drop_unknown_keys($body);
	$body->{id}      = $id;
	$body->{version} //= 1;
	$body->{created} = $analyses->{$id}{created} // time();
	$body->{updated} = time();

	$analyses->{$id} = $body;
	$self->_save_analyses_or_503($analyses) or return;

	$self->render(json => { id => $id, updated => 1 });
}

# PATCH /api/analyses/:id  (partial update -- merges supplied keys)
sub analyses_patch ($self) {
	my $lock = $self->_analyses_lock;	# read, change and write as one step
	my $id = $self->stash('id') // '';
	return $self->render(json => { error => Database::BI::Controller::Dashboard::_message_text('error_analysis_id_invalid') }, status => 400)
		unless $id =~ /\A[A-Za-z0-9]+\z/;

	my $analyses = $self->_read_analyses;
	return $self->render(json => { error => sprintf(Database::BI::Controller::Dashboard::_message_text('error_analysis_not_found'), $id) }, status => 404)
		unless exists $analyses->{$id};

	my $body = eval { decode_json($self->req->body) };
	return $self->render(json => { error => Database::BI::Controller::Dashboard::_analysis_json_error($@) }, status => 400)
		unless ref $body eq 'HASH';

	# Only the keys actually supplied are validated here: the canvas PATCHes
	# nothing but the layout (a drag) or the bookmarks, and a document that
	# fails on some other field it never mentioned is not this request's fault.
	my $perr = _validate_analysis_parts($self, $body);
	return $self->render(json => { error => sprintf(Database::BI::Controller::Dashboard::_message_text('error_analysis_invalid'), $perr) }, status => 400)
		if $perr;

	_drop_unknown_keys($body);
	my $existing = { %{ $analyses->{$id} } };
	for my $key (keys %$body) {
		next if $key eq 'id' || $key eq 'created';  # immutable
		$existing->{$key} = $body->{$key};
	}
	$existing->{updated} = time();

	$analyses->{$id} = $existing;
	$self->_save_analyses_or_503($analyses) or return;

	$self->render(json => { id => $id, updated => 1 });
}

# DELETE /api/analyses/:id
sub analyses_delete ($self) {
	my $lock = $self->_analyses_lock;	# read, change and write as one step
	my $id = $self->stash('id') // '';
	return $self->render(json => { error => Database::BI::Controller::Dashboard::_message_text('error_analysis_id_invalid') }, status => 400)
		unless $id =~ /\A[A-Za-z0-9]+\z/;

	my $analyses = $self->_read_analyses;
	return $self->render(json => { error => sprintf(Database::BI::Controller::Dashboard::_message_text('error_analysis_not_found'), $id) }, status => 404)
		unless exists $analyses->{$id};

	delete $analyses->{$id};
	$self->_save_analyses_or_503($analyses) or return;

	$self->render(json => { deleted => 1 });
}

# POST /api/analyses/:id/visuals  (append one table or chart)
#
# Adds a visual to a saved canvas without sending the reader back to the table
# or chart page it came from.  The request is { kind, encode, options, title }
# and the visual is rendered here, with the same pipeline and renderer the
# canvas itself uses, before it is stored: a column that does not exist is a
# 400 rather than a broken card the reader only discovers after a reload.
#
# The new card is deliberately left out of the saved layout.  An auto-placed
# card is ordered after the saved ones and stays there without pinning a
# position that the next drag would have to fight; the canvas writes a layout
# entry once the reader moves or resizes it.
sub analyses_add_visual ($self) {
	my $lock = $self->_analyses_lock;	# read, change and write as one step
	my $id = $self->stash('id') // '';
	return $self->render(json => { error => Database::BI::Controller::Dashboard::_message_text('error_analysis_id_invalid') }, status => 400)
		unless $id =~ /\A[A-Za-z0-9]+\z/;

	my $analyses = $self->_read_analyses;
	return $self->render(json => { error => sprintf(Database::BI::Controller::Dashboard::_message_text('error_analysis_not_found'), $id) }, status => 404)
		unless exists $analyses->{$id};
	my $a = $analyses->{$id};

	my $body = eval { decode_json($self->req->body) };
	return $self->render(json => { error => Database::BI::Controller::Dashboard::_analysis_json_error($@) }, status => 400)
		unless ref $body eq 'HASH';

	my $kind = $body->{kind} // '';
	my %supported = map { $_ => 1 }
		qw( table bar pie line graph scatter heatmap stacked combo treemap histogram map wordcloud text );
	return $self->render(json => { error => 'Unsupported visual kind' }, status => 400)
		unless $supported{$kind};

	for my $key (qw( encode options cross_row )) {
		return $self->render(json => { error => "$key must be an object" }, status => 400)
			if defined $body->{$key} && ref $body->{$key} ne 'HASH';
	}

	# A text card reads no data, so it can be added whatever state the canvas's
	# source is in.
	if ($kind eq 'text') {
		my ($options, $errors) = _text_card_options($body->{options});
		return $self->render(json => { error => $errors->[0] }, status => 400) if @$errors;

		my $vis = { kind => 'text', encode => {}, options => $options };
		$vis->{title} = $body->{title}
			if defined $body->{title} && !ref $body->{title} && length $body->{title};

		my $index = scalar @{ $a->{visuals} // [] };
		push @{ $a->{visuals} //= [] }, $vis;
		$a->{updated} = time();
		$self->_save_analyses_or_503($analyses) or return;

		return $self->render(json => _text_card_reply($id, $index, $vis), status => 201);
	}

	my $vis = {
		kind    => $kind,
		encode  => ($body->{encode}  // {}),
		options => ($body->{options} // {}),
	};

	# A card may bring a cross-row plan of its own; it is stored in the same
	# spelling cs=/by=/order= use -- { cs => [...], by => '...', order => [...] }
	# -- so the pass reads it through the one parser, with the page's plan left
	# out of it.  Only the shape is checked here: which columns exist is a fact
	# about the data file, and it is checked again on every render for the same
	# reason a saved canvas is.
	if (my $raw = $body->{cross_row}) {
		my $plan = Database::BI::Controller::Dashboard::_card_plan($raw);
		return $self->render(json => { error => $plan->{error} }, status => 400)
			if $plan->{error};
		$vis->{cross_row} = $plan;
	}

	$vis->{title} = $body->{title}
		if defined $body->{title} && !ref $body->{title} && length $body->{title};

	# The card is added without a page reload, so the canvas's own URL state has
	# to come with the request: a reader who adds a card while a chart is
	# cross-filtering the canvas, with calculated columns on the URL, or with a
	# what-if parameter set, gets a card drawn like the ones beside it rather
	# than against the unfiltered table.
	my $ctx = _canvas_render_context($self, $a, $body->{query}, [$vis]);
	return $self->render(json => { error => $ctx->{error} }, status => $ctx->{status})
		if $ctx->{error};

	# The new card is never the cross-filter source: it did not exist when the
	# filter was made, so every cf applies to it, as it does to every card but
	# the source.
	my ($records, $late_cf) = $self->_canvas_cross_filter($ctx->{records}, $ctx->{columns}, $ctx->{cf_specs});

	# The index is known before the render, so the card's SVG and Leaflet ids
	# match the ones a later page load will give it.
	my $index = scalar @{ $a->{visuals} // [] };

	my $rendered = _render_visual_html($self, 
		$vis, $records, $ctx->{columns}, $ctx->{src}, $index, $ctx->{spec_key},
		(@{ $ctx->{cf_specs} } ? 1 : 0),
		$ctx->{cross_row},
		$late_cf,
	);
	return $self->render(json => { error => $rendered->{error} }, status => 400)
		if $rendered->{error};

	push @{ $a->{visuals} //= [] }, $vis;
	$a->{updated} = time();
	$self->_save_analyses_or_503($analyses) or return;

	return $self->render(
		json   => {
			id     => $id,
			visual => $index,
			kind   => $kind,
			title  => ($vis->{title} // $rendered->{title} // 'Visual ' . ($index + 1)),
			html   => $rendered->{html},
			head   => ($rendered->{head} // ''),
			# The nonce the card's scripts were written with: the page runs
			# only those that carry it (runCardScripts in canvas.html.tt).
			nonce  => $self->csp_nonce,
			# The column a chart's marks filter by, so the card appended in
			# place is a cross-filter control like the cards around it.
			cf_col => (_vis_cf_col($vis) // ''),
		},
		status => 201,
	);
}

# PATCH /api/analyses/:id/visuals/:visual  (change a saved visual's columns)
#
# A map card that plotted the wrong column should not have to be deleted and
# added again: the visual keeps its index - and with it its place in the
# layout, its size, its title and the Leaflet ids a re-render reuses - while
# its C<encode> is replaced.  Like the append above, the replacement is drawn
# before it is stored, so an unknown column is a 400 and the saved visual is
# left alone.  The optional C<query> is the canvas page's URL state, so a card
# edited while the canvas is cross-filtered is redrawn with the others.
#
# C<cross_row> is repaired the same way, and on the same request: a card's plan
# is stored data like its columns, so a card that was saved with a plan this
# canvas cannot honour - or with none where one is now wanted - is fixed in
# place, keeping its layout slot, its size and its title.  The two keys are
# independent, so a repair that renames the column the pass produces writes
# both in one request rather than leaving the card drawn against a column that
# no longer exists.  A JSON C<null> is the card giving up its plan and taking
# the page's again, which is the state a card added without one is in; an
# empty plan (C<{ cs => [] }>) is the card running no pass even where the page
# runs one, and leaving the key out is no request to change it at all.
sub analyses_update_visual ($self) {
	my $lock = $self->_analyses_lock;	# read, change and write as one step
	my $id = $self->stash('id') // '';
	return $self->render(json => { error => Database::BI::Controller::Dashboard::_message_text('error_analysis_id_invalid') }, status => 400)
		unless $id =~ /\A[A-Za-z0-9]+\z/;

	my $analyses = $self->_read_analyses;
	return $self->render(json => { error => sprintf(Database::BI::Controller::Dashboard::_message_text('error_analysis_not_found'), $id) }, status => 404)
		unless exists $analyses->{$id};
	my $a = $analyses->{$id};

	my $index = $self->stash('visual') // '';
	return $self->render(json => { error => 'Visual index must be a number' }, status => 400)
		unless $index =~ /\A\d+\z/;
	$index += 0;
	return $self->render(json => { error => "No visual at index $index" }, status => 404)
		unless $index < scalar @{ $a->{visuals} // [] };

	my $body = eval { decode_json($self->req->body) };
	return $self->render(json => { error => Database::BI::Controller::Dashboard::_analysis_json_error($@) }, status => 400)
		unless ref $body eq 'HASH';

	# A text card's only settings are its options, and it reads no data.
	if (($a->{visuals}[$index]{kind} // '') eq 'text') {
		return $self->render(json => { error => Database::BI::Controller::Dashboard::_message_text('error_text_card_columns') }, status => 400)
			if exists $body->{encode} || exists $body->{cross_row};
		return $self->render(json => { error => Database::BI::Controller::Dashboard::_message_text('error_text_card_options') }, status => 400)
			unless ref $body->{options} eq 'HASH';

		my ($options, $errors) = _text_card_options($body->{options});
		return $self->render(json => { error => $errors->[0] }, status => 400) if @$errors;

		my $vis = { %{ $a->{visuals}[$index] }, options => $options };
		$a->{visuals}[$index] = $vis;
		$a->{updated} = time();
		$self->_save_analyses_or_503($analyses) or return;

		return $self->render(json => _text_card_reply($id, $index, $vis));
	}

	my $has_encode = exists $body->{encode};
	my $has_plan   = exists $body->{cross_row};
	return $self->render(json => { error => 'encode or cross_row must be given' }, status => 400)
		unless $has_encode || $has_plan;

	my $vis = { %{ $a->{visuals}[$index] } };

	if ($has_encode) {
		return $self->render(json => { error => 'encode must be an object' }, status => 400)
			unless ref $body->{encode} eq 'HASH';
		$vis->{encode} = { %{ $body->{encode} } };
	}

	if ($has_plan) {
		if (defined $body->{cross_row}) {
			return $self->render(json => { error => 'cross_row must be an object or null' }, status => 400)
				unless ref $body->{cross_row} eq 'HASH';
			my $plan = Database::BI::Controller::Dashboard::_card_plan($body->{cross_row});
			return $self->render(json => { error => $plan->{error} }, status => 400)
				if $plan->{error};
			$vis->{cross_row} = $plan;
		}
		else {
			delete $vis->{cross_row};
		}
	}

	my $ctx = _canvas_render_context($self, $a, $body->{query}, [$vis]);
	return $self->render(json => { error => $ctx->{error} }, status => $ctx->{status})
		if $ctx->{error};

	# The card is drawn as it is on this page: a cross-filter applies to every
	# card but the one that made it, and this card may be that one.
	my $records      = $ctx->{records};
	my $prefiltered  = 0;
	my $late_cf      = [];
	if (@{ $ctx->{cf_specs} } && $ctx->{cf_source} != $index) {
		($records, $late_cf) = $self->_canvas_cross_filter($records, $ctx->{columns}, $ctx->{cf_specs});
		$prefiltered = 1;
	}

	my $rendered = _render_visual_html($self, 
		$vis, $records, $ctx->{columns}, $ctx->{src}, $index, $ctx->{spec_key},
		$prefiltered,
		$ctx->{cross_row},
		$late_cf,
	);
	return $self->render(json => { error => $rendered->{error} }, status => 400)
		if $rendered->{error};

	$a->{visuals}[$index] = $vis;
	$a->{updated} = time();
	$self->_save_analyses_or_503($analyses) or return;

	return $self->render(
		json => {
			id     => $id,
			visual => $index,
			kind   => ($vis->{kind} // ''),
			title  => ($vis->{title} // $rendered->{title} // 'Visual ' . ($index + 1)),
			html   => $rendered->{html},
			head   => ($rendered->{head} // ''),
			# The nonce the card's scripts were written with: the page runs
			# only those that carry it (runCardScripts in canvas.html.tt).
			nonce  => $self->csp_nonce,
			cf_col => (_vis_cf_col($vis) // ''),
		},
	);
}

# DELETE /api/analyses/:id/visuals/:visual  (remove a card of any kind)
#
# A visual's index is its identity in the layout and in a cross-filter's cv=, so
# everything that names a later card moves down by one with it.  The page reloads
# afterwards, because the cards on screen carry the old numbers.
sub analyses_delete_visual ($self) {
	my $lock = $self->_analyses_lock;	# read, change and write as one step
	my $id = $self->stash('id') // '';
	return $self->render(json => { error => Database::BI::Controller::Dashboard::_message_text('error_analysis_id_invalid') }, status => 400)
		unless $id =~ /\A[A-Za-z0-9]+\z/;

	my $analyses = $self->_read_analyses;
	return $self->render(json => { error => sprintf(Database::BI::Controller::Dashboard::_message_text('error_analysis_not_found'), $id) }, status => 404)
		unless exists $analyses->{$id};
	my $a = $analyses->{$id};

	my $index = $self->stash('visual') // '';
	return $self->render(json => { error => 'Visual index must be a number' }, status => 400)
		unless $index =~ /\A\d+\z/;
	$index += 0;
	return $self->render(json => { error => "No visual at index $index" }, status => 404)
		unless $index < scalar @{ $a->{visuals} // [] };

	$a->{visuals} = [ @{ $a->{visuals} }[ grep { $_ != $index } 0 .. $#{ $a->{visuals} } ] ];

	my @layout;
	for my $entry (@{ $a->{layout} // [] }) {
		my $n = $entry->{visual} // '';
		if ($n =~ /\A\d+\z/) {
			next if $n == $index;
			$entry = { %$entry, visual => $n - 1 } if $n > $index;
		}
		push @layout, $entry;
	}
	$a->{layout} = \@layout if $a->{layout};

	for my $bm (grep { ref $_ eq 'HASH' && defined $_->{state} && !ref $_->{state} } @{ $a->{bookmarks} // [] }) {
		$bm->{state} = _shift_card_param($bm->{state}, $index);
	}

	$a->{updated} = time();
	$self->_save_analyses_or_503($analyses) or return;

	return $self->render(json => { deleted => 1 });
}

# _shift_card_param($search, $removed) -> $search
#
# A saved query string with its cv= moved down if the card it names came after
# the one removed.  A cv= naming the removed card is dropped: kept, it would name the card that moved into its place.  A cv= of
# more than nine digits names no card (_cross_filter_source), so it is left
# as it is: arithmetic on it came back as cv=1e+20.  A search or index that is
# not one is returned unchanged.
sub _shift_card_param {
	my ($search, $removed) = @_;
	return $search unless defined($search) && !ref($search)
		&& defined($removed) && !ref($removed) && $removed =~ /\A[0-9]{1,9}\z/;
	$search =~ s{(?<![^?&])cv=(\d+)(&?)}{
		length($1) > 9 ? "cv=$1$2"
			: $1 == $removed ? ''
			: ('cv=' . ($1 > $removed ? $1 - 1 : $1) . $2)
	}ge;
	$search =~ s{&\z}{};
	return $search;
}

# _text_card_options($raw) -> (\%options, \@errors)
#
# Purpose: The one reader of a text card's settings.
# Entry:   Whatever is stored or was sent; it may be any shape.
# Exit:    The settings that are allowed, each in its one spelling, and a message
#          for each that was not.  Settings not asked for are absent.
# Notes:   A write refuses a card with errors.  A render ignores them and draws
#          what is left, because PUT, PATCH and import can store a card that
#          never came through here, and nothing else stands between a stored
#          value and a style attribute.
sub _text_card_options {
	my ($raw) = @_;
	$raw = {} unless ref $raw eq 'HASH';

	my (%clean, @errors);

	my $text = (defined $raw->{text} && !ref $raw->{text}) ? $raw->{text} : '';
	$text =~ s/\r\n?/\n/g;
	if ($text !~ /\S/) {
		push @errors, Database::BI::Controller::Dashboard::_message_text('error_text_card_empty');
	}
	elsif (length($text) > $MAX_TEXT_CHARS) {
		push @errors, sprintf(Database::BI::Controller::Dashboard::_message_text('error_text_card_long'), $MAX_TEXT_CHARS);
	}
	$clean{text} = $text;

	if (length(my $font = $raw->{font} // '')) {
		if (!ref $font && exists $TEXT_FONT_CSS{$font}) { $clean{font} = $font }
		else { push @errors, Database::BI::Controller::Dashboard::_message_text('error_text_card_font') }
	}

	if (length(my $size = $raw->{size} // '')) {
		if (!ref $size && $size =~ /\A\d{1,3}\z/ && $size >= $MIN_TEXT_POINTS && $size <= $MAX_TEXT_POINTS) {
			$clean{size} = $size + 0;
		}
		else {
			push @errors, sprintf(Database::BI::Controller::Dashboard::_message_text('error_text_card_size'), $MIN_TEXT_POINTS, $MAX_TEXT_POINTS);
		}
	}

	for my $key (qw(colour background)) {
		my $value = $raw->{$key} // '';
		next unless length $value;
		if (!ref $value && $value =~ /\A#[0-9a-fA-F]{6}\z/) { $clean{$key} = lc $value }
		else { push @errors, Database::BI::Controller::Dashboard::_message_text('error_text_card_colour') }
	}

	if (length(my $align = $raw->{align} // '')) {
		if (!ref $align && $TEXT_ALIGNS{$align}) { $clean{align} = $align }
		else { push @errors, Database::BI::Controller::Dashboard::_message_text('error_text_card_align') }
	}

	for my $key (qw(bold italic plain)) {
		$clean{$key} = 1 if $raw->{$key};
	}

	return (\%clean, \@errors);
}

# _text_card_markup(\%visual) -> $html
#
# The body of a text card.  The text is escaped and the style holds only values
# _text_card_options has checked.  Spaces and line ends are written as entities
# and <br>, not left to CSS, because the response minifier collapses whitespace
# and the embed page has none of this page's styles.
sub _text_card_markup {
	my ($vis) = @_;
	my ($o) = _text_card_options($vis->{options});

	my @style;
	push @style, "font-family:$TEXT_FONT_CSS{$o->{font}}" if $o->{font};
	push @style, "font-size:$o->{size}pt"                 if $o->{size};
	push @style, "color:$o->{colour}"                     if $o->{colour};
	push @style, "background-color:$o->{background}"      if $o->{background};
	push @style, 'font-weight:bold'                       if $o->{bold};
	push @style, 'font-style:italic'                      if $o->{italic};
	push @style, "text-align:$o->{align}"                 if $o->{align};
	my $style = @style ? ' style="' . xml_escape(join ';', @style) . '"' : '';

	my $text = xml_escape($o->{text});
	$text =~ s/\t/    /g;
	$text =~ s/^ /&#160;/mg;
	$text =~ s/ (?= )/&#160;/g;
	$text =~ s/\n/<br>/g;

	# A web address is a link, so a credit can point where its licence asks
	# (DB-IP's CC BY wants a link to db-ip.com).  It is found in the escaped
	# text: an address holds no space or '<', and its only '&' is '&amp;', so
	# '&#160;', '&#39;' and '<br>' end it.  Closing punctuation stays outside.
	$text =~ s{\b(https?://(?:[^\s<>"&]|&amp;)+?)(?=[.,;:!?)\]]*(?:[\s<"]|&(?!amp;)|\z))}
		{<a href="$1" rel="noopener" target="_blank">$1</a>}g;

	return qq{<div class="text-card-text"$style>$text</div>};
}

# _text_card_title(\%visual) -> $title
#
# What names a text card to the controls on it and to a screen reader: the start
# of its first line that has anything on it.
sub _text_card_title {
	my ($vis) = @_;
	my ($o) = _text_card_options($vis->{options});
	my ($line) = $o->{text} =~ /^[ \t]*(\S[^\n]*)/m;
	return 'Text' unless defined $line;
	$line =~ s/\s+\z//;
	return length($line) > $TEXT_TITLE_CHARS ? substr($line, 0, $TEXT_TITLE_CHARS) . '...' : $line;
}

# _text_card_plain(\%visual) -> $bool
#
# Whether the card hides its frame and header until it is pointed at.
sub _text_card_plain {
	my ($vis) = @_;
	return 0 unless ($vis->{kind} // '') eq 'text';
	my ($o) = _text_card_options($vis->{options});
	return $o->{plain} ? 1 : 0;
}

# _text_card_reply($id, $index, \%visual) -> \%json
sub _text_card_reply {
	my ($id, $index, $vis) = @_;
	return {
		id     => $id,
		visual => $index,
		kind   => 'text',
		title  => ($vis->{title} // _text_card_title($vis)),
		html   => _text_card_markup($vis),
		head   => '',
		cf_col => '',
		plain  => _text_card_plain($vis),
	};
}

# GET /api/analyses/:id/export
sub analyses_export ($self) {
	my $id = $self->stash('id') // '';
	return $self->render(json => { error => Database::BI::Controller::Dashboard::_message_text('error_analysis_id_invalid') }, status => 400)
		unless $id =~ /\A[A-Za-z0-9]+\z/;

	my $analyses = $self->_read_analyses;
	return $self->render(json => { error => sprintf(Database::BI::Controller::Dashboard::_message_text('error_analysis_not_found'), $id) }, status => 404)
		unless exists $analyses->{$id};

	my $json = encode_json($analyses->{$id});
	$self->res->headers->content_disposition("attachment; filename=\"analysis-$id.json\"");
	$self->render(data => $json, format => 'json');
}

# POST /api/analyses/import  (create from uploaded JSON or raw body)
sub analyses_import ($self) {
	my $lock = $self->_analyses_lock;	# read, change and write as one step
	my $upload    = $self->req->upload('file');
	my $body_json = $upload ? $upload->slurp : $self->req->body;

	my $body = eval { decode_json($body_json) };
	return $self->render(json => { error => Database::BI::Controller::Dashboard::_analysis_json_error($@) }, status => 400)
		unless ref $body eq 'HASH';

	# Strip any id/timestamps from imported document; assign fresh ones below
	delete @{$body}{qw( id created updated )};
	_drop_unknown_keys($body);

	my $err = _validate_analysis($self, $body);
	return $self->render(json => { error => sprintf(Database::BI::Controller::Dashboard::_message_text('error_analysis_invalid'), $err) }, status => 400)
		if $err;

	unless ($self->_analyses_path) {
		return $self->render(json => { error => Database::BI::Controller::Dashboard::_message_text('error_analysis_storage') }, status => 503);
	}

	my $analyses = $self->_read_analyses;

	my $id;
	my $tries = 0;
	do { $id = $self->_gen_analysis_id; $tries++ }
		while (exists $analyses->{$id} && $tries < 100);

	$body->{id}      = $id;
	$body->{version} //= 1;
	$body->{created} = time();
	$body->{updated} = time();

	$analyses->{$id} = $body;
	$self->_save_analyses_or_503($analyses) or return;

	$self->res->headers->location("/api/analyses/$id");
	$self->render(json => { id => $id, imported => 1 }, status => 201);
}

# _cross_filter_source($cv) -> Int
#
# The index of the card a cross-filter came from (cv=), or -1 for none.  Only
# a whole number names a card: int('abc') is 0, which would draw the first
# card unfiltered as if it were the source.
sub _cross_filter_source {
	my $cv = shift;
	return (defined($cv) && $cv =~ /\A[0-9]{1,9}\z/) ? int($cv) : -1;
}

# _build_canvas_pipeline($self, \%analysis) -> ($src, $records, \@cols) or ()
#
# Opens the first dataset from a saved analysis, chains any declared joins and
# stacks any combines (source specs) under the result.
# Returns the base pipeline triple for _render_visual_html.
# Returns an empty list on any error so canvas_render can respond 422.
# _canvas_render_context($self, \%analysis, $query) -> \%ctx | { error, status }
#
# The state a card is drawn through when it is rendered outside canvas_render:
# the base pipeline, calculated columns, bound parameters and the cross-filters
# named by a canvas page's query string.  C<cf_specs> are returned unapplied so
# the caller can decide which card, if any, is their source; C<cf_source> is
# the C<cv> index, or -1 when the page names none.  C<cross_row> is the
# validated cs= plan, undef when the page names none, which the caller passes to
# _render_visual_html so each card runs it over its own rows.  Only C<cf>,
# C<cv>, C<c>, C<cs>, C<by>, C<order>, C<range>, C<rcol> and C<p.<name>> are read
# from C<$query> - the same keys canvas_render reads from its own URL - so a
# page's state is not a way to reach anything else.
sub _canvas_render_context :Protected ($self, $a, $query, $more_cards = undef) {
	my $params;
	if (defined $query) {
		return { error => 'query must be a string', status => 400 }
			if ref $query || length($query) > 4096;
		(my $qs = $query) =~ s/\A\?//;
		$params = Mojo::Parameters->new($qs);
	}

	my ($src, $records, $columns) = _build_canvas_pipeline($self, $a);
	return { error => 'Cannot open data source for this canvas', status => 422 }
		unless defined $records;

	my ($bound_ref, $p_errors) = _bound_canvas_params($self, 
		$a, sub { $params ? $params->param($_[0]) : undef },
	);
	return { error => join('; ', @$p_errors), status => 400 }
		if @$p_errors;
	my %param_values = %$bound_ref;

	my $window_names = Database::BI::Controller::Dashboard::_canvas_window_columns($a, $params || Mojo::Parameters->new, $more_cards);
	$self->stash('_canvas_window_names' => $window_names);

	eval {
		($records, $columns) = $self->_apply_calc_fields(
			$records, $columns,
			{
				params   => \%param_values,
				spec_key => ($a->{datasets}[0]{spec} // ''),
				calc   => [ $params ? @{ $params->every_param('c') // [] } : () ],
				window_columns => $window_names,
			}
		);
	};
	if ($@) {
		(my $e = $@) =~ s/ at \S+ line \d+\.?\n?$//;
		return { error => $e, status => 400 };
	}

	# The canvas names cs= once and every card runs the same plan over its own
	# rows (see _render_visual_html).  Validated here, against the columns the
	# cards will be drawn from, so a card added or edited in place fails with
	# the same 400 the page itself would give.
	my $cross_row = $self->_cross_row_specs($columns, $params || Mojo::Parameters->new);
	return { error => $cross_row->{error}, status => 400 }
		if $cross_row && $cross_row->{error};

	my @cf_specs = $params ? grep { /\S/ } @{ $params->every_param('cf') // [] } : ();
	my $cf_source = _cross_filter_source($params ? $params->param('cv') : undef);

	# The relative time range the canvas page names in its query string is part
	# of the state a card is drawn through, like cf= and the bound parameters,
	# so a visual added while a range is active shows the same rows as the
	# cards already on screen.
	$records = Database::BI::Controller::Dashboard::_apply_time_range(
		$records,
		$params ? $params->param('range') : undef,
		$params ? $params->param('rcol')  : undef,
	);

	return {
		src => $src,
		records   => $records,
		columns   => $columns,
		spec_key  => ($a->{datasets}[0]{spec} // ''),
		cf_specs  => \@cf_specs,
		cf_source => $cf_source,
		cross_row => $cross_row,
	};
}

sub _build_canvas_pipeline :Protected ($self, $analysis) {
	my @datasets = @{ $analysis->{datasets} // [] };
	return () unless @datasets;

	my $left_spec = $datasets[0]{spec} or return ();
	my ($left_src) = $self->_open_spec($left_spec);
	return () unless $left_src;

	my $max_rows = $self->app->config('join_max_rows') // $DEFAULT_JOIN_MAX_ROWS;
	my $src = $left_src;

	# Build alias -> spec lookup for join resolution.
	my %spec_by_alias;
	for my $ds (@datasets) {
		$spec_by_alias{ $ds->{alias} // '' } = $ds->{spec} // '';
	}

	for my $j (@{ $analysis->{joins} // [] }) {
		my $right_spec = $spec_by_alias{ $j->{right} // '' } // '';
		next unless length $right_spec;
		my $left_key  = $j->{left_key}  // '';
		my $right_key = $j->{right_key} // $left_key;
		next unless length $left_key;

		my ($right_src, $right_label) = $self->_open_spec($right_spec);
		next unless $right_src;

		require Database::Join;
		$src = Database::Join->new(
			databases      => [$src, $right_src],
			join_column    => $left_key,
			backend        => 'auto',
			max_array_rows => $max_rows,
			($left_key ne $right_key ? (join_map => {1 => $right_key}) : ()),
			# A column both sides have is named after the right side's label, as /join does
			(defined $right_label && length $right_label ? (collision_prefix => {1 => $right_label}) : ()),
		);
	}

	my $records = eval { $src->selectall_arrayref };
	return () if $@;
	$records //= [];
	my @columns = Database::BI::Controller::Dashboard::_get_columns($src, $records);

	# Stack the canvas's combines under the rows, as /combine stacks its c=
	# sources: a canvas saved from a stacked view (a folder of reports) must
	# show every file, not the first.  Anything that is not a source spec is
	# passed over, and _open_spec applies file_roots to each.
	my @stack = grep { defined && !ref && /$CANVAS_COMBINE_RE/ } @{ $analysis->{combines} // [] };
	if (@stack) {
		my @sources = ([$records, \@columns, $left_spec]);
		for my $cspec (@stack) {
			my ($csrc, $clabel) = $self->_open_spec($cspec);
			next unless $csrc;
			my $crecs = eval { $csrc->fetch_all };
			next unless ref $crecs eq 'ARRAY';
			push @sources, [$crecs, [ Database::BI::Controller::Dashboard::_get_columns($csrc, $crecs) ], $clabel];
		}
		if (@sources > 1) {
			($records, my $new_cols) = Database::BI::Controller::Dashboard::_combine_tables(\@sources);
			@columns = @$new_cols;
			$src = undef;	# a union has no single source to aggregate in SQL
		}
	}

	return ($src, $records, \@columns);
}

# _render_visual_html($self, \%vis, $records, \@columns, $src, $vis_id, $spec_key,
#                     $prefiltered, $cross_row)
#     -> { html => Str, title => Str, head => Str } | { error => Str }
#
# Renders one canvas visual spec to an HTML snippet without touching
# $self->render(), with each of the card's inline scripts closed over a
# function of its own (see _scope_card_scripts).  The scoping is done here
# rather than by the callers because every card passes through here and every
# caller wants the same thing: a card's script and the page's are separate
# programs, whether the card is drawn on a canvas of its own kind or returned
# to a page that is about to insert it.
sub _render_visual_html :Protected ($self, $vis, $records, $columns, $src, $vis_id, $spec_key, $prefiltered, $cross_row = undef, $late_cf = undef) {
	my $rendered = _render_visual_markup($self, 
		$vis, $records, $columns, $src, $vis_id, $spec_key, $prefiltered, $cross_row, $late_cf,
	);
	return $rendered unless defined $rendered->{html};

	$rendered->{html} = _scope_card_scripts($rendered->{html});
	return $rendered;
}

# _render_visual_markup($self, \%vis, $records, \@columns, $src, $vis_id,
#                       $spec_key, $prefiltered, $cross_row)
#     -> { html => Str, title => Str, head => Str } | { error => Str }
#
# The card itself, without the scope _render_visual_html puts around its
# scripts.  Applies any per-visual filters, then dispatches by
# kind to the appropriate renderer.  $vis_id gives a map's Leaflet element
# ids a page-unique suffix; $spec_key is the dataset whose older per-dataset
# geocode entry may still be read while the shared cache is migrated.
# $cross_row is the canvas's validated cs= plan, run here so that each card's
# window is over that card's own rows: see the note at the pass below.  A card
# that saved a plan of its own uses that one instead.  $late_cf holds the
# cross-filter specs on columns a plan writes (_canvas_cross_filter); a card
# whose plan does not write the column has nothing to filter by, and ignores it.
sub _render_visual_markup :Protected ($self, $vis, $records, $columns, $src, $vis_id, $spec_key, $prefiltered, $cross_row = undef, $late_cf = undef) {
	my $kind    = $vis->{kind}    // '';
	return { html => _text_card_markup($vis), title => _text_card_title($vis) }
		if $kind eq 'text';

	# A stored card is not checked part by part (PUT and import keep a visual
	# as sent), so a part of the wrong shape is read as absent here rather than
	# dereferenced.
	my $encode  = ref($vis->{encode})  eq 'HASH'  ? $vis->{encode}  : {};
	my $options = ref($vis->{options}) eq 'HASH'  ? $vis->{options} : {};
	my $filters = ref($vis->{filters}) eq 'ARRAY' ? [ Database::BI::Filter->parse_all(@{ $vis->{filters} }) ] : [];
	my $title   = $vis->{title}   // '';

	# Every chart on a canvas needs an element id of its own: HTML::D3 names the
	# SVG after the chart kind by default, so two bar cards both write #bar_chart
	# and the second card's script draws into the first.  The id carries the
	# visual's index, which is stable across renders, so a saved canvas and a
	# card appended in place agree; the chart pages render one chart and keep
	# HTML::D3's default.
	my $svg_id = 'vis-' . (defined($vis_id) ? $vis_id : 'chart');

	# A card that carries a cross-row plan of its own (visual.cross_row) runs that
	# plan instead of the page's: putting a running total on one card is not a
	# request to put one on every card, and a card whose plan is empty has none
	# at all rather than the page's.  Its plan is validated here rather than
	# when it was saved, because the columns a saved canvas has are the columns
	# its data file has today.  A card's own plan is its own fault, so a bad one
	# is that card's error while the page's bad plan is the page's 400.
	my $plan = $cross_row;
	if (ref $vis->{cross_row} eq 'HASH') {
		$plan = $self->_cross_row_specs_from($columns, $vis->{cross_row});
		return { error => $plan->{error} }
			if $plan && $plan->{error};
	}

	# Apply per-visual filters on top of the base pipeline records.  One on a column
	# this card's plan writes waits for the pass, as it does on a table page.
	my %written = $plan
		? (map({ $_->{as} => 1 } @{ $plan->{specs} }),
			map({ $_->{name} => 1 } @{ $self->stash('_held_calc_fields') // [] }))
		: ();
	my $vis_recs = $records;
	my @late_filters;
	for my $f (@$filters) {
		if ($written{ $f->column }) {
			push @late_filters, $f;
			next;
		}
		$vis_recs = $f->apply($vis_recs);
	}

	# Stage 6, per card.  A canvas names cs= once, but by the time the pass runs
	# the card has already been narrowed by its own filters and by the page's
	# cross-filter, so a running total is over the rows that card is drawn from:
	# two cards showing different regions show different running totals.  The
	# pass therefore cannot be hoisted above the card loop -- one shared pass
	# would give every card the same numbers, and those are the numbers of
	# neither card.  A fault is this card's error, not the page's: the plan was
	# validated once, and only the arithmetic can still fail here.
	if ($plan) {
		# The pass writes its column onto the rows it is handed, and a card is
		# handed the canvas's rows -- the same hashrefs every card draws from.  The
		# numbers a pass produces are that card's, so it runs on copies: without
		# them one card's running total is written into its neighbour's rows, and a
		# card that asked for no plan at all reads a column it never asked for.
		my $own = [ map { ref $_ eq 'HASH' ? { %$_ } : $_ } @$vis_recs ];
		my ($crossed, $crossed_cols) = eval {
			my ($r, $c) = $self->_apply_cross_row($own, $columns, $plan);
			$self->_apply_held_calc_fields($r, $c, 1);
		};
		if (my $e = $@) {
			$e =~ s/ at \S+ line \d+\.?\n?$//;
			return { error => $e };
		}
		($vis_recs, $columns) = ($crossed, $crossed_cols);
	}

	my %col_set = map { $_ => 1 } @$columns;

	$vis_recs = $_->apply($vis_recs)
		for @late_filters, grep { $col_set{ $_->column } } Database::BI::Filter->parse_all(@{ $late_cf // [] });

	# The aggregate function this card picked for itself, if any (encode.agg).
	# It is read and checked here, before the dispatch, so a misspelt function
	# is this card's error whatever kind it is, rather than a chart quietly
	# drawn some other way; the kinds that aggregate then honour it below.  A
	# percentile rides in the name (p90, p50), as it does in a pivot measure, so
	# there is no second key to keep in step.
	my $agg_fn = $encode->{agg};
	if (defined $agg_fn && !ref $agg_fn && length $agg_fn) {
		return { error => "Unknown aggregate function '$agg_fn'; expected one of: "
			. join(' ', @MEASURE_FNS) . ', or p1 to p100 for a percentile' }
			unless Database::BI::Controller::Dashboard::_measure_fn_ok($agg_fn);
	} else {
		$agg_fn = undef;
	}

	# A chart aggregates the rows it is given.  The SQL push path in
	# _grouped_totals re-reads the source, which has none of the filters the
	# caller already applied (a cross-filter, or this visual's own filters), so
	# those rows have to be folded in Perl.  Passing no source is how the
	# pipeline says so.
	my $agg_src = (@$filters || $prefiltered) ? undef : $src;

	require HTML::D3;

	# ------------------------------------------------------------------ bar --
	if ($kind eq 'bar') {
		my $cat_col   = $encode->{cat}   // '';
		my $val_col   = $encode->{value} // '';
		return { error => 'Missing cat column for bar visual' } unless length $cat_col;
		return { error => "Column not found: $cat_col" }        unless $col_set{$cat_col};
		my $count_mode = ($val_col eq '__count__' || !length $val_col);
		return { error => "Column not found: $val_col" }
			unless $count_mode || $col_set{$val_col};

		my $m = Database::BI::Controller::Dashboard::_visual_measure($agg_fn, $val_col);
		return { error => $m->{error} } if $m->{error};

		my $agg = $self->_grouped_totals(
			{ source => $agg_src, records => $vis_recs },
			{ by => [$cat_col], fn => $m->{fn},
			  val => $m->{val}, as => 'value' },
		);
		return { error => 'No plottable data' } unless @$agg;

		$title ||= "$m->{label} by $cat_col";
		my @bars   = map { [Database::BI::Controller::Dashboard::_decode_cell($_->{$cat_col}), $_->{value}] } @$agg;
		@bars = @{ Database::BI::Controller::Dashboard::_bar_labels(\@bars, $options->{labels}) };
		@bars = @{ Database::BI::Controller::Dashboard::_bar_order(\@bars, $options->{order}) };
		my $orient = Database::BI::Controller::Dashboard::_chart_orientation($options);
		# The bar page caps its bars as max_bars and stores the cap as
		# max_items; the seed has to carry it or a seeded canvas draws every
		# category where the page drew the top few and Other.
		my $max_bars = int($options->{max_items} // $options->{max_bars} // 0);
		my $sn = HTML::D3->new(nonce => $self->csp_nonce, title => $title, width => 480, height => 320, responsive => 1)
			->render_bar_chart_snippet(\@bars, {
				orientation => $orient,
				x_label     => ($options->{no_x_label} ? '' : $cat_col),
				id          => $svg_id,
				($max_bars > 0 ? (max_bars => $max_bars) : ()),
			});
		my $html = $sn->{html};
		utf8::decode($html) unless utf8::is_utf8($html);
		return { html => $html, title => $title };
	}

	# ------------------------------------------------------------------ pie --
	if ($kind eq 'pie') {
		my $cat_col = $encode->{cat}   // '';
		my $val_col = $encode->{value} // '';
		return { error => 'Missing cat or val column for pie visual' }
			unless length($cat_col) && length($val_col);
		return { error => "Column not found: $cat_col" } unless $col_set{$cat_col};
		my $count_mode = ($val_col eq '__count__');
		return { error => "Column not found: $val_col" }
			unless $count_mode || $col_set{$val_col};

		my $m = Database::BI::Controller::Dashboard::_visual_measure($agg_fn, $val_col);
		return { error => $m->{error} } if $m->{error};

		my $agg = $self->_grouped_totals(
			{ source => $agg_src, records => $vis_recs },
			{ by => [$cat_col], fn => $m->{fn},
			  val => $m->{val}, as => 'value' },
		);
		return { error => 'No plottable data' } unless @$agg;

		$title ||= "$m->{label} by $cat_col";
		my @slices = map { [Database::BI::Controller::Dashboard::_decode_cell($_->{$cat_col}), $_->{value}] } @$agg;
		my $scheme = Database::BI::Controller::Dashboard::_categorical_scheme($options->{scheme});
		my $sn = HTML::D3->new(nonce => $self->csp_nonce, title => $title, width => 480, height => 320, responsive => 1)
			->render_pie_chart_snippet(\@slices, {
				donut        => $options->{donut} ? 1 : 0,
				legend       => 1,
				color_scheme => $scheme,
				id           => $svg_id,
			});
		my $html = $sn->{html};
		utf8::decode($html) unless utf8::is_utf8($html);
		return { html => $html, title => $title };
	}

	# -------------------------------------------------------------- line/graph --
	if ($kind eq 'line' || $kind eq 'graph') {
		my $x_col = $encode->{x} // '';
		my $y_col = $encode->{y} // '';
		return { error => 'Missing x or y column for line visual' }
			unless length($x_col) && length($y_col);
		return { error => "Column not found: $x_col" } unless $col_set{$x_col};
		return { error => "Column not found: $y_col" } unless $col_set{$y_col};

		# encode.series is what /graph's "Add to canvas" saves from series=: one
		# line per value of that column, as on the page.  Without it every row
		# is one line, which runs through all the groups' points in turn.
		my $series_col = $encode->{series} // '';
		$series_col = '' if ref $series_col;
		return { error => "Column not found: $series_col" }
			if length $series_col && !$col_set{$series_col};

		# A card whose spec names a measure plots one point per x value rather
		# than one per row: the shape /graph?agg= draws, and the only shape that
		# makes sense when the x axis is a bucket.  The fold writes its result
		# back under the y column's own name, so the loop below is the same one
		# an unaggregated card runs, and the groups arrive in label order, which
		# for an ISO bucket is chronological order.  With a series the fold is
		# per x value and series value, so each line has its own totals.
		my $rows = $vis_recs;
		my $m;
		if (defined $agg_fn) {
			$m = Database::BI::Controller::Dashboard::_visual_measure($agg_fn, $y_col);
			return { error => $m->{error} } if $m->{error};
			my $agg = $self->_grouped_totals(
				{ source => undef, records => $vis_recs },
				{ by  => [ $x_col, (length $series_col ? $series_col : ()) ],
				  fn  => $m->{fn}, val => $m->{val}, as => 'value' },
			);
			$rows = [ map { { %$_, $y_col => $_->{value} } } @$agg ];
		}

		my $sn;
		if (length $series_col) {
			# The order /graph draws, so each line has the page's colour:
			# aggregated, lines by name and points by label; unaggregated, lines
			# as first met and each keeping its rows' order.
			my (%points_of, @names);
			for my $row (@$rows) {
				my $xv   = $row->{$x_col}      // ''; next unless length $xv;
				my $name = $row->{$series_col} // ''; next unless length $name;
				my $yn   = Database::BI::Controller::Dashboard::_numeric_cell($row->{$y_col} // ''); next unless defined $yn;
				$name = Database::BI::Controller::Dashboard::_decode_cell($name);
				push @names, $name unless $points_of{$name};
				push @{ $points_of{$name} }, { label => Database::BI::Controller::Dashboard::_decode_cell($xv), value => $yn };
			}
			return { error => 'No plottable data' } unless @names;
			my @series_data = map {
				my $points = $points_of{$_};
				$points = [ sort { $a->{label} cmp $b->{label} } @$points ] if $m;
				{ name => $_, data => $points };
			} ($m ? sort @names : @names);

			# labels month / month-name: the axis is every series' dates in
			# order, written as months.  The names do not sort themselves, and
			# a series that starts later would begin the axis, so the order is
			# worked out on the dates and handed over as x_domain.
			my $name_only = Database::BI::Controller::Dashboard::_month_labels($options->{labels});
			my @x_domain;
			if (defined $name_only) {
				my %seen_x;
				my @dates = sort grep { !$seen_x{$_}++ } map { $_->{label} } map { @{ $_->{data} } } @series_data;
				my %text_of;
				for my $s (@series_data) {
					$_->{label} = $text_of{ $_->{label} } //= Database::BI::Util::month_label($_->{label}, $name_only)
						for @{ $s->{data} };
				}
				my %placed;
				@x_domain = grep { !$placed{$_}++ } map { $text_of{$_} } @dates;
			}
			my @colours = ref($options->{colours}) eq 'ARRAY'
				? grep { defined && !ref && /\A#[0-9A-Fa-f]{6}\z/ } @{ $options->{colours} } : ();

			$title ||= $m ? "$m->{label} by $x_col and $series_col" : "$y_col vs $x_col by $series_col";
			$sn = HTML::D3->new(nonce => $self->csp_nonce, title => $title, width => 480, height => 320, responsive => 1)
				->render_multi_series_line_chart_snippet(\@series_data, {
					id => $svg_id,
					(@x_domain ? (x_domain => \@x_domain) : ()),
					(@colours  ? (colours  => \@colours)  : ()),
				});
		} else {
			my @pairs;
			for my $row (@$rows) {
				my $xv = $row->{$x_col} // ''; next unless length $xv;
				my $yn = Database::BI::Controller::Dashboard::_numeric_cell($row->{$y_col} // ''); next unless defined $yn;
				push @pairs, [Database::BI::Controller::Dashboard::_decode_cell($xv), $yn];
			}
			return { error => 'No plottable data' } unless @pairs;

			$title ||= $m ? "$m->{label} by $x_col" : "$y_col vs $x_col";
			$sn = HTML::D3->new(nonce => $self->csp_nonce, title => $title, width => 480, height => 320, responsive => 1)
				->render_zoomable_line_chart_snippet(\@pairs, { id => $svg_id });
		}
		my $html = $sn->{html};
		utf8::decode($html) unless utf8::is_utf8($html);
		return { html => $html, title => $title };
	}

	# --------------------------------------------------------------- scatter --
	if ($kind eq 'scatter') {
		my $x_col = $encode->{x} // '';
		my $y_col = $encode->{y} // '';
		return { error => 'Missing x or y column for scatter visual' }
			unless length($x_col) && length($y_col);
		return { error => "Column not found: $x_col" } unless $col_set{$x_col};
		return { error => "Column not found: $y_col" } unless $col_set{$y_col};

		# series and size are what /scatter's "Add to canvas" saves from series=
		# and size=; scheme, min_r and max_r come with them in options.  A
		# canvas stores a visual unchecked (PUT, PATCH, import), so the scheme
		# goes through _categorical_scheme -- HTML::D3 writes it into the script
		# -- and an unknown one draws the default colours, as on a pie card.
		my $series_col = $encode->{series} // '';
		my $size_col   = $encode->{size}   // '';
		$series_col = '' if ref $series_col;
		$size_col   = '' if ref $size_col;
		return { error => "Column not found: $series_col" }
			if length $series_col && !$col_set{$series_col};
		return { error => "Column not found: $size_col" }
			if length $size_col && !$col_set{$size_col};

		my @points;
		for my $row (@$vis_recs) {
			my $xv = Database::BI::Controller::Dashboard::_numeric_cell($row->{$x_col} // ''); next unless defined $xv;
			my $yv = Database::BI::Controller::Dashboard::_numeric_cell($row->{$y_col} // ''); next unless defined $yv;
			my %meta;
			$meta{series} = Database::BI::Controller::Dashboard::_decode_cell($row->{$series_col} // '') if length $series_col;
			if (length $size_col) {
				my $sv = Database::BI::Controller::Dashboard::_numeric_cell($row->{$size_col} // '');
				$meta{size} = $sv if defined $sv;
			}
			push @points, [$xv, $yv, {}, (%meta ? \%meta : ())];
		}
		return { error => 'No plottable data' } unless @points;

		$title ||= "$y_col vs $x_col";
		my $sn = HTML::D3->new(nonce => $self->csp_nonce, title => $title, width => 480, height => 320, responsive => 1)
			->render_scatter_chart_snippet(\@points, {
				x_label => $x_col,
				y_label => $y_col,
				id      => $svg_id,
				(length $series_col
					? (colour_by_series => 1, series_col => $series_col,
					   scheme => Database::BI::Controller::Dashboard::_categorical_scheme($options->{scheme}))
					: ()),
				(length $size_col
					? (size_col => $size_col,
					   radius_range => [ Database::BI::Controller::Dashboard::_scatter_radii($options->{min_r}, $options->{max_r}) ])
					: ()),
			});
		my $html = $sn->{html};
		utf8::decode($html) unless utf8::is_utf8($html);
		return { html => $html, title => $title };
	}

	# -------------------------------------------------------------- heatmap --
	if ($kind eq 'heatmap') {
		my $x_col   = $encode->{x}     // '';
		my $y_col   = $encode->{y}     // '';
		my $val_col = $encode->{value} // '';
		return { error => 'Missing x or y column for heatmap visual' }
			unless length($x_col) && length($y_col);
		return { error => "Column not found: $x_col" } unless $col_set{$x_col};
		return { error => "Column not found: $y_col" } unless $col_set{$y_col};
		return { error => "Column not found: $val_col" }
			if length($val_col) && !$col_set{$val_col};

		my ($x_labels, $y_labels) = Database::BI::Controller::Dashboard::_heatmap_axes($vis_recs, $x_col, $y_col);
		my $m = Database::BI::Controller::Dashboard::_visual_measure($agg_fn, $val_col);
		return { error => $m->{error} } if $m->{error};

		my $agg = $self->_grouped_totals(
			{ source => $agg_src, records => $vis_recs },
			{ by  => [$x_col, $y_col],
			  fn  => $m->{fn},
			  val => $m->{val},
			  as  => 'value' },
		);
		my $triples = Database::BI::Controller::Dashboard::_heatmap_triples($agg, $x_col, $y_col, $x_labels, $y_labels);
		return { error => 'No plottable data' } unless @{$triples};

		$title ||= "$m->{label} by $x_col and $y_col";
		my $scheme = Database::BI::Controller::Dashboard::_sequential_scheme($options->{scheme});
		my $sn = HTML::D3->new(nonce => $self->csp_nonce, title => $title, width => 480, height => 320, responsive => 1)
			->render_heatmap_snippet($triples, {
				x_label      => $x_col,
				y_label      => $y_col,
				val_label    => $m->{label},
				color_scheme => $scheme,
				show_values  => ($options->{show_values} ? 1 : 0),
				id           => $svg_id,
			});
		my $html = $sn->{html};
		utf8::decode($html) unless utf8::is_utf8($html);
		return { html => $html, title => $title };
	}

	# --------------------------------------------------------------- stacked --
	if ($kind eq 'stacked') {
		my $cat_col = $encode->{cat}    // '';
		my $seg_col = $encode->{series} // '';
		my $val_col = $encode->{value}  // '';
		return { error => 'Missing cat or series column for stacked visual' }
			unless length($cat_col) && length($seg_col);
		return { error => "Column not found: $cat_col" } unless $col_set{$cat_col};
		return { error => "Column not found: $seg_col" } unless $col_set{$seg_col};
		my $count_mode = (!length $val_col || $val_col eq '__count__');
		return { error => "Column not found: $val_col" }
			unless $count_mode || $col_set{$val_col};

		my $m = Database::BI::Controller::Dashboard::_visual_measure($agg_fn, $val_col);
		return { error => $m->{error} } if $m->{error};

		my $agg = $self->_grouped_totals(
			{ source => $agg_src, records => $vis_recs },
			{ by  => [$cat_col, $seg_col],
			  fn  => $m->{fn},
			  val => $m->{val},
			  as  => 'value' },
		);
		my @data = map {
			my ($c, $s) = ($_->{$cat_col}//'', $_->{$seg_col}//'');
			(length $c && length $s)
				? { cat => $c, seg => $s, val => $_->{value} }
				: ()
		} @$agg;
		return { error => 'No plottable data' } unless @data;

		$title ||= "$m->{label} by $cat_col and $seg_col";
		my $scheme = Database::BI::Controller::Dashboard::_categorical_scheme($options->{scheme});
		my $orient = (Database::BI::Controller::Dashboard::_chart_orientation($options) eq 'horizontal') ? 'h' : 'v';
		my $sn = HTML::D3->new(nonce => $self->csp_nonce, title => $title, width => 480, height => 320, responsive => 1)
			->render_stacked_bar_snippet(\@data, {
				scheme  => $scheme,
				x_label => $cat_col,
				orient  => $orient,
				id      => $svg_id,
			});
		my $html = $sn->{html};
		utf8::decode($html) unless utf8::is_utf8($html);
		return { html => $html, title => $title };
	}

	# ---------------------------------------------------------------- combo --
	if ($kind eq 'combo') {
		my $x_col    = $encode->{cat}      // $encode->{x}    // '';
		my $bar_col  = $encode->{bar_val}  // $encode->{bar}  // '';
		my $line_col = $encode->{line_val} // $encode->{line} // '';
		return { error => 'Missing cat, bar_val, or line_val for combo visual' }
			unless length($x_col) && length($bar_col) && length($line_col);
		return { error => "Column not found: $x_col"    } unless $col_set{$x_col};
		return { error => "Column not found: $bar_col"  } unless $col_set{$bar_col};
		return { error => "Column not found: $line_col" } unless $col_set{$line_col};

		# One card, one function: a combo aggregates both its series the same
		# way, so the two cannot be read against different arithmetic by
		# accident.
		my $bar_m  = Database::BI::Controller::Dashboard::_visual_measure($agg_fn, $bar_col);
		my $line_m = Database::BI::Controller::Dashboard::_visual_measure($agg_fn, $line_col);
		return { error => $bar_m->{error}  } if $bar_m->{error};
		return { error => $line_m->{error} } if $line_m->{error};

		my $bar_rows = $self->_grouped_totals(
			{ source => $agg_src, records => $vis_recs },
			{ by => [$x_col], fn => $bar_m->{fn}, val => $bar_m->{val},  as => 'bar_val' },
		);
		my $line_rows = $self->_grouped_totals(
			{ source => $agg_src, records => $vis_recs },
			{ by => [$x_col], fn => $line_m->{fn}, val => $line_m->{val}, as => 'line_val' },
		);
		my (%bar_map, %line_map, @x_order, %x_seen);
		for my $r (@$bar_rows) {
			my $xv = Database::BI::Controller::Dashboard::_decode_cell($r->{$x_col} // ''); next unless length $xv;
			push @x_order, $xv unless $x_seen{$xv}++;
			$bar_map{$xv} = $r->{bar_val};
		}
		for my $r (@$line_rows) {
			my $xv = Database::BI::Controller::Dashboard::_decode_cell($r->{$x_col} // ''); next unless length $xv;
			push @x_order, $xv unless $x_seen{$xv}++;
			$line_map{$xv} = $r->{line_val};
		}
		return { error => 'No plottable data' } unless @x_order;

		my @data = map { { x => $_, bar_val => $bar_map{$_}, line_val => $line_map{$_} } }
		           @x_order;
		# Sum keeps the columns in the title because that is what the card has
		# always said; count needs no column, so it reads as the tally it is.
		$title ||= ($bar_m->{fn} eq 'sum')
			? "$bar_col and $line_col by $x_col"
			: ($bar_m->{fn} eq 'count')
				? "Count by $x_col"
				: "$bar_m->{fn} of $bar_col and $line_col by $x_col";
		my $sn = HTML::D3->new(nonce => $self->csp_nonce, title => $title, width => 480, height => 320, responsive => 1)
			->render_combo_snippet(\@data, {
				bar_label  => $bar_col,
				line_label => $line_col,
				id         => $svg_id,
				# What /combo saves from scheme=, checked again: a canvas stores it
				# unchecked.
				(Database::BI::Controller::Dashboard::_optional_scheme($options->{scheme}) ? (scheme => $options->{scheme}) : ()),
			});
		my $html = $sn->{html};
		utf8::decode($html) unless utf8::is_utf8($html);
		return { html => $html, title => $title };
	}

	# --------------------------------------------------------------- treemap --
	if ($kind eq 'treemap') {
		my $cat_col = $encode->{group} // $encode->{cat}   // '';
		my $val_col = $encode->{size}  // $encode->{value} // '';
		return { error => 'Missing group column for treemap visual' } unless length $cat_col;
		return { error => "Column not found: $cat_col" } unless $col_set{$cat_col};
		my $count_mode = (!length $val_col || $val_col eq '__count__');
		return { error => "Column not found: $val_col" }
			unless $count_mode || $col_set{$val_col};

		my $m = Database::BI::Controller::Dashboard::_visual_measure($agg_fn, $val_col);
		return { error => $m->{error} } if $m->{error};

		# encode.color and options.color_agg / color_scheme are what /treemap
		# saves from color=, color_agg= and color_scheme=.  The function is
		# checked by _tile_colour_measure, as the page's is; the scheme falls back as the
		# heatmap's does, since HTML::D3 refuses a name it does not know.
		my $color_col = $encode->{color} // '';
		$color_col = '' if ref $color_col;
		my $color_m;
		if (length $color_col) {
			return { error => "Column not found: $color_col" } unless $col_set{$color_col};
			$color_m = Database::BI::Controller::Charts::_tile_colour_measure($self, $options->{color_agg}, $color_col);
			return { error => $color_m->{error} } if $color_m->{error};
		}

		my $agg = $self->_grouped_totals(
			{ source => $agg_src, records => $vis_recs },
			{ by  => [$cat_col],
			  fn  => $m->{fn},
			  val => $m->{val},
			  as  => 'value' },
		);
		return { error => 'No plottable data' } unless @$agg;
		my $colour_of = $color_m
			? Database::BI::Controller::Charts::_tile_colours($self, $agg_src, $vis_recs, $cat_col, $color_m)
			: {};

		$title ||= "$m->{label} by $cat_col" . ($color_m ? " coloured by $color_m->{label}" : q{});
		my $scheme = Database::BI::Controller::Dashboard::_categorical_scheme($options->{scheme});
		# The snippet takes one row per tile as { path, value }, the shape the
		# treemap page builds; a [label, value] pair is not a path and croaks.
		my @tiles = map {
			my $cv = $colour_of->{ $_->{$cat_col} // '' };
			+{ path => 'Root/' . Database::BI::Controller::Dashboard::_decode_cell($_->{$cat_col}), value => $_->{value},
			   (defined $cv ? (color_value => $cv) : ()) }
		} @$agg;
		my $sn = HTML::D3->new(nonce => $self->csp_nonce, title => $title, width => 480, height => 320, responsive => 1)
			->render_treemap_snippet(\@tiles, {
				scheme => $scheme,
				id     => $svg_id,
				($color_m
					? (color_scheme => Database::BI::Controller::Dashboard::_sequential_scheme($options->{color_scheme}),
					   color_label  => $color_m->{label})
					: ()),
			});
		my $html = $sn->{html};
		utf8::decode($html) unless utf8::is_utf8($html);
		return { html => $html, title => $title };
	}

	# ------------------------------------------------------------ histogram --
	if ($kind eq 'histogram') {
		my $col = $encode->{value} // $encode->{col} // '';
		return { error => 'Missing col for histogram visual' } unless length $col;
		return { error => "Column not found: $col" }           unless $col_set{$col};

		my @values;
		for my $row (@$vis_recs) {
			my $v = Database::BI::Controller::Dashboard::_numeric_cell($row->{$col} // '');
			push @values, $v if defined $v;
		}
		return { error => 'No plottable data' } unless @values;

		my $bins = Database::BI::Controller::Dashboard::_whole_number($options->{bins}) // 10;
		$bins = 1   if $bins < 1;
		$bins = $MAX_HISTOGRAM_BINS if $bins > $MAX_HISTOGRAM_BINS;
		my $min_v = min(@values);
		my $max_v = max(@values);
		my @bin_data;
		if ($min_v == $max_v) {
			push @bin_data, { label => "$min_v", count => scalar @values,
			                  lo => $min_v, hi => $min_v };
		} else {
			my $raw_w = ($max_v - $min_v) / $bins;
			my $width = sprintf('%.10g', $raw_w) + 0;
			$width = $raw_w if $width <= 0;
			my $fmt = ($width == int($width)) ? '%d' : '%g';
			my (@bin_counts, @bin_los);
			for my $i (0 .. $bins - 1) {
				push @bin_los,    $min_v + $i * $width;
				push @bin_counts, 0;
			}
			for my $v (@values) {
				my $idx = POSIX::floor(sprintf('%.10g', ($v - $min_v) / $width) + 0);
				$idx = $bins - 1 if $idx >= $bins;
				$idx = 0         if $idx < 0;
				$bin_counts[$idx]++;
			}
			for my $i (0 .. $bins - 1) {
				next unless $bin_counts[$i];
				my $lo  = $bin_los[$i];
				my $hi  = $lo + $width;
				push @bin_data, {
					label => sprintf("[${fmt},${fmt})", $lo, $hi),
					count => $bin_counts[$i],
					lo    => $lo,
					hi    => $hi,
				};
			}
		}

		$title ||= "Distribution of $col";
		my $sn = HTML::D3->new(nonce => $self->csp_nonce, title => $title, width => 480, height => 320, responsive => 1)
			->render_histogram_snippet(\@bin_data, {
				binned  => 1,
				x_label => $col,
				id      => $svg_id,
				# What /histogram saves from scheme=.  Stored unchecked, so it
				# goes through the same check as the page's.
				(Database::BI::Controller::Dashboard::_optional_scheme($options->{scheme}) ? (scheme => $options->{scheme}) : ()),
			});
		my $html = $sn->{html};
		utf8::decode($html) unless utf8::is_utf8($html);
		return { html => $html, title => $title };
	}

	# ------------------------------------------------------------------- map --
	if ($kind eq 'map') {
		my $map = Database::BI::Controller::Geo::_map_data($self, 
			$vis_recs, $columns, $encode, $options, $spec_key, $vis_id,
		);
		return { error => $map->{error} } if $map->{error};

		my $html = '';
		if ($map->{map_body}) {
			$html .= '<div class="canvas-map-wrap">' . $map->{map_body} . '</div>';
		}
		if ($map->{marker_count}) {
			$html .= '<p class="map-summary">Plotting '
				. $map->{marker_count} . ' marker' . ($map->{marker_count} == 1 ? '' : 's')
				. ' for ' . $map->{row_count} . ' of ' . $map->{source_rows}
				. ' row' . ($map->{source_rows} == 1 ? '' : 's') . '.</p>';
		}
		if (@{ $map->{messages} }) {
			$html .= '<div class="map-notes" role="status"><ul>'
				. join('', map {
					'<li class="map-note" data-key="' . xml_escape($_->{key} // '') . '">'
					. xml_escape($_->{text} // '') . '</li>'
				} @{ $map->{messages} })
				. '</ul></div>';
		}

		return {
			html  => $html,
			title => $title || $map->{title},
			head  => ($map->{map_head} // ''),
		};
	}

	# ------------------------------------------------------------ word cloud --
	# A card that draws the words of a text column, the way GET /wordcloud does,
	# from the same counted and ranked words (see _wordcloud_counts).  It is the
	# one kind with no value column and no measure: the size of a word is how
	# many of the card's own rows contain it, so a card the reader has filtered
	# shows the words of those rows.
	if ($kind eq 'wordcloud') {
		my $col = $encode->{col} // '';
		return { error => 'Missing col for word cloud visual' } unless length $col;
		return { error => "Column not found: $col" } unless $col_set{$col};

		my $topn   = Database::BI::Controller::Charts::_wordcloud_option($options->{topn},   50, 1, 500);
		my $minlen = Database::BI::Controller::Charts::_wordcloud_option($options->{minlen},  3, 1, 64);

		my $cloud = Database::BI::Controller::Charts::_wordcloud_counts(
			$vis_recs, $col, $topn, $minlen, $options->{stop},
		);
		my @tags = @{ $cloud->{words} };

		$title ||= "Words in $col";
		my $summary = $cloud->{distinct}
			? scalar(@tags) . ' of ' . $cloud->{distinct} . ' different word'
				. ($cloud->{distinct} == 1 ? '' : 's')
				. ' &middot; ' . $cloud->{total} . ' word'
				. ($cloud->{total} == 1 ? '' : 's')
				. ' in ' . $cloud->{rows} . ' row'
				. ($cloud->{rows} == 1 ? '' : 's')
			: '';

		if (!@tags) {
			return {
				html  => '<div class="wordcloud-card"><p class="wordcloud-empty">'
					. 'No words: no row in this view has text in '
					. xml_escape($col) . ' at least ' . $minlen
					. ' characters long.</p></div>',
				title => $title,
			};
		}

		# HTML::TagCloud ranks the words and works out each one's level; the size
		# it would give that level is 12px plus the level.  The size is written on
		# the word here instead of using the module's style sheet, because that
		# sheet scopes itself through #htmltagcloud -- an id only one element on a
		# page may carry, and a canvas may hold two word-cloud cards.  The level,
		# the part that is actually arithmetic, stays the module's.  The module is
		# handed the word as it is and the escaping happens on the way out, because
		# the same word is both what the reader reads and, unescaped, the filter a
		# click on it asks for.
		require HTML::TagCloud;
		my $ranked = HTML::TagCloud->new(levels => 18);
		$ranked->add_static($_->{word}, $_->{count}) for @tags;

		# A word is a control, not a label.  Clicking one cross-filters the canvas
		# the way a chart mark does -- ?cf=...&cv=<card>, so every other card is
		# narrowed and this one stays drawn in full -- but with C<contains> rather
		# than C<eq>: a word is a token inside a cell, not the cell's whole value,
		# so no row equals it.  The href carries the whole URL the click asks for,
		# so a word filters even before the page's script runs; the script takes
		# the click over only to keep the rest of the query string (a bound
		# parameter, a drill path) and to record the undo step, as it does for a
		# mark.  A card drawn with no index -- by anything that is not a canvas
		# render -- names no source, so the filter applies to every card.
		my $cv = (defined $vis_id && $vis_id =~ /\A\d+\z/) ? "&cv=$vis_id" : '';
		my $spans = join(' ', map {
			my $word  = $_->{name};
			my $label = xml_escape("Filter by $col: $word");
			# aria-describedby names the canvas's cross-filter help, which covers
			# a word as well as a chart mark: the label says which word this is,
			# the help says what pressing Enter on it does.
			'<a class="wordcloud-word" href="?cf='
				. Database::BI::Controller::Charts::_percent_encode("$col:contains:$word") . $cv . '"'
				. ' data-cf-value="' . xml_escape($word) . '"'
				. ' style="font-size:' . (12 + $_->{level}) . 'px"'
				. ' aria-label="' . $label . '" title="' . $label . '"'
				. ' aria-describedby="cf-help">'
				. xml_escape($word) . '</a>'
		} $ranked->tags(scalar @tags));

		return {
			html  => '<div class="wordcloud-card" data-col="' . xml_escape($col) . '">'
				. '<p class="wordcloud-cloud">' . $spans . '</p>'
				. '<p class="wordcloud-summary">' . $summary . '</p></div>',
			title => $title,
		};
	}

	# ----------------------------------------------------------------- table --
	if ($kind eq 'table') {
		return { error => 'No data to display' } unless @$vis_recs;
		my @cols = @$columns;
		if (ref $encode->{columns} eq 'ARRAY' && @{ $encode->{columns} }) {
			# A table names the columns it shows, and it is the one kind that
			# could name a column nothing produces: the heading printed and
			# every cell under it was empty, which reads as missing data rather
			# than as a card drawn against a column that is not there.  Whether
			# a plan produces a name is not something a reader can see from the
			# card, so the name is refused here as the charts below refuse it.
			for my $c (@{ $encode->{columns} }) {
				next if ref $c || !length $c;
				return { error => "Column not found: $c" } unless $col_set{$c};
			}
			@cols = @{ $encode->{columns} };
		}

		$title ||= 'Table';
		my $max_rows_t = int($options->{rows} // 50);
		$max_rows_t = 200 if $max_rows_t > 200;
		$max_rows_t = 1   if $max_rows_t < 1;

		my $html = '<div class="visual-table-wrap"><table class="data-table">'
		         . '<thead><tr>';
		for my $c (@cols) {
			(my $ch = $c) =~ s/&/&amp;/g; $ch =~ s/</&lt;/g; $ch =~ s/>/&gt;/g;
			$html .= "<th>$ch</th>";
		}
		$html .= '</tr></thead><tbody>';
		my $count = 0;
		for my $row (@$vis_recs) {
			last if $count++ >= $max_rows_t;
			$html .= '<tr>';
			for my $c (@cols) {
				my $v = $row->{$c} // '';
				$v =~ s/&/&amp;/g; $v =~ s/</&lt;/g; $v =~ s/>/&gt;/g;
				$html .= "<td>$v</td>";
			}
			$html .= '</tr>';
		}
		$html .= '</tbody></table></div>';
		return { html => $html, title => $title };
	}

	return { error => "Unknown visual kind: $kind" };
}

# _vis_cf_col(\%vis) -> $col_name | undef
#
# Returns the primary categorical dimension of a visual -- the column that
# makes sense to cross-filter on when the user clicks a mark.
# Priority: cat > group > x > col (histogram).  Series/size/val are measures,
# not dimensions, so they are intentionally excluded.
sub _vis_cf_col {
	my ($vis) = @_;
	my $enc = $vis->{encode} // {};
	for my $key (qw(cat group x col)) {
		return $enc->{$key} if length($enc->{$key} // '');
	}
	return undef;
}

# GET /a/:id  -- render a saved canvas
#
# redirects to the reconstructed data-view URL when the
# canvas has no visuals array.
# renders N visuals in a CSS grid when visuals are present.
# _bound_canvas_params($self, $a, $lookup) -> (\%bound, \@errors)
#
# Resolve the canvas's declared parameters against URL values.  $lookup takes a
# parameter name ("p.<name>") and returns the raw string from the request or
# undef; the default is used when it returns undef.  Numbers are coerced and
# range-checked, and an error is reported rather than a value bound, so the
# canvas page and a card appended to it draw the same parameter values.
sub _bound_canvas_params :Protected ($self, $a, $lookup) {
	my %param_defs = %{ $a->{params} // {} };
	my (%bound_params, @errors);

	for my $pname (sort keys %param_defs) {
		my $def     = ref $param_defs{$pname} eq 'HASH' ? $param_defs{$pname} : {};
		my $type    = $def->{type}    // 'string';
		my $default = $def->{default} // '';
		my $raw     = $lookup->("p.$pname");
		my $val     = defined $raw ? $raw : $default;

		if ($type eq 'number') {
			require Scalar::Util;
			# looks_like_number accepts these, and every comparison with NaN is
			# false, so it would walk straight past min and max below.
			unless (Scalar::Util::looks_like_number($val) && $val !~ /\A\s*[-+]?(?:nan|inf)/i) {
				push @errors, sprintf(Database::BI::Controller::Dashboard::_message_text('error_param_type'), $pname);
				next;
			}
			$val = $val + 0;
			my ($lo, $hi) = ($def->{min}, $def->{max});
			if (defined $lo && $val < $lo) {
				push @errors, sprintf(Database::BI::Controller::Dashboard::_message_text('error_param_range'),
					$pname, $lo, defined $hi ? $hi : '+inf');
				next;
			}
			if (defined $hi && $val > $hi) {
				push @errors, sprintf(Database::BI::Controller::Dashboard::_message_text('error_param_range'),
					$pname, defined $lo ? $lo : '-inf', $hi);
				next;
			}
		}
		$bound_params{$pname} = $val;
	}

	return (\%bound_params, \@errors);
}

sub canvas_render ($self) {
	my $id = $self->stash('id') // '';
	return $self->render(text => Database::BI::Controller::Dashboard::_message_text('error_analysis_id_invalid'), status => 400)
		unless $id =~ /\A[A-Za-z0-9]+\z/;

	my $analyses = $self->_read_analyses;
	unless (exists $analyses->{$id}) {
		# An HTML page, not plain text, so the user keeps the breadcrumb and
		# the site navigation.  No canvas_id: there is nothing to delete.
		my ($platform, $language) = $self->_resolve_template;
		return $self->render(
			handler     => 'tt',
			template    => "$platform/$language/canvas_error",
			format      => 'html',
			status      => 404,
			title       => 'Canvas not found',
			canvas_name => $id,
			error_msg   => sprintf(Database::BI::Controller::Dashboard::_message_text('error_analysis_not_found'), $id),
			error_specs => [],
			language    => $language,
		);
	}
	my $a = $analyses->{$id};

	# freshness: compare each dataset's current mtime against
	# the analysis's saved updated timestamp.  Flag stale when any source
	# is newer.  Non-fatal: the canvas renders with a stale banner.
	my ($freshness_stale, $freshness_msg, $freshness_source_mtime) = (0, '', '');
	{
		my $analysis_updated = $a->{updated} // 0;
		# Parse ISO-8601 to epoch for comparison if needed.
		if ($analysis_updated && $analysis_updated =~ /
			\A
			(\d{4}) - (\d{2}) - (\d{2})	# $1 yr  $2 mon  $3 day
			T
			(\d{2}) : (\d{2}) : (\d{2})	# $4 hr  $5 min  $6 sec
			Z? \z
		/x) {
			require POSIX;
			$analysis_updated = POSIX::mktime($6, $5, $4, $3, $2 - 1, $1 - 1900);
		}
		my $newest_src_mtime = 0;
		for my $ds (@{ $a->{datasets} // [] }) {
			my $spec = $ds->{spec} // '';
			next unless $spec =~ /\A(?:table|path):/;
			my ($src) = eval { $self->_open_spec($spec) };
			next unless $src && $src->can('updated');
			my $mt = eval { $src->updated } // 0;
			$newest_src_mtime = $mt if $mt > $newest_src_mtime;
		}
		if ($newest_src_mtime && $analysis_updated && $newest_src_mtime > $analysis_updated) {
			$freshness_stale = 1;
			$freshness_msg   = Database::BI::Controller::Dashboard::_message_text('freshness_stale_msg');
			require POSIX;
			$freshness_source_mtime = Database::BI::Util::minute_stamp(gmtime($newest_src_mtime)) . ' UTC';
		}
	}

	# if visuals array is non-empty, render the canvas.
	my @visuals = @{ $a->{visuals} // [] };
	if (@visuals) {

		# bound parameters from URL ?p.<name>=<value>.
		# Parameter definitions live in the analysis: params => { name => { type, default, min, max } }.
		# URL values are type-coerced and range-checked; out-of-range returns 400.
		my ($bound_ref, $p_errors) = _bound_canvas_params($self, 
			$a, sub { $self->param($_[0]) },
		);
		my %bound_params = %$bound_ref;
		if (@$p_errors) {
			return $self->render(
				text   => join('; ', @$p_errors),
				status => 400,
			);
		}

		# Build stash list for parameter bar: sorted by name.
		my %param_defs = %{ $a->{params} // {} };
		my @canvas_params = map {
			my $def = $param_defs{$_};
			{
				name    => $_,
				type    => ($def->{type}    // 'string'),
				value   => $bound_params{$_},
				default => ($def->{default} // ''),
				min     => (defined $def->{min} ? $def->{min} : ''),
				max     => (defined $def->{max} ? $def->{max} : ''),
			}
		} sort keys %param_defs;

		# Everything else the canvas is showing has to survive a change of time
		# range, so the control carries the rest of this page's query string: the
		# cross-filter (cf/vc), the drill path (dd/dl), the calculated columns
		# (c) and the what-if parameter values (p.<name>).
		my @canvas_range_hidden;
		{
			my $q = $self->req->query_params;
			for my $name ($q->names) {
				next if $name eq 'range' || $name eq 'rcol';
				push @canvas_range_hidden,
					map { { name => $name, value => $_ } } @{ $q->every_param($name) // [] };
			}
		}

		my ($src, $records, $columns) = _build_canvas_pipeline($self, $a);
		unless (defined $records) {
			my ($platform, $language) = $self->_resolve_template;
			my @specs = map { $_->{spec} // '' } @{ $a->{datasets} // [] };
			return $self->render(
				handler     => 'tt',
				template    => "$platform/$language/canvas_error",
				format      => 'html',
				status      => 422,
				title       => 'Canvas unavailable',
				canvas_id   => $id,
				canvas_name => ($a->{name} // $id),
				error_msg   => 'The data source for this canvas could not be opened.',
				error_specs => \@specs,
				language    => $language,
			);
		}

		# Apply calc fields with bound params so expressions may reference them.
		my $canvas_spec_key = ($a->{datasets}[0]{spec} // '');
		my $window_names    = Database::BI::Controller::Dashboard::_canvas_window_columns($a, $self);
		$self->stash('_canvas_window_names' => $window_names);
		eval {
			($records, $columns) = $self->_apply_calc_fields(
				$records, $columns,
				{
					params         => \%bound_params,
					spec_key       => $canvas_spec_key,
					window_columns => $window_names,
				}
			);
		};
		if ($@) {
			(my $e = $@) =~ s/ at \S+ line \d+\.?\n?$//;
			return $self->render(text => $e, status => 400);
		}

		# cs= belongs to the page, not to a card: one plan, run per card on that
		# card's own rows (see _render_visual_html).  A fault is the page's 400 --
		# the same message repeated on every card would be noise, not a report.
		my $cross_row = $self->_cross_row_specs($columns);
		if ($cross_row && $cross_row->{error}) {
			return $self->render(text => $cross_row->{error}, status => 400);
		}

		# The relative time range the page names (?range=/?rcol=) narrows every
		# card, before the per-card cross-filter.  The before_dispatch hook has
		# already resolved it into the f= params the routes apply, but the canvas
		# builds its own pipeline, so it applies the range itself from the same
		# two specs.
		if (my $range = $self->stash('time_range')) {
			for my $spec (Database::BI::Filter->parse_all(@{ $self->stash('range_specs') // [] })) {
				$records = Database::BI::Controller::Dashboard::_apply_filter_spec($records, $spec);
			}
		}

		# cross-filter state from URL params.
		# ?cf=col:op:val (repeatable) filters all visuals except the source.
		# ?cv=N identifies the source visual (shown unfiltered but highlighted).
		# Semantics: self-highlighting (source shown in full; others filtered).
		# Multiple simultaneous selections are not supported in this version.
		my @cf_specs  = grep { /\S/ } @{ $self->every_param('cf') // [] };
		my @cf_filters = Database::BI::Filter->parse_all(@cf_specs);
		my $cf_source = _cross_filter_source($self->param('cv'));
		my $cf_active = !!@cf_specs;

		# Build the "clear cross-filter" URL for the chip close button.
		my $cf_clear_url = $self->req->url->clone;
		$cf_clear_url->query->remove('cf')->remove('cv');
		$cf_clear_url = $cf_clear_url->to_string;

		# Human-readable summary for the cross-filter chip, e.g. "region = North".
		my $cf_display = '';
		if ($cf_active) {
			my @parts;
			for my $f (@cf_filters) {
				my ($col, $op, $val) = ($f->column, $f->op, $f->value);
				my $sym = ($op eq 'eq') ? '='  : ($op eq 'ne') ? '!='
				        : ($op eq 'lt') ? '<'  : ($op eq 'le') ? '<='
				        : ($op eq 'gt') ? '>'  : ($op eq 'ge') ? '>='
				        : ($op eq 'contains') ? 'contains'
				        : ($op eq 'starts')   ? 'starts with'
				        : $op;
				push @parts, "$col $sym $val";
			}
			$cf_display = join(' AND ', @parts);
		}

		# drill-through and drill-down.
		#
		# Drill-through: when cross-filters are active, build a URL to the
		# primary data source with those filters applied as ?f= params so the
		# user can inspect the raw rows behind the selection.
		my $drillthrough_url = '';
		if (@cf_specs) {
			my $ds0   = ($a->{datasets} // [])->[0];
			my $spec0 = ($ds0  // {})->{spec} // '';
			my $base  = $self->_spec_to_url($spec0);
			if ($base ne '/') {
				my $sep = ($base =~ /\?/) ? '&' : '?';
				for my $cf (@cf_specs) {
					$base .= $sep . 'f=' . url_escape(encode('UTF-8', $cf));
					$sep = '&';
				}
				$drillthrough_url = $base;
			}
		}

		# Drill-down: navigate a named hierarchy one level at a time.
		# ?dd=<name> names the active hierarchy; ?dl=<N> is the current level
		# (0-based); accumulated ?cf= params carry the drill path.
		my $dd_name  = $self->param('dd') // '';
		my $dl_raw   = $self->param('dl');
		my $dd_level = (defined $dl_raw && length $dl_raw) ? int($dl_raw) : 0;
		$dd_level    = 0 if $dd_level < 0;

		my ($dd_hier) = grep { ($_->{name} // '') eq $dd_name }
		                     @{ $a->{hierarchies} // [] };

		# A drill needs a first level to name: a hierarchy with none answers no
		# press, and #cf-help has no column it could call the one that drills.
		my $drill_active = ($dd_hier && length $dd_name
			&& @{ $dd_hier->{levels} // [] }) ? 1 : 0;
		my $drill_col    = '';
		my @drill_crumb  = ();
		my $drill_max    = 0;

		if ($drill_active) {
			my @levels = @{ $dd_hier->{levels} // [] };
			$drill_max = $#levels;
			# Allow dl up to scalar(@levels) -- one past the last valid level
			# means "all levels drilled through" (drill-through mode).
			my $dl_cap = scalar @levels;
			$dd_level  = $dl_cap if $dd_level > $dl_cap;
			$drill_col = $levels[$dd_level] // '';

			# Extract drilled values: each crossed level contributes a
			# cf=<col>:eq:<val> param in the URL.
			my %cf_by_col;
			$cf_by_col{ $_->column } = $_->value for grep { $_->op eq 'eq' } @cf_filters;

			# "All" crumb -- keep ?dd=, remove dl/cf/cv.
			my $all_url = $self->req->url->clone;
			$all_url->query->remove('dl')->remove('cf')->remove('cv');
			push @drill_crumb, {
				label => 'All',
				url   => ($dd_level > 0 ? $all_url->to_string : ''),
				cur   => ($dd_level == 0 ? 1 : 0),
			};

			# One crumb per drilled value (levels 0 .. dd_level-1).
			for my $i (0 .. $dd_level - 1) {
				my $col_i   = $levels[$i];
				my $val_i   = $cf_by_col{$col_i} // '';
				my $is_last = ($i == $dd_level - 1);

				# Back-link: keep ?dd=, cf for levels 0..i, dl=i+1.
				my $back_url = '';
				unless ($is_last) {
					my $u = $self->req->url->clone;
					$u->query->remove('dl')->remove('cf')->remove('cv');
					$u->query->append('dl' => $i + 1);
					for my $j (0 .. $i) {
						my $val_j = $cf_by_col{ $levels[$j] };
						$u->query->append('cf' => "$levels[$j]:eq:$val_j")
							if defined $val_j;
					}
					$back_url = $u->to_string;
				}

				push @drill_crumb, {
					label => $val_i,
					url   => $back_url,
					cur   => $is_last ? 1 : 0,
				};
			}
		}

		# Pre-build CSS grid position strings to avoid TT hash-key lookups, and
		# keep the two spans of a saved card so the page can print the card's size
		# on the card before the script has measured anything.
		my %layout_pos;
		my %layout_size;
		for my $lp (@{ $a->{layout} // [] }) {
			my ($x, $y, $w, $h) = @{$lp}{qw(x y w h)};
			next unless defined $x && defined $y && defined $w && defined $h;
			$layout_pos{ $lp->{visual} // '' } =
				"grid-column:${x}/span ${w};grid-row:${y}/span ${h}";
			$layout_size{ $lp->{visual} // '' } = [$w, $h];
		}

		my @rendered;
		my $canvas_map_head = '';
		for my $i (0 .. $#visuals) {
			my $vis = $visuals[$i];

			# Apply cross-filter to every visual except the source (self-highlighting).
			my $vis_recs = $records;
			my $late_cf  = [];
			if ($cf_active && $i != $cf_source) {
				($vis_recs, $late_cf) = $self->_canvas_cross_filter($records, $columns, \@cf_specs);
			}

			my $result = _render_visual_html($self, 
				$vis, $vis_recs, $columns, $src, $i, $canvas_spec_key,
				($cf_active && $i != $cf_source ? 1 : 0),
				$cross_row,
				$late_cf,
			);
			$canvas_map_head ||= $result->{head} // '';
			push @rendered, {
				id        => $i,
				title     => ($vis->{title} // $result->{title} // ('Visual ' . ($i + 1))),
				html      => $result->{html}  // '',
				error     => $result->{error} // '',
				kind      => $vis->{kind}     // '',
				plain     => _text_card_plain($vis),
				style     => $layout_pos{$i}  // '',
				# The saved spans, or nothing: a card with no saved position is
				# placed by the browser, and only the script can measure that.
				w         => (defined $layout_size{$i} ? $layout_size{$i}[0] : undef),
				h         => (defined $layout_size{$i} ? $layout_size{$i}[1] : undef),
				cf_col    => (_vis_cf_col($vis) // ''),
				cf_source => ($i == $cf_source ? 1 : 0),
			};
		}

		# bookmarks list for the toolbar panel.
		my @canvas_bookmarks = @{ $a->{bookmarks} // [] };
		# Pre-encode as JSON for the JS canvasBookmarks variable.
		# Escape </ so the array literal cannot prematurely close a <script> tag.
		(my $bm_json = encode_json(\@canvas_bookmarks)) =~ s{</}{<\\/}g;

		my $canvas_columns_json = encode_json([
			map { { name => $_, numeric => Database::BI::Controller::Dashboard::_column_is_numeric($records, $_) ? 1 : 0 } }
				@$columns
		]);
		# The JSON is written into a <script> block.  Escape '<' so a column
		# name containing markup cannot close the tag, as the chart spec is.
		$canvas_columns_json =~ s{<}{\\u003c}g;

		# The columns the page's own plan produces, for the panel that repairs a
		# card's: a card that takes the page's plan plots whatever that plan makes,
		# so the panel can only tell a reader what a change would cost it if it
		# knows the page's columns too.
		my $page_aliases = ($cross_row && ref $cross_row eq 'HASH')
			? [ map { $_->{as} } @{ $cross_row->{specs} // [] } ] : [];
		my $canvas_page_aliases_json = encode_json($page_aliases);
		$canvas_page_aliases_json =~ s{<}{\\u003c}g;

		my ($platform, $language) = $self->_resolve_template;
		return $self->render(
			handler      => 'tt',
			template     => "$platform/$language/canvas",
			format       => 'html',
			title        => $a->{name},
			canvas_id    => $id,
			canvas_name  => $a->{name},
			# The recipe that made this canvas, for Run recipe again.
			canvas_recipe => (_stored_recipe_ok($a->{recipe}) ? $a->{recipe}{title} : ''),
			# The other sites the Share panel's embed code works on.
			embed_origins => [ Database::BI::_embed_frame_ancestors($self->app->config) ],
			canvas_data_url  => (_analysis_to_url($self, $a) // ''),
			canvas_columns_json => $canvas_columns_json,
			canvas_page_aliases_json => $canvas_page_aliases_json,
			# The same menu the table page's cross-row panel renders, so a card
			# can offer the functions the pass actually knows.
			cross_row_menu => \@CROSS_ROW_MENU,
			text_font_menu => \@TEXT_FONTS,
			text_min_points => $MIN_TEXT_POINTS,
			text_max_points => $MAX_TEXT_POINTS,
			text_max_chars  => $MAX_TEXT_CHARS,
			visuals      => \@rendered,
			canvas_params    => \@canvas_params,
			canvas_bookmarks => \@canvas_bookmarks,
			canvas_bookmarks_json => $bm_json,
			canvas_time_range  => $self->stash('time_range'),
			canvas_time_range_col => ($self->stash('time_range') ? $self->stash('time_range')->{col} : ''),
			canvas_time_range_clear_url => (do {
				my $u = $self->req->url->clone;
				$u->query->remove('range')->remove('rcol');
				$self->stash('time_range') ? $u->to_string : '';
			}),
			canvas_range_cols  => [ @$columns ],
			canvas_range_hidden => \@canvas_range_hidden,
			cf_active        => $cf_active    ? 1 : 0,
			cf_display       => $cf_display,
			cf_clear_url     => $cf_clear_url,
			drillthrough_url => $drillthrough_url,
			drill_active     => $drill_active  ? 1 : 0,
			# A drill is a hierarchy that exists, not a name in the query string:
			# a bookmark can outlive the hierarchy it was saved on, and a page
			# that said it was drilled when nothing answered would stop making
			# its marks controls and have no column to name in #cf-help.
			drill_name       => ($drill_active ? $dd_name : ''),
			drill_level      => $dd_level,
			drill_col        => $drill_col,
			drill_crumb      => \@drill_crumb,
			drill_max        => $drill_max,
			extra_head       => $canvas_map_head,
			back_url         => '/',
			back_label       => 'Home',
			freshness_stale  => $freshness_stale,
			freshness_msg    => $freshness_msg,
			freshness_source_mtime => $freshness_source_mtime,
			language     => $language,
		);
	}

	# no visuals yet -- reconstruct the data-view URL and redirect.
	my $url = _analysis_to_url($self, $a);
	return $self->render(text => 'Cannot reconstruct URL from this analysis', status => 422)
		unless defined $url;

	$self->redirect_to($url);
}

# _canvas_map_html($head, $body, $id_suffix) -> ($head, $body)
#
# HTML::OSM names the map element "map" and its reset button "reset-button".
# With search => 0 (always set by _map_data), the search-box and
# clear-search-button elements are absent.  Suffixing still happens so a
# canvas with two maps gets distinct element ids and local variable scopes.
# The head is the same Leaflet stylesheet and script for every map, so only
# the first head is passed to the layout.
# _scope_card_scripts($html) -> $html
#
# Purpose: Close every inline script in a rendered card over a function of its
#          own, so two cards on one canvas cannot collide.
# Entry:   $html -- one card's markup, as _render_visual_markup returns it.
# Exit:    The same markup, with each inline script wrapped.
# Notes:   Called once, by _render_visual_html, so no caller has to remember
#          it and no card is scoped twice.  HTML::D3 writes a chart as a
#          snippet that declares its SVG with
#          C<const>.  A top-level C<const> belongs to the page's shared lexical
#          environment rather than to the <script> element it was written in,
#          so a canvas of two charts failed at the second one -- "Identifier
#          'svg' has already been declared" -- and drew an empty card, while
#          either card on a page of its own was fine.  A script with a C<src>,
#          or with a C<type> of its own (a data block, a module), is left
#          alone, and one that is already wrapped is not wrapped twice.
sub _scope_card_scripts {
	my ($html) = @_;
	return '' unless defined $html && length $html;

	# ~ is the delimiter because the lookaheads below need !, and the wrapper
	# the replacement builds is a pair of braces, which a brace-delimited
	# pattern would take for its own.
	$html =~ s~(<script\b(?![^>]*\bsrc=)(?![^>]*\btype=)[^>]*>)(.*?)(</script>)~_wrap_card_script($1, $2, $3)~gsex;

	return $html;
}

# _wrap_card_script($open, $body, $close) -> $html
#
# Purpose: One <script> element of a card, closed over a function of its own.
# Entry:   The element's opening tag, its body and its closing tag.
# Exit:    The same element, wrapped unless it already is.
# Notes:   Split out of _scope_card_scripts so that pattern can use a plain
#          delimiter: its lookaheads need the ones the wrapper is made of.
sub _wrap_card_script {
	my ($open, $body, $close) = @_;

	# A body that already opens with the wrapper is left alone, so scoping a
	# card twice is scoping it once.
	my ($blank) = $body =~ /\A(\s*)/;
	return $open . $body . $close
		if CORE::index(substr($body, length $blank), '(function () {') == 0;

	return $open . "\n(function () {\n" . $body . "\n})();\n" . $close;
}

=head1 ACTIONS

=head2 canvases_view

C<GET /canvases> -- The saved canvases, as cards that open, select and delete,
with Import canvas.  The main navigation's Canvases link.  The list is the one
the home page shows (C<layouts/canvas_list.html.tt>); here it also says when
there are none, and how to make one.

=head3 API SPECIFICATION

=head4 INPUT

None.

=head4 OUTPUT

C<200> with the HTML page.  The cards are drawn by the page from
C<GET /api/analyses>.

=cut

sub canvases_view ($self) {
	my ($platform, $language) = $self->_resolve_template;
	$self->render(
		handler        => 'tt',
		template       => "$platform/$language/canvases",
		format         => 'html',
		title          => 'Canvases',
		canvases_empty => 'There are no saved canvases yet. To make one, open a table and click New canvas..., or import a canvas from a file.',
		language       => $language,
	);
}

=head2 recipes_view

C<GET /recipes> -- The recipe page: a box to type or load a recipe, Check and
Run buttons, and the recipes behind the saved canvases, each with Edit and Run
again.  The language is in L<Database::BI/RECIPES>.

=head3 API SPECIFICATION

=head4 INPUT

None.

=head4 OUTPUT

C<200> with the HTML page.

=cut

sub recipes_view ($self) {
	my ($platform, $language) = $self->_resolve_template;
	$self->render(
		handler  => 'tt',
		template => "$platform/$language/recipes",
		format   => 'html',
		title    => 'Recipes',
		recipes  => [ map { { %$_, set_json => to_json($_->{set} // {}) } } @{ _stored_recipes($self) } ],
		recipe_max_bytes => $RECIPE_MAX_BYTES,
		language => $language,
	);
}

=head2 recipes_api

C<GET /api/recipes> -- The recipes the saved canvases were made by.

=head3 API SPECIFICATION

=head4 INPUT

None.

=head4 OUTPUT

  200 application/json
    { "recipes": [ { "title", "text", "set": {...},
                     "canvases": [ { "id", "name" }, ... ] }, ... ] }

One entry per recipe name, holding the newest text that made one of its
canvases, sorted by name.

=cut

sub recipes_api ($self) {
	return $self->render(json => { recipes => _stored_recipes($self) });
}

# _stored_recipes($self) -> \@recipes   (see recipes_api)
sub _stored_recipes :Protected ($self) {
	my $analyses = $self->_read_analyses;
	my %by;
	for my $id (sort keys %$analyses) {
		my $a = $analyses->{$id};
		next unless ref $a eq 'HASH' && _stored_recipe_ok($a->{recipe});
		my $r = $a->{recipe};
		my $entry = $by{ $r->{title} } //= { title => $r->{title}, canvases => [], updated => -1 };
		push @{ $entry->{canvases} }, { id => $id, name => $a->{name} // $id };
		if (($a->{updated} // 0) > $entry->{updated}) {
			@{$entry}{qw(text set updated)} = ($r->{text}, $r->{set} // {}, $a->{updated} // 0);
		}
	}
	return [ map { delete $by{$_}{updated}; $by{$_} } sort { lc $a cmp lc $b } keys %by ];
}

=head2 recipes_run

C<POST /api/recipes/run> -- Check or run a recipe.

=head3 API SPECIFICATION

=head4 INPUT

  application/json
    {
      "recipe": "recipe \"Sales\"\n...",   required; at most 256 KiB
      "set":    { "folder": "/srv/x" },    optional; wins over the recipe's set lines
      "dry":    true | false               optional; true checks and sends nothing
    }

=head4 OUTPUT

  200 application/json   the result of Database::BI::Recipe's run, when it
                         finished with no error
  400 application/json   the same, with errors (a mistake in the recipe, or a
                         step the server refused; steps before it stay done),
                         or { "error" } when the body is not a recipe

Each step goes through the route a browser would use (C</calc/save>,
C</lookups/save>, C</api/analyses>, C<POST /export>, ...), in this process, with
this request's session, so every check those routes make applies.

=cut

sub recipes_run ($self) {
	my $body = eval { decode_json($self->req->body) };
	return $self->render(json => { error => Database::BI::Controller::Dashboard::_message_text('error_recipe_body') }, status => 400)
		unless ref $body eq 'HASH' && defined $body->{recipe} && !ref $body->{recipe};
	my $set = ref $body->{set} eq 'HASH' ? $body->{set} : {};
	my $result = run_recipe($self, $body->{recipe},
		set => { map { $_ => $set->{$_} } grep { !ref $set->{$_} } keys %$set },
		dry => $body->{dry} ? 1 : 0,
	);
	return $self->render(json => $result, status => ($result->{ok} ? 200 : 400));
}

=head2 run_recipe

  my $result = Database::BI::Controller::Dashboard::run_recipe($c, $text, set => \%vars, dry => 0);

A package function, not a route: C<POST /api/recipes/run> and
C<script/bi-recipe> both call it.  It reads the recipe with
L<Database::BI::Recipe> and runs it, sending each step through the
application in this process (C<< $app->handler >>), with C<$c>'s cookies, so a
logged-in request's session carries over.

=head3 API SPECIFICATION

=head4 INPUT

  $c     a controller of this application
  $text  the recipe
  set    hashref of variable values; optional
  dry    boolean; optional

=head4 OUTPUT

The hashref C<Database::BI::Recipe::run> returns.

=cut

sub run_recipe {
	my ($c, $text, %opt) = @_;
	require Database::BI::Recipe;
	my $recipe = Database::BI::Recipe->parse(text => $text // '', set => $opt{set} // {});
	return $recipe->run(
		send    => _recipe_sender($c),
		resolve => sub { _recipe_source($c, $_[0]) },
		formula => \&Database::BI::Controller::Models::_calc_syntax_problem,
		dry     => $opt{dry} ? 1 : 0,
	);
}

# _recipe_sender($c) -> $code
#
# Sends one request through the application, in this process, and returns
# ($status, $json, $body).  The Host is localhost, which every Host check
# accepts; the session cookie is the caller's, so require_login lets through
# exactly whom it let through for the recipe.
sub _recipe_sender {
	my ($c) = @_;
	my $app    = $c->app;
	my $cookie = $c->tx ? $c->req->headers->cookie : undef;
	require Mojo::UserAgent;
	my $ua = Mojo::UserAgent->new;
	return sub {
		my ($method, $path, %req) = @_;
		# Accept-Encoding: Mojo::UserAgent asks for gzip unless told otherwise,
		# and Buffer would compress the reply that nothing here unpacks.
		my %headers = (
			Host => 'localhost',
			'Accept-Encoding' => 'identity',
			(defined $cookie ? (Cookie => $cookie) : ()),
			(defined $req{accept} ? (Accept => $req{accept}) : ()),
		);
		my @body = $req{form} ? (form => $req{form}) : $req{json} ? (json => $req{json}) : ();
		my $tx = $ua->build_tx($method => "http://localhost$path" => \%headers => @body);
		$app->handler($tx);
		my $res  = $tx->res;
		my $json = eval { $res->json };
		return ($res->code, $json, $res->body);
	};
}

# _recipe_source($c, \%source) -> (\@specs, $error)
#
# Turns a recipe's data line into the specs the routes read.  A file is
# refused outside file_roots here, as /open refuses it, and a pattern lists
# only files inside them; the routes check every spec again when they read it.
sub _recipe_source {
	my ($c, $source) = @_;
	my ($form, $value) = @{$source}{qw(form value)};

	if ($form eq 'table') {
		return (undef, sprintf(Database::BI::Controller::Dashboard::_message_text('error_recipe_table'), $value))
			unless defined Database::BI::Controller::Dashboard::_table_stem(Database::BI::Controller::Dashboard::_data_dir_for($c->app), $value);
		return (["table:$value"]);
	}
	if ($form eq 'url') {
		return (undef, Database::BI::Controller::Dashboard::_message_text('error_recipe_url')) unless $value =~ m{\Ahttps?://}i;
		return (["url:$value"]);
	}
	if ($form eq 'mariadb') {
		return (undef, sprintf(Database::BI::Controller::Dashboard::_message_text('error_recipe_mariadb'), $value))
			unless "mariadb:$value" =~ $MARIADB_SPEC_RE;
		return (["mariadb:$value"]);
	}
	if ($form eq 'spec') {
		return (["$value"]) if $value =~ m{\A(?:table|url|redis):}i || $value =~ $MARIADB_SPEC_RE;
		if ($value =~ m{\Apath:(.+)\z}s) {
			my ($file) = Database::BI::Controller::Dashboard::_split_path($1);
			my $refusal = Database::BI::Controller::Dashboard::_outside_roots($c, $file);
			return (undef, $refusal) if $refusal;
			return ([$value]);
		}
		return (undef, sprintf(Database::BI::Controller::Dashboard::_message_text('error_recipe_spec'), $value));
	}
	if ($form eq 'file') {
		# host:path and user@host:path: a file on another computer (read over SFTP, so
		# there is no file here to test), or here when the host is this computer.
		require Database::BI::Model::DataSource;
		my $named = Database::BI::Model::DataSource::host_path($value);
		if ($named =~ m{\A/\.\./([^/]+)/}) {
			my $host = $1;
			return (undef, sprintf(Database::BI::Controller::Dashboard::_message_text('error_recipe_file'), $value))
				unless Database::BI::Controller::Dashboard::_remote_allowed($c, $host);
			return (['path:' . $named . (defined $source->{table} ? "#$source->{table}" : '')]);
		}
		$value = $named;
		my $path = Database::BI::Controller::Dashboard::_recipe_path($c, $value);
		my $refusal = Database::BI::Controller::Dashboard::_outside_roots($c, $path);
		return (undef, $refusal) if $refusal;
		return (undef, sprintf(Database::BI::Controller::Dashboard::_message_text('error_recipe_file'), $path))
			unless CORE::index($path, "\0") < 0 && -f $path;
		return (['path:' . $path . (defined $source->{table} ? "#$source->{table}" : '')]);
	}

	# files: every data file the pattern matches, in name order, the first
	# being the one fields and lookups are filed under.  No {a,b}: braces
	# multiply, so a short pattern could ask for millions of names.
	my $pattern = Database::BI::Controller::Dashboard::_recipe_path($c, $value);
	require File::Glob;
	my @files = grep {
		CORE::index($_, "\0") < 0 && -f $_ && Database::BI::Controller::Dashboard::is_supported_file($_) && !Database::BI::Controller::Dashboard::_outside_roots($c, $_)
	} File::Glob::bsd_glob($pattern, File::Glob::GLOB_NOSORT());
	@files = sort @files;
	return (undef, sprintf(Database::BI::Controller::Dashboard::_message_text('error_recipe_files_none'), $pattern)) unless @files;
	return (undef, sprintf(Database::BI::Controller::Dashboard::_message_text('error_recipe_files_many'), $pattern, $RECIPE_MAX_FILES))
		if @files > $RECIPE_MAX_FILES;
	return ([ map { "path:$_" } @files ]);
}

# _share_secret($self) -> $secret_string
#
# The key share and embed tokens are signed with: config share_secret, else
# one derived from the application's first secret.  It used to fall back to a
# fixed string, the same on every install, so anyone could sign a token for
# any canvas, with any expiry, and read it without the password.  The first
# secret is random for each start unless config secrets sets it, so without
# either a restart ends every link (_share_links_last says which).  It is
# derived, not the secret itself, so a token is never a signature that the
# session cookie or a map list would also accept.
sub _share_secret :Protected ($self) {
	my $s = $self->app->config('share_secret') // '';
	return $s if !ref($s) && length $s;
	require Digest::SHA;
	return Digest::SHA::hmac_sha256_hex('Database::BI share tokens', $self->app->secrets->[0]);
}

# _share_links_last($self) -> 1 | 0
#
# Whether a share link outlives a restart: true when share_secret or secrets
# is configured, so the key is the same next time.
sub _share_links_last :Protected ($self) {
	my $s       = $self->app->config('share_secret') // '';
	my $secrets = $self->app->config('secrets');
	return (!ref($s) && length $s) || (ref($secrets) eq 'ARRAY' && @{$secrets}) ? 1 : 0;
}

# _make_share_token($self, $id, $expires) -> $token_string
#
# Signs with HMAC-SHA256 using Digest::SHA (Perl core since 5.10).
sub _make_share_token :Protected ($self, $id, $expires) {
	require Digest::SHA;
	require MIME::Base64;
	my $secret  = _share_secret($self);
	my $payload = "$id|$expires";
	my $hmac    = Digest::SHA::hmac_sha256_hex($payload, $secret);
	return MIME::Base64::encode_base64url("$payload|$hmac");
}

# _verify_share_token($self, $id, $token) -> 1 | undef
sub _verify_share_token :Protected ($self, $id, $token) {
	return undef unless defined $token && length $token;
	require MIME::Base64;
	my $decoded = eval { MIME::Base64::decode_base64url($token) };
	return undef unless defined $decoded;
	my ($tid, $expires, $hmac) = split /\|/, $decoded, 3;
	return undef unless defined $tid && defined $expires && defined $hmac;
	return undef unless $tid eq $id;
	return undef unless $expires =~ /\A\d+\z/ && $expires > time();
	require Digest::SHA;
	my $secret   = _share_secret($self);
	my $expected = Digest::SHA::hmac_sha256_hex("$id|$expires", $secret);
	return undef unless length($hmac) == length($expected);
	# Every character is compared, so the time taken says nothing about how
	# much of a guessed signature was right.
	my $diff = 0;
	$diff |= ord(substr($hmac, $_, 1)) ^ ord(substr($expected, $_, 1)) for 0 .. length($expected) - 1;
	return undef if $diff;
	return 1;
}

# POST /api/analyses/:id/share
sub analyses_share ($self) {
	my $id = $self->stash('id') // '';
	return $self->render(json => { error => Database::BI::Controller::Dashboard::_message_text('error_analysis_id_invalid') }, status => 400)
		unless $id =~ /\A[A-Za-z0-9]+\z/;

	my $analyses = $self->_read_analyses;
	return $self->render(json => { error => sprintf(Database::BI::Controller::Dashboard::_message_text('error_analysis_not_found'), $id) }, status => 404)
		unless exists $analyses->{$id};

	my $expires = time() + $SHARE_TOKEN_TTL;
	my $token   = _make_share_token($self, $id, $expires);
	my $url     = $self->req->url->base->to_string . "/share/$id?token=" . url_escape($token);

	$self->render(json => {
		token => $token, url => $url, expires => $expires,
		lasts_restart => _share_links_last($self) ? Mojo::JSON::true() : Mojo::JSON::false(),
	});
}

# ---------------------------------------------------------------------------
# Alerts: thresholds kept on a canvas, checked from the panel or on a timer
# ---------------------------------------------------------------------------

Readonly my $ALERT_MAX_THRESHOLDS => 50;
Readonly my $ALERT_RECENT         => 20;

# _alerts_error(\%alerts) -> $message | undef
#
# Purpose: Refuse a canvas's alerts that the check could not read.
# Entry:   { thresholds => [ { measure, op, value, col?, fn? } ], suppress?,
#          recovery? }.
# Exit:    A plain-English reason, or undef.
sub _alerts_error {
	my ($alerts) = @_;
	return 'alerts must be an object' unless ref $alerts eq 'HASH';
	my $list = $alerts->{thresholds} // [];
	return 'alerts.thresholds must be an array' unless ref $list eq 'ARRAY';
	return "alerts.thresholds may hold at most $ALERT_MAX_THRESHOLDS entries" if @$list > $ALERT_MAX_THRESHOLDS;
	my %ops = map { $_ => 1 } Database::BI::Alert::operators();
	my %fns = map { $_ => 1 } Database::BI::Alert::functions();
	for my $t (@$list) {
		return 'each alert threshold must be an object' unless ref $t eq 'HASH';
		for my $k (qw(measure op value)) {
			return "an alert threshold needs $k" unless defined $t->{$k} && !ref $t->{$k} && length $t->{$k};
		}
		return 'an alert threshold names a measure of 1 to 200 characters without control characters'
			unless length $t->{measure} <= 200 && $t->{measure} !~ /[\x00-\x1f\x7f:|]/;
		return "an alert threshold's comparison must be one of " . join(' ', sort keys %ops)
			unless $ops{ $t->{op} };
		return "an alert threshold's value must be a number"
			unless $t->{value} =~ /\A-?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)(?:[eE][+-]?[0-9]+)?\z/;
		if (defined $t->{fn} || defined $t->{col}) {
			return "an alert threshold's function must be one of " . join(' ', sort keys %fns)
				unless defined $t->{fn} && !ref $t->{fn} && $fns{ $t->{fn} };
			return 'an alert threshold needs a column unless it counts rows'
				if $t->{fn} ne 'count' && !(defined $t->{col} && !ref $t->{col} && length $t->{col});
			return 'an alert threshold names a column of up to 200 characters without control characters'
				if defined $t->{col} && (ref $t->{col} || length $t->{col} > 200 || $t->{col} =~ /[\x00-\x1f\x7f]/);
		}
	}
	if (defined $alerts->{suppress} && (ref $alerts->{suppress} || length $alerts->{suppress})) {
		return 'alerts.suppress must be a time such as 30m, 6h or 1d'
			unless !ref $alerts->{suppress} && defined Database::BI::Alert::parse_duration($alerts->{suppress});
	}
	return undef;
}

# _alerts_of(\%canvas) -> { thresholds, suppress, recovery }
#
# Purpose: The canvas's alerts in one shape, whether or not it has any.
sub _alerts_of {
	my ($a) = @_;
	my $al = ref $a->{alerts} eq 'HASH' ? $a->{alerts} : {};
	return {
		thresholds => [ grep { ref $_ eq 'HASH' } @{ ref $al->{thresholds} eq 'ARRAY' ? $al->{thresholds} : [] } ],
		suppress   => defined $al->{suppress} && !ref $al->{suppress} ? $al->{suppress} : '',
		recovery   => $al->{recovery} ? 1 : 0,
	};
}

# _alert_files($c) -> ($state_path, $log_path) | ()
#
# Purpose: Where alerts keep their memory and their log: the model folder,
#          beside analyses.json, where script/bi-alert keeps its state too.
sub _alert_files {
	my ($c) = @_;
	my $apath = $c->_analyses_path // return ();
	my $dir = Mojo::File->new($apath)->dirname;
	return ($dir->child('alerts-state.json')->to_string, $dir->child('alerts-log.json')->to_string,
		$dir->child('alerts-run.json')->to_string);
}

# GET /api/analyses/:id/alerts
#
# What the canvas's Alerts panel shows: the thresholds, the measures the canvas
# already defines, the recent alerts, and whether a delivery command is set.
sub alerts_get ($self) {
	my $id = $self->stash('id') // '';
	return $self->render(json => { error => Database::BI::Controller::Dashboard::_message_text('error_analysis_id_invalid') }, status => 400)
		unless $id =~ /\A[A-Za-z0-9]+\z/;
	my $a = $self->_read_analyses->{$id};
	return $self->render(json => { error => sprintf(Database::BI::Controller::Dashboard::_message_text('error_analysis_not_found'), $id) }, status => 404)
		unless $a;

	my $of = _alerts_of($a);
	my (undef, $log) = _alert_files($self);
	my @recent = grep { ($_->{id} // '') eq $id } Database::BI::Alert::load_log($log);
	@recent = reverse @recent;
	splice @recent, $ALERT_RECENT if @recent > $ALERT_RECENT;
	for my $e (@recent) { $e->{when} = Database::BI::Alert::iso($e->{time}) }

	my $every = $self->app->config('alert_every');
	$self->render(json => {
		%$of,
		spec     => ($a->{datasets} && $a->{datasets}[0] ? $a->{datasets}[0]{spec} : undef),
		measures => [ map { $_->{as} // $_->{alias} } grep { ref $_ eq 'HASH' } Database::BI::Alert::measures_of($a) ],
		recent   => \@recent,
		notify   => $self->app->config('alert_notify_cmd') ? Mojo::JSON::true() : Mojo::JSON::false(),
		every    => (defined $every && length $every ? "$every" : undef),
	});
}

# POST /api/analyses/:id/alerts/check   { "dry": true }
#
# Checks the canvas's thresholds now, exactly as the timer does.  "dry" reports
# without recording anything or delivering.
sub alerts_check ($self) {
	my $id = $self->stash('id') // '';
	return $self->render(json => { error => Database::BI::Controller::Dashboard::_message_text('error_analysis_id_invalid') }, status => 400)
		unless $id =~ /\A[A-Za-z0-9]+\z/;
	return $self->render(json => { error => sprintf(Database::BI::Controller::Dashboard::_message_text('error_analysis_not_found'), $id) }, status => 404)
		unless $self->_read_analyses->{$id};
	my $body = length($self->req->body // '') ? eval { decode_json($self->req->body) } : {};
	return $self->render(json => { error => Database::BI::Controller::Dashboard::_analysis_json_error($@) }, status => 400)
		unless ref $body eq 'HASH';

	my $r = check_alerts($self, $id, dry => $body->{dry} ? 1 : 0);
	return $self->render(json => { error => $r->{error} }, status => $r->{status} // 400) if $r->{error};
	$self->render(json => $r);
}

# check_alerts($c, $id, %opt) -> \%result
#
# Purpose: Check one canvas's thresholds against its first dataset: what the
#          Alerts panel's buttons and the timer both do.
# Entry:   $c is a controller; $id a saved canvas.  dry => 1 reports only; now
#          => $epoch replaces the clock (tests).
# Exit:    { lines, crossings, recoveries, delivered, problem?, dry } -- or
#          { error, status } when nothing could be checked.
# Side Effects: Unless dry: records announced crossings in alerts-state.json
#          (the throttle and recovery memory script/bi-alert shares), appends to
#          alerts-log.json, and runs config alert_notify_cmd once when anything
#          is announced.  A delivery that fails records nothing, so the next
#          check announces it again.
sub check_alerts {
	my ($c, $id, %o) = @_;
	croak 'check_alerts() needs a controller and a canvas id' unless ref $c && defined $id;
	my $a = $c->_read_analyses->{$id}
		or return { error => sprintf(Database::BI::Controller::Dashboard::_message_text('error_analysis_not_found'), $id), status => 404 };
	my $of = _alerts_of($a);
	return { error => Database::BI::Controller::Dashboard::_message_text('error_alerts_none'), status => 400 } unless @{ $of->{thresholds} };

	my ($state_path, $log_path) = _alert_files($c);
	return { error => Database::BI::Controller::Dashboard::_message_text('error_alerts_store'), status => 503 } unless defined $state_path;

	my $spec = $a->{datasets} && $a->{datasets}[0] ? $a->{datasets}[0]{spec} : undef;
	my ($source) = defined $spec ? $c->_open_spec($spec) : ();
	my $records = $source ? eval { $source->fetch_all } : undef;
	return { error => Database::BI::Controller::Dashboard::_message_text('error_alerts_data'), status => 400 } unless ref $records eq 'ARRAY';

	my @measures = Database::BI::Alert::measures_of($a);
	my $results = Database::BI::Alert::measure_results(\@measures, $records);

	my $dry      = $o{dry} ? 1 : 0;
	my $now      = $o{now} // time;
	my $suppress = Database::BI::Alert::parse_duration($of->{suppress}) // 0;
	my $lock     = Database::BI::Controller::Dashboard::_store_lock($c, $state_path);
	my ($state, $problem) = Database::BI::Alert::load_state($state_path);
	$c->app->log->warn("Alerts: $problem") if defined $problem;

	my $outcome = Database::BI::Alert::evaluate(
		id => $id, results => $results, now => $now, state => $state,
		checks => [ map { Database::BI::Alert::check_for($_) } @{ $of->{thresholds} } ],
		suppress => $suppress, suppress_text => $of->{suppress}, recovery => $of->{recovery}, keep => 1,
	);
	my @crossings  = @{ $outcome->{crossings} };
	my @recoveries = @{ $outcome->{recoveries} };

	my @text = (
		'Analysis: ' . ($a->{name} // ''),
		'Rows:     ' . scalar(@$records),
		'Measures:',
		(map { '  ' . $_ . ' = ' . ($results->{$_} // '(null)') } sort keys %$results),
		@{ $outcome->{lines} },
	);
	my %result = (lines => \@text, crossings => \@crossings, recoveries => \@recoveries,
		delivered => undef, dry => $dry);

	my @announced = (@crossings, @recoveries);
	my $failed = 0;
	my $command = $c->app->config('alert_notify_cmd');
	if (!$dry && @announced && defined $command && length $command) {
		my @parts;
		push @parts, sprintf('%d threshold crossing%s', scalar @crossings, @crossings == 1 ? '' : 's') if @crossings;
		push @parts, sprintf('%d recover%s', scalar @recoveries, @recoveries == 1 ? 'y' : 'ies') if @recoveries;
		my ($ok, $why) = Database::BI::Alert::deliver(
			command => $command, event => (@crossings ? 'crossed' : 'recovery'),
			subject => (@announced == 1 ? $announced[0] : join(', ', @parts)),
			message => join("\n", @text) . "\n", timeout => 30,
		);
		$result{delivered} = $ok ? 1 : 0;
		unless ($ok) {
			$failed = 1;
			$result{problem} = $why;
			$c->app->log->warn("Alerts: $why; the alert is not recorded, so the next check announces it again");
		}
	}

	# A failed delivery has told nobody, so the throttle must not remember it.
	unless ($dry || $failed) {
		if ($outcome->{changed}) {
			my ($ok, $why) = Database::BI::Alert::save_state($state_path, $state);
			$c->app->log->warn("Alerts: $why") unless $ok;
		}
		if (@announced) {
			my ($ok, $why) = Database::BI::Alert::append_log($log_path, $now, $id, \@crossings, \@recoveries);
			$c->app->log->warn("Alerts: $why") unless $ok;
		}
	}
	return \%result;
}

# run_scheduled_alerts($app, %opt) -> $count
#
# Purpose: The timer's work: check every canvas that has thresholds.  Called
#          every config alert_every seconds by every worker, so a stamp in
#          alerts-run.json, taken under a lock, lets one worker in a period do it.
# Entry:   every => seconds between checks; now => $epoch (tests).
# Exit:    How many canvases were checked (0 when another worker had, or none).
sub run_scheduled_alerts {
	my ($app, %o) = @_;
	# A controller of our own kind, as the scripts make one; it holds its
	# transaction weakly, so this sub keeps it.
	my $tx = Mojo::Transaction::HTTP->new;
	my $c  = Database::BI::Controller::Dashboard->new(app => $app, tx => $tx);
	my (undef, undef, $run_path) = _alert_files($c);
	return 0 unless defined $run_path;
	my $now = $o{now} // time;
	my $every = $o{every} // 0;
	{
		my $lock = Database::BI::Controller::Dashboard::_store_lock($c, $run_path);
		my ($run) = Database::BI::Alert::load_state($run_path);
		return 0 if $run->{last_run} && $now - $run->{last_run} < $every * 0.9;
		$run->{last_run} = $now;
		Database::BI::Alert::save_state($run_path, $run);
	}
	my $count = 0;
	my $all = $c->_read_analyses;
	for my $id (sort keys %$all) {
		next unless @{ _alerts_of($all->{$id})->{thresholds} };
		my $r = eval { check_alerts($c, $id, now => $now) };
		if (!$r || $r->{error}) {
			$app->log->warn("Alerts: canvas $id not checked: " . ($r ? $r->{error} : Database::BI::Controller::Dashboard::_tidy_error($@)));
			next;
		}
		$count++;
	}
	return $count;
}

# GET /share/:id?token=...
sub share_view ($self) {
	my $id    = $self->stash('id') // '';
	my $token = $self->param('token') // '';
	return $self->render(text => Database::BI::Controller::Dashboard::_message_text('error_analysis_id_invalid'), status => 400)
		unless $id =~ /\A[A-Za-z0-9]+\z/;
	return $self->render(text => Database::BI::Controller::Dashboard::_message_text('error_token_missing'), status => 401)
		unless length $token;
	unless (_verify_share_token($self, $id, $token)) {
		return $self->render(text => Database::BI::Controller::Dashboard::_message_text('error_token_invalid'), status => 403);
	}

	my $analyses = $self->_read_analyses;
	return $self->render(text => sprintf(Database::BI::Controller::Dashboard::_message_text('error_analysis_not_found'), $id), status => 404)
		unless exists $analyses->{$id};
	my $a = $analyses->{$id};

	my @visuals = @{ $a->{visuals} // [] };
	unless (@visuals) {
		return $self->render(text => 'This shared analysis has no visuals', status => 404);
	}

	# Reuse canvas_render logic by temporarily setting id in stash and
	# forwarding; set sharing_mode so the template hides admin controls.
	$self->stash(sharing_mode => 1);
	# Delegate to canvas_render which reads stash('id').
	return $self->canvas_render;
}

# GET /embed/:id?token=...
sub embed_view ($self) {
	my $id    = $self->stash('id') // '';
	my $token = $self->param('token') // '';
	return $self->render(text => Database::BI::Controller::Dashboard::_message_text('error_analysis_id_invalid'), status => 400)
		unless $id =~ /\A[A-Za-z0-9]+\z/;
	return $self->render(text => Database::BI::Controller::Dashboard::_message_text('error_token_missing'), status => 401)
		unless length $token;
	unless (_verify_share_token($self, $id, $token)) {
		return $self->render(text => Database::BI::Controller::Dashboard::_message_text('error_token_invalid'), status => 403);
	}

	my $analyses = $self->_read_analyses;
	return $self->render(text => sprintf(Database::BI::Controller::Dashboard::_message_text('error_analysis_not_found'), $id), status => 404)
		unless exists $analyses->{$id};
	my $a = $analyses->{$id};

	# Every HTML page gets this from the after_dispatch hook in Database::BI;
	# the page made to be framed says it itself, so it never depends on that.
	# The sites embed_frame_ancestors names are allowed by frame-ancestors,
	# which the browsers that know it follow in place of this header; those
	# that know only this header refuse them, which is the safe way to fail.
	$self->res->headers->header('X-Frame-Options' => 'SAMEORIGIN');
	my @framers = Database::BI::_embed_frame_ancestors($self->app->config);
	$self->stash(csp_frame_ancestors => \@framers) if @framers;

	my @visuals = @{ $a->{visuals} // [] };
	unless (@visuals) {
		return $self->render(text => 'This shared analysis has no visuals', status => 404);
	}

	# Drawn as on the canvas page, each card through its own failure: one card that
	# cannot be drawn says so, and leaves the others.
	my $ctx = _canvas_render_context($self, $a, $self->req->url->query->to_string);
	return $self->render(text => $ctx->{error}, status => $ctx->{status})
		if $ctx->{error};

	my (@rendered, $head);
	for my $i (0 .. $#visuals) {
		my $vis  = $visuals[$i];
		my $card = eval {
			_render_visual_html($self, 
				$vis, $ctx->{records}, $ctx->{columns}, $ctx->{src}, $i, $ctx->{spec_key}, 0, $ctx->{cross_row},
			);
		} // { error => Database::BI::Controller::Dashboard::_tidy_error($@) };
		$head //= $card->{head} if length($card->{head} // '');
		push @rendered, {
			id    => $i,
			title => ($vis->{title} // $card->{title} // ''),
			html  => $card->{html},
			error => $card->{error},
			kind  => ($vis->{kind} // ''),
			plain => _text_card_plain($vis),
		};
	}

	$self->stash(embed_mode => 1, sharing_mode => 1);
	my ($platform, $language) = $self->_resolve_template;
	$self->render(
		handler     => 'tt',
		template    => "$platform/$language/embed",
		format      => 'html',
		title       => $a->{name},
		canvas_id   => $id,
		canvas_name => $a->{name},
		visuals     => \@rendered,
		card_head   => ($head // ''),
		language    => $language,
	);
}

# GET /a/:id/visual/:n/:format
sub visual_download ($self) {
	my $id     = $self->stash('id')     // '';
	my $n      = $self->stash('n')      // 0;
	my $format = $self->stash('fmt') // '';

	return $self->render(text => Database::BI::Controller::Dashboard::_message_text('error_analysis_id_invalid'), status => 400)
		unless $id =~ /\A[A-Za-z0-9]+\z/;
	return $self->render(text => 'Format must be csv or png', status => 400)
		unless $format =~ /\A(?:csv|png)\z/;
	return $self->render(text => 'Visual index must be a non-negative integer', status => 400)
		unless $n =~ /\A\d+\z/;

	my $analyses = $self->_read_analyses;
	return $self->render(text => sprintf(Database::BI::Controller::Dashboard::_message_text('error_analysis_not_found'), $id), status => 404)
		unless exists $analyses->{$id};
	my $a = $analyses->{$id};

	my @visuals = @{ $a->{visuals} // [] };
	return $self->render(text => "Visual $n not found", status => 404)
		unless $n < scalar @visuals;
	return $self->render(text => Database::BI::Controller::Dashboard::_message_text('error_text_card_no_data'), status => 404)
		if ($visuals[$n]{kind} // '') eq 'text';

	if ($format eq 'csv') {
		$self->stash(buffer => 0);
		# The canvas names its own source: l= on this URL is no way to reach another.
		my $ctx = _canvas_render_context($self, $a, $self->req->url->query->to_string);
		return $self->render(text => $ctx->{error}, status => $ctx->{status})
			if $ctx->{error};
		my $records = $ctx->{records};
		for my $spec (@{ $visuals[$n]{filters} // [] }) {
			$records = Database::BI::Controller::Dashboard::_apply_filter_spec($records, $spec);
		}
		$self->res->headers->content_disposition(
			"attachment; filename=\"visual-$n.csv\""
		);
		return $self->render(data => Database::BI::Controller::Dashboard::_serialize_csv($records, $ctx->{columns}, 1), format => 'txt');
	}

	# PNG: not implemented in the server (canvas/SVG rendering is client-side).
	# Return 501 with a descriptive message.
	return $self->render(
		text   => 'PNG download requires the browser SVG renderer; use the PNG button on the card',
		status => 501,
	);
}


1;

__END__

=encoding utf8

=head1 NAME

Database::BI::Controller::Canvas - canvases

=head1 VERSION

0.028.1

=head1 DESCRIPTION

Saved canvases: their storage routes, cards, rendering, sharing, alerts and recipes.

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
