package Database::BI::Controller::Models;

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
our ($LOOKUP_NAME_RE);
BEGIN {
	no warnings 'once';
	*LOOKUP_NAME_RE = \$Database::BI::Controller::Dashboard::LOOKUP_NAME_RE;
}

# Allowed strptime-style date format patterns for the /dates/save endpoint, and
# the two time patterns that may be given beside one of them for a column that
# holds a clock time as well as a date.
Readonly my %ALLOWED_DATE_PATTERNS => map { $_ => 1 }
	qw(%m/%d/%Y %d/%m/%Y %d-%b-%Y);

Readonly my %ALLOWED_TIME_PATTERNS => map { $_ => 1 }
	qw(%H:%M %H:%M:%S);

# _calc_syntax_problem($expr) -> $message | undef
#
# Whether the formula can be read at all.  Save has no table to check column
# names against (a name may come from a lookup, an extraction or a cross-row
# column), so an "Unknown column" answer is taken as a column that will exist
# and compiling goes on; any other error is a mistake in the formula itself.
# The loop is bounded, so a formula naming many columns cannot spin.
sub _calc_syntax_problem {
	my ($expr) = @_;
	require Database::BI::Calc;
	my %cols;
	for (1 .. 200) {
		my $calc = Database::BI::Calc->new(expr => $expr, columns => [ sort keys %cols ]);
		return undef unless $calc->has_error;
		my $err = $calc->error;
		if ($err =~ /\AUnknown column '([^']+)'/ && !$cols{$1}) {
			$cols{$1} = 1;
			next;
		}
		return $err =~ /\S/ ? $err : 'the formula cannot be read';
	}
	return undef;
}

sub calc_save ($self) {
	my $lock = $self->_models_lock;	# read, change and write as one step
	my $spec = Database::BI::Controller::Dashboard::canonical_spec($self->param('l') // '');
	my $name = $self->param('name') // '';
	my $expr = $self->param('expr') // '';

	return $self->render(json => { error => 'l= required' }, status => 400)
		unless length $spec;
	return $self->render(
		json   => { error => $self->_i18n('error_calc_name', $name) },
		status => 400,
	) unless $name =~ /\A[A-Za-z_][A-Za-z0-9_]*\z/;
	return $self->render(json => { error => 'expr= required' }, status => 400)
		unless length $expr;

	# A formula that cannot be read is refused now, in words, rather than saved
	# and found out each time the table is drawn.
	if (defined(my $problem = _calc_syntax_problem($expr))) {
		return $self->render(
			json   => { error => $self->_i18n('error_calc_compile', $name, $problem) },
			status => 400,
		);
	}

	my $models = $self->_read_models;
	$models->{fields}{$spec}{$name} = $expr;
	$self->_write_models($models);
	$self->render(json => { ok => 1 });
}

sub calc_delete ($self) {
	my $lock = $self->_models_lock;	# read, change and write as one step
	my $spec = Database::BI::Controller::Dashboard::canonical_spec($self->param('l') // '');
	my $name = $self->param('name') // '';

	return $self->render(json => { error => 'l= required' }, status => 400)
		unless length $spec;

	my $models = $self->_read_models;
	delete $models->{fields}{$spec}{$name};
	$self->_write_models($models);
	$self->render(json => { ok => 1 });
}

sub calc_list ($self) {
	my $spec = Database::BI::Controller::Dashboard::canonical_spec($self->param('l') // '');
	return $self->render(json => { error => 'l= required' }, status => 400)
		unless length $spec;

	my $models = $self->_read_models;
	$self->render(json => { fields => $models->{fields}{$spec} // {} });
}

# ---------------------------------------------------------------------------
# Named-group CRUD  (POST /groups/save, POST /groups/delete, GET /groups/list)
# ---------------------------------------------------------------------------

sub groups_save ($self) {
	my $lock = $self->_models_lock;	# read, change and write as one step
	my $spec       = Database::BI::Controller::Dashboard::canonical_spec($self->param('l')     // '');
	my $col        = $self->param('col')   // '';
	my $group_name = $self->param('group') // '';

	# The panel sends one values= holding a line for each value; a script may just
	# as well repeat the parameter.
	my @values = map { split /\r?\n/ } @{ $self->every_param('values') // [] };

	return $self->render(json => { error => 'l= required' }, status => 400)
		unless length $spec;
	return $self->render(json => { error => 'col= required' }, status => 400)
		unless length $col;
	return $self->render(json => { error => 'group= required' }, status => 400)
		unless length $group_name;
	# A group with no values would match no row and show as (other) for all of
	# them, so a blank box is a mistake to report, not a group to keep.
	return $self->render(json => { error => 'values= required: one value on each line' }, status => 400)
		unless grep { /\S/ } @values;

	my $models = $self->_read_models;
	$models->{groups}{$spec}{$col}{$group_name} = \@values;
	$self->_write_models($models);
	$self->render(json => { ok => 1 });
}

sub groups_delete ($self) {
	my $lock = $self->_models_lock;	# read, change and write as one step
	my $spec       = Database::BI::Controller::Dashboard::canonical_spec($self->param('l')     // '');
	my $col        = $self->param('col')   // '';
	my $group_name = $self->param('group') // '';

	return $self->render(json => { error => 'l= required' }, status => 400)
		unless length $spec;

	my $models = $self->_read_models;
	if (length $col && length $group_name) {
		delete $models->{groups}{$spec}{$col}{$group_name};
	} elsif (length $col) {
		delete $models->{groups}{$spec}{$col};
	} else {
		delete $models->{groups}{$spec};
	}
	$self->_write_models($models);
	$self->render(json => { ok => 1 });
}

sub groups_list ($self) {
	my $spec = Database::BI::Controller::Dashboard::canonical_spec($self->param('l') // '');
	return $self->render(json => { error => 'l= required' }, status => 400)
		unless length $spec;

	my $models = $self->_read_models;
	$self->render(json => { groups => $models->{groups}{$spec} // {} });
}

# ---------------------------------------------------------------------------
# Date-pattern CRUD  (POST /dates/save, POST /dates/delete, GET /dates/list)
# ---------------------------------------------------------------------------

# dates_save: POST /dates/save?l=<spec>&col=<col>&pattern=<fmt>[&time=<fmt>][&as=timestamp]
# Stores a strptime-style date normalisation pattern for $col in models.json.
# Only the three patterns in %ALLOWED_DATE_PATTERNS are accepted, and only the
# two in %ALLOWED_TIME_PATTERNS beside one of them.
#
# A pattern on its own is stored as the string it has always been, so an
# existing entry keeps its meaning.  A time, or as=timestamp, stores the hash
# shape { date =>, time =>, as => } that Calc::date_normalise reads, and which
# normalises the column to 'YYYY-MM-DDTHH:MM:SS' -- the shape the date
# comparisons already read to the second, so a last_24_hours window filters on
# a column that has a pattern of this kind.
sub dates_save ($self) {
	my $lock = $self->_models_lock;	# read, change and write as one step
	my $spec    = Database::BI::Controller::Dashboard::canonical_spec($self->param('l')       // '');
	my $col     = $self->param('col')     // '';
	my $pattern = $self->param('pattern') // '';
	my $time    = $self->param('time')    // '';
	my $as      = $self->param('as')      // '';

	return $self->render(json => { error => 'l= required' }, status => 400)
		unless length $spec;
	return $self->render(json => { error => 'col= required' }, status => 400)
		unless length $col;
	return $self->render(
		json   => { error => $self->_i18n('error_date_pattern', $pattern) },
		status => 400,
	) unless $ALLOWED_DATE_PATTERNS{$pattern};
	return $self->render(
		json   => { error => $self->_i18n('error_date_time_pattern', $time) },
		status => 400,
	) if length($time) && !$ALLOWED_TIME_PATTERNS{$time};
	return $self->render(
		json   => { error => $self->_i18n('error_date_as', $as) },
		status => 400,
	) if length($as) && $as ne 'timestamp';

	my $stored = (length($time) || length($as))
		? { date => $pattern, (length($time) ? (time => $time) : ()), (length($as) ? (as => $as) : ()) }
		: $pattern;

	my $models = $self->_read_models;
	$models->{date_patterns}{$spec}{$col} = $stored;
	$self->_write_models($models);
	$self->render(json => { ok => 1 });
}

# dates_delete: POST /dates/delete?l=<spec>&col=<col>
# Removes the pattern for $col (or all patterns for $spec when col is absent).
sub dates_delete ($self) {
	my $lock = $self->_models_lock;	# read, change and write as one step
	my $spec = Database::BI::Controller::Dashboard::canonical_spec($self->param('l')   // '');
	my $col  = $self->param('col') // '';

	return $self->render(json => { error => 'l= required' }, status => 400)
		unless length $spec;

	my $models = $self->_read_models;
	if (length $col) {
		delete $models->{date_patterns}{$spec}{$col};
	} else {
		delete $models->{date_patterns}{$spec};
	}
	$self->_write_models($models);
	$self->render(json => { ok => 1 });
}

# dates_list: GET /dates/list?l=<spec>
# Returns { patterns: { col: pattern, ... } } for $spec, where a pattern is the
# date-format string it has always been or, for a column that also holds a time,
# { date =>, time =>, as => }.
sub dates_list ($self) {
	my $spec = Database::BI::Controller::Dashboard::canonical_spec($self->param('l') // '');
	return $self->render(json => { error => 'l= required' }, status => 400)
		unless length $spec;

	my $models = $self->_read_models;
	$self->render(json => { patterns => $models->{date_patterns}{$spec} // {} });
}

# ---------------------------------------------------------------------------
# Stored-lookup CRUD  (POST /lookups/save, POST /lookups/delete, GET /lookups/list)
# ---------------------------------------------------------------------------

# lookups_save: POST /lookups/save?l=<spec>&name=<ident>&file=<path>&key=<col>
#               [&col=<col>][&fields=<col>[,<col>...]][&default=<value>]
# Stores models.json lookups.<spec>.<name>.  The file is read now, so a file
# outside data_dir, a missing one, one too large, and a key or field it does not
# have are all 400s here rather than on the next page.  fields= may repeat or
# hold a comma-separated list; without it every column but the key is added.
sub lookups_save ($self) {
	my $lock = $self->_models_lock;	# read, change and write as one step
	my $spec = Database::BI::Controller::Dashboard::canonical_spec($self->param('l')    // '');
	my $name = $self->param('name') // '';
	my $key  = $self->param('key')  // '';
	my $col  = $self->param('col')  // '';
	my @fields = grep { length } map { split /,/ } @{ $self->every_param('fields') // [] };

	return $self->render(json => { error => 'l= required' }, status => 400)
		unless length $spec;
	return $self->render(json => { error => $self->_i18n('error_lookup_name', $name) }, status => 400)
		unless $name =~ $LOOKUP_NAME_RE;
	return $self->render(json => { error => 'key= required' }, status => 400)
		unless length $key;

	my %def = (
		file => $self->param('file') // '',
		key  => $key,
		(length $col ? (col => $col) : ()),
		(@fields ? (fields => \@fields) : ()),
		(defined $self->param('default') ? (default => $self->param('default')) : ()),
	);
	my $entry;
	my $ok = eval { $entry = $self->_load_lookup({ %def, name => $name }); 1 };
	return $self->render(json => { error => Database::BI::Controller::Dashboard::_tidy_error($@) }, status => 400) unless $ok;
	# The columns it adds, kept so that, should the file go, the columns
	# stay (empty) and cards naming them still draw.
	$def{seen_fields} = [ @{ $entry->{fields} } ] unless @fields;

	my $models = $self->_read_models;
	$models->{lookups}{$spec}{$name} = \%def;
	$self->_write_models($models);
	$self->render(json => { ok => 1 });
}

# lookups_delete: POST /lookups/delete?l=<spec>[&name=<ident>]
# Removes one lookup, or every lookup of $spec when name= is absent.
sub lookups_delete ($self) {
	my $lock = $self->_models_lock;	# read, change and write as one step
	my $spec = Database::BI::Controller::Dashboard::canonical_spec($self->param('l')    // '');
	my $name = $self->param('name') // '';

	return $self->render(json => { error => 'l= required' }, status => 400)
		unless length $spec;

	my $models = $self->_read_models;
	if (length $name) {
		delete $models->{lookups}{$spec}{$name};
	} else {
		delete $models->{lookups}{$spec};
	}
	$self->_write_models($models);
	$self->render(json => { ok => 1 });
}

# lookups_list: GET /lookups/list?l=<spec>
# Returns { lookups: { name: { file, key, col?, fields?, default? }, ... } }.
sub lookups_list ($self) {
	my $spec = Database::BI::Controller::Dashboard::canonical_spec($self->param('l') // '');
	return $self->render(json => { error => 'l= required' }, status => 400)
		unless length $spec;

	my $models = $self->_read_models;
	$self->render(json => { lookups => $models->{lookups}{$spec} // {} });
}

# ---------------------------------------------------------------------------
# Address lookups  (POST /lookups/addresses)
# ---------------------------------------------------------------------------

# lookups_addresses: POST /lookups/addresses?l=<spec>[&j=...][&c=...]&col=<col>
#                    &file=lookups/<name>.csv|<tmpdir>/<name>.csv[&key=<name>]
#                    &ranges=<file>[&columns=<a,b,...>] (repeated, in pairs)[&dry=1]
# Writes a lookup file: one row for each IP address in col (as the pipeline
# gives it), with what each ranges file says about it (Database::BI::Addresses).
# A ranges= may be a pattern; the last file it matches by name is read, so a
# monthly download is found whatever its date.  The file is written only in
# <data_dir>/lookups/ or directly in the temporary folder (_temp_folder; inside
# file_roots when that is set), and never over a file this route did not make (models
# address_files records each one), so a reader's own lookup is never lost.
# Answers are kept in <model_dir>/addresses/, so a second run reads nothing
# unless the addresses or the ranges file changed.  dry=1 checks the names
# and the files and writes nothing.
sub lookups_addresses ($self) {
	my $col  = $self->param('col')  // '';
	my $want = $self->param('file') // '';
	my $key  = $self->param('key');
	$key = 'ip' unless defined $key && length $key;
	my @ranges  = grep { length } @{ $self->every_param('ranges') // [] };
	my @columns = @{ $self->every_param('columns') // [] };
	my $bad = sub { $self->render(json => { error => $_[0] }, status => $_[1] // 400) };

	return $bad->('l= required') unless length($self->param('l') // '');
	return $bad->($self->_i18n('error_addresses_col')) unless length $col;
	return $bad->($self->_i18n('error_addresses_ranges')) unless @ranges;
	return $bad->($self->_i18n('error_lookup_name', $key)) unless $key =~ $LOOKUP_NAME_RE;

	# Where it goes: <data_dir>/lookups/<name>.csv, or <tmpdir>/<name>.csv, and
	# nowhere else.  $rel names it in the reply and in address_files: the path
	# under data_dir, or the temporary file's whole path.
	my $data_dir = Database::BI::Controller::Dashboard::_data_dir_for($self->app);
	my $target   = Mojo::File->new($want);
	$target = $data_dir->child($want) unless $target->is_abs;
	my $name = $target->basename;
	my $in   = Database::BI::Controller::Dashboard::_canonical_path($target->dirname);
	my $tmp  = Database::BI::Controller::Dashboard::_temp_folder();
	my ($folder, $rel);
	if ($in eq Database::BI::Controller::Dashboard::_canonical_path($data_dir->child('lookups'))) {
		$folder = $data_dir->child('lookups');
		$rel    = "lookups/$name";
	}
	elsif (defined $tmp && $in eq $tmp && !Database::BI::Controller::Dashboard::_outside_roots($self, $tmp)) {
		$folder = Mojo::File->new($tmp);
		$rel    = $folder->child($name)->to_string;
	}
	return $bad->($self->_i18n('error_addresses_file', $want))
		unless defined $folder && $name =~ /\A[A-Za-z0-9_][A-Za-z0-9_.-]*\.csv\z/
			&& !-l $folder && (!-e $folder || -d $folder);
	my $dest = $folder->child($name);

	# The ranges files: a pattern reads its last file by name.
	my @read;
	for my $i (0 .. $#ranges) {
		my $pattern = Database::BI::Controller::Dashboard::_recipe_path($self, $ranges[$i]);
		require File::Glob;
		my ($file) = reverse sort grep { CORE::index($_, "\0") < 0 && -f $_ }
			File::Glob::bsd_glob($pattern, File::Glob::GLOB_NOSORT());
		return $bad->($self->_i18n('error_addresses_no_ranges', $ranges[$i])) unless defined $file;
		if (my $refusal = Database::BI::Controller::Dashboard::_outside_roots($self, $file)) {
			return $bad->($refusal, 403);
		}
		my $names = defined $columns[$i] && length $columns[$i]
			? [ map { s/\A\s+|\s+\z//gr } split /,/, $columns[$i] ] : undef;
		push @read, { file => $file, columns => $names };
	}

	my $lock   = $self->_models_lock;	# read, change and write as one step
	my $models = $self->_read_models;
	my $made   = ref $models->{address_files} eq 'HASH' ? $models->{address_files} : {};
	if ((-e $dest || -l $dest) && (!$made->{$rel} || -l $dest || !-f $dest)) {
		return $bad->($self->_i18n('error_addresses_not_ours', $rel), 403);
	}
	return $self->render(json => { ok => 1, dry => 1, file => $rel, ranges => [ map { $_->{file} } @read ] })
		if $self->param('dry');

	# The data is read without any stored lookup of this very file: it is
	# being remade, and the lookup may not fit it until it is.
	my $stored = $models->{lookups}{ Database::BI::Controller::Dashboard::canonical_spec($self->param('l')) };
	for my $lk (sort keys %{ ref $stored eq 'HASH' ? $stored : {} }) {
		my $f = $stored->{$lk}{file} // '';
		next unless length $f;
		my $path = Mojo::File->new($f)->is_abs ? Mojo::File->new($f) : $data_dir->child($f);
		$self->req->params->append(nolk => $lk) if Database::BI::Controller::Dashboard::_canonical_path($path) eq Database::BI::Controller::Dashboard::_canonical_path($dest);
	}
	my ($records, $cols) = $self->_run_export_pipeline;
	return if $self->stash('_reduce_error');
	return $bad->('Table not found', 404) unless $records;
	return $bad->($self->_i18n('error_addresses_column', $col)) unless grep { $_ eq $col } @$cols;

	require Database::BI::Addresses;
	my (%seen, @addresses, $others);
	for my $row (@$records) {
		my $v = $row->{$col};
		next unless defined $v && !ref $v;
		$v =~ s/\A\s+|\s+\z//g;
		next if !length $v || $seen{$v}++;
		if (Database::BI::Addresses->is_address($v)) { push @addresses, $v } else { $others++ }
	}
	return $bad->($self->_i18n('error_addresses_none', $col)) unless @addresses;

	my (@names, %value_of, %taken, @lines_read);
	$taken{$key} = 1;
	my $ok = eval {
		for my $r (@read) {
			my $answer = Database::BI::Addresses->match(
				addresses => \@addresses, file => $r->{file},
				($r->{columns} ? (columns => $r->{columns}) : ()),
				cache_dir => Database::BI::Controller::Dashboard::_model_dir_of($self->app)->child('addresses')->to_string,
			);
			for my $n (@{ $answer->{columns} }) {
				croak $self->_i18n('error_addresses_twice', $n) if $taken{$n}++;
			}
			push @names, @{ $answer->{columns} };
			for my $address (@addresses) {
				push @{ $value_of{$address} },
					@{ $answer->{found}{$address} // [ ('') x @{ $answer->{columns} } ] };
			}
			push @lines_read, $answer->{read};
		}
		1;
	};
	return $bad->(Database::BI::Controller::Dashboard::_tidy_error($@)) unless $ok;

	my @rows = map {
		my $address = $_;
		+{ $key => $address, map { $names[$_] => $value_of{$address}[$_] } 0 .. $#names };
	} sort @addresses;
	my $placed = grep { my $v = $value_of{$_}; grep { defined && length } @$v } @addresses;
	$ok = eval {
		$folder->make_path;
		Database::BI::Controller::Dashboard::_write_file_atomically($dest->to_string, Database::BI::Controller::Dashboard::_serialize_csv(\@rows, [ $key, @names ]));
		$made->{$rel} = { col => $col, spec => $self->param('l'), made => time };
		$models->{address_files} = $made;
		$self->_write_models($models);
		1;
	};
	return $self->render(json => { error => $self->_i18n('error_write_failed', Database::BI::Controller::Dashboard::_tidy_error($@)) }, status => 500)
		unless $ok;
	$self->render(json => {
		ok => 1, file => $rel, columns => [ $key, @names ], rows => scalar @addresses,
		placed => scalar $placed, not_addresses => $others // 0, read => \@lines_read,
	});
}

# ---------------------------------------------------------------------------
# Stored-extraction CRUD  (POST /extract/save, POST /extract/delete, GET /extract/list)
# ---------------------------------------------------------------------------

# extract_save: POST /extract/save?l=<spec>&name=<ident>&col=<col>&pattern=<re>
#               [&fields=<group>[,<group>...]]
# Stores models.json extractions.<spec>.<name> = { col, pattern, fields }.  The
# pattern is compiled now, so one that is too long, uses a refused construct,
# does not compile or names no group is a 400 here.  fields= picks some of the
# named groups; without it every named group becomes a column.
sub extract_save ($self) {
	my $lock = $self->_models_lock;	# read, change and write as one step
	my $spec    = Database::BI::Controller::Dashboard::canonical_spec($self->param('l')       // '');
	my $name    = $self->param('name')    // '';
	my $col     = $self->param('col')     // '';
	my $pattern = $self->param('pattern') // '';
	my @fields  = grep { length } map { split /,/ } @{ $self->every_param('fields') // [] };

	return $self->render(json => { error => 'l= required' }, status => 400)
		unless length $spec;
	return $self->render(json => { error => $self->_i18n('error_extract_name', $name) }, status => 400)
		unless $name =~ $LOOKUP_NAME_RE;
	return $self->render(json => { error => 'col= required' }, status => 400)
		unless length $col;
	return $self->render(json => { error => 'pattern= required' }, status => 400)
		unless length $pattern;

	my %def = (col => $col, pattern => $pattern, (@fields ? (fields => \@fields) : ()));
	my $fields;
	my $ok = eval { (undef, $fields) = $self->_compile_extraction($name, \%def); 1 };
	return $self->render(json => { error => Database::BI::Controller::Dashboard::_tidy_error($@) }, status => 400) unless $ok;
	$def{fields} = $fields;

	my $models = $self->_read_models;
	$models->{extractions}{$spec}{$name} = \%def;
	$self->_write_models($models);
	$self->render(json => { ok => 1, fields => $fields });
}

# extract_delete: POST /extract/delete?l=<spec>[&name=<ident>]
# Removes one extraction, or every extraction of $spec when name= is absent.
sub extract_delete ($self) {
	my $lock = $self->_models_lock;	# read, change and write as one step
	my $spec = Database::BI::Controller::Dashboard::canonical_spec($self->param('l')    // '');
	my $name = $self->param('name') // '';

	return $self->render(json => { error => 'l= required' }, status => 400)
		unless length $spec;

	my $models = $self->_read_models;
	if (length $name) {
		delete $models->{extractions}{$spec}{$name};
	} else {
		delete $models->{extractions}{$spec};
	}
	$self->_write_models($models);
	$self->render(json => { ok => 1 });
}

# extract_list: GET /extract/list?l=<spec>
# Returns { extractions: { name: { col, pattern, fields }, ... } }.
sub extract_list ($self) {
	my $spec = Database::BI::Controller::Dashboard::canonical_spec($self->param('l') // '');
	return $self->render(json => { error => 'l= required' }, status => 400)
		unless length $spec;

	my $models = $self->_read_models;
	$self->render(json => { extractions => $models->{extractions}{$spec} // {} });
}

# ---------------------------------------------------------------------------
# Geo column preferences CRUD  (POST /geo/save, POST /geo/delete, GET /geo/list)
#
# Stores the user's choice of lat/lon/loc columns for a given l= spec in
# models.json under geo.<spec>.columns.  The geocode cache itself lives under
# geo.<spec>.places and is written by _map_data independently.
# ---------------------------------------------------------------------------


1;

__END__

=encoding utf8

=head1 NAME

Database::BI::Controller::Models - model stores

=head1 VERSION

0.028.0

=head1 DESCRIPTION

The stored models a table can carry: calculated fields, groups, date formats, lookups and extractions.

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
