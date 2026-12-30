package Database::BI::Recipe;

use strict;
use warnings;
our $VERSION = '0.028.1';

# A recipe is a short text that says what to build: which data to read, the
# fields and lookups to keep with it, the canvases to draw and the files to
# write.  This module reads one (parse) and carries it out (run) through the
# same requests the browser makes, which a caller hands in as a code ref: the
# server's own checks -- file_roots, export_dirs, the formula reader, the
# canvas validator -- are then the recipe's checks too, and nothing here
# touches a store or a file.  See "RECIPES" in Database::BI for the language.

use Carp qw(croak);
use Readonly;
use File::Spec;
use Params::Get ();
use Params::Validate::Strict qw(validate_strict);
use Mojo::JSON qw(encode_json);
use Mojo::DOM;
use Database::BI::I18N ();

Readonly my $MAX_BYTES     => 262_144;	# a recipe longer than this is refused
Readonly my $MAX_LINES     => 5_000;
Readonly my $MAX_CARDS     => 100;	# on one canvas
Readonly my $MAX_CANVASES  => 20;	# in one recipe
Readonly my $TAB_STOP      => 8;
Readonly my $GRID_COLUMNS  => 12;	# Dashboard's $GRID_COLUMNS
Readonly my $MAX_HEIGHT    => 6;	# Dashboard's $MAX_ROW_SPAN
Readonly my $MIN_POINTS    => 8;	# a text card's size, as Dashboard allows
Readonly my $MAX_POINTS    => 96;
Readonly my $MAX_ZOOM      => 19;
Readonly my $IDENT_RE      => qr/\A[A-Za-z_][A-Za-z0-9_]*\z/;
Readonly my $COLOUR_RE     => qr/\A#[0-9a-fA-F]{6}\z/;
Readonly my $COUNT_ROWS    => '__count__';	# what a card's value is to count rows

Readonly my %WIDTH_WORD => (
	full => 12, half => 6, third => 4, quarter => 3,
	'two-thirds' => 8, 'three-quarters' => 9,
);

# The statements a line may start with, in the order the manual lists them.
Readonly my @STATEMENTS => qw(recipe set data join stack field addresses lookup extract group canvas export);

Readonly my @CARD_KINDS => qw(text bar pie line scatter heatmap stacked treemap histogram map wordcloud table);
Readonly my %CARD_KIND  => map { $_ => 1 } @CARD_KINDS;

# What a card is when nothing says otherwise: a text card is a full-width
# line, a map or a table is wide, and a chart takes half the canvas.
Readonly my %DEFAULT_SIZE => (
	text  => [12, 1],
	map   => [12, 3],
	table => [12, 3],
);
Readonly my @CHART_SIZE => (6, 3);

# The column settings each kind needs before it can be drawn.  Each entry is
# a list of alternatives, any one of which will do, and the words to say.
Readonly my %NEEDS => (
	bar       => [ [ ['cat'], 'a category' ] ],
	pie       => [ [ ['cat'], 'a category' ] ],
	line      => [ [ ['x'], 'an x column' ], [ ['y'], 'a y column' ] ],
	scatter   => [ [ ['x'], 'an x column' ], [ ['y'], 'a y column' ] ],
	heatmap   => [ [ ['x'], 'an x column' ], [ ['y'], 'a y column' ] ],
	stacked   => [ [ ['cat'], 'a category' ], [ ['series'], 'a series' ] ],
	treemap   => [ [ ['group', 'cat'], 'a group' ] ],
	histogram => [ [ ['col', 'value'], 'a column' ] ],
	map       => [ [ ['loc', 'lat'], 'a place, or a latitude and a longitude' ] ],
	wordcloud => [ [ ['col'], 'a column' ] ],
);

# The fonts and outline levels Dashboard accepts (its %TEXT_FONT_CSS keys and
# Boundary->levels); a card stored with another is drawn without it, so the
# recipe says so where the word was written.
Readonly my @FONTS  => qw(arial georgia times verdana trebuchet courier);
Readonly my @BOUNDS => qw(country state county city town neighbourhood);

# Words for filter comparisons, longest first so "is not empty" is read before
# "is not" and "is".  Each gives the filter operator and how many values follow.
Readonly my @COMPARISONS => (
	[ 'is not empty' => 'notempty', 0 ],
	[ 'is empty'     => 'empty',    0 ],
	[ 'differs from' => 'differ',   1 ],
	[ 'starts with'  => 'starts',   1 ],
	[ 'is not'       => 'ne',       1 ],
	[ 'is in'        => 'in',      -1 ],
	[ 'contains'     => 'contains', 1 ],
	[ 'between'      => 'between',  2 ],
	[ 'is'           => 'eq',       1 ],
	[ 'in'           => 'in',      -1 ],
	[ '='            => 'eq',       1 ],
	[ '=='           => 'eq',       1 ],
	[ '!='           => 'ne',       1 ],
	[ '<>'           => 'ne',       1 ],
	[ '<='           => 'le',       1 ],
	[ '>='           => 'ge',       1 ],
	[ '<'            => 'lt',       1 ],
	[ '>'            => 'gt',       1 ],
);

Readonly my @MEASURES => qw(sum avg min max count count_distinct median stdev first last range);
Readonly my %MEASURE  => map { $_ => 1 } @MEASURES;

Readonly my %MESSAGES => (
	line                   => 'line %d: %s',
	error_too_long         => 'The recipe is longer than %d bytes.',
	error_too_many_lines   => 'The recipe has more than %d lines.',
	error_quote            => 'a quotation mark is not closed',
	error_variable         => 'nothing has been set as $%s: set it first, with set %s "..."',
	error_first            => 'a recipe starts with its name, such as: recipe "Monthly sales"',
	error_title_twice      => 'the recipe already has a name',
	error_statement        => '"%s" does not start a statement; a line starts with one of: %s',
	error_children         => 'nothing may be indented under this line',
	error_set              => 'write set NAME "value", where NAME is letters, digits and _',
	error_no_data          => 'say which data to use first, with a data line',
	error_source           => 'name the data as table NAME, file "PATH", files "PATTERN", url "ADDRESS" or mariadb SERVER/TABLE',
	error_extra            => '"%s" was not expected here',
	error_join             => 'write join SOURCE on COLUMN, or on COLUMN = COLUMN',
	error_field            => 'write field NAME = FORMULA',
	error_name             => '"%s" is not a name: use letters, digits and _, starting with a letter',
	error_needs            => '%s needs %s',
	error_one_value        => '%s needs one value',
	error_list             => '%s needs a list of names separated by commas',
	error_setting          => '"%s" is not a setting here; this line takes: %s',
	error_group            => 'write group "NAME" of COLUMN = "value", "value"',
	error_canvas_name      => 'a canvas needs a name, such as: canvas "Sales"',
	error_canvas_empty     => 'the canvas has no cards: indent them under it',
	error_canvas_twice     => 'the recipe already makes a canvas named "%s"',
	error_card_kind        => '"%s" is not a kind of card; use one of: %s',
	error_card_setting     => '"%s" is not a setting of a %s card; it takes: %s',
	error_card_text        => 'a text card needs its text, such as: text "Sales by region"',
	error_card_needs       => 'a %s card needs %s',
	error_width            => 'width is a number of columns from 1 to 12, or full, half, third, quarter, two-thirds or three-quarters',
	error_number           => '%s needs a whole number from %d to %d',
	error_colour           => '%s needs a colour such as #aa0000',
	error_font             => 'font is one of: %s',
	error_align            => 'align is left, centre or right',
	error_bounds           => 'bounds is one of: %s',
	error_labels           => 'labels is month (Aug 2025) or month-name (Aug), for YYYY-MM-DD dates',
	error_where            => 'write where COLUMN, a comparison, then the value; the comparisons are: %s',
	error_where_colon      => 'a column whose name holds a colon cannot be filtered',
	error_measure          => '"%s" is not a measure; use one of: %s, or p1 to p100',
	error_export           => 'write export "FILE" to "FOLDER", where the file ends .csv, .json or .sql',
	error_too_many_cards   => 'a canvas holds at most %d cards',
	error_too_many_canvases => 'a recipe makes at most %d canvases',
	error_nothing          => 'the recipe makes nothing: add a field, a lookup, an extraction, a group, a canvas or an export',
	error_addresses        => 'write addresses "lookups/FILE.csv" (or "$TMPDIR/FILE.csv") from COLUMN, then a ranges "FILE" line under it',
	error_addresses_line   => 'under addresses, a line is ranges "FILE" (with columns under it, or after it) or key NAME',
	warn_addresses_unplaced => '%d of the %d addresses in %s are in none of the ranges files, so their columns are empty',
	error_formula          => 'the formula for %s cannot be read: %s',
	error_refused          => '%s: %s',
	error_card             => 'the card "%s" cannot be drawn: %s',
	error_server           => 'the server gave no answer it could read (status %s)',
	error_canvas_page      => 'the canvas "%s" was saved but cannot be shown: %s',
	step_field             => 'Save the calculated field %s',
	step_lookup            => 'Save the lookup %s',
	step_extract           => 'Save the extraction %s',
	step_addresses         => 'Write %s from the addresses in %s',
	step_group             => 'Save the group %s of %s',
	step_canvas_new        => 'Make the canvas "%s"',
	step_canvas_update     => 'Update the canvas "%s"',
	step_export            => 'Write %s in %s',
);

# _msg($key, @args) -> $text
sub _msg {
	my ($key, @args) = @_;
	my $text = Database::BI::I18N::text(__PACKAGE__, \%MESSAGES, $key) // $key;
	return @args ? sprintf($text, @args) : $text;
}

=head1 NAME

Database::BI::Recipe - read and run a recipe that builds canvases and reports

=head1 VERSION

0.028.1

=head1 SYNOPSIS

  use Database::BI::Recipe;

  my $recipe = Database::BI::Recipe->parse(text => $text, set => { folder => '/srv/dmarc' });
  print "$_\n" for $recipe->errors;

  my $result = $recipe->run(
      send    => sub { my ($method, $path, %req) = @_; ...; return ($status, $json, $body) },
      resolve => sub { my ($source) = @_; ...; return (\@specs, $error) },
  );

=head1 DESCRIPTION

A recipe is a plain text file that says which data to read, which calculated
fields, lookups, extractions and groups to keep with it, which canvases to make
and which files to write.  The language is described in L<Database::BI/RECIPES>;
this is a sketch:

  recipe "Sales"
  data table sales
  field margin = price - cost
  canvas "Sales by region"
      bar "Margin by region"
          category region
          value sum of margin
          where year is 2026

The module only reads the text and turns it into requests.  It writes nothing
itself: C<run> hands each request to the C<send> code ref, which the
application points at its own routes, so the server's checks apply to a recipe
exactly as they apply to the browser.

The settings under a card (C<labels>, C<colours>, C<order>, C<no axis title>
and the rest) are listed in L<Database::BI/RECIPES>.  This module checks each
one against the card's kind and keeps it in the card's C<options>, so a
setting a kind does not take is a mistake with its line number.

=head1 METHODS

=head2 parse

Read a recipe.

=head3 API SPECIFICATION

=head4 INPUT

  text  string    the recipe; required (may be empty, which is an error)
  set   hashref   values for the recipe's variables, which win over its own
                  set lines; optional

=head4 OUTPUT

A C<Database::BI::Recipe> object.  It is returned even when the text has
mistakes: C<errors> lists them.

=head3 FORMAL SPECIFICATION

  parse : Text x (Name -> Value) -> Recipe
  errors(parse(t, s)) = [] => every statement of t is in items(parse(t, s))

=cut

sub parse {
	my $class = shift;
	my $raw   = Params::Get::get_params(undef, \@_) // {};
	my $args  = validate_strict(
		schema => {
			text => { type => 'string',  optional => 0 },
			set  => { type => 'hashref', optional => 1, default => {} },
		},
		input => $raw,
	);

	my %given = map { $_ => (defined $args->{set}{$_} ? "$args->{set}{$_}" : '') }
		grep { $_ =~ $IDENT_RE } keys %{ $args->{set} // {} };

	my $self = bless {
		text     => $args->{text},
		title    => undef,
		given    => \%given,
		# $TMPDIR is the system's temporary folder (File::Spec's tmpdir: the
		# TMPDIR, TEMP or TMP environment variable, else /tmp), unless the
		# recipe or its caller sets it.
		vars     => { TMPDIR => File::Spec->tmpdir, %given },
		items    => [],
		errors   => [],
		canvases => 0,
	}, $class;

	if (length($args->{text}) > $MAX_BYTES) {
		push @{ $self->{errors} }, _msg('error_too_long', $MAX_BYTES);
		return $self;
	}
	my @lines = split /\r?\n/, $args->{text}, -1;
	if (@lines > $MAX_LINES) {
		push @{ $self->{errors} }, _msg('error_too_many_lines', $MAX_LINES);
		return $self;
	}

	$self->_statement($_) for _tree(\@lines);

	push @{ $self->{errors} }, _msg('error_first')
		if !defined $self->{title} && !@{ $self->{errors} };
	push @{ $self->{errors} }, _msg('error_nothing')
		if !@{ $self->{errors} } && !grep { $_->{type} ne 'data' } @{ $self->{items} };
	return $self;
}

=head2 errors

  my @problems = $recipe->errors;

The mistakes C<parse> found, each a sentence that starts with its line number.
An empty list means the recipe can be run.

=head3 API SPECIFICATION

=head4 INPUT

None.

=head4 OUTPUT

A list of strings, C<"line N: ..."> (or, for a recipe too long to read, a
sentence with no line); empty when the recipe can be run.

=head2 title

  my $name = $recipe->title;

The name the recipe gives itself in its C<recipe> line.

=head3 API SPECIFICATION

=head4 INPUT

None.

=head4 OUTPUT

A string, or undef when the recipe has no C<recipe> line.

=head2 items

  my @statements = $recipe->items;

What the recipe does, in order.  For tests and for tools that show a recipe;
C<run> is what carries it out.

=head3 API SPECIFICATION

=head4 INPUT

None.

=head4 OUTPUT

A list of hashrefs, each with C<type> (C<data>, C<field>, C<lookup>,
C<extract>, C<group>, C<canvas>, C<export>) and C<line>, and the statement's
own keys: a field's C<name> and C<formula>; a canvas's C<name>, C<cards> (each
with C<kind>, C<title>, C<encode>, C<options>, C<filters>, C<w>, C<h>) and
C<layout>; every statement but C<data> its C<data> (C<left>, C<joins>,
C<stacks>) as it stood at that line.

=cut

# An object not made by parse (an empty one) has no errors and no items.
sub errors { return ref $_[0] ? @{ $_[0]{errors} // [] } : () }
sub title  { return ref $_[0] ? $_[0]{title} : undef }
sub items  { return ref $_[0] ? @{ $_[0]{items} // [] } : () }

# ---------------------------------------------------------------------------
# Reading the text
# ---------------------------------------------------------------------------

# _tree(\@lines) -> @nodes
#
# Each line that is not blank and not a comment becomes a node; a line
# indented further than the one above it belongs to that line.  A comment is a
# line whose first character that is not a space is #: a # anywhere else is
# text, because colours (#aa0000) and formulas hold one.
sub _tree {
	my ($lines) = @_;
	my (@top, @open);
	for my $i (0 .. $#$lines) {
		my $text = $lines->[$i];
		next if $text =~ /\A\s*(?:#|\z)/;
		my ($lead, $body) = $text =~ /\A([ \t]*)(.*?)\s*\z/;
		my $node = { line => $i + 1, indent => _width($lead), body => $body, children => [] };
		pop @open while @open && $open[-1]{indent} >= $node->{indent};
		push @{ @open ? $open[-1]{children} : \@top }, $node;
		push @open, $node;
	}
	return @top;
}

# _width($leading_space) -> $columns   (a tab moves to the next multiple of 8)
sub _width {
	my ($lead) = @_;
	my $col = 0;
	for my $ch (split //, $lead) {
		$col = $ch eq "\t" ? (int($col / $TAB_STOP) + 1) * $TAB_STOP : $col + 1;
	}
	return $col;
}

# _error($line, $key, @args) -> undef   (records the mistake)
sub _error {
	my ($self, $line, $key, @args) = @_;
	push @{ $self->{errors} }, _msg('line', $line, _msg($key, @args));
	return;
}

# _subst($text, $line) -> $text
#
# $name and ${name} are the value of a variable; $$ is a dollar sign.  A name
# with no value is a mistake rather than an empty string, which would make a
# path such as "$folder/*.xml" quietly mean "/*.xml".
sub _subst {
	my ($self, $text, $line) = @_;
	$text =~ s{\$(?:\{([A-Za-z_][A-Za-z0-9_]*)\}|([A-Za-z_][A-Za-z0-9_]*)|(\$))}{
		defined $3 ? '$'
		: exists $self->{vars}{ $1 // $2 } ? $self->{vars}{ $1 // $2 }
		: do { $self->_error($line, 'error_variable', ($1 // $2) x 2); '' }
	}ge;
	return $text;
}

# _tokens($text, $line) -> \@tokens or undef
#
# Words are separated by spaces; "double" quotes hold spaces and take \" \\
# \n \t, and keep any other backslash as written, so "C:\Users\me" is that
# folder; 'single' quotes hold anything but a single quote, as written (a
# Windows path holding \n or \t, C:\temp, needs them); a comma stands alone.  Each token is { type => word|string|comma, value }.
sub _tokens {
	my ($self, $text, $line) = @_;
	my @tok;
	while (1) {
		$text =~ /\G\s+/gc;
		last if (pos($text) // 0) >= length $text;
		if ($text =~ /\G"((?:[^"\\]|\\.)*)"/gc) {
			my $s = $1;
			$s =~ s/\\(.)/$1 eq 'n' ? "\n" : $1 eq 't' ? "\t" : $1 eq '"' || $1 eq '\\' ? $1 : "\\$1"/ge;
			push @tok, { type => 'string', value => $self->_subst($s, $line) };
		}
		elsif ($text =~ /\G'([^']*)'/gc) {
			push @tok, { type => 'string', value => $self->_subst($1, $line) };
		}
		elsif ($text =~ /\G,/gc) {
			push @tok, { type => 'comma', value => ',' };
		}
		elsif ($text =~ /\G([^\s,"']+)/gc) {
			push @tok, { type => 'word', value => $self->_subst($1, $line) };
		}
		else {
			return $self->_error($line, 'error_quote');
		}
	}
	return \@tok;
}

# _no_children($node) -> $ok
sub _no_children {
	my ($self, $node) = @_;
	return 1 unless @{ $node->{children} };
	$self->_error($node->{children}[0]{line}, 'error_children');
	return 0;
}

# _statement($node)
sub _statement {
	my ($self, $node) = @_;
	my ($word) = $node->{body} =~ /\A(\S+)/;
	$word = lc($word // '');

	if (!defined $self->{title} && $word ne 'recipe') {
		return $self->_error($node->{line}, 'error_first');
	}
	my $handler = $self->can("_st_$word");
	return $self->_error($node->{line}, 'error_statement', $word, join(', ', @STATEMENTS))
		unless $handler && grep { $_ eq $word } @STATEMENTS;

	# A formula is read as written, so it keeps its own spacing and quotes.
	return $self->_st_field($node) if $word eq 'field';

	my $tokens = $self->_tokens($node->{body}, $node->{line}) or return;
	shift @$tokens;
	return $self->$handler($node, $tokens);
}

# _value(\@tokens) -> $value or undef   (a word or a string, not a comma)
sub _value {
	my ($tokens) = @_;
	return undef unless @$tokens && $tokens->[0]{type} ne 'comma';	## no critic (ProhibitExplicitReturnUndef)
	return (shift @$tokens)->{value};
}

# _list(\@tokens) -> \@values or undef   (values separated by commas)
sub _list {
	my ($tokens) = @_;
	my @values;
	while (1) {
		my $v = _value($tokens);
		return undef unless defined $v;	## no critic (ProhibitExplicitReturnUndef)
		push @values, $v;
		last unless @$tokens && $tokens->[0]{type} eq 'comma';
		shift @$tokens;
	}
	return \@values;
}

# _leftover(\@tokens, $line) -> $ok   (a token left at the end is a mistake)
sub _leftover {
	my ($self, $tokens, $line) = @_;
	return 1 unless @$tokens;
	$self->_error($line, 'error_extra', $tokens->[0]{value});
	return 0;
}

sub _st_recipe {
	my ($self, $node, $tokens) = @_;
	return $self->_error($node->{line}, 'error_title_twice') if defined $self->{title};
	my $title = join ' ', map { $_->{value} } grep { $_->{type} ne 'comma' } @$tokens;
	return $self->_error($node->{line}, 'error_first') unless $title =~ /\S/;
	$self->{title} = $title;
	$self->_no_children($node);
	return;
}

sub _st_set {
	my ($self, $node, $tokens) = @_;
	my $name = _value($tokens);
	shift @$tokens if @$tokens && $tokens->[0]{value} eq '=';
	my $value = _value($tokens);
	return $self->_error($node->{line}, 'error_set')
		unless defined $name && $name =~ $IDENT_RE && defined $value && !@$tokens;
	$self->_no_children($node);
	# A value the caller gave (bi-recipe --set, the page's Run again) wins.
	$self->{vars}{$name} = $value unless exists $self->{given}{$name};
	return;
}

# _source(\@tokens, $line, $many) -> \%source or undef
sub _source {
	my ($self, $tokens, $line, $many) = @_;
	my $form = lc(_value($tokens) // '');
	my $value = _value($tokens);
	my %ok = (table => 1, file => 1, url => 1, mariadb => 1, spec => 1, ($many ? (files => 1) : ()));
	return $self->_error($line, 'error_source') unless $ok{$form} && defined $value && length $value;

	my %source = (form => $form, value => $value, line => $line);
	if ($form eq 'file' && @$tokens && lc($tokens->[0]{value}) eq 'table') {
		shift @$tokens;
		$source{table} = _value($tokens);
		return $self->_error($line, 'error_source') unless defined $source{table} && length $source{table};
	}
	if ($form eq 'table' || $form eq 'mariadb') {
		return $self->_error($line, 'error_source') if $value =~ /[\s|]/;
	}
	return \%source;
}

sub _st_data {
	my ($self, $node, $tokens) = @_;
	my $source = $self->_source($tokens, $node->{line}, 1) or return;
	$self->_leftover($tokens, $node->{line}) or return;
	$self->_no_children($node);
	$self->{data} = { left => $source, joins => [], stacks => [] };
	push @{ $self->{items} }, { type => 'data', line => $node->{line}, source => $source };
	return;
}

sub _st_join {
	my ($self, $node, $tokens) = @_;
	return $self->_error($node->{line}, 'error_no_data') unless $self->{data};
	my ($on) = grep { lc($tokens->[$_]{value}) eq 'on' } 0 .. $#$tokens;
	return $self->_error($node->{line}, 'error_join') unless defined $on;
	my @before = @{$tokens}[0 .. $on - 1];
	my @after  = @{$tokens}[$on + 1 .. $#$tokens];
	my $source = $self->_source(\@before, $node->{line}, 0) or return;
	$self->_leftover(\@before, $node->{line}) or return;
	my $left = _value(\@after);
	my $right = $left;
	if (@after && $after[0]{value} =~ /\A==?\z/) {
		shift @after;
		$right = _value(\@after);
	}
	return $self->_error($node->{line}, 'error_join') unless defined $left && defined $right && !@after;
	$self->_no_children($node);
	push @{ $self->{data}{joins} }, { source => $source, left => $left, right => $right };
	return;
}

sub _st_stack {
	my ($self, $node, $tokens) = @_;
	return $self->_error($node->{line}, 'error_no_data') unless $self->{data};
	my $source = $self->_source($tokens, $node->{line}, 1) or return;
	$self->_leftover($tokens, $node->{line}) or return;
	$self->_no_children($node);
	push @{ $self->{data}{stacks} }, $source;
	return;
}

# _snapshot() -> \%data   (the data as it stands at this line, for a canvas or export)
sub _snapshot {
	my ($self) = @_;
	my $d = $self->{data};
	return { left => $d->{left}, joins => [ @{ $d->{joins} } ], stacks => [ @{ $d->{stacks} } ] };
}

# field NAME = FORMULA, with lines indented under it carrying the formula on.
sub _st_field {
	my ($self, $node) = @_;
	my $text = join ' ', $node->{body}, map { _flatten($_) } @{ $node->{children} };
	my ($name, $formula) = $text =~ /\A\S+\s+(\S+?)\s*=\s*(.*)\z/s;
	return $self->_error($node->{line}, 'error_field')
		unless defined $name && defined $formula && $formula =~ /\S/;
	return $self->_error($node->{line}, 'error_name', $name) unless $name =~ $IDENT_RE;
	return $self->_error($node->{line}, 'error_no_data') unless $self->{data};
	$formula = $self->_subst($formula, $node->{line});
	push @{ $self->{items} }, {
		type => 'field', line => $node->{line}, name => $name, formula => $formula,
		data => $self->_snapshot,
	};
	return;
}

# _flatten($node) -> @bodies   (a node's text and its children's, in order)
sub _flatten {
	my ($node) = @_;
	return ($node->{body}, map { _flatten($_) } @{ $node->{children} });
}

# _pairs($node, \@tokens, \%shape) -> \%values or undef
#
# Settings written as KEYWORD VALUE, on the statement's own line or on lines
# indented under it.  %shape says which keywords there are and whether each
# takes one value or a list.
sub _pairs {
	my ($self, $node, $tokens, $shape) = @_;
	my %values;
	my @lines = ([ $node->{line}, $tokens ]);
	for my $child (@{ $node->{children} }) {
		return $self->_error($child->{children}[0]{line}, 'error_children') if @{ $child->{children} };
		my $t = $self->_tokens($child->{body}, $child->{line}) or return;
		push @lines, [ $child->{line}, $t ];
	}
	for my $pair (@lines) {
		my ($line, $t) = @$pair;
		while (@$t) {
			my $key = lc(_value($t) // ',');
			return $self->_error($line, 'error_setting', $key, join(', ', sort keys %$shape))
				unless $shape->{$key};
			my $v = $shape->{$key} eq 'list' ? _list($t) : _value($t);
			return $self->_error($line, $shape->{$key} eq 'list' ? 'error_list' : 'error_one_value', $key)
				unless defined $v;
			$values{$key} = $v;
		}
	}
	return \%values;
}

# addresses "lookups/FILE.csv" from COLUMN
#     ranges "PATTERN" [columns a, -, b]
#         [columns a, -, b]
#     [key NAME]
sub _st_addresses {
	my ($self, $node, $tokens) = @_;
	return $self->_error($node->{line}, 'error_no_data') unless $self->{data};
	my $file = _value($tokens);
	my $from = _value($tokens);
	my $col  = _value($tokens);
	return $self->_error($node->{line}, 'error_addresses')
		unless defined $file && length $file && defined $from && lc $from eq 'from'
			&& defined $col && length $col && !@$tokens;

	my (@ranges, $key);
	for my $child (@{ $node->{children} }) {
		my $t = $self->_tokens($child->{body}, $child->{line}) or return;
		my $word = lc(_value($t) // '');
		if ($word eq 'key') {
			$key = _value($t);
			return $self->_error($child->{line}, 'error_one_value', 'key') unless defined $key && !@$t;
			return $self->_error($child->{line}, 'error_name', $key) unless $key =~ $IDENT_RE;
			$self->_no_children($child) or return;
			next;
		}
		return $self->_error($child->{line}, 'error_addresses_line') unless $word eq 'ranges';
		my $where = _value($t);
		return $self->_error($child->{line}, 'error_one_value', 'ranges') unless defined $where && length $where;
		my $columns;
		my @more = ([ $child->{line}, $t ]);
		for my $grand (@{ $child->{children} }) {
			return $self->_error($grand->{children}[0]{line}, 'error_children') if @{ $grand->{children} };
			my $g = $self->_tokens($grand->{body}, $grand->{line}) or return;
			push @more, [ $grand->{line}, $g ];
		}
		for my $pair (@more) {
			my ($line, $g) = @$pair;
			next unless @$g;
			my $w = lc(_value($g) // '');
			return $self->_error($line, 'error_setting', $w, 'columns') unless $w eq 'columns';
			$columns = _list($g);
			return $self->_error($line, 'error_list', 'columns') unless $columns && !@$g;
		}
		push @ranges, { file => $where, columns => $columns };
	}
	return $self->_error($node->{line}, 'error_addresses') unless @ranges;
	push @{ $self->{items} }, {
		type => 'addresses', line => $node->{line}, file => $file, column => $col,
		key => $key, ranges => \@ranges, data => $self->_snapshot,
	};
	return;
}

sub _st_lookup {
	my ($self, $node, $tokens) = @_;
	my $name = _value($tokens) // '';
	return $self->_error($node->{line}, 'error_name', $name) unless $name =~ $IDENT_RE;
	return $self->_error($node->{line}, 'error_no_data') unless $self->{data};
	my $v = $self->_pairs($node, $tokens,
		{ file => 'one', key => 'one', column => 'one', fields => 'list', default => 'one' }) or return;
	for my $need (qw(file key)) {
		return $self->_error($node->{line}, 'error_needs', "lookup $name", $need) unless defined $v->{$need};
	}
	push @{ $self->{items} }, { type => 'lookup', line => $node->{line}, name => $name, %$v, data => $self->_snapshot };
	return;
}

sub _st_extract {
	my ($self, $node, $tokens) = @_;
	my $name = _value($tokens) // '';
	return $self->_error($node->{line}, 'error_name', $name) unless $name =~ $IDENT_RE;
	return $self->_error($node->{line}, 'error_no_data') unless $self->{data};
	my $v = $self->_pairs($node, $tokens, { column => 'one', pattern => 'one', fields => 'list' }) or return;
	for my $need (qw(column pattern)) {
		return $self->_error($node->{line}, 'error_needs', "extract $name", $need) unless defined $v->{$need};
	}
	push @{ $self->{items} }, { type => 'extract', line => $node->{line}, name => $name, %$v, data => $self->_snapshot };
	return;
}

# group "NAME" of COLUMN = "value", "value", ...
sub _st_group {
	my ($self, $node, $tokens) = @_;
	return $self->_error($node->{line}, 'error_no_data') unless $self->{data};
	my $name = _value($tokens);
	my $of   = _value($tokens);
	my $col  = _value($tokens);
	my $eq   = _value($tokens);
	my $values = (defined $eq && $eq eq '=') ? _list($tokens) : undef;
	return $self->_error($node->{line}, 'error_group')
		unless defined $name && length $name && defined $of && lc $of eq 'of'
			&& defined $col && $values && !@$tokens;
	$self->_no_children($node);
	push @{ $self->{items} }, {
		type => 'group', line => $node->{line}, name => $name, column => $col,
		values => $values, data => $self->_snapshot,
	};
	return;
}

sub _st_export {
	my ($self, $node, $tokens) = @_;
	return $self->_error($node->{line}, 'error_no_data') unless $self->{data};
	my $file = _value($tokens);
	my $to   = _value($tokens);
	my $dir  = _value($tokens);
	return $self->_error($node->{line}, 'error_export')
		unless defined $file && $file =~ /\A[^\/\\]+\.(?:csv|json|sql)\z/i
			&& defined $to && lc $to eq 'to' && defined $dir && length $dir && !@$tokens;

	my (@filters, $columns);
	for my $child (@{ $node->{children} }) {
		return $self->_error($child->{children}[0]{line}, 'error_children') if @{ $child->{children} };
		my $t = $self->_tokens($child->{body}, $child->{line}) or return;
		my $word = lc(_value($t) // '');
		if ($word eq 'where') {
			my $f = $self->_where($t, $child->{line}) or return;
			push @filters, $f;
		}
		elsif ($word eq 'columns') {
			$columns = _list($t);
			return $self->_error($child->{line}, 'error_list', 'columns') unless $columns && !@$t;
		}
		else {
			return $self->_error($child->{line}, 'error_setting', $word, 'where, columns');
		}
	}
	push @{ $self->{items} }, {
		type => 'export', line => $node->{line}, file => $file, dir => $dir,
		filters => \@filters, columns => $columns // [], data => $self->_snapshot,
	};
	return;
}

# _where(\@tokens, $line) -> $filter_spec or undef
#
# where COLUMN COMPARISON VALUE, read into the col:op:value form every filter
# in the application takes.
sub _where {
	my ($self, $t, $line) = @_;
	my $bad = sub {
		$self->_error($line, 'error_where', join(', ', map { $_->[0] } @COMPARISONS));
	};
	my $col = _value($t);
	return $bad->() unless defined $col && @$t;
	return $self->_error($line, 'error_where_colon') if $col =~ /:/;

	my @words = map { lc $_->{value} } @$t;
	my ($op, $count);
	for my $c (@COMPARISONS) {
		my @phrase = split / /, $c->[0];
		next if @phrase > @words;
		next if grep { $phrase[$_] ne $words[$_] } 0 .. $#phrase;
		next if grep { $_->{type} ne 'word' } @{$t}[0 .. $#phrase];
		splice @$t, 0, scalar @phrase;
		($op, $count) = @{$c}[1, 2];
		last;
	}
	return $bad->() unless defined $op;

	my $value = '';
	if ($count == 1) {
		$value = _value($t);
		return $bad->() unless defined $value;
	}
	elsif ($count == 2) {
		my $lo  = _value($t);
		my $and = _value($t);
		my $hi  = _value($t);
		return $bad->() unless defined $lo && defined $and && lc $and eq 'and' && defined $hi;
		$value = "$lo:$hi";
	}
	elsif ($count < 0) {
		my $list = _list($t) or return $bad->();
		$value = encode_json($list);
	}
	return $bad->() if @$t;
	return "$col:$op:$value";
}

# ---------------------------------------------------------------------------
# Canvases and their cards
# ---------------------------------------------------------------------------

sub _st_canvas {
	my ($self, $node, $tokens) = @_;
	return $self->_error($node->{line}, 'error_no_data') unless $self->{data};
	my $name = join ' ', map { $_->{value} } grep { $_->{type} ne 'comma' } @$tokens;
	return $self->_error($node->{line}, 'error_canvas_name') unless $name =~ /\S/;
	return $self->_error($node->{line}, 'error_canvas_twice', $name)
		if grep { $_->{type} eq 'canvas' && $_->{name} eq $name } @{ $self->{items} };
	return $self->_error($node->{line}, 'error_too_many_canvases', $MAX_CANVASES)
		if ++$self->{canvases} > $MAX_CANVASES;
	return $self->_error($node->{line}, 'error_canvas_empty') unless @{ $node->{children} };
	return $self->_error($node->{children}[$MAX_CARDS]{line}, 'error_too_many_cards', $MAX_CARDS)
		if @{ $node->{children} } > $MAX_CARDS;

	my $errors = @{ $self->{errors} };
	my @cards = map { $self->_card($_) } @{ $node->{children} };
	return if @{ $self->{errors} } > $errors;

	push @{ $self->{items} }, {
		type => 'canvas', line => $node->{line}, name => $name, cards => \@cards,
		layout => _flow(\@cards), data => $self->_snapshot,
	};
	return;
}

# _flow(\@cards) -> \@layout
#
# Cards go left to right in the order written, and a card that does not fit
# beside the ones before it starts a new row below the tallest of them.
sub _flow {
	my ($cards) = @_;
	my ($x, $y, $row_h) = (1, 1, 0);
	my @layout;
	for my $i (0 .. $#$cards) {
		my ($w, $h) = @{ $cards->[$i] }{qw(w h)};
		if ($x + $w - 1 > $GRID_COLUMNS) {
			($x, $y, $row_h) = (1, $y + $row_h, 0);
		}
		push @layout, { visual => $i, x => $x, y => $y, w => $w, h => $h };
		$x += $w;
		$row_h = $h if $h > $row_h;
	}
	return \@layout;
}

# The settings a card line may hold, by the words that start them.  Each says
# which kinds take it and reads its values into the card (_setting_table).
Readonly my %SETTING => _setting_table();

# _card($node) -> \%card or undef
sub _card {
	my ($self, $node) = @_;
	my $tokens = $self->_tokens($node->{body}, $node->{line}) or return;
	my $kind = lc(_value($tokens) // '');
	return $self->_error($node->{line}, 'error_card_kind', $kind, join(', ', @CARD_KINDS))
		unless $CARD_KIND{$kind};
	my $title = join ' ', map { $_->{value} } grep { $_->{type} ne 'comma' } @$tokens;

	my ($w, $h) = @{ $DEFAULT_SIZE{$kind} // \@CHART_SIZE };
	my %card = (line => $node->{line}, kind => $kind, title => $title,
		encode => {}, options => {}, filters => [], w => $w, h => $h);
	if ($kind eq 'text') {
		return $self->_error($node->{line}, 'error_card_text') unless $title =~ /\S/;
		%{ $card{options} } = (text => $title, plain => 1);
		$card{title} = '';
	}

	for my $child (@{ $node->{children} }) {
		return $self->_error($child->{children}[0]{line}, 'error_children') if @{ $child->{children} };
		my $t = $self->_tokens($child->{body}, $child->{line}) or return;
		my ($phrase, $setting);
		for my $n (4, 3, 2, 1) {	# the longest phrase is "add to each place"
			next if $n > @$t || grep { $_->{type} ne 'word' } @{$t}[0 .. $n - 1];
			my $words = lc join ' ', map { $_->{value} } @{$t}[0 .. $n - 1];
			next unless $SETTING{$words} && $SETTING{$words}{kinds}{$kind};
			($phrase, $setting) = ($words, $SETTING{$words});
			splice @$t, 0, $n;
			last;
		}
		unless ($setting) {
			my $word = @$t ? lc $t->[0]{value} : '';
			return $self->_error($child->{line}, 'error_card_setting', $word, $kind,
				join(', ', sort grep { $SETTING{$_}{kinds}{$kind} } keys %SETTING));
		}
		$setting->{read}->($self, \%card, $t, $child->{line}, $phrase) // return;
	}

	for my $need (@{ $NEEDS{$kind} // [] }) {
		my ($keys, $words) = @$need;
		return $self->_error($node->{line}, 'error_card_needs', $kind, $words)
			unless grep { defined $card{encode}{$_} } @$keys;
	}
	if ($kind eq 'map' && (defined $card{encode}{lat} ? 1 : 0) != (defined $card{encode}{lon} ? 1 : 0)) {
		return $self->_error($node->{line}, 'error_card_needs', $kind, 'a latitude and a longitude');
	}
	$card{encode}{value} //= $COUNT_ROWS if $kind eq 'pie';
	return \%card;
}

# Readers for the settings.  Each returns 1, or undef after recording the
# mistake, and takes ($self, \%card, \@tokens, $line, $phrase).

sub _one {
	my ($self, $t, $line, $phrase) = @_;
	my $v = _value($t);
	return $self->_error($line, 'error_one_value', $phrase) unless defined $v && !@$t;
	return $v;
}

sub _whole {
	my ($self, $t, $line, $phrase, $min, $max) = @_;
	my $v = $self->_one($t, $line, $phrase) // return;
	return $self->_error($line, 'error_number', $phrase, $min, $max)
		unless $v =~ /\A[0-9]{1,6}\z/ && $v >= $min && $v <= $max;
	return $v + 0;
}

sub _measure_ok {
	my ($fn) = @_;
	return $MEASURE{$fn} || ($fn =~ /\Ap([0-9]{1,3})\z/ && $1 >= 1 && $1 <= 100);
}

# value COLUMN | value rows | value FUNCTION of COLUMN
sub _measured_column {
	my ($self, $card, $t, $line, $phrase, $key) = @_;
	if (@$t == 3 && lc($t->[1]{value}) eq 'of' && $t->[1]{type} eq 'word') {
		my $fn = lc $t->[0]{value};
		return $self->_error($line, 'error_measure', $fn, join(', ', @MEASURES)) unless _measure_ok($fn);
		$card->{encode}{agg}  = $fn;
		$card->{encode}{$key} = $t->[2]{value};
		return 1;
	}
	my $v = $self->_one($t, $line, $phrase) // return;
	$card->{encode}{$key} = ($key eq 'value' && lc $v eq 'rows') ? $COUNT_ROWS : $v;
	return 1;
}

sub _column_setting {
	my ($key, $where) = @_;
	return sub {
		my ($self, $card, $t, $line, $phrase) = @_;
		my $v = $self->_one($t, $line, $phrase) // return;
		$card->{$where // 'encode'}{$key} = $v;
		return 1;
	};
}

sub _flag_setting {
	my ($key, $value) = @_;
	return sub {
		my ($self, $card, $t, $line, $phrase) = @_;
		return $self->_error($line, 'error_extra', $t->[0]{value}) if @$t;
		$card->{options}{$key} = $value;
		return 1;
	};
}

sub _list_setting {
	my ($key, $where) = @_;
	return sub {
		my ($self, $card, $t, $line, $phrase) = @_;
		my $list = _list($t);
		return $self->_error($line, 'error_list', $phrase) unless $list && !@$t;
		$card->{$where}{$key} = $list;
		return 1;
	};
}

sub _colour_setting {
	my ($key) = @_;
	return sub {
		my ($self, $card, $t, $line, $phrase) = @_;
		my $v = $self->_one($t, $line, $phrase) // return;
		return $self->_error($line, 'error_colour', $phrase) unless $v =~ $COLOUR_RE;
		$card->{options}{$key} = lc $v;
		return 1;
	};
}

sub _kinds { return { map { $_ => 1 } @_ } }

sub _setting_table {
	my @charts = grep { $_ ne 'text' } @CARD_KINDS;
	my @aggregating = qw(bar pie line stacked heatmap treemap);
	return (
	where => { kinds => _kinds(@charts), read => sub {
		my ($self, $card, $t, $line) = @_;
		my $f = $self->_where($t, $line) // return;
		push @{ $card->{filters} }, $f;
		return 1;
	} },
	width => { kinds => _kinds(@CARD_KINDS), read => sub {
		my ($self, $card, $t, $line, $phrase) = @_;
		my $v = lc($self->_one($t, $line, $phrase) // return);
		my $w = $WIDTH_WORD{$v} // ($v =~ /\A[0-9]{1,2}\z/ && $v >= 1 && $v <= $GRID_COLUMNS ? $v + 0 : undef);
		return $self->_error($line, 'error_width') unless $w;
		$card->{w} = $w;
		return 1;
	} },
	height => { kinds => _kinds(@CARD_KINDS), read => sub {
		my ($self, $card, $t, $line, $phrase) = @_;
		$card->{h} = $self->_whole($t, $line, $phrase, 1, $MAX_HEIGHT) // return;
		return 1;
	} },
	category => { kinds => _kinds(qw(bar pie stacked treemap)), read => _column_setting('cat') },
	value    => { kinds => _kinds(qw(bar pie stacked heatmap treemap histogram)), read => sub {
		my ($self, $card, $t, $line, $phrase) = @_;
		return $self->_measured_column($card, $t, $line, $phrase, 'value');
	} },
	x        => { kinds => _kinds(qw(line scatter heatmap)), read => _column_setting('x') },
	y        => { kinds => _kinds(qw(line scatter heatmap)), read => sub {
		my ($self, $card, $t, $line, $phrase) = @_;
		return $self->_measured_column($card, $t, $line, $phrase, 'y');
	} },
	series   => { kinds => _kinds(qw(line scatter stacked)), read => _column_setting('series') },
	group    => { kinds => _kinds(qw(treemap)), read => _column_setting('group') },
	column   => { kinds => _kinds(qw(histogram wordcloud)), read => _column_setting('col') },
	measure  => { kinds => _kinds(@aggregating), read => sub {
		my ($self, $card, $t, $line, $phrase) = @_;
		my $fn = lc($self->_one($t, $line, $phrase) // return);
		return $self->_error($line, 'error_measure', $fn, join(', ', @MEASURES)) unless _measure_ok($fn);
		$card->{encode}{agg} = $fn;
		return 1;
	} },
	size => { kinds => _kinds(qw(scatter treemap map text)), read => sub {
		my ($self, $card, $t, $line, $phrase) = @_;
		if ($card->{kind} eq 'text') {
			$card->{options}{size} = $self->_whole($t, $line, $phrase, $MIN_POINTS, $MAX_POINTS) // return;
			return 1;
		}
		my $v = $self->_one($t, $line, $phrase) // return;
		$card->{encode}{size} = $v;
		return 1;
	} },
	columns  => { kinds => _kinds(qw(table)), read => _list_setting('columns', 'encode') },
	rows     => { kinds => _kinds(qw(table)), read => sub {
		my ($self, $card, $t, $line, $phrase) = @_;
		$card->{options}{rows} = $self->_whole($t, $line, $phrase, 1, 100_000) // return;
		return 1;
	} },
	bins     => { kinds => _kinds(qw(histogram)), read => sub {
		my ($self, $card, $t, $line, $phrase) = @_;
		$card->{options}{bins} = $self->_whole($t, $line, $phrase, 1, 1000) // return;
		return 1;
	} },
	top      => { kinds => _kinds(qw(bar wordcloud)), read => sub {
		my ($self, $card, $t, $line, $phrase) = @_;
		my $n = $self->_whole($t, $line, $phrase, 1, 10_000) // return;
		$card->{options}{ $card->{kind} eq 'wordcloud' ? 'topn' : 'max_items' } = $n;
		return 1;
	} },
	horizontal    => { kinds => _kinds(qw(bar)), read => _flag_setting('orientation', 'horizontal') },
	order         => { kinds => _kinds(qw(bar)), read => _list_setting('order', 'options') },
	'no axis title' => { kinds => _kinds(qw(bar)), read => _flag_setting('no_x_label', 1) },
	labels        => { kinds => _kinds(qw(bar line)), read => sub {
		my ($self, $card, $t, $line, $phrase) = @_;
		my $v = lc($self->_one($t, $line, $phrase) // return);
		return $self->_error($line, 'error_labels') unless $v eq 'month' || $v eq 'month-name';
		$card->{options}{labels} = $v;
		return 1;
	} },
	colours       => { kinds => _kinds(qw(line)), read => sub {
		my ($self, $card, $t, $line, $phrase) = @_;
		my $list = _list($t);
		return $self->_error($line, 'error_list', $phrase) unless $list && !@$t;
		return $self->_error($line, 'error_colour', $phrase) if grep { $_ !~ $COLOUR_RE } @$list;
		$card->{options}{colours} = [ map { lc } @$list ];
		return 1;
	} },
	'show values' => { kinds => _kinds(qw(heatmap)), read => _flag_setting('show_values', 1) },
	scheme        => { kinds => _kinds(qw(bar pie line scatter heatmap stacked treemap histogram map)),
		read => _column_setting('scheme', 'options') },

	# A map.
	latitude  => { kinds => _kinds(qw(map)), read => _column_setting('lat') },
	longitude => { kinds => _kinds(qw(map)), read => _column_setting('lon') },
	place     => { kinds => _kinds(qw(map)), read => sub {
		my ($self, $card, $t, $line, $phrase) = @_;
		my $list = _list($t);
		return $self->_error($line, 'error_list', $phrase) unless $list && !@$t;
		$card->{encode}{loc} = @$list == 1 ? $list->[0] : $list;
		return 1;
	} },
	'add to each place' => { kinds => _kinds(qw(map)), read => _column_setting('loc_text') },
	bounds => { kinds => _kinds(qw(map)), read => sub {
		my ($self, $card, $t, $line, $phrase) = @_;
		my $v = lc($self->_one($t, $line, $phrase) // return);
		$v = 'neighbourhood' if $v eq 'neighborhood';
		return $self->_error($line, 'error_bounds', join(', ', @BOUNDS)) unless grep { $_ eq $v } @BOUNDS;
		$card->{options}{bounds} = $v;
		return 1;
	} },
	heat           => { kinds => _kinds(qw(map)), read => _flag_setting('heat', 1) },
	weight         => { kinds => _kinds(qw(map)), read => _column_setting('weight', 'options') },
	shade          => { kinds => _kinds(qw(map)), read => _column_setting('shade', 'options') },
	'shade colour' => { kinds => _kinds(qw(map)), read => _colour_setting('shade_color') },
	'shade color'  => { kinds => _kinds(qw(map)), read => _colour_setting('shade_color') },
	popup          => { kinds => _kinds(qw(map)), read => _list_setting('popup', 'options') },
	zoom           => { kinds => _kinds(qw(map)), read => sub {
		my ($self, $card, $t, $line, $phrase) = @_;
		$card->{options}{zoom} = $self->_whole($t, $line, $phrase, 1, $MAX_ZOOM) // return;
		return 1;
	} },

	# A text card.
	font => { kinds => _kinds(qw(text)), read => sub {
		my ($self, $card, $t, $line, $phrase) = @_;
		my $v = lc($self->_one($t, $line, $phrase) // return);
		return $self->_error($line, 'error_font', join(', ', @FONTS)) unless grep { $_ eq $v } @FONTS;
		$card->{options}{font} = $v;
		return 1;
	} },
	align => { kinds => _kinds(qw(text)), read => sub {
		my ($self, $card, $t, $line, $phrase) = @_;
		my $v = lc($self->_one($t, $line, $phrase) // return);
		$v = 'center' if $v eq 'centre';
		return $self->_error($line, 'error_align') unless $v =~ /\A(?:left|center|right)\z/;
		$card->{options}{align} = $v;
		return 1;
	} },
	colour     => { kinds => _kinds(qw(text treemap map)), read => sub { _colour_or_column(@_) } },
	color      => { kinds => _kinds(qw(text treemap map)), read => sub { _colour_or_column(@_) } },
	background => { kinds => _kinds(qw(text)), read => _colour_setting('background') },
	bold       => { kinds => _kinds(qw(text)), read => _flag_setting('bold', 1) },
	italic     => { kinds => _kinds(qw(text)), read => _flag_setting('italic', 1) },
	framed     => { kinds => _kinds(qw(text)), read => _flag_setting('plain', 0) },

	# A map's markers take their colour from a column's value: "colour COLUMN",
	# then one "colour rule VALUE #rrggbb" for each value, the first to match
	# winning, and "colour default #rrggbb" for any other.
	'colour rule' => { kinds => _kinds(qw(map)), read => \&_colour_rule },
	'color rule'  => { kinds => _kinds(qw(map)), read => \&_colour_rule },
	'colour default' => { kinds => _kinds(qw(map)), read => _colour_setting('color_default') },
	'color default'  => { kinds => _kinds(qw(map)), read => _colour_setting('color_default') },

	# Anything the words above do not reach, by the name the canvas stores.
	encode => { kinds => _kinds(@charts), read => sub { _raw_setting('encode', @_) } },
	option => { kinds => _kinds(@CARD_KINDS), read => sub { _raw_setting('options', @_) } },
	);
}

# colour rule VALUE #rrggbb: a map's markers whose colour column holds VALUE
# (any case) take that colour.
sub _colour_rule {
	my ($self, $card, $t, $line, $phrase) = @_;
	my $value  = _value($t);
	my $colour = _value($t);
	return $self->_error($line, 'error_one_value', $phrase) unless defined $value && defined $colour && !@$t;
	return $self->_error($line, 'error_colour', $phrase) unless $colour =~ $COLOUR_RE;
	push @{ $card->{options}{color_rules} }, { op => 'eq', val => $value, color => lc $colour };
	return 1;
}

# colour: a text card's colour is #rrggbb; a treemap's is the column that
# colours its tiles.
sub _colour_or_column {
	my ($self, $card, $t, $line, $phrase) = @_;
	if ($card->{kind} eq 'text') {
		return _colour_setting('colour')->($self, $card, $t, $line, $phrase);
	}
	return _column_setting('color')->($self, $card, $t, $line, $phrase);
}

# encode KEY VALUE / option KEY VALUE: a key of the stored card, given as is.
sub _raw_setting {
	my ($where, $self, $card, $t, $line, $phrase) = @_;
	my $key = _value($t);
	return $self->_error($line, 'error_name', $key // '') unless defined $key && $key =~ $IDENT_RE;
	my $list = _list($t);
	return $self->_error($line, 'error_one_value', "$phrase $key") unless $list && !@$t;
	$card->{$where}{$key} = @$list == 1 ? $list->[0] : $list;
	return 1;
}

# ---------------------------------------------------------------------------
# Carrying it out
# ---------------------------------------------------------------------------

=head2 run

Carry the recipe out, or say what it would do.

=head3 API SPECIFICATION

=head4 INPUT

  send     coderef  ($method, $path, form => \%f | json => \%j, accept => $type)
                    -> ($status, $json_or_undef, $body); required
  resolve  coderef  (\%source) -> (\@specs, $error); turns a data line's source
                    into the specs the server reads (a files pattern becomes
                    every file it matches); required
  formula  coderef  ($formula) -> $problem_or_undef; checks a field's formula
                    on a dry run, when nothing is sent; optional
  dry      boolean  say what would be done, and send nothing; default 0

=head4 OUTPUT

  {
    ok       => 1 | 0,
    dry      => 1 | 0,
    title    => the recipe's name,
    steps    => [ { line, what, done => 1|0, error? }, ... ],
    canvases => [ { line, name, id, url, created => 1|0 }, ... ],
    exports  => [ { line, saved }, ... ],
    errors   => [ "line N: ...", ... ],   # what stopped it
    warnings => [ "line N: ...", ... ],   # cards that could not be drawn
  }

A step the server refuses stops the run: the steps before it stay done.

=head3 FORMAL SPECIFICATION

  run : Recipe x Send x Resolve -> Result
  errors(r) /= []  => run(r) = { ok: 0, errors: errors(r), steps: [] }
  dry              => no request is sent

=cut

sub run {
	my $self = shift;
	my $raw  = Params::Get::get_params(undef, \@_) // {};
	my $args = validate_strict(
		schema => {
			send    => { type => 'coderef', optional => 0 },
			resolve => { type => 'coderef', optional => 0 },
			formula => { type => 'coderef', optional => 1, default => undef },
			dry     => { type => 'boolean', optional => 1, default => 0 },
		},
		input => $raw,
	);

	my %result = (
		ok => 0, dry => ($args->{dry} ? 1 : 0), title => $self->{title},
		steps => [], canvases => [], exports => [],
		errors => [ @{ $self->{errors} } ], warnings => [],
	);
	return \%result if @{ $result{errors} };

	# Every source is found first, so a missing file stops the recipe before
	# anything is written.
	my %specs;
	for my $item (@{ $self->{items} }) {
		next unless $item->{data};
		for my $source ($item->{data}{left}, (map { $_->{source} } @{ $item->{data}{joins} }), @{ $item->{data}{stacks} }) {
			next if $specs{$source};
			my ($list, $error) = $args->{resolve}->($source);
			if (defined $error || !$list || !@$list) {
				push @{ $result{errors} }, _msg('line', $source->{line}, $error // _msg('error_source'));
				$specs{$source} = [];
				next;
			}
			$specs{$source} = $list;
		}
	}
	return \%result if @{ $result{errors} };

	for my $item (@{ $self->{items} }) {
		next if $item->{type} eq 'data';
		my $step = $self->_step($item, \%specs);
		if ($args->{dry}) {
			my $problem = $item->{type} eq 'field' && $args->{formula}
				? $args->{formula}->($item->{formula}) : undef;
			if (defined $problem) {
				push @{ $result{errors} }, _msg('line', $item->{line}, _msg('error_formula', $item->{name}, $problem));
				push @{ $result{steps} }, { line => $item->{line}, what => $step->{what}, done => 0, error => $problem };
				next;
			}
			# An address lookup's files are checked by the route, which with
			# dry=1 reads and writes nothing.
			if ($item->{type} eq 'addresses') {
				my ($status, $json) = $args->{send}->('POST', $step->{path}, form => { %{ $step->{form} }, dry => 1 });
				unless (defined $status && $status == 200 && ref $json eq 'HASH' && !defined $json->{error}) {
					my $why = ref $json eq 'HASH' && defined $json->{error} ? $json->{error} : _msg('error_server', $status // '?');
					push @{ $result{errors} }, _msg('line', $item->{line}, _msg('error_refused', $step->{what}, $why));
					push @{ $result{steps} }, { line => $item->{line}, what => $step->{what}, done => 0, error => $why };
					next;
				}
			}
			push @{ $result{steps} }, { line => $item->{line}, what => $step->{what}, done => 0 };
			next;
		}
		my $ok = $item->{type} eq 'canvas'
			? $self->_run_canvas($item, $step, $args->{send}, \%result)
			: $self->_run_step($item, $step, $args->{send}, \%result);
		last unless $ok;
	}
	$result{ok} = @{ $result{errors} } ? 0 : 1;
	return \%result;
}

# _data_params(\%data, \%specs) -> (l => $spec, j => [...], c => [...])
#
# A data line's source is the left spec (a pattern's first file); its other
# files, and every stack line's, are combined under it, as Browse's Combine
# selected does.
sub _data_params {
	my ($data, $specs) = @_;
	my @left = @{ $specs->{ $data->{left} } };
	my @joins = map { join '|', $specs->{ $_->{source} }[0], $_->{left}, $_->{right} } @{ $data->{joins} };
	my @stack = ((@left[1 .. $#left]), map { @{ $specs->{$_} } } @{ $data->{stacks} });
	return (l => $left[0], j => \@joins, c => \@stack);
}

# _step(\%item, \%specs) -> { what, method, path, form | json }
sub _step {
	my ($self, $item, $specs) = @_;
	my %data = _data_params($item->{data}, $specs);
	my $type = $item->{type};
	if ($type eq 'field') {
		return { what => _msg('step_field', $item->{name}), method => 'POST', path => '/calc/save',
			form => { l => $data{l}, name => $item->{name}, expr => $item->{formula} } };
	}
	if ($type eq 'lookup') {
		return { what => _msg('step_lookup', $item->{name}), method => 'POST', path => '/lookups/save',
			form => {
				l => $data{l}, name => $item->{name}, file => $item->{file}, key => $item->{key},
				(defined $item->{column} ? (col => $item->{column}) : ()),
				($item->{fields} ? (fields => join(',', @{ $item->{fields} })) : ()),
				(defined $item->{default} ? (default => $item->{default}) : ()),
			} };
	}
	if ($type eq 'addresses') {
		return { what => _msg('step_addresses', $item->{file}, $item->{column}), method => 'POST', path => '/lookups/addresses',
			form => {
				l => $data{l}, (@{ $data{j} } ? (j => $data{j}) : ()), (@{ $data{c} } ? (c => $data{c}) : ()),
				col => $item->{column}, file => $item->{file},
				(defined $item->{key} ? (key => $item->{key}) : ()),
				ranges  => [ map { $_->{file} } @{ $item->{ranges} } ],
				columns => [ map { $_->{columns} ? join(',', @{ $_->{columns} }) : '' } @{ $item->{ranges} } ],
			} };
	}
	if ($type eq 'extract') {
		return { what => _msg('step_extract', $item->{name}), method => 'POST', path => '/extract/save',
			form => {
				l => $data{l}, name => $item->{name}, col => $item->{column}, pattern => $item->{pattern},
				($item->{fields} ? (fields => join(',', @{ $item->{fields} })) : ()),
			} };
	}
	if ($type eq 'group') {
		return { what => _msg('step_group', $item->{name}, $item->{column}), method => 'POST', path => '/groups/save',
			form => { l => $data{l}, col => $item->{column}, group => $item->{name}, values => join("\n", @{ $item->{values} }) } };
	}
	if ($type eq 'export') {
		return { what => _msg('step_export', $item->{file}, $item->{dir}), method => 'POST', path => '/export',
			form => {
				l => $data{l}, (@{ $data{j} } ? (j => $data{j}) : ()), (@{ $data{c} } ? (c => $data{c}) : ()),
				(@{ $item->{filters} } ? (f => $item->{filters}) : ()),
				(@{ $item->{columns} } ? (xcol => $item->{columns}) : ()),
				dir => $item->{dir}, filename => $item->{file},
			} };
	}

	# A canvas: the document POST /api/analyses takes.  Joins name their
	# right-hand data by an alias, as a canvas saved from /join does.
	my @datasets = ({ spec => $data{l}, alias => 'left' });
	my @joins;
	for my $n (0 .. $#{ $item->{data}{joins} }) {
		my $j = $item->{data}{joins}[$n];
		push @datasets, { spec => $specs->{ $j->{source} }[0], alias => 'j' . ($n + 1) };
		push @joins, { right => 'j' . ($n + 1), left_key => $j->{left}, right_key => $j->{right} };
	}
	my @visuals = map {
		my $c = $_;
		$c->{kind} eq 'text'
			? { kind => 'text', options => { %{ $c->{options} } } }
			: {
				kind => $c->{kind},
				encode => { %{ $c->{encode} } },
				(%{ $c->{options} } ? (options => { %{ $c->{options} } }) : ()),
				(@{ $c->{filters} } ? (filters => [ @{ $c->{filters} } ]) : ()),
				(length $c->{title} ? (title => $c->{title}) : ()),
			};
	} @{ $item->{cards} };
	return {
		what => _msg('step_canvas_new', $item->{name}),
		doc  => {
			name => $item->{name}, datasets => \@datasets, joins => \@joins, combines => $data{c},
			visuals => \@visuals, layout => $item->{layout},
			recipe => { title => $self->{title}, text => $self->{text}, set => { %{ $self->{given} } } },
		},
	};
}

# _run_step(\%item, \%step, $send, \%result) -> $ok
sub _run_step {
	my ($self, $item, $step, $send, $result) = @_;
	my ($status, $json) = $send->($step->{method}, $step->{path}, form => $step->{form});
	my %done = (line => $item->{line}, what => $step->{what});
	unless (defined $status && $status == 200 && ref $json eq 'HASH' && !defined $json->{error}) {
		my $why = ref $json eq 'HASH' && defined $json->{error} ? $json->{error} : _msg('error_server', $status // '?');
		push @{ $result->{steps} }, { %done, done => 0, error => $why };
		push @{ $result->{errors} }, _msg('line', $item->{line}, _msg('error_refused', $step->{what}, $why));
		return 0;
	}
	push @{ $result->{steps} }, { %done, done => 1 };
	push @{ $result->{exports} }, { line => $item->{line}, saved => $json->{saved} } if $item->{type} eq 'export';
	if ($item->{type} eq 'addresses' && defined $json->{rows} && defined $json->{placed} && $json->{placed} < $json->{rows}) {
		push @{ $result->{warnings} }, _msg('line', $item->{line},
			_msg('warn_addresses_unplaced', $json->{rows} - $json->{placed}, $json->{rows}, $item->{column}));
	}
	return 1;
}

# _run_canvas(\%item, \%step, $send, \%result) -> $ok
#
# A canvas this recipe made before (same recipe name, same canvas name) is
# replaced in place, so its address, share links and bookmarks stay; any
# other canvas, even one of the same name, is left alone.  The canvas is then
# drawn once, and a card that cannot be drawn (a column the data does not
# have) is a warning against its own line.
sub _run_canvas {
	my ($self, $item, $step, $send, $result) = @_;
	my ($status, $json) = $send->('GET', '/api/analyses');
	my ($id) = map { $_->{id} }
		grep { ($_->{recipe} // '') eq $self->{title} && ($_->{name} // '') eq $item->{name} }
		@{ ref $json eq 'HASH' && ref $json->{analyses} eq 'ARRAY' ? $json->{analyses} : [] };

	my $what = defined $id ? _msg('step_canvas_update', $item->{name}) : $step->{what};
	($status, $json) = defined $id
		? $send->('PATCH', "/api/analyses/$id", json => $step->{doc})
		: $send->('POST', '/api/analyses', json => $step->{doc});
	my $ok = defined $status && ($status == 200 || $status == 201) && ref $json eq 'HASH' && defined $json->{id};
	unless ($ok) {
		my $why = ref $json eq 'HASH' && defined $json->{error} ? $json->{error} : _msg('error_server', $status // '?');
		push @{ $result->{steps} }, { line => $item->{line}, what => $what, done => 0, error => $why };
		push @{ $result->{errors} }, _msg('line', $item->{line}, _msg('error_refused', $what, $why));
		return 0;
	}
	$id = $json->{id};
	push @{ $result->{steps} }, { line => $item->{line}, what => $what, done => 1 };
	push @{ $result->{canvases} }, {
		line => $item->{line}, name => $item->{name}, id => $id, url => "/a/$id",
		created => ($status == 201 ? 1 : 0),
	};

	my ($page_status, undef, $page) = $send->('GET', "/a/$id", accept => 'text/html');
	my $dom = Mojo::DOM->new($page // '');
	if (!defined $page_status || $page_status != 200) {
		my $why = $dom->at('.not-found-msg') // $dom->at('body');
		push @{ $result->{warnings} }, _msg('line', $item->{line},
			_msg('error_canvas_page', $item->{name}, $why ? $why->all_text =~ s/\s+/ /gr =~ s/\A | \z//gr : $page_status // '?'));
	}
	for my $note ($dom->find('.lookup-missing-note')->each) {
		push @{ $result->{warnings} }, _msg('line', $item->{line}, $note->all_text =~ s/\s+/ /gr =~ s/\A | \z//gr);
	}
	for my $card ($dom->find('.visual-card[data-visual]')->each) {
		my $err = $card->at('.visual-error') or next;
		my $n = $card->attr('data-visual');
		my $c = ($n =~ /\A[0-9]+\z/) ? $item->{cards}[$n] : undef;
		next unless $c;
		my $name = length $c->{title} ? $c->{title} : $c->{kind};
		push @{ $result->{warnings} }, _msg('line', $c->{line}, _msg('error_card', $name, $err->all_text));
	}
	return 1;
}

1;

__END__

=head1 AUTHOR

Nigel Horne C<< <njh@nigelhorne.com> >>

=head1 LICENCE AND COPYRIGHT

Copyright 2026 Nigel Horne.

Usage is subject to the GPL2 licence terms.

=cut
