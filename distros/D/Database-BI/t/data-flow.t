use strict;
use warnings;
use Test::Most;
use Test::Mojo;
use Test::Mockingbird	qw(mock restore_all);
use Readonly;
use File::Spec		();
use File::Temp		qw(tempdir);
use Mojo::File		();
use Encode		qw(decode);
use Scalar::Util	qw(blessed);

# ======================================================================
# DU map for the 0.028.x lifecycles (sections 39-43).  D defines, U uses,
# K kills.  Earlier sections keep their own chains beside their tests.
#
#   DataSource::_unpack_gz
#     $tmp   D File::Temp->newdir   U $out path, rename   K scope exit on a croak,
#                                    or $self->{_gz_tmpdir} keeps it until DESTROY
#     $in    D Gunzip->new          U read loop           K close (on every exit,
#                                    including past the size cap)
#     $ofh   D open '>:raw' $out    U print each block    K close (before the
#                                    size croak, and after the loop)
#     $total D 0                    U each block, vs cap  K scope exit
#     $buf   D each read            U print               (no dead initial store)
#     $self->{_gz_tmpdir}  D on success only  U keeps the copy alive  K DESTROY
#
#   Dashboard::_store_lock / StoreLock::DESTROY
#     $fh    D open '>>' lock file  U flock LOCK_EX|LOCK_NB   K DESTROY (LOCK_UN, close)
#                                    or scope exit when the lock was not taken
#     %STORE_LOCKS_HELD{$path}  D when taken  U nested caller gets empty guard
#                                    K DESTROY
#
#   Alert::_write_json
#     $dir   D splitpath            U -d, make_path, tempfile
#     $fh/$tmp D tempfile           U print, close, rename   K close + unlink on
#                                    any failure; $path replaced only by rename
#
#   Filter object
#     {spec,column,op,value}  D parse   U matchers (never written afterwards)
#     {_matcher}              D first apply/matches   U every later row   K object
#     $records (apply)        U read only; the result is a new array
# ======================================================================

# ------------------------------------------------------------------
# Bootstrap: app loaded FIRST so modules enter %INC via require
# (post-CHECK), keeping :Private stash entries intact for direct calls.
# ------------------------------------------------------------------
my $t = Test::Mojo->new('Database::BI');
require Database::BI::Model::DataSource;
require Database::BI::Controller::Dashboard;
require Database::BI::Model::Geocode;

# The model store (.bi/) is shared state in the checkout: give this file its
# own directory, so a parallel run cannot create, read or write it underneath.
$t->app->config->{model_dir} = tempdir(CLEANUP => 1);

# Direct references to :Private package functions (intact post-CHECK).
my $DETECT_INFO  = \&Database::BI::Model::DataSource::_detect_file_info;
my $URL_LABEL    = \&Database::BI::Model::DataSource::_url_label;
my $CACHE_KEY    = \&Database::BI::Model::DataSource::_cache_key;
my $VALUES_LIKE  = \&Database::BI::Model::DataSource::_values_are_data_like;
my $SYNTH_COLS   = \&Database::BI::Model::DataSource::_synthesize_col_names;
my $WRITE_SQLITE = \&Database::BI::Controller::Dashboard::_write_sqlite_db;
my $SERIALIZE    = \&Database::BI::Controller::Dashboard::_serialize_csv;
my $FILTER       = \&Database::BI::Controller::Dashboard::_apply_filter_spec;
my $CSV_ROW      = \&Database::BI::Controller::Dashboard::_csv_row;
my $DEDUP        = \&Database::BI::Controller::Dashboard::_dedup_records;
my $COMBINE      = \&Database::BI::Controller::Dashboard::_combine_tables;
my $GET_COLS     = \&Database::BI::Controller::Dashboard::_get_columns;
my $BUILD_URL    = \&Database::BI::Controller::Dashboard::_build_export_url;
my $IS_SAFE      = \&Database::BI::Controller::Dashboard::_is_safe_url;
my $SAFE_BACK    = \&Database::BI::Controller::Dashboard::_safe_back_url;
my $HAS_POSITION = \&Database::BI::Model::Geocode::_has_position;
my $COORDINATES  = \&Database::BI::Model::Geocode::_coordinates;
my $BACKEND_OF   = \&Database::BI::Model::Geocode::_backend_of;

Readonly my $DIR  => tempdir(CLEANUP => 1);

# Fixed sample dataset -- column order matters for header assertions.
Readonly my @RECS => (
	{ name => 'Alice', amount => '500', region => 'North' },
	{ name => 'Bob',   amount => '100', region => 'South' },
	{ name => 'Carol', amount => '300', region => 'North' },
);
Readonly my @COLS => qw(name amount region);

# ======================================================================
# Geocode stub packages (duck-typed; no Geo::Coder::Free needed).
# Used by sections 22-34.
# ======================================================================

{
	package DF::GeoPoint;
	# Minimal Geo::Location::Point-like object providing lat/lon/database.
	sub new {
		my ($class, %args) = @_;
		return bless \%args, $class;
	}
	sub latitude  { return $_[0]->{lat} }
	sub longitude { return $_[0]->{lon} }
	sub database  { return $_[0]->{database} }
}

{
	package DF::Geocoder;
	# Known-answers geocoder: returns DF::GeoPoint for recognised cities.
	# Increments $self->{calls} on each geocode_many invocation.
	sub new {
		my ($class, %known) = @_;
		return bless { known => \%known, calls => 0 }, $class;
	}
	sub valid_location {
		my ($self, $v) = @_;
		return 0 unless defined($v) && length($v);
		return 0 if $v =~ /\A\d+\z/;
		return 1;
	}
	sub geocode_many {
		my ($self, $places, %opts) = @_;
		$self->{calls}++;
		my %batch;
		for my $p (@{$places}) {
			$batch{$p} = $self->{known}{$p} if exists $self->{known}{$p};
		}
		return \%batch;
	}
}

{
	package DF::MissGeocoder;
	# All-miss geocoder: valid_location is permissive; geocode_many returns {}.
	sub new            { return bless { calls => 0 }, shift }
	sub valid_location {
		my ($self, $v) = @_;
		return defined($v) && length($v) && $v !~ /\A\d+\z/ ? 1 : 0;
	}
	sub geocode_many {
		my ($self, $places, %opts) = @_;
		$self->{calls}++;
		return {};
	}
}

{
	package DF::CountGeocoder;
	# Reports a custom 'lookups' integer; all values are misses (no position).
	sub new            { return bless { report_lookups => $_[1] }, $_[0] }
	sub valid_location { return 1 }
	sub geocode_many {
		my ($self, $places, %opts) = @_;
		return { lookups => $self->{report_lookups} };
	}
}

# Coordinates for two known English seaside towns, used throughout sections 22-34.
Readonly my $RAM_LAT =>  51.336;
Readonly my $RAM_LON =>   1.416;
Readonly my $MAR_LAT =>  51.384;
Readonly my $MAR_LON =>   1.386;

# _fresh_geo() -> ($geo, $gc)
#
# Creates a fresh Geocode object and its DF::Geocoder each call, so that the
# geocoder's call counter ($gc->{calls}) starts at 0 for every subtest.
sub _fresh_geo {
	my $gc = DF::Geocoder->new(
		Ramsgate => DF::GeoPoint->new(lat => $RAM_LAT, lon => $RAM_LON, database => 'stub'),
		Margate  => DF::GeoPoint->new(lat => $MAR_LAT, lon => $MAR_LON, database => 'stub'),
	);
	my $geo = Database::BI::Model::Geocode->new(geocoder => $gc, openaddr => 'test');
	return ($geo, $gc);
}

# ======================================================================
# Section 1: _detect_file_info -- file handle Open-Use-Close lifecycle
#
# DU chain: $fh D:270(declare) -> D:271(open) -> U:272(readline) ->
#           U:273(close) -> [next] -> no further use.
# close(273) is unconditional and precedes any "next" guard, so the
# handle is never left open even when readline returns undef.
# ======================================================================

subtest '_detect_file_info -- returns {} when no CSV or PSV file exists' => sub {
	my $info = $DETECT_INFO->($DIR, 'nosuchfile');
	is_deeply $info, {}, 'empty hashref for table with no csv/psv file';
};

subtest '_detect_file_info -- CSV header: sep_char, id, and columns populated' => sub {
	Mojo::File->new("$DIR/alpha.csv")->spew("id,name,amount\n1,Alice,500\n");
	my $info = $DETECT_INFO->($DIR, 'alpha');
	is   $info->{sep_char},  ',',                    'sep_char is comma for CSV';
	is   $info->{id},        'id',                   'id is first column name';
	is_deeply $info->{columns}, [qw(id name amount)], 'columns in header order';
};

subtest '_detect_file_info -- PSV header: sep_char forced to pipe, not sniffed' => sub {
	Mojo::File->new("$DIR/beta.psv")->spew("id|name|amount\n1|Alice|500\n");
	my $info = $DETECT_INFO->($DIR, 'beta');
	is $info->{sep_char}, '|', 'sep_char is pipe for PSV (assigned, not sniffed)';
	is $info->{id},       'id', 'id taken from PSV header';
};

subtest '_detect_file_info -- D::A native !-separator sniffed from .csv extension' => sub {
	# D::A stores data with "!" separator but uses .csv extension.
	# If splitting on comma yields one field that contains "!", sniff switches to "!".
	Mojo::File->new("$DIR/native.csv")->spew("entry!number!product\n1!42!Widget\n");
	my $info = $DETECT_INFO->($DIR, 'native');
	is $info->{sep_char}, '!', 'sep_char sniffed as ! for D::A native format';
	is $info->{id},  'entry', 'id = first column name from !-sep header';
	is_deeply $info->{columns}, [qw(entry number product)],
		'columns split correctly on ! separator';
};

subtest '_detect_file_info -- surrounding quotes and whitespace stripped from column names' => sub {
	Mojo::File->new("$DIR/quoted.csv")->spew(
		qq{"id"," name " ,"amount"\n1,Alice,500\n}
	);
	my $info = $DETECT_INFO->($DIR, 'quoted');
	is_deeply $info->{columns}, [qw(id name amount)],
		'quotes and whitespace stripped from each column name';
};

subtest '_detect_file_info -- FD lifecycle: no handle accumulation over repeated calls' => sub {
	SKIP: {
		skip '/proc/self/fd not available (non-Linux)', 1
			unless -d '/proc/self/fd';
		Mojo::File->new("$DIR/fdtest.csv")->spew("id,val\n1,x\n");
		my @before = glob('/proc/self/fd/*');
		$DETECT_INFO->($DIR, 'fdtest') for 1..10;
		my @after = glob('/proc/self/fd/*');
		is scalar(@after), scalar(@before),
			'no FD accumulation after 10 _detect_file_info calls';
	}
};

subtest '_detect_file_info -- FD lifecycle: handle closed when file is empty (no header)' => sub {
	# A 0-byte file returns the _file_is_empty sentinel (not {}); the handle
	# is explicitly closed before returning so there is no FD leak.
	Mojo::File->new("$DIR/empty_hdr.csv")->spew('');
	my $info = $DETECT_INFO->($DIR, 'empty_hdr');
	ok $info->{_file_is_empty}, 'empty file returns _file_is_empty sentinel';
	SKIP: {
		skip '/proc/self/fd not available (non-Linux)', 1
			unless -d '/proc/self/fd';
		my @before = glob('/proc/self/fd/*');
		$DETECT_INFO->($DIR, 'empty_hdr') for 1..5;
		my @after = glob('/proc/self/fd/*');
		is scalar(@after), scalar(@before), 'no FD leak for empty CSV file';
	}
};

# ======================================================================
# Section 2: DataSource new() -- DU chains in _init_backend
#
# $id_col D:331 (info->{id}//entry) -> U:332 (self->{_id_col})
#                                   -> U:339 (D::A constructor id arg)
# Both uses must receive the same value; verify via object introspection.
# ======================================================================

subtest 'DataSource::new -- _id_col and _columns set from CSV header' => sub {
	Mojo::File->new("$DIR/alpha.csv")->spew("id,name,amount\n1,Alice,500\n");
	my $ds = Database::BI::Model::DataSource->new(directory => $DIR, table => 'alpha');
	is   $ds->{_id_col}, 'id',                    '_id_col flows from detect_file_info';
	is_deeply $ds->{_columns}, [qw(id name amount)], '_columns holds header order';
};

subtest 'DataSource::new -- _id_col defaults to "entry" for SQLite (no CSV header)' => sub {
	SKIP: {
		eval { require DBI; DBI->install_driver('SQLite') }
			or skip 'DBD::SQLite not available', 2;
		require DBI;
		my $dbh = DBI->connect(
			"dbi:SQLite:dbname=$DIR/sqltest.sql", '', '',
			{ RaiseError => 1 },
		);
		$dbh->do('CREATE TABLE IF NOT EXISTS sqltest (name TEXT, val TEXT)');
		$dbh->disconnect;
		my $ds = Database::BI::Model::DataSource->new(
			directory => $DIR, table => 'sqltest',
		);
		is $ds->{_id_col},  'entry', '_id_col defaults to "entry" when no CSV/PSV header';
		is $ds->{_columns}, undef,   '_columns is undef for SQLite (no header sniff)';
	}
};

subtest 'DataSource::new -- synthesized _db object inherits Database::Abstraction' => sub {
	Mojo::File->new("$DIR/alpha.csv")->spew("id,name,amount\n1,Alice,500\n");
	my $ds = Database::BI::Model::DataSource->new(directory => $DIR, table => 'alpha');
	ok blessed($ds->{_db}),                         '_db is a blessed object';
	ok $ds->{_db}->isa('Database::Abstraction'), '_db inherits Database::Abstraction';
};

# ======================================================================
# Section 3: fetch_all -- DU chain for $data normalization
#
# $data D:469 -> U:474 (defined guard) -> U:480 (ref HASH check) ->
#     U+D:482 (normalize hashref to arrayref) -> U:485 (empty check) ->
#     U:489 (return)
# Each branch must be reachable and correct.
# ======================================================================

{
	Mojo::File->new("$DIR/dftest.csv")->spew("id,name\n1,Alice\n2,Bob\n");
	my ($ds_shared, $ds_err);
	eval {
		$ds_shared = Database::BI::Model::DataSource->new(
			directory => $DIR, table => 'dftest',
		);
	};
	$ds_err = $@;

	subtest 'fetch_all -- undef backend result normalised to []' => sub {
		skip 'DataSource construction failed', 2 if $ds_err;
		mock 'Database::Abstraction::selectall_hashref' => sub { return undef };
		my $result = $ds_shared->fetch_all;
		restore_all();
		is ref($result), 'ARRAY', 'undef from backend becomes an arrayref';
		is scalar(@$result), 0,  'empty arrayref (not undef) returned for undef backend';
	};

	subtest 'fetch_all -- arrayref backend result returned as-is' => sub {
		skip 'DataSource construction failed', 2 if $ds_err;
		my @expected = (
			{ id => '1', name => 'Alice' },
			{ id => '2', name => 'Bob' },
		);
		mock 'Database::Abstraction::selectall_hashref' => sub { return \@expected };
		my $result = $ds_shared->fetch_all;
		restore_all();
		is ref($result), 'ARRAY',   'arrayref returned for arrayref backend result';
		is_deeply $result, \@expected, 'arrayref values unchanged (no copy, same data)';
	};

	subtest 'fetch_all -- hashref backend result normalised to arrayref with carp' => sub {
		skip 'DataSource construction failed', 3 if $ds_err;
		my %hash_data = ( a => { id => 'a', name => 'Alice' } );
		mock 'Database::Abstraction::selectall_hashref' => sub { return \%hash_data };
		my @warnings;
		local $SIG{__WARN__} = sub { push @warnings, @_ };
		my $result = $ds_shared->fetch_all;
		restore_all();
		is   ref($result), 'ARRAY', 'hashref normalised to arrayref';
		is   scalar(@$result), 1,   'one element after values() normalization';
		like $warnings[0], qr/hashref|converted/i, 'warn_data_normalised carp emitted';
	};

	subtest 'fetch_all -- empty arrayref result triggers warn_empty_result carp' => sub {
		skip 'DataSource construction failed', 2 if $ds_err;
		mock 'Database::Abstraction::selectall_hashref' => sub { return [] };
		my @warnings;
		local $SIG{__WARN__} = sub { push @warnings, @_ };
		my $result = $ds_shared->fetch_all;
		restore_all();
		is_deeply $result, [], 'empty arrayref returned for empty backend result';
		like $warnings[0], qr/no records/i, 'warn_empty_result carp emitted';
	};

	subtest 'fetch_all -- backend exception converted to croak via error_fetch_failed' => sub {
		skip 'DataSource construction failed', 1 if $ds_err;
		mock 'Database::Abstraction::selectall_hashref' => sub {
			die "simulated backend failure\n";
		};
		throws_ok { $ds_shared->fetch_all } qr/simulated backend failure/,
			'backend die propagated as croak from fetch_all';
		restore_all();
	};
}

# ======================================================================
# Section 4: _url_label -- DU chain for $last
#
# $last D:56 (path component or '') -> U+D:57-59 (3 s/// mutations) ->
#   fallback? D+U:63-65 (hostname extraction) -> U:66 (lc return)
# The fallback branch fires when $last is empty or digit-leading.
# ======================================================================

subtest '_url_label -- path stem extracted and extension stripped' => sub {
	is $URL_LABEL->('http://example.com/data/sales.csv'), 'sales',
		'path stem used as label; extension stripped';
};

subtest '_url_label -- query string stripped before returning label' => sub {
	is $URL_LABEL->('http://example.com/report?q=2024'), 'report',
		'query string portion stripped from stem';
};

subtest '_url_label -- fragment stripped and non-alphanumeric sanitized' => sub {
	is $URL_LABEL->('http://example.com/my-report.csv#top'), 'my_report',
		'fragment stripped; hyphen sanitized to underscore';
};

subtest '_url_label -- digit-leading stem falls back to hostname (TABLE_NAME_RE safety)' => sub {
	# A stem like "2024data" starts with digit; the controller TABLE_NAME_RE
	# requires [A-Za-z_] at the start.  _url_label falls back to the hostname.
	my $label = $URL_LABEL->('http://example.com/2024data.csv');
	like $label, qr/\A[a-z_]/,
		'digit-leading stem replaced by hostname (letter/underscore start)';
};

subtest '_url_label -- no path component: hostname used as label' => sub {
	my $label = $URL_LABEL->('http://example.com/');
	like $label, qr/\Aexample/i, 'empty path yields hostname-derived label';
};

# ======================================================================
# Section 5: _write_sqlite_db -- resource lifecycle
#
# O~ anomaly (fixed): mid-flight DBI failure now triggers disconnect + unlink
# inside an eval wrapper in _write_sqlite_db, so no temp file is orphaned.
#
# D~ anomaly (not guarded): @quoted is empty when @$columns is empty, producing
# "CREATE TABLE data ()" which is invalid SQLite syntax.  In practice the
# controller always passes at least one column, so this path is never reached,
# but the code has no explicit guard for the empty-column edge case.
# ======================================================================

subtest '_write_sqlite_db -- returns valid SQLite3 binary on success' => sub {
	SKIP: {
		eval { require DBI; DBI->install_driver('SQLite') }
			or skip 'DBD::SQLite not available', 2;
		my $bytes = $WRITE_SQLITE->(undef, \@RECS, \@COLS);
		ok length($bytes) > 100, 'returns non-trivial byte string';
		is substr($bytes, 0, 15), 'SQLite format 3', 'starts with SQLite3 magic header';
	}
};

subtest '_write_sqlite_db -- tmpfile is unlinked after successful write' => sub {
	SKIP: {
		eval { require DBI; DBI->install_driver('SQLite') }
			or skip 'DBD::SQLite not available', 1;
		# The file is made by Database::Join::Catalog in TMPDIR: point that at
		# an empty folder and look for leftovers, rather than wrapping
		# tempfile() (a wrapper that called File::Temp::tempfile recursed
		# without end once Catalog, loaded after the mock, imported it).
		my $tmp = tempdir(CLEANUP => 1);
		local $ENV{TMPDIR} = $tmp;
		eval { $WRITE_SQLITE->(undef, \@RECS, \@COLS) };
		is_deeply [ glob("$tmp/*") ], [], 'tmpfile unlinked after successful _write_sqlite_db';
	}
};

subtest '_write_sqlite_db -- DBI connect failure produces croak' => sub {
	SKIP: {
		eval { require DBI } or skip 'DBI not available', 1;
		mock 'DBI::connect' => sub { return undef };
		my $err;
		eval { $WRITE_SQLITE->(undef, \@RECS, \@COLS) };
		$err = $@;
		restore_all();
		like $err, qr/gave no reason/,
			'a connect that returns undef still croaks, with a message';
	}
};

subtest '_write_sqlite_db -- empty records produce schema-only SQLite (no rows)' => sub {
	SKIP: {
		eval { require DBI; DBI->install_driver('SQLite') }
			or skip 'DBD::SQLite not available', 2;
		my $bytes;
		lives_ok { $bytes = $WRITE_SQLITE->(undef, [], \@COLS) }
			'no exception for empty record set with non-empty column list';
		is substr($bytes, 0, 15), 'SQLite format 3', 'valid SQLite header for schema-only file';
	}
};

subtest '_write_sqlite_db -- empty column list croaks before touching filesystem' => sub {
	SKIP: {
		eval { require DBI } or skip 'DBI not available', 2;
		my $err;
		eval { $WRITE_SQLITE->(undef, \@RECS, []) };
		$err = $@;
		like $err, qr/no columns/i, 'croak message mentions "no columns"';
		# Verify no tmpfile was made: the guard fires before the writer runs.
		my $called;
		require Database::Join::Catalog;
		mock 'Database::Join::Catalog::sqlite_bytes' => sub { $called = 1 };
		eval { $WRITE_SQLITE->(undef, \@RECS, []) };
		restore_all();
		ok !$called, 'the writer is not called when column list is empty (D~ guard fires first)';
	}
};

subtest '_write_sqlite_db -- tmpfile unlinked even when DBI work throws (O~ fix)' => sub {
	SKIP: {
		eval { require DBI; DBI->install_driver('SQLite') }
			or skip 'DBD::SQLite not available', 2;
		my $tmp = tempdir(CLEANUP => 1);
		local $ENV{TMPDIR} = $tmp;
		# Force $dbh->do() to throw by injecting a bad column name that SQLite rejects.
		# We use Test::Mockingbird to make do() die after the DBI connect succeeds.
		mock 'DBI::db::do' => sub { die "simulated do() failure\n" };
		my $err;
		eval { $WRITE_SQLITE->(undef, \@RECS, \@COLS) };
		$err = $@;
		restore_all();
		like $err, qr/simulated do\(\) failure/, 'exception from do() propagates via croak';
		is_deeply [ glob("$tmp/*") ], [], 'tmpfile unlinked even when DBI do() throws (O~ fix)';
	}
};

subtest '_write_sqlite_db -- double-quotes in column names are escaped in SQL' => sub {
	SKIP: {
		eval { require DBI; DBI->install_driver('SQLite') }
			or skip 'DBD::SQLite not available', 1;
		my @tricky_cols = ('col"one', 'col_two');
		my @tricky_recs = ({ 'col"one' => 'val1', 'col_two' => 'val2' });
		lives_ok { $WRITE_SQLITE->(undef, \@tricky_recs, \@tricky_cols) }
			'double-quote in column name escaped via s/"/""/g without SQL error';
	}
};

# ======================================================================
# Section 6: _serialize_csv -- DU chain for @lines
#
# @lines D:561 (header row) -> U:562-564 (push body rows) ->
#         U:565 (join in one O(total_bytes) allocation, not per-row concat)
# ======================================================================

subtest '_serialize_csv -- header row emitted first, in column order' => sub {
	my $csv = $SERIALIZE->(\@RECS, \@COLS);
	my ($header) = $csv =~ /\A([^\r\n]+\r\n)/;
	is $header, "name,amount,region\r\n", 'header matches column list order';
};

subtest '_serialize_csv -- data rows emitted in record array order' => sub {
	my $csv   = $SERIALIZE->(\@RECS, \@COLS);
	my @lines = split /\r\n/, $csv;
	is $lines[1], 'Alice,500,North', 'first data row is Alice';
	is $lines[2], 'Bob,100,South',   'second data row is Bob';
	is $lines[3], 'Carol,300,North', 'third data row is Carol';
};

subtest '_serialize_csv -- empty record set produces header-only output' => sub {
	my $csv   = $SERIALIZE->([], \@COLS);
	my @lines = split /\r\n/, $csv;
	is scalar(@lines), 1,              'exactly one line (header only)';
	is $lines[0], 'name,amount,region', 'header line matches columns';
};

subtest '_serialize_csv -- output is valid UTF-8' => sub {
	my $csv = $SERIALIZE->(\@RECS, \@COLS);
	my $decoded;
	lives_ok { $decoded = decode('UTF-8', $csv, Encode::FB_CROAK) }
		'output decodes as valid UTF-8 without error';
};

# ======================================================================
# Section 7: Database::Join DU chains (replaces former _left_join tests)
#
# Joins are now delegated to Database::Join via DataSource wrappers.
# Verify the key DU properties using CSV-backed DataSource objects:
#   all left rows preserved, right values merged, undef for no-match,
#   column collision prefix, first-match wins for duplicate right keys.
# ======================================================================

SKIP: {
	my $left_csv  = "$DIR/dflow_left.csv";
	my $right_csv = "$DIR/dflow_right.csv";
	Mojo::File->new($left_csv)->spew("emp,dept_id\nAlice,10\nBob,20\nCarol,99\n");
	Mojo::File->new($right_csv)->spew("dept_id,dept_name\n10,Engineering\n20,Marketing\n");

	require Database::Join;
	my ($left_ds, $right_ds);
	eval {
		$left_ds  = Database::BI::Model::DataSource->new(directory => $DIR, table => 'dflow_left');
		$right_ds = Database::BI::Model::DataSource->new(directory => $DIR, table => 'dflow_right');
	};
	skip 'DataSource construction failed for join DU tests', 5 if $@;

	subtest 'Database::Join -- all left rows preserved regardless of match (outer join)' => sub {
		my $join = Database::Join->new(databases => [$left_ds, $right_ds], join_column => 'dept_id');
		my $merged = $join->selectall_arrayref;
		is scalar(@$merged), 3, 'all 3 left rows present in merged output';
	};

	subtest 'Database::Join -- matching rows receive right column values' => sub {
		my $join   = Database::Join->new(databases => [$left_ds, $right_ds], join_column => 'dept_id');
		my $merged = $join->selectall_arrayref;
		is $merged->[0]{dept_name}, 'Engineering', 'Alice (dept 10) -> Engineering';
		is $merged->[1]{dept_name}, 'Marketing',   'Bob (dept 20) -> Marketing';
	};

	subtest 'Database::Join -- non-matching rows get undef for right columns' => sub {
		my $join   = Database::Join->new(databases => [$left_ds, $right_ds], join_column => 'dept_id');
		my $merged = $join->selectall_arrayref;
		ok !defined $merged->[2]{dept_name},
			'Carol (dept 99, no match) has undef for right columns';
	};

	subtest 'Database::Join -- column name collision prefixed with right table label' => sub {
		# Right table also has an "emp" column - collides with left "emp".
		Mojo::File->new("$DIR/dflow_right2.csv")->spew("dept_id,dept_name,emp\n10,Engineering,Mgr-E\n");
		my $right_ds2 = Database::BI::Model::DataSource->new(directory => $DIR, table => 'dflow_right2');
		my $join = Database::Join->new(
			databases      => [$left_ds, $right_ds2],
			join_column    => 'dept_id',
			collision_prefix => { 1 => 'dept' },
		);
		my $merged = $join->selectall_arrayref;
		ok  exists $merged->[0]{'dept.emp'}, 'colliding right column prefixed as label.col';
		is  $merged->[0]{'dept.emp'}, 'Mgr-E', 'prefixed column holds right-table value';
		is  $merged->[0]{'emp'}, 'Alice', 'original left emp column is preserved';
	};

	subtest 'Database::Join -- duplicate right keys: last match wins' => sub {
		Mojo::File->new("$DIR/dflow_dup.csv")->spew("dept_id,dept_name\n10,First\n10,Second\n");
		my $dup_ds = Database::BI::Model::DataSource->new(directory => $DIR, table => 'dflow_dup');
		my $join = Database::Join->new(databases => [$left_ds, $dup_ds], join_column => 'dept_id');
		my $merged = $join->selectall_arrayref;
		# Database::Join uses last-wins semantics for duplicate right keys (unlike the
		# former _left_join helper which used first-wins via //=).
		is $merged->[0]{dept_name}, 'Second', 'last right row for duplicate key wins';
	};
}

# ======================================================================
# Section 8: Global state integrity
#
# Perl's grep, map, and for loops localize $_ during iteration.
# eval { } always sets $@ on exit (to '' on success, to error on failure).
# Verify these invariants hold across the data-transformation functions.
# ======================================================================

subtest 'global state -- $_ not leaked by _apply_filter_spec (grep internals)' => sub {
	local $_ = 'sentinel_filter';
	$FILTER->(\@RECS, 'name:eq:alice');
	is $_, 'sentinel_filter', '$_ unchanged after _apply_filter_spec';
};

subtest 'global state -- $_ not leaked by _csv_row (map internals)' => sub {
	local $_ = 'sentinel_csv';
	$CSV_ROW->('a', 'b', 'c');
	is $_, 'sentinel_csv', '$_ unchanged after _csv_row';
};

subtest 'global state -- $@ cleared to empty string after successful fetch_all' => sub {
	# eval { } always sets $@ on exit: '' for success, error for failure.
	# This is a documented Perl side-effect; callers must not rely on $@
	# being preserved across a fetch_all call.
	Mojo::File->new("$DIR/gstate.csv")->spew("id,name\n1,Alice\n");
	my ($ds, $err);
	eval { $ds = Database::BI::Model::DataSource->new(directory => $DIR, table => 'gstate') };
	$err = $@;
	skip 'DataSource construction failed', 1 if $err;
	mock 'Database::Abstraction::selectall_hashref' => sub {
		return [{ id => '1', name => 'Alice' }];
	};
	$@ = 'prior error state';
	eval { $ds->fetch_all };	# capture croak if any
	restore_all();
	is $@, '', '$@ cleared to "" by successful fetch_all (eval side-effect)';
};

subtest 'global state -- $! not modified by _detect_file_info' => sub {
	require POSIX;
	local $! = POSIX::ENOENT();
	my $expected_errno_string = "$!";
	$DETECT_INFO->($DIR, 'nonexistent_state_test');
	is "$!", $expected_errno_string, '$! unchanged after _detect_file_info';
};

# ======================================================================
# Section 9: _apply_filter_spec -- exhaustive operator DU chains
#
# DU chain for the key optimization:
#   D:384  $lval = lc $val    (computed once before grep)
#   U:387  eq   branch        (used)
#   U:388  ne   branch        (used)
#   U:389  contains branch    (used)
#   U:390  starts branch      (used)
#   D~     lt/le/gt/ge/empty/notempty branches ($lval defined but not read)
#          This is an intentional D~ for code simplicity -- $lval is always
#          computed regardless of operator to avoid a conditional compute.
#          Documented here, not flagged as a code defect.
#
# $col/$op/$val DU chain: split(/:/, $spec, 3) D -> guard U -> filter-body U.
# ======================================================================

Readonly my @FILTER_RECS => (
	{ name => 'Alice', score => '90',  city => 'London'   },
	{ name => 'bob',   score => '75',  city => 'New York' },
	{ name => 'Carol', score => '100', city => 'London'   },
	{ name => '',      score => '50',  city => ''          },
);

subtest '_apply_filter_spec -- eq (case-insensitive, $lval precompute D)' => sub {
	# D: $lval = lc('alice'); U: lc($cell) eq $lval inside grep for each record
	my $r = $FILTER->(\@FILTER_RECS, 'name:eq:alice');
	is scalar(@$r), 1, 'eq matches one record case-insensitively';
	is $r->[0]{name}, 'Alice', 'matched record is Alice';
};

subtest '_apply_filter_spec -- ne (case-insensitive)' => sub {
	my $r = $FILTER->(\@FILTER_RECS, 'name:ne:alice');
	is scalar(@$r), 3, 'ne excludes the matching record';
	ok !(grep { $_->{name} eq 'Alice' } @$r), 'Alice not in ne result';
};

subtest '_apply_filter_spec -- contains (case-insensitive substring)' => sub {
	my $r = $FILTER->(\@FILTER_RECS, 'city:contains:lon');
	is scalar(@$r), 2, 'contains matches both London records';
};

subtest '_apply_filter_spec -- contains with empty val matches all (index always 0)' => sub {
	# Empty $val -> $lval = ''; index(lc($cell), '') is always 0, so all rows pass.
	my $r = $FILTER->(\@FILTER_RECS, 'name:contains:');
	is scalar(@$r), scalar(@FILTER_RECS), 'empty contains val passes all records';
};

subtest '_apply_filter_spec -- starts (prefix match)' => sub {
	my $r = $FILTER->(\@FILTER_RECS, 'name:starts:c');
	is scalar(@$r), 1, 'starts matches Carol only (case-insensitive)';
	is $r->[0]{name}, 'Carol', 'Carol matched';
};

subtest '_apply_filter_spec -- lt / le numeric comparison' => sub {
	# $lval is D~ (dead store) for numeric operators -- computed but never read.
	my $lt = $FILTER->(\@FILTER_RECS, 'score:lt:75');
	is scalar(@$lt), 1, 'lt 75: only score=50 passes (strict boundary)';
	is $lt->[0]{score}, '50', 'strict lt excludes boundary';

	my $le = $FILTER->(\@FILTER_RECS, 'score:le:75');
	is scalar(@$le), 2, 'le 75: score=75 and score=50 pass (inclusive boundary)';
};

subtest '_apply_filter_spec -- gt / ge numeric comparison' => sub {
	my $gt = $FILTER->(\@FILTER_RECS, 'score:gt:90');
	is scalar(@$gt), 1, 'gt 90: only score=100 passes';

	my $ge = $FILTER->(\@FILTER_RECS, 'score:ge:90');
	is scalar(@$ge), 2, 'ge 90: score=90 and score=100 pass';
};

subtest '_apply_filter_spec -- empty / notempty unary operators ($val ignored)' => sub {
	my $empty = $FILTER->(\@FILTER_RECS, 'name:empty:irrelevant_val');
	is scalar(@$empty), 1, 'empty matches the one record with blank name';
	is $empty->[0]{city}, '', 'the empty-name record has blank city too';

	my $notempty = $FILTER->(\@FILTER_RECS, 'city:notempty:');
	is scalar(@$notempty), 3, 'notempty excludes the blank-city record';
};

subtest '_apply_filter_spec -- unknown operator passes all records (open-closed principle)' => sub {
	# Unknown operators fall through to `1` so future operators do not break
	# callers.  All records pass unchanged.
	my $r = $FILTER->(\@FILTER_RECS, 'name:xyzzy:alice');
	is scalar(@$r), scalar(@FILTER_RECS), 'unknown op passes all records unfiltered';
};

subtest '_apply_filter_spec -- missing column returns empty string (undef coalesced to "")' => sub {
	# $cell = $_->{$col} // '' -- a column that does not exist in a record
	# yields '' (never undef), so string ops compare '' and numeric ops compare 0.
	my $r = $FILTER->(\@FILTER_RECS, 'nonexistent:eq:');
	is scalar(@$r), scalar(@FILTER_RECS),
		'missing column coerced to "" matches empty eq filter for all records';
};

subtest '_apply_filter_spec -- malformed spec (no colon) returns input unchanged' => sub {
	my $r = $FILTER->(\@FILTER_RECS, 'justonetoken');
	is $r, \@FILTER_RECS, 'malformed spec returns the same arrayref (no-op)';
};

subtest '_apply_filter_spec -- original arrayref not mutated' => sub {
	my @orig = ({ name => 'Alice' }, { name => 'Bob' });
	my $in = \@orig;
	my $out = $FILTER->($in, 'name:eq:alice');
	is scalar(@orig), 2, 'original @orig still has 2 elements';
	isnt $out, $in,       'returned a new arrayref (not the same reference)';
};

# ======================================================================
# Section 10: _apply_filters HTTP pipeline DU
#
# _apply_filters uses $self->every_param('f'), so must be tested via HTTP.
# DU chain: @specs D (from HTTP) -> @parsed D (loop) -> $json D (encode_json)
#           $json U (escaping </script>) -> return U
# ======================================================================

subtest '_apply_filters pipeline -- f= params produce correct filtered view' => sub {
	$t->get_ok('/view/sales?f=region:eq:North')
	  ->status_is(200)
	  ->content_like(qr/North/, 'North region records visible after eq filter');
};

subtest '_apply_filters -- </script> in JSON is escaped to <\/ (XSS guard)' => sub {
	# The template emits window.__biFilters on a single line:
	#   <script>window.__biFilters = [% filters_json %];</script>
	# If a filter value contained </script>, an unescaped JSON string would
	# close the <script> block.  _apply_filters applies s{</}{<\\/}g so
	# the HTML parser sees <\/script> (valid JSON, harmless to HTML).
	# Verify: send a filter whose value is </script> and check the emitted
	# JSON line has <\/ (escaped), not the raw </ sequence.
	use Mojo::Util qw(url_escape);
	$t->get_ok('/view/sales?f=region:eq:' . url_escape('</script>'))
	  ->status_is(200)
	  # The raw val="</script>" must not appear inside the script block's JSON
	  ->content_unlike(
		qr{"val":"</script>"},
		'bare </script> not present as val in __biFilters JSON',
	  )
	  # The escaped form <\/ must appear (single backslash in source = <\/ in JSON)
	  ->content_like(
		qr{window\.__biFilters[^\n]*<\\/},
		'</ escaped to <\/ on the __biFilters line',
	  );
};

# ======================================================================
# Section 11: _dedup_records DU chain
#
# $key D (join NUL-separated values) -> U (%seen hash key)
# %seen D (empty) -> U+D (in loop: key++ tracks first-seen order)
# @out D (empty) -> U (push when !$seen{$key}++) -> U (return)
# ======================================================================

subtest '_dedup_records -- all-unique records returns unchanged count' => sub {
	my @recs = (
		{ name => 'Alice', score => '90' },
		{ name => 'Bob',   score => '75' },
	);
	my $out = $DEDUP->(\@recs, [qw(name score)]);
	is scalar(@$out), 2, 'no dups: output count matches input count';
};

subtest '_dedup_records -- duplicate rows: only first occurrence kept' => sub {
	my @recs = (
		{ name => 'Alice', score => '90' },
		{ name => 'Alice', score => '90' },  # dup
		{ name => 'Bob',   score => '75' },
	);
	my $out = $DEDUP->(\@recs, [qw(name score)]);
	is scalar(@$out), 2, 'one duplicate removed';
	is $out->[0]{name}, 'Alice', 'first Alice preserved (order maintained)';
	is $out->[1]{name}, 'Bob',   'Bob preserved';
};

subtest '_dedup_records -- NUL separator prevents cross-column collisions' => sub {
	# Without NUL separator, "AB" + "C" would hash the same as "A" + "BC".
	# With NUL: "AB\x00C" != "A\x00BC"
	my @recs = (
		{ col1 => 'AB', col2 => 'C'  },
		{ col1 => 'A',  col2 => 'BC' },
	);
	my $out = $DEDUP->(\@recs, [qw(col1 col2)]);
	is scalar(@$out), 2, 'NUL separator prevents cross-column hash collision';
};

subtest '_dedup_records -- undef values treated as empty string for key' => sub {
	my @recs = (
		{ name => undef, score => '90' },
		{ name => '',    score => '90' },  # undef and '' produce same key
	);
	my $out = $DEDUP->(\@recs, [qw(name score)]);
	is scalar(@$out), 1, 'undef and empty string treated identically in dedup key';
};

subtest '_dedup_records -- empty input returns empty arrayref' => sub {
	my $out = $DEDUP->([], [qw(name score)]);
	is ref($out), 'ARRAY', 'empty input returns arrayref';
	is scalar(@$out), 0,   'empty output for empty input';
};

subtest '_dedup_records -- input arrayref not mutated' => sub {
	my @orig = ({ name => 'Alice' }, { name => 'Alice' });
	$DEDUP->(\@orig, ['name']);
	is scalar(@orig), 2, 'original arrayref not modified by dedup';
};

# ======================================================================
# Section 12: _combine_tables DU chain
#
# @all_cols D (empty) -> U+D in first loop (column union built in order)
# %seen D (empty) -> U+D (guards duplicate column names in union)
# @merged D (empty) -> U+D in second loop (new row hashrefs appended)
# %has_col D (per source) -> U (membership test for each column per row)
# ======================================================================

subtest '_combine_tables -- left columns appear first in union order' => sub {
	my @left_recs = ({ a => '1', b => '2' });
	my @right_recs = ({ b => '3', c => '4' });
	my ($merged, $cols) = $COMBINE->([
		[\@left_recs,  [qw(a b)]],
		[\@right_recs, [qw(b c)]],
	]);
	is $cols->[0], 'a', 'first source column a appears first';
	is $cols->[1], 'b', 'shared column b appears second (from first source position)';
	is $cols->[2], 'c', 'new column c from second source appended last';
};

subtest '_combine_tables -- all rows from both sources present in merged output' => sub {
	my @l = ({ x => '1' });
	my @r = ({ x => '2' }, { x => '3' });
	my ($merged, $cols) = $COMBINE->([[\@l, ['x']], [\@r, ['x']]]);
	is scalar(@$merged), 3, 'all 3 rows present (1 left + 2 right)';
};

subtest '_combine_tables -- missing columns filled with empty string (not undef)' => sub {
	# Right source has column c not present in left source.
	# Left rows must receive '' (not undef) for c.
	my @l = ({ a => 'left-val' });
	my @r = ({ c => 'right-val' });
	my ($merged, $cols) = $COMBINE->([[\@l, ['a']], [\@r, ['c']]]);
	is $merged->[0]{c}, '', 'left row gets empty string for missing right column';
	is $merged->[1]{a}, '', 'right row gets empty string for missing left column';
	ok defined($merged->[0]{c}), 'missing column value is "" (defined), not undef';
};

subtest '_combine_tables -- column overlap deduplicated (only one entry)' => sub {
	# Shared column b must appear exactly once in @all_cols.
	my @l = ({ b => '1' });
	my @r = ({ b => '2' });
	my ($merged, $cols) = $COMBINE->([[\@l, ['b']], [\@r, ['b']]]);
	is scalar(@$cols), 1, 'shared column b appears only once in merged column list';
};

subtest '_combine_tables -- single source: no allocation beyond column copy' => sub {
	my @recs = ({ x => 'a' }, { x => 'b' });
	my ($merged, $cols) = $COMBINE->([[\@recs, ['x']]]);
	is scalar(@$merged), 2,  'single source: all rows present';
	is $cols->[0], 'x',      'single source: column list is correct';
	is $merged->[0]{x}, 'a', 'first row value preserved';
};

subtest '_combine_tables -- original row hashrefs not mutated' => sub {
	my %orig = (a => 'original');
	my @recs = (\%orig);
	$COMBINE->([[\@recs, ['a']]]);
	is $orig{a}, 'original', 'original hashref keys unchanged after combine';
};

# ======================================================================
# Section 13: _get_columns DU chain
#
# $cols D (from source->columns) -> U (if-guard) -> U (return @$cols)
#   fallback branch:
#     %all D (from records[0] keys) -> U+D (delete id, U (sort remaining))
#     $c D (id_column) -> U ($c && $all{$c} check)
#     $id D (conditional) -> U (delete) -> U (return as first element)
# ======================================================================

subtest '_get_columns -- ordered source: columns() takes priority (D->U on first path)' => sub {
	# When source->columns returns an arrayref, the fallback is bypassed entirely.
	my $source = bless {
		_columns => [qw(z a m)],   # non-alphabetical: verifies no sorting applied
		_id_col => 'z',
	}, 'Database::BI::Model::DataSource';
	my @records = ({ z => '1', a => '2', m => '3' });
	my @cols = $GET_COLS->($source, \@records);
	is_deeply \@cols, [qw(z a m)], 'ordered columns() result returned as-is (no sort)';
};

subtest '_get_columns -- fallback: id_column placed first, rest sorted alphabetically' => sub {
	# When source->columns returns undef, derive from first record.
	# id_column is 'entry' (exists in record) -> first; others sorted.
	my $source = bless {
		_columns => undef,
		_id_col  => 'entry',
	}, 'Database::BI::Model::DataSource';
	my @records = ({ entry => '1', zebra => 'z', alpha => 'a' });
	my @cols = $GET_COLS->($source, \@records);
	is $cols[0], 'entry', 'id_column placed first in fallback path';
	is $cols[1], 'alpha', 'remaining columns sorted alphabetically (alpha before zebra)';
	is $cols[2], 'zebra', 'zebra last';
};

subtest '_get_columns -- fallback: id_column absent from record yields any first sorted col' => sub {
	# When id_column is not in the records, fallback uses (sort keys)[0] as first.
	my $source = bless {
		_columns => undef,
		_id_col  => 'entry',       # 'entry' not in the record
	}, 'Database::BI::Model::DataSource';
	my @records = ({ name => 'Alice', score => '90' });
	my @cols = $GET_COLS->($source, \@records);
	is $cols[0], 'name',  'alphabetical first key used when id_column absent from record';
	is $cols[1], 'score', 'score second';
};

subtest '_get_columns -- empty records: returns empty list (guard on records->[0])' => sub {
	my $source = bless { _columns => undef, _id_col => 'entry' },
		'Database::BI::Model::DataSource';
	my @cols = $GET_COLS->($source, []);
	is scalar(@cols), 0, 'empty records with undef columns returns empty list';
};

# ======================================================================
# Section 14: _build_export_url DU chain
#
# $u D ('/export?l=' . url_escape($left_spec))
# $u U+D (appended for each j= spec in @$join_specs)
# $u U+D (appended for each c= spec in @$combine_specs)
# $u U+D (appended for each f= spec in @$filter_specs)
# $u U+D ('&d=1' appended when $dedup truthy)
# $u U (return)
# All appended values are url_escaped, so special characters in specs become %XX.
# ======================================================================

subtest '_build_export_url -- basic URL without join/filter/combine/dedup' => sub {
	my $url = $BUILD_URL->(undef, 'table:sales', [], []);
	is $url, '/export?l=table%3Asales', 'colon in table spec is url-escaped';
};

subtest '_build_export_url -- join specs appended as &j= params' => sub {
	my $url = $BUILD_URL->(undef, 'table:sales',
		['table:products|id|prod_id'],
		[],
	);
	like $url, qr/&j=/, '&j= param present for join spec';
	like $url, qr/table%3Aproducts/, 'table:products is url-escaped in j param';
};

subtest '_build_export_url -- filter specs appended as &f= params' => sub {
	my $url = $BUILD_URL->(undef, 'table:sales', [], ['region:eq:North']);
	like $url, qr/&f=region%3Aeq%3ANorth/, 'colons in filter spec url-escaped';
};

subtest '_build_export_url -- combine specs appended as &c= params' => sub {
	my $url = $BUILD_URL->(undef, 'table:sales', [], [], ['table:dogs']);
	like $url, qr/&c=table%3Adogs/, 'combine spec present and url-escaped';
};

subtest '_build_export_url -- dedup flag appends &d=1' => sub {
	my $with    = $BUILD_URL->(undef, 'table:sales', [], [], undef, 1);
	my $without = $BUILD_URL->(undef, 'table:sales', [], [], undef, 0);
	like    $with,    qr/&d=1/, '&d=1 present when dedup truthy';
	unlike  $without, qr/&d=/,  '&d= absent when dedup false';
};

subtest '_build_export_url -- multiple filter specs produce multiple &f= params' => sub {
	my $url = $BUILD_URL->(undef, 'table:sales', [],
		['region:eq:North', 'amount:gt:100'],
	);
	my @f_params = ($url =~ /(&f=[^&]*)/g);
	is scalar(@f_params), 2, 'two &f= params for two filter specs';
};

# ======================================================================
# Section 15: _is_safe_url DU chain
#
# $url U (regex to extract $host) -> $host D -> multiple U (guard checks)
# $packed D (inet_aton result) -> U (unpack) -> $n D -> U (range checks)
# Non-standard IPv4 encodings (octal, hex, decimal integer, short forms) are
# read as the resolver reads them, so they are blocked like the dotted form.
# Names are checked when fetched, by Database::BI::SafeUA (t/safe-ua.t).
# ======================================================================

subtest '_is_safe_url -- localhost variants are blocked' => sub {
	ok !$IS_SAFE->('http://localhost/'),          'localhost blocked';
	ok !$IS_SAFE->('https://localhost:8080/api'), 'localhost with port blocked';
	ok !$IS_SAFE->('http://127.0.0.1/'),          '127.0.0.1 (loopback) blocked';
	ok !$IS_SAFE->('http://127.255.255.255/'),    '127.x/8 range blocked';
	ok !$IS_SAFE->('http://0.0.0.0/'),            '0.0.0.0 blocked';
	ok !$IS_SAFE->('http://[::1]/'),              'IPv6 ::1 blocked (bracket parse fail)';
};

subtest '_is_safe_url -- RFC 1918 private addresses are blocked (all three ranges)' => sub {
	# 10.0.0.0/8
	ok !$IS_SAFE->('http://10.0.0.1/'),     '10.0.0.1 (RFC 1918 /8) blocked';
	ok !$IS_SAFE->('http://10.255.255.255/'), '10.255.255.255 blocked';
	# 172.16.0.0/12
	ok !$IS_SAFE->('http://172.16.0.1/'),   '172.16.0.1 (RFC 1918 /12) blocked';
	ok !$IS_SAFE->('http://172.31.255.255/'), '172.31.255.255 blocked';
	ok  $IS_SAFE->('http://172.32.0.1/'),    '172.32.0.1 outside /12 is allowed';
	# 192.168.0.0/16
	ok !$IS_SAFE->('http://192.168.1.100/'), '192.168.1.100 (RFC 1918 /16) blocked';
};

subtest '_is_safe_url -- link-local and CGNAT ranges blocked' => sub {
	ok !$IS_SAFE->('http://169.254.169.254/'), '169.254.169.254 (AWS metadata) blocked';
	ok !$IS_SAFE->('http://100.64.0.1/'),      '100.64.0.1 (CGNAT) blocked';
	ok !$IS_SAFE->('http://100.127.255.255/'), '100.127.255.255 (CGNAT edge) blocked';
	ok  $IS_SAFE->('http://100.128.0.1/'),     '100.128.0.1 outside CGNAT is allowed';
};

subtest '_is_safe_url -- public IP addresses are allowed' => sub {
	ok $IS_SAFE->('https://93.184.216.34/'),    '93.184.216.34 (example.com) allowed';
	ok $IS_SAFE->('https://8.8.8.8/'),          '8.8.8.8 (Google DNS) allowed';
	ok $IS_SAFE->('https://www.example.com/'),  'hostname allowed (firewall guards)';
};

subtest '_is_safe_url -- non-HTTP schemes fail host-extraction and return 0' => sub {
	ok !$IS_SAFE->('ftp://example.com/'),    'ftp scheme not http: blocked';
	ok !$IS_SAFE->('file:///etc/passwd'),    'file: scheme blocked';
};

subtest '_is_safe_url -- non-standard IPv4 encodings are blocked' => sub {
	# These once passed: only the dotted form was range-checked.
	ok !$IS_SAFE->('http://0177.0.0.1/'),     'octal 127.0.0.1 blocked';
	ok !$IS_SAFE->('http://2130706433/'),     'decimal-int 127.0.0.1 blocked';
};

# ======================================================================
# Section 16: _safe_back_url DU chain (XSS fix regression)
#
# $url D (param) -> U (defined/length guard) -> U (scheme regex) -> return
# D~ anomaly: when $url is '' or undef, all the scheme-check logic is
# short-circuited.  When $url is a non-empty non-matching string, the
# regex fires and returns undef.  No anomaly -- every branch has at most
# one D and one U for $url.
# ======================================================================

subtest '_safe_back_url -- javascript: scheme blocked (XSS regression)' => sub {
	is $SAFE_BACK->('javascript:alert(1)'), undef, 'javascript: URI scheme blocked';
	is $SAFE_BACK->('JAVASCRIPT:void(0)'),  undef, 'JAVASCRIPT: (caps) blocked';
	is $SAFE_BACK->('data:text/html,x'),    undef, 'data: scheme blocked';
	is $SAFE_BACK->('vbscript:MsgBox(1)'),  undef, 'vbscript: blocked';
	is $SAFE_BACK->('//evil.com'),          undef, 'protocol-relative // URL blocked';
};

subtest '_safe_back_url -- safe URLs pass through unchanged' => sub {
	is $SAFE_BACK->('/view/sales'),         '/view/sales',          'root-relative path allowed';
	is $SAFE_BACK->('https://example.com'), 'https://example.com',  'https: URL allowed';
	is $SAFE_BACK->('http://example.com'),  'http://example.com',   'http: URL allowed';
};

subtest '_safe_back_url -- undef and empty string return undef' => sub {
	is $SAFE_BACK->(undef), undef, 'undef input returns undef';
	is $SAFE_BACK->(''),    undef, 'empty string returns undef';
};

# ======================================================================
# Section 17: selectall_arrayref cache DU chain
#
# $cache D (from self->{_cache}) -> U (if guard)
# $key D (from _cache_key) -> U (cache->get)
# $hit D (cache->get result) -> U (return when defined)
# $data D (backend call) -> U (defined guard) -> U (cache->set) -> U (return)
#
# Key invariant: non-empty @args bypasses the cache entirely (narrowed queries
# must not pollute the full-table cache entry).
# ======================================================================

subtest 'selectall_arrayref -- cache hit returns stored data (backend not called)' => sub {
	require CHI;
	Mojo::File->new("$DIR/ctest.csv")->spew("id,name\n1,Alice\n2,Bob\n");
	my $cache = CHI->new(driver => 'Memory', global => 0);
	my $ds = Database::BI::Model::DataSource->new(
		directory => $DIR,
		table     => 'ctest',
		cache     => $cache,
	);

	my $call_count = 0;
	mock 'Database::Abstraction::selectall_hashref' => sub {
		$call_count++;
		return [{ id => '1', name => 'Alice' }];
	};
	# First call: cache miss -> backend called
	my $r1 = $ds->selectall_arrayref;
	my $first_count = $call_count;

	# Second call: cache hit -> backend NOT called
	my $r2 = $ds->selectall_arrayref;
	restore_all();

	is $call_count, $first_count, 'second selectall_arrayref uses cache (backend not called again)';
	is_deeply $r1, $r2, 'cache hit returns identical data';
};

subtest 'selectall_arrayref -- @args bypass cache (narrowed queries not cached)' => sub {
	require CHI;
	Mojo::File->new("$DIR/ctest2.csv")->spew("id,name\n1,Alice\n");
	my $cache = CHI->new(driver => 'Memory', global => 0);
	my $ds = Database::BI::Model::DataSource->new(
		directory => $DIR,
		table     => 'ctest2',
		cache     => $cache,
	);
	my $call_count = 0;
	mock 'Database::Abstraction::selectall_hashref' => sub { $call_count++ };
	mock 'Database::Abstraction::selectall_arrayref' => sub {
		$call_count++;
		return [{ id => '1', name => 'Alice' }];
	};
	$ds->selectall_arrayref('some filter');
	$ds->selectall_arrayref('some filter');
	restore_all();
	is $call_count, 2, 'narrowed queries (@args non-empty) bypass cache; backend called twice';
};

subtest 'selectall_arrayref -- _file_is_empty fast path returns [] without backend' => sub {
	Mojo::File->new("$DIR/emptysrc.csv")->spew('');
	my $ds = Database::BI::Model::DataSource->new(directory => $DIR, table => 'emptysrc');
	my $called = 0;
	mock 'Database::Abstraction::selectall_arrayref' => sub { $called++ };
	my $result = $ds->selectall_arrayref;
	restore_all();
	is $called,       0,       'backend not called for empty file';
	is ref($result),  'ARRAY', '_file_is_empty returns arrayref';
	is scalar(@$result), 0,    '_file_is_empty returns empty arrayref';
};

# ======================================================================
# Section 18: _cache_key DU chain
#
# URL path: $idx D (html_table_index // 0) -> U (concatenated into key string)
#           key D ('bi:url:' . $url . ':' . $idx) -> U (return)
# File path: $mtime D (stat()[9]) -> U (defined guard) -> U (concatenated into key)
#            key D ('bi:file:' . $path . ':' . $mtime) -> U (return)
# No-match path: returns undef (D~ avoided: no key variable declared)
# ======================================================================

subtest '_cache_key -- URL-backed: key includes URL and table index' => sub {
	my $fake = bless {
		_url              => 'http://example.com/data.html',
		_html_table_index => 2,
	}, 'Database::BI::Model::DataSource';
	my $key = $CACHE_KEY->($fake);
	like $key, qr{bi:url:http://example\.com/data\.html:2},
		'URL key includes full URL and table index';
};

subtest '_cache_key -- default table index 0 included in key' => sub {
	my $fake = bless {
		_url              => 'http://example.com/',
		_html_table_index => undef,    # undef -> // 0
	}, 'Database::BI::Model::DataSource';
	my $key = $CACHE_KEY->($fake);
	like $key, qr{:0\z}, 'default table index 0 appended when html_table_index is undef';
};

subtest '_cache_key -- file-backed: mtime embedded in key (natural invalidation)' => sub {
	Mojo::File->new("$DIR/mtime_test.csv")->spew("id,v\n1,x\n");
	my $path  = File::Spec->rel2abs("$DIR/mtime_test.csv");
	my $mtime = (stat($path))[9];
	my $fake  = bless { _file_path => $path }, 'Database::BI::Model::DataSource';
	my $key   = $CACHE_KEY->($fake);
	like $key, qr{bi:file:},    'file key starts with bi:file:';
	like $key, qr{\Q$path\E},   'full path embedded in key';
	like $key, qr{:$mtime\z},   'mtime appended at end of file key';
};

subtest '_cache_key -- non-existent file path returns undef (stat fails)' => sub {
	my $fake = bless {
		_file_path => '/nonexistent/path/to/file.csv',
	}, 'Database::BI::Model::DataSource';
	my $key = $CACHE_KEY->($fake);
	is $key, undef, 'returns undef when file does not exist on disk';
};

subtest '_cache_key -- no URL and no file path returns undef' => sub {
	my $fake = bless {}, 'Database::BI::Model::DataSource';
	my $key = $CACHE_KEY->($fake);
	is $key, undef, 'returns undef when neither _url nor _file_path are set';
};

# ======================================================================
# Section 19: _list_dir resource lifecycle (FD)
#
# O~ concern: opendir opens $dh; closedir $dh must be reached on every path.
# The function uses "if (opendir my $dh, ...)" so $dh is lexically scoped.
# Perl's lexical filehandles auto-close when they go out of scope, but
# closedir is called explicitly before the scope ends -- no O~ anomaly.
#
# DU chain:
# @dirs D (empty) -> U+D (push inside loop) -> U (sort for return)
# @files D (empty) -> U+D (push inside loop, only when $want_files) -> U (sort)
# $dh D (opendir) -> U (readdir loop) -> K (closedir)
# ======================================================================

subtest '_list_dir FD lifecycle -- no FD leak after listing a directory' => sub {
	SKIP: {
		skip '/proc/self/fd not available (non-Linux)', 1
			unless -d '/proc/self/fd';
		my $dir_path = tempdir(CLEANUP => 1);
		Mojo::File->new("$dir_path/alpha.csv")->spurt("id,v\n1,x\n");
		Mojo::File->new("$dir_path/beta.csv")->spurt("id,v\n2,y\n");

		# One request first, so the response held by the test client is the same
		# size as the ones measured: a page large enough for Mojolicious to
		# spool its body to a temp file costs one descriptor, and that
		# descriptor is released when the next response replaces it.  Measured
		# cold, that release lands inside the window and looks like a leak
		# going the other way.
		$t->get_ok('/browse?path=' . url_escape($dir_path));

		my @before = glob('/proc/self/fd/*');
		# Exercise the controller's /browse route which calls _list_dir.
		$t->get_ok('/browse?path=' . url_escape($dir_path)) for 1..10;
		my @after = glob('/proc/self/fd/*');
		cmp_ok scalar(@after), '<=', scalar(@before),
			'no FD accumulation after 10 /browse calls (_list_dir closedir called)';
	}
};

subtest '_list_dir -- hidden entries (dotfile) are excluded' => sub {
	my $dir_path = tempdir(CLEANUP => 1);
	Mojo::File->new("$dir_path/visible.csv")->spurt("id,v\n1,x\n");
	Mojo::File->new("$dir_path/.hidden.csv")->spurt("id,v\n2,y\n");

	use Mojo::Util qw(url_escape);
	$t->get_ok('/browse?path=' . url_escape($dir_path))
	  ->status_is(200)
	  ->content_like(qr/visible/, 'visible.csv listed in browse')
	  ->content_unlike(qr/\.hidden/, '.hidden.csv excluded from listing');
};

subtest '_list_dir -- $want_files=false: /api/dirs returns no file entries' => sub {
	# /api/dirs passes want_files=false so _list_dir does not accumulate @files.
	# The JSON response has no "files" key and the CSV filename is absent.
	my $dir_path = tempdir(CLEANUP => 1);
	Mojo::File->new("$dir_path/dataonly.csv")->spurt("id,v\n1,x\n");

	use Mojo::Util qw(url_escape);
	$t->get_ok('/api/dirs?path=' . url_escape($dir_path))
	  ->status_is(200)
	  ->json_hasnt('/files', '/api/dirs response has no "files" key (want_files=false)')
	  ->content_unlike(qr/dataonly/, 'CSV file absent from /api/dirs response');
};

subtest '_list_dir -- @dirs and @files sorted case-insensitively' => sub {
	my $dir_path = tempdir(CLEANUP => 1);
	Mojo::File->new("$dir_path/Zebra.csv")->spurt("id,v\n1,x\n");
	Mojo::File->new("$dir_path/alpha.csv")->spurt("id,v\n2,y\n");
	Mojo::File->new("$dir_path/MANGO.csv")->spurt("id,v\n3,z\n");

	use Mojo::Util qw(url_escape);
	my $res = $t->get_ok('/browse?path=' . url_escape($dir_path))
	  ->status_is(200);

	# Files should appear in case-insensitive order: alpha, MANGO, Zebra
	my $content = $t->tx->res->body;
	my $alpha = index($content, 'alpha');
	my $mango = index($content, 'MANGO');
	my $zebra = index($content, 'Zebra');
	ok $alpha >= 0 && $mango >= 0 && $zebra >= 0, 'all files present in browse listing';
	ok $alpha < $mango && $mango < $zebra,
		'files sorted case-insensitively (alpha < MANGO < Zebra)';
};

# ======================================================================
# Section 20: _values_are_data_like and _synthesize_col_names DU chains
#
# _values_are_data_like: iterates @$vals, returns 1 on first data-like match,
#   0 if none match.  No intermediate variables -- $v is the loop var.
# _synthesize_col_names: %type_count D (empty) -> U+D in loop (counted per type)
#   @names D (empty) -> U+D (push per value) -> U (return)
#   $type D (in loop) -> U (type_count key) -> U (ternary suffix logic)
# ======================================================================

subtest '_values_are_data_like -- ISO date triggers true (short-circuit return)' => sub {
	ok $VALUES_LIKE->(['2026-09-16', 'some text']),
		'YYYY-MM-DD date recognised as data-like';
};

subtest '_values_are_data_like -- slash date triggers true' => sub {
	ok $VALUES_LIKE->(['9/16/2026', 'ACME CO']),
		'M/D/YYYY date recognised as data-like';
};

subtest '_values_are_data_like -- signed numeric triggers true' => sub {
	ok $VALUES_LIKE->(['-75.13', 'ACME CO']),
		'signed numeric recognised as data-like';
};

subtest '_values_are_data_like -- accounting negative triggers true' => sub {
	ok $VALUES_LIKE->(['(75.13)', 'ACME CO']),
		'accounting-notation negative recognised as data-like';
};

subtest '_values_are_data_like -- plain hyphenated identifiers return false' => sub {
	ok !$VALUES_LIKE->(['First-Name', 'Last-Name', 'Email-Address']),
		'hyphenated identifiers NOT data-like (CSV header, not data row)';
};

subtest '_values_are_data_like -- all plain text returns false' => sub {
	ok !$VALUES_LIKE->(['hello', 'world']), 'plain text not data-like';
};

subtest '_synthesize_col_names -- dates -> Date, amounts -> Amount, text -> Description' => sub {
	my @names = $SYNTH_COLS->(['2026-09-16', '-75.13', 'ACME CO']);
	is $names[0], 'Date',        'ISO date value -> Date';
	is $names[1], 'Amount',      'numeric value -> Amount';
	is $names[2], 'Description', 'text value -> Description';
};

subtest '_synthesize_col_names -- duplicate types get numeric suffix' => sub {
	my @names = $SYNTH_COLS->(['2026-01-01', '2026-02-01', '-10', '-20', 'foo', 'bar']);
	is $names[0], 'Date',         'first date -> Date';
	is $names[1], 'Date2',        'second date -> Date2';
	is $names[2], 'Amount',       'first amount -> Amount';
	is $names[3], 'Amount2',      'second amount -> Amount2';
	is $names[4], 'Description',  'first text -> Description';
	is $names[5], 'Description2', 'second text -> Description2';
};

subtest '_synthesize_col_names -- type_count per-type (DD check: no stale counts)' => sub {
	# %type_count starts fresh per call -- not persisted between calls.
	my @first  = $SYNTH_COLS->(['2026-01-01']);
	my @second = $SYNTH_COLS->(['2026-01-01']);
	is $first[0],  'Date', 'first call: Date (not Date2)';
	is $second[0], 'Date', 'second call: still Date (type_count starts fresh)';
};

# ======================================================================
# Section 21: XLSX all-unsafe-column-headers regression
#
# Bug (fixed): When an XLSX file has column headers that are all unsafe SQL
# identifiers (e.g. "First Name", "Account Number"), _detect_file_info returns
# no safe id.  D::A does not need one for a workbook read with no_entry, so
# _detect_file_info gives its default and error_no_safe_id must not fire.
# ======================================================================

subtest 'XLSX all-unsafe column headers -- opens without error_no_safe_id croak' => sub {
	SKIP: {
		eval { require Spreadsheet::ParseXLSX } or skip 'Spreadsheet::ParseXLSX not available', 2;
		eval { require Excel::Writer::XLSX }     or skip 'Excel::Writer::XLSX not available (needed to write test XLSX)', 2;

		my $path = "$DIR/unsafe_cols.xlsx";
		my $wb   = Excel::Writer::XLSX->new($path);
		my $ws   = $wb->add_worksheet;
		# Write all-unsafe column headers (spaces in names).
		$ws->write(0, 0, 'First Name');
		$ws->write(0, 1, 'Account Number');
		$ws->write(1, 0, 'Alice');
		$ws->write(1, 1, '12345');
		$wb->close;

		my $ds;
		lives_ok {
			$ds = Database::BI::Model::DataSource->new(
				directory => $DIR,
				table     => 'unsafe_cols',
			);
		} 'XLSX with all-unsafe headers opens without error_no_safe_id croak';

		my $records = eval { $ds->fetch_all };
		is scalar(@$records), 1, 'one data row read from XLSX with unsafe column names';
	}
};

# ======================================================================
# Section 22: Geocode _resolve -- cache copy-on-entry immutability
#
# DU chain:
#   $opts->{'cache'}  D:caller -> U:_resolve (copied to %cache on entry)
#   %cache            D:copy -> U:exists check -> D:new entries added
#   $result->{'cache'} D:\%cache -> returned to caller
#
# The caller's hashref must NEVER be modified.  A mid-flight exception
# must not leave a half-written cache in the caller's hashref.
# ======================================================================

subtest 'Geocode _resolve -- caller hashref unchanged after resolve_values' => sub {
	my ($geo, $gc) = _fresh_geo();
	my %caller_cache = (Ramsgate => [$RAM_LAT, $RAM_LON]);
	my $caller_ref   = \%caller_cache;

	$geo->resolve_values(['Ramsgate', 'Margate'], cache => $caller_ref);

	is_deeply $caller_ref, { Ramsgate => [$RAM_LAT, $RAM_LON] },
		'caller cache: Margate not added to caller hashref';
	ok !exists($caller_ref->{'Margate'}), 'Margate key absent from caller hashref';
};

subtest 'Geocode _resolve -- returned cache is a separate reference' => sub {
	my ($geo) = _fresh_geo();
	my %input_cache;
	my $result = $geo->resolve_values(['Ramsgate'], cache => \%input_cache);
	isnt $result->{'cache'}, \%input_cache,
		'returned cache hashref is not the same ref as caller cache';
};

subtest 'Geocode _resolve -- new resolved entries appear in returned cache' => sub {
	my ($geo) = _fresh_geo();
	my $result = $geo->resolve_values(['Ramsgate', 'Margate'], cache => {});
	is_deeply $result->{'cache'}{'Ramsgate'}, [$RAM_LAT, $RAM_LON],
		'Ramsgate in returned cache with correct coordinates';
	ok exists($result->{'cache'}{'Margate'}), 'Margate also in returned cache';
};

subtest 'Geocode _resolve -- pre-existing [lat,lon] entry survives in returned cache' => sub {
	my ($geo) = _fresh_geo();
	my $result = $geo->resolve_values(
		['Ramsgate'],
		cache => { Ramsgate => [$RAM_LAT, $RAM_LON] },
	);
	is_deeply $result->{'cache'}{'Ramsgate'}, [$RAM_LAT, $RAM_LON],
		'seeded [lat,lon] entry preserved in returned cache unchanged';
};

subtest 'Geocode _resolve -- 0 sentinel preserved and not re-attempted' => sub {
	my ($geo, $gc) = _fresh_geo();
	# Seed Ramsgate as a prior miss (0); it must not be sent to the geocoder.
	my $result = $geo->resolve_values(['Ramsgate'], cache => { Ramsgate => 0 });
	is $result->{'cache'}{'Ramsgate'}, 0, '0 sentinel not overwritten';
	is $gc->{calls}, 0,                   'geocoder not called (prior miss remembered)';
	is $result->{'counts'}{'unresolved'}, 1, 'prior miss counted as unresolved';
	is $result->{'counts'}{'attempted'},  0, 'nothing attempted (all were cached)';
};

# ======================================================================
# Section 23: Geocode _resolve -- %seen deduplication DU chain
#
# DU chain:
#   %seen      D:empty -> D+U:$seen{$key}++ (post-increment)
#   $distinct  D:0 -> U:++ on first occurrence only
#
# Post-increment semantics: $seen{$key}++ evaluates to 0 (falsy) for the
# FIRST occurrence of each key (the "next if" does not fire), then to >=1
# (truthy) for all subsequent occurrences (the "next if" fires).
# undef and '' map to the same key '': only the first of them is counted
# as distinct and pushed to @skipped; the rest are deduplicated silently.
# ======================================================================

subtest 'Geocode %seen -- duplicate values counted once in distinct' => sub {
	my ($geo) = _fresh_geo();
	my $result = $geo->resolve_values(['Ramsgate', 'Ramsgate', 'Ramsgate']);
	is $result->{'counts'}{'distinct'}, 1, 'three copies: distinct == 1';
	is $result->{'counts'}{'attempted'}, 1, 'only one lookup attempted';
};

subtest 'Geocode %seen -- undef and empty-string share the same seen key' => sub {
	my ($geo) = _fresh_geo();
	# undef, '', and a second undef all map to key ''.
	# First occurrence: distinct++, push @skipped.  Others: "next if" fires.
	my $result = $geo->resolve_values([undef, '', undef, '']);
	is $result->{'counts'}{'distinct'}, 1,
		'undef + empty-string: both map to key "", distinct == 1';
	is $result->{'counts'}{'skipped'}, 1,
		'only the first occurrence pushed to @skipped (not 4)';
	is scalar(@{ $result->{'skipped'} }), 1, 'skipped arrayref has exactly 1 entry';
};

subtest 'Geocode %seen -- count invariant holds after deduplication' => sub {
	my ($geo) = _fresh_geo();
	# Input: [Ramsgate, Margate, Ramsgate, undef, undef]
	# Distinct: Ramsgate=1, Margate=1, ''=1 -> distinct==3
	my $result = $geo->resolve_values(
		['Ramsgate', 'Margate', 'Ramsgate', undef, undef],
	);
	my $c = $result->{'counts'};
	my $sum = $c->{'skipped'} + $c->{'cached'} + $c->{'attempted'} + $c->{'not_attempted'};
	is $sum, $c->{'distinct'},
		'invariant: skipped+cached+attempted+not_attempted == distinct (post-dedup)';
};

# ======================================================================
# Section 24: Geocode _resolve -- $wanted vs $max cap DU chain
#
# DU chain:
#   @pending  D:push -> U:scalar @pending -> $wanted (before truncation)
#   $wanted   D:$wanted -> U:compare with $max, U:message arg
#   @attempt  D:copy of @pending -> D:truncated to $max elements
#   @not_attempted D:[] -> D:push overflow
#   $capped   D:0 -> D:1 (when $wanted > $max)
#
# $wanted captures the PRE-TRUNCATION count; the cap message reports
# "Geocoded M of the N places" where N==$wanted, M==scalar @attempt.
# Overflow values must NOT appear in the returned cache (they are held
# back so the next request can retry them).
# ======================================================================

subtest 'Geocode cap -- $wanted reflects total pending before truncation' => sub {
	my $gc  = DF::MissGeocoder->new;
	my $geo = Database::BI::Model::Geocode->new(geocoder => $gc, openaddr => 'test');
	# 5 new values, max=2: $wanted==5, @attempt has 2, @not_attempted has 3.
	my $result = $geo->resolve_values([qw(A B C D E)], max => 2, cache => {});
	my $c = $result->{'counts'};
	is $c->{'attempted'},     2, 'attempted == 2 (cap applied)';
	is $c->{'not_attempted'}, 3, 'not_attempted == 3 (overflow)';
	is $result->{'capped'},   1, 'capped flag set';
	my @cap = grep { $_->{'key'} eq 'warn_map_geocode_capped' } @{ $result->{'messages'} };
	is scalar(@cap), 1, 'exactly one cap message emitted';
	like $cap[0]{'text'}, qr/2 of the 5/, 'cap message says "2 of the 5"';
};

subtest 'Geocode cap -- overflow values absent from returned cache' => sub {
	my $gc  = DF::MissGeocoder->new;
	my $geo = Database::BI::Model::Geocode->new(geocoder => $gc, openaddr => 'test');
	my $result = $geo->resolve_values([qw(A B C D E)], max => 2, cache => {});
	# C, D, E were held back -- must NOT appear in the returned cache at all.
	ok !exists($result->{'cache'}{'C'}), 'C (overflow) not in returned cache';
	ok !exists($result->{'cache'}{'D'}), 'D (overflow) not in returned cache';
	ok !exists($result->{'cache'}{'E'}), 'E (overflow) not in returned cache';
};

subtest 'Geocode cap -- $capped is 0 when attempt count <= max' => sub {
	my ($geo) = _fresh_geo();
	my $result = $geo->resolve_values(['Ramsgate', 'Margate'], max => 500, cache => {});
	is $result->{'capped'}, 0, 'capped == 0 when attempt count <= max';
	my @cap = grep { $_->{'key'} eq 'warn_map_geocode_capped' } @{ $result->{'messages'} };
	is scalar(@cap), 0, 'no cap message when not capped';
};

# ======================================================================
# Section 25: Geocode _resolve -- count invariants
#
# DU chains for all count variables traced end-to-end.
#
# Invariant 1: skipped + cached + attempted + not_attempted  ==  distinct
# Invariant 2: resolved + unresolved  ==  cached + attempted
#
# These must hold for every input shape: empty, all-cached, all-miss, mixed.
# ======================================================================

subtest 'Geocode count invariants -- empty input' => sub {
	my ($geo) = _fresh_geo();
	my $result = $geo->resolve_values([]);
	my $c = $result->{'counts'};
	is $c->{'distinct'}, 0, 'distinct == 0 for empty input';
	my $sum = $c->{'skipped'} + $c->{'cached'} + $c->{'attempted'} + $c->{'not_attempted'};
	is $sum, 0, 'sum == 0 for empty input';
	is $c->{'resolved'} + $c->{'unresolved'}, $c->{'cached'} + $c->{'attempted'},
		'invariant 2 holds for empty input';
};

subtest 'Geocode count invariants -- mixed input (cached, skipped, new-miss)' => sub {
	my ($geo) = _fresh_geo();
	# Ramsgate: cached resolved.  London: cached miss (0).  Oxford: new miss.
	# undef: skipped.
	my $result = $geo->resolve_values(
		['Ramsgate', undef, 'London', 'Oxford'],
		cache => { Ramsgate => [$RAM_LAT, $RAM_LON], London => 0 },
	);
	my $c = $result->{'counts'};
	my $sum = $c->{'skipped'} + $c->{'cached'} + $c->{'attempted'} + $c->{'not_attempted'};
	is $sum, $c->{'distinct'},
		'invariant 1: skipped+cached+attempted+not_attempted == distinct';
	is $c->{'resolved'} + $c->{'unresolved'}, $c->{'cached'} + $c->{'attempted'},
		'invariant 2: resolved+unresolved == cached+attempted';
};

# ======================================================================
# Section 26: Geocode resolve_column -- $found guard DU chain
#
# DU chain:
#   $found  D:0 -> D:1 (when column key exists in any hashref row)
#   Guard   croak if @{$rows} && !$found
#
# Edge cases:
#   1. Empty @rows: guard body never reached (no croak for absent column).
#   2. Column present with undef value: exists returns true -> $found=1.
#   3. Column absent from ALL rows: $found stays 0 -> croak.
#   4. Column present in SOME rows: $found=1 at first occurrence -> no croak.
# ======================================================================

subtest 'Geocode resolve_column -- empty rows: no croak regardless of column' => sub {
	my ($geo) = _fresh_geo();
	my $result;
	lives_ok { $result = $geo->resolve_column([], 'nonexistent_col') }
		'empty @rows: no croak even for absent column';
	is $result->{'counts'}{'rows'}, 0, 'rows == 0';
};

subtest 'Geocode resolve_column -- column present with undef value: no croak' => sub {
	my ($geo) = _fresh_geo();
	lives_ok {
		$geo->resolve_column(
			[{ city => undef }, { city => 'Ramsgate' }], 'city',
		);
	} 'column present (even with undef value): $found==1, no croak';
};

subtest 'Geocode resolve_column -- column absent from all rows: croak' => sub {
	my ($geo) = _fresh_geo();
	throws_ok {
		$geo->resolve_column([{ name => 'Alice' }, { name => 'Bob' }], 'city');
	} qr/city.*is not in this dataset/i,
		'croak error_map_loc_column when column absent from all rows';
};

subtest 'Geocode resolve_column -- column in SOME rows: $found=1, no croak' => sub {
	my ($geo) = _fresh_geo();
	lives_ok {
		$geo->resolve_column(
			[{ city => 'Ramsgate' }, { name => 'no city key here' }], 'city',
		);
	} 'column present in at least one row: $found=1, no croak';
};

# ======================================================================
# Section 27: Geocode resolve_column -- $plotted counts rows, not values
#
# DU chain:
#   %row_count  D:{} -> D:++ per @cells index (counts ALL occurrences)
#   %first_row  D:{} -> D:set only on first occurrence
#   $plotted    D:0 -> D:+= $row_count{$key} per plotted key
#
# $plotted is the SUM of per-value row counts, not the number of distinct
# resolved values.  Three rows for "Ramsgate" contribute 3 to $plotted.
# markers[] are ordered by first_row (ascending), not alphabetically.
# ======================================================================

subtest 'Geocode resolve_column -- $plotted counts rows not distinct values' => sub {
	my ($geo) = _fresh_geo();
	my $rows = [
		{ city => 'Ramsgate' },
		{ city => 'Ramsgate' },
		{ city => 'Margate'  },
		{ city => 'Ramsgate' },
	];
	my $result = $geo->resolve_column($rows, 'city');
	# 2 distinct resolved cities, but 4 total rows -> plotted == 4.
	is $result->{'counts'}{'plotted'}, 4,
		'plotted == 4 (row count, not distinct resolved count)';
	is $result->{'counts'}{'rows'}, 4, 'rows == 4';
};

subtest 'Geocode resolve_column -- markers ordered by first_row not alphabetically' => sub {
	my ($geo) = _fresh_geo();
	# Margate appears first; Ramsgate second (alphabetically Ramsgate < Margate reversed).
	my $rows = [{ city => 'Margate' }, { city => 'Ramsgate' }];
	my $result = $geo->resolve_column($rows, 'city');
	my @m = @{ $result->{'markers'} };
	is $m[0]{'value'}, 'Margate',  'first marker is Margate (first_row==0)';
	is $m[1]{'value'}, 'Ramsgate', 'second marker is Ramsgate (first_row==1)';
};

subtest 'Geocode resolve_column -- marker rows field is per-value row count' => sub {
	my ($geo) = _fresh_geo();
	my $rows = [
		{ city => 'Ramsgate' },
		{ city => 'Ramsgate' },
		{ city => 'Margate'  },
	];
	my $result = $geo->resolve_column($rows, 'city');
	my %by_val = map { $_->{'value'} => $_ } @{ $result->{'markers'} };
	is $by_val{'Ramsgate'}{'rows'}, 2, 'Ramsgate marker rows == 2';
	is $by_val{'Margate'}{'rows'},  1, 'Margate marker rows == 1';
};

# ======================================================================
# Section 28: Geocode _resolve -- $lookups default-then-override DU chain
#
# DU chain:
#   $lookups  D:0 (outer scope) -> D:689 (batch->{'lookups'} OR scalar @attempt)
#
# The initializer D:677 ($lookups = 0 inside the if (@attempt) block) is
# reached only when @attempt is non-empty.  When @attempt is empty the
# outer D:0 stays.
#
# Two override paths:
#   Path A: batch is a hashref with a 'lookups' key -> use that value
#   Path B: batch has no 'lookups' key -> use scalar @attempt
# ======================================================================

subtest 'Geocode $lookups -- batch with lookups key: uses reported count' => sub {
	# DF::CountGeocoder returns { lookups => 7 } regardless of input size.
	my $gc  = DF::CountGeocoder->new(7);
	my $geo = Database::BI::Model::Geocode->new(geocoder => $gc, openaddr => 'test');
	my $result = $geo->resolve_values([qw(A B C)], cache => {});
	is $result->{'counts'}{'lookups'}, 7,
		'lookups == 7 (geocoder-reported, not scalar @attempt which is 3)';
};

subtest 'Geocode $lookups -- batch without lookups key: uses scalar @attempt' => sub {
	my $gc  = DF::MissGeocoder->new;
	my $geo = Database::BI::Model::Geocode->new(geocoder => $gc, openaddr => 'test');
	# DF::MissGeocoder returns {} (no 'lookups' key) -> lookups == scalar @attempt.
	my $result = $geo->resolve_values([qw(A B C)], cache => {});
	is $result->{'counts'}{'lookups'}, 3,
		'lookups == 3 (scalar @attempt; no geocoder-reported count)';
};

subtest 'Geocode $lookups -- empty @attempt: lookups stays at 0' => sub {
	my ($geo) = _fresh_geo();
	# Ramsgate already in cache -> nothing to attempt -> $lookups stays at 0.
	my $result = $geo->resolve_values(
		['Ramsgate'],
		cache => { Ramsgate => [$RAM_LAT, $RAM_LON] },
	);
	is $result->{'counts'}{'lookups'}, 0,
		'lookups == 0 when @attempt is empty (all cached)';
};

# ======================================================================
# Section 29: Geocode models_with_cache -- DU immutability
#
# DU chain:
#   \%models  D:caller -> U:1120 (read to copy $spec) -> never modified
#   \%cache   D:caller -> U:1122 (copied to $spec->{'places'}) -> never modified
#   $spec     D:shallow copy -> D:'places' set -> D:geo key inserted
#   \%updated D:shallow copy of \%models -> D:'geo' replaced
#
# The caller's \%models and \%cache are never modified.
# All other keys in \%models and all other geo specs are carried through.
# ======================================================================

subtest 'Geocode models_with_cache -- caller $models not modified' => sub {
	my $models = {
		calc => { foo => 1 },
		geo  => { 'table:x' => { places => { A => 0 } } },
	};
	Database::BI::Model::Geocode->models_with_cache(
		$models, 'table:x', { A => [$RAM_LAT, $RAM_LON] },
	);
	is_deeply $models->{'geo'}{'table:x'}{'places'}, { A => 0 },
		'original $models not modified: A still 0 in caller hashref';
};

subtest 'Geocode models_with_cache -- caller $cache not modified' => sub {
	my %orig_cache = (Ramsgate => [$RAM_LAT, $RAM_LON]);
	Database::BI::Model::Geocode->models_with_cache(
		{}, 'table:x', \%orig_cache, backend => 'test',
	);
	is_deeply \%orig_cache, { Ramsgate => [$RAM_LAT, $RAM_LON] },
		'caller cache hashref not modified by models_with_cache';
};

subtest 'Geocode models_with_cache -- other models keys preserved' => sub {
	my $models = { calc => { formula => 'x+y' }, groups => { col => {} } };
	my $updated = Database::BI::Model::Geocode->models_with_cache(
		$models, 'table:sales', { London => [$RAM_LAT, $RAM_LON] },
	);
	is_deeply $updated->{'calc'},   { formula => 'x+y' }, 'calc key preserved';
	is_deeply $updated->{'groups'}, { col => {} },        'groups key preserved';
};

subtest 'Geocode models_with_cache -- other geo specs preserved' => sub {
	my $models = {
		geo => {
			'table:sales' => { places => { A => [1.0, 2.0] } },
			'table:other' => { places => { B => 0 } },
		},
	};
	my $updated = Database::BI::Model::Geocode->models_with_cache(
		$models, 'table:sales', { A => [$RAM_LAT, $RAM_LON] },
	);
	is_deeply $updated->{'geo'}{'table:other'}, { places => { B => 0 } },
		'other geo spec (table:other) preserved';
};

subtest 'Geocode models_with_cache -- returned struct has correct places/backend/built' => sub {
	my $updated = Database::BI::Model::Geocode->models_with_cache(
		{}, 'table:x',
		{ Ramsgate => [$RAM_LAT, $RAM_LON], Paris => 0 },
		backend => 'MaxMind',
		built   => '2026-10-18T12:00:00',
	);
	is_deeply $updated->{'geo'}{'table:x'}{'places'},
		{ Ramsgate => [$RAM_LAT, $RAM_LON], Paris => 0 },
		'places set correctly in returned struct';
	is $updated->{'geo'}{'table:x'}{'backend'}, 'MaxMind',              'backend set';
	is $updated->{'geo'}{'table:x'}{'built'},   '2026-10-18T12:00:00', 'built set';
};

# ======================================================================
# Section 30: Geocode cache_from_models -- shallow copy DU chain
#
# DU chain:
#   $entry  D:1050 (models->geo->spec) -> U:1052 (ref check) -> U:1054 (copy)
#   return { %{ $entry->{'places'} } }  -- one level of copy only
#
# The returned hashref is a different reference from the original places.
# Adding top-level keys to it does not affect $models.
# But the inner [lat,lon] arrayrefs ARE shared (shallow copy of one level).
# ======================================================================

subtest 'Geocode cache_from_models -- returns a different hashref reference' => sub {
	my $models = { geo => { 'table:x' => { places => { A => [1.0, 2.0] } } } };
	my $cache  = Database::BI::Model::Geocode->cache_from_models($models, 'table:x');
	isnt $cache, $models->{'geo'}{'table:x'}{'places'},
		'returned hashref is a copy, not the original places hashref';
};

subtest 'Geocode cache_from_models -- adding key to returned cache does not modify models' => sub {
	my $models = { geo => { 'table:x' => { places => { A => 0 } } } };
	my $cache  = Database::BI::Model::Geocode->cache_from_models($models, 'table:x');
	$cache->{'B'} = [9.0, 9.0];
	ok !exists($models->{'geo'}{'table:x'}{'places'}{'B'}),
		'adding key to returned cache does not modify $models';
};

subtest 'Geocode cache_from_models -- inner arrayrefs are shared (shallow copy)' => sub {
	# DD anomaly note: modifying an inner [lat,lon] WOULD affect $models.
	# This is documented behaviour (one level of copy), not a bug.
	my $inner  = [51.3, 1.4];
	my $models = { geo => { 'table:x' => { places => { A => $inner } } } };
	my $cache  = Database::BI::Model::Geocode->cache_from_models($models, 'table:x');
	is $cache->{'A'}, $inner,
		'inner arrayref is the same reference (shallow copy -- one level only)';
};

subtest 'Geocode cache_from_models -- unknown spec returns {}' => sub {
	my $models = { geo => { 'table:x' => { places => { A => 0 } } } };
	my $cache  = Database::BI::Model::Geocode->cache_from_models($models, 'table:z');
	is_deeply $cache, {}, 'unknown spec returns empty hashref';
};

# ======================================================================
# Section 31: Global state integrity through Geocode operations
#
# DU anomaly targets:
#   $_ -- must not be clobbered by any Geocode operation
#   $@ -- must be clean after a successful call
#
# A function that uses $_ without localising it has a DU anomaly: it
# modifies the caller's $_, an implicit write to a global with no
# corresponding "kill" scoped to the function boundary.
# ======================================================================

subtest 'Geocode -- $_ not clobbered by resolve_values' => sub {
	my ($geo) = _fresh_geo();
	local $_ = 'sentinel';
	$geo->resolve_values(['Ramsgate', 'Margate']);
	is $_, 'sentinel', '$_ unchanged after resolve_values';
};

subtest 'Geocode -- $@ clean after a successful resolve_values' => sub {
	my ($geo) = _fresh_geo();
	$@ = '';  ## no critic
	$geo->resolve_values(['Ramsgate']);
	is $@, '', '$@ still empty after a successful call';
};

subtest 'Geocode -- $_ not clobbered by models_with_cache' => sub {
	local $_ = 'sentinel';
	Database::BI::Model::Geocode->models_with_cache(
		{}, 'table:x', { A => [1.0, 2.0] },
	);
	is $_, 'sentinel', '$_ unchanged after models_with_cache';
};

subtest 'Geocode -- $_ not clobbered by cache_from_models' => sub {
	local $_ = 'sentinel';
	Database::BI::Model::Geocode->cache_from_models(
		{ geo => { 'table:x' => { places => { A => 0 } } } }, 'table:x',
	);
	is $_, 'sentinel', '$_ unchanged after cache_from_models';
};

# ======================================================================
# Section 32: Concurrent Geocode object isolation
#
# DU chain:
#   $self->{'_geocoder'}  D:construction (injected geocoder pre-stored)
#                         D:_load_geocoder (lazy load, once per object)
#
# Two Geocode objects with different geocoder stubs must not share the
# _geocoder slot: each object's lazy-load cache is per-instance.
# ======================================================================

subtest 'Geocode concurrent objects -- different geocoders resolve independently' => sub {
	my $gc_a = DF::Geocoder->new(
		Ramsgate => DF::GeoPoint->new(lat => $RAM_LAT, lon => $RAM_LON, database => 'a'),
	);
	my $gc_b = DF::MissGeocoder->new;
	my $geo_a = Database::BI::Model::Geocode->new(geocoder => $gc_a, openaddr => 'a');
	my $geo_b = Database::BI::Model::Geocode->new(geocoder => $gc_b, openaddr => 'b');

	my $ra = $geo_a->resolve_values(['Ramsgate'], cache => {});
	my $rb = $geo_b->resolve_values(['Ramsgate'], cache => {});

	ok  $HAS_POSITION->($ra->{'cache'}{'Ramsgate'}),
		'geo_a resolved Ramsgate (known to its geocoder)';
	ok !$HAS_POSITION->($rb->{'cache'}{'Ramsgate'}),
		'geo_b did not resolve Ramsgate (miss geocoder)';
};

subtest 'Geocode concurrent objects -- _geocoder slot is per-instance' => sub {
	my $gc_a = DF::Geocoder->new();
	my $gc_b = DF::MissGeocoder->new;
	my $geo_a = Database::BI::Model::Geocode->new(geocoder => $gc_a, openaddr => 'a');
	my $geo_b = Database::BI::Model::Geocode->new(geocoder => $gc_b, openaddr => 'b');

	$geo_a->geocoder_available();
	$geo_b->geocoder_available();

	isnt $geo_a->{'_geocoder'}, $geo_b->{'_geocoder'},
		'_geocoder slot is a different reference between two objects';
};

# ======================================================================
# Section 33: Geocode _geocoder -- lazy-load loaded at most once per object
#
# DU chain:
#   $self->{'_geocoder'}  D:set on FIRST call to _geocoder()
#   exists check in _geocoder() gates re-entry: the second call returns
#   the cached value without calling _load_geocoder again.
#
# DD anomaly check: assigning to $self->{'_geocoder'} a second time
# without reading it in between would be a DD.  The exists guard prevents
# this: _load_geocoder is called once, and the result is stored once.
# ======================================================================

subtest 'Geocode _geocoder -- loaded at most once per object' => sub {
	my ($geo) = _fresh_geo();

	# First call: triggers the pre-set (injected geocoder path).
	$geo->geocoder_available();

	# Replace the stored geocoder with a sentinel to detect any re-assignment.
	my $sentinel = DF::MissGeocoder->new;
	$geo->{'_geocoder'} = $sentinel;

	# Second call: must return the sentinel (no re-load overwrites it).
	$geo->geocoder_available();
	is $geo->{'_geocoder'}, $sentinel,
		'_geocoder not reassigned on second call (loaded once, not again)';
};

subtest 'Geocode _geocoder -- injected geocoder is pre-set at construction' => sub {
	my $gc  = DF::MissGeocoder->new;
	my $geo = Database::BI::Model::Geocode->new(geocoder => $gc, openaddr => 'test');
	is $geo->{'_geocoder'}, $gc,
		'_geocoder slot pre-set to injected geocoder at construction (no lazy load needed)';
};

# ======================================================================
# Section 34: Geocode -- TOCTOU: cache state mutation between resolve calls
#
# TOCTOU scenario: _resolve copies the caller's cache hashref on entry.
# Even if the caller mutates that hashref after the call returns, the
# RETURNED cache from that call is a separate copy and is unaffected.
#
# The property tested: once the function returns a cache, that returned
# value is stable and does not change if the input hashref is later mutated.
# ======================================================================

subtest 'Geocode TOCTOU -- mutating caller cache after call does not corrupt returned cache' => sub {
	my ($geo) = _fresh_geo();
	my %shared;
	my $result = $geo->resolve_values(['Ramsgate'], cache => \%shared);

	# After the call: corrupt the caller's hashref.
	$shared{'Ramsgate'} = 'CORRUPTED';

	# The returned cache is a separate copy -- still holds the valid entry.
	ok $HAS_POSITION->($result->{'cache'}{'Ramsgate'}),
		'returned cache unaffected by post-call mutation of the input hashref';
};

subtest 'Geocode TOCTOU -- second call uses the cache state at its own call time' => sub {
	my ($geo) = _fresh_geo();
	my %shared;

	# First call: Ramsgate is new, gets resolved and added to returned cache.
	my $r1 = $geo->resolve_values(['Ramsgate'], cache => \%shared);
	is $r1->{'counts'}{'attempted'}, 1, 'first call: Ramsgate attempted';

	# Feed the first result back into the shared hashref.
	%shared = %{ $r1->{'cache'} };

	# Second call (fresh object to reset geocoder call count):
	# Ramsgate is now cached -- must not be attempted again.
	my ($geo2) = _fresh_geo();
	my $r2 = $geo2->resolve_values(['Ramsgate'], cache => \%shared);
	is $r2->{'counts'}{'attempted'}, 0, 'second call: Ramsgate not re-attempted (cached)';
	is $r2->{'counts'}{'cached'},    1, 'second call: Ramsgate counted as cached';
};

subtest 'Geocode TOCTOU -- two resolve calls with same input cache each get their own copy' => sub {
	# Simulates two parallel requests over the same shared cache hashref.
	# Each resolve_values() copies the cache on entry: the two operations do not
	# interfere even though they share the same input pointer.
	my $gc = DF::Geocoder->new(
		Ramsgate => DF::GeoPoint->new(lat => $RAM_LAT, lon => $RAM_LON, database => 'stub'),
		Margate  => DF::GeoPoint->new(lat => $MAR_LAT, lon => $MAR_LON, database => 'stub'),
	);
	my $geo1 = Database::BI::Model::Geocode->new(geocoder => $gc, openaddr => 'test');
	my $geo2 = Database::BI::Model::Geocode->new(geocoder => $gc, openaddr => 'test');
	my %shared;

	my $r1 = $geo1->resolve_values(['Ramsgate'], cache => \%shared);
	my $r2 = $geo2->resolve_values(['Margate'],  cache => \%shared);

	# The shared input hashref was never modified by either call.
	is_deeply \%shared, {}, 'shared input hashref unchanged by both calls';

	# Each returned cache contains only what THAT call resolved.
	ok  $HAS_POSITION->($r1->{'cache'}{'Ramsgate'}), 'r1 cache has Ramsgate';
	ok !exists($r1->{'cache'}{'Margate'}),            'r1 cache has no Margate';
	ok  $HAS_POSITION->($r2->{'cache'}{'Margate'}),   'r2 cache has Margate';
	ok !exists($r2->{'cache'}{'Ramsgate'}),            'r2 cache has no Ramsgate';
};


# ======================================================================
# Sections 35-38: lifecycles of files, handles and cached data
#
# DU chains traced here:
#   Extract::put   $temp D(open) -> U(write) -> U(rename to $p) | K(unlink on failure)
#                  $p    D(rename)  -> U(get(): -f $p) -- a $p that is only
#                  part written is a use of half-defined data, so the write
#                  goes to $temp and only a whole file is ever renamed to $p.
#   _refuse_xml_entities  $fh D(open) -> U(read, in blocks) -> K(close), on every
#                  path including the croak; $tail D(each block) -> U(next block)
#   Boundary cache  $outline D(_set) -> U(_get) -> U(returned feature geometry):
#                  a caller changing the feature must not change what the
#                  cache will give the next caller.
# ======================================================================
{
	use lib 't/lib';
	use Test::Permissions qw(can_revoke_create with_revoked);
	require Database::BI::Extract;
	require Database::BI::Model::Boundary;

	Readonly my %FLOW => (
		rounds       => 200,	# repeats that would show a leaked handle
		fd_slack     => 3,
		block        => 65_536,	# DataSource's scan block
		marker       => '<!ENTITY',
		deadline     => 10,
	);
	Readonly my $KEPT_ERROR => 'kept $@';
	Readonly my $KEPT_ERRNO => 2;

	my $open_handles = sub { return scalar(() = glob('/proc/self/fd/*')) };
	my $has_proc     = -d '/proc/self/fd';
	my @spec         = ('table:sales', 1_700_000_000, 4096);

	subtest 'Extract::put: the extract is whole or it is what it was, and a failure leaves no temporary file' => sub {
		my $dir = tempdir(CLEANUP => 1);
		my $extract = Database::BI::Extract->new(dir => $dir);
		my $path = $extract->put(@spec, 'first version of the extract');
		is $extract->get(@spec), $path, 'put then get: the same path (define then use)';
		is(Mojo::File->new($path)->slurp, 'first version of the extract', '... holding what was put');

		# Mid-flight failure: the write dies after part of the data is down.
		mock 'Mojo::File::spurt' => sub {
			my ($file, $bytes) = @_;
			open my $out, '>:raw', "$file" or die "cannot open: $!\n";
			print {$out} substr($bytes, 0, 5);
			close $out;
			die "No space left on device\n";
		};
		mock 'Mojo::File::spew' => sub {
			my ($file, $bytes) = @_;
			open my $out, '>:raw', "$file" or die "cannot open: $!\n";
			print {$out} substr($bytes, 0, 5);
			close $out;
			die "No space left on device\n";
		};
		throws_ok { $extract->put(@spec, 'second version, much longer than the first') }
			qr/\ACannot write extract '\Q$path\E': No space left on device/, 'a failed write croaks, naming the extract and the reason';
		restore_all();
		is(Mojo::File->new($path)->slurp, 'first version of the extract', 'the extract that was there is untouched, not truncated');
		is_deeply [ grep { /\.tmp\z/ } map { $_->basename } @{ Mojo::File->new($dir)->list->to_array } ], [], 'no temporary file is left behind';

		# A first write that fails leaves nothing for get() to trust.
		my @other = ('table:other', 1, 2);
		mock 'Mojo::File::spurt' => sub { open my $o, '>:raw', "$_[0]"; print {$o} 'par'; close $o; die "disk full\n" };
		mock 'Mojo::File::spew'  => sub { open my $o, '>:raw', "$_[0]"; print {$o} 'par'; close $o; die "disk full\n" };
		throws_ok { $extract->put(@other, 'whole') } qr/\ACannot write extract/, 'a first write can fail too';
		restore_all();
		is $extract->get(@other), undef, 'and then get() finds no extract, rather than a short one';

		# $@ and $! are the caller's through all of it.
		{
			local ($@, $!) = ($KEPT_ERROR, $KEPT_ERRNO);
			$extract->put(@other, 'whole');
			is $@, $KEPT_ERROR, 'put keeps $@';
			is $! + 0, $KEPT_ERRNO, 'put keeps $!';
		}
		ok defined $extract->get(@other), 'and the retry works';

		# Evicting also clears a temporary file a killed process left.
		my $stale = File::Spec->catfile($dir, "abc.12345.tmp");
		Mojo::File->new($stale)->spew('half');
		$extract->evict('table:sales');
		ok !-e $stale, 'evict clears a stale temporary file';
	};

	subtest 'Extract::put: permissions taken away mid-flight' => sub {
		my $dir = tempdir(CLEANUP => 1);
		plan skip_all => 'cannot revoke create here' unless can_revoke_create($dir);
		my $extract = Database::BI::Extract->new(dir => $dir);
		my $path = $extract->put(@spec, 'kept');
		my $before = $has_proc ? $open_handles->() : 0;
		with_revoked('create', $dir, sub {
			my $refused = 0;
			for (1 .. $FLOW{rounds}) {
				$refused++ unless eval { $extract->put(@spec, 'replacement'); 1 };
			}
			is $refused, $FLOW{rounds}, 'every write is refused';
			throws_ok { $extract->put(@spec, 'replacement') } qr/\ACannot write extract/, 'put refuses when the folder cannot be written';
			is(Mojo::File->new($path)->slurp, 'kept', '... and the old extract survives');
		});
		SKIP: {
			skip 'no /proc/self/fd', 1 unless $has_proc;
			cmp_ok $open_handles->(), '<=', $before + $FLOW{fd_slack}, 'no handle is left open after ' . $FLOW{rounds} . ' refused writes';
		}
		is $extract->put(@spec, 'again'), $path, 'with write access back, put works on the same object';
	};

	subtest '_refuse_xml_entities: handle lifecycle on every path' => sub {
		my $refuse = \&Database::BI::Model::DataSource::_refuse_xml_entities;
		my $dir = tempdir(CLEANUP => 1);
		my $clean   = File::Spec->catfile($dir, 'clean.xml');
		my $entity  = File::Spec->catfile($dir, 'entity.xml');
		my $missing = File::Spec->catfile($dir, 'missing.xml');
		Mojo::File->new($clean)->spew('<rows><row><a>1</a></row></rows>');
		Mojo::File->new($entity)->spew('<!DOCTYPE x [<!ENTITY e "v">]><x>&e;</x>');

		SKIP: {
			skip 'no /proc/self/fd', 1 unless $has_proc;
			my $before = $open_handles->();
			for (1 .. $FLOW{rounds}) {
				$refuse->($clean);
				eval { $refuse->($entity) };
				$refuse->($missing);
				$refuse->($dir);
			}
			cmp_ok $open_handles->(), '<=', $before + $FLOW{fd_slack}, 'no handle is left open: clean, refused, missing and a folder, ' . $FLOW{rounds} . ' times each';
		}

		# The marker may fall across the boundary between two blocks.
		for my $cut (1 .. length($FLOW{marker}) - 1, 0, length($FLOW{marker})) {
			my $file = File::Spec->catfile($dir, "cut$cut.xml");
			my $lead = '<r>' . ('x' x ($FLOW{block} - 3 - $cut));
			Mojo::File->new($file)->spew($lead . $FLOW{marker} . ' e "v">' . '</r>');
			throws_ok { $refuse->($file) } qr/entit/i, "a marker cut $cut bytes into the first block is found";
		}
		my $big = File::Spec->catfile($dir, 'big.xml');
		Mojo::File->new($big)->spew('<r>' . ('<a>1</a>' x 100_000) . '</r>');
		lives_ok { $refuse->($big) } 'a clean file of several blocks passes';
		my $late = File::Spec->catfile($dir, 'late.xml');
		Mojo::File->new($late)->spew('<r>' . ('<a>1</a>' x 100_000) . '<!ENTITY e "v"></r>');
		throws_ok { $refuse->($late) } qr/entit/i, 'a marker in the last block is found';

		# The state a caller holds is put back.
		{
			local ($@, $!) = ($KEPT_ERROR, $KEPT_ERRNO);
			local $/ = 'sep';
			$refuse->($clean);
			is $@, $KEPT_ERROR, 'keeps $@';
			is $! + 0, $KEPT_ERRNO, 'keeps $!';
			is $/, 'sep', 'keeps $/';
		}
		local $_ = 'kept';
		$refuse->($clean);
		is $_, 'kept', 'keeps $_';
	};

	subtest '_refuse_xml_entities: the file changes or goes between the check and the read' => sub {
		my $refuse = \&Database::BI::Model::DataSource::_refuse_xml_entities;
		my $dir  = tempdir(CLEANUP => 1);
		my $file = File::Spec->catfile($dir, 'swap.xml');
		Mojo::File->new($file)->spew('<r><a>1</a></r>');

		# The result describes the file as it is when it is read: a check is not remembered.
		lives_ok { $refuse->($file) } 'clean now';
		Mojo::File->new($file)->spew('<!ENTITY e SYSTEM "file:///etc/passwd">');
		throws_ok { $refuse->($file) } qr/entit/i, 'refused once it holds an entity: nothing was cached from the clean read';
		unlink $file;
		lives_ok { $refuse->($file) } 'gone: left to the reader, which reports it';

		# A link swapped to point at something else is read as what it points at now.
		my $target_ok  = File::Spec->catfile($dir, 'ok.xml');
		my $target_bad = File::Spec->catfile($dir, 'bad.xml');
		Mojo::File->new($target_ok)->spew('<r/>');
		Mojo::File->new($target_bad)->spew('<!ENTITY e "v">');
		my $link = File::Spec->catfile($dir, 'link.xml');
		SKIP: {
			skip 'cannot make symlinks here', 3 unless eval { symlink($target_ok, $link) };
			lives_ok { $refuse->($link) } 'a link to a clean file passes';
			unlink $link; symlink($target_bad, $link);
			throws_ok { $refuse->($link) } qr/entit/i, 'swapped to point at an entity file, it is refused';
			unlink $link; symlink(File::Spec->catfile($dir, 'nowhere.xml'), $link);
			lives_ok { $refuse->($link) } 'a dangling link is left to the reader';
		}

		# A named pipe would block an open until something wrote to it.
		my $fifo = File::Spec->catfile($dir, 'pipe.xml');
		SKIP: {
			require POSIX;
			skip 'no mkfifo here', 1 unless eval { POSIX::mkfifo($fifo, 0600) };
			local $SIG{ALRM} = sub { die "blocked\n" };
			alarm $FLOW{deadline};
			my $ok = eval { $refuse->($fifo); 1 };
			alarm 0;
			ok $ok, 'a named pipe is not opened (it would wait for a writer forever)' or diag($@);
		}
	};

	subtest 'Boundary: what the cache holds is not changed through a result the caller was given' => sub {
		require BI::Test::Boundary;
		my $dir = tempdir(CLEANUP => 1);
		my $ua = BI::Test::Boundary->new(areas => [ { name => 'Ten', id => 1, box => [ 9, 19, 11, 21 ] } ]);
		my @points = ([ 10.5, 20.5 ]);
		my @points_before = map { [ @{$_} ] } @points;
		BI::Test::Boundary::with_ua($ua, sub {
			my $boundary = Database::BI::Model::Boundary->new(online => 1, cache => Database::BI::Model::Boundary->file_cache($dir));
			my $first = $boundary->outlines(\@points);
			is_deeply \@points, \@points_before, 'the caller\'s points are not changed';
			is scalar(@{ $first->{features} }), 1, 'an outline is drawn';
			my $shape = [ map { [ @{$_} ] } @{ $first->{features}[0]{geometry}{coordinates}[0] } ];

			# The caller scribbles over everything it was given.
			$first->{features}[0]{geometry}{coordinates}[0][0] = [ 999, 999 ];
			$first->{features}[0]{properties}{name} = 'Scribbled';
			$first->{inside}{'10.500,20.500'} = 'x';
			push @{ $first->{pending} }, 'junk';

			my $second = $boundary->outlines(\@points, lookup => 0);
			is $second->{features}[0]{properties}{name}, 'Ten', 'the next result has the name the cache holds, not the one scribbled';
			is_deeply $second->{features}[0]{geometry}{coordinates}[0], $shape, '... and the shape';
			is_deeply $second->{pending}, [], '... and no pending point was added';
			my $third = Database::BI::Model::Boundary->new(cache => Database::BI::Model::Boundary->file_cache($dir))->outlines(\@points, lookup => 0);
			is $third->{features}[0]{properties}{name}, 'Ten', 'and so does a new object on the same folder';
		});
		my $plain = Database::BI::Model::Boundary->new;
		local ($@, $!) = ($KEPT_ERROR, $KEPT_ERRNO);
		local $_ = 'kept';
		$plain->outlines([ [ 10.5, 20.5 ] ], lookup => 0);
		is $@, $KEPT_ERROR, 'outlines keeps $@';
		is $! + 0, $KEPT_ERRNO, 'and $!';
		is $_, 'kept', 'and $_';
	};
}

# ==========================================================================
# Data flow of the files the alert code and the stores write
#
# Define-use chains traced (D define, U use, K kill):
#   deliver:  message  D at the call, U in print, K by unlink;  the temp file
#             D by tempfile, U by the command (stdin and BI_ALERT_MESSAGE_FILE),
#             K by unlink on every exit: success, failure, signal, timeout, the
#             command deleting it first.  $fh D by tempfile, K by close.
#   _write_json / save_state:  the temp file D by tempfile, U by rename, K by the
#             rename or by unlink; the old state is U until the rename lands.
#   load_state: -f is the check, slurp the use; a file that goes between them
#             must be an empty state and a message, never a crash.
#   _write_file_atomically:  temp D, mode D from the old file, rename U.
#   evaluate: $state is D by the caller; a check that does not keep must not
#             change what the caller will save.
# Anomalies found and fixed (each has a test below):
#   ~U  deliver printed an undefined message          (uninitialised warning)
#   D~  deliver with no command ran "sh -c ''" and reported success, so an alert
#       nobody was sent was recorded as announced
#   ~U  _write_file_atomically read the old mode with stat after -e: a store
#       removed in between gave mode undef, so chmod 0 on the new file
#   O~  its failure path unlinked the temp file while its handle was still open
# ==========================================================================
{
	require Database::BI::Alert;
	require Test::Permissions;
	Test::Permissions->import(qw(can_revoke_create can_revoke_write can_revoke_read with_revoked));

	Readonly my $FD_DIR      => '/proc/self/fd';
	Readonly my $MESSAGE     => "THRESHOLD CROSSED: total (9) gt 5\n";
	Readonly my $STORE_MODE  => 0640;
	Readonly my $PRIVATE     => 0600;
	Readonly my $LONG_WAIT_S => 30;
	Readonly my $CUT_OFF_S   => 1;
	Readonly my $BIG_BYTES   => 200_000;
	Readonly my $WRITERS     => 3;
	Readonly my $ROUNDS      => 40;
	Readonly my $READS       => 150;

	my $open_fds = sub {
		return undef unless -d $FD_DIR;
		opendir(my $dh, $FD_DIR) or return undef;
		my @fds = grep { /\A[0-9]+\z/ } readdir $dh;
		closedir $dh;
		return scalar @fds - 1;	# the directory handle itself
	};
	my $names_in = sub {
		opendir(my $dh, $_[0]) or return ('(unreadable)');
		my @names = sort grep { !/\A\.\.?\z/ } readdir $dh;
		closedir $dh;
		return @names;
	};

	subtest 'deliver -- the message file lives exactly as long as the command' => sub {
		plan skip_all => 'these commands are for sh' if $^O eq 'MSWin32';
		my $tmp  = tempdir(CLEANUP => 1);
		my $seen = tempdir(CLEANUP => 1);
		local $ENV{TMPDIR} = $tmp;
		my $record = "cat > '$seen/stdin'; cp \"\$BI_ALERT_MESSAGE_FILE\" '$seen/file';"
			# The mode is read by perl: stat's options differ between GNU and BSD (macOS).
			. " '$^X' -e 'printf q{%o}, (stat \$ARGV[0])[2] & 07777' \"\$BI_ALERT_MESSAGE_FILE\" > '$seen/mode';"
			. " printf '%s' \"\$BI_ALERT_EVENT\" > '$seen/event'";

		my ($ok, $why) = Database::BI::Alert::deliver(command => $record, event => 'crossed', subject => 's', message => $MESSAGE);
		ok $ok, 'a command that succeeds is delivered' or diag $why;
		is(Mojo::File->new($seen, 'stdin')->slurp, $MESSAGE, 'the message is on its standard input');
		is(Mojo::File->new($seen, 'file')->slurp, $MESSAGE, 'and in the file BI_ALERT_MESSAGE_FILE names');
		is(Mojo::File->new($seen, 'event')->slurp, 'crossed', 'and the event is in its environment');
		SKIP: {
			skip 'no file modes here', 1 if $^O eq 'MSWin32';
			is oct(Mojo::File->new($seen, 'mode')->slurp), $PRIVATE, 'the file is private to this account';
		}
		is_deeply [ $names_in->($tmp) ], [], 'nothing is left in the temporary folder';

		my $before = $open_fds->();
		my %ends = (
			'exit status' => [ 'exit 3', qr/\Athe delivery command failed \(exit 3\)\z/ ],
			'a signal'    => [ 'kill -9 $$', qr/\Athe delivery command failed \(killed by signal 9\)\z/ ],
			'the command deleting its own file' => [ 'rm -f "$BI_ALERT_MESSAGE_FILE"', undef ],
			'a command that is not there' => [ 'no-such-command-xyzzy 2>/dev/null', qr/failed \(exit 127\)/ ],
		);
		for my $end (sort keys %ends) {
			my ($command, $problem) = @{ $ends{$end} };
			my ($done, $reason) = Database::BI::Alert::deliver(command => $command, message => $MESSAGE);
			if (defined $problem) { ok !$done && $reason =~ $problem, "$end: reported" or diag $reason }
			else { ok $done, "$end: still delivered" }
			is_deeply [ $names_in->($tmp) ], [], "$end: no file left";
		}
		SKIP: {
			skip 'no sleep here', 2 if $^O eq 'MSWin32';
			my $started = time;
			my ($done, $reason) = Database::BI::Alert::deliver(command => 'sleep ' . $LONG_WAIT_S, message => $MESSAGE, timeout => $CUT_OFF_S);
			ok !$done && $reason eq "the delivery command did not finish in $CUT_OFF_S seconds", 'a command that hangs is cut off' or diag $reason;
			cmp_ok time - $started, '<', $LONG_WAIT_S / 2, 'and quickly';
			is_deeply [ $names_in->($tmp) ], [], 'its file is removed too';
		}
		SKIP: {
			skip 'no /proc', 1 unless defined $before;
			is $open_fds->(), $before, 'no handle is left open by any of it';
		}
	};

	subtest 'deliver -- nothing to say, or nothing to run' => sub {
		plan skip_all => 'these commands are for sh' if $^O eq 'MSWin32';
		my $tmp = tempdir(CLEANUP => 1);
		local $ENV{TMPDIR} = $tmp;
		my @warned;
		local $SIG{__WARN__} = sub { push @warned, @_ };

		my ($ok, $why) = Database::BI::Alert::deliver(command => 'cat > /dev/null', event => 'crossed', subject => 's');
		ok $ok, 'an empty message is delivered as an empty text' or diag $why;
		for my $none ({}, { command => '' }, { command => undef }) {
			($ok, $why) = Database::BI::Alert::deliver(%$none, message => $MESSAGE);
			ok !$ok, 'no command is not a delivery: ' . (exists $none->{command} ? 'command ' . (defined $none->{command} ? "''" : 'undef') : 'absent');
			is $why, 'no delivery command was given', 'and says so';
		}
		is_deeply [ $names_in->($tmp) ], [], 'no file is left';
		is scalar(@warned), 0, 'nothing warned' or diag @warned;
	};

	subtest 'deliver -- a temporary folder that cannot be written' => sub {
		my $tmp = tempdir(CLEANUP => 1);
		plan skip_all => 'cannot revoke create here' unless can_revoke_create($tmp);
		local $ENV{TMPDIR} = $tmp;

		# File::Spec skips a temporary folder that cannot be written and takes the
		# next, so the message still goes out and nothing is left in the first.
		my ($ok, $why);
		with_revoked('create', $tmp, sub {
			($ok, $why) = Database::BI::Alert::deliver(command => 'true', message => $MESSAGE);
		});
		ok $ok, 'with that folder locked, another is used' or diag $why;
		is_deeply [ $names_in->($tmp) ], [], 'and nothing is left in the locked one';

		# When no folder works at all, tempfile fails: the refusal is clean and no
		# handle is left behind, whether it dies or returns nothing.
		my $before = $open_fds->();
		my %fault = (
			'EACCES, dying' => sub { die "Error in tempfile(): Permission denied\n" },
			'nothing returned' => sub { return },
		);
		for my $kind (sort keys %fault) {
			mock 'Database::BI::Alert::tempfile' => $fault{$kind};
			($ok, $why) = Database::BI::Alert::deliver(command => 'true', message => $MESSAGE);
			restore_all();
			ok !$ok, "$kind: refused";
			like $why, qr/\Acannot write a message file: /, "$kind: with the reason";
		}
		is $open_fds->(), $before, 'no handle left open' if defined $before;
		($ok) = Database::BI::Alert::deliver(command => 'true', message => $MESSAGE);
		ok $ok, 'once the fault is gone the same call works';
	};

	subtest 'save_state / load_state -- the old state is kept until the new one lands' => sub {
		my $dir   = tempdir(CLEANUP => 1);
		my $file  = "$dir/state.json";
		my $state = { version => 1, alerts => { 'a|b' => { last_alert => 7 } } };
		my ($ok) = Database::BI::Alert::save_state($file, $state);
		ok $ok, 'saved';
		my ($loaded, $problem) = Database::BI::Alert::load_state($file);
		is_deeply $loaded, $state, 'and read back as it was';
		is $problem, undef, 'without a complaint';

		my $before = $open_fds->();
		# A folder where the file belongs: the rename cannot land.
		mkdir "$dir/blocked.json" or BAIL_OUT "mkdir: $!";
		my ($done, $why) = Database::BI::Alert::save_state("$dir/blocked.json", $state);
		ok !$done, 'a failed rename is reported';
		like $why, qr/\Acannot write state file '\Q$dir\E\/blocked\.json': /, 'with the path';
		is_deeply [ grep { !/\A(?:state|blocked)\.json\z/ } $names_in->($dir) ], [], 'and its temporary file is removed';
		is $open_fds->(), $before, 'with no handle left open' if defined $before;

		SKIP: {
			skip 'cannot revoke create here', 4 unless can_revoke_create($dir);
			my $worse = { version => 1, alerts => { new => {} } };
			my ($ok2, $why2);
			with_revoked('create', $dir, sub { ($ok2, $why2) = Database::BI::Alert::save_state($file, $worse) });
			ok !$ok2, 'a folder that cannot be added to refuses the save';
			like $why2, qr/\Acannot write a state file in '/, 'with the reason';
			is_deeply scalar(Database::BI::Alert::load_state($file)), $state, 'and the old state is untouched';
			is_deeply [ grep { !/\A(?:state|blocked)\.json\z/ } $names_in->($dir) ], [], 'with nothing left behind';
		}
	};

	subtest 'load_state -- a file that goes between the check and the read' => sub {
		my $dir  = tempdir(CLEANUP => 1);
		my $file = "$dir/state.json";
		Mojo::File->new($file)->spew('{"version":1,"alerts":{"k":{}}}');

		# The check (-f) has passed; an outside process removes the file before the read.
		mock 'Mojo::File::slurp' => sub { unlink $file; die "gone\n" };
		local ($@, $!) = ('keep', 0);
		my ($state, $problem) = Database::BI::Alert::load_state($file);
		restore_all();
		is_deeply $state, { version => 1, alerts => {} }, 'an empty state, not a crash';
		like $problem, qr/\Acannot read state file '\Q$file\E': gone/, 'and the reason';
		is $@, 'keep', '$@ is the caller\'s own';

		# Upstream answers that are not a state.
		for my $bad ('', '[]', 'null', '{"alerts":[]}', '{"alerts":', "\xff\xfe") {
			Mojo::File->new($file)->spew($bad);
			my ($s, $p) = Database::BI::Alert::load_state($file);
			is_deeply $s, { version => 1, alerts => {} }, 'not a state: ' . ($bad =~ s/[^\x20-\x7e]/?/gr || '(empty)');
			like $p, qr/is not a throttle state file; starting from nothing/, 'and says so';
		}

		SKIP: {
			skip 'cannot revoke read here', 2 unless can_revoke_read($dir);
			Mojo::File->new($file)->spew('{"version":1,"alerts":{}}');
			my ($s, $p);
			with_revoked('read', $file, sub { ($s, $p) = Database::BI::Alert::load_state($file) });
			is_deeply $s, { version => 1, alerts => {} }, 'an unreadable file is an empty state';
			like $p, qr/\Acannot read state file /, 'with the reason';
		}
	};

	subtest 'evaluate -- a check that does not keep leaves the caller\'s state as it was' => sub {
		require Storable;
		my %args = (
			id => 'cv1', now => 1_000_000, suppress => 0,
			results => { total => 9 }, checks => [ { alias => 'total', op => 'gt', value => 5 } ],
		);
		my $state = { version => 1, alerts => { 'other|x:gt:1' => { last_alert => 5, since => 5, value => 2 } } };
		my $copy  = Storable::dclone($state);

		my $out = Database::BI::Alert::evaluate(%args, state => $state, keep => 0);
		is_deeply $state->{alerts}, $copy->{alerts}, 'keep => 0: the throttle is not written';
		ok scalar(@{ $out->{crossings} }), 'though the crossing is reported';

		$out = Database::BI::Alert::evaluate(%args, state => $state, keep => 1);
		is_deeply [ sort keys %{ $state->{alerts} } ], [ 'cv1|total:gt:5', 'other|x:gt:1' ], 'keep => 1: adds this check only';
		is_deeply $state->{alerts}{'other|x:gt:1'}, $copy->{alerts}{'other|x:gt:1'}, 'and leaves another check\'s entry alone';
		is $state->{alerts}{'cv1|total:gt:5'}{last_alert}, 1_000_000, 'stamped with the time given';

		my %other = (%args, state => Storable::dclone($copy), keep => 1);
		Database::BI::Alert::evaluate(%other);
		isnt \%other, \%args, 'two states are independent';
		is_deeply $copy->{alerts}, { 'other|x:gt:1' => { last_alert => 5, since => 5, value => 2 } }, 'a copy made earlier is not reached through the first';
	};

	subtest '_write_file_atomically -- mode, failure and racing writers' => sub {
		my $write = \&Database::BI::Controller::Dashboard::_write_file_atomically;
		my $dir   = tempdir(CLEANUP => 1);
		my $file  = "$dir/store.json";

		$write->($file, 'one');
		is(Mojo::File->new($file)->slurp, 'one', 'a new file is written');
		SKIP: {
			skip 'no file modes here', 1 if $^O eq 'MSWin32';
			is((stat $file)[2] & 07777, 0666 & ~umask, 'a new file has the default mode');
			chmod $STORE_MODE, $file;
		}
		# The replacement is made on every platform; only the mode check is Unix's.
		$write->($file, 'two');
		SKIP: {
			skip 'no file modes here', 1 if $^O eq 'MSWin32';
			is((stat $file)[2] & 07777, $STORE_MODE, 'a replaced file keeps its mode');
		}
		is(Mojo::File->new($file)->slurp, 'two', 'and its new content');
		is_deeply [ $names_in->($dir) ], ['store.json'], 'no temporary file is left';

		my $before = $open_fds->();
		mkdir "$dir/folder" or BAIL_OUT "mkdir: $!";
		throws_ok { $write->("$dir/folder", 'z') } qr/\Arename: /, 'a folder in the way is a clean croak';
		is_deeply [ $names_in->($dir) ], [ 'folder', 'store.json' ], 'and the temporary file is gone';
		is $open_fds->(), $before, 'with no handle left open' if defined $before;

		SKIP: {
			skip 'cannot revoke create here', 3 unless can_revoke_create($dir);
			with_revoked('create', $dir, sub {
				throws_ok { $write->($file, 'three') } qr/\AError in tempfile\(\)/, 'a folder that cannot be added to croaks';
			});
			is(Mojo::File->new($file)->slurp, 'two', 'the old content is still there');
			is_deeply [ $names_in->($dir) ], [ 'folder', 'store.json' ], 'and nothing was made';
		}

		# Writers racing a reader: every read is one writer's whole content, never a mix.
		SKIP: {
			skip 'no fork here', 2 if $^O eq 'MSWin32';
			my %payload = map { $_ => chr(ord('a') + $_) x $BIG_BYTES } 0 .. $WRITERS - 1;
			$write->($file, $payload{0});
			my @kids;
			for my $w (0 .. $WRITERS - 1) {
				my $pid = fork;
				BAIL_OUT "fork: $!" unless defined $pid;
				if (!$pid) {
					my $ok = eval { $write->($file, $payload{$w}) for 1 .. $ROUNDS; 1 };
					POSIX::_exit($ok ? 0 : 1);
				}
				push @kids, $pid;
			}
			my ($torn, $reads) = (0, 0);
			for (1 .. $READS) {
				my $got = eval { Mojo::File->new($file)->slurp };
				next unless defined $got;
				$reads++;
				$torn++ unless grep { $got eq $_ } values %payload;
			}
			my $failed = 0;
			for my $pid (@kids) { waitpid $pid, 0; $failed++ if $?; }
			is $torn, 0, "no torn file in $reads reads while $WRITERS processes rewrote it";
			is $failed, 0, 'and no writer failed';
			is_deeply [ grep { /\A\.bi-store-/ } $names_in->($dir) ], [], 'no temporary file survives the race';
		}
	};
}

# ======================================================================
# Sections 39-43: lifecycles added in 0.028.x (see the DU map at the top)
# ======================================================================
{
	require IO::Compress::Gzip;
	require Database::BI::Filter;
	require Database::BI::Alert;
	use Test::Permissions qw(can_revoke_create with_revoked);
	use Test::Returns qw(returns_is);

	Readonly my $DS         => 'Database::BI::Model::DataSource';
	Readonly my $ROUNDS     => 40;
	Readonly my $FD_SLACK   => 0;
	Readonly my $ROWS_TEXT  => "id,v\n1,one\n2,two\n";
	Readonly my $LATER_TEXT => "id,v\n9,nine\n";
	Readonly my $TMP_PREFIX => 'newdir';

	my $fds = sub {
		return undef unless -d '/proc/self/fd';
		opendir my $dh, '/proc/self/fd' or return undef;
		my $n = grep { !/\A\.\.?\z/ } readdir $dh;
		return $n - 1;	# the handle opendir itself holds
	};
	my $gz = sub {
		my ($dir, $name, $text) = @_;
		IO::Compress::Gzip::gzip(\$text => "$dir/$name") or BAIL_OUT 'gzip';
	};

	# Section 39: $tmp is D at newdir, U as the home of the copy, and K when the
	# object goes (success) or when the unzip croaks (failure): never both missing
	# and never left behind.
	subtest 'gzip: the unzipped copy lives exactly as long as its source object' => sub {
		my $dir = tempdir(CLEANUP => 1);
		$gz->($dir, 'dfok.csv.gz', $ROWS_TEXT);
		my $src = $DS->new(directory => $dir, table => 'dfok');
		my $copy = $src->{_gz_tmpdir};
		ok defined $copy && -d "$copy", 'a folder holds the copy while the object lives';
		diag "copy folder: $copy" if $ENV{TEST_VERBOSE};
		is scalar @{ $src->fetch_all }, 2, 'and the rows come from it';
		my $name = "$copy";
		undef $src;
		undef $copy;
		ok !-e $name, 'the folder is gone once the object is';
	};

	subtest 'gzip: the copy is a snapshot, so the file changing or going afterwards cannot tear a read' => sub {
		my $dir = tempdir(CLEANUP => 1);
		$gz->($dir, 'dfsnap.csv.gz', $ROWS_TEXT);
		my $src = $DS->new(directory => $dir, table => 'dfsnap');
		# The check (the archive exists, is unzipped) is done; now the original changes.
		$gz->($dir, 'dfsnap.csv.gz', $LATER_TEXT);
		is_deeply [ sort map { $_->{id} } @{ $src->fetch_all } ], [ 1, 2 ], 'rewritten after opening: this object still reads what it unzipped';
		unlink "$dir/dfsnap.csv.gz";
		is scalar @{ $src->fetch_all }, 2, 'deleted after opening: the rows are still there';
		$gz->($dir, 'dfsnap3.csv.gz', $LATER_TEXT);
		my $other = $DS->new(directory => $dir, table => 'dfsnap3');
		is $other->fetch_all->[0]{id}, 9, 'a second object over another archive is unaffected';
		is scalar @{ $src->fetch_all }, 2, 'and the first is unaffected by it';
	};

	subtest 'gzip: every failure path leaves no folder and no handle behind' => sub {
		my $dir = tempdir(CLEANUP => 1);
		$gz->($dir, 'dfbad.csv.gz', $ROWS_TEXT);
		open my $z, '>', "$dir/dfempty.csv.gz" or BAIL_OUT $!; close $z;
		Mojo::File->new($dir, 'dftext.csv.gz')->spew("plain\n");
		my $bytes = Mojo::File->new("$dir/dfbad.csv.gz")->slurp;
		Mojo::File->new($dir, 'dfcrc.csv.gz')->spew(substr($bytes, 0, -8) . "\xff\xff\xff\xff" . substr($bytes, -4));
		$gz->($dir, 'dfbig.csv.gz', "id\n" . join('', map { "$_\n" } 1 .. 400_000));

		# Remember each folder newdir makes, calling the real one.
		my @made;
		my $orig = \&File::Temp::newdir;
		my $guard = Test::Mockingbird::mock_scoped('File::Temp::newdir', sub { my $d = $orig->(@_); push @made, "$d"; return $d });

		my $before = $fds->();
		for my $round (1 .. 3) {
			for my $t (qw(dfempty dftext dfcrc)) {
				dies_ok { $DS->new(directory => $dir, table => $t)->fetch_all } "$t fails";
			}
			no warnings 'once';
			local $Database::BI::Model::DataSource::GZ_MAX_MIB = 1;
			dies_ok { $DS->new(directory => $dir, table => 'dfbig')->fetch_all } 'past the cap fails';
		}
		cmp_ok scalar(@made), '>=', 1, 'folders were made for the attempts' or diag 'no folders recorded';
		is scalar(grep { -e $_ } @made), 0, 'and every one has gone';
		SKIP: {
			skip 'no /proc/self/fd here', 1 unless defined $before;
			is $fds->(), $before + $FD_SLACK, 'no descriptor is left open';
		}
	};

	subtest 'gzip: many open-use-close rounds do not leak a descriptor' => sub {
		my $dir = tempdir(CLEANUP => 1);
		$gz->($dir, 'dfloop.csv.gz', $ROWS_TEXT);
		SKIP: {
			skip 'no /proc/self/fd here', 2 unless defined $fds->();
			$DS->new(directory => $dir, table => 'dfloop')->fetch_all;	# warm up lazy loads
			my $before = $fds->();
			for (1 .. $ROUNDS) {
				my $s = $DS->new(directory => $dir, table => 'dfloop');
				$s->fetch_all;
			}
			is $fds->(), $before, "$ROUNDS opens leave the descriptor count where it was";
			my @held = map { $DS->new(directory => $dir, table => 'dfloop') } 1 .. 5;
			$_->fetch_all for @held;
			@held = ();
			is $fds->(), $before, 'five held at once, then all released';
		}
	};

	# Section 40: the lock handle is D at open, U by flock, K by DESTROY.
	subtest 'store lock: the guard owns the handle, and DESTROY gives it back' => sub {
		my $dir  = tempdir(CLEANUP => 1);
		my $path = "$dir/store.json";
		my $c    = Database::BI::Controller::Dashboard->new(app => $t->app);
		my $lock = \&Database::BI::Controller::Dashboard::_store_lock;
		require Fcntl;
		my $probe = sub {
			open my $fh, '>>', "$path.lock" or return undef;
			my $got = flock($fh, Fcntl::LOCK_EX() | Fcntl::LOCK_NB()) ? 1 : 0;
			return $got;
		};

		is $probe->(), 1, 'free before anyone takes it';
		{
			my $guard = $lock->($c, $path);
			is $probe->(), 0, 'held while the guard lives';
			my $inner = $lock->($c, $path);
			isa_ok $inner, 'Database::BI::Controller::Dashboard::StoreLock', 'a nested request';
			undef $inner;
			is $probe->(), 0, 'the nested guard going does not release the outer lock';
		}
		is $probe->(), 1, 'released when the guard goes out of scope';

		SKIP: {
			skip 'no /proc/self/fd here', 1 unless defined $fds->();
			my $before = $fds->();
			$lock->($c, $path) for 1 .. $ROUNDS;
			is $fds->(), $before, "$ROUNDS take-and-release cycles leak no descriptor";
		}
		my $g = $lock->($c, undef);
		isa_ok $g, 'Database::BI::Controller::Dashboard::StoreLock', 'no path gives an empty guard, not undef';
		is $probe->(), 1, 'and that takes nothing';
	};

	subtest 'store lock: a lock file that cannot be made is logged, and the save goes ahead' => sub {
		my $dir = tempdir(CLEANUP => 1);
		SKIP: {
			skip 'cannot revoke create here', 4 unless can_revoke_create($dir);
			my $c = Database::BI::Controller::Dashboard->new(app => $t->app);
			my @logged;
			my $log_guard = Test::Mockingbird::mock_scoped('Mojo::Log::warn', sub { shift; push @logged, @_ });
			my $before = $fds->();
			with_revoked('create', $dir, sub {
				my $g = Database::BI::Controller::Dashboard::_store_lock($c, "$dir/s.json");
				isa_ok $g, 'Database::BI::Controller::Dashboard::StoreLock', 'a guard is still given';
				ok !exists $g->{fh}, 'but it holds no handle';
			});
			like "@logged", qr/Cannot open .*s\.json\.lock/, 'the refusal is logged';
			is $fds->(), $before, 'and no descriptor is left over' if defined $before;
		}
	};

	# Section 41: _write_json -- $fh/$tmp are D by tempfile and K on every exit;
	# the target is changed only by the final rename.
	subtest 'Alert::_write_json: the target changes only by rename, every failure removes the temporary' => sub {
		my $dir  = tempdir(CLEANUP => 1);
		my $path = "$dir/state.json";
		my $write = \&Database::BI::Alert::_write_json;
		my $names = sub { my ($d) = @_; opendir my $dh, $d or return (); return sort grep { !/\A\.\.?\z/ } readdir $dh };

		my ($ok, $why) = $write->($path, { n => 1 }, 'state');
		is $ok, 1, 'a write succeeds';
		is_deeply decode_json_file($path), { n => 1 }, 'and holds the data';
		is_deeply [ $names->($dir) ], ['state.json'], 'with no temporary left';

		# The target is a folder: rename fails after the temporary was written.
		mkdir "$dir/folder" or BAIL_OUT $!;
		my $before = $fds->();
		($ok, $why) = $write->("$dir/folder", { n => 2 }, 'state');
		is $ok, 0, 'a rename onto a folder fails';
		like $why, qr/cannot write state/, 'with a reason';
		is_deeply [ $names->($dir) ], [ 'folder', 'state.json' ], 'the temporary is removed';
		is $fds->(), $before, 'the handle is closed' if defined $before;
		is_deeply decode_json_file($path), { n => 1 }, 'the earlier file is untouched';

		# TOCTOU: the folder passes -d, then is removed before tempfile runs.
		my $victim = "$dir/vanishing";
		mkdir $victim or BAIL_OUT $!;
		my $orig = \&File::Temp::tempfile;
		my $guard = Test::Mockingbird::mock_scoped('Database::BI::Alert::tempfile', sub {
			rmdir $victim;	# the check has passed; now the folder goes
			return $orig->(@_);
		});
		($ok, $why) = $write->("$victim/state.json", { n => 3 }, 'state');
		is $ok, 0, 'a folder removed after the check is a failure, not a crash';
		like $why, qr/cannot write a state/, 'that names what could not be written';
		undef $guard;

		for my $bad (undef, '') {
			($ok, $why) = $write->($bad, {}, 'state');
			is $ok, 0, 'no path is refused' . (defined $bad ? ' (empty)' : ' (undef)');
		}
		SKIP: {
			skip 'cannot revoke create here', 3 unless can_revoke_create($dir);
			with_revoked('create', $dir, sub {
				($ok, $why) = $write->($path, { n => 4 }, 'state');
				is $ok, 0, 'a folder that cannot be added to is a failure';
			});
			is_deeply decode_json_file($path), { n => 1 }, 'the earlier file survives';
			is_deeply [ $names->($dir) ], [ 'folder', 'state.json' ], 'and nothing was made';
		}
	};

	# Section 42: the filter object's matcher is D once, U many; the rows are read only.
	subtest 'Filter: the matcher is made once, rows are only read, and globals are untouched' => sub {
		my @rows = map { { id => $_, v => "x$_" } } 1 .. 5;
		my $snapshot = [ map { { %$_ } } @rows ];
		my $f = Database::BI::Filter->parse('id:gt:2');
		ok !exists $f->{_matcher}, 'nothing is built at parse';
		my $kept = $f->apply(\@rows);
		my $made = $f->{_matcher};
		ok ref $made eq 'CODE', 'built by the first use';
		$f->apply(\@rows);
		$f->matches($rows[0]);
		is $f->{_matcher}, $made, 'and kept for every later use';
		is_deeply \@rows, $snapshot, 'the rows were only read';
		isnt $kept, \@rows, 'the result is a new array';
		is $kept->[0], $rows[2], 'holding the same row hashes, not copies';
		push @$kept, 'extra';
		is scalar(@rows), 5, 'changing the result does not change the input';
		returns_is($f->spec, { type => 'string' }, 'the spec is a string');
		is "$f", 'id:gt:2', 'and stringifies to it';

		my $other = Database::BI::Filter->parse('id:gt:2');
		isnt Scalar::Util::refaddr($other), Scalar::Util::refaddr($f), 'a second object of the same spec is its own';
		$other->apply(\@rows);
		isnt $other->{_matcher}, $f->{_matcher}, 'with its own matcher';

		local $_ = 'topic';
		local $@ = 'error text';
		$f->apply(\@rows);
		Database::BI::Filter::in_values('not json');
		is $_, 'topic', '$_ is as it was';
		is $@, 'error text', '$@ is as it was, even after a JSON read that failed';
	};

	# Section 43: two objects in one process, each with its own lifecycle.
	subtest 'two data sources and two stores in one process do not share state' => sub {
		my ($d1, $d2) = map { tempdir(CLEANUP => 1) } 1 .. 2;
		$gz->($d1, 'dfone.csv.gz', "k\nalpha\n");
		$gz->($d2, 'dftwo.csv.gz', "k\nbeta\n");
		my ($s1, $s2) = ($DS->new(directory => $d1, table => 'dfone'), $DS->new(directory => $d2, table => 'dftwo'));
		isnt "$s1->{_gz_tmpdir}", "$s2->{_gz_tmpdir}", 'each has a folder of its own';
		my $gone = "$s1->{_gz_tmpdir}";
		undef $s1;
		ok !-e $gone, 'one going removes its folder';
		is $s2->fetch_all->[0]{k}, 'beta', 'and the other still reads';
		ok -d "$s2->{_gz_tmpdir}", 'with its folder in place';

		my $c = Database::BI::Controller::Dashboard->new(app => $t->app);
		my ($p1, $p2) = map { tempdir(CLEANUP => 1) . '/s.json' } 1 .. 2;
		my $lock = \&Database::BI::Controller::Dashboard::_store_lock;
		my ($g1, $g2) = ($lock->($c, $p1), $lock->($c, $p2));
		ok exists $g1->{fh} && exists $g2->{fh}, 'two paths are locked at once';
		undef $g1;
		my $g3 = $lock->($c, $p1);
		ok exists $g3->{fh}, 'the first can be taken again while the second is held';
	};
}

sub decode_json_file {
	my ($file) = @_;
	return Mojo::JSON::decode_json(Mojo::File->new($file)->slurp);
}

done_testing;
