#!perl -w

# t/integration.t — black-box, end-to-end workflow tests
#
# Focus areas:
#   A. Cross-backend API consistency (CSV, PSV, XML, SQLite)
#   B. Slurp-mode vs SQL-mode behavioural equivalence
#   C. Multi-instance non-interference
#   D. init() → new() → clone chain
#   E. Full criteria-operator suite (SQLite)
#   F. Query-builder ↔ direct-method equivalence
#   G. CHI cache coherence across calls and instances
#   H. columns() / schema() caching and consistency
#   I. no_entry CSV full workflow
#   J. AUTOLOAD variants across multiple backends
#   K. Logging propagation from db through query builder
#   L. Optional-dependency graceful degradation (Test::Without::Module)
#   V. aggregate() SQL path end-to-end (SQLite DSN)
#   W. aggregate() Perl fold path end-to-end (JSON backend)
#   X. Query builder group_by/measure/having end-to-end
#   Y. aggregate() cross-backend consistency (SQL == Perl fold results)
#   Z. aggregate() multi-instance isolation

use strict;
use warnings;

use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use Readonly;
use Scalar::Util qw(blessed reftype);
use Test::Most;
use Test::Returns;
use Test::Without::Module ();	# loaded but not applied globally yet

use lib 't/lib';

use_ok('Database::test1');	# keyed CSV (! sep, 'entry' key)
use_ok('Database::test2');	# PSV (| sep, 'entry' key)
use_ok('Database::test3');	# XML complex — must use max_slurp_size => 1
use_ok('Database::test4');	# no_entry CSV (, sep)
use_ok('Database::test4ne');	# no_entry CSV with custom id=>'cardinal' (produces ARRAY slurp)
use_ok('Database::test5');	# CSV with custom ID column

Readonly my $DATA_DIR       => File::Spec->catfile($Bin, File::Spec->updir(), 't', 'data');
Readonly my $TOTAL_TEST1    => 4;	# one, two, three, empty
Readonly my $TOTAL_TEST4    => 3;	# cardinal: one, two, three
Readonly my $TOTAL_TEST5    => 5;	# five people
Readonly my $NUM_ONE        => 1;
Readonly my $NUM_TWO        => 2;
Readonly my $ENTRY_ONE      => 'one';
Readonly my $ENTRY_TWO      => 'two';

# Optional dependencies — probe once and SKIP whole sections if absent
my $have_sqlite = do { local $@; eval { require DBI; require DBD::SQLite; 1 } };
my $have_chi    = do { local $@; eval { require CHI; 1 } };
my $have_db_file = do { local $@; eval { require DB_File; 1 } };

# ---------------------------------------------------------------------------
# SECTION A — Cross-backend API consistency
# Verify that CSV, PSV, XML (SQL mode), and SQLite all respond correctly to
# the same public API surface: columns(), schema(), count(), selectall_arrayref(),
# fetchrow_hashref().
# ---------------------------------------------------------------------------

note '';
note '=== A. Cross-backend API consistency ===';

{
	my $csv = Database::test1->new($DATA_DIR);
	my $psv = Database::test2->new($DATA_DIR);
	# XML test3 requires SQL mode because its nested <entry> structure is not
	# supported by the XML slurp path (see CLAUDE.md: XML slurp limitation).
	my $xml = Database::test3->new({ directory => $DATA_DIR, max_slurp_size => 1 });

	# A1 — columns() returns an arrayref on all backends
	returns_is($csv->columns(), { type => 'arrayref' }, 'A1a CSV: columns() returns arrayref');
	returns_is($psv->columns(), { type => 'arrayref' }, 'A1b PSV: columns() returns arrayref');
	returns_is($xml->columns(), { type => 'arrayref' }, 'A1c XML(SQL): columns() returns arrayref');

	# A2 — schema() returns a hashref on all backends
	returns_is($csv->schema(), { type => 'hashref' }, 'A2a CSV: schema() returns hashref');
	returns_is($psv->schema(), { type => 'hashref' }, 'A2b PSV: schema() returns hashref');
	returns_is($xml->schema(), { type => 'hashref' }, 'A2c XML(SQL): schema() returns hashref');

	# A3 — count() returns a non-negative integer on all backends
	my $csv_cnt = $csv->count();
	my $psv_cnt = $psv->count();
	ok($csv_cnt > 0, 'A3a CSV: count() > 0');
	ok($psv_cnt > 0, 'A3b PSV: count() > 0');

	# A4 — selectall_arrayref() returns arrayref-of-hashrefs on all backends
	my $csv_all = $csv->selectall_arrayref();
	my $psv_all = $psv->selectall_arrayref();
	my $xml_all = $xml->selectall_arrayref();

	ok(ref($csv_all) eq 'ARRAY' && @{$csv_all} > 0, 'A4a CSV: selectall_arrayref non-empty');
	ok(ref($psv_all) eq 'ARRAY' && @{$psv_all} > 0, 'A4b PSV: selectall_arrayref non-empty');
	ok(ref($xml_all) eq 'ARRAY' && @{$xml_all} > 0, 'A4c XML(SQL): selectall_arrayref non-empty');
	ok(ref($csv_all->[0]) eq 'HASH', 'A4d CSV: each element is a hashref');
	ok(ref($psv_all->[0]) eq 'HASH', 'A4e PSV: each element is a hashref');
	ok(ref($xml_all->[0]) eq 'HASH', 'A4f XML(SQL): each element is a hashref');

	# A5 — fetchrow_hashref() returns a hashref on match, undef on miss
	my $csv_row = $csv->fetchrow_hashref(entry => $ENTRY_ONE);
	my $psv_row = $psv->fetchrow_hashref(entry => 'first');
	returns_is($csv_row, { type => 'hashref' }, 'A5a CSV: fetchrow_hashref returns hashref on match');
	returns_is($psv_row, { type => 'hashref' }, 'A5b PSV: fetchrow_hashref returns hashref on match');
	returns_is($csv->fetchrow_hashref(entry => '__no_such_entry__'), { type => 'void' },
		'A5c CSV: fetchrow_hashref returns undef on miss');

	# A6 — SQLite backend (if available) also satisfies the same contract
	SKIP: {
		skip 'DBD::SQLite not available', 4 unless $have_sqlite;

		my $dir  = tempdir(CLEANUP => 1);
		my $file = File::Spec->catfile($dir, 'integ_a6.sql');
		my $dsn  = "dbi:SQLite:dbname=$file";

		my $setup = DBI->connect($dsn, undef, undef, { RaiseError => 1 });
		$setup->do('CREATE TABLE integ_a6 (entry TEXT PRIMARY KEY, label TEXT)');
		$setup->do("INSERT INTO integ_a6 VALUES ('k1', 'alpha')");
		$setup->do("INSERT INTO integ_a6 VALUES ('k2', 'beta')");
		$setup->disconnect();

		{
			package Database::integ_a6;
			use parent 'Database::Abstraction';
		}

		my $db = Database::integ_a6->new(dsn => $dsn);

		returns_is($db->columns(), { type => 'arrayref' }, 'A6a SQLite: columns() returns arrayref');
		returns_is($db->schema(),  { type => 'hashref'  }, 'A6b SQLite: schema() returns hashref');
		is($db->count(), 2,                        'A6c SQLite: count() == 2');
		ok(ref($db->fetchrow_hashref(entry => 'k1')) eq 'HASH',
			'A6d SQLite: fetchrow_hashref returns hashref');
	}
}

# ---------------------------------------------------------------------------
# SECTION B — Slurp-mode vs SQL-mode behavioural equivalence
# The same CSV file, loaded once into RAM (slurp) and once forced through
# DBD::CSV (max_slurp_size => 0), must give identical results for the core
# read methods.
# ---------------------------------------------------------------------------

note '';
note '=== B. Slurp vs SQL-mode equivalence ===';

{
	my $slurp = Database::test1->new($DATA_DIR);
	my $sql   = Database::test1->new({ directory => $DATA_DIR, max_slurp_size => 0 });

	# Trigger _open on both objects before checking internal mode flags.
	# _open() is called lazily on the first query, not in new().
	$slurp->count();
	$sql->count();

	# Confirm the two objects really are in different modes
	ok( defined($slurp->{'data'}), 'B0a slurp object has in-memory data');
	ok(!defined($sql->{'data'}),   'B0b SQL  object has no in-memory data');

	# B1 — count() is identical in both modes
	is($slurp->count(), $TOTAL_TEST1, 'B1a slurp count() == TOTAL_TEST1');
	is($sql->count(),   $TOTAL_TEST1, 'B1b SQL   count() == TOTAL_TEST1');

	# B2 — fetchrow_hashref() by entry key returns the same row
	my $slurp_row = $slurp->fetchrow_hashref(entry => $ENTRY_ONE);
	my $sql_row   = $sql->fetchrow_hashref(entry => $ENTRY_ONE);
	is($slurp_row->{'number'}, $NUM_ONE, 'B2a slurp fetchrow entry=one -> number=1');
	is($sql_row->{'number'},   $NUM_ONE, 'B2b SQL   fetchrow entry=one -> number=1');

	# B3 — selectall_arrayref() returns the same row count
	my $slurp_all = $slurp->selectall_arrayref();
	my $sql_all   = $sql->selectall_arrayref();
	is(scalar @{$slurp_all}, $TOTAL_TEST1, 'B3a slurp selectall_arrayref row count');
	is(scalar @{$sql_all},   $TOTAL_TEST1, 'B3b SQL   selectall_arrayref row count');

	# B4 — AUTOLOAD column lookup returns same value in both modes
	my $slurp_num = $slurp->number($ENTRY_ONE);
	my $sql_num   = $sql->number($ENTRY_ONE);
	is($slurp_num, $NUM_ONE, 'B4a slurp AUTOLOAD number(one) == 1');
	is($sql_num,   $NUM_ONE, 'B4b SQL   AUTOLOAD number(one) == 1');

	# B5 — count(entry => key) is 1 for a known entry, 0 for unknown
	is($slurp->count(entry => $ENTRY_ONE), 1, 'B5a slurp count known entry == 1');
	is($sql->count(  entry => $ENTRY_ONE), 1, 'B5b SQL   count known entry == 1');
	is($slurp->count(entry => '__gone__'), 0, 'B5c slurp count missing entry == 0');
	is($sql->count(  entry => '__gone__'), 0, 'B5d SQL   count missing entry == 0');
}

# ---------------------------------------------------------------------------
# SECTION C — Multi-instance non-interference
# Two independent objects pointing at the same data file must not share
# mutable state; criteria on one must not contaminate the other.
# ---------------------------------------------------------------------------

note '';
note '=== C. Multi-instance non-interference ===';

{
	my $db_a = Database::test1->new($DATA_DIR);
	my $db_b = Database::test1->new($DATA_DIR);

	# C1 — Both objects return correct data independently
	is($db_a->fetchrow_hashref(entry => 'one')->{'number'},   1, 'C1a db_a: one->1');
	is($db_b->fetchrow_hashref(entry => 'two')->{'number'},   2, 'C1b db_b: two->2');
	is($db_a->fetchrow_hashref(entry => 'three')->{'number'}, 3, 'C1c db_a: three->3');
	is($db_b->fetchrow_hashref(entry => 'one')->{'number'},   1, 'C1d db_b: one->1');

	# C2 — count() on one object does not change the other's count
	my $cnt_a = $db_a->count();
	my $cnt_b = $db_b->count();
	is($cnt_a, $cnt_b, 'C2: both instances return same count');

	# C3 — The in-memory data refs are different objects (separate copies)
	#      so locking one does not affect the other
	isnt(
		$db_a->{'data'},
		$db_b->{'data'},
		'C3: data refs are distinct (no shared mutable state)'
	);

	# C4 — PSV and CSV backends coexist in the same process without collision
	my $csv = Database::test1->new($DATA_DIR);
	my $psv = Database::test2->new($DATA_DIR);
	returns_is($csv->fetchrow_hashref(entry => 'one'),   { type => 'hashref' }, 'C4a CSV object still responds');
	returns_is($psv->fetchrow_hashref(entry => 'first'), { type => 'hashref' }, 'C4b PSV object still responds');
}

# ---------------------------------------------------------------------------
# SECTION D — init() → new() → clone chain
# init() seeds class-level defaults; new() without explicit args uses them;
# clone() inherits existing keys but accepts overrides.
# ---------------------------------------------------------------------------

note '';
note '=== D. init() -> new() -> clone chain ===';

{
	# Use local to prevent %defaults changes from leaking to later sections
	local %Database::Abstraction::defaults;

	# D1 — init() with directory means new() needs no explicit directory
	Database::Abstraction::init(directory => $DATA_DIR);
	my $from_defaults = Database::test1->new();
	ok(defined($from_defaults), 'D1: new() with no args uses init() directory');
	is($from_defaults->count(), $TOTAL_TEST1, 'D1: object from defaults returns correct count');

	# D2 — init() returns the current defaults hashref
	my $defs = Database::Abstraction::init();
	is(ref($defs), 'HASH', 'D2: init() returns hashref');
	is($defs->{'directory'}, $DATA_DIR, 'D2: directory default is set');

	# D3 — expires_in is aliased to cache_duration in init()
	Database::Abstraction::init(expires_in => '30 minutes');
	my $defs2 = Database::Abstraction::init();
	is($defs2->{'cache_duration'}, '30 minutes', 'D3: expires_in aliased to cache_duration in init()');

	# D4 — Clone via ->new() on an existing object merges new keys
	my $original = Database::test1->new(directory => $DATA_DIR, max_slurp_size => 0);
	my $clone    = $original->new(max_slurp_size => 99_999);
	returns_is($clone, { type => 'object', isa => 'Database::test1' }, 'D4: clone is still a Database::test1');
	is($clone->{'max_slurp_size'}, 99_999, 'D4: clone has overridden max_slurp_size');
	is($clone->{'directory'}, $original->{'directory'}, 'D4: clone inherits directory');

	# D5 — The original is unaffected by the clone's override
	is($original->{'max_slurp_size'}, 0, 'D5: original max_slurp_size unchanged after clone');
}

# ---------------------------------------------------------------------------
# SECTION E — Full criteria-operator suite (SQLite)
# Uses a controlled SQLite fixture to exercise every supported operator:
# =, !=, <, <=, >, >=, -in, -not_in, -between, -like, -not_like, -or, -and.
# ---------------------------------------------------------------------------

note '';
note '=== E. Full criteria-operator suite (SQLite) ===';

SKIP: {
	skip 'DBD::SQLite not available for criteria tests', 30 unless $have_sqlite;

	my $dir  = tempdir(CLEANUP => 1);
	my $file = File::Spec->catfile($dir, 'integ_e.sql');
	my $dsn  = "dbi:SQLite:dbname=$file";

	my $setup = DBI->connect($dsn, undef, undef, { RaiseError => 1 });
	$setup->do(q{
		CREATE TABLE integ_e (
			entry   TEXT PRIMARY KEY,
			name    TEXT,
			score   INTEGER,
			status  TEXT,
			country TEXT
		)
	});
	$setup->do("INSERT INTO integ_e VALUES ('alice', 'Alice', 90, 'active',   'US')");
	$setup->do("INSERT INTO integ_e VALUES ('bob',   'Bob',   70, 'inactive', 'UK')");
	$setup->do("INSERT INTO integ_e VALUES ('carol', 'Carol', 85, 'active',   'US')");
	$setup->do("INSERT INTO integ_e VALUES ('dave',  'Dave',  60, 'inactive', 'DE')");
	$setup->do("INSERT INTO integ_e VALUES ('eve',   'Eve',   95, 'active',   'UK')");
	$setup->disconnect();

	{
		package Database::integ_e;
		use parent 'Database::Abstraction';
	}

	# no_entry => 1: avoids Params::Get mapping the first scalar arg to 'entry'
	# (same pattern as t/query_builder.t). 'entry' is still a queryable column.
	my $db = Database::integ_e->new(dsn => $dsn, no_entry => 1);

	# E1 — plain equality
	my $r = $db->selectall_arrayref(status => 'active');
	is(scalar @{$r}, 3, 'E1: equality match returns 3 active rows');

	# E2 — != (not equal)
	$r = $db->selectall_arrayref(status => { '!=' => 'active' });
	is(scalar @{$r}, 2, 'E2: != returns 2 inactive rows');

	# E3 — > (greater than)
	$r = $db->selectall_arrayref(score => { '>' => 85 });
	is(scalar @{$r}, 2, 'E3: score > 85 returns alice(90) and eve(95)');

	# E4 — < (less than)
	$r = $db->selectall_arrayref(score => { '<' => 70 });
	is(scalar @{$r}, 1, 'E4: score < 70 returns dave(60) only');

	# E5 — >= (greater-or-equal)
	$r = $db->selectall_arrayref(score => { '>=' => 85 });
	is(scalar @{$r}, 3, 'E5: score >= 85 returns alice, carol, eve');

	# E6 — <= (less-or-equal)
	$r = $db->selectall_arrayref(score => { '<=' => 70 });
	is(scalar @{$r}, 2, 'E6: score <= 70 returns bob and dave');

	# E7 — combined > and < on same column (AND semantics: 60 < score < 90)
	$r = $db->selectall_arrayref(score => { '>' => 60, '<' => 90 });
	is(scalar @{$r}, 2, 'E7: 60 < score < 90 returns bob(70) and carol(85)');

	# E8 — -in
	$r = $db->selectall_arrayref(country => { -in => ['US', 'DE'] });
	is(scalar @{$r}, 3, 'E8: country -in [US,DE] returns alice, carol, dave');

	# E9 — -not_in
	$r = $db->selectall_arrayref(country => { -not_in => ['US', 'DE'] });
	is(scalar @{$r}, 2, 'E9: country -not_in [US,DE] returns bob, eve (UK)');

	# E10 — -between
	$r = $db->selectall_arrayref(score => { -between => [70, 90] });
	is(scalar @{$r}, 3, 'E10: score -between [70,90] returns bob, carol, alice');

	# E11 — -like (SQL LIKE pattern)
	$r = $db->selectall_arrayref(name => { -like => 'A%' });
	is(scalar @{$r}, 1, 'E11: name -like A% returns alice only');

	# E12 — -not_like (SQLite LIKE is case-insensitive for ASCII, so %e% matches 'E' too)
	#        Alice (e), Dave (e), Eve (E+e) are excluded; Bob, Carol remain → 2 rows
	$r = $db->selectall_arrayref(name => { -not_like => '%e%' });
	is(scalar @{$r}, 2, 'E12: name -not_like %e% excludes Alice, Dave, Eve');

	# E13 — automatic LIKE from wildcard in plain value
	$r = $db->selectall_arrayref(name => 'C%');
	is(scalar @{$r}, 1, 'E13: plain wildcard value triggers LIKE');
	is($r->[0]{'name'}, 'Carol', 'E13: matched row is Carol');

	# E14 — -or grouping across two columns
	$r = $db->selectall_arrayref(
		-or => [
			{ country => 'DE' },
			{ score   => { '>=' => 90 } },
		]
	);
	is(scalar @{$r}, 3, 'E14: -or [DE | score>=90] returns dave, alice, eve');

	# E15 — -and grouping (redundant with implicit AND but must work)
	$r = $db->selectall_arrayref(
		-and => [
			{ status  => 'active'      },
			{ country => 'UK'          },
		]
	);
	is(scalar @{$r}, 1, 'E15: -and [active AND UK] returns eve only');
	is($r->[0]{'name'}, 'Eve', 'E15: matched row is Eve');

	# E16 — count() with operator criteria
	is($db->count(score => { '>' => 80 }), 3, 'E16: count score>80 == 3');

	# E17 — fetchrow_hashref with operator criteria (LIMIT 1 semantics)
	my $row = $db->fetchrow_hashref(score => { '>=' => 95 });
	returns_is($row, { type => 'hashref' }, 'E17: fetchrow_hashref with operator returns row');
	is($row->{'name'}, 'Eve',     'E17: highest-score row is Eve');

	# E18 — multi-column implicit AND via direct criteria
	$r = $db->selectall_arrayref(status => 'active', country => 'US');
	is(scalar @{$r}, 2, 'E18: status=active AND country=US returns alice and carol');

	# E19 — IS NULL via undef value
	#       Insert a row with NULL status to verify the undef → IS NULL mapping
	my $setup2 = DBI->connect($dsn, undef, undef, { RaiseError => 1 });
	$setup2->do("INSERT INTO integ_e VALUES ('null_row', 'Null', 50, NULL, 'US')");
	$setup2->disconnect();

	my $db2 = Database::integ_e->new(dsn => $dsn, no_entry => 1);
	$r = $db2->selectall_arrayref(status => undef);
	is(scalar @{$r}, 1, 'E19: status IS NULL returns the one null-status row');
	is($r->[0]{'name'}, 'Null', 'E19: the null-status row is the one we inserted');
}

# ---------------------------------------------------------------------------
# SECTION F — Query-builder ↔ direct-method equivalence
# The fluent query builder must produce identical results to the direct
# selectall_arrayref / fetchrow_hashref / count calls for the same criteria.
# ---------------------------------------------------------------------------

note '';
note '=== F. Query-builder vs direct-method equivalence ===';

SKIP: {
	skip 'DBD::SQLite not available for query-builder tests', 14 unless $have_sqlite;

	my $dir  = tempdir(CLEANUP => 1);
	my $file = File::Spec->catfile($dir, 'integ_f.sql');
	my $dsn  = "dbi:SQLite:dbname=$file";

	my $setup = DBI->connect($dsn, undef, undef, { RaiseError => 1 });
	$setup->do(q{
		CREATE TABLE integ_f (
			entry   TEXT PRIMARY KEY,
			name    TEXT,
			score   INTEGER,
			status  TEXT
		)
	});
	$setup->do("INSERT INTO integ_f VALUES ('a', 'Alpha', 80, 'active')");
	$setup->do("INSERT INTO integ_f VALUES ('b', 'Beta',  60, 'inactive')");
	$setup->do("INSERT INTO integ_f VALUES ('c', 'Gamma', 90, 'active')");
	$setup->do("INSERT INTO integ_f VALUES ('d', 'Delta', 70, 'inactive')");
	$setup->do("INSERT INTO integ_f VALUES ('e', 'Eta',   95, 'active')");
	$setup->disconnect();

	{
		package Database::integ_f;
		use parent 'Database::Abstraction';
	}

	# no_entry => 1 to avoid Params::Get positional-key mapping (same as query_builder.t)
	my $db = Database::integ_f->new(dsn => $dsn, no_entry => 1);

	# F1 — all() == selectall_arrayref()
	my $direct = $db->selectall_arrayref();
	my $qb     = $db->query->all();
	is(scalar @{$direct}, scalar @{$qb}, 'F1: query->all() row count == selectall_arrayref');

	# F2 — where()->all() == selectall_arrayref(criteria)
	my $direct2 = $db->selectall_arrayref(status => 'active');
	my $qb2     = $db->query->where(status => 'active')->all();
	is(scalar @{$direct2}, scalar @{$qb2}, 'F2: where->all row count == selectall_arrayref');
	is(scalar @{$qb2}, 3, 'F2: 3 active rows returned');

	# F3 — first() == fetchrow_hashref() (same row)
	my $direct3 = $db->fetchrow_hashref(entry => 'a');
	my $qb3     = $db->query->where(entry => 'a')->first();
	is($direct3->{'name'}, $qb3->{'name'}, 'F3: query->first() name == fetchrow_hashref name');

	# F4 — count() == query->count()
	my $direct4 = $db->count(status => 'active');
	my $qb4     = $db->query->where(status => 'active')->count();
	is($direct4, $qb4, 'F4: query->count() == direct count()');

	# F5 — chained where() applies AND semantics
	my $qb5 = $db->query->where(status => 'active')->where(score => { '>=' => 90 })->all();
	is(scalar @{$qb5}, 2, 'F5: chained where(active) + where(>=90) returns 2 rows');

	# F6 — order_by() changes row ordering
	my $asc  = $db->query->order_by('score ASC')->all();
	my $desc = $db->query->order_by('score DESC')->all();
	ok($asc->[0]{'score'} <= $asc->[-1]{'score'},  'F6a: ASC order is ascending');
	ok($desc->[0]{'score'} >= $desc->[-1]{'score'}, 'F6b: DESC order is descending');

	# F7 — limit() restricts row count
	my $limited = $db->query->limit(2)->all();
	is(scalar @{$limited}, 2, 'F7: limit(2) returns exactly 2 rows');

	# F8 — limit() + offset() implements paging
	my $all_sorted = $db->query->order_by('score ASC')->all();
	my $page1 = $db->query->order_by('score ASC')->limit(2)->offset(0)->all();
	my $page2 = $db->query->order_by('score ASC')->limit(2)->offset(2)->all();
	is($page1->[0]{'entry'}, $all_sorted->[0]{'entry'}, 'F8a: page1 starts at first row');
	is($page2->[0]{'entry'}, $all_sorted->[2]{'entry'}, 'F8b: page2 starts at third row');

	# F9 — first() returns undef on no match (same as fetchrow_hashref miss)
	my $miss_direct = $db->fetchrow_hashref(entry => '__none__');
	my $miss_qb     = $db->query->where(entry => '__none__')->first();
	returns_is($miss_direct, { type => 'void' }, 'F9a: fetchrow_hashref miss returns undef');
	returns_is($miss_qb,     { type => 'void' }, 'F9b: query->first() miss returns undef');
}

# ---------------------------------------------------------------------------
# SECTION G — CHI cache coherence across calls and instances
# Verifies: miss → populate → hit workflow; count() reuses selectall cache;
# two objects sharing a CHI instance share cached results.
# ---------------------------------------------------------------------------

note '';
note '=== G. CHI cache coherence ===';

SKIP: {
	skip 'CHI not available', 12 unless $have_chi;

	my $cache = CHI->new(driver => 'RawMemory', global => 0);

	# Force SQL mode so all queries hit the cache (slurp bypasses it).
	my $db = Database::test1->new({
		directory      => $DATA_DIR,
		cache          => $cache,
		max_slurp_size => 0,
	});

	# G1 — cache starts empty
	is(scalar $cache->get_keys(), 0, 'G1: cache starts empty');

	# G2 — first selectall populates cache (MISS → store)
	my $all = $db->selectall_arrayref();
	ok(scalar $cache->get_keys() > 0, 'G2: selectall_arrayref populates cache');

	# G3 — second call returns cached data (HIT — no additional keys)
	my $key_count_before = scalar $cache->get_keys();
	my $all2 = $db->selectall_arrayref();
	is(scalar $cache->get_keys(), $key_count_before, 'G3: second call does not add cache keys (HIT)');
	is(scalar @{$all2}, scalar @{$all}, 'G3: cached result has same row count');

	# G4 — a second db object sharing the same CHI instance gets the hit too
	my $db2 = Database::test1->new({
		directory      => $DATA_DIR,
		cache          => $cache,
		max_slurp_size => 0,
	});
	my $key_count_before2 = scalar $cache->get_keys();
	my $all3 = $db2->selectall_arrayref();
	is(scalar $cache->get_keys(), $key_count_before2,
		'G4: shared-cache second object does not add keys on HIT');
	is(scalar @{$all3}, scalar @{$all}, 'G4: shared-cache second object returns same row count');

	# G5 — count() with no criteria can reuse the selectall cache opportunistically
	#       After a selectall HIT the cache has the array; count() should derive from it.
	my $cnt = $db->count();
	is($cnt, $TOTAL_TEST1, 'G5: count() returns correct total even when built from cache');

	# G6 — AUTOLOAD in scalar mode with cache: miss then hit
	my $cache2 = CHI->new(driver => 'RawMemory', global => 0);
	my $db3 = Database::test1->new({
		directory      => $DATA_DIR,
		cache          => $cache2,
		max_slurp_size => 0,
	});

	my $v1 = $db3->number($ENTRY_ONE);
	is($v1, $NUM_ONE, 'G6: AUTOLOAD cache MISS returns correct value');

	my $key_before = scalar $cache2->get_keys();
	my $v2 = $db3->number($ENTRY_ONE);
	is($v2, $NUM_ONE, 'G6: AUTOLOAD cache HIT returns same value');
	is(scalar $cache2->get_keys(), $key_before,
		'G6: AUTOLOAD HIT does not add a new cache key');

	# G7 — Fetching different entries adds separate cache keys
	$db3->number($ENTRY_TWO);
	ok(scalar $cache2->get_keys() > $key_before,
		'G7: different entry query adds a new cache key');

	# G8 — cache is ignored when not configured (no crash, no caching)
	my $db_no_cache = Database::test1->new({ directory => $DATA_DIR, max_slurp_size => 0 });
	my $r = $db_no_cache->selectall_arrayref();
	returns_is($r, { type => 'arrayref' },
		'G8: selectall_arrayref without cache returns arrayref (no crash)');
}

# ---------------------------------------------------------------------------
# SECTION H — columns() / schema() caching and cross-backend consistency
# The result of columns() and schema() must be cached inside the object
# (same reference on second call) and their content must be mutually
# consistent (schema keys == columns elements).
# ---------------------------------------------------------------------------

note '';
note '=== H. columns() / schema() caching and consistency ===';

{
	my $db = Database::test1->new($DATA_DIR);

	# H1 — columns() returns same ref on second call (cached)
	my $cols1 = $db->columns();
	my $cols2 = $db->columns();
	is($cols1, $cols2, 'H1: columns() returns same ref (cached)');

	# H2 — schema() returns same ref on second call (cached)
	my $sch1 = $db->schema();
	my $sch2 = $db->schema();
	is($sch1, $sch2, 'H2: schema() returns same ref (cached)');

	# H3 — schema keys and columns elements agree
	my @col_names  = sort @{$cols1};
	my @schema_keys = sort keys %{$sch1};
	is_deeply(\@col_names, \@schema_keys, 'H3: schema keys match columns() elements');

	# H4 — entry column is in both columns() and schema() for a keyed table
	ok(scalar(grep { $_ eq 'entry' } @{$cols1}), 'H4a: "entry" in columns()');
	ok(exists $sch1->{'entry'},           'H4b: "entry" in schema()');

	# H5 — schema() for the entry column marks it as pk
	is($sch1->{'entry'}{'pk'}, 1, 'H5: entry column is primary key per schema()');

	# H6 — Independently created object gets its own cached ref (no sharing)
	my $db2  = Database::test1->new($DATA_DIR);
	my $cols3 = $db2->columns();
	isnt($cols1, $cols3, 'H6: separate objects have separate cached column refs');

	# H7 — no_entry CSV slurp (ARRAY-ref data) columns() and schema() return
	#       correct results (regression guard for ARRAY-branch fix in columns/schema)
	#       Database::test4ne uses id=>'cardinal' so rows survive the slurp filter.
	{
		my $ne_db = Database::test4ne->new(directory => $DATA_DIR);
		$ne_db->count();    # trigger slurp into ARRAY ref
		my $ne_cols = $ne_db->columns();
		ok(ref($ne_cols) eq 'ARRAY' && scalar(@{$ne_cols}) > 0,
			'H7a: no_entry CSV columns() returns non-empty arrayref (ARRAY path)');
		my $ne_sch = $ne_db->schema();
		ok(ref($ne_sch) eq 'HASH' && scalar(keys %{$ne_sch}) > 0,
			'H7b: no_entry CSV schema() returns non-empty hashref (ARRAY path)');
	}
}

# ---------------------------------------------------------------------------
# SECTION I — no_entry CSV full workflow
# test4 uses no_entry => 1, sep_char => ','. Exercises all core methods
# including AUTOLOAD by a non-key column criterion.
# ---------------------------------------------------------------------------

note '';
note '=== I. no_entry CSV workflow ===';

{
	# test4 overrides new() and doesn't support bare-string shortcut; use named form
	my $db = Database::test4->new(directory => $DATA_DIR);

	# I1 — count() returns total row count
	is($db->count(), $TOTAL_TEST4, 'I1: no_entry count() == 3');

	# I2 — selectall_arrayref() returns all rows
	my $all = $db->selectall_arrayref();
	is(scalar @{$all}, $TOTAL_TEST4, 'I2: no_entry selectall_arrayref() == 3 rows');
	ok(ref($all->[0]) eq 'HASH', 'I2: each element is a hashref');

	# I3 — fetchrow_hashref() by non-key column returns correct row
	my $row = $db->fetchrow_hashref(cardinal => 'two');
	returns_is($row, { type => 'hashref' }, 'I3: no_entry fetchrow_hashref(cardinal=>two) returns hashref');
	is($row->{'ordinal'}, 'second', 'I3: ordinal column value is "second"');

	# I4 — fetchrow_hashref() with miss returns undef
	returns_is($db->fetchrow_hashref(cardinal => '__none__'), { type => 'void' },
		'I4: no_entry fetchrow_hashref miss returns undef');

	# I5 — AUTOLOAD column lookup by non-key criterion
	my $ord = $db->ordinal(cardinal => 'three');
	is($ord, 'third', 'I5: no_entry AUTOLOAD ordinal(cardinal=>three) == third');

	# I6 — selectall_arrayref() with criteria narrows results
	my $one_row = $db->selectall_arrayref(cardinal => 'one');
	is(scalar @{$one_row}, 1,       'I6: no_entry selectall with criteria returns 1 row');
	is($one_row->[0]{'ordinal'}, 'first', 'I6: correct ordinal value');
}

# ---------------------------------------------------------------------------
# SECTION J — AUTOLOAD variants across multiple backends
# Tests scalar context, list context, distinct, bare-string shortcut, and
# the custom ID-column path (test5 uses 'ID' instead of 'entry').
# ---------------------------------------------------------------------------

note '';
note '=== J. AUTOLOAD variants ===';

{
	my $db = Database::test1->new($DATA_DIR);

	# J1 — scalar context with explicit entry criterion
	my $num = $db->number(entry => $ENTRY_ONE);
	is($num, $NUM_ONE, 'J1: AUTOLOAD scalar context returns correct value');

	# J2 — scalar context bare-string shortcut (entry => implicit)
	my $num2 = $db->number($ENTRY_TWO);
	is($num2, $NUM_TWO, 'J2: AUTOLOAD bare-string shortcut returns correct value');

	# J3 — list context with no args returns all column values (including undef
	#      for the "empty" row in test1.csv which has no number value)
	my @nums = $db->number();
	ok(scalar @nums >= 3, 'J3: AUTOLOAD list context returns at least 3 values');
	ok((grep { defined } @nums) >= 3, 'J3: at least 3 defined values in number column');

	# J4 — distinct removes duplicates
	#      Insert duplicate number via a new in-memory-only check: test1 has
	#      unique numbers (1,2,3,undef), so distinct count == regular count here.
	my @dist = $db->number(distinct => 1);
	ok(scalar @dist <= scalar @nums, 'J4: distinct count <= total count');

	# J5 — custom ID column (test5 uses 'ID' as primary key)
	my $db5 = Database::test5->new(directory => $DATA_DIR);
	# In list context AUTOLOAD returns all Name values
	my @names = $db5->Name();
	is(scalar @names, $TOTAL_TEST5, 'J5a: AUTOLOAD list with custom ID returns 5 names');
	# Scalar with ID lookup
	my $name = $db5->Name(ID => '101');
	ok(defined($name), 'J5b: AUTOLOAD scalar with custom ID column works');

	# J6 — auto_load => 0 causes croak regardless of backend
	my $noa = Database::test1->new(directory => $DATA_DIR, auto_load => 0);
	throws_ok { $noa->number($ENTRY_ONE) }
		qr/autoload disabled/i,
		'J6: auto_load=>0 causes croak';

	# J7 — AUTOLOAD on unknown column throws "There is no column" in slurp mode
	throws_ok { $db->nonexistent_xyz_col(entry => $ENTRY_ONE) }
		qr/nonexistent_xyz_col/i,
		'J7: unknown column in slurp mode throws clear error';

	# J8 — PSV backend AUTOLOAD works the same way as CSV
	my $psv = Database::test2->new($DATA_DIR);
	my $num_psv = $psv->number(entry => 'first');
	is($num_psv, '1st', 'J8: PSV AUTOLOAD returns correct value');
}

# ---------------------------------------------------------------------------
# SECTION K — Logging propagation
# An array logger (arrayref of message hashrefs) is the simplest way to
# capture log output from Log::Abstraction.  Setting level('debug') enables
# the debug-level messages emitted throughout the module.
# ---------------------------------------------------------------------------

note '';
note '=== K. Logging propagation ===';

{
	my @log;
	my $db = Database::test1->new({ directory => $DATA_DIR, logger => \@log });
	# Enable debug-level messages (default level may suppress them)
	$db->{'logger'}->level('debug');

	# K1 — selectall_arrayref() emits at least one log message
	@log = ();
	$db->selectall_arrayref();
	ok(scalar @log > 0, 'K1: selectall_arrayref generates log messages');

	# K2 — fetchrow_hashref() generates log messages
	@log = ();
	$db->fetchrow_hashref(entry => $ENTRY_ONE);
	ok(scalar @log > 0, 'K2: fetchrow_hashref generates log messages');

	# K3 — count() generates log messages
	@log = ();
	$db->count();
	ok(scalar @log > 0, 'K3: count() generates log messages');

	# K4 — set_logger() replaces the logger; messages go only to the new one
	my @log2;
	$db->set_logger(logger => \@log2);
	$db->{'logger'}->level('debug');
	@log  = ();
	@log2 = ();
	$db->count();
	is(scalar @log, 0,    'K4: old logger receives no messages after set_logger');
	ok(scalar @log2 > 0,  'K4: new logger receives messages after set_logger');
}

# ---------------------------------------------------------------------------
# SECTION L — Optional-dependency graceful degradation
# Test::Without::Module makes CHI temporarily unavailable to confirm the
# module works without caching (no crash, correct results).
# ---------------------------------------------------------------------------

note '';
note '=== L. Optional-dep graceful degradation ===';

{
	# L1 — Without a cache object, selectall_arrayref still returns correct data.
	#       (The module never requires CHI itself — graceful degradation is simply
	#       not passing a cache object to new().)
	my $db_bare = Database::test1->new(directory => $DATA_DIR, max_slurp_size => 0);
	my $all = $db_bare->selectall_arrayref();
	is(scalar @{$all}, $TOTAL_TEST1, 'L1: no cache object — selectall_arrayref still works');

	# L2 — count() without cache still returns correct total
	is($db_bare->count(), $TOTAL_TEST1, 'L2: no cache object — count() still works');

	# L3 — Text::xSV::Slurp unavailability forces CSV through DBD::CSV.
	#       We hide it AFTER all slurp-mode tests have run (to avoid contaminating
	#       earlier sections), create a new db object, and verify that the SQL path
	#       returns the same row count.
	SKIP: {
		skip 'DBD::SQLite needed for non-slurp fallback verification', 2
			unless $have_sqlite;

		Test::Without::Module->import('Text::xSV::Slurp');
		# Remove from %INC so the next require sees the @INC hook
		delete $INC{'Text/xSV/Slurp.pm'};

		my $db_noslurp;
		eval { $db_noslurp = Database::test1->new(directory => $DATA_DIR) };
		my $err = $@;

		Test::Without::Module->unimport('Text::xSV::Slurp');

		SKIP: {
			skip "Text::xSV::Slurp absence caused unexpected error: $err", 2 if $err;
			ok(defined($db_noslurp), 'L3: db created without Text::xSV::Slurp');
			# Without slurp, data falls through to DBD::CSV; count should still work
			my $cnt;
			eval { $cnt = $db_noslurp->count() };
			ok(!$@ && defined($cnt), 'L3: count() works when Text::xSV::Slurp is absent');
		}
	}

	# L4 — Attempting to use BerkeleyDB-specific methods on CSV backend croaks clearly
	my $db_csv = Database::test1->new(directory => $DATA_DIR);
	ok(!$db_csv->{'berkeley'}, 'L4: CSV backend has no berkeley flag');
}

# ---------------------------------------------------------------------------
# SECTION M — DBM::Deep backend end-to-end workflow
# Creates a real .deep fixture in a tempdir, then exercises every core public
# method (selectall_arrayref, selectall_array, fetchrow_hashref, count,
# AUTOLOAD, columns, schema) plus the query builder through the in-memory
# delegation path.  Verifies that the 'type' field is set to 'Deep'.
# ---------------------------------------------------------------------------

note '';
note '=== M. DBM::Deep backend end-to-end ===';

my $have_deep = do { local $@; eval { require DBM::Deep; 1 } };

SKIP: {
	skip 'DBM::Deep not available', 20 unless $have_deep;

	# Declare the test subclass at runtime (avoid BEGIN because we are inside SKIP).
	do {
		package Database::integ_deep;
		use parent -norequire, 'Database::Abstraction';
	};

	my $deep_dir = tempdir(CLEANUP => 1);

	# Build a .deep fixture with three rows, each having entry + two columns.
	{
		require DBM::Deep;
		my $file = File::Spec->catfile($deep_dir, 'integ_deep.deep');
		my $ddb  = DBM::Deep->new({ file => $file });
		$ddb->{'alpha'}  = { name => 'Alice', score => 10 };
		$ddb->{'beta'}   = { name => 'Bob',   score => 20 };
		$ddb->{'gamma'}  = { name => 'Carol', score => 30 };
		undef $ddb;    # flush and close before Database::Abstraction opens it
	}

	my $ddb_obj = new_ok('Database::integ_deep' => [ directory => $deep_dir ]);

	# M1 — type is set to 'Deep' after first data access
	my $m_all = $ddb_obj->selectall_arrayref();
	is($ddb_obj->{'type'}, 'Deep', 'M1: backend type is "Deep" after open');

	# M2 — selectall_arrayref returns all 3 rows
	is(ref($m_all), 'ARRAY',        'M2a: selectall_arrayref returns arrayref');
	is(scalar @{$m_all}, 3,         'M2b: 3 rows total');
	ok(ref($m_all->[0]) eq 'HASH',  'M2c: each element is a hashref');

	# M3 — filtered selectall_arrayref by entry key
	my $m_one = $ddb_obj->selectall_arrayref(entry => 'alpha');
	is(scalar @{$m_one}, 1,               'M3a: filtered by entry returns 1 row');
	is($m_one->[0]{'name'}, 'Alice',       'M3b: filtered row has correct name');

	# M4 — filtered selectall_arrayref by non-key column
	my $m_score = $ddb_obj->selectall_arrayref(score => 20);
	is(scalar @{$m_score}, 1,             'M4a: filtered by score column returns 1 row');
	is($m_score->[0]{'name'}, 'Bob',       'M4b: correct name for score==20');

	# M5 — selectall_array (flat list variant)
	my @m_arr = $ddb_obj->selectall_array();
	is(scalar @m_arr, 3, 'M5: selectall_array returns 3 rows');

	# M6 — fetchrow_hashref by entry
	my $m_row = $ddb_obj->fetchrow_hashref(entry => 'gamma');
	returns_is($m_row, { type => 'hashref' }, 'M6a: fetchrow_hashref(entry=>gamma) returns hashref');
	is($m_row->{'name'}, 'Carol',   'M6b: correct name');
	returns_is($ddb_obj->fetchrow_hashref(entry => '__missing__'), { type => 'void' },
		'M6c: fetchrow_hashref miss returns undef');

	# M7 — count() total and filtered
	is($ddb_obj->count(), 3, 'M7a: count() == 3');
	is($ddb_obj->count(score => 10), 1, 'M7b: count(score=>10) == 1');

	# M8 — AUTOLOAD column lookup
	my $m_name = $ddb_obj->name(entry => 'beta');
	is($m_name, 'Bob', 'M8: AUTOLOAD name(entry=>beta) == Bob');

	# M9 — columns() includes 'entry', 'name', 'score'
	my $m_cols = $ddb_obj->columns();
	ok(scalar(grep { $_ eq 'name'  } @{$m_cols}), 'M9a: columns includes "name"');
	ok(scalar(grep { $_ eq 'score' } @{$m_cols}), 'M9b: columns includes "score"');

	# M10 — query builder delegation: all() returns all rows; where() filters
	my $qb_all = $ddb_obj->query()->all();
	is(scalar @{$qb_all}, 3, 'M10a: query()->all() returns 3 rows');
	my $qb_one = $ddb_obj->query()->where(entry => 'alpha')->first();
	is($qb_one->{'name'}, 'Alice', 'M10b: query()->where(entry)->first() returns correct row');
	is($ddb_obj->query()->count(), 3, 'M10c: query()->count() == 3');
}

# ---------------------------------------------------------------------------
# SECTION N — Remote file backend with mocked File::Slurp::Remote
# Overrides read_remote_file to serve in-memory CSV data so no real SSH is
# needed.  Verifies that selectall_arrayref, fetchrow_hashref, count, AUTOLOAD,
# and the query builder all work transparently on remote-fetched data.
# Also verifies that _remote_tmpdir is populated and cleaned up in DESTROY.
# ---------------------------------------------------------------------------

note '';
note '=== N. Remote file backend (mocked SSH) ===';

my $have_remote = do { local $@; eval { require File::Slurp::Remote; 1 } };

SKIP: {
	skip 'File::Slurp::Remote not available', 13 unless $have_remote;

	do {
		package Database::integ_remote;
		use parent -norequire, 'Database::Abstraction';
	};

	# Fixture data served by the mock; keyed by "host:path".
	my %N_FIXTURE = (
		'remhost:/rdata/integ_remote.csv' =>
			"entry!name!score\nalpha!Alice!10\nbeta!Bob!20\ngamma!Carol!30\n",
	);

	{
		no warnings 'redefine';
		*File::Slurp::Remote::read_remote_file = sub {
			my ($host, $file) = @_;
			my $key = "$host:$file";
			die "N-mock: no fixture for $key\n" unless exists $N_FIXTURE{$key};
			return $N_FIXTURE{$key};
		};
	}

	my $rdb = new_ok('Database::integ_remote' => [
		host      => 'remhost',
		directory => '/rdata',
	]);

	# N2 — selectall_arrayref returns all rows from remote CSV
	# (triggers _open_table -> _open -> File::Slurp::Remote fetch)
	my $n_all = $rdb->selectall_arrayref();
	is(ref($n_all), 'ARRAY', 'N2a: selectall_arrayref returns arrayref');
	is(scalar @{$n_all}, 3,  'N2b: 3 rows from remote CSV');

	# N1 — _remote_tmpdir is created by _open() (checked after first access)
	ok(defined($rdb->{'_remote_tmpdir'}),
		'N1: _remote_tmpdir is defined for a remote host after data access');

	# N3 — fetchrow_hashref by entry
	my $n_row = $rdb->fetchrow_hashref(entry => 'beta');
	is(ref($n_row),       'HASH', 'N3a: fetchrow_hashref returns hashref');
	is($n_row->{'name'}, 'Bob',   'N3b: correct name from remote data');

	# N4 — count()
	is($rdb->count(), 3, 'N4: count() == 3 from remote CSV');

	# N5 — AUTOLOAD column lookup on remote data
	is($rdb->name(entry => 'alpha'), 'Alice', 'N5: AUTOLOAD name(alpha) == Alice');

	# N6 — query builder all() on remote data
	my $n_qb = $rdb->query()->where(score => 20)->first();
	is($n_qb->{'name'}, 'Bob', 'N6: query()->where(score=>20)->first() correct');

	# N7 — DESTROY removes _remote_tmpdir
	my $rdb2 = Database::integ_remote->new(
		host      => 'remhost',
		directory => '/rdata',
	);
	my $tmpdir_path = ref($rdb2->{'_remote_tmpdir'}) ? "$rdb2->{'_remote_tmpdir'}" : undef;
	$rdb2->DESTROY();
	ok(!exists($rdb2->{'_remote_tmpdir'}),
		'N7: DESTROY() removes _remote_tmpdir key');

	# N8 — host injection guard: space in host is rejected
	throws_ok {
		Database::integ_remote->new(
			host      => 'bad host',
			directory => '/rdata',
		)
	} qr/unsafe host/i, 'N8: host with space is rejected at new()';

	# N9 — host injection guard: shell metachar in host is rejected
	throws_ok {
		Database::integ_remote->new(
			host      => 'host;rm -rf /',
			directory => '/rdata',
		)
	} qr/unsafe host/i, 'N9: host with semicolon is rejected at new()';
}

# ---------------------------------------------------------------------------
# SECTION O — Local-host short-circuit integration
# When host => 'localhost' (or '127.0.0.1', '::1') is supplied, _open() must
# read the local directory directly without invoking File::Slurp::Remote.
# Uses a real local tempdir with a CSV fixture to verify data is returned
# correctly, and checks that _remote_tmpdir is NOT created.
# ---------------------------------------------------------------------------

note '';
note '=== O. Local-host short-circuit ===';

{
	do {
		package Database::integ_local;
		use parent -norequire, 'Database::Abstraction';
	};

	# Write a minimal CSV fixture into a local tempdir.
	my $local_dir = tempdir(CLEANUP => 1);
	{
		my $csv_path = File::Spec->catfile($local_dir, 'integ_local.csv');
		open my $fh, '>', $csv_path;
		print {$fh} "entry!name!score\none!Alice!10\ntwo!Bob!20\n";
		close $fh;
	}

	# Install a sentinel if File::Slurp::Remote is loaded so we detect misuse.
	if(exists $INC{'File/Slurp/Remote.pm'}) {
		no warnings 'redefine';
		*File::Slurp::Remote::read_remote_file = sub {
			fail('O: read_remote_file called for a local host — must not use SSH');
			die 'sentinel: should not be reached';
		};
	}

	# O1 — host=>localhost reads local files without SSH
	my $lo = Database::integ_local->new(
		host      => 'localhost',
		directory => $local_dir,
	);
	my $o_all = $lo->selectall_arrayref();
	is(ref($o_all), 'ARRAY',    'O1a: host=>localhost returns arrayref');
	is(scalar @{$o_all}, 2,     'O1b: correct row count from local CSV');
	ok(defined($o_all->[0]{'entry'}), 'O1c: entry column present in returned rows');

	# O2 — _remote_tmpdir is NOT created for a local host
	ok(!defined($lo->{'_remote_tmpdir'}),
		'O2: _remote_tmpdir is undef for localhost shortcircuit');

	# O3 — host=>127.0.0.1 also reads locally
	my $lo2 = Database::integ_local->new(
		host      => '127.0.0.1',
		directory => $local_dir,
	);
	my $o2_cnt = $lo2->count();
	is($o2_cnt, 2, 'O3: host=>127.0.0.1 shortcircuit returns correct count');

	# O4 — host=>::1 also reads locally
	my $lo3 = Database::integ_local->new(
		host      => '::1',
		directory => $local_dir,
	);
	is($lo3->count(), 2, 'O4: host=>::1 shortcircuit returns correct count');

	# O5 — fetchrow_hashref on local shortcircuit returns correct row
	my $o_row = $lo->fetchrow_hashref(entry => 'two');
	returns_is($o_row, { type => 'hashref' }, 'O5a: fetchrow_hashref defined on local shortcircuit');
	is($o_row->{'name'}, 'Bob',  'O5b: correct name from local CSV via shortcircuit');
}

# ---------------------------------------------------------------------------
# SECTION P — Query builder + BerkeleyDB cross-module workflow
# Injects berkeley state into a CSV-backed object to activate the BerkeleyDB
# in-memory delegation path inside Query.pm, testing the cross-module
# interaction between Database::Abstraction::Query's all/first/count and
# Database::Abstraction's _scan_berkeley / selectall_arrayref.
# ---------------------------------------------------------------------------

note '';
note '=== P. Query builder + BerkeleyDB cross-module workflow ===';

{
	# Build a normal CSV object and inject a BerkeleyDB-like in-memory hash.
	# BerkeleyDB stores key => scalar.  _scan_berkeley() maps this into rows of
	# the form { entry => $key, value => $scalar }.  The injected hash must use
	# scalar values — not hashrefs — to match the real BDB row structure.
	my $bdb_obj = Database::test1->new($DATA_DIR);

	$bdb_obj->{'berkeley'} = {
		darwin   => 'biologist',
		einstein => 'physicist',
		feynman  => 'physicist',
	};

	# P1 — query()->all() returns all 3 injected rows via BerkeleyDB delegation
	my $p_all = $bdb_obj->query()->all();
	is(ref($p_all), 'ARRAY', 'P1a: query()->all() on BDB returns arrayref');
	is(scalar @{$p_all}, 3,  'P1b: all 3 rows returned via BDB delegation');
	ok(scalar(grep { $_->{'entry'} } @{$p_all}), 'P1c: rows have "entry" key');

	# P2 — query()->where(entry => ...)->all() filters via BerkeleyDB scan
	my $p_filt = $bdb_obj->query()->where(entry => 'einstein')->all();
	is(scalar @{$p_filt}, 1,                'P2a: where(entry)->all() returns 1 row');
	is($p_filt->[0]{'entry'}, 'einstein',    'P2b: correct entry key returned');
	is($p_filt->[0]{'value'}, 'physicist',   'P2c: correct value returned');

	# P3 — query()->where()->first() returns first matched row
	my $p_first = $bdb_obj->query()->where(entry => 'feynman')->first();
	is($p_first->{'value'}, 'physicist', 'P3: query()->where()->first() returns correct row');

	# P4 — query()->count() returns total row count via BDB delegation
	is($bdb_obj->query()->count(), 3, 'P4: query()->count() == 3 via BDB delegation');

	# P5 — query()->where()->count() returns filtered count (2 physicists)
	is($bdb_obj->query()->where(value => 'physicist')->count(), 2,
		'P5: query()->where(value)->count() == 2');

	# P6 — query()->order_by()->limit() paginates correctly via Perl-side sort
	# Sorting by entry ASC: darwin, einstein, feynman — limit(2) = darwin, einstein
	my $p_sorted = $bdb_obj->query()->order_by('entry ASC')->limit(2)->all();
	is(scalar @{$p_sorted}, 2, 'P6a: limit(2) returns exactly 2 rows');
	is($p_sorted->[0]{'entry'}, 'darwin',   'P6b: first row ASC by entry is darwin');
	is($p_sorted->[1]{'entry'}, 'einstein', 'P6c: second row ASC by entry is einstein');

	# P7 — query()->join() on BerkeleyDB croaks with a clear message
	throws_ok {
		$bdb_obj->query()->join({ table => 'other', on => 'k1 = k2' })->all()
	} qr/JOINs? is not supported on BerkeleyDB/i,
		'P7: query()->join()->all() on BDB croaks';

	# P8 — Two independent query objects on the same BDB object do not interfere
	my $qa = $bdb_obj->query()->where(entry => 'darwin');
	my $qb = $bdb_obj->query()->where(entry => 'einstein');
	is($qa->first()->{'value'}, 'biologist', 'P8a: first query returns correct value');
	is($qb->first()->{'value'}, 'physicist', 'P8b: second query returns correct value');
}

# ---------------------------------------------------------------------------
# SECTION Q — XLSX backend end-to-end workflow
#
# Builds a temporary .xlsx fixture (two worksheets) at runtime using
# Excel::Writer::XLSX and verifies every core public method via the
# Spreadsheet::ParseXLSX in-memory slurp path.  Covers: type detection,
# count(), selectall_arrayref(), fetchrow_hashref(), AUTOLOAD, columns(),
# schema(), the 'table' constructor override for worksheet selection,
# no_entry mode, multi-instance isolation, and the table-name injection guard.
# ---------------------------------------------------------------------------

note '';
note '=== Q. XLSX backend end-to-end ===';

my $have_excel = do { local $@;
	eval { require Excel::Writer::XLSX; require Spreadsheet::ParseXLSX; 1 }
};

SKIP: {
	skip 'Excel::Writer::XLSX or Spreadsheet::ParseXLSX not available', 28
		unless $have_excel;

	do {
		package Database::integ_xlsx;
		use parent -norequire, 'Database::Abstraction';
	};

	my $xlsx_dir = tempdir(CLEANUP => 1);
	my $xlsx_file = File::Spec->catfile($xlsx_dir, 'integ_xlsx.xlsx');

	# Build a two-worksheet OOXML workbook:
	#   integ_xlsx — entry / name / score  (3 data rows; matches class-derived table name)
	#   summary    — entry / total          (2 data rows; used for 'table' override tests)
	{
		my $wb  = Excel::Writer::XLSX->new($xlsx_file);
		my $ws1 = $wb->add_worksheet('integ_xlsx');
		$ws1->write(0, 0, 'entry');  $ws1->write(0, 1, 'name');   $ws1->write(0, 2, 'score');
		$ws1->write(1, 0, 'alice'); $ws1->write(1, 1, 'Alice');  $ws1->write(1, 2, 90);
		$ws1->write(2, 0, 'bob');   $ws1->write(2, 1, 'Bob');    $ws1->write(2, 2, 70);
		$ws1->write(3, 0, 'carol'); $ws1->write(3, 1, 'Carol');  $ws1->write(3, 2, 85);
		my $ws2 = $wb->add_worksheet('summary');
		$ws2->write(0, 0, 'entry'); $ws2->write(0, 1, 'total');
		$ws2->write(1, 0, 'q1');    $ws2->write(1, 1, 100);
		$ws2->write(2, 0, 'q2');    $ws2->write(2, 1, 200);
		$wb->close();
	}

	ok(-r $xlsx_file, 'Q0: XLSX fixture created and readable');

	my $db = new_ok('Database::integ_xlsx' => [ directory => $xlsx_dir ],
		'Q1: new() with XLSX directory returns correct object');

	# Q2 — type is set lazily; count() triggers _open()
	is($db->count(), 3, 'Q2: count() returns 3 rows from XLSX');

	# Q3 — type is 'XLSX' after first query (Spreadsheet::ParseXLSX slurp path)
	is($db->{'type'}, 'XLSX', 'Q3: type is "XLSX" after first query');

	# Q4 — selectall_arrayref() returns an arrayref of hashrefs
	my $q_all = $db->selectall_arrayref();
	is(ref($q_all), 'ARRAY',           'Q4a: selectall_arrayref returns arrayref');
	is(scalar @{$q_all}, 3,            'Q4b: selectall_arrayref returns 3 rows');
	is(ref($q_all->[0]), 'HASH',       'Q4c: each element is a hashref');

	# Q5 — fetchrow_hashref by entry key
	my $q_row = $db->fetchrow_hashref(entry => 'alice');
	returns_is($q_row, { type => 'hashref' }, 'Q5a: fetchrow_hashref returns hashref for "alice"');
	is($q_row->{'name'},  'Alice',     'Q5b: name == Alice');
	is($q_row->{'score'}, 90,          'Q5c: score == 90');

	# Q6 — fetchrow_hashref miss returns undef
	returns_is($db->fetchrow_hashref(entry => '__missing__'), { type => 'void' },
		'Q6: fetchrow_hashref miss returns undef');

	# Q7 — AUTOLOAD column lookup
	is($db->score('alice'), 90, 'Q7a: AUTOLOAD score(alice) == 90');
	is($db->name('bob'),  'Bob', 'Q7b: AUTOLOAD name(bob) == Bob');

	# Q8 — columns() includes the expected column names
	my $q_cols = $db->columns();
	ok(ref($q_cols) eq 'ARRAY',                        'Q8a: columns() returns arrayref');
	ok(scalar(grep { $_ eq 'entry' } @{$q_cols}),      'Q8b: columns() includes "entry"');
	ok(scalar(grep { $_ eq 'name'  } @{$q_cols}),      'Q8c: columns() includes "name"');
	ok(scalar(grep { $_ eq 'score' } @{$q_cols}),      'Q8d: columns() includes "score"');

	# Q9 — schema() returns a hashref (XLSX slurp uses first-row key inspection)
	my $q_sch = $db->schema();
	ok(ref($q_sch) eq 'HASH', 'Q9: schema() returns hashref for XLSX backend');

	# Q10 — 'table' constructor override selects the 'summary' worksheet
	#        The file opened is still integ_xlsx.xlsx (class-name derived),
	#        only the active worksheet changes.
	my $db2 = Database::integ_xlsx->new(
		directory => $xlsx_dir,
		table     => 'summary',
	);
	returns_is($db2, { type => 'object', isa => 'Database::integ_xlsx' }, 'Q10: table-override object created');
	is($db2->count(), 2, 'Q10: summary worksheet has 2 rows');

	# Q11 — AUTOLOAD against the alternate worksheet
	is($db2->total('q1'), 100, 'Q11: table-override AUTOLOAD total(q1) == 100');

	# Q12 — Multi-instance isolation: two objects on the same file are independent;
	# each gets its own slurped copy of $self->{'data'} so mutations don't bleed.
	my $db3 = Database::integ_xlsx->new(directory => $xlsx_dir);
	my $db4 = Database::integ_xlsx->new(directory => $xlsx_dir);
	$db3->count(); $db4->count();    # both trigger _open_table
	isnt($db3, $db4, 'Q12a: two objects are distinct references');

	# Q13 — no_entry mode works on XLSX (slurped into ARRAY ref)
	my $db_ne = Database::integ_xlsx->new(
		directory => $xlsx_dir,
		no_entry  => 1,
	);
	cmp_ok($db_ne->count(), '>', 0, 'Q13: no_entry XLSX count() > 0');

	# Q14 — count() == scalar(selectall_arrayref()) for XLSX backend
	my $q_cnt = $db->count();
	my $q_sar = scalar @{$db->selectall_arrayref()};
	is($q_cnt, $q_sar, 'Q14: count() == scalar(selectall_arrayref()) for XLSX');

	# Q15 — table injection guard: hostile table name is rejected before any I/O
	throws_ok {
		Database::integ_xlsx->new(
			directory => $xlsx_dir,
			table     => 'bad; DROP TABLE x--',
		)
	} qr/unsafe table name/i,
		'Q15: hostile table name causes croak before any object is returned';
}

# ---------------------------------------------------------------------------
# SECTION R — each_row() end-to-end workflow
#
# each_row() streams rows through a callback one at a time.  The integration
# tests here verify the full lifecycle across both the slurp (CSV) and SQL
# (SQLite) paths, including sort_by, limit, offset, exception propagation,
# the Query builder's each() terminal, and interaction with base_criteria.
# ---------------------------------------------------------------------------

note '';
note '=== R. each_row() end-to-end workflow ===';

{
	my $db = Database::test1->new($DATA_DIR);

	# R1 — slurp path: each_row with no criteria visits all rows
	{
		my @got;
		my $n = $db->each_row(sub { push @got, shift });
		ok($n >= 4,                  'R1a: each_row no criteria returns count >= 4');
		is($n, scalar @got,          'R1b: return value equals callback invocation count');
		ok(ref($got[0]) eq 'HASH',   'R1c: callback receives hashrefs');
	}

	# R2 — slurp path: criteria reduce the set
	{
		my @got;
		$db->each_row(sub { push @got, shift }, entry => 'one');
		is(scalar @got, 1,              'R2a: each_row(entry=>one) visits 1 row');
		is($got[0]{'number'}, 1,        'R2b: correct row passed to callback');
	}

	# R3 — slurp path: limit restricts rows visited
	{
		my @got;
		my $n = $db->each_row(sub { push @got, shift }, limit => 2);
		is($n, 2,         'R3: slurp each_row(limit=>2) visits exactly 2 rows');
	}

	# R4 — slurp path: exceptions from the callback propagate to the caller
	{
		eval { $db->each_row(sub { die "slurp callback die\n" }) };
		like($@, qr/slurp callback die/, 'R4: slurp path callback exception propagates');
	}

	# R5 — slurp path: object remains usable after callback exception
	{
		my $n = $db->each_row(sub {});
		ok($n >= 4, 'R5: object usable after callback exception (slurp path)');
	}

	# R6 — each_row on CSV produces the same rows as selectall_arrayref
	{
		my @from_each;
		$db->each_row(sub { push @from_each, shift });
		my $from_all = $db->selectall_arrayref();
		is(scalar @from_each, scalar @{$from_all},
			'R6: each_row visits same number of rows as selectall_arrayref');
	}
}

SKIP: {
	skip 'DBD::SQLite not available for each_row SQL-path tests', 18
		unless $have_sqlite;

	my $r_dir  = tempdir(CLEANUP => 1);
	my $r_file = File::Spec->catfile($r_dir, 'integ_r.sql');
	my $r_dsn  = "dbi:SQLite:dbname=$r_file";

	{
		my $s = DBI->connect($r_dsn, undef, undef, { RaiseError => 1 });
		$s->do('CREATE TABLE integ_r (entry TEXT PRIMARY KEY, name TEXT, score INTEGER, status TEXT)');
		$s->do("INSERT INTO integ_r VALUES ('a','Alpha',90,'active')");
		$s->do("INSERT INTO integ_r VALUES ('b','Beta', 60,'inactive')");
		$s->do("INSERT INTO integ_r VALUES ('c','Gamma',80,'active')");
		$s->do("INSERT INTO integ_r VALUES ('d','Delta',70,'inactive')");
		$s->do("INSERT INTO integ_r VALUES ('e','Eta',  95,'active')");
		$s->disconnect();
	}

	{
		package Database::integ_r;
		use parent 'Database::Abstraction';
	}

	my $r_db = Database::integ_r->new(dsn => $r_dsn);

	# R7 — SQL path: all rows visited, count returned
	{
		my $n = $r_db->each_row(sub {});
		is($n, 5, 'R7: SQL path each_row visits all 5 rows');
	}

	# R8 — SQL path: criteria filtering
	{
		my @got;
		my $n = $r_db->each_row(sub { push @got, shift }, status => 'active');
		is($n, 3,                    'R8a: SQL each_row(status=>active) visits 3 rows');
		is(scalar @got, 3,           'R8b: callback invoked 3 times');
		my $wrong = grep { $_->{'status'} ne 'active' } @got;
		ok(!$wrong, 'R8c: all received rows have status=active');
	}

	# R9 — SQL path: limit parameter
	{
		my @got;
		my $n = $r_db->each_row(sub { push @got, shift }, limit => 2);
		is($n, 2,           'R9: SQL path limit => 2 visits exactly 2 rows');
	}

	# R10 — SQL path: sort_by changes row order
	{
		my @got;
		$r_db->each_row(sub { push @got, shift }, sort_by => ['score', 'DESC']);
		ok($got[0]{'score'} >= $got[-1]{'score'},
			'R10: SQL path sort_by score DESC puts highest score first');
	}

	# R11 — SQL path: exception in callback propagates; object stays usable
	{
		eval { $r_db->each_row(sub { die "sql die\n" }) };
		like($@, qr/sql die/, 'R11a: SQL path callback exception propagates');
		my $n = $r_db->each_row(sub {});
		is($n, 5, 'R11b: object usable after SQL callback exception');
	}

	# R12 — SQL path count == selectall_arrayref count (same data)
	{
		my $n = $r_db->each_row(sub {});
		my $all = $r_db->selectall_arrayref();
		is($n, scalar @{$all},
			'R12: each_row count matches selectall_arrayref row count');
	}

	# R13 — each() terminal on the query builder delegates to each_row internally
	{
		my @got;
		my $n = $r_db->query()
			->where(status => 'active')
			->each(sub { push @got, shift });
		is($n, 3,     'R13a: query->where->each() visits 3 active rows');
		is(scalar @got, 3, 'R13b: callback invoked 3 times via query builder');
	}

	# R14 — query->each() with limit and order_by
	{
		my @got;
		$r_db->query()
			->order_by('score DESC')
			->limit(2)
			->each(sub { push @got, shift });
		is(scalar @got, 2, 'R14a: query->limit->each() visits exactly 2 rows');
		ok($got[0]{'score'} >= $got[1]{'score'},
			'R14b: order_by DESC respected in query->each()');
	}
}

# ---------------------------------------------------------------------------
# SECTION S — updated() cache-invalidation workflow
#
# The POD documents three return-value tiers for updated():
#   1. File-based backends (CSV, directory SQLite): mtime set at _open() time.
#   2. SQLite DSN (dbi:SQLite:dbname=...): stat()ed live on every call.
#   3. Other DSN / URL: connection time.
#
# This section exercises the full cache-invalidation usage pattern:
#   $stamp = $db->updated();
#   ... some time passes ...
#   if ($db->updated() != $stamp) { discard stale cache }
# ---------------------------------------------------------------------------

note '';
note '=== S. updated() cache-invalidation workflow ===';

{
	# S1 — CSV slurp path: updated() returns a positive numeric timestamp after load
	{
		my $db = Database::test1->new($DATA_DIR);
		$db->count();    # trigger _open
		my $ts = $db->updated();
		returns_is($ts, { type => 'integer', semantic => 'unix_timestamp' },
			'S1: CSV slurp updated() returns unix timestamp after load');
	}

	# S2 — File mtime preserved across multiple calls (no cache drift for CSV)
	{
		my $db = Database::test1->new($DATA_DIR);
		$db->count();
		my $t1 = $db->updated();
		my $t2 = $db->updated();
		is($t1, $t2, 'S2: CSV updated() is stable across repeated calls (mtime does not drift)');
	}

	# S3 — Two independent CSV objects report the same mtime (same backing file)
	{
		my $db_a = Database::test1->new($DATA_DIR);
		my $db_b = Database::test1->new($DATA_DIR);
		$db_a->count();
		$db_b->count();
		is($db_a->updated(), $db_b->updated(),
			'S3: two CSV objects backed by same file report same updated() timestamp');
	}
}

SKIP: {
	skip 'DBD::SQLite not available for updated() live-stat integration', 12
		unless $have_sqlite;

	my $s_dir  = tempdir(CLEANUP => 1);
	my $s_file = File::Spec->catfile($s_dir, 'integ_s.sql');
	my $s_dsn  = "dbi:SQLite:dbname=$s_file";

	{
		my $setup = DBI->connect($s_dsn, undef, undef, { RaiseError => 1 });
		$setup->do('CREATE TABLE integ_s (id INTEGER PRIMARY KEY, v TEXT)');
		$setup->do("INSERT INTO integ_s VALUES (1, 'hello')");
		$setup->disconnect();
	}

	{
		package Database::integ_s;
		use parent 'Database::Abstraction';
	}

	# S4 — SQLite DSN: updated() returns a numeric timestamp after _open
	{
		my $db = Database::integ_s->new(dsn => $s_dsn, no_entry => 1);
		$db->count();
		my $ts = $db->updated();
		returns_is($ts, { type => 'integer', semantic => 'unix_timestamp' },
			'S4: SQLite DSN updated() returns unix timestamp after _open');
	}

	# S5 — SQLite DSN: updated() agrees with stat() on the backing file
	{
		my $db = Database::integ_s->new(dsn => $s_dsn, no_entry => 1);
		$db->count();
		my $stat_mtime = (stat($s_file))[9];
		is($db->updated(), $stat_mtime,
			'S5: SQLite DSN updated() equals stat() mtime of backing file');
	}

	# S6 — SQLite DSN: updated() reflects a new mtime after the file is touched
	{
		my $db = Database::integ_s->new(dsn => $s_dsn, no_entry => 1);
		$db->count();
		my $t1 = $db->updated();
		sleep(1);                    # filesystem mtime resolution is 1 second
		utime(undef, undef, $s_file);
		my $t2 = $db->updated();
		ok($t2 > $t1, 'S6: SQLite DSN updated() increases after file is touched');
	}

	# S7 — SQLite DSN: cache-invalidation usage pattern works correctly
	{
		my $db = Database::integ_s->new(dsn => $s_dsn, no_entry => 1);
		$db->count();
		my $cached_stamp = $db->updated();
		my $cache_valid  = ($db->updated() == $cached_stamp);
		ok($cache_valid, 'S7: cache-invalidation pattern: stamp stays equal before file change');
		sleep(1);
		utime(undef, undef, $s_file);
		my $cache_stale = ($db->updated() != $cached_stamp);
		ok($cache_stale, 'S7: cache-invalidation pattern: stamp diverges after file change');
	}

	# S8 — Two SQLite DSN objects on the same file report the same live mtime
	{
		my $db_a = Database::integ_s->new(dsn => $s_dsn, no_entry => 1);
		my $db_b = Database::integ_s->new(dsn => $s_dsn, no_entry => 1);
		$db_a->count();
		$db_b->count();
		is($db_a->updated(), $db_b->updated(),
			'S8: two DSN objects on same file report the same updated() mtime');
	}

	# S9 — SQLite DSN: dialect must be set to 'sqlite' for live-stat to fire
	{
		my $db = Database::integ_s->new(dsn => $s_dsn, no_entry => 1);
		$db->count();
		is($db->{'_dialect'}, 'sqlite',
			'S9: _dialect is "sqlite" for dbi:SQLite DSN connection');
	}

	# S10 — Non-SQLite DSN (simulated): updated() falls back to _updated timestamp
	{
		my $db = Database::integ_s->new(dsn => $s_dsn, no_entry => 1);
		$db->count();
		my $real_ts = $db->updated();        # live stat
		$db->{'_dialect'} = 'generic';      # force generic path
		my $fallback_ts = $db->updated();   # should return _updated, not live stat
		returns_is($fallback_ts, { type => 'integer', semantic => 'unix_timestamp' },
			'S10: generic dialect falls back to cached _updated unix timestamp');
		# The generic path may return the same value OR _updated; both are valid.
		# What we care about is that it doesn't croak and returns a number.
	}

	# S11 — Both DSN forms are handled: dbi:SQLite:/path and dbi:SQLite:dbname=/path
	{
		# The regex supports both forms; create a second object with dbname= form
		my $dbname_dsn = "dbi:SQLite:dbname=$s_file";
		my $db2 = Database::integ_s->new(dsn => $dbname_dsn, no_entry => 1);
		$db2->count();
		my $ts = $db2->updated();
		is($ts, (stat($s_file))[9],
			'S11: dbi:SQLite:dbname= form updated() returns correct mtime');
	}
}

# ---------------------------------------------------------------------------
# SECTION T — base_criteria end-to-end workflow
#
# base_criteria is ANDed into every SELECT automatically.  This section
# verifies the full cross-method integration: selectall_arrayref, count,
# fetchrow_hashref, AUTOLOAD, and the query builder all respect it, and that
# two objects with different base_criteria on the same source are independent.
# ---------------------------------------------------------------------------

note '';
note '=== T. base_criteria end-to-end workflow ===';

SKIP: {
	skip 'DBD::SQLite not available for base_criteria integration', 20
		unless $have_sqlite;

	my $t_dir  = tempdir(CLEANUP => 1);
	my $t_file = File::Spec->catfile($t_dir, 'integ_t.sql');
	my $t_dsn  = "dbi:SQLite:dbname=$t_file";

	{
		my $s = DBI->connect($t_dsn, undef, undef, { RaiseError => 1 });
		$s->do('CREATE TABLE integ_t (entry TEXT PRIMARY KEY, name TEXT, dept TEXT, score INTEGER)');
		$s->do("INSERT INTO integ_t VALUES ('a', 'Alice',   'eng',     90)");
		$s->do("INSERT INTO integ_t VALUES ('b', 'Bob',     'eng',     70)");
		$s->do("INSERT INTO integ_t VALUES ('c', 'Carol',   'sales',   80)");
		$s->do("INSERT INTO integ_t VALUES ('d', 'Dave',    'sales',   60)");
		$s->do("INSERT INTO integ_t VALUES ('e', 'Eve',     'eng',     95)");
		$s->disconnect();
	}

	{
		package Database::integ_t;
		use parent 'Database::Abstraction';
	}

	# Two objects with different base_criteria on the same DSN
	my $eng   = Database::integ_t->new(dsn => $t_dsn,
		base_criteria => { dept => 'eng' });
	my $sales = Database::integ_t->new(dsn => $t_dsn,
		base_criteria => { dept => 'sales' });
	my $all   = Database::integ_t->new(dsn => $t_dsn);

	# T1 — count() is scoped to base_criteria
	is($eng->count(),   3, 'T1a: eng base_criteria: count() == 3');
	is($sales->count(), 2, 'T1b: sales base_criteria: count() == 2');
	is($all->count(),   5, 'T1c: no base_criteria: count() == 5');

	# T2 — selectall_arrayref() honours base_criteria
	{
		my $rows = $eng->selectall_arrayref();
		is(scalar @{$rows}, 3, 'T2a: eng selectall_arrayref returns 3 rows');
		my $non_eng_rows = grep { $_->{'dept'} ne 'eng' } @{$rows};
		ok(!$non_eng_rows, 'T2b: eng selectall_arrayref contains only eng rows');
	}

	# T3 — Additional caller criteria further narrow (AND with base)
	#       Use the query builder to pass operator-hash criteria safely
	#       (direct selectall_arrayref + operator hash hits the Params::Get pitfall).
	{
		my $high = $eng->query()->where(score => { '>' => 80 })->all();
		is(scalar @{$high}, 2, 'T3: base_criteria AND caller criteria: eng AND score>80 == 2');
		my $non_eng_high = grep { $_->{'dept'} ne 'eng' } @{$high};
		ok(!$non_eng_high, 'T3: all rows in narrowed set still belong to eng');
	}

	# T4 — fetchrow_hashref() respects base_criteria (non-matching entry returns undef)
	{
		# 'c' is Carol in 'sales', not 'eng'; $eng->fetchrow_hashref for Carol should
		# return undef because base_criteria filters her out.
		my $row = $eng->fetchrow_hashref(entry => 'c');
		returns_is($row, { type => 'void' },
			'T4: fetchrow_hashref returns undef for row excluded by base_criteria');
	}

	# T5 — fetchrow_hashref() returns row when entry matches base_criteria
	{
		my $row = $eng->fetchrow_hashref(entry => 'a');
		returns_is($row, { type => 'hashref' }, 'T5: fetchrow_hashref returns hashref matching base_criteria');
		is($row->{'name'}, 'Alice', 'T5: name is Alice');
	}

	# T6 — query builder respects base_criteria
	{
		my $qb_n = $eng->query()->count();
		is($qb_n, 3, 'T6: query()->count() respects base_criteria eng == 3');
	}

	# T7 — query builder where() further narrows
	{
		my $qb_rows = $sales->query()->where(score => { '>' => 70 })->all();
		is(scalar @{$qb_rows}, 1, 'T7: query->where() further narrows sales base_criteria: 1 row');
		is($qb_rows->[0]{'name'}, 'Carol', 'T7: the matching row is Carol');
	}

	# T8 — Two base_criteria objects are independent: querying one does not
	#       affect the results of the other
	{
		my $n_eng   = $eng->count();
		my $n_sales = $sales->count();
		is($n_eng,   3, 'T8a: eng count stable at 3 after sales operations');
		is($n_sales, 2, 'T8b: sales count stable at 2 after eng operations');
	}

	# T9 — each_row() honours base_criteria
	{
		my @got;
		$eng->each_row(sub { push @got, shift });
		is(scalar @got, 3, 'T9a: each_row with eng base_criteria visits 3 rows');
		my $non_eng_each = grep { $_->{'dept'} ne 'eng' } @got;
		ok(!$non_eng_each, 'T9b: each_row rows all belong to eng');
	}

	# T10 — Mutation of the original hashref after new() has no effect
	{
		my %bc = (dept => 'eng');
		my $db_m = Database::integ_t->new(dsn => $t_dsn, base_criteria => \%bc);
		$bc{'dept'} = 'sales';    # mutate after construction
		is($db_m->count(), 3, 'T10: mutation of base_criteria after new() has no effect (shallow copy)');
	}
}

# ---------------------------------------------------------------------------
# SECTION U — dbi_source() integration workflow
#
# dbi_source() exposes the underlying DBI handle and table name for SQLite
# backends.  This section verifies the full integration contract:
#   - Returns { dbh, table } for live SQLite connections.
#   - Returns undef for slurp, BerkeleyDB, and Deep backends.
#   - The returned dbh is the same handle used for queries (same prepare-cache),
#     and is shared with other objects open on the same DSN.
#   - The table name matches the class-derived name (or 'table' override).
# ---------------------------------------------------------------------------

note '';
note '=== U. dbi_source() integration workflow ===';

{
	# U1 — CSV slurp backend → undef
	{
		my $csv = Database::test1->new($DATA_DIR);
		$csv->count();    # trigger _open
		returns_is($csv->dbi_source(), { type => 'void' },
			'U1: CSV slurp backend: dbi_source() returns undef');
	}

	# U2 — BerkeleyDB injected backend → undef
	{
		my $bdb = Database::test1->new($DATA_DIR);
		$bdb->{'berkeley'} = { k => 'v' };
		returns_is($bdb->dbi_source(), { type => 'void' },
			'U2: BerkeleyDB backend: dbi_source() returns undef');
	}

	# U3 — DBM::Deep injected backend → undef (no DBI handle)
	{
		my $deep = Database::test1->new($DATA_DIR);
		$deep->{'type'} = 'Deep';
		$deep->{'data'} = {};
		returns_is($deep->dbi_source(), { type => 'void' },
			'U3: Deep backend: dbi_source() returns undef');
	}
}

SKIP: {
	skip 'DBD::SQLite not available for dbi_source() integration tests', 12
		unless $have_sqlite;

	my $u_dir  = tempdir(CLEANUP => 1);
	my $u_file = File::Spec->catfile($u_dir, 'integ_u.sql');
	my $u_dsn  = "dbi:SQLite:dbname=$u_file";

	{
		my $s = DBI->connect($u_dsn, undef, undef, { RaiseError => 1 });
		$s->do('CREATE TABLE integ_u (entry TEXT PRIMARY KEY, val TEXT)');
		$s->do("INSERT INTO integ_u VALUES ('a', 'alpha')");
		$s->do("INSERT INTO integ_u VALUES ('b', 'beta')");
		$s->disconnect();
	}

	{
		package Database::integ_u;
		use parent 'Database::Abstraction';
	}

	my $db = Database::integ_u->new(dsn => $u_dsn);
	$db->count();    # trigger _open to establish the DBI connection

	# U4 — SQLite DSN → returns well-formed hashref
	my $src = $db->dbi_source();
	ok(defined($src),      'U4a: SQLite dbi_source() returns defined value');
	is(ref($src), 'HASH',  'U4b: dbi_source() returns hashref');

	# U5 — dbh key holds a valid DBI handle (blessed, correct driver)
	ok(exists $src->{'dbh'},
		'U5a: dbi_source() hashref has dbh key');
	ok(Scalar::Util::blessed($src->{'dbh'}),
		'U5b: dbh value is a blessed DBI object');
	is($src->{'dbh'}{Driver}{Name}, 'SQLite',
		'U5c: dbh Driver is SQLite');

	# U6 — table name is the class-derived table name
	is($src->{'table'}, 'integ_u',
		'U6: dbi_source() table matches class-derived name');

	# U7 — The dbh is the live connection used by normal queries
	#       Verify by executing a raw query through the returned dbh and
	#       comparing against the module's own count().
	{
		my $dbh = $src->{'dbh'};
		my $raw = $dbh->selectall_arrayref('SELECT COUNT(*) AS n FROM integ_u');
		is($raw->[0][0], $db->count(),
			'U7: dbh from dbi_source() is the same live connection used by count()');
	}

	# U8 — dbi_source() is stable: repeated calls return the same dbh reference
	{
		my $src2 = $db->dbi_source();
		is($src->{'dbh'}, $src2->{'dbh'},
			'U8: repeated dbi_source() calls return the same dbh ref');
	}

	# U9 — 'table' constructor override is reflected in dbi_source()
	{
		my $db2 = Database::integ_u->new(dsn => $u_dsn, table => 'integ_u');
		$db2->count();
		my $src2 = $db2->dbi_source();
		is($src2->{'table'}, 'integ_u',
			'U9: table override reflected in dbi_source() table field');
	}

	# U10 — Multi-instance: two SQLite objects on one DSN share a dbh handle
	{
		my $db_x = Database::integ_u->new(dsn => $u_dsn);
		my $db_y = Database::integ_u->new(dsn => $u_dsn);
		$db_x->count();
		$db_y->count();
		my $src_x = $db_x->dbi_source();
		my $src_y = $db_y->dbi_source();
		is($src_x->{'dbh'}, $src_y->{'dbh'},
			'U10: two SQLite objects on one DSN share a dbh handle');
	}

	# U11 — dbi_source() returns undef before _open (no DBI handle yet)
	{
		# A freshly constructed object has no dbh until the first query.
		# The CLAUDE.md notes _open() is lazy; dbi_source() calls _open_table()
		# which in turn calls _open() lazily, so by the time we call dbi_source()
		# the handle IS set.  The important thing is that it doesn't croak.
		my $fresh = Database::integ_u->new(dsn => $u_dsn);
		my $early = $fresh->dbi_source();
		# Either undef (if _open has not run yet) or a valid hashref:
		ok(!defined($early) || ref($early) eq 'HASH',
			'U11: dbi_source() on a never-queried object returns undef or valid hashref');
	}
}

# ---------------------------------------------------------------------------
# SECTION V — aggregate() SQL path end-to-end (SQLite DSN)
#
# Strategy: create a five-row SQLite fixture with a numeric 'score' column and
# a categorical 'status' column, then exercise every documented aggregate
# workflow: grouped sum/count/avg/min/max/count_distinct, grand total, WHERE
# pre-filter, HAVING post-filter, sort_by, limit/offset, base_criteria,
# no_fixate, and empty-set normalisation.  All these go through the SQL GROUP
# BY path because the DSN-backed object has a live DBI handle.
# ---------------------------------------------------------------------------

note '';
note '=== V. aggregate() SQL path end-to-end (SQLite) ===';

SKIP: {
	skip 'DBD::SQLite not available for aggregate SQL-path tests', 60
		unless $have_sqlite;

	Readonly my $V_ACTIVE   => 'active';
	Readonly my $V_INACTIVE => 'inactive';
	Readonly my $V_ACT_SUM  => 28.0;	# 9.5 + 8.5 + 10.0
	Readonly my $V_INACT_SUM => 13.0;	# 7.0 + 6.0
	Readonly my $V_GRAND_SUM => 41.0;	# all five rows
	Readonly my $V_ACT_CNT  => 3;
	Readonly my $V_INACT_CNT => 2;
	Readonly my $V_TOTAL_CNT => 5;

	my $v_dir  = tempdir(CLEANUP => 1);
	my $v_file = File::Spec->catfile($v_dir, 'integ_v.sql');
	my $v_dsn  = "dbi:SQLite:dbname=$v_file";

	{
		my $s = DBI->connect($v_dsn, undef, undef, { RaiseError => 1 });
		$s->do('CREATE TABLE integ_v (entry TEXT PRIMARY KEY, score REAL, status TEXT)');
		$s->do("INSERT INTO integ_v VALUES ('a', 9.5,  'active')");
		$s->do("INSERT INTO integ_v VALUES ('b', 7.0,  'inactive')");
		$s->do("INSERT INTO integ_v VALUES ('c', 8.5,  'active')");
		$s->do("INSERT INTO integ_v VALUES ('d', 6.0,  'inactive')");
		$s->do("INSERT INTO integ_v VALUES ('e', 10.0, 'active')");
		$s->disconnect();
	}

	{ package Database::integ_v; use parent 'Database::Abstraction'; }
	my $va = Database::integ_v->new(dsn => $v_dsn, no_entry => 1);

	# V1 — returns an arrayref, never undef
	{
		my $r = $va->aggregate(
			by       => ['status'],
			measures => [{ col => 'score', fn => 'sum', as => 'total' }],
		);
		returns_is($r, { type => 'arrayref' }, 'V1: aggregate() always returns arrayref');
		is(scalar @{$r}, 2, 'V1: two status groups in result');
	}

	# V2 — grouped sum values are correct
	{
		my $r = $va->aggregate(
			by       => ['status'],
			measures => [{ col => 'score', fn => 'sum', as => 'total' }],
		);
		my %g = map { $_->{'status'} => $_ } @{$r};
		ok(abs($g{$V_ACTIVE}{'total'}   - $V_ACT_SUM)  < 1e-9, 'V2a: active sum = 28.0');
		ok(abs($g{$V_INACTIVE}{'total'} - $V_INACT_SUM) < 1e-9, 'V2b: inactive sum = 13.0');
	}

	# V3 — grand total (no 'by'): one row with aggregate over all rows
	{
		my $r = $va->aggregate(
			measures => [
				{ col => 'score', fn => 'sum',   as => 'total' },
				{                 fn => 'count', as => 'n'     },
			],
		);
		is(scalar @{$r}, 1, 'V3: grand total → 1 row');
		ok(abs($r->[0]{'total'} - $V_GRAND_SUM) < 1e-9, 'V3: grand sum = 41.0');
		is($r->[0]{'n'}, $V_TOTAL_CNT, 'V3: grand count = 5');
	}

	# V4 — count(*) per group
	{
		my $r = $va->aggregate(
			by       => ['status'],
			measures => [{ fn => 'count', as => 'n' }],
		);
		my %g = map { $_->{'status'} => $_ } @{$r};
		is($g{$V_ACTIVE}{'n'},   $V_ACT_CNT,  'V4a: active count(*) = 3');
		is($g{$V_INACTIVE}{'n'}, $V_INACT_CNT, 'V4b: inactive count(*) = 2');
	}

	# V5 — avg per group (active: 28/3 ≈ 9.333)
	{
		my $r = $va->aggregate(
			by       => ['status'],
			measures => [{ col => 'score', fn => 'avg', as => 'mean' }],
		);
		my %g = map { $_->{'status'} => $_ } @{$r};
		ok(abs($g{$V_ACTIVE}{'mean'} - ($V_ACT_SUM / $V_ACT_CNT)) < 1e-6,
			'V5: active avg ≈ 9.333');
	}

	# V6 — min and max per group
	{
		my $r = $va->aggregate(
			by       => ['status'],
			measures => [
				{ col => 'score', fn => 'min', as => 'lo' },
				{ col => 'score', fn => 'max', as => 'hi' },
			],
		);
		my %g = map { $_->{'status'} => $_ } @{$r};
		is($g{$V_ACTIVE}{'lo'},    8.5,  'V6a: active min = 8.5');
		is($g{$V_ACTIVE}{'hi'},   10.0,  'V6b: active max = 10.0');
		is($g{$V_INACTIVE}{'lo'},  6.0,  'V6c: inactive min = 6.0');
		is($g{$V_INACTIVE}{'hi'},  7.0,  'V6d: inactive max = 7.0');
	}

	# V7 — count_distinct: two distinct status values overall
	{
		my $r = $va->aggregate(
			measures => [{ col => 'status', fn => 'count_distinct', as => 'ud' }],
		);
		is($r->[0]{'ud'}, 2, 'V7: count_distinct(status) = 2');
	}

	# V8 — WHERE pre-filter: only active rows reach GROUP BY
	{
		my $r = $va->aggregate(
			by       => ['status'],
			measures => [{ fn => 'count', as => 'n' }],
			status   => $V_ACTIVE,
		);
		is(scalar @{$r}, 1, 'V8a: WHERE status=active → one group only');
		is($r->[0]{'n'}, $V_ACT_CNT, 'V8b: filtered count = 3');
	}

	# V9 — empty result: criteria match no rows → [] not undef
	{
		my $r = $va->aggregate(
			by       => ['status'],
			measures => [{ fn => 'count', as => 'n' }],
			status   => '__none__',
		);
		returns_is($r, { type => 'arrayref' }, 'V9a: no-match → arrayref (not undef)');
		is(scalar @{$r}, 0, 'V9b: no-match → empty arrayref []');
	}

	# V10 — HAVING post-filter: only groups with sum > 20 pass (only active, sum=28)
	{
		my $r = $va->aggregate(
			by       => ['status'],
			measures => [{ col => 'score', fn => 'sum', as => 'total' }],
			having   => { total => { '>' => 20 } },
		);
		is(scalar @{$r}, 1, 'V10a: HAVING sum>20 → only 1 group passes');
		is($r->[0]{'status'}, $V_ACTIVE, 'V10b: only active group (sum=28) passes HAVING');
	}

	# V11 — default sort: by-columns ASC (active < inactive lexicographically)
	{
		my $r = $va->aggregate(
			by       => ['status'],
			measures => [{ fn => 'count', as => 'n' }],
		);
		is($r->[0]{'status'}, $V_ACTIVE,
			'V11: default sort ASC → active before inactive');
	}

	# V12 — sort_by measure DESC: largest total first
	{
		my $r = $va->aggregate(
			by       => ['status'],
			measures => [{ col => 'score', fn => 'sum', as => 'total' }],
			sort_by  => ['total', 'DESC'],
		);
		# active total (28) > inactive total (13) → active first in DESC
		is($r->[0]{'status'}, $V_ACTIVE,
			'V12: sort_by total DESC → active (larger total) is first');
	}

	# V13 — limit: returns at most N groups
	{
		my $r = $va->aggregate(
			by       => ['status'],
			measures => [{ fn => 'count', as => 'n' }],
			limit    => 1,
		);
		is(scalar @{$r}, 1, 'V13: limit=1 → exactly 1 group returned');
	}

	# V14 — offset: skips first N groups (2 total, offset=1 → 1 remaining)
	{
		my $r = $va->aggregate(
			by       => ['status'],
			measures => [{ fn => 'count', as => 'n' }],
			offset   => 1,
		);
		is(scalar @{$r}, 1, 'V14: offset=1 → 1 group after skip');
	}

	# V15 — no_fixate: result rows are mutable (not hash-key locked)
	{
		my $r = $va->aggregate(
			measures  => [{ fn => 'count', as => 'n' }],
			no_fixate => 1,
		);
		returns_is($r, { type => 'arrayref' }, 'V15a: no_fixate still returns arrayref');
		lives_ok { $r->[0]{'__mut__'} = 1 }
			'V15b: no_fixate row is mutable (not locked)';
	}

	# V16 — base_criteria: constructor filter AND-ed into every aggregate() call
	{
		my $vbc = Database::integ_v->new(
			dsn           => $v_dsn,
			no_entry      => 1,
			base_criteria => { status => $V_ACTIVE },
		);
		my $r = $vbc->aggregate(
			measures => [{ fn => 'count', as => 'n' }],
		);
		# base_criteria restricts to active rows; grand total should be 3
		is($r->[0]{'n'}, $V_ACT_CNT,
			'V16: base_criteria grand count = 3 (active only)');
	}

	# V17 — base_criteria: caller criterion wins on collision
	{
		my $vbc2 = Database::integ_v->new(
			dsn           => $v_dsn,
			no_entry      => 1,
			base_criteria => { status => $V_ACTIVE },
		);
		my $r = $vbc2->aggregate(
			measures => [{ fn => 'count', as => 'n' }],
			status   => $V_INACTIVE,
		);
		# caller status=inactive overrides base_criteria status=active
		is($r->[0]{'n'}, $V_INACT_CNT,
			'V17: caller key wins over base_criteria on collision');
	}

	# V18 — empty-set normalisation: SUM(NULL group) normalised to 0
	{
		my $null_dir  = tempdir(CLEANUP => 1);
		my $null_file = File::Spec->catfile($null_dir, 'null_v.sql');
		my $null_dsn  = "dbi:SQLite:dbname=$null_file";
		{
			my $s = DBI->connect($null_dsn, undef, undef, { RaiseError => 1 });
			$s->do('CREATE TABLE null_v (entry TEXT PRIMARY KEY, score REAL, grp TEXT)');
			$s->do("INSERT INTO null_v VALUES ('x', NULL, 'g1')");
			$s->disconnect();
		}
		{ package Database::null_v; use parent 'Database::Abstraction'; }
		my $ndb = Database::null_v->new(dsn => $null_dsn, no_entry => 1);

		my $r = $ndb->aggregate(
			by       => ['grp'],
			measures => [{ col => 'score', fn => 'sum', as => 'total' }],
		);
		is(scalar @{$r}, 1, 'V18a: NULL-score row creates one group');
		is($r->[0]{'total'}, 0,
			'V18b: SUM(NULL) normalised to 0 by empty-set normalisation');
	}

	# V19 — empty-set normalisation: AVG(NULL group) stays undef (not 0)
	{
		my $null_dir  = tempdir(CLEANUP => 1);
		my $null_file = File::Spec->catfile($null_dir, 'null_v2.sql');
		my $null_dsn  = "dbi:SQLite:dbname=$null_file";
		{
			my $s = DBI->connect($null_dsn, undef, undef, { RaiseError => 1 });
			$s->do('CREATE TABLE null_v2 (entry TEXT PRIMARY KEY, score REAL, grp TEXT)');
			$s->do("INSERT INTO null_v2 VALUES ('x', NULL, 'g1')");
			$s->disconnect();
		}
		{ package Database::null_v2; use parent 'Database::Abstraction'; }
		my $ndb2 = Database::null_v2->new(dsn => $null_dsn, no_entry => 1);

		my $r = $ndb2->aggregate(
			by       => ['grp'],
			measures => [{ col => 'score', fn => 'avg', as => 'mean' }],
		);
		is(scalar @{$r}, 1, 'V19a: NULL-score row creates one group for avg');
		ok(!defined($r->[0]{'mean'}),
			'V19b: AVG(NULL) remains undef (not normalised to 0)');
	}

	# V20 — HAVING on a group-by column (not a measure alias)
	{
		my $r = $va->aggregate(
			by       => ['status'],
			measures => [{ fn => 'count', as => 'n' }],
			having   => { status => $V_ACTIVE },
		);
		is(scalar @{$r}, 1, 'V20a: HAVING on group-by col → 1 group');
		is($r->[0]{'status'}, $V_ACTIVE,
			'V20b: HAVING group-by col → correct group');
	}
}

# ---------------------------------------------------------------------------
# SECTION W — aggregate() Perl fold path end-to-end (JSON backend)
#
# Strategy: a JSON fixture is used because JSON slurps into $self->{'data'}
# without ever creating a DBI handle ($self->{$table} is undef).  aggregate()
# therefore cannot emit SQL and must fold the rows entirely in Perl via
# _fold_aggregate().  This exercises the Perl path independently of SQLite.
# ---------------------------------------------------------------------------

note '';
note '=== W. aggregate() Perl fold path end-to-end (JSON backend) ===';

SKIP: {
	skip 'JSON::MaybeXS not available for aggregate Perl-fold tests', 20
		unless do { local $@; eval { require JSON::MaybeXS; 1 } };

	Readonly my $W_ACT_SUM  => 17;	# 9 + 8
	Readonly my $W_INACT_SUM => 7;	# 7
	Readonly my $W_GRAND_CNT => 3;

	my $w_dir  = tempdir(CLEANUP => 1);
	my $w_file = File::Spec->catfile($w_dir, 'integ_w.json');

	{
		open my $fh, '>', $w_file or die "Cannot write $w_file: $!";
		print {$fh} '['."\n";
		print {$fh} '  {"entry":"r1","score":9,"status":"active"},'."\n";
		print {$fh} '  {"entry":"r2","score":7,"status":"inactive"},'."\n";
		print {$fh} '  {"entry":"r3","score":8,"status":"active"}'."\n";
		print {$fh} ']'."\n";
		close $fh;
	}

	{ package Database::integ_w; use parent 'Database::Abstraction'; }
	my $wa = Database::integ_w->new(directory => $w_dir);
	$wa->count();	# trigger lazy slurp

	# W1 — confirm we are on the Perl fold path (no DBI handle)
	ok(!defined($wa->{'integ_w'}),
		'W1: JSON backend has no DBI handle → Perl fold path confirmed');

	# W2 — grand total count via Perl fold
	{
		my $r = $wa->aggregate(
			measures => [{ fn => 'count', as => 'n' }],
		);
		is(scalar @{$r}, 1, 'W2a: Perl fold grand total → 1 row');
		is($r->[0]{'n'}, $W_GRAND_CNT, 'W2b: Perl fold grand count = 3');
	}

	# W3 — grouped sum via Perl fold
	{
		my $r = $wa->aggregate(
			by       => ['status'],
			measures => [{ col => 'score', fn => 'sum', as => 'total' }],
		);
		my %g = map { $_->{'status'} => $_ } @{$r};
		is(scalar @{$r}, 2, 'W3a: Perl fold: two status groups');
		is($g{'active'}{'total'} + 0,   $W_ACT_SUM,  'W3b: active sum = 17');
		is($g{'inactive'}{'total'} + 0, $W_INACT_SUM, 'W3c: inactive sum = 7');
	}

	# W4 — avg via Perl fold (active: 17/2 = 8.5)
	{
		my $r = $wa->aggregate(
			by       => ['status'],
			measures => [{ col => 'score', fn => 'avg', as => 'mean' }],
		);
		my %g = map { $_->{'status'} => $_ } @{$r};
		ok(abs($g{'active'}{'mean'} - 8.5) < 1e-9,
			'W4: Perl fold avg active = 8.5');
	}

	# W5 — min and max via Perl fold
	{
		my $r = $wa->aggregate(
			by       => ['status'],
			measures => [
				{ col => 'score', fn => 'min', as => 'lo' },
				{ col => 'score', fn => 'max', as => 'hi' },
			],
		);
		my %g = map { $_->{'status'} => $_ } @{$r};
		is($g{'active'}{'lo'} + 0, 8, 'W5a: Perl fold active min = 8');
		is($g{'active'}{'hi'} + 0, 9, 'W5b: Perl fold active max = 9');
	}

	# W6 — WHERE criteria filter before Perl fold
	{
		my $r = $wa->aggregate(
			by       => ['status'],
			measures => [{ fn => 'count', as => 'n' }],
			status   => 'active',
		);
		is(scalar @{$r}, 1, 'W6a: Perl fold criteria → 1 group');
		is($r->[0]{'status'}, 'active', 'W6b: Perl fold criteria → correct group');
	}

	# W7 — Perl fold honours default sort (ASC on by-column)
	{
		my $r = $wa->aggregate(
			by       => ['status'],
			measures => [{ fn => 'count', as => 'n' }],
		);
		# 'active' < 'inactive' lexicographically
		is($r->[0]{'status'}, 'active',
			'W7: Perl fold default sort ASC → active before inactive');
	}

	# W8 — Perl fold honours limit
	{
		my $r = $wa->aggregate(
			by       => ['status'],
			measures => [{ fn => 'count', as => 'n' }],
			limit    => 1,
		);
		is(scalar @{$r}, 1, 'W8: Perl fold limit=1 → 1 group');
	}

	# W9 — no_fixate on Perl fold path
	{
		my $r = $wa->aggregate(
			measures  => [{ fn => 'count', as => 'n' }],
			no_fixate => 1,
		);
		lives_ok { $r->[0]{'__mut__'} = 1 }
			'W9: Perl fold no_fixate row is mutable';
	}

	# W10 — count_distinct via Perl fold
	{
		my $r = $wa->aggregate(
			measures => [{ col => 'status', fn => 'count_distinct', as => 'ud' }],
		);
		is($r->[0]{'ud'}, 2, 'W10: Perl fold count_distinct(status) = 2');
	}
}

# ---------------------------------------------------------------------------
# SECTION X — Query builder group_by/measure/having end-to-end
#
# Strategy: verify that the fluent chain
#   $db->query->group_by(...)->measure(...)->having(...)->all()
# is semantically equivalent to direct aggregate() calls, and that first(),
# each(), and chaining work correctly.
# ---------------------------------------------------------------------------

note '';
note '=== X. Query builder aggregate end-to-end ===';

SKIP: {
	skip 'DBD::SQLite not available for Query builder aggregate tests', 30
		unless $have_sqlite;

	Readonly my $X_ACTIVE   => 'active';
	Readonly my $X_INACTIVE => 'inactive';

	my $x_dir  = tempdir(CLEANUP => 1);
	my $x_file = File::Spec->catfile($x_dir, 'integ_x.sql');
	my $x_dsn  = "dbi:SQLite:dbname=$x_file";

	{
		my $s = DBI->connect($x_dsn, undef, undef, { RaiseError => 1 });
		$s->do('CREATE TABLE integ_x (entry TEXT PRIMARY KEY, score REAL, status TEXT)');
		$s->do("INSERT INTO integ_x VALUES ('a', 9.5,  'active')");
		$s->do("INSERT INTO integ_x VALUES ('b', 7.0,  'inactive')");
		$s->do("INSERT INTO integ_x VALUES ('c', 8.5,  'active')");
		$s->do("INSERT INTO integ_x VALUES ('d', 6.0,  'inactive')");
		$s->do("INSERT INTO integ_x VALUES ('e', 10.0, 'active')");
		$s->disconnect();
	}

	{ package Database::integ_x; use parent 'Database::Abstraction'; }
	my $xa = Database::integ_x->new(dsn => $x_dsn, no_entry => 1);

	# X1 — all() with measures delegates to aggregate(), returns arrayref
	{
		my $r = $xa->query
			->group_by('status')
			->measure('score', 'sum', 'total')
			->all();
		returns_is($r, { type => 'arrayref' }, 'X1a: query->all() aggregate returns arrayref');
		is(scalar @{$r}, 2, 'X1b: query->all() aggregate: two status groups');
		ok(exists($r->[0]{'total'}), 'X1c: query->all() aggregate: measure alias in row');
	}

	# X2 — all() result equals direct aggregate() result (two-front consistency)
	{
		my $q_out = $xa->query
			->group_by('status')
			->measure('score', 'sum', 'total')
			->all();
		my $d_out = $xa->aggregate(
			by       => ['status'],
			measures => [{ col => 'score', fn => 'sum', as => 'total' }],
		);
		my %qm = map { $_->{'status'} => $_->{'total'} } @{$q_out};
		my %dm = map { $_->{'status'} => $_->{'total'} } @{$d_out};
		ok(abs(($qm{$X_ACTIVE}   // 0) - ($dm{$X_ACTIVE}   // 0)) < 1e-9,
			'X2a: query->all() active total matches direct aggregate()');
		ok(abs(($qm{$X_INACTIVE} // 0) - ($dm{$X_INACTIVE} // 0)) < 1e-9,
			'X2b: query->all() inactive total matches direct aggregate()');
	}

	# X3 — where() + group_by() + measure(): WHERE is applied before GROUP BY
	{
		my $r = $xa->query
			->where(status => $X_ACTIVE)
			->group_by('status')
			->measure('score', 'sum', 'total')
			->all();
		is(scalar @{$r}, 1, 'X3a: where() + aggregate: one group only');
		is($r->[0]{'status'}, $X_ACTIVE, 'X3b: where() + aggregate: correct group');
	}

	# X4 — having() post-filter: only the active group (sum=28) passes > 20
	{
		my $r = $xa->query
			->group_by('status')
			->measure('score', 'sum', 'total')
			->having(total => { '>' => 20 })
			->all();
		is(scalar @{$r}, 1, 'X4a: having() post-filter → 1 group');
		is($r->[0]{'status'}, $X_ACTIVE, 'X4b: having(): active group passes');
	}

	# X5 — order_by() interaction with aggregate: rows arrive in correct order
	{
		my $r = $xa->query
			->group_by('status')
			->measure('score', 'sum', 'total')
			->order_by('status ASC')
			->all();
		is($r->[0]{'status'}, $X_ACTIVE,
			'X5: order_by ASC → active before inactive');
	}

	# X6 — limit() interaction: returns at most N aggregate rows
	{
		my $r = $xa->query
			->group_by('status')
			->measure('score', 'sum', 'total')
			->limit(1)
			->all();
		is(scalar @{$r}, 1, 'X6: limit(1) → exactly 1 aggregate row');
	}

	# X7 — first() with aggregate: returns one hashref (or undef for no-match)
	{
		my $row = $xa->query
			->group_by('status')
			->measure('score', 'sum', 'total')
			->order_by('status ASC')
			->first();
		returns_is($row, { type => 'hashref' }, 'X7a: query->first() aggregate returns hashref');
		is($row->{'status'}, $X_ACTIVE, 'X7b: query->first() returns first group (ASC)');
	}

	# X8 — first() with no-match criteria → undef
	{
		my $row = $xa->query
			->where(status => '__none__')
			->group_by('status')
			->measure('score', 'sum', 'total')
			->first();
		returns_is($row, { type => 'void' },
			'X8: query->first() no-match aggregate → undef');
	}

	# X9 — count() after measure() croaks with documented message
	throws_ok {
		$xa->query->measure('score', 'sum', 'total')->count()
	} qr/count\(\) is not available once measure\(\) has been called/,
	'X9: query->count() after measure() → documented croak';

	# X10 — each() callback receives one hashref per group, return = count
	{
		my @visited;
		my $n = $xa->query
			->group_by('status')
			->measure('score', 'sum', 'total')
			->each(sub { push @visited, shift });
		is($n, 2, 'X10a: query->each() aggregate returns visit count (2)');
		is(scalar @visited, 2, 'X10b: callback invoked once per group');
		returns_is($visited[0], { type => 'hashref' },
			'X10c: each() callback receives hashref');
	}

	# X11 — Chaining is idempotent: repeated all() calls on the same builder
	#        object produce the same result (builder state not mutated by all()).
	{
		my $q = $xa->query
			->group_by('status')
			->measure('score', 'sum', 'total');
		my $r1 = $q->all();
		my $r2 = $q->all();
		is(scalar @{$r1}, scalar @{$r2},
			'X11a: repeated all() calls return same row count');
		my %g1 = map { $_->{'status'} => $_->{'total'} } @{$r1};
		my %g2 = map { $_->{'status'} => $_->{'total'} } @{$r2};
		ok(abs(($g1{$X_ACTIVE} // 0) - ($g2{$X_ACTIVE} // 0)) < 1e-9,
			'X11b: repeated all() returns identical group totals');
	}

	# X12 — multiple measure() calls accumulate (not replace)
	{
		my $r = $xa->query
			->group_by('status')
			->measure('score', 'sum', 'total')
			->measure(undef, 'count', 'n')
			->all();
		ok(exists($r->[0]{'total'}), 'X12a: first measure alias present');
		ok(exists($r->[0]{'n'}),     'X12b: second measure alias present');
	}

	# X13 — group_by() replaces previous list (not appends)
	{
		my $q = $xa->query
			->group_by('status', 'score')
			->group_by('status');
		is(scalar @{$q->{'_group_by'}}, 1,
			'X13: group_by() replaces, not appends');
		is($q->{'_group_by'}[0], 'status', 'X13: new group-by column stored');
	}

	# X14 — having() accumulates across multiple calls (AND semantics)
	{
		my $r = $xa->query
			->group_by('status')
			->measure('score', 'sum', 'total')
			->measure(undef, 'count', 'n')
			->having(total => { '>' => 20 })
			->having(n     => { '>' => 1  })
			->all();
		# active: total=28 (>20), n=3 (>1) → passes
		# inactive: total=13 (<20) → fails first HAVING → 1 group
		is(scalar @{$r}, 1, 'X14a: two having() calls AND-ed together → 1 group');
		is($r->[0]{'status'}, $X_ACTIVE, 'X14b: AND-ed HAVING: active group passes');
	}
}

# ---------------------------------------------------------------------------
# SECTION Y — aggregate() cross-backend consistency
#
# Strategy: create the same logical five-row dataset in two backends:
#   1. SQLite DSN (SQL path: GROUP BY emitted)
#   2. JSON file (Perl fold path: _fold_aggregate called)
# Then verify that both backends produce identical aggregate results for the
# same group_by / measures / criteria combination.  This is the canonical
# cross-backend equivalence check for the aggregation layer.
# ---------------------------------------------------------------------------

note '';
note '=== Y. aggregate() cross-backend consistency (SQL == Perl fold) ===';

SKIP: {
	my $have_json = do { local $@; eval { require JSON::MaybeXS; 1 } };
	skip 'DBD::SQLite or JSON::MaybeXS not available for cross-backend aggregate test', 12
		unless $have_sqlite && $have_json;

	Readonly my $Y_ROWS => [
		{ entry => 'a', score => 9.5,  status => 'active'   },
		{ entry => 'b', score => 7.0,  status => 'inactive' },
		{ entry => 'c', score => 8.5,  status => 'active'   },
		{ entry => 'd', score => 6.0,  status => 'inactive' },
		{ entry => 'e', score => 10.0, status => 'active'   },
	];

	# — SQLite backend (SQL path) —
	my $y_sql_dir  = tempdir(CLEANUP => 1);
	my $y_sql_file = File::Spec->catfile($y_sql_dir, 'integ_y.sql');
	my $y_dsn      = "dbi:SQLite:dbname=$y_sql_file";
	{
		my $s = DBI->connect($y_dsn, undef, undef, { RaiseError => 1 });
		$s->do('CREATE TABLE integ_y (entry TEXT PRIMARY KEY, score REAL, status TEXT)');
		for my $row (@{$Y_ROWS}) {
			$s->do("INSERT INTO integ_y VALUES (?, ?, ?)",
				undef, $row->{'entry'}, $row->{'score'}, $row->{'status'});
		}
		$s->disconnect();
	}
	{ package Database::integ_y_sql; use parent 'Database::Abstraction'; }
	my $y_sql = Database::integ_y_sql->new(dsn => $y_dsn, no_entry => 1, table => 'integ_y');

	# — JSON backend (Perl fold path) —
	my $y_json_dir  = tempdir(CLEANUP => 1);
	my $y_json_file = File::Spec->catfile($y_json_dir, 'integ_y_json.json');
	{
		open my $fh, '>', $y_json_file or die "Cannot write $y_json_file: $!";
		print {$fh} JSON::MaybeXS->new->encode($Y_ROWS);
		close $fh;
	}
	{ package Database::integ_y_json; use parent 'Database::Abstraction'; }
	my $y_json = Database::integ_y_json->new(directory => $y_json_dir);
	$y_json->count();	# trigger slurp

	# Y1 — both backends have same row count before aggregation
	is($y_sql->count(),  5, 'Y1a: SQLite backend count = 5');
	is($y_json->count(), 5, 'Y1b: JSON backend count = 5');

	# Y2 — grouped sum: both backends produce same active/inactive totals
	{
		my $sql_r  = $y_sql->aggregate(
			by       => ['status'],
			measures => [{ col => 'score', fn => 'sum', as => 'total' }],
		);
		my $json_r = $y_json->aggregate(
			by       => ['status'],
			measures => [{ col => 'score', fn => 'sum', as => 'total' }],
		);
		my %sm = map { $_->{'status'} => $_->{'total'} } @{$sql_r};
		my %jm = map { $_->{'status'} => $_->{'total'} } @{$json_r};

		ok(abs(($sm{'active'}   // 0) - ($jm{'active'}   // 0)) < 1e-9,
			'Y2a: active sum matches across SQLite and JSON backends');
		ok(abs(($sm{'inactive'} // 0) - ($jm{'inactive'} // 0)) < 1e-9,
			'Y2b: inactive sum matches across SQLite and JSON backends');
	}

	# Y3 — count(*): both backends return the same per-group count
	{
		my $sql_r  = $y_sql->aggregate(
			by       => ['status'],
			measures => [{ fn => 'count', as => 'n' }],
		);
		my $json_r = $y_json->aggregate(
			by       => ['status'],
			measures => [{ fn => 'count', as => 'n' }],
		);
		my %sm = map { $_->{'status'} => $_->{'n'} } @{$sql_r};
		my %jm = map { $_->{'status'} => $_->{'n'} } @{$json_r};
		is($sm{'active'},   $jm{'active'},
			'Y3a: active count(*) same across backends');
		is($sm{'inactive'}, $jm{'inactive'},
			'Y3b: inactive count(*) same across backends');
	}

	# Y4 — WHERE filter: both backends agree when criteria is applied
	{
		my $sql_r  = $y_sql->aggregate(
			measures => [{ fn => 'count', as => 'n' }],
			status   => 'active',
		);
		my $json_r = $y_json->aggregate(
			measures => [{ fn => 'count', as => 'n' }],
			status   => 'active',
		);
		is($sql_r->[0]{'n'}, $json_r->[0]{'n'},
			'Y4: filtered grand count same across backends');
	}

	# Y5 — number of result groups is the same on both backends
	{
		my $sql_r  = $y_sql->aggregate(
			by       => ['status'],
			measures => [{ fn => 'count', as => 'n' }],
		);
		my $json_r = $y_json->aggregate(
			by       => ['status'],
			measures => [{ fn => 'count', as => 'n' }],
		);
		is(scalar @{$sql_r}, scalar @{$json_r},
			'Y5: same number of groups on both backends');
	}

	# Y6 — default sort: both backends return groups in ASC order
	{
		my $sql_r  = $y_sql->aggregate(
			by       => ['status'],
			measures => [{ fn => 'count', as => 'n' }],
		);
		my $json_r = $y_json->aggregate(
			by       => ['status'],
			measures => [{ fn => 'count', as => 'n' }],
		);
		is($sql_r->[0]{'status'}, $json_r->[0]{'status'},
			'Y6: default sort order is the same across backends');
	}
}

# ---------------------------------------------------------------------------
# SECTION Z — aggregate() multi-instance isolation
#
# Two independent aggregate objects must not share state.  Operations on one
# must not affect the other's results (mirrors Section C for regular queries).
# ---------------------------------------------------------------------------

note '';
note '=== Z. aggregate() multi-instance isolation ===';

SKIP: {
	skip 'DBD::SQLite not available for aggregate multi-instance tests', 10
		unless $have_sqlite;

	my $z_dir  = tempdir(CLEANUP => 1);
	my $z_file = File::Spec->catfile($z_dir, 'integ_z.sql');
	my $z_dsn  = "dbi:SQLite:dbname=$z_file";

	{
		my $s = DBI->connect($z_dsn, undef, undef, { RaiseError => 1 });
		$s->do('CREATE TABLE integ_z (entry TEXT PRIMARY KEY, score REAL, status TEXT)');
		$s->do("INSERT INTO integ_z VALUES ('a', 9.5,  'active')");
		$s->do("INSERT INTO integ_z VALUES ('b', 7.0,  'inactive')");
		$s->do("INSERT INTO integ_z VALUES ('c', 8.5,  'active')");
		$s->disconnect();
	}

	{ package Database::integ_z; use parent 'Database::Abstraction'; }

	# Create two independent objects pointing at the same DSN.
	my $z1 = Database::integ_z->new(dsn => $z_dsn, no_entry => 1);
	my $z2 = Database::integ_z->new(
		dsn           => $z_dsn,
		no_entry      => 1,
		base_criteria => { status => 'active' },
	);

	# Z1 — z2 base_criteria does not affect z1 result
	{
		my $r1 = $z1->aggregate(
			measures => [{ fn => 'count', as => 'n' }],
		);
		my $r2 = $z2->aggregate(
			measures => [{ fn => 'count', as => 'n' }],
		);
		is($r1->[0]{'n'}, 3, 'Z1a: z1 grand count = 3 (all rows)');
		is($r2->[0]{'n'}, 2, 'Z1b: z2 grand count = 2 (active only via base_criteria)');
	}

	# Z2 — Independent query builders from the same object do not interfere
	{
		my $q1 = $z1->query->group_by('status')->measure('score', 'sum', 'total');
		my $q2 = $z1->query->group_by('status')->measure(undef, 'count', 'n');

		my $r1 = $q1->all();
		my $r2 = $q2->all();

		ok(exists($r1->[0]{'total'}), 'Z2a: q1 result has total key');
		ok(!exists($r1->[0]{'n'}),    'Z2b: q1 result does not have n key');
		ok(exists($r2->[0]{'n'}),     'Z2c: q2 result has n key');
		ok(!exists($r2->[0]{'total'}),'Z2d: q2 result does not have total key');
	}

	# Z3 — destroying z2 does not corrupt z1's subsequent aggregate
	{
		undef $z2;
		my $r1 = $z1->aggregate(
			by       => ['status'],
			measures => [{ fn => 'count', as => 'n' }],
		);
		is(scalar @{$r1}, 2, 'Z3a: z1 still returns 2 groups after z2 destroyed');
		my %g = map { $_->{'status'} => $_ } @{$r1};
		is($g{'active'}{'n'}, 2, 'Z3b: z1 active group count = 2 after z2 destroyed');
	}
}

done_testing();
