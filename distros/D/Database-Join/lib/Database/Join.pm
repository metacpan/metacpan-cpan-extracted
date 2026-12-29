package Database::Join;

# ABSTRACT: Combined view across two or more Database::Abstraction objects

use 5.010001;
use strict;
use warnings;
use autodie qw(:all);

use Carp qw(croak carp);
use File::Spec;
use List::Util qw(max);
use Log::Abstraction;
use Readonly;
use Scalar::Util qw(blessed looks_like_number);
use Object::Configure;
use Params::Get qw(get_params);
use Params::Validate::Strict qw(validate_strict);
use Sub::Protected;

# Named-pair keys accepted by add_database; kept here so the guard and the
# validate_strict schema cannot silently diverge.
Readonly::Array my @_ADD_DB_KEYS => qw(database join_column filter remove_columns);

# SQL comparison operators that are safe to interpolate into WHERE clauses.
# Scalar-binding operators: the value is always passed as a bind param (?), so
# no quoting or escaping is required on the value side.  LIKE and NOT LIKE are
# safe for the same reason — the pattern is bound, not interpolated.
Readonly::Hash my %SAFE_SQL_OPS => map { $_ => 1 } ('>', '<', '>=', '<=', '!=', '=', 'LIKE', 'NOT LIKE');

# List-membership operators whose criterion value is an arrayref.
# Each element is bound as a separate ?, so injection is impossible.
# (query-time IN/-in spellings are translated by _respell_list_ops)
# IN  with an empty list → WHERE 1=0 (no rows match, correct SQL semantics).
# NOT IN with an empty list → no WHERE term (all rows match, correct semantics).
Readonly::Hash my %SAFE_LIST_OPS => map { $_ => 1 } ('IN', 'NOT IN');

# Nullability operators: no bind parameter.  The hashref value is ignored —
# any value (undef, 1, ...) signals intent; only the key selects the operator.
# A bare undef criterion value (col => undef) also generates IS NULL.
Readonly::Hash my %SAFE_NOARG_OPS => map { $_ => 1 } ('IS NULL', 'IS NOT NULL');

# Key pushdown (array backend): the most primary keys that are passed to a
# secondary database as one { -in => [...] } criterion.  Each key is a bind
# parameter, and SQLite builds before 3.32 allow at most 999 in a statement.
# Past this, reading the whole secondary is no worse than several queries.
Readonly::Scalar my $MAX_PUSHDOWN_KEYS => 999;

# Database::Abstraction's spelling of SQL IN.  It croaks on 'IN'.
Readonly::Scalar my $DA_IN_OP => '-in';

# Spellings of the set operators, used by _respell_list_ops.
Readonly::Hash my %LIST_OP_TO_DA  => ('IN' => '-in', 'NOT IN' => '-not_in');
Readonly::Hash my %LIST_OP_TO_SQL => ('-in' => 'IN', '-not_in' => 'NOT IN');

# Sentinel for outer-join keys absent from the primary: a single pre-allocated
# [{}] shared across all keys and queries.  The inner loop copies the {} into
# %merged immediately, so the shared hashref is never mutated.
my $_EMPTY_PRIMARY_ROW = [{}];

# Valid aggregate functions for aggregate().  Lower-cased at validation time.
Readonly::Hash my %AGGREGATE_FNS => map { $_ => 1 } qw(sum avg min max count count_distinct);

# Valid operator names for the mandatory_filters {col, op, val} predicate format.
Readonly::Hash my %MANDATORY_FILTER_OPS => map { $_ => 1 }
	qw(eq ne lt lte gt gte like contains);

# SQL operator string for each mandatory_filter op (used in _sqlite_criteria).
Readonly::Hash my %MANDATORY_OP_SQL => (
	eq       => '=',
	ne       => '!=',
	lt       => '<',
	lte      => '<=',
	gt       => '>',
	gte      => '>=',
	like     => 'LIKE',
	contains => 'LIKE',
);

use version; our $VERSION = version->declare('0.012.1');

# Package-level cache for threads availability.  undef = not yet checked;
# 1 = available; 0 = not available.  Checked lazily on the first parallel
# query and never re-evaluated (require is cached in %INC after success).
my $HAS_THREADS;

# ---------------------------------------------------------------------------
# All user-facing strings route through this dictionary.  Supply an i18n
# object with a translate($key, @sprintf_args) method to localise them.
# ---------------------------------------------------------------------------
Readonly::Hash my %MESSAGES => (
	error_no_databases	=> 'At least one Database::Abstraction object is required',
	error_invalid_db	=> 'databases[%d] does not support the selectall_arrayref/columns interface',
	error_join_col_missing	=> 'join_column "%s" is absent from databases[%d] (%s)',
	error_col_conflict	=> 'Column "%s" exists in multiple databases; use the owning database directly or rename the column',
	error_remove_join_col	=> 'Cannot remove join_column "%s"; it is required for the join',
	warn_unknown_column	=> 'Column "%s" is not present in any configured database; criterion ignored',
	error_join_criterion	=> 'join => criteria are not supported on Database::Join (SQL JOINs target a single DA; use multiple DAs in the databases => [] constructor instead)',
	error_query_unsupported	=> 'query() chained builder is not supported on Database::Join (Database::Abstraction::Query targets a single DA, not the merged view); use selectall_arrayref, selectall_array, fetchrow_hashref, count, or each_row instead',
	error_group_by_unsupported => 'group_by() fluent chain is not supported on Database::Join (Database::Abstraction::Query targets a single DA, not the merged view); use aggregate() instead',
	error_execute_unsupported => 'execute() raw SQL is not supported on Database::Join',
	error_unknown_message	=> 'Unknown message key "%s"',
	error_invalid_prefix	=> 'collision_prefix[%d] must be a plain string, not a reference; passing a reference would leak a heap address into column names',
	error_invalid_backend	=> 'backend must be "array", "sqlite", or "auto"; got "%s"',
	error_sqlite_connect	=> 'Failed to open temporary SQLite database for join backend: %s',
	warn_schema_type_mismatch => 'column "%s" has type "%s" in database[%d] but type "%s" in database[%d]; use collision_prefix to preserve both values without silent type coercion',
	error_invalid_callback	=> 'each_row: first argument must be a code reference',
	error_aggregate_measures_required => 'aggregate: "measures" must be a non-empty arrayref',
	error_aggregate_measure_ref       => 'aggregate: measure must be a hashref, got %s',
	error_aggregate_fn_unknown        => 'aggregate: unknown measure function "%s"',
	error_aggregate_col_required      => 'aggregate: measure column is required for function "%s"',
	error_aggregate_col_unknown       => 'aggregate: column "%s" is not in the merged view',
	error_aggregate_as_required       => 'aggregate: measure "as" is required',
	error_aggregate_as_invalid        => 'aggregate: measure alias "%s" must be a plain word',
	error_aggregate_as_duplicate      => 'aggregate: duplicate measure alias "%s"',
	error_aggregate_as_collision      => 'aggregate: measure alias "%s" collides with a group-by column',
	error_aggregate_by_invalid        => 'aggregate: "by" must be an arrayref of column names',
	error_aggregate_having_key        => 'aggregate: having key "%s" is not a group-by column or measure alias',
	error_aggregate_having_operator   => 'aggregate: operator "%s" in having for key "%s" is not supported',
	warn_aggregate_sort_key           => 'aggregate: sort_by names "%s", which is not a group-by column or measure alias',
	warn_aggregate_non_numeric        => 'aggregate: column "%s" has %d non-numeric value(s), skipped, e.g. "%s"',
	error_mandatory_filter_ref        => 'mandatory_filters[%d] must be a hashref with col, op, and val keys',
	error_mandatory_filter_col        => 'mandatory_filters[%d]: column "%s" is not in the merged view',
	error_mandatory_filter_op         => 'mandatory_filters[%d]: op "%s" is not supported; use eq, ne, lt, lte, gt, gte, like, or contains',
);

=head1 NAME

Database::Join - Read-only combined view across two or more Database::Abstraction objects

=head1 VERSION

Version 0.012.1

=head1 SYNOPSIS

B<Basic two-database join>

    use Database::Join;

    # Step 1: create each component database the normal way
    # See Database::Abstraction
    my $customers = Database::Customers->new(directory => '/data');
    my $loyalty   = Database::Loyalty->new(directory  => '/data');

    # Step 2: combine them on the shared key column 'entry'
    my $join = Database::Join->new(
        databases   => [ $customers, $loyalty ],
        join_column => 'entry',
    );

    # Step 3: query exactly as you would a single Database::Abstraction object
    my $all_rows  = $join->selectall_arrayref();
    my $vip_rows  = $join->selectall_arrayref(tier => 'gold');
    my $one_row   = $join->fetchrow_hashref(entry => 'C001');
    my $total     = $join->count();
    my $col_names = $join->columns();

B<Hiding internal columns>

    my $join = Database::Join->new(
        databases      => [ $customers, $loyalty ],
        join_column    => 'entry',
        remove_columns => [ 'internal_id', 'audit_ts' ],
    );
    # 'internal_id' and 'audit_ts' never appear in results or columns()

B<join_map: when the key column has different names in each database>

    # $cities  (index 0) has a column called 'statecode' -- matches join_column
    # $stnames (index 1) has a column called 'entry'     -- different name

    my $join = Database::Join->new(
        databases   => [ $cities,  $stnames ],
        #                index 0   index 1
        join_column => 'statecode',
        join_map    => { 1 => 'entry' },  # index 1 calls its join key 'entry'
    );

    # All returned rows use 'statecode'; 'entry' is never exposed
    my $rows = $join->selectall_arrayref();

B<filters: permanently restrict a database's visible rows>

    # Only show orders placed more than 60 days ago, without repeating
    # the criterion on every query call.
    my $join = Database::Join->new(
        databases   => [ $customers, $orders ],
        join_column => 'entry',
        filters     => { 1 => { age_days => { '>' => 60 } } },
    );

    my $rows = $join->selectall_arrayref();                 # all old orders
    my $vip  = $join->selectall_arrayref(tier => 'gold');   # old + gold tier

B<Inner and outer join types>

    my $inner = Database::Join->new(
        databases   => [ $customers, $loyalty ],
        join_column => 'entry',
        join_type   => 'inner',   # only keys present in BOTH databases
    );

    my $outer = Database::Join->new(
        databases   => [ $customers, $loyalty ],
        join_column => 'entry',
        join_type   => 'outer',   # all keys from EITHER database
    );

B<Building the view incrementally with add_database>

    my $join = Database::Join->new(
        databases   => [ $customers ],
        join_column => 'entry',
    );

    $join->add_database($loyalty)
         ->add_database($scores, remove_columns => ['raw_score']);

B<AUTOLOAD column shortcut>

    # Returns the 'name' value for entry 'C001' (scalar context)
    my $name = $join->name(entry => 'C001');

    # Returns all 'tier' values (list context)
    my @tiers = $join->tier();

B<aggregate(): GROUP BY across the merged view>

    # Count and total score per tier, highest total first
    my $rows = $join->aggregate(
        by       => ['tier'],
        measures => [
            { col => 'score', fn => 'sum',   as => 'total' },
            {                 fn => 'count', as => 'n'     },
        ],
        sort_by  => ['total', 'DESC'],
        having   => { total => { '>' => 100 } },
    );
    # => [ { tier => 'gold', total => 183, n => 2 }, ... ]

    # Grand total across the whole view (no 'by' key)
    my $summary = $join->aggregate(
        measures => [{ fn => 'count', as => 'n' }],
    );
    # => [ { n => 42 } ]

B<AmberDB tables, and a directory on another computer>

    # Needs Database::Abstraction 0.59 or later.  An AmberDB table has no
    # header row, so name the fields with column_names (otherwise they are
    # called field1, field2, ...).  The first field is the key ("entry").
    my $people = Database::people->new(
        directory    => '/data/amber',
        column_names => [ 'name', 'city', 'age' ],
    );

    # 'host:path' means "this directory on that computer".  Database::Abstraction
    # fetches the files over SSH.  'user@host:path' also works.
    my $cities = Database::cities->new(directory => 'data.example.com:/srv/tables');

    my $join = Database::Join->new(
        databases   => [ $people, $cities ],
        join_column => 'entry',
    );

B<SQLite join backend for large datasets>

    # 'auto' (default): switches to SQLite automatically above the threshold
    my $join = Database::Join->new(
        databases      => [ $customers, $loyalty ],
        join_column    => 'entry',
        backend        => 'auto',          # default
        max_array_rows => 50_000,          # use SQLite when combined rows > 50,000
    );

    # Always use SQLite -- useful when you know the data is large
    my $join = Database::Join->new(
        databases   => [ $customers, $loyalty ],
        join_column => 'entry',
        backend     => 'sqlite',
        tmpdir      => '/fast/nvme/tmp',   # optional: faster temp disk
    );

    # Always use the original in-memory path
    my $join = Database::Join->new(
        databases   => [ $customers, $loyalty ],
        join_column => 'entry',
        backend     => 'array',
    );

=head1 DESCRIPTION

C<Database::Join> merges two or more L<Database::Abstraction> objects into a
single logical, read-only view.  Each component database is queried
independently through its own C<Database::Abstraction> interface.  The results
are combined using a shared key column (C<join_column>).
In effect, this means that you can view data from more than one database using
an intuitive, non-SQL interface.

Every storage format that C<Database::Abstraction> supports works as a
component database: CSV, PSV, TSV, SQLite, JSON, XML, XLSX, AmberDB,
BerkeleyDB, HTML URL, JSON URL, or any custom subclass.  Component databases
may mix formats within the same join.

The way a component database finds its data is the business of
C<Database::Abstraction>, not of this module.  For example, from
C<Database::Abstraction> 0.59 a table may be an AmberDB file, and its
C<directory> argument may be written as C<hostname:path> or
C<user@hostname:path> (not on Windows).  Such tables join exactly like any
other.  From C<Database::Abstraction> 0.60 a table may also be read from a
zip archive (C<name.csv.zip>, C<name.db.zip>, C<name.zip>, or
C<< filename => 'x.zip' >>), which joins like an unzipped file (C<t/zip.t>).
Build each one first, then give them to C<new()>.

The module exposes the same read-only API as C<Database::Abstraction>:
C<selectall_arrayref>, C<selectall_array>, C<fetchrow_hashref>, C<count>,
C<columns>, C<schema>, C<updated>, C<set_logger>, and the AUTOLOAD column
shortcut.  Callers do not need to know how many underlying databases are
involved.

Think of it as a virtual database table that is assembled on demand from
several real tables, one per component database.

B<Join backends>

By default (C<backend =E<gt> 'auto'>), C<Database::Join> first checks the
combined source row count.  For small datasets (up to C<max_array_rows>,
default 10,000 rows) it merges entirely in Perl memory.  For larger datasets it
automatically spills source rows into a temporary SQLite database and executes
a single SQL JOIN there, keeping peak RAM to roughly one times the source data
size instead of three.  You can also force either path unconditionally with
C<backend =E<gt> 'sqlite'> or C<backend =E<gt> 'array'>.

B<Key pushdown (array backend)>

Under a C<left> or C<inner> join, only secondary rows whose key is one of the
primary's can appear in the result.  So once the primary has been read, each
secondary that has no criterion on its join column is asked for just those
keys, as C<< { -in => [ ... ] } >> on its local join column, instead of being
read in full.  Joining a few hundred primary rows to a large secondary table
then costs a few hundred rows, not the whole table.  Pushdown is skipped when:

=over 4

=item * the join is C<outer>, which needs every secondary key;

=item * the primary has no rows, or more than 999 keys (the bind-parameter
limit of older SQLite builds; past that, reading the whole table is no worse);

=item * the query already has a criterion on the join column, which then
stands as given;

=item * the secondary's C<selectall_arrayref> is not
C<Database::Abstraction>'s own.  A subclass that overrides it, or another
object implementing the interface, may not understand C<-in>.

=back

If the secondary croaks on the C<-in> query, it is read in full instead.  The
result is the same either way.  Pushdown only narrows what is fetched; it never
counts as the secondary's own criterion, so it can't turn a C<left> join into
an C<inner> one.

=head2 Join semantics

The C<join_type> parameter controls what happens when a particular key value
exists in some component databases but not all:

=over 4

=item C<left> (the default)

All rows from the I<primary> (first) database are returned.  Columns from
subsequent databases are included where a matching row is found, and simply
absent from the hashref where there is no match.  If you are familiar with
SQL, this is a LEFT OUTER JOIN on the first table.

=item C<inner>

Only rows whose join-column value is present in I<every> component database
are returned.  This is equivalent to a SQL INNER JOIN.

=item C<outer>

Every join-column value found in I<any> component database is returned.
Columns from databases that do not have that key value are absent from the
merged row.  This is a FULL OUTER JOIN.

=back

B<Important override rule:> whenever you pass a query criterion for a column
that belongs to a secondary database, that database automatically acts as an
inner-join partner for that query only -- regardless of C<join_type>.  This
gives WHERE-clause semantics.  For example, if you have a LEFT join but query
C<< tier => 'gold' >> on a secondary database, only rows whose secondary entry
has tier = 'gold' are returned (rows with no secondary entry are excluded, just
as a WHERE clause would exclude them).

=head2 Column ownership and routing

At construction time, C<Database::Join> calls C<columns()> on each component
database and builds an internal index that maps every column name to the
database that owns it.

When you pass criteria to a query method, each key-value pair is automatically
routed to the right database.  You never need to say which database a column
belongs to.

The C<join_column> is special: criteria on it are broadcast to I<all>
databases so that each database fetches only the relevant rows before the
in-memory merge.

When the same non-join column name exists in more than one database, the
I<last> database in the C<databases> array wins by default: its value
overwrites earlier ones in merged rows.  Use C<collision_prefix> to
preserve both values under distinct names instead.

=head1 LIMITATIONS

=over 4

=item Memory usage (array backend)

When C<backend> is C<'array'> (or C<'auto'> and the dataset is small), all
matching rows are fetched into Perl memory.  Key pushdown (see
L</DESCRIPTION>) limits a secondary to the primary's keys under C<left> and
C<inner> joins, but an C<outer> join, or a primary with more than 999 keys,
still reads every secondary row.  Peak RAM is roughly three times
the source data size.  For large datasets use C<backend =E<gt> 'sqlite'>, or
leave C<backend =E<gt> 'auto'> and set C<max_array_rows> appropriately.

=item SQLite backend uses a persistent cache file

When the SQLite path is active, a single C<.db> file with a randomly generated
name (chosen by C<File::Temp> to avoid collisions) is created in C<tmpdir> the
first time a query runs on a given C<Database::Join> object.  Source data is
spilled into that file once; subsequent queries against the same object reuse
the file without re-fetching the source data.

The cache is automatically invalidated and rebuilt whenever any source
database's C<updated()> timestamp changes (indicating new data), or when
C<add_database()> is called.

The file is deleted when the C<Database::Join> object is destroyed (typically
when it goes out of scope).  At any given moment no more than one such file
exists per object.  The directory must be writable and have enough free space
for the full source data (once, not per-query).

=item No chained builder or raw SQL

C<query()> and C<execute()> are not implemented.  Use C<selectall_arrayref>
or C<fetchrow_hashref> instead.

=item Single-column equi-join only

Joining on more than one column simultaneously, or on expressions, is not
supported.  When the join key has different names in different databases,
use C<join_map> to declare each database's local column name.

=item Sort order

Results are sorted ascending by C<join_column> by default.  Pass
C<< sort_by => 'colname' >> (or C<< sort_by => ['colname', 'DESC'] >>)
to any query method to override this.  The array path uses string comparison
(C<cmp>); for accurate numeric ordering on large datasets use the SQLite
backend, which sorts natively by type.

=item count() on the array backend fetches all rows

On the array backend, C<count()> executes the full in-memory join and counts
the resulting rows in Perl; no C<COUNT(*)> is pushed to the component
databases.  On the SQLite backend, C<count()> executes a C<SELECT COUNT(*)>
SQL query against the cached join tables, avoiding a full row transfer.

=back

=head1 COMMON PITFALLS

=over 4

=item The join_column must exist in every component database

If even one database is missing the join key column, C<new()> (or
C<add_database()>) will C<croak> immediately.  Use C<join_map> when the
column has a different local name in some databases.

=item Criteria on a removed column are silently dropped

If you call C<remove_column('tier')> and later query
C<< selectall_arrayref(tier => 'gold') >>, the criterion is ignored (with a
C<carp> warning) and all rows are returned.  Always pass criteria before
removing columns, or restructure your code to avoid this.

=item You cannot remove the join column

C<< $join->remove_column($join->join_column) >> will C<croak>.  The join key
is required for the merge to work.

=item Left join does not guarantee all columns are populated

Under a LEFT join, rows from the primary database that have no matching row
in a secondary database will be returned with I<no keys> from that secondary
database.  Accessing C<< $row->{score} >> on such a row returns C<undef> --
not zero, not an empty string.  Always test C<defined $row->{score}> rather
than just C<$row->{score}> when the secondary match is optional.

=item Filters act as inner-join partners

Any database that has a C<filters> entry is promoted to an inner-join partner,
regardless of C<join_type>.  A row whose join-key value does not appear in
the filtered database's result is removed from the merged output entirely, not
merely missing its secondary columns.  This is intentional but can be
surprising if you expected LEFT join semantics.

=item Criteria-merging replaces scalar filters

When both a base filter and a query criterion target the same column, and both
are operator hashrefs (e.g. C<< { '>' => 60 } >>), the operators are combined
(AND semantics).  But if the query criterion is a plain scalar (e.g.
C<< score => 75 >>), it I<replaces> the base filter for that column entirely --
the base filter is ignored for that query.

=item AUTOLOAD sees the full merged join when filters or join_map are active

When either C<filters> or C<join_map> is in effect, the AUTOLOAD shortcut
(C<< $join->columnname(...) >>) runs the full join query rather than
delegating directly to the owning database.  This is necessary for correctness
but means the result respects all active filters and join-key translations,
which may differ from what the owning database would return on its own.

=item Duplicate column names: last database wins (unless collision_prefix is set)

When two component databases each have a column called C<notes>, the second
database's value silently overwrites the first in every merged row.  Use
C<collision_prefix => { 1 => 'right' }> to publish the second database's
C<notes> as C<right.notes> so both values survive, or use C<remove_columns>
(or C<remove_column>) to drop the unwanted duplicate entirely.

=item Mutating the filters hashref after construction has no effect

C<Database::Join> deep-copies the C<filters> hashref (and any C<filter>
passed to C<add_database>) at the moment of construction.  The original hashref
you passed in is never stored.  If you later modify it -- for example, to
tighten or loosen a filter criterion -- the joined view is I<not> affected.
Construct a new C<Database::Join> object, or use a component
C<Database::Abstraction> that supports dynamic filter modification.

=item auto mode may always use the array path for some DAs

C<backend =E<gt> 'auto'> counts rows cheaply only when each component database
either implements C<dbi_source()> (SQLite-backed) or directly defines a
C<count()> method in its own package.  A DA that merely I<inherits> C<count()>
from C<Database::Abstraction> is treated as uncountable, because the parent
class C<count()> expects a key argument and behaves differently from a
"return total row count" function.  In that case C<Database::Join>
conservatively uses the array path for the whole query, even if the dataset is
large.  To opt in to the SQLite path for such a DA, either add your own
C<count()> override that returns the total row count, implement C<dbi_source()>,
or use C<backend =E<gt> 'sqlite'> unconditionally.

=item dbi_source() ATTACH is unconditional - query-time criteria go into WHERE

When a component database implements C<dbi_source()>, C<Database::Join> always
uses the zero-copy ATTACH path, I<even when the current query includes criteria
for columns in that database>.  The criteria are translated into parameterised
SQL C<WHERE> clauses applied against the ATTACHed table; no row-level copy is
performed.  (Prior to 0.005.0 the presence of any query-time criteria would
force a spill; that restriction has been removed.)

=item Broadcast join-column criterion does not force secondaries into inner-join

When a caller passes a join-column criterion (e.g. C<entry =E<gt> 'k1'>),
C<Database::Join> broadcasts it to all component databases so each DA can
filter its fetch to the requested key.  Prior to 0.006.0 this broadcast was
incorrectly counted as "having criteria" for secondary databases, causing
C<left> and C<outer> joins to silently behave as C<inner> joins when a
join-column criterion was present.  The fix: only non-join-column criteria
(e.g. column filters from the caller or base C<filters =E<gt> {...}>) promote
a secondary to inner-join status.  The broadcast itself is now a transparent
key-range selector that does not affect join semantics.

=item LIKE and NOT LIKE work on the SQLite path; other pattern operators do not yet

C<LIKE> and C<NOT LIKE> are supported on the SQLite backend only.
C<IN> and C<NOT IN> are accepted on both backends, but on the array backend
Database::Abstraction can only apply them to a table it queries through DBI
(for example SQLite or MariaDB).  A table it has read into memory, such as
a CSV, TSV, JSON or AmberDB file, supports only exact matches there; use
C<< backend => 'sqlite' >> for operator criteria on such tables.  C<LIKE>/C<NOT LIKE> take a scalar pattern; C<IN>/C<NOT IN> take an
arrayref of values.  All are injection-safe because values are passed as bind
parameters, never interpolated.

    # LIKE
    my $rows = $join->selectall_arrayref(name => { LIKE => 'A%' });

    # IN
    my $rows = $join->selectall_arrayref(tier => { IN => ['gold', 'silver'] });

    # NOT IN
    my $rows = $join->selectall_arrayref(tier => { 'NOT IN' => ['bronze'] });

Both backends accept either spelling: C<IN>/C<NOT IN> (SQL) or
C<-in>/C<-not_in> (Database::Abstraction).  Each is translated to what the
backend underneath expects, so the same query works whichever backend is
chosen.  Only the criteria passed to a query are translated, not those given
to C<filters>, which go to the component database as written.

C<IN> with an empty arrayref matches no rows (SQL semantics: C<IN ()> is
always false).  C<NOT IN> with an empty arrayref matches all rows (no
constraint added).

C<IS NULL> and C<IS NOT NULL> are supported on the SQLite backend using an
explicit operator hashref:

    my $rows = $join->selectall_arrayref(score => { 'IS NULL'     => undef });
    my $rows = $join->selectall_arrayref(score => { 'IS NOT NULL' => 1    });

The hashref value is ignored; only the key selects the operator.  A bare
C<undef> criterion value (C<< score => undef >>) also generates C<IS NULL>
on the SQLite path.  Note: on the in-memory array path, the component DA
may treat an C<undef> criterion value as C<< no filter >> rather than
C<IS NULL>, so use the explicit hashref form for consistent behaviour
across backends.

Any operator not in the supported set is skipped on the SQLite path with a
C<carp> warning.  The array path forwards all operators to the component DA
unchanged, which may or may not honour them.

=item Temp file directory must be writable and have free space

The SQLite path creates one temporary C<.db> file per C<Database::Join> object
in C<tmpdir> (default: C<File::Spec-E<gt>tmpdir()>, usually C</tmp> on Unix).
The filename is randomly generated by C<File::Temp> -- you cannot predict it,
only the directory is under your control.  The file is created on the first
query and kept alive until the object is destroyed; it is not re-created on
every query call.  If the directory is not writable, or the filesystem is full,
the call will C<croak> with C<error_sqlite_connect>.  Check permissions and
free space if you see that error.

=item C<join =E<gt>> criteria are not supported

C<Database::Abstraction> accepts a C<join =E<gt> { table =E<gt> ..., on =E<gt> ... }>
key in its criteria hashrefs to express an SQL JOIN within a single table.
C<Database::Join> cannot route this to a component DA meaningfully: the merged
view has no concept of a single underlying table.  Passing C<join =E<gt>> to any
query method will C<croak> with C<error_join_criterion>.

B<Fix:> Model the joined table as a separate C<Database::Abstraction> object and
add it to the C<databases =E<gt> []> list.  Use C<join_column> or C<join_map> to
specify the shared key.

=item aggregate(): omitting C<by> gives a grand total, not an error

Calling C<aggregate()> without a C<by> key (or with C<< by => [] >>) does
I<not> croak.  It returns a single-element arrayref containing one row with
all the computed measure aliases.  This is a grand total over the entire view
(possibly filtered by any extra criteria you pass).

    my $total = $join->aggregate(measures => [{ fn => 'count', as => 'n' }]);
    # $total->[0]{n} is the total row count

If you expected multiple rows and got one, you probably forgot the C<by> key.

=item aggregate(): non-numeric values behave differently across backends

On the array backend (C<backend =E<gt> 'array'>), any non-numeric value in a
column targeted by C<sum> or C<avg> is I<skipped> (not counted, not coerced),
and a C<carp> warning C<warn_aggregate_non_numeric> is emitted.  On the SQLite
backend, non-numeric values are silently coerced to C<0.0> via SQL C<CAST>.
The two backends therefore produce different numeric totals when the data
contains non-numeric values.  Clean your data first if you need consistent
results across backends, or choose a backend explicitly.

=item aggregate(): C<BETWEEN> is not supported in C<having>

The C<having> hashref uses the same operator vocabulary as C<selectall_arrayref>,
which does not include C<BETWEEN>.  Write a range as two explicit constraints:

    # Correct
    having => { total => { '>=' => 10, '<=' => 50 } }

    # Wrong -- will croak with error_aggregate_having_operator
    having => { total => { BETWEEN => [10, 50] } }

=item aggregate(): C<count> without C<col> counts all rows, not distinct non-NULL values

A measure with C<< fn => 'count' >> and no C<col> key emits C<COUNT(*)> on the
SQLite backend (or counts every row in Perl).  This counts rows that have
C<undef>/NULL in other columns too.  To count only rows where a specific
column is non-NULL, or to count distinct values, use C<count_distinct>:

    # Count rows with a non-NULL 'score' (one way -- use a pre-filter)
    measures => [{ col => 'score', fn => 'count_distinct', as => 'distinct_scores' }]

=item aggregate(): the result is never cached

Unlike C<selectall_arrayref> (which benefits from the SQLite file cache on
repeated identical calls), C<aggregate()> always re-executes.  If your
aggregation is expensive and the data changes infrequently, cache the result
yourself using C<updated()> as a staleness signal.

=item distinct => 1 without columns returns full rows, not a column projection

C<< distinct => 1 >> alone deduplicates on I<all> columns of the merged row.
If you want a distinct list of values for a single column (e.g. all unique
tiers), you B<must> supply C<< columns => ['tier'] >> as well.  Without
C<columns>, every column participates in the key used to detect duplicates,
which means two rows that differ in any column (e.g. C<entry>) are never
considered duplicates, and the result will be the same as without C<distinct>.

=item distinct => 1 with columns projects rows to those columns

When C<columns> is supplied alongside C<distinct>, each returned row contains
I<only> the named columns -- all other columns are dropped.  The projection
happens before deduplication, so the result set may be smaller than the full
merged row count.  If you need the full row I<and> want to know unique values,
run two separate queries or post-process in Perl.

=item mandatory_filters must never come from user-supplied input

The predicates in C<mandatory_filters> form an enforcement boundary.  They must
come from a trusted server-side source (a session store, a policy table, or
hard-coded application configuration) -- never from URL parameters, form fields,
HTTP headers, or other user-controlled input.  A hostile user who can control
a mandatory_filters predicate can widen it to C<{ col => 'status', op => 'ne',
val => 'NONEXISTENT' }> and receive all rows regardless of status.

=item mandatory_filters uses string comparison on the array path

On the array backend, all C<mandatory_filters> comparisons (including C<lt>,
C<lte>, C<gt>, C<gte>) are I<lexicographic string comparisons>, not numeric.
C<< { col => 'score', op => 'gt', val => 9 } >> will match a score of C<'10'>
only if C<'10' gt '9'> is true -- which it is not (C<'1' lt '9'>).  Use the
SQLite backend (C<< backend => 'sqlite' >>) when numeric comparisons are needed,
as SQLite uses the column's declared type for ordering.

=item Numbers from a file are compared as text unless the file declares types

A CSV, TSV, JSON or AmberDB table has no column types, so its values are text.
Both backends then compare them as text: C<7> sorts after C<40>, and
C<< age => { '>' => 40 } >> also matches C<7>.  The same is true of
C<sort_by> on the array backend.  If you need numeric order, store the values
with the same number of digits (C<07>, C<40>), or use a component database
that has real column types, such as SQLite.

=item IN and NOT IN need a table that the database can query

C<IN>, C<NOT IN>, C<-in> and C<-not_in> are both accepted and are translated
for you.  But on the array backend, C<Database::Abstraction> can only apply an
operator (this includes C<< { '>' => 5 } >> and C<LIKE>) to a table it
queries through DBI, for example SQLite or MariaDB.  A table that it has read
into memory (CSV, TSV, JSON, AmberDB) can match only exact values, and the
query dies with a C<prepare_cached> error on an undefined handle.  Use
C<< backend => 'sqlite' >> for operator criteria over such tables.  The
translation applies to criteria passed to a query; C<filters> and
C<base_criteria> are handed to the component database as written.

=item host:path directories are not available on Windows

C<hostname:path> is a C<Database::Abstraction> feature, and it is only
recognised when no directory of that name exists on your own computer.  It is
not recognised on Windows, where C<C:\data> would look like a host name.  A
Windows UNC path such as C<\\server\share> is read directly instead.

=back

=head1 METHODS

=head2 new

=head3 SYNOPSIS

    my $join = Database::Join->new(
        databases         => [ $db1, $db2 ],
        join_column       => 'entry',
        join_type         => 'left',
        join_map          => { 1 => 'local_col' },
        filters           => { 1 => { score => { '>' => 60 } } },
        base_criteria     => { active => 1 },
        mandatory_filters => [{ col => 'region', op => 'eq', val => 'West' }],
        collision_prefix  => { 1 => 'right' },
        remove_columns    => [ 'email', 'internal_id' ],
        backend           => 'auto',        # 'auto' | 'sqlite' | 'array'
        max_array_rows    => 10_000,        # threshold for 'auto' mode
        tmpdir            => '/tmp',        # directory for temp SQLite file
        logger            => $log,
        i18n              => $locale,
    );

=head3 DESCRIPTION

Constructs and returns a new C<Database::Join> object.

Each element of C<databases> must be an already-instantiated subclass of
C<Database::Abstraction>.  The constructor calls C<columns()> on every
database to build an internal column-routing table and verifies that
C<join_column> (or its local alias from C<join_map>) is present in each one.

Columns listed in C<remove_columns> are hidden immediately: they do not appear
in C<columns()>, C<schema()>, or any returned row hashref.  This is equivalent
to calling C<remove_column> once per name after construction.

=head3 API SPECIFICATION

=head4 Input

    databases      => { type => 'arrayref', required => 1 }
                      # One or more Database::Abstraction subclass objects.
                      #
                      # DOMAIN -- EP valid:   non-empty arrayref of blessed DA subclasses.
                      # DOMAIN -- EP invalid: scalar, hashref, or absent => croak.
                      # DOMAIN -- BVA size:   minimum 1 element; no documented upper bound.
                      # DOMAIN -- BVA elem:   each element must pass isa('Database::Abstraction').

    join_column    => { type => 'string',   optional => 1, default => 'entry' }
                      # The column name shared by all databases (the join key).
                      #
                      # DOMAIN -- EP valid:   any non-empty string present in every component DA.
                      # DOMAIN -- EP invalid: column absent from any DA => croak join_col_missing.
                      # DOMAIN -- BVA:        empty string '' is treated as a column name and
                      #                       will croak if (as expected) it is absent from every DA.
                      # DOMAIN -- NOTE:       matching is case-sensitive and exact.

    join_type      => { type => 'string',   optional => 1, default => 'left',
                        enum => ['inner', 'left', 'outer'] }
                      # Controls which keys appear in the result when not all
                      # databases share the same key values.
                      #
                      # DOMAIN -- EP valid:   exactly 'inner', 'left', or 'outer'.
                      # DOMAIN -- EP invalid: any other string including 'INNER', 'LEFT',
                      #                       'OUTER' (enum check is case-sensitive), 'cross',
                      #                       or '' => croak from validate_strict.

    join_map       => { type => 'hashref',  optional => 1 }
                      # Zero-based database index => local column name.
                      # See the join_map section for full details.
                      #
                      # DOMAIN -- EP valid:   hashref values must be plain strings.
                      # DOMAIN -- EP invalid: reference value (hashref, arrayref, coderef, etc.)
                      #                       => croak; the guard prevents heap-address leakage.
                      # DOMAIN -- BVA:        out-of-range keys (beyond the databases array) are
                      #                       silently ignored.

    filters        => { type => 'hashref',  optional => 1 }
                      # Zero-based database index => criteria hashref.
                      # Permanent row restrictions on individual databases.
                      # See the filters section for full details.

    base_criteria  => { type => 'hashref',  optional => 1 }
                      # Column name => value hashref.
                      # Permanent criteria applied to every query, specified by
                      # column name rather than database index.  Each key must
                      # be a column that appears in the merged view (or the
                      # join_column); each value is a plain scalar or an
                      # operator hashref in the same format as
                      # selectall_arrayref accepts.  Criteria are automatically
                      # routed to the database that owns each column (same
                      # routing used by selectall_arrayref).
                      # Equivalent to filters but more convenient when you know
                      # the column name but not which database index owns it.
                      # When a column appears in both base_criteria and filters,
                      # the filters entry takes precedence.
                      # See the base_criteria section for full details.
                      #
                      # DOMAIN -- EP valid:   hashref of column-name => scalar or
                      #                       operator-hashref pairs.  Unknown column
                      #                       names emit warn_unknown_column (carp)
                      #                       and are silently dropped.
                      # DOMAIN -- EP invalid: non-hashref value => croak from
                      #                       validate_strict.
                      # DOMAIN -- BVA:        {} empty hashref is a safe no-op.

    collision_prefix => { type => 'hashref', optional => 1 }
                      # Zero-based database index (>0) => prefix string.
                      # When a secondary database has a column that collides
                      # with a column already present in the merged view, the
                      # secondary column is published as "$prefix.$col" instead
                      # of silently overwriting the earlier value.
                      # Index 0 entries are silently ignored.
                      # Omitting this parameter preserves the original
                      # last-database-wins behaviour.
                      # See the collision_prefix section for full details.
                      #
                      # DOMAIN -- EP valid:   absent or {} => last-database-wins (no change).
                      # DOMAIN -- EP valid:   { N => 'prefix' } where N > 0 => colliding
                      #                       columns from DB[N] published as "$prefix.$col";
                      #                       non-colliding columns from the same DB added plain.
                      # DOMAIN -- EP note:    index-0 entries are silently ignored.
                      # DOMAIN -- Invariant:  join_column is never prefixed regardless of
                      #                       collision_prefix configuration.

    remove_columns => { type => 'arrayref', optional => 1 }
                      # Column names to hide from the merged view.
                      #
                      # DOMAIN -- EP valid:   arrayref of any strings; non-existent columns
                      #                       are silently ignored (idempotent).
                      # DOMAIN -- EP invalid: join_column itself => croak remove_join_col.
                      # DOMAIN -- BVA:        [] empty arrayref is a safe no-op.

    backend        => { type => 'string',   optional => 1, default => 'auto',
                        enum => ['array', 'sqlite', 'auto'] }
                      # Controls which join strategy is used.
                      #   'auto'   -- (default) use 'array' when combined source row count
                      #              <= max_array_rows, 'sqlite' otherwise.
                      #   'sqlite' -- always spill to a temporary SQLite database.
                      #   'array'  -- always use the in-memory merge path.
                      #
                      # DOMAIN -- EP valid:   'array', 'sqlite', or 'auto' (case-sensitive).
                      # DOMAIN -- EP invalid: any other string => croak error_invalid_backend.
                      # DOMAIN -- Default:    'auto'.

    max_array_rows => { type => 'integer',  optional => 1, default => 10_000 }
                      # Row-count threshold for 'auto' mode.  When the combined
                      # source row count exceeds this value, the SQLite path is used.
                      # Ignored when backend is 'array' or 'sqlite'.
                      #
                      # DOMAIN -- EP valid:   any non-negative integer.
                      # DOMAIN -- BVA:        0 means always use SQLite (all counts exceed 0).
                      # DOMAIN -- Default:    10,000.

    tmpdir         => { type => 'string',   optional => 1 }
                      # Directory for the per-call temporary SQLite database file.
                      # The file is created securely by File::Temp and removed when
                      # the query completes.  Ignored when backend is 'array'.
                      #
                      # DOMAIN -- EP valid:   any writable directory path string.
                      # DOMAIN -- EP absent:  uses File::Spec->tmpdir() (system temp dir).

    parallel       => { type => 'integer',  optional => 1, default => 0 }
                      # When set to 1 and the join has more than 2 databases (primary +
                      # 2 or more secondaries), secondary DA fetches are issued in
                      # parallel Perl threads.  Requires the 'threads' module; falls
                      # back to sequential with a carp warning when unavailable.
                      # Has no effect on the SQLite backend (which uses a single SQL
                      # JOIN).  DBI-backed DAs are not thread-safe by default; only
                      # enable this for in-memory or otherwise thread-safe DA backends.
                      #
                      # DOMAIN -- EP valid:   0 (sequential, default) or 1 (parallel).
                      # DOMAIN -- EP invalid: any other integer is treated as truthy/falsy.
                      # DOMAIN -- Default:    0.

    autoload_pk     => { type => 'string',   optional => 1 }
                      # The column name used as the positional-argument key when
                      # AUTOLOAD performs a full join query (i.e. when join_map or
                      # filters is active).  Calling $join->col('value') with a bare
                      # scalar maps that scalar to { autoload_pk => 'value' } before
                      # routing through the merged view.
                      #
                      # Defaults to join_column when omitted.  Override when the
                      # primary DA's natural lookup key differs from join_column -
                      # for example, when join_column is 'statecode' but you want to
                      # look up by city name ('entry').
                      #
                      # DOMAIN -- EP valid:   any string that is a visible column in
                      #                       the merged view (checked at call time by
                      #                       _partition_criteria; unknown names are
                      #                       carp'd and dropped).
                      # DOMAIN -- EP absent:  defaults to join_column.

    mandatory_filters => { type => 'arrayref', optional => 1 }
                      # Arrayref of {col, op, val} predicate hashrefs.
                      # These filters are applied to every query result regardless
                      # of what criteria the caller supplies.  They cannot be
                      # overridden, suppressed, or circumvented at query time.
                      # Each predicate must supply:
                      #   col -- a column name present in the merged view
                      #   op  -- one of: eq, ne, lt, lte, gt, gte, like, contains
                      #   val -- the comparison value (plain scalar)
                      # On the array backend: applied as a Perl-side grep after the
                      # in-memory merge, before sort/limit/offset.
                      # On the SQLite backend: injected as parameterised WHERE clauses
                      # into the per-call SQL query.
                      #
                      # SECURITY: Never set this from URL parameters or any
                      # user-supplied value.  Predicates must come from the
                      # server-side session or policy store only.
                      #
                      # DOMAIN -- EP valid:   [] empty arrayref => no constraint (safe no-op).
                      # DOMAIN -- EP valid:   arrayref of {col, op, val} hashrefs where
                      #                       col is in the merged view and op is supported.
                      # DOMAIN -- EP invalid: element is not a hashref, or is missing
                      #                       col/op/val => croak error_mandatory_filter_ref.
                      # DOMAIN -- EP invalid: col not in merged view => croak error_mandatory_filter_col.
                      # DOMAIN -- EP invalid: op not in supported set => croak error_mandatory_filter_op.
                      # DOMAIN -- ops:        eq (string eq), ne (string ne),
                      #                       lt/lte/gt/gte (string comparison),
                      #                       like (SQL LIKE pattern with % and _),
                      #                       contains (substring match, equivalent to LIKE %val%).

    logger         => { type => 'object',   optional => 1 }
                      # Logger object propagated to all component databases.

    i18n           => { type => 'object',   optional => 1 }
                      # Localisation object with a translate($key, @args) method.

=head4 Output

    A blessed Database::Join object.

=head3 EXAMPLE

    # Customers database: entry | name | email
    # Loyalty   database: entry | tier | points

    my $join = Database::Join->new(
        databases      => [ $customers, $loyalty ],
        join_column    => 'entry',
        join_type      => 'inner',            # only customers who also have loyalty records
        remove_columns => [ 'email' ],        # hide PII from query results
        filters        => { 1 => { points => { '>' => 0 } } }, # ignore zero-point records
    );

    my $rows = $join->selectall_arrayref();
    # Each row: { entry => ..., name => ..., tier => ..., points => ... }
    # 'email' is absent. Zero-point loyalty records are excluded.

=head3 PSEUDOCODE

    validate all parameters with validate_strict
    croak if databases is empty
    croak if any element of databases is not a Database::Abstraction subclass
    bless the object with all fields initialised
    call _build_col_index to map every column to its owning database
        and verify join_column presence in each database
    if base_criteria given:
        partition base_criteria by column ownership into per-db slices
        for each database with a non-empty slice:
            merge the slice into _filters[i]
            (explicit filters win on plain-scalar conflicts)
    if mandatory_filters given:
        for each predicate in mandatory_filters:
            croak error_mandatory_filter_ref if predicate is not a {col, op, val} hashref
            croak error_mandatory_filter_col if col is not in the merged view
            croak error_mandatory_filter_op  if op is not in the supported set
        store shallow copies of all validated predicates in _mandatory_filters
    for each column in remove_columns: call remove_column
    return the new object

=head3 MESSAGES

    error_no_databases           -- databases arrayref was empty
    error_invalid_db             -- an element of databases is not a D::A subclass
    error_join_col_missing       -- join_column (or its join_map alias) not found in a database
    error_invalid_backend        -- backend value is not 'array', 'sqlite', or 'auto'
    error_sqlite_connect         -- temporary SQLite database could not be created (backend='sqlite'/'auto')
    error_mandatory_filter_ref   -- a mandatory_filters element is not a hashref with col, op, and val keys
    error_mandatory_filter_col   -- a mandatory_filters element names a column not in the merged view
    error_mandatory_filter_op    -- a mandatory_filters element uses an unsupported op value
    warn_schema_type_mismatch    -- (carp) a shared column has different types across databases;
                                    use collision_prefix to preserve both values

=cut

sub new {
	my ($class, @args) = @_;

	my $p = validate_strict(
		schema => {
			# databases	=> { type => 'arrayref', element_type => 'object' },
			databases	=> { type => 'arrayref' },
			join_column	=> { type => 'string',   optional => 1, default => 'entry' },
			join_type	=> {
				type => 'string',
				optional => 1,
				default => 'left',
				enum => ['inner', 'left', 'outer']
			},
			join_map	      => { type => 'hashref',  optional => 1 },
			filters		      => { type => 'hashref',  optional => 1 },
			base_criteria     => { type => 'hashref',  optional => 1 },
			collision_prefix  => { type => 'hashref',  optional => 1 },
			remove_columns	  => { type => 'arrayref', optional => 1 },
			backend	=> {
				type => 'string',
				optional => 1,
				default => 'auto',
				enum => ['array', 'sqlite', 'auto']
			},
			max_array_rows    => { type => 'integer',  optional => 1, default => 10_000 },
			tmpdir            => { type => 'string',   optional => 1 },
			parallel          => { type => 'integer',  optional => 1, default => 0 },
			mandatory_filters => { type => 'arrayref', optional => 1 },
			autoload_pk       => { type => 'string',   optional => 1 },
			logger		=> { type => 'object',   optional => 1 },
			i18n		=> { type => 'object',   optional => 1 },
		},
		input => get_params(undef, \@args) // {},
	);

	croak _msg($p->{i18n}, 'error_no_databases')
		unless @{ $p->{databases} };

	# Capture caller-supplied logger and i18n object BEFORE Object::Configure::configure
	# overwrites them with class-level defaults.  configure() reads default values
	# from Database::Abstraction's class config and silently replaces any caller-
	# supplied value if a class default exists for that key.
	my $caller_logger = $p->{logger};
	my $caller_i18n   = $p->{i18n};

	$p = Object::Configure::configure($class, $p);

	for my $i (0 .. $#{ $p->{databases} }) {
		croak _msg($p->{i18n}, 'error_invalid_db', $i)
			unless blessed($p->{databases}[$i])
			    && $p->{databases}[$i]->can('selectall_arrayref')
			    && $p->{databases}[$i]->can('columns');
	}

	# The positional-argument key AUTOLOAD uses when join_map or filters forces a
	# full join query.  Callers set this explicitly via the autoload_pk constructor
	# param; the default is join_column.
	my $primary_pk = $p->{autoload_pk} // $p->{join_column};

	my $self = bless {
		_dbs          => $p->{databases},
		_join_col     => $p->{join_column},
		_join_type    => $p->{join_type},
		_join_map     => $p->{join_map} // {},	# db_index => local join col name
		# Security: deep-copy filters so post-construction mutation of the caller's
		# hashref cannot silently bypass the inner-join row-security guarantee.
		# Two-level copy mirrors the broadcast-copy idiom in _partition_criteria:
		# outer keys are db indices (integers); inner values are criteria hashrefs
		# whose operator sub-hashrefs are also shallow-copied one level deeper.
		_filters          => _copy_filters($p->{filters}),	# db_index => criteria hashref
		_collision_prefix => $p->{collision_prefix} // {},	# db_index => prefix string
		_logger           => $caller_logger,
		_i18n             => $caller_i18n,
		_col_db           => {},	# published_col_name => db_index
		_db_cols          => [],	# per-db column-presence hashref
		_removed_cols     => {},	# published_col_name => 1 (hidden from view)
		_col_cache        => undef,	# memoised columns() result
		_schema_cache     => undef,	# memoised schema() result
		_col_rename       => [],	# per-db: { orig_col => published_col } for collisions
		_col_unrename     => [],	# per-db: { published_col => orig_col } reverse map
		_autoload_pk      => $primary_pk,	# positional arg key for AUTOLOAD full-join path
		_backend          => $p->{backend},
		_max_array_rows   => $p->{max_array_rows},
		_tmpdir           => $p->{tmpdir} // File::Spec->tmpdir,
		_parallel         => $p->{parallel} // 0,
		_mandatory_filters => [],   # validated and replaced below after _build_col_index
	}, $class;

	$self->_build_col_index();
	$self->_validate_schema_types();

	# mandatory_filters: validate and store each {col, op, val} predicate.
	# These predicates are immutable row-level security guards that are applied
	# on every query regardless of what the caller passes at query time.
	# Security: deep-copied so post-construction mutation of the caller's arrayref
	# cannot widen or remove the mandatory constraints.
	if (my $mf = $p->{mandatory_filters}) {
		my @validated;
		for my $j (0 .. $#{$mf}) {
			my $pred = $mf->[$j];
			croak $self->_err('error_mandatory_filter_ref', $j)
				unless ref($pred) eq 'HASH'
				    && exists $pred->{col}
				    && exists $pred->{op}
				    && exists $pred->{val};
			croak $self->_err('error_mandatory_filter_col', $j, $pred->{col})
				unless exists $self->{_col_db}{ $pred->{col} };
			croak $self->_err('error_mandatory_filter_op', $j, $pred->{op})
				unless $MANDATORY_FILTER_OPS{ $pred->{op} };
			# Shallow copy; for 'like' predicates also pre-compile the LIKE
			# pattern into a qr// so _pass_mandatory_filters never recompiles
			# the same regex on every row it evaluates.
			my %p = %{$pred};
			if ($p{op} eq 'like') {
				my $re = join('', map {
					$_ eq '%' ? '.*' : $_ eq '_' ? '.' : quotemeta($_)
				} split //, $p{val});
				$p{_re} = qr/\A$re\z/s;
			}
			push @validated, \%p;
		}
		$self->{_mandatory_filters} = \@validated;
	}

	# base_criteria: partition by column ownership into _filters.
	# Security: _copy_criteria() deep-copies before partitioning so
	# post-construction mutation of the caller's hashref cannot bypass filters.
	# Explicit filters (db-indexed) take precedence: they are treated as
	# "extra" in _merge_criteria so their values win on plain-scalar conflicts.
	if (my $bc = $p->{base_criteria}) {
		my $partitioned = $self->_partition_criteria(_copy_criteria($bc));
		for my $i (0 .. $#{ $self->{_dbs} }) {
			next unless %{ $partitioned->[$i] };
			$self->{_filters}{$i} = _merge_criteria(
				$partitioned->[$i],
				$self->{_filters}{$i} // {},
			);
		}
	}

	# Propagate the logger to every component database if one was supplied.
	# set_logger() is used here (rather than a direct hash write) to honour each
	# DA's own logging setup hook and remain decoupled from DA internals.
	if (my $log = $self->{_logger}) {
		$_->set_logger($log) for @{ $self->{_dbs} };
	}

	# Apply column removals requested in the constructor
	if (my $rc = $p->{remove_columns}) {
		$self->remove_column($_) for @{$rc};
	}

	return $self;
}

# ---------------------------------------------------------------------------
# Public API (mirrors Database::Abstraction)
# ---------------------------------------------------------------------------

=head2 join_map - joining on differently-named columns

By default every component database must have a column whose name matches
C<join_column>.  If a database uses a different local name for the join key,
declare the mapping with C<join_map>.

C<join_map> is a hashref.  Each B<key> is the B<zero-based position> of a
database in the C<databases> array (0 = first, 1 = second, and so on).  Each
B<value> is the name that B<that particular database> uses for the join key.

Databases not listed in C<join_map> are assumed to already have a column
named C<join_column> and need no entry.

Throughout the merged view the join key is I<always> referred to by the name
given in C<join_column>.  The local alias is never exposed in returned rows,
in C<columns()>, or in C<schema()>.

B<When do you need join_map?>

You need C<join_map> when you have two tables like:

    cities table  : entry (the city name) | statecode
    stnames table : entry (the state code) | state

Here you want to join cities.statecode to stnames.entry.  You choose
C<< join_column => 'statecode' >> as the canonical name, but stnames calls
that same concept C<entry>, so you declare:

    join_map => { 1 => 'entry' }  # stnames (index 1) calls it 'entry'

B<Example>

    #                        index 0     index 1
    my @databases = (       $cities,    $stnames  );
    #  join key column:    'statecode'  'entry'
    #  join_column:        'statecode' (chosen canonical name)
    #  stnames differs, so declare the alias:

    my $join = Database::Join->new(
        databases   => \@databases,
        join_column => 'statecode',
        join_map    => { 1 => 'entry' },
    );

    my $rows = $join->selectall_arrayref();
    # Each $row has keys: entry (city), statecode, state
    # 'entry' from stnames is never exposed directly.

    my $row = $join->fetchrow_hashref(statecode => 'CA');

B<Using add_database instead>

If you build the join incrementally with C<add_database>, pass
C<join_column> directly to that call instead of using C<join_map>:

    my $join = Database::Join->new(
        databases   => [ $cities ],
        join_column => 'statecode',
    );
    $join->add_database($stnames, join_column => 'entry');

This is exactly equivalent to the C<join_map> form above.

=head2 filters - permanent per-database row filters

C<filters> lets you restrict a component database to a subset of its rows
permanently, without repeating the criterion on every query call.

Think of it as telling the join: "whenever you query this database, always
add these extra conditions".  Callers never need to specify the restriction
themselves and can never accidentally omit it.

C<filters> is a hashref.  Each B<key> is the B<zero-based position> of a
database in the C<databases> array (same numbering as C<join_map>).  Each
B<value> is a criteria hashref in the same format as C<selectall_arrayref>
accepts.

B<Key-set semantics>

A filtered database always acts as an inner-join partner, regardless of the
C<join_type> setting.  Any join-key value that does not pass the filter is
excluded from the merged output entirely -- not just missing its secondary
columns.  This ensures the filter genuinely restricts the view rather than
simply hiding a few fields.

B<Criteria merging>

When a query call also passes a criterion for a column that already has a base
filter, the two constraints are combined:

=over 4

=item *

When both the base filter value and the query criterion are operator hashrefs
(e.g. C<< { '>' => 60 } >> and C<< { '<' => 365 } >>), their operators are
merged: I<both> constraints apply simultaneously (AND semantics).

=item *

When either value is a plain scalar, or the operators conflict, the
query-time criterion wins and the base filter for that column is ignored for
that one call.

=back

B<Example -- only show orders placed more than 60 days ago>

    my $join = Database::Join->new(
        databases   => [ $customers, $orders ],
        join_column => 'entry',
        filters     => { 1 => { age_days => { '>' => 60 } } },
    );

    # Every query automatically sees only old orders
    my $rows = $join->selectall_arrayref();

    # Additional criteria layer on top -- gold tier AND old order
    my $vip  = $join->selectall_arrayref(tier => 'gold');

    # Range intersection: age_days > 60 AND age_days < 365
    my $mid  = $join->selectall_arrayref(age_days => { '<' => 365 });

When using C<add_database>, pass C<filter> (singular) to set the base
criteria for the new database:

    $join->add_database($orders, filter => { age_days => { '>' => 60 } });

=head2 base_criteria - permanent view-level row filters by column name

C<base_criteria> is a convenience alternative to C<filters> for callers who
know the column names they want to restrict but prefer not to track database
indices.

    my $join = Database::Join->new(
        databases     => [ $customers, $orders ],
        join_column   => 'entry',
        base_criteria => { active => 1, deleted_at => undef },
    );

    # Every query automatically sees only active, non-deleted rows.
    my $rows = $join->selectall_arrayref();

At construction time C<base_criteria> is partitioned by column ownership
using the same routing logic as C<selectall_arrayref>.  Each criterion is
sent to the database that owns that column and stored as a permanent base
filter (equivalent to the corresponding C<filters> entry).

B<Unknown columns> emit a C<warn_unknown_column> carp and are silently
dropped, just as they would be in a query call.

B<Key-set semantics> are identical to C<filters>: any database that receives
a C<base_criteria> slice acts as an inner-join partner regardless of
C<join_type>.

B<Precedence>: when a column appears in both C<base_criteria> and C<filters>,
the C<filters> entry wins on plain-scalar conflicts; operator-hashref values
are combined with AND semantics.

B<Use cases>

=over 4

=item *

Row-level security: C<< base_criteria => { tenant_id => $tid } >>

=item *

Soft-delete filtering: C<< base_criteria => { deleted_at => undef } >>

=item *

Status gates: C<< base_criteria => { active => 1 } >>

=back

=head2 mandatory_filters - row-level security predicates that cannot be bypassed

C<mandatory_filters> is an arrayref of C<{col, op, val}> predicate hashrefs.
Every predicate is applied to the merged result of every query, regardless of
what criteria the caller passes.  Unlike C<filters> and C<base_criteria> (which
are per-database constraints applied at fetch time), C<mandatory_filters>
operates on the fully-merged row set, ensuring the constraint applies uniformly
even when the same logical value is spread across multiple databases.

    my $join = Database::Join->new(
        databases         => [ $customers, $loyalty ],
        join_column       => 'entry',
        mandatory_filters => [
            { col => 'region',  op => 'eq',  val => 'West' },
            { col => 'tier',    op => 'ne',  val => 'banned' },
            { col => 'balance', op => 'gte', val => 0        },
        ],
    );

Each predicate hashref must supply exactly these three keys:

=over 4

=item C<col>

The column name in the merged view (as returned by C<columns()>).  Must be
present at construction time; columns added later via C<add_database()> are not
retroactively covered by predicates already in C<_mandatory_filters>.

=item C<op>

The comparison operator.  Supported values:

    eq       -- string equality      ($row->{col} eq $val)
    ne       -- string inequality    ($row->{col} ne $val)
    lt       -- string less-than     ($row->{col} lt $val)
    lte      -- string <=            ($row->{col} le $val)
    gt       -- string greater-than  ($row->{col} gt $val)
    gte      -- string >=            ($row->{col} ge $val)
    like     -- SQL LIKE pattern     (% = any sequence, _ = any one character)
    contains -- substring match      (row value must contain val as a substring)

Comparisons are lexicographic (string-based) on the array path; on the SQLite
path they follow SQLite's default collation for the column type.  Use the
SQLite backend (C<backend =E<gt> 'sqlite'>) when numeric ordering matters.

=item C<val>

The right-hand side of the comparison.  Must be a plain scalar.

=back

B<Supported use cases>

=over 4

=item *

Row-level security: restrict the view to rows the current session is authorised
to see: C<< { col => 'tenant_id', op => 'eq', val => $session_tenant } >>

=item *

Data classification gates: hide rows marked with a sensitivity label:
C<< { col => 'classification', op => 'ne', val => 'restricted' } >>

=item *

Substring/pattern guards:
C<< { col => 'email', op => 'contains', val => '@example.com' } >>
or C<< { col => 'code', op => 'like', val => 'PROD_%' } >>

=back

B<SECURITY: C<mandatory_filters> must never be set from user-supplied values>

The predicates in C<mandatory_filters> are an enforcement boundary.  They must
come from a trusted server-side source (a session store, a policy table, or
hard-coded application configuration) -- never from URL parameters, form fields,
HTTP headers, or any other user-controlled input.  Setting this parameter from
user-supplied data would allow an attacker to widen or replace the constraints
and access rows they are not permitted to see.

B<Array vs. SQLite backend>

On the B<array backend>, C<mandatory_filters> is applied as a Perl-side C<grep>
after the in-memory merge, immediately before C<sort_by>/C<limit>/C<offset>.
A row that does not satisfy every predicate is silently dropped.

On the B<SQLite backend>, each predicate is translated into a parameterised
C<WHERE> clause and injected into the per-call SQL query.  Values are always
passed via DBI bind parameters, never by string interpolation.

Both backends produce identical filtered results.

=head2 distinct - deduplicate merged rows

Pass C<< distinct => 1 >> to C<selectall_arrayref> or C<selectall_array> to
remove duplicate rows from the merged result.

    # All unique tier values
    my $tiers = $join->selectall_arrayref(
        distinct => 1,
        columns  => ['tier'],
    );

    # All unique region + tier combinations
    my $combos = $join->selectall_arrayref(
        distinct => 1,
        columns  => ['region', 'tier'],
    );

    # Remove fully-identical merged rows (all columns participate)
    my $deduped = $join->selectall_arrayref(distinct => 1);

The optional C<columns> arrayref projects each row to the named columns I<before>
deduplication.  Omitting C<columns> (or passing an empty arrayref) deduplicates
on the full merged row: two rows must be identical in every column to be
considered duplicates.

B<Array backend>: deduplication is done in Perl using a seen-hash keyed on the
selected column values.  First occurrence wins.

B<SQLite backend>: C<SELECT DISTINCT col1, col2, ...> is used; the SQL engine
handles deduplication.

Both backends produce identical results.

B<Interaction with sort_by / limit / offset>: C<distinct> is applied first
(before pagination and ordering), so C<limit> and C<offset> operate on the
already-deduplicated set.

=head2 collision_prefix - preserve colliding columns from secondary databases

By default, when a column name appears in more than one database the I<last>
database wins: its value silently overwrites earlier ones in merged rows.
This loses data and makes the origin invisible.

C<collision_prefix> changes this for secondary databases you designate.
When a secondary database at index N has a column that already exists in the
merged view, and C<collision_prefix-E<gt>{N}> is set, the colliding column is
published as C<"$prefix.$col"> instead of overwriting.  Both values are then
visible: the original column keeps its name (from the earlier database), and
the collision gets the prefixed name.

C<collision_prefix> is a hashref.  Each B<key> is the B<zero-based index> of
a secondary database in the C<databases> array (same numbering as C<join_map>).
Each B<value> is the prefix string to prepend.  An index-0 entry is
meaningless and silently ignored.  Omitting C<collision_prefix> entirely
preserves the previous last-wins behaviour and changes nothing.

Non-colliding columns from a secondary database are always added as-is with
no prefix, whether or not C<collision_prefix> is configured.

B<Example -- sales table and products table, both with a "product" column>

    # $sales    columns: id, product, amount, date
    # $products columns: sku, product, price, category
    # join on 'product' (left key) matched against 'sku' (right key via join_map)

    my $join = Database::Join->new(
        databases        => [$sales, $products],
        join_column      => 'product',
        join_map         => { 1 => 'sku' },
        collision_prefix => { 1 => 'products' },
    );

    $join->columns;
    # => ['amount', 'category', 'date', 'id', 'price', 'product', 'products.product']
    #                                                               ^-- prefixed collision

    my $row = $join->fetchrow_hashref(product => 'widget');
    # $row->{product}            -- value from $sales
    # $row->{'products.product'} -- value from $products (different row, same column name)
    # $row->{price}              -- from $products, no collision, kept as-is

B<Querying on a prefixed column>

Use the full published name as the criterion key:

    my $rows = $join->selectall_arrayref('products.product' => 'widget');
    # Internally routes as: product => 'widget' to $products

B<Interaction with remove_column>

C<remove_column> operates on published names.  To suppress a prefixed
collision column entirely, pass the prefixed name:

    $join->remove_column('products.product');

=head2 backend - SQLite join backend for large datasets

C<Database::Join> can merge component databases in two different ways,
controlled by the C<backend> constructor parameter.

=over 4

=item C<backend =E<gt> 'array'> -- in-memory merge (original behaviour)

All matching rows are fetched from every component database into Perl hashes
and merged there.  Simple and fast for small and medium datasets.  Peak RAM
is roughly three times the combined source data size (one copy per database
plus one merged copy).

=item C<backend =E<gt> 'sqlite'> -- SQL JOIN via a cached temporary file

C<Database::Join> creates a temporary SQLite database file, spills source
rows into it (one table per component database), then executes a single SQL
C<JOIN> statement per query call.  Peak RAM drops to roughly one times the
source data size.

The temporary file is created once and reused across multiple query calls on
the same object (the cache).  Only query-time criteria vary per call; they
are applied as SQL C<WHERE> clauses against the cached data.  The cache is
automatically rebuilt when any source database's C<updated()> timestamp
changes.  The file is deleted when the object is destroyed (goes out of
scope).  See I<Temporary file: name, location, and lifetime> below for
details.

Requires C<DBD::SQLite E<gt>= 1.70> (C<FULL OUTER JOIN> support was added in
SQLite 3.39.0; DBD::SQLite 1.70 ships SQLite 3.39.2).

=item C<backend =E<gt> 'auto'> (default)

C<Database::Join> counts the total rows from all component databases cheaply
-- without fetching them -- and then decides:

=over 4

=item *

If the combined count is less than or equal to C<max_array_rows> (default
10,000), use the array path.

=item *

If the combined count exceeds C<max_array_rows>, use the SQLite path.

=back

For counting to work without fetching, each component database must either
implement the C<dbi_source()> interface (for SQLite-backed sources, where a
C<COUNT(*)> SQL query is issued directly), or directly define a C<count()>
method in its own package -- not just inherit one from a parent class.  If
neither is available for a particular database, C<Database::Join> plays it
safe and uses the array path for the whole query without fetching any rows.

=back

B<Choosing max_array_rows>

The default of 10,000 is a reasonable starting point.  Adjust it to match
your hardware and typical row width.  For wide rows (many columns or long
strings) you may want a lower threshold; for narrow rows you can raise it.

B<Temporary file: name, location, and lifetime>

When the SQLite path is active, a single temporary SQLite database file acts
as the join cache for the life of the C<Database::Join> object.

B<Name>: the filename is randomly generated by C<File::Temp>, for example:

    /tmp/Cj8xK7mP2Q.db

The random portion (ten characters) is chosen automatically to avoid
collisions.  Only the directory is under your control; you cannot specify
the filename itself.

B<Location>: controlled by the C<tmpdir> constructor parameter.
If C<tmpdir> is not specified, C<File::Spec-E<gt>tmpdir()> is used (usually
C</tmp> on Unix, or the value of the C<TEMP> or C<TMP> environment variable
on Windows).

B<Lifetime: one file per object, deleted when the object is destroyed>: the
file is created on the first query call that uses the SQLite path and kept
alive until the C<Database::Join> object is destroyed (i.e. when it goes out
of scope or is explicitly C<undef>-d).  At most one file exists per object at
any given moment.  Calling C<selectall_arrayref()> ten times on the same
object creates and uses I<one> file, not ten.

B<Cache invalidation>: the cache is automatically rebuilt (the old file is
replaced with a new one) when any source database's C<updated()> return value
changes, or when C<add_database()> is called.  Base-filter criteria
(C<filters> constructor parameter) are applied once at build time for spilled
sources; query-time criteria are applied per-call as SQL C<WHERE> clauses.

To use a different directory -- for example a RAM-backed filesystem or a
faster local disk:

    my $join = Database::Join->new(
        databases      => [ $db1, $db2 ],
        join_column    => 'entry',
        backend        => 'sqlite',
        tmpdir         => '/dev/shm',     # Linux RAM disk
    );

B<Parallel secondary fetches (C<parallel> constructor parameter)>

By default, component databases are queried sequentially - the primary first,
then each secondary in order.  When the component databases are network- or
disk-backed and have non-trivial per-query latency, the sequential fetch means
total latency is the I<sum> of all per-DA latencies.

Setting C<< parallel => 1 >> in the constructor enables concurrent fetching
of secondary databases using Perl C<threads>.  With C<parallel => 1> and
two or more secondary databases (C<n E<gt> 2> total), secondary fetches run in
parallel after the primary fetch completes; total latency drops to
I<max(secondary latencies)> instead of I<sum(secondary latencies)>.

    my $join = Database::Join->new(
        databases   => [ $customers, $loyalty, $scores ],   # 3 DAs - 2 secondaries
        join_column => 'entry',
        parallel    => 1,    # loyalty and scores fetched concurrently
    );

Requirements and caveats:

=over 4

=item *

The C<threads> module must be available.  Most distributions ship it, but it
requires a Perl binary compiled with C<-Dusethreads>.  When threads are
unavailable, a C<carp> warning is emitted and fetching falls back to
sequential; the result is identical, only slower.

=item *

Parallel fetching is only active when the join has three or more total
databases (C<n E<gt> 2>).  With two databases (one secondary), the thread
creation overhead exceeds the benefit of concurrency; sequential is used
regardless of C<parallel>.

=item *

Component databases must be safe to call from Perl threads.  In-memory
databases (CSV, JSON, TSV after slurp) are safe.  DBI-backed databases
whose handles were created in the same thread may not be safe - consult your
DBD driver's thread documentation.  The array backend is recommended for
DBI-backed sources; the SQLite backend performs its join in a single SQL
statement and does not use parallel fetching.

=item *

C<parallel => 1> applies to the array backend only.  The SQLite backend
performs a single SQL JOIN after spilling source data, so per-DA parallelism
is irrelevant.

=back

B<Zero-copy ATTACH (C<dbi_source()> interface)>

Normally, when the SQLite path is active, rows from each component database
are fetched one by one and inserted into the temporary SQLite file.  This is
efficient but does involve INSERT overhead.

If a component database is itself SQLite-backed and implements a
C<dbi_source()> method, C<Database::Join> can skip the row-by-row copy
entirely and instead use C<ATTACH DATABASE> to link the source file directly
to the temporary join connection.  This is the zero-copy path and is
significantly faster for large SQLite sources.

The C<dbi_source()> method must return a hashref with two keys:

=over 4

=item C<dbh>

A connected C<DBD::SQLite> database handle (C<DBI> connection object).

=item C<table>

The name of the table in that database that holds the source rows.

=back

Example implementation:

    package My::SQLiteDatabase;
    use parent 'Database::Abstraction';

    sub dbi_source {
        my ($self) = @_;
        return {
            dbh   => $self->{_dbh},      # connected DBD::SQLite handle
            table => $self->{_table},    # table name in that database
        };
    }

    1;

The zero-copy ATTACH path is always used when a component database implements
C<dbi_source()>.  Query-time criteria are applied as parameterised SQL
C<WHERE> clauses against the ATTACHed source table, so no row-level copy is
needed even when the current call includes column filters.  (Prior to 0.005.0
any query-time criteria forced a spill; that restriction was removed in
0.005.0.)

B<Result identity>

Both the array path and the SQLite path produce identical results for any
given query.  You can switch between them freely without changing callers.
The C<collision_prefix> column renaming, C<join_map> key translation, and all
three join types (left, inner, outer) work identically on both paths.

=head2 selectall_arrayref

=head3 SYNOPSIS

    my $rows = $join->selectall_arrayref();
    my $rows = $join->selectall_arrayref(tier  => 'gold');
    my $rows = $join->selectall_arrayref(score => { '>' => 80 });
    my $rows = $join->selectall_arrayref('C001');  # positional: entry => 'C001'
    my $rows = $join->selectall_arrayref(sort_by => 'name');
    my $rows = $join->selectall_arrayref(tier => 'gold', sort_by => ['score', 'DESC']);
    my $rows = $join->selectall_arrayref(limit => 10);
    my $rows = $join->selectall_arrayref(limit => 10, offset => 20);
    my $rows = $join->selectall_arrayref(tier => 'gold', sort_by => 'name', limit => 5);
    my $rows = $join->selectall_arrayref(distinct => 1, columns => ['tier']);
    my $rows = $join->selectall_arrayref(distinct => 1);  # distinct on all columns

=head3 DESCRIPTION

Returns an arrayref of hashrefs representing the merged view of all component
databases, optionally filtered by the given criteria.

Criteria for columns that live in different databases are routed
automatically: each database is queried with only the criteria that apply to
its own columns.  The results are combined in memory using C<join_column>.
Under a C<left> or C<inner> join, a secondary database is also limited to the
primary's keys (see "Key pushdown" in L</DESCRIPTION>).

Accepts the same criteria syntax as C<Database::Abstraction::selectall_arrayref>.
A single plain scalar argument is interpreted as the C<join_column> value
(equivalent to C<< entry => 'C001' >> when C<join_column> is C<'entry'>).

Pass C<< distinct => 1 >> (with optional C<< columns => \@cols >>) to
deduplicate results; see the C<distinct> feature section for details.

=head3 API SPECIFICATION

=head4 Input

    Calling conventions (in order of precedence):
      1. No arguments             -- returns all rows
      2. One plain scalar         -- shorthand for join_column => $scalar
      3. Key-value pairs or
         a criteria hashref       -- routed per-database

    Values may be:
      Plain scalar                -- exact match
      Hashref of operators        -- e.g. { '>' => 80 }, { IN => ['a', 'b'] }

    The set operators may be spelled IN / NOT IN (SQL) or -in / -not_in
    (Database::Abstraction); either works on both backends.  See
    L</COMMON PITFALLS> for what an in-memory table can and cannot match.

    Optional parameters (mixed in with any of the above):
      sort_by => 'colname'            -- sort ascending by that column
      sort_by => ['colname', 'DESC']  -- sort descending
      sort_by => ['colname', 'ASC']   -- sort ascending (explicit)
      limit    => N                    -- return at most N rows (positive integer)
      offset   => M                   -- skip the first M rows (non-negative integer)

    The column named in sort_by must be present in the merged view (i.e. it
    must appear in columns()).  An unknown column or an invalid direction emits
    a carp warning and falls back to the default join_column ascending sort.

    limit and offset are applied after ordering.  offset without limit skips
    rows but returns all remaining rows.  limit without offset starts from
    the first qualifying row.  An invalid limit or offset emits a carp warning
    and the parameter is ignored (treated as absent).

    DOMAIN -- sort_by:
      EP absent:          result sorted by join_column ASC (default).
      EP string:          any column name in columns(); sorts ASC by that column.
      EP ['col','ASC']:   explicit ascending; equivalent to the string form.
      EP ['col','DESC']:  descending sort by the named column.
      EP ['col']:         single-element arrayref; direction defaults to ASC.
      EP []:              empty arrayref; column is undef -> carp + join_col ASC fallback.
      EP invalid column:  column not in columns() -> carp + join_col ASC fallback.
      EP invalid dir:     direction not 'ASC' or 'DESC' -> carp + ASC used.
      Sort is lexicographic (cmp); use backend=>'sqlite' for numeric ORDER BY.

    DOMAIN -- limit:
      EP absent:          no truncation; all qualifying rows are returned.
      EP 0:               not a positive integer -> carp + ignored (all rows returned).
      BVA min valid = 1:  exactly 1 row returned.
      BVA at count:       limit == total rows -> all rows returned (no truncation).
      BVA above count:    limit > total rows -> all rows returned.
      EP invalid:         negative integer, float string, or non-numeric string
                          => carp + ignored (all rows returned).
      Valid domain:       integers in [1, INF); matched by /^\d+\z/a with value >= 1.

    DOMAIN -- offset:
      EP absent:          no rows skipped; result starts from row 0.
      BVA min valid = 0:  no rows skipped (zero is a valid non-negative integer).
      BVA offset=1:       first row skipped; result starts from row 1.
      BVA offset=N-1:     N-1 rows skipped; only the last row returned.
      BVA offset=N:       all N rows skipped; empty result returned.
      BVA offset>N:       all rows skipped; empty result returned.
      EP invalid:         negative integer, float string, or non-numeric string
                          => carp + ignored (no rows skipped).
      Valid domain:       integers in [0, INF); matched by /^\d+\z/a.

    distinct => 1          -- deduplicate rows after the merge (see columns below)
    columns  => \@cols     -- arrayref of column names to project and deduplicate on;
                              used together with distinct => 1

    DOMAIN -- distinct:
      EP absent or 0:     no deduplication; all merged rows are returned.
      EP 1:               duplicates are removed (see below); first occurrence wins.
      EP truthy (not 1):  treated as truthy; deduplication is applied.
      Effect:             on the array backend, a Perl seen-hash keyed on the
                          selected column values is used; first occurrence wins.
                          On the SQLite backend, SELECT DISTINCT is used.

    DOMAIN -- columns:
      EP absent/undef:    when distinct is set, deduplication is on all columns
                          and full rows are returned.
      EP []:              empty arrayref treated the same as absent.
      EP valid:           arrayref of column names present in the merged view;
                          result rows are projected to those columns only, and
                          deduplication is on the projected values.
      EP with distinct=0: columns is ignored when distinct is absent or false.
      Note:               unknown column names in the list are silently ignored
                          at projection time; the row may lack those keys.

=head4 Output

    Arrayref of hashrefs; one hashref per qualifying merged row.
    Sorted ascending by join_column by default; caller-controlled via sort_by.
    At most C<limit> rows when limit is given; the first C<offset> rows are
    skipped when offset is given.
    Returns a reference to an empty array when no rows match.

=head3 EXAMPLE

    # All rows from both databases
    my $all = $join->selectall_arrayref();

    # Only rows where the 'tier' column (from the loyalty database)
    # equals 'gold' -- the criterion is routed to the right database
    my $vip = $join->selectall_arrayref(tier => 'gold');

    # Operator hashref: score > 80
    my $high = $join->selectall_arrayref(score => { '>' => 80 });

    # A list of allowed values (-in => [...] means the same)
    my $some = $join->selectall_arrayref(tier => { IN => ['gold', 'silver'] });

    # Access each merged row
    for my $row (@{$vip}) {
        printf "%-10s tier=%-8s score=%d\n",
            $row->{entry}, $row->{tier}, $row->{score} // 0;
    }

    # Distinct tier values across all rows (project to one column, deduplicate)
    my $tiers = $join->selectall_arrayref(distinct => 1, columns => ['tier']);
    # Returns e.g. [{ tier => 'gold' }, { tier => 'silver' }, { tier => 'bronze' }]
    # regardless of how many rows exist for each tier

    # Distinct region+tier combinations
    my $combos = $join->selectall_arrayref(
        distinct => 1,
        columns  => ['region', 'tier'],
    );

    # Distinct on all columns (remove fully-duplicate merged rows)
    my $deduped = $join->selectall_arrayref(distinct => 1);

=head3 MESSAGES

    warn_unknown_column (carp)
        -- A criterion key names a column not present in any component database;
           the criterion is silently dropped and all rows are returned.
    error_join_criterion (croak)
        -- A criterion hashref contains a join => key (DA SQL-JOIN syntax).
           Use a separate DA object for the joined table instead.
    sort_by column unknown (carp)
        -- The column given in sort_by is not in the merged view; the result
           is returned in the default join_column ascending order instead.
    sort_by direction invalid (carp)
        -- The direction given in sort_by is not 'ASC' or 'DESC'; ASC is used.
    limit invalid (carp)
        -- The value given for limit is not a positive integer; it is ignored.
    offset invalid (carp)
        -- The value given for offset is not a non-negative integer; it is ignored.
    operator-unsupported (carp, SQLite/auto path only)
        -- An operator hashref key is not in the supported set (>, <, >=, <=,
           !=, =, LIKE, NOT LIKE, IS NULL, IS NOT NULL, IN, NOT IN); the
           individual operator term is dropped from the WHERE clause (other
           operators in the same hashref still apply).
    IN/NOT IN wrong value type (carp, SQLite/auto path only)
        -- An IN or NOT IN criterion was given a non-arrayref value; the operator
           term is skipped.
    error_sqlite_connect (croak, SQLite/auto path only)
        -- The temporary SQLite join file could not be created; check tmpdir
           permissions and available disk space.

=cut

sub selectall_arrayref {
	my ($self, @args) = @_;
	my $params   = $self->_parse_query_args(undef, @args);
	my $sort_by  = delete $params->{sort_by};
	my $limit    = delete $params->{limit};
	my $offset   = delete $params->{offset};
	my $distinct = delete $params->{distinct};
	my $columns  = delete $params->{columns};
	return $self->_joined_query($params,
		sort_by  => $sort_by, limit => $limit, offset => $offset,
		distinct => $distinct, columns => $columns);
}

=head2 selectall_array

=head3 SYNOPSIS

    my @rows = $join->selectall_array(tier => 'gold');

    # Scalar context: only the first matching row
    my $first = $join->selectall_array(entry => 'C001');

    # Distinct column projection (list context)
    my @tiers = $join->selectall_array(distinct => 1, columns => ['tier']);

    # Distinct on all columns
    my @deduped = $join->selectall_array(distinct => 1);

=head3 DESCRIPTION

In list context returns a list of merged hashrefs -- the same rows that
C<selectall_arrayref> would return, just as a flat list rather than an
arrayref.

In scalar context returns only the first matching hashref (or C<undef> if
nothing matches).

=head3 API SPECIFICATION

=head4 Input

    Same as selectall_arrayref.

=head4 Output

    List context:   list of hashrefs (may be empty).
    Scalar context: single hashref or undef.

=head3 EXAMPLE

    my @all = $join->selectall_array();
    print scalar @all, " rows\n";

    # First gold-tier customer only
    my $first_vip = $join->selectall_array(tier => 'gold');
    print $first_vip->{name}, "\n" if defined $first_vip;

=head3 MESSAGES

Same messages as C<selectall_arrayref>.

=cut

sub selectall_array {
	my ($self, @args) = @_;
	my $params   = $self->_parse_query_args(undef, @args);
	my $sort_by  = delete $params->{sort_by};
	my $limit    = delete $params->{limit};
	my $offset   = delete $params->{offset};
	my $distinct = delete $params->{distinct};
	my $columns  = delete $params->{columns};
	my $rows     = $self->_joined_query($params,
		sort_by  => $sort_by, limit => $limit, offset => $offset,
		distinct => $distinct, columns => $columns);
	return wantarray ? @{$rows} : $rows->[0];
}

=head2 selectall_hashref

Deprecated alias for L</selectall_arrayref>, present for compatibility with
callers written against C<Database::Abstraction>'s deprecated API.  Use
C<selectall_arrayref> in new code.

=cut

sub selectall_hashref {
	my $self = shift;
	carp 'Database::Join::selectall_hashref is deprecated; use selectall_arrayref';
	return $self->selectall_arrayref(@_);
}

=head2 selectall_hash

Deprecated alias for L</selectall_array>, present for compatibility with
callers written against C<Database::Abstraction>'s deprecated API.  Use
C<selectall_array> in new code.

=cut

sub selectall_hash {
	my $self = shift;
	carp 'Database::Join::selectall_hash is deprecated; use selectall_array';
	return $self->selectall_array(@_);
}

=head2 fetchrow_hashref

=head3 SYNOPSIS

    my $row = $join->fetchrow_hashref(entry => 'C001');
    my $row = $join->fetchrow_hashref('C001');   # positional shorthand

=head3 DESCRIPTION

Returns a single merged hashref for the first row matching the given
criteria, or C<undef> when nothing matches.

Equivalent to calling C<selectall_arrayref> and taking only the first element.
All the same criteria conventions apply.

=head3 API SPECIFICATION

=head4 Input

    Same as selectall_arrayref.

=head4 Output

    Hashref, or undef when no row matches.

=head3 EXAMPLE

    my $row = $join->fetchrow_hashref(entry => 'C001');
    if (defined $row) {
        print "Name: $row->{name}, Tier: $row->{tier}\n";
    } else {
        print "No record for C001\n";
    }

    # Positional: works when join_column is 'entry'
    my $row2 = $join->fetchrow_hashref('C001');

=head3 MESSAGES

Same messages as C<selectall_arrayref>.

=cut

sub fetchrow_hashref {
	my ($self, @args) = @_;
	my $params   = $self->_parse_query_args(undef, @args);
	my $sort_by = delete $params->{sort_by};
	delete $params->{limit};   # fetchrow_hashref always returns one row; limit is meaningless
	delete $params->{offset};  # offset would change which row is "first"; not supported here
	my $rows     = $self->_joined_query($params, sort_by => $sort_by);
	return $rows->[0];
}

=head2 count

=head3 SYNOPSIS

    my $total  = $join->count();
    my $active = $join->count(tier => 'gold');

=head3 DESCRIPTION

Returns the number of merged rows that satisfy the given criteria.

On the array backend, the full in-memory join is performed and the resulting
rows are counted in Perl.  On the SQLite backend, a C<SELECT COUNT(*)> SQL
query is executed against the cached join tables, avoiding a full row fetch.

=head3 API SPECIFICATION

=head4 Input

    Same criteria syntax as selectall_arrayref.

=head4 Output

    Non-negative integer.

=head3 EXAMPLE

    my $total   = $join->count();
    my $gold    = $join->count(tier => 'gold');
    my $high    = $join->count(score => { '>' => 90 });

    printf "%d total, %d gold-tier, %d high-scorers\n",
        $total, $gold, $high;

=head3 MESSAGES

Same messages as C<selectall_arrayref>.

=cut

sub count {
	my ($self, @args) = @_;
	my $params = $self->_parse_query_args(undef, @args);
	delete $params->{sort_by};  # row ordering is irrelevant for a count
	delete $params->{limit};     # count returns total matching rows, not a page
	delete $params->{offset};
	# On the SQLite path, push COUNT(*) into SQL to avoid fetching all rows.
	return $self->_sqlite_join($params, count_only => 1)
		unless $self->{_backend} eq 'array';
	return scalar @{ $self->_joined_query_array($params) };
}

=head2 aggregate

=head3 SYNOPSIS

    my $rows = $join->aggregate(
        by       => ['tier'],
        measures => [
            { col => 'score', fn => 'sum', as => 'total' },
            {                 fn => 'count', as => 'n'   },
        ],
        having   => { total => { '>' => 100 } },
        sort_by  => ['total', 'DESC'],
        limit    => 10,
    );
    # => [ { tier => 'gold', total => 183, n => 2 }, ... ]

=head3 DESCRIPTION

Groups the merged view by one or more published column names and computes
aggregate measures over each group.

On the SQLite backend (C<backend =E<gt> 'sqlite'>) and the C<auto> backend,
the aggregation is pushed into the existing SQLite cache as a C<GROUP BY>
query - rows never pass through Perl.  The C<auto> backend always takes this
path for aggregation, skipping the row-count threshold probe (aggregation
makes the row count irrelevant).

On the array backend (C<backend =E<gt> 'array'>), merged rows are fetched in
full and folded in Perl.  This materialises the complete matching result set.

The two paths return the same rows for the same input, except for two
documented differences: C<min>/C<max> on a column declared C<TEXT> but
storing numbers (SQL compares lexically; Perl detects numerics), and
C<sum>/C<avg> with non-numeric values (SQL coerces to 0.0; Perl skips and
warns via C<warn_aggregate_non_numeric>).

C<Database::Join> has no C<no_fixate> and no CHI cache (unlike
C<Database::Abstraction>); aggregation results are not cached between calls.

=head3 API SPECIFICATION

=head4 Input

Reserved keys extracted before the rest is treated as WHERE criteria:

    by       => arrayref of published column names (default: [] = grand total)
    measures => arrayref of measure hashrefs (required, non-empty)
    having   => hashref of post-aggregation criteria
    sort_by  => 'col' or ['col', 'DESC']
    limit    => positive integer
    offset   => non-negative integer

Every other key is pre-aggregation criteria routed exactly as
C<selectall_arrayref> routes criteria.

Measure hashref keys:

    fn  => function name (sum|avg|min|max|count|count_distinct), case-insensitive
    col => published column name (required for all functions except bare count)
    as  => result key (required; must match C</^\w+\z/>; unique; not a by name)

C<having> uses the same operator vocabulary as C<selectall_arrayref>:
C<%SAFE_SQL_OPS> (E<gt>, E<lt>, E<gt>=, E<lt>=, !=, =, LIKE, NOT LIKE),
C<%SAFE_LIST_OPS> (IN, NOT IN), C<%SAFE_NOARG_OPS> (IS NULL, IS NOT NULL),
a bare scalar (= ?), and C<-or>/C<-and> groupings.  Write C<-between> as
two operators and C<LIKE> explicitly.

=head4 Output

Always an arrayref of hashrefs (never C<undef>).  C<[]> when no group
qualifies and C<by> is non-empty.  When C<by> is omitted or C<[]> and no
rows match, returns one all-normalised row (grand total of zero).

Key order per row: C<by> columns in declaration order, then measure aliases
in declaration order.

=head3 EXAMPLE

    # Total score and row count per tier, highest total first
    my $rows = $join->aggregate(
        by       => ['tier'],
        measures => [
            { col => 'score', fn => 'sum',   as => 'total' },
            {                 fn => 'count', as => 'n'     },
        ],
        sort_by  => ['total', 'DESC'],
    );
    for my $r (@{$rows}) {
        printf "%s: total=%s n=%s\n", $r->{tier}, $r->{total}, $r->{n};
    }

=head3 PSEUDOCODE

    1. get_params(undef, @args) -- hashref or kv-pairs only (no positional key)
    2. croak error_join_criterion if 'join =>' present
    3. _validate_aggregate_spec extracts by/measures/having/sort_by/limit/offset
    4. array backend:
         rows   = _joined_query_array(remaining criteria, no sort/limit/offset)
         groups = _fold_aggregate(rows, spec)
         groups = [grep { _match_criteria($_, having) } @groups] if having
         _normalise_aggregate(groups, spec.measures)
         _sort_and_page(groups, spec)
       sqlite/auto backend:
         _sqlite_aggregate(remaining criteria, spec)
    5. return groups

=head3 MESSAGES

C<error_aggregate_measures_required>, C<error_aggregate_measure_ref>,
C<error_aggregate_fn_unknown>, C<error_aggregate_col_required>,
C<error_aggregate_col_unknown>, C<error_aggregate_as_required>,
C<error_aggregate_as_invalid>, C<error_aggregate_as_duplicate>,
C<error_aggregate_as_collision>, C<error_aggregate_by_invalid>,
C<error_aggregate_having_key>, C<error_aggregate_having_operator>,
C<warn_aggregate_sort_key>, C<warn_aggregate_non_numeric>.

=cut

sub aggregate {
	my ($self, @args) = @_;
	my $p = get_params(undef, @args) // {};

	croak $self->_err('error_join_criterion') if exists $p->{join};

	my $spec = $self->_validate_aggregate_spec($p);
	# After _validate_aggregate_spec, aggregation keys have been deleted from $p.
	# Remaining keys in $p are WHERE criteria for the join.

	my $backend = $self->{_backend};

	if ($backend eq 'array') {
		# Fetch all matching merged rows without sort/limit/offset —
		# those must be applied after grouping.
		my $merged = $self->_joined_query_array($p);
		my $groups = $self->_fold_aggregate($merged, $spec);

		# Apply HAVING on the folded groups.
		if (my $having = $spec->{having}) {
			$groups = [grep { $self->_match_criteria($_, $having) } @{$groups}];
		}

		$self->_normalise_aggregate($groups, $spec->{measures});
		$self->_sort_and_page($groups, $spec);
		return $groups;
	} else {
		# SQLite path (including 'auto'): always use SQL, no threshold probe.
		return $self->_sqlite_aggregate($p, $spec);
	}
}

=head2 each_row

=head3 SYNOPSIS

    my $count = $join->each_row(sub { my ($row) = @_; ... });
    my $count = $join->each_row(sub { ... }, tier => 'gold');
    my $count = $join->each_row(sub { ... }, sort_by => 'name', limit => 100);

=head3 DESCRIPTION

Calls C<\&callback> once for every row in the merged view that matches the
given criteria, then returns the total count of rows visited.

Accepts the same criteria, C<sort_by>, C<limit>, and C<offset> parameters as
C<selectall_arrayref>.

B<Note on memory usage>: C<Database::Join> always materialises the complete
merged result set before invoking the callback, because merging rows from
multiple independent sources requires that every source be queried and
cross-referenced first.  True constant-memory streaming (as C<Database::Abstraction>
provides on single-source SQL queries) is not possible at the join layer.
For genuinely large result sets use the SQLite backend (C<backend =E<gt>
'sqlite'>), which keeps peak RAM to approximately one times the source data
size rather than three.

Any exception thrown inside the callback propagates to the caller after the
current row; subsequent rows are not visited.

=head3 API SPECIFICATION

=head4 Input

    \&callback   Positional coderef (required).
                 Called as $callback->($row_hashref) for each merged row.

    Additional arguments follow the same calling conventions as
    selectall_arrayref: no args, a single scalar join-column value,
    or key-value criteria pairs (including sort_by, limit, offset).

=head4 Output

    Non-negative integer: the count of rows for which the callback was invoked.

=head3 EXAMPLE

    # Print every gold-tier customer's name, sorted by name
    my $count = $join->each_row(
        sub { my ($row) = @_; print "$row->{name}\n" },
        tier    => 'gold',
        sort_by => 'name',
    );
    print "$count gold-tier customers\n";

    # Accumulate without holding the full result
    my $total_score = 0;
    $join->each_row(sub { $total_score += $_[0]->{score} // 0 });

=head3 MESSAGES

    error_invalid_callback (croak)
        -- First argument is not a code reference.

=cut

sub each_row {
	my ($self, $cb, @args) = @_;
	croak $self->_err('error_invalid_callback')
		unless ref($cb) eq 'CODE';
	# Materialise the full merged result first; multi-source joins cannot
	# stream rows one at a time because the merge key set is not known until
	# all sources have been queried and cross-referenced.
	my $rows  = $self->selectall_arrayref(@args);
	my $count = 0;
	for my $row (@{$rows}) {
		$cb->($row);
		$count++;
	}
	return $count;
}

=head2 dbi_source

=head3 SYNOPSIS

    # Use a Database::Join object as a zero-copy SQLite source inside a
    # parent Database::Join, giving the parent ATTACHed-speed access to
    # the child's joined data without iterating through Perl.
    my $child  = Database::Join->new(databases => [$da, $db], join_column => 'id', backend => 'sqlite');
    my $parent = Database::Join->new(databases => [$child, $dc], join_column => 'id', backend => 'sqlite');

=head3 DESCRIPTION

Returns a hashref C<< { dbh => $sqlite_dbh, table => '_dj_result' } >> that
allows a parent C<Database::Join> (or any other caller that understands the
C<dbi_source()> interface) to ATTACH the child's temporary SQLite database
file and query the materialised join result directly via SQL, without routing
rows through Perl.

The first call builds the SQLite cache (if not already current) and
materialises the full join result - with C<filters> applied but no query-time
criteria - into a real table named C<_dj_result> inside the cache file.
Subsequent calls within the same cache cycle reuse the existing table.

Returns C<undef> when the backend is C<'array'> (no SQLite file exists).

=head3 API SPECIFICATION

=head4 Input

    None.

=head4 Output

    On the SQLite/auto backend:
      Hashref with keys:
        dbh   => DBI handle to the child's temporary SQLite database file.
        table => '_dj_result'  (the materialized join table inside that file).
    On the array backend:
      undef

=head3 EXAMPLE

    # The parent automatically ATTACHes the child's SQLite file and queries
    # _dj_result for zero-copy composable nested joins.
    my $inner = Database::Join->new(
        databases   => [$customers, $loyalty],
        join_column => 'entry',
        backend     => 'sqlite',
    );
    my $outer = Database::Join->new(
        databases   => [$inner, $scores],
        join_column => 'entry',
        backend     => 'sqlite',
    );
    my $rows = $outer->selectall_arrayref(tier => 'gold');

=head3 MESSAGES

    error_sqlite_connect (croak)
        -- The temporary SQLite join file could not be created.

=cut

sub dbi_source {
	my ($self) = @_;

	# The array backend has no SQLite handle to expose.
	return undef if $self->{_backend} eq 'array';

	# Build or refresh the per-source SQLite cache.  On 'auto' backend this
	# forces the SQLite path regardless of the auto-threshold decision — a
	# parent that wants to ATTACH us requires a real on-disk file.
	$self->_build_sqlite_cache() unless $self->_cache_fresh();

	my $cache = $self->{_sqlite_cache};

	# If the materialised result table is already current, reuse it.
	# _dj_built is reset implicitly when _build_sqlite_cache creates a fresh
	# cache hashref (the old hashref is replaced, so its _dj_built is gone).
	unless ($cache->{_dj_built}) {
		# Materialise all joined rows (filter criteria only, no query-time
		# criteria) into _dj_result so a parent connection can ATTACH and
		# query it as a plain table.
		$self->_sqlite_join({}, create_table => '_dj_result');
		$cache->{_dj_built} = 1;
	}

	return { dbh => $cache->{dbh}, table => '_dj_result' };
}

=head2 columns

=head3 SYNOPSIS

    my $cols = $join->columns();

=head3 DESCRIPTION

Returns an arrayref of all column names visible in the merged view,
deduplicated and sorted alphabetically.

The C<join_column> appears exactly once, even if it exists under different
local names in some databases (see C<join_map>).  Columns that have been
hidden with C<remove_column> or C<remove_columns> do not appear.

The result is memoised: repeated calls are cheap.

=head3 API SPECIFICATION

=head4 Input

    None.

=head4 Output

    Arrayref of column name strings, sorted alphabetically.

=head3 EXAMPLE

    my $cols = $join->columns();
    print join(', ', @{$cols}), "\n";
    # e.g. "entry, name, score, tier"

=head3 MESSAGES

C<columns()> does not itself emit any warnings or errors.  Any exception thrown
by a component database's C<columns()> method propagates uncaught.

=cut

sub columns {
	my ($self) = @_;

	return $self->{_col_cache} if $self->{_col_cache};

	my %seen;
	my @cols;
	my $join_col = $self->{_join_col};

	for my $i (0 .. $#{ $self->{_dbs} }) {
		my $local_jc = $self->{_join_map}{$i};
		my $renames  = $self->{_col_rename}[$i] // {};
		for my $col (@{ $self->{_dbs}[$i]->columns() }) {
			# The local join-key alias is not a data column; the canonical name
			# is already contributed by the database that owns it under that name.
			next if $local_jc && $col eq $local_jc && $col ne $join_col;
			# Use the published name (prefixed if this column was a collision rename)
			my $pub = $renames->{$col} // $col;
			next if $seen{$pub}++;
			next if $self->{_removed_cols}{$pub};
			push @cols, $pub;
		}
	}

	$self->{_col_cache} = [ sort @cols ];
	return $self->{_col_cache};
}

=head2 schema

=head3 SYNOPSIS

    my $schema = $join->schema();

=head3 DESCRIPTION

Returns a merged schema hashref for all visible columns across all component
databases.  Each key is a column name; each value is the schema metadata
hashref returned by C<Database::Abstraction::schema()> for that column
(typically C<{ type, nullable, default, pk }>).

When the same column name appears in more than one database the I<last>
database's metadata is used.  Columns hidden with C<remove_column> are not
included.

The result is memoised.

=head3 API SPECIFICATION

=head4 Input

    None.

=head4 Output

    Hashref: column_name => { type => ..., nullable => ..., default => ..., pk => ... }.

=head3 EXAMPLE

    my $schema = $join->schema();
    for my $col (sort keys %{$schema}) {
        my $info = $schema->{$col};
        printf "%-15s type=%-10s nullable=%s\n",
            $col, $info->{type}, $info->{nullable} ? 'yes' : 'no';
    }

=head3 MESSAGES

C<schema()> does not itself emit any warnings or errors.  Any exception thrown
by a component database's C<schema()> method propagates uncaught.

=cut

sub schema {
	my ($self) = @_;

	return $self->{_schema_cache} if $self->{_schema_cache};

	# Hash slice assignment (@merged{keys} = values) is O(M) per database;
	# the previous (%merged = (%merged, %s)) pattern was O(N×M) per iteration,
	# totalling O(N²×M) over all databases for the same result.
	my %merged;
	for my $i (0 .. $#{ $self->{_dbs} }) {
		my $s        = $self->{_dbs}[$i]->schema() // {};
		my $local_jc = $self->{_join_map}{$i};
		my $renames  = $self->{_col_rename}[$i] // {};
		my $skip_jc  = $local_jc && $local_jc ne $self->{_join_col};
		if (!$skip_jc && !%{$renames}) {
			# Fast path: no join-key alias to exclude and no collision renames
			@merged{keys %{$s}} = values %{$s};
		} else {
			for my $col (keys %{$s}) {
				next if $skip_jc && $col eq $local_jc;
				$merged{ $renames->{$col} // $col } = $s->{$col};
			}
		}
	}

	delete @merged{keys %{ $self->{_removed_cols} }}
		if %{ $self->{_removed_cols} };

	$self->{_schema_cache} = \%merged;
	return $self->{_schema_cache};
}

=head2 updated

=head3 SYNOPSIS

    my $ts = $join->updated();

=head3 DESCRIPTION

Returns the Unix timestamp of the most recent modification across all
component databases.  This is the maximum of all individual C<updated()>
return values.

Use this to implement simple cache-invalidation logic: if C<updated()>
has advanced since your last snapshot, re-query.

=head3 API SPECIFICATION

=head4 Input

    None.

=head4 Output

    Unix timestamp (positive integer).

=head3 EXAMPLE

    my $last_modified = $join->updated();
    if ($last_modified > $my_cache_timestamp) {
        $my_cache = $join->selectall_arrayref();
        $my_cache_timestamp = $last_modified;
    }

=head3 MESSAGES

C<updated()> does not emit any warnings or errors.  Component databases that do
not implement C<updated()>, or whose C<updated()> throws, are silently skipped;
only defined return values contribute to the maximum.  If no component database
implements C<updated()>, C<undef> is returned (same as C<List::Util::max> on an
empty list).

=cut

sub updated {
	my ($self) = @_;
	my @timestamps;
	for my $db (@{ $self->{_dbs} }) {
		my $ts;
		do { local $@; $ts = eval { $db->updated() } };
		push @timestamps, $ts if defined $ts;
	}
	return max(@timestamps);
}

=head2 set_logger

=head3 SYNOPSIS

    $join->set_logger($log);
    $join->set_logger(logger => $log);   # named-pair form also accepted

=head3 DESCRIPTION

Attaches a new logger object to the join and propagates it to every component
database.  The logger is used for diagnostic output by all component databases.

Non-blessed values (a log-level string such as C<"debug">, a filename, or a
code reference) are wrapped in C<Log::Abstraction->new(...)> automatically,
matching the behaviour of C<Database::Abstraction::set_logger>.

=head3 API SPECIFICATION

=head4 Input

    logger  Positional or named: a logger object, log-level string, filename,
            or code reference (required).  Non-blessed values are wrapped in
            Log::Abstraction automatically.

=head4 Output

    Returns C<$self> for method chaining.

=head3 EXAMPLE

    # Log::Any is used here as an example; any object that implements
    # debug() and info() (or whichever methods your component databases
    # call internally) works equally well.
    use Log::Any qw($log);

    my $join = Database::Join->new(databases => [$db1, $db2], join_column => 'entry');
    $join->set_logger($log);
    # $log is now used by $join and by $db1 and $db2

    # Named-pair form (mirrors Database::Abstraction API):
    $join->set_logger(logger => $log);

=head3 MESSAGES

    (croak) Usage: set_logger(logger => $logger)
        -- Called with an undefined argument.  Pass a valid logger object.

=cut

sub set_logger {
	my $self = shift;
	my $p    = Params::Get::get_params('logger', @_);
	my $logger = $p->{'logger'};

	croak 'Usage: set_logger(logger => $logger)' unless defined $logger;

	# Wrap non-blessed values (log-level strings, filenames, coderefs) exactly
	# as Database::Abstraction does, so callers get identical behaviour from DJ.
	$logger = Log::Abstraction->new($logger)
		unless Scalar::Util::blessed($logger);

	$self->{_logger} = $logger;
	$_->set_logger($logger) for @{ $self->{_dbs} };

	return $self;
}

=head2 add_database

=head3 SYNOPSIS

    # Positional: database object as first argument
    $join->add_database($db);

    # Named: equivalent to the above
    $join->add_database(database => $db);

    # With options (mixed positional + named)
    $join->add_database($db, remove_columns => ['internal_id']);
    $join->add_database($db, join_column    => 'local_key_name');
    $join->add_database($db, filter         => { score => { '>' => 60 } });

    # Chainable
    $join->add_database($db1)->add_database($db2, remove_columns => ['notes']);

=head3 DESCRIPTION

Adds one more C<Database::Abstraction> subclass object to the logical view
and immediately updates the column-ownership index.

After the call, all query methods return rows that include columns from the
newly added database, and criteria on those new columns are routed to it
automatically.

When a column name in the new database already exists in an earlier database,
the new database becomes the authoritative source for that column
(last-database-wins, the same rule that applies at construction time).

The join-column must be present in the new database (or declared via
C<join_column>).  The logger is propagated to the new database if one is set.

C<add_database> is the runtime equivalent of listing the database in the
C<databases> array to C<new>.  The optional C<join_column> parameter is
equivalent to a C<join_map> entry; the optional C<filter> parameter is
equivalent to a C<filters> entry.

=head3 API SPECIFICATION

=head4 Input

    database       => { type => 'object',   required => 1 }
                      # A Database::Abstraction subclass instance.
                      #
                      # DOMAIN -- EP valid:   blessed object that passes
                      #                       isa('Database::Abstraction').
                      # DOMAIN -- EP invalid: non-reference, unblessed ref, wrong class,
                      #                       or non-reference non-key scalar (the guard at
                      #                       the top of add_database rejects it with
                      #                       error_invalid_db before validate_strict runs).

    join_column    => { type => 'string',   optional => 1 }
                      # The name of the join key in THIS new database,
                      # when it differs from the canonical join_column.
                      #
                      # DOMAIN -- EP valid:   any string that exists as a column in the
                      #                       new database.
                      # DOMAIN -- EP invalid: string absent from the new database's columns()
                      #                       => croak error_join_col_missing.

    filter         => { type => 'hashref',  optional => 1 }
                      # Permanent criteria for this database only.
                      # Same format as selectall_arrayref.
                      #
                      # DOMAIN -- EP valid:   hashref of criteria (may be {} for no-op).
                      # DOMAIN -- EP absent:  no permanent filter applied; all rows visible.
                      # DOMAIN -- Key-set:    a non-empty filter makes this DB an inner-join
                      #                       partner regardless of the outer join_type.

    remove_columns => { type => 'arrayref', optional => 1 }
                      # Column names from this database to hide.
                      #
                      # DOMAIN -- EP valid:   arrayref of strings; non-existent columns silently
                      #                       ignored; empty [] is a safe no-op.
                      # DOMAIN -- EP invalid: join_column itself => croak error_remove_join_col.

=head4 Output

    Returns C<$self> to support method chaining.

=head3 EXAMPLE

    my $join = Database::Join->new(
        databases   => [ $customers ],
        join_column => 'entry',
    );

    # Add loyalty data; hide internal columns from it
    $join->add_database($loyalty, remove_columns => ['audit_ts']);

    # Add score data; only include rows with score > 60
    $join->add_database($scores, filter => { score => { '>' => 60 } });

    # Add a database whose join key has a different local name
    $join->add_database($stnames, join_column => 'state_code');

    # All three options combined, and chained
    $join->add_database($db4,
        join_column    => 'ref_id',
        filter         => { active => 1 },
        remove_columns => ['legacy_col'],
    );

=head3 PSEUDOCODE

    determine the new database's index (length of current _dbs array)
    extract the database object from positional or named argument
    croak if it is not a Database::Abstraction subclass
    register join_column alias in _join_map if different from canonical
    register filter in _filters if provided
    fetch column list from the new database
    croak if the join key is missing from the new database
    append the new database to _dbs and _db_cols
    update _col_db: for each new column, point it at the new index
        (last-database-wins; skip removed columns and the local join alias)
    invalidate _col_cache and _schema_cache
    propagate logger if set
    apply remove_columns if provided
    return $self

=head3 MESSAGES

    error_invalid_db          -- argument is not a Database::Abstraction subclass
    error_join_col_missing    -- join_column not found in the new database
    warn_schema_type_mismatch -- (carp) the new database has a shared column whose type
                                 differs from the type already in the view; use
                                 collision_prefix to preserve both values

=cut

sub add_database {
	my ($self, @args) = @_;

	my $idx = scalar @{ $self->{_dbs} };
	my $db;

	# Fail-fast guard: a non-reference first arg must be a recognised named-pair key.
	# Modus Ponens: !ref(x) ∧ x ∉ @_ADD_DB_KEYS → cannot be a database object → croak.
	# De Morgan reduction: the elsif below is logically equivalent to (@args && ref(args[0]))
	# because the !ref branch was already handled; exhaustion makes the ref() check redundant.
	if (@args && !ref($args[0])) {
		croak $self->_err('error_invalid_db', $idx)
			unless defined($args[0]) && grep { $args[0] eq $_ } @_ADD_DB_KEYS;
	} elsif (@args) {
		# Positional form: first arg is a reference — extract it before get_params
		# to avoid the mixed positional+named-pairs confusion.
		$db = shift @args;
	}

	my $p = validate_strict(
		schema => {
			database  => {
				type => 'object',
				optional => 1,
				can => ['selectall_arrayref', 'columns']
			},
			join_column    => { type => 'string',   optional => 1 },
			filter         => { type => 'hashref',  optional => 1 },
			remove_columns => { type => 'arrayref', optional => 1 },
		},
		input => (@args ? get_params(undef, @args) : {}) // {},
	);

	$db //= $p->{database};

	croak $self->_err('error_invalid_db', $idx)
		unless blessed($db)
		    && $db->can('selectall_arrayref')
		    && $db->can('columns');

	# Determine and register the local join column name for this database
	my $local_jc = $p->{join_column} // $self->{_join_col};
	$self->{_join_map}{$idx} = $local_jc if $p->{join_column};
	# Security: deep-copy the filter; same rationale as the constructor's _copy_filters call.
	$self->{_filters}{$idx}  = _copy_criteria($p->{filter}) if $p->{filter};

	my $cols         = $db->columns();
	my %col_presence = map { $_ => 1 } @{$cols};

	croak $self->_err('error_join_col_missing', $local_jc, $idx, ref($db))
		unless $col_presence{$local_jc};

	# Register the new database
	push @{ $self->{_dbs} },     $db;
	push @{ $self->{_db_cols} }, \%col_presence;

	# Update column routing: last-database-wins for duplicates, unless a
	# collision_prefix is configured for this index (in which case the
	# duplicate is published under "$prefix.$col" instead of overwriting).
	my $prefix = $self->{_collision_prefix}{$idx};
	$self->{_col_rename}[$idx]   //= {};
	$self->{_col_unrename}[$idx] //= {};

	for my $col (@{$cols}) {
		next if $local_jc ne $self->{_join_col} && $col eq $local_jc;

		my $pub;
		if (defined $prefix && exists $self->{_col_db}{$col} && $col ne $self->{_join_col}) {
			# Same guard as _build_col_index: never prefix the join_column itself.
			$pub = "$prefix.$col";
			$self->{_col_rename}[$idx]{$col}   = $pub;
			$self->{_col_unrename}[$idx]{$pub} = $col;
		} else {
			$pub = $col;
		}

		next if $self->{_removed_cols}{$pub};
		$self->{_col_db}{$pub} = $idx;
	}

	# Invalidate memoisation caches
	$self->{_col_cache}    = undef;
	$self->{_schema_cache} = undef;

	# Warn about schema type mismatches introduced by the new database.
	$self->_validate_schema_types();

	# Invalidate the SQLite join cache: a new source requires a full rebuild.
	if (my $old = delete $self->{_sqlite_cache}) {
		local $@;
		eval { $old->{dbh}->disconnect } if $old->{dbh};
	}

	# Propagate logger if one is configured
	if (my $log = $self->{_logger}) {
		$db->set_logger($log);
	}

	# Apply any column removals requested for this database
	if (my $rc = $p->{remove_columns}) {
		$self->remove_column($_) for @{$rc};
	}

	return $self;
}

=head2 remove_column

=head3 SYNOPSIS

    $join->remove_column('email');

    # Chainable
    $join->remove_column('internal_id')->remove_column('audit_ts');

=head3 DESCRIPTION

Permanently hides a column from the merged view.  After this call:

=over 4

=item *

The column does not appear in C<columns()> or C<schema()>.

=item *

Returned row hashrefs do not contain the column key.

=item *

Any query criterion that references the removed column is silently dropped
(with a C<carp> warning).

=back

The C<join_column> cannot be removed; attempting to do so will C<croak>.
Removing a column that does not exist in any database is silently ignored
(the call is idempotent and safe).  The C<columns()> and C<schema()>
memoisation caches are cleared automatically.

=head3 API SPECIFICATION

=head4 Input

    $col    Positional string: the column name to remove.

            DOMAIN -- EP valid:   any string; non-existent columns are silently
                                  ignored (idempotent call, returns $self).
            DOMAIN -- EP invalid: join_column value => croak error_remove_join_col.
            DOMAIN -- BVA:        undef and '' are explicit no-ops (returns $self).
                                  These are below the minimum meaningful string
                                  length and are handled without any warning.

=head4 Output

    Returns C<$self> to support method chaining.

=head3 EXAMPLE

    # Hide private fields immediately after construction
    my $join = Database::Join->new(
        databases   => [ $customers, $loyalty ],
        join_column => 'entry',
    )->remove_column('email')
     ->remove_column('internal_notes');

    # Verify they are gone
    my $cols = $join->columns();
    # 'email' and 'internal_notes' are absent

=head3 MESSAGES

    error_remove_join_col -- attempt to remove the join_column itself

=cut

sub remove_column {
	my ($self, $col) = @_;

	# Premise: undef and '' are provably no-ops (nothing to remove).
	# Conclusion: guard at the top eliminates two separate defined() checks below.
	return $self unless defined $col && length $col;

	# Premise: $col is defined (proven above) and join_col is always a non-empty string.
	# Conclusion: direct string comparison is safe without a redundant defined() check.
	croak $self->_err('error_remove_join_col', $col)
		if $col eq $self->{_join_col};

	$self->{_removed_cols}{$col} = 1;
	delete $self->{_col_db}{$col};
	$self->{_col_cache}    = undef;
	$self->{_schema_cache} = undef;
	$self->{_removed_list} = undef;	# invalidate the cached removed-column list

	return $self;
}

=head2 query

Not supported.  C<Database::Join> does not implement the
C<Database::Abstraction::Query> chained builder because the builder's
C<.all()> / C<.first()> methods would be targeting a single component DA
rather than the merged view.  Calling this method will always C<croak>.

Use C<selectall_arrayref>, C<selectall_array>, C<fetchrow_hashref>,
C<count>, or C<each_row> against the C<Database::Join> object instead.

=cut

sub query {
	my $self = $_[0];
	croak $self->_err('error_query_unsupported');
}

=head2 group_by

Not supported.  C<Database::Join> does not implement the
C<Database::Abstraction::Query> fluent chain entry point because the chain's
C<.all()> / C<.first()> methods would target a single component DA rather
than the merged view.  Calling this method will always C<croak>.

Use C<aggregate()> against the C<Database::Join> object instead.

=cut

sub group_by {
	my $self = $_[0];
	croak $self->_err('error_group_by_unsupported');
}

=head2 execute

Not supported.  Raw SQL cannot span heterogeneous backends that may use
different database engines.  Calling this method will always C<croak>.

Use C<selectall_arrayref> or C<fetchrow_hashref> to query the joined view.

=cut

sub execute {
	my $self = $_[0];
	croak $self->_err('error_execute_unsupported');
}

=head2 AUTOLOAD - column shortcut

Calling an unknown method whose name matches a visible column name performs
a column lookup across the merged view.

=head3 SYNOPSIS

    # Scalar context: value from the first matching row
    my $name  = $join->name(entry => 'C001');

    # List context: values from every matching row
    my @tiers = $join->tier();

    # With a positional join-key argument (when join_column is 'entry')
    my $score = $join->score('C001');

=head3 DESCRIPTION

AUTOLOAD routes the call to the appropriate component database by looking up
the column name in the internal column-ownership index.

When either C<join_map> or C<filters> is active, AUTOLOAD performs a full
join query instead of delegating directly to the owning database.  This is
necessary because:

=over 4

=item *

With C<join_map>, the owning database's primary key may differ from the
canonical join key used in the call arguments.

=item *

With C<filters>, bypassing the join would return rows that the filter is
meant to exclude.

=back

In list context, every matching merged row contributes one value to the
returned list.  In scalar context, only the first row's value is returned.

Calling a method whose name begins with C<_> (a private method) via AUTOLOAD
will C<croak> with a clear error message rather than being silently ignored.

=head3 API SPECIFICATION

=head4 Input

    The method name is a column name of the merged view (see columns()).

    Calling conventions for the arguments:
      1. No arguments       -- every row
      2. One plain scalar   -- shorthand for autoload_pk => $scalar
                               (autoload_pk defaults to join_column)
      3. Key-value pairs    -- criteria, as for selectall_arrayref

    sort_by, limit and offset are accepted as for selectall_arrayref.

=head4 Output

    List context:    the list of that column's values, one per matching row.
    Scalar context:  the value from the first matching row, or undef.
    A method named DESTROY is never routed here.

=head3 EXAMPLE

    # Lookup a single customer's name (scalar context)
    my $name = $join->name('C001');   # 'C001' maps to entry => 'C001'
    print "Name: $name\n";

    # Get every tier value in the view (list context)
    my @all_tiers = $join->tier();
    my %freq;
    $freq{$_}++ for @all_tiers;

    # join_map active: AUTOLOAD runs a full join so the criteria are
    # translated correctly between the canonical and local key names.
    my @leesburg_states = sort $join->state('Leesburg');
    # ['Florida', 'Virginia'] if Leesburg appears in two states

=head3 PSEUDOCODE

    extract column name from $AUTOLOAD
    return if DESTROY
    croak if column name starts with '_' (private method guard)
    croak if column name is not in _col_db (unknown column)
    if join_map or filters are active:
        parse calling arguments using _parse_query_args
        call _joined_query to get all merged rows
        return map { $_->{col} } @rows  in list context
        return $rows[0]{col}            in scalar context
    else:
        delegate directly to the owning database

=head3 MESSAGES

    (croak) Database::Join: cannot call private method '_NAME' via AUTOLOAD
        -- Method name begins with '_'.  Private methods must be called directly,
           not via AUTOLOAD.  This is a programming error.

    (croak) Database::Join: unknown column 'NAME'
        -- Method name does not match any visible column in the merged view.
           Check spelling, or whether the column was removed with remove_column().

=cut

our $AUTOLOAD;

sub AUTOLOAD {
	my $self = shift;

	my ($col) = $AUTOLOAD =~ /
		::      # package separator — skip the fully-qualified prefix
		(\w++)  # method name: possessive quantifier commits immediately;
		        # no backtrack possible because \w chars cannot match \z
		\z      # strict end-of-string (\z never matches a trailing newline,
		        # unlike $ which can — important if $AUTOLOAD ever embeds \n)
	/x;

	# Private methods must not be reached via AUTOLOAD — croak immediately so
	# typos like $join->_join_col are not silently swallowed.
	# substr() avoids regex-engine overhead for this single-character prefix check.
	croak ref($self), ": cannot call private method '$col' via AUTOLOAD"
		if substr($col, 0, 1) eq '_';

	my $db_idx = $self->{_col_db}{$col};
	croak ref($self), ": unknown column '$col'" unless defined $db_idx;

	# Use a full join query when join_map OR filters are active.  Direct
	# delegation to the owning database would bypass the join key translation
	# (join_map) and skip any permanent per-database row filters (filters).
	if (%{ $self->{_join_map} } || %{ $self->{_filters} }) {
		# _autoload_pk is the autoload_pk constructor param (defaults to join_column).
		my $params   = $self->_parse_query_args($self->{_autoload_pk}, @_);
		my $sort_by = delete $params->{sort_by};
		my $limit    = delete $params->{limit};
		my $offset   = delete $params->{offset};
		my $rows     = $self->_joined_query($params, sort_by => $sort_by, limit => $limit, offset => $offset);
		return map { $_->{$col} } @{$rows} if wantarray;
		return @{$rows} ? $rows->[0]{$col} : undef;
	}

	# $db is resolved here (not earlier) to avoid a dead store on the join path above.
	my $db = $self->{_dbs}[$db_idx];
	return $db->$col(@_);
}

sub DESTROY {
	my ($self) = @_;
	# Disconnect and release the cached SQLite handle (if any) so File::Temp
	# can unlink the temp file before the object is freed.
	if (my $cache = delete $self->{_sqlite_cache}) {
		local $@;
		eval { $cache->{dbh}->disconnect } if $cache->{dbh};
		# $cache->{tmpfile} (File::Temp, UNLINK => 1) is released here.
	}
}

# ---------------------------------------------------------------------------
# Private helpers
# ---------------------------------------------------------------------------

# _parse_query_args( $self, $positional_key, @caller_args ) -> \%params
# Purpose: Normalise the three calling conventions used by every public query
#          method and AUTOLOAD into a single criteria hashref.
# Entry:   $positional_key -- the column name mapped to a bare scalar argument;
#          pass undef to use the join_column (the default for public methods).
# Exit:    Always returns a hashref; never undef.
sub _parse_query_args :Protected {
	my ($self, $key, @args) = @_;
	# D~ elimination (Modus Tollens): when @args is empty the early return fires
	# before $key is ever read, making the $key //= assignment a dead store.
	# Moving the guard above the assignment removes the wasted hash dereference.
	return {} unless @args;
	$key //= $self->{_join_col};
	return { $key => $args[0] }        if @args == 1 && !ref($args[0]);
	return get_params(undef, @args) // {};
}

# _err( $self, $msg_key, @sprintf_args ) -> $string
# Convenience wrapper around _msg for use after construction, so callers do
# not have to extract $self->{_i18n} at every error site.
sub _err :Protected {
	my ($self, $key, @args) = @_;
	return _msg($self->{_i18n}, $key, @args);
}

# _build_col_index()
# Purpose: Populate _col_db (column_name => db_index) and _db_cols
#          (per-db column-presence hashrefs) by calling columns() on each
#          component database at construction time.
# Entry:   _dbs, _join_col, _join_map must already be set.
# Exit:    _col_db and _db_cols are set; join_column verified in every db.
# Effects: Croaks if any database is missing its join key column.
sub _build_col_index :Protected {
	my ($self) = @_;

	my $join_col = $self->{_join_col};
	my $cp       = $self->{_collision_prefix} // {};
	my %col_db;
	my @db_cols;
	my @col_rename;    # per-db: { orig_col => published_col } for renamed collisions
	my @col_unrename;  # per-db: { published_col => orig_col } reverse map

	for my $i (0 .. $#{ $self->{_dbs} }) {
		my $db        = $self->{_dbs}[$i];
		my $local_jc  = $self->{_join_map}{$i} // $join_col;
		my $cols      = $db->columns();
		$db_cols[$i]      = { map { $_ => 1 } @{$cols} };
		$col_rename[$i]   = {};
		$col_unrename[$i] = {};

		# Guard: a join_map value that is a reference (e.g. a hashref) would
		# stringify to "HASH(0x...)" when interpolated into an error message,
		# leaking a heap address to callers.  Reject early with a clear message.
		croak $self->_err('error_join_col_missing', "(join_map[$i] must be a string)", $i, ref($db))
			if ref $local_jc;

		croak $self->_err('error_join_col_missing', $local_jc, $i, ref($db))
			unless $db_cols[$i]{$local_jc};

		# collision_prefix only applies to secondary databases (index > 0);
		# an index-0 entry is meaningless and silently ignored.
		my $prefix = ($i > 0) ? $cp->{$i} : undef;

		# Guard: a collision_prefix value that is a reference would stringify
		# to "HASH(0x...)" or "ARRAY(0x...)" when interpolated into "$prefix.$col",
		# leaking a heap address into every column name, columns(), schema(), and
		# merged row hashref.  This is the same class of leak as the join_map guard
		# above; reject early with a clear message before any column name is built.
		croak $self->_err('error_invalid_prefix', $i)
			if defined $prefix && ref $prefix;

		for my $col (@{$cols}) {
			# Skip the local alias for the join key — it is not a data column
			next if $local_jc ne $join_col && $col eq $local_jc;

			if (defined $prefix && exists $col_db{$col} && $col ne $join_col) {
				# Column already claimed by an earlier database AND a prefix is
				# configured: publish the collision as "$prefix.$col" so both
				# values survive in the merged row rather than one silently winning.
				# The join_column itself is never prefixed — it is the shared merge
				# key and is always broadcast by name; renaming it would break routing.
				my $pub = "$prefix.$col";
				$col_rename[$i]{$col}   = $pub;
				$col_unrename[$i]{$pub} = $col;
				$col_db{$pub} = $i;
			} else {
				# No collision, or no prefix configured: last database wins
				# (preserved backward-compatible behaviour).
				$col_db{$col} = $i;
			}
		}
	}

	$self->{_col_db}       = \%col_db;
	$self->{_db_cols}      = \@db_cols;
	$self->{_col_rename}   = \@col_rename;
	$self->{_col_unrename} = \@col_unrename;

	return;
}

# _validate_schema_types()
# Purpose: Carp when two databases share a column name (without collision_prefix)
#          but disagree on its type, which would cause silent type coercion.
# Entry:   _dbs, _col_rename, _join_map, _join_col are all populated.
# Exit:    Emits one carp per mismatched column; no other side effects.
sub _validate_schema_types :Protected {
	my ($self) = @_;

	my $join_col = $self->{_join_col};
	my %seen;    # col_name => { idx => $i, type => $type_str }

	for my $i (0 .. $#{ $self->{_dbs} }) {
		my $db       = $self->{_dbs}[$i];
		my $s        = do { local $@; eval { $db->schema() } } // {};
		my $local_jc = $self->{_join_map}{$i} // $join_col;
		my $renames  = $self->{_col_rename}[$i] // {};

		for my $orig_col (keys %{$s}) {
			# Skip the join-key alias (a different name for the same join key)
			next if $local_jc ne $join_col && $orig_col eq $local_jc;

			# Skip the canonical join column itself — types may legitimately
			# differ between DAs (e.g. INTEGER PK vs TEXT) without causing issues
			# because the join column is not a data column.
			next if $orig_col eq $join_col;

			# Skip columns that have a collision prefix configured for this DB:
			# they are published under distinct names, so no silent merge occurs.
			next if exists $renames->{$orig_col};

			# Normalise to a plain type string; skip if the DA returns no type.
			my $entry    = $s->{$orig_col};
			my $type_str = ref($entry) eq 'HASH'
				? uc($entry->{type} // '')
				: uc($entry // '');
			next unless length $type_str;

			if (exists $seen{$orig_col}) {
				my $prev = $seen{$orig_col};
				if ($prev->{type} ne $type_str) {
					carp $self->_err(
						'warn_schema_type_mismatch',
						$orig_col,
						$prev->{type}, $prev->{idx},
						$type_str,     $i,
					);
				}
			} else {
				$seen{$orig_col} = { idx => $i, type => $type_str };
			}
		}
	}

	return;
}

# _partition_criteria( \%params ) -> \@per_db
# Purpose: Split a flat criteria hashref into one slice per component database.
# Entry:   $params is a criteria hashref; all keys must be column names or
#          join_column.
# Exit:    Returns an arrayref of per-database criteria hashrefs.  The
#          join_column criterion is broadcast to every database using each
#          database's local join-key name.  Unknown columns trigger a carp.
# Effects: Carps for each unrecognised column name.
sub _partition_criteria :Protected {
	my ($self, $params) = @_;

	my $join_col = $self->{_join_col};
	my $n        = scalar @{ $self->{_dbs} };
	my @per_db   = map { {} } 1 .. $n;

	for my $col (keys %{$params}) {
		if ($col eq $join_col) {
			# Broadcast to every database using each one's local key column name.
			# Shallow-copy operator hashrefs so a malicious component DA that
			# mutates its criteria hashref contents cannot corrupt siblings.
			my $val = $params->{$col};
			for my $i (0 .. $n - 1) {
				my $local = $self->{_join_map}{$i} // $join_col;
				$per_db[$i]{$local} = ref($val) eq 'HASH' ? { %{$val} } : $val;
			}
		} elsif ($col eq 'join') {
			# DA accepts a 'join =>' criteria key for SQL JOINs within one table.
			# DJ cannot route such a criterion to a component DA meaningfully, so
			# croak early with a diagnostic rather than silently dropping it.
			croak $self->_err('error_join_criterion');
		} elsif (defined(my $idx = $self->{_col_db}{$col})) {
			# Translate the published column name back to the database's own name
			# when the column was renamed for a collision (e.g. "pfx.col" -> "col").
			# Invariant: _col_unrename[$idx] is always initialised to {} by _build_col_index
		# and add_database, so the // {} fallback can never trigger (transitive reduction).
		my $db_col = $self->{_col_unrename}[$idx]{$col} // $col;
			$per_db[$idx]{$db_col} = $params->{$col};
		} else {
			carp $self->_err('warn_unknown_column', $col);
		}
	}

	return \@per_db;
}

# _respell_list_ops( \@per_db, $for_da ) -> \@per_db
# Purpose: Let callers use either spelling of the set operators.  SQL spells
#          them IN / NOT IN (the SQLite backend); Database::Abstraction spells
#          them -in / -not_in and croaks "Unknown operator 'IN'" otherwise.
# Entry:   \@per_db is the partitioned criteria; $for_da is true to produce
#          the Database::Abstraction spelling, false for the SQL spelling.
# Exit:    The same arrayref, with each affected operator hashref replaced by
#          a new one.
# Effects: The caller's own hashrefs are never modified.
# Notes:   Only the spelling given to Database::Abstraction (-in/-not_in) is
#          matched case-insensitively: 'in' is accepted there, but is not
#          rewritten to 'IN' for the SQLite path, which needs exact case.
sub _respell_list_ops {
	my ($per_db, $for_da) = @_;

	for my $crit (@{$per_db}) {
		for my $col (keys %{$crit}) {
			my $val = $crit->{$col};
			next unless ref($val) eq 'HASH';
			my %new;
			my $changed;
			for my $op (keys %{$val}) {
				my $new_op = $for_da ? $LIST_OP_TO_DA{ uc $op } : $LIST_OP_TO_SQL{ lc $op };
				$changed = 1 if defined $new_op && $new_op ne $op;
				$new{ $new_op // $op } = $val->{$op};
			}
			$crit->{$col} = \%new if $changed;
		}
	}
	return $per_db;
}

# _select_rows( $db, \%criteria, \%pushdown_or_undef ) -> \@rows
# Purpose: Fetch a component database's rows, asking for only the primary's
#          keys when key pushdown applies, and falling back to the plain
#          criteria if the database can't answer that.
# Entry:   $db is a component database; $criteria is its partitioned criteria;
#          $pushdown is undef, or $criteria plus { local_jc => { -in => [...] } }.
# Exit:    Returns an arrayref of row hashrefs (never undef).
# Effects: Calls selectall_arrayref once, or twice when the pushdown query
#          croaks or returns a non-arrayref.
# Notes:   A plain function, not a :Protected method, because the parallel
#          path calls it inside a thread closure that deliberately doesn't
#          capture $self.  The fallback costs only time: rows for keys outside
#          the primary's are never merged, so either query gives the same
#          result.  A genuine error (e.g. a missing file) croaks again from the
#          fallback query, so it isn't hidden.  local $@ keeps a failed
#          pushdown from leaking into the caller's $@.
sub _select_rows {
	my ($db, $criteria, $pushdown) = @_;

	if ($pushdown) {
		my $rows = do { local $@; eval { $db->selectall_arrayref($pushdown) } };
		return $rows if ref($rows) eq 'ARRAY';
	}

	return $db->selectall_arrayref($criteria) // [];
}

# _understands_in( $db ) -> $bool
# Purpose: Whether a component database can be given a { -in => [...] }
#          criterion, i.e. whether its selectall_arrayref is
#          Database::Abstraction's own.
# Entry:   $db is a component database (any object with the DA interface).
# Exit:    True or false.
# Effects: None.
# Notes:   isa('Database::Abstraction') isn't enough: a subclass that overrides
#          selectall_arrayref with plain equality matching would compare each
#          row with the hashref and silently return nothing, losing rows from a
#          left join.  Database::Abstraction->can() is undef when the module
#          isn't loaded, so then nothing is pushed down.  Plain function, since
#          it needs no object state.
sub _understands_in {
	my $db = shift;

	my $da_select = Database::Abstraction->can('selectall_arrayref');
	my $db_select = blessed($db) ? $db->can('selectall_arrayref') : undef;

	return ($da_select && $db_select && $db_select == $da_select) ? 1 : 0;
}

# _pushdown_criteria( \@per_db, \%primary_index ) -> \@pushdown
# Purpose: Decide which secondary databases can be asked for only the primary's
#          keys, and build the criteria to ask them with.  Without this a
#          secondary with no criteria is read in full: joining 118 rows to a
#          3,800-row, 17 MB CSV read the whole CSV (0.32s of a 0.34s join;
#          0.02s with pushdown).
# Entry:   \@per_db is the partitioned criteria from _partition_criteria, with
#          base filters already overlaid; \%primary_index is the primary's
#          rows indexed by join key, from _fetch_indexed.
# Exit:    Returns an arrayref indexed like _dbs.  Element $i is a new criteria
#          hashref for secondary $i, or undef where pushdown doesn't apply:
#          an outer join (every secondary key is wanted); no primary keys; more
#          than $MAX_PUSHDOWN_KEYS keys; a secondary that already has a
#          criterion on its join column (the caller's restriction stands); or a
#          secondary whose query method isn't Database::Abstraction's own (see
#          _understands_in).
# Effects: None.  \@per_db is not modified, so the pushed-down key never
#          counts as a secondary's own criterion in the key-set resolution.
# Notes:   The keys are sorted so that the same primary gives the same query,
#          which keeps Database::Abstraction's query cache useful.
sub _pushdown_criteria :Protected {
	my ($self, $per_db, $primary_index) = @_;

	my @pushdown;
	my @keys = $self->{_join_type} eq 'outer' ? () : sort keys %{$primary_index};

	# An empty -in list is an SQL syntax error on some backends, and an empty
	# primary under left/inner already produced an empty result upstream
	if (@keys && @keys <= $MAX_PUSHDOWN_KEYS) {
		for my $i (1 .. $#{ $self->{_dbs} }) {
			my $db       = $self->{_dbs}[$i];
			my $local_jc = $self->{_join_map}{$i} // $self->{_join_col};
			next if exists $per_db->[$i]{$local_jc};
			next unless _understands_in($db);

			# A copy per database, as in _partition_criteria, so that one
			# database mutating its criteria can't affect another
			$pushdown[$i] = { %{ $per_db->[$i] }, $local_jc => { $DA_IN_OP => [ @keys ] } };
		}
	}

	return \@pushdown;
}

# _fetch_indexed( $db_idx, \%criteria [, \%pushdown] ) -> \%join_val_to_\@rows
# Purpose: Query one component database and index its rows by join-key value.
# Entry:   $db_idx is the zero-based database index; $criteria is the
#          pre-partitioned criteria hashref for this database; $pushdown is
#          the optional key-pushdown criteria (see _select_rows).
# Exit:    Returns a hashref: join-key value => arrayref of row hashrefs.
#          Multiple rows sharing the same join-key value are all preserved
#          (important for the primary database when one key maps to many rows).
# Effects: Calls selectall_arrayref on the component database.
sub _fetch_indexed :Protected {
	my ($self, $db_idx, $criteria, $pushdown) = @_;

	my $db        = $self->{_dbs}[$db_idx];
	my $local_jc  = $self->{_join_map}{$db_idx} // $self->{_join_col};

	my $rows = _select_rows($db, $criteria, $pushdown);

	my %indexed;
	for my $row (@{$rows}) {
		my $key = $row->{$local_jc};
		next unless defined $key;
		push @{ $indexed{$key} }, $row;
	}

	return \%indexed;
}

# _joined_query( \%params, %opts ) -> \@merged_rows
#
# Purpose: Dispatcher — routes to the array (in-memory) or SQLite join backend
#          based on $self->{_backend}.  %opts are passed through to the backend
#          (currently: sort_by, limit, offset).
sub _joined_query :Protected {
	my ($self, $params, %opts) = @_;
	my $backend = $self->{_backend};
	return $self->_joined_query_array($params, %opts) if $backend eq 'array';
	return $self->_sqlite_join($params, %opts);
}

# _joined_query_array( \%params ) -> \@merged_rows
#
# Purpose: Core in-memory join algorithm.  Partitions criteria, fetches per-database
#          results, resolves the key set, and merges rows.
#
# Key-set resolution (applied for each secondary database after the primary):
#
#   If the database had criteria in this query call (after base filter overlay),
#   it acts as an INNER-JOIN partner: only keys present in its filtered result
#   survive.  This gives WHERE-clause semantics even under a LEFT join.
#
#   If the database had NO effective criteria:
#     inner  -> intersect  (standard inner join)
#     left   -> no change  (primary defines the key set)
#     outer  -> union      (all keys from any database)
#
# Row merge: for each qualifying primary row, secondary rows are overlaid in
# index order.  For duplicate columns, later databases win.  Local join-key
# aliases are renamed to the canonical join_column before merging.
# Removed columns are deleted from every merged row.
# _validate_pagination( $limit, $offset ) -> ($validated_limit, $validated_offset)
#
# Purpose: Single source of truth for pagination parameter validation.
#          Shared by _joined_query_array (array path) and _sqlite_join (SQLite path).
# Entry:   $limit and $offset are raw caller values -- may be undef, negative,
#          non-integer, etc.
# Exit:    Returns the original values when valid; returns undef (with carp) when
#          invalid.  Premise: after this call, limit ∈ ℤ+ ∪ {undef} and
#          offset ∈ ℤ≥0 ∪ {undef}.  All downstream guards may safely rely on this.
sub _validate_pagination :Protected {
	my ($self, $limit, $offset) = @_;
	# Syllogism: limit must be a positive integer ∧ matches /^\d+\z/a ∧ >= 1.
	# Conclusion: any value that fails either check is treated as absent.
	# \z (not $): rejects strings ending with \n that $ would silently accept.
	# /a flag:    restricts \d to ASCII [0-9]; rejects Unicode decimal digits
	#             (e.g. Arabic-Indic ٣) that \d matches but Perl's numeric
	#             coercion would silently treat as 0, bypassing the >= 1 guard.
	if (defined $limit) {
		if ($limit !~ /^\d+\z/a || $limit < 1) {
			carp('Database::Join: limit must be a positive integer; ignored');
			undef $limit;
		}
	}
	# Syllogism: offset must be a non-negative integer ∧ matches /^\d+\z/a.
	# Conclusion: any value that fails the check is treated as absent.
	# Same \z / /a rationale as limit above.
	if (defined $offset) {
		if ($offset !~ /^\d+\z/a) {
			carp('Database::Join: offset must be a non-negative integer; ignored');
			undef $offset;
		}
	}
	return ($limit, $offset);
}

sub _joined_query_array :Protected {
	my ($self, $params, %opts) = @_;
	my $sort_by  = $opts{sort_by};
	my $limit    = $opts{limit};
	my $offset   = $opts{offset};
	my $distinct = $opts{distinct};
	my $columns  = $opts{columns};

	# Fast path: skip Sub::Protected dispatch entirely when no pagination params are
	# supplied (the common case).  Saves one method-lookup overhead per query.
	($limit, $offset) = $self->_validate_pagination($limit, $offset)
		if defined $limit || defined $offset;

	my $join_col  = $self->{_join_col};
	my $join_type = $self->{_join_type};
	my $n         = scalar @{ $self->{_dbs} };

	my $per_db = _respell_list_ops($self->_partition_criteria($params), 1);

	# Overlay any per-database base filters onto the partitioned criteria.
	# A filtered database always has effective criteria, so $had_criteria will
	# be true for it — giving inner-join key-set semantics regardless of join_type.
	for my $i (0 .. $n - 1) {
		my $base = $self->{_filters}{$i} // {};
		next unless %{$base};
		$per_db->[$i] = _merge_criteria($base, $per_db->[$i]);
	}

	# Fetch and index each database with its own criteria slice.
	my @indexed;
	$indexed[0] = $self->_fetch_indexed(0, $per_db->[0]);

	# Early exit: for inner and left joins, an empty primary result means the
	# key set is provably empty (left: primary defines it; inner: ∩ ∅ = ∅).
	# Skipping secondary fetches avoids up to N-1 unnecessary DA round-trips.
	#
	# Two guards prevent premature exit:
	#   (a) join-column broadcast: when a join-col criterion is present it must
	#       be physically delivered to each secondary DA (the call itself is what
	#       forwards it; the partition only prepared the per-db slice).
	#   (b) secondary-owned criteria: a secondary with its own criteria (e.g.
	#       score => $val) must still be queried so those criteria are delivered.
	#       Without the call the DA never receives them — breaking the partition-
	#       isolation invariant the security tests verify.
	my $local_jc_0_early    = $self->{_join_map}{0} // $join_col;
	my $sec_has_criteria    = grep { %{ $per_db->[$_] } } 1 .. $n - 1;
	return [] if !%{ $indexed[0] }
	          && $join_type ne 'outer'
	          && !exists $per_db->[0]{$local_jc_0_early}
	          && !$sec_has_criteria;

	# Fetch and index secondary databases.
	# With parallel => 1 and 2+ secondaries: spawn one Perl thread per secondary
	# so all secondaries are queried concurrently.  Total latency becomes
	# max(DA latencies) instead of sum(DA latencies).  The primary was already
	# fetched sequentially above (needed for the early-exit short-circuit).
	# The thread closure captures only $db, $crit, $push and $local_jc (plain scalars
	# or in-memory data) — $self is intentionally not captured to avoid copying
	# the full blessed hashref (including all DA refs) into each thread.
	# Falls back to sequential when: threads module is unavailable, n <= 2, or
	# parallel => 0 (the default).
	#
	# Windows / ithreads safety: cloned DBI handles inside DA objects are not
	# thread-safe.  Pre-initialise every secondary slot to {} so that if a thread
	# fails the slot holds a valid (empty) hashref rather than undef, which would
	# corrupt the inner-join key-set resolution.  Any secondary whose thread does
	# not deliver a valid hashref is re-fetched sequentially after all joins
	# complete, preserving correctness on every platform.
	$indexed[$_] = {} for 1 .. $n - 1;

	# Key pushdown: a secondary with no criteria on its join column would
	# otherwise be read in full, although only rows matching a primary key can
	# be merged under a left or inner join.  Ask it for just those keys.  A
	# separate criteria list is used for the fetch so that the pushed-down key
	# can never count as the secondary's own criteria in the key-set
	# resolution below (which would turn a left join into an inner one).
	# Outer joins need every secondary key, so they are excluded.  Only
	# databases using Database::Abstraction's own query method are asked,
	# since other implementations of the interface may not know -in.
	my @pushdown = @{ $self->_pushdown_criteria($per_db, $indexed[0]) };

	if ($self->{_parallel} && $n > 2) {
		$HAS_THREADS //= do { local $@; eval { require threads; 1 } ? 1 : 0 };
		if ($HAS_THREADS) {
			my @thr;
			for my $i (1 .. $n - 1) {
				my ($db, $crit, $push, $local_jc) = (
					$self->{_dbs}[$i], $per_db->[$i], $pushdown[$i],
					$self->{_join_map}{$i} // $join_col,
				);
				# Wrap thread creation: it can fail if the DA cannot be cloned
				# (e.g. DBI handles on Windows).  On failure we skip the push so
				# the sequential fallback below handles that secondary.
				local $@;
				my $t = eval {
					threads->create(sub {
						# eval inside the thread: prevents a DA exception from
						# killing the thread and returning an empty list to join().
						local $@;
						my $rows = eval { _select_rows($db, $crit, $push) } // [];
						my %idx;
						for my $row (@{$rows}) {
							my $key = $row->{$local_jc};
							push @{$idx{$key}}, $row if defined $key;
						}
						return ($i, \%idx);
					});
				};
				push @thr, $t if $t;
			}

			my %done;
			for my $t (@thr) {
				# eval on join: a thread that died (e.g. uncaught exception)
				# causes join() to rethrow on some platforms.
				local $@;
				my ($i, $idx);
				eval { ($i, $idx) = $t->join() };
				if (defined $i && ref($idx) eq 'HASH') {
					$indexed[$i] = $idx;
					$done{$i}    = 1;
				}
			}

			# Re-fetch sequentially any secondary not delivered by a thread.
			# This covers: thread creation failure, thread death, or an empty
			# result that may indicate a non-thread-safe DA (e.g. DBI on Windows).
			for my $i (1 .. $n - 1) {
				next if $done{$i};
				$indexed[$i] = $self->_fetch_indexed($i, $per_db->[$i], $pushdown[$i]);
			}
		} else {
			carp 'Database::Join: parallel => 1 requires the threads module; falling back to sequential';
			$indexed[$_] = $self->_fetch_indexed($_, $per_db->[$_], $pushdown[$_]) for 1 .. $n - 1;
		}
	} else {
		$indexed[$_] = $self->_fetch_indexed($_, $per_db->[$_], $pushdown[$_]) for 1 .. $n - 1;
	}

	# Premise: the key-set resolution loop starts at i=1 (primary seeds %key_set).
	# Conclusion: $had_criteria[0] is a dead store (D~); compute only for i >= 1.
	#
	# The broadcast join-column criterion (entry=>'A3' delivered to ALL databases)
	# must NOT count as "had criteria" for secondaries.  It is a key-range selector
	# on the merged view, not a predicate that bounds what the secondary contributes.
	# Only base filters and non-join-column query-time criteria trigger inner-join.
	my @had_criteria;
	for my $i (1 .. $n - 1) {
		my $local_jc   = $self->{_join_map}{$i} // $join_col;
		my $has_filter = !!%{ $self->{_filters}{$i} // {} };
		my $crit       = $per_db->[$i];
		# Avoid copying the criteria hash just to delete the join-col key.
		# Arithmetic is O(1) allocations: count total keys, subtract 1 when the
		# local join-col key is present.  Any result > 0 is truthy (has own criteria).
		my $own = (keys %{$crit}) - (exists $crit->{$local_jc} ? 1 : 0);
		$had_criteria[$i] = $has_filter || $own;
	}

	# Seed the key set from the primary database.
	# Hash-slice assignment avoids the intermediate 2K-element flat list that
	# map { $_ => 1 } would allocate before assigning to %key_set.  Values are
	# undef; only exists() is used for lookups, so the sentinel value is irrelevant.
	my %key_set;
	@key_set{ keys %{ $indexed[0] } } = ();

	# Merge in each secondary database.
	# Premise 1: indexed[$i] is a valid hashref (returned by _fetch_indexed).
	# Premise 2: join_type ∈ {left, inner, outer} (enforced by validate_strict).
	# Conclusion: the three branches below are exhaustive and mutually exclusive.
	for my $i (1 .. $n - 1) {
		if ($had_criteria[$i] || $join_type eq 'inner') {
			# Intersect: single-pass delete for keys absent from this secondary.
			# A single loop avoids the intermediate list that grep would allocate
			# before the delete loop could iterate it (saves O(K) allocations).
			for my $k (keys %key_set) {
				delete $key_set{$k} unless exists $indexed[$i]{$k};
			}
		} elsif ($join_type eq 'outer') {
			# Union: hash slice assignment is a single Perl op, not a per-key loop.
			@key_set{ keys %{ $indexed[$i] } } = ();
		}
		# left + no criteria: key_set unchanged (primary defines the set).
	}

	# Pre-hoist per-secondary constants outside the key loop.
	# $sec_local_jc[$i], the rename flag, and $sec_renames[$i] are all invariant
	# across every key and every primary row.  Computing them inside the key loop
	# wastes K dereferences per secondary database (K = number of qualifying keys).
	# Splitting the inner column loop on the rename flag eliminates the flag check
	# from inside the per-column loop, saving R-1 branch evaluations per secondary
	# per row (R = columns in the secondary row).
	my (@sec_local_jc, @sec_rename, @sec_renames);
	for my $i (1 .. $n - 1) {
		$sec_local_jc[$i] = $self->{_join_map}{$i};
		$sec_rename[$i]   = ($sec_local_jc[$i] && $sec_local_jc[$i] ne $join_col) ? 1 : 0;
		# _col_rename[$i] is always initialised to {} by _build_col_index / add_database
		# (transitive reduction: the // {} fallback can never trigger).
		$sec_renames[$i]  = $self->{_col_rename}[$i];
	}

	# Cache the removed-column list across calls; avoids extracting keys %hash every
	# query.  Lazily built here and invalidated to undef by remove_column().
	my $removed = ($self->{_removed_list} //= [keys %{ $self->{_removed_cols} }]);

	# Parse sort_by once before the merge loop so we can decide whether the
	# initial O(K log K) sort of %key_set is necessary.
	# When sort_by targets a column other than the join_col, that initial sort
	# is overridden by the final Schwarzian pass -- skip it to save a full sort.
	# When sort_by is absent or targets the join_col, the initial sort IS the
	# final order and must be kept.
	my ($ob_col, $ob_dir) = ($join_col, 'ASC');
	if (defined $sort_by) {
		my ($req_col, $req_dir) = ref($sort_by) eq 'ARRAY' ? @{$sort_by} : ($sort_by, 'ASC');
		$req_dir = uc($req_dir // 'ASC');
		unless ($req_dir eq 'ASC' || $req_dir eq 'DESC') {
			carp "Database::Join: sort_by direction '$req_dir' is not supported; using ASC";
			$req_dir = 'ASC';
		}
		if ($req_col ne $join_col && !exists $self->{_col_db}{$req_col}) {
			carp "Database::Join: sort_by column '$req_col' is not in the merged view; result sorted by join_column";
		} else {
			($ob_col, $ob_dir) = ($req_col, $req_dir);
		}
	}
	# True when sort_by targets a non-join column: the initial sort is redundant.
	my $ob_override = ($ob_col ne $join_col);

	# Build one merged result row for every primary-database row that qualifies.
	# Secondary databases act as lookup tables: when a key maps to multiple
	# secondary rows, the last one wins (consistent with construction-time
	# last-database-wins column routing).
	my @result;
	# When sort_by will override the join_col order, iterate keys unsorted (O(K))
	# instead of sorted (O(K log K)); the Schwarzian pass at the end reorders.
	for my $key ($ob_override ? keys %key_set : sort keys %key_set) {
		# Iterate directly over the arrayref: avoids copying primary rows into a
		# new @base_rows array (saves P element copies per key, P = rows per key).
		# $_EMPTY_PRIMARY_ROW ensures outer-join keys absent from the primary
		# produce one merged row; the shared sentinel is safe because %merged
		# copies its contents immediately (the {} is never mutated).
		for my $prow (@{ $indexed[0]{$key} // $_EMPTY_PRIMARY_ROW }) {
			my %merged = %{$prow};

			for my $i (1 .. $n - 1) {
				my $sec_arr = $indexed[$i]{$key};
				next unless $sec_arr && @{$sec_arr};

				# Write secondary columns directly into %merged without copying
				# the source row into a temporary hash first.
				# Before: %row_copy = %{$src}   then %merged = (%merged,%row_copy)
				#   → 2 full hash copies per secondary per row: O(C) + O(|merged|+C)
				# After: per-key loop writes straight into %merged
				#   → O(C) key assignments only; no intermediate allocation
				my $src = $sec_arr->[-1];

				if ($sec_rename[$i]) {
					my $local_jc = $sec_local_jc[$i];
					my $renames  = $sec_renames[$i];
					for my $k (keys %{$src}) {
						if ($k eq $local_jc) {
							# Translate local join-key alias to the canonical join_column name
							$merged{$join_col} = $src->{$k};
						} elsif (my $pub = $renames->{$k}) {
							$merged{$pub} = $src->{$k};
						} else {
							$merged{$k} = $src->{$k};
						}
					}
				} else {
					my $renames = $sec_renames[$i];
					for my $k (keys %{$src}) {
						if (my $pub = $renames->{$k}) {
							# Collision-renamed column: write under the published prefixed name
							$merged{$pub} = $src->{$k};
						} else {
							$merged{$k} = $src->{$k};
						}
					}
				}
			}

			delete @merged{@{$removed}} if @{$removed};
			push @result, \%merged;
		}
	}

	# Apply mandatory_filters (row-level security predicates).
	# These are construction-time guards applied on every query after the merge,
	# before sort and pagination, so they cannot be bypassed by caller criteria.
	if (@{ $self->{_mandatory_filters} }) {
		@result = grep { _pass_mandatory_filters($_, $self->{_mandatory_filters}) } @result;
	}

	# distinct: deduplicate merged rows.
	# With columns: project to those columns and deduplicate on their values.
	# Without columns: deduplicate on all column values (return distinct full rows).
	if ($distinct) {
		@result = @{ _apply_distinct_array(\@result, $columns) };
	}

	# Caller-specified ORDER BY.
	# $ob_col / $ob_dir / $ob_override were parsed BEFORE the merge loop.
	# Three cases:
	#   1. Non-join-col override ($ob_override true): Schwarzian transform
	#      O(R) key extractions + O(R log R) scalar comparisons -- cheaper than
	#      O(2R log R) hash dereferences that a naive sort block would make.
	#   2. join_col DESC: O(R) reverse -- already sorted ASC by the loop.
	#   3. join_col ASC (default): already in order, nothing to do.
	if ($ob_override) {
		# Schwarzian: decorate, sort, undecorate.
		# String comparison (cmp).  For accurate numeric ordering on large
		# numeric columns use backend => 'sqlite', which sorts by SQL type.
		my @tagged = map { [$_, $_->{$ob_col} // ''] } @result;
		if ($ob_dir eq 'DESC') {
			@result = map { $_->[0] } sort { $b->[1] cmp $a->[1] } @tagged;
		} else {
			@result = map { $_->[0] } sort { $a->[1] cmp $b->[1] } @tagged;
		}
	} elsif ($ob_dir eq 'DESC') {
		# join_col DESC: O(R) reverse is cheaper than O(R log R) re-sort
		# because the merge loop already produced join_col ASC order.
		@result = reverse @result;
	}
	# join_col ASC: @result is already in join_column ascending order.

	# LIMIT / OFFSET pagination — applied after ordering.
	# splice removes elements from the front (offset) then truncates to limit.
	if (defined $offset && $offset > 0) {
		splice(@result, 0, $offset);
	}
	if (defined $limit && $limit < scalar @result) {
		splice(@result, $limit);
	}

	return \@result;
}

# _cache_fresh() -> bool
# Purpose: Check whether the SQLite join cache is still valid.
# Entry:   $self->{_sqlite_cache} may or may not be set.
# Exit:    Returns 1 if the cache exists, the DBI handle is active, the source
#          count matches, and all source updated() timestamps match.  Returns 0
#          if any of these conditions fail (caller must rebuild the cache).
sub _cache_fresh :Protected {
	my ($self) = @_;

	my $cache = $self->{_sqlite_cache} // return 0;
	my $n     = scalar @{ $self->{_dbs} };

	return 0 if ($cache->{n} // 0) != $n;

	# Verify the DBI handle is still usable.
	return 0 unless do { local $@; eval { $cache->{dbh}{Active} } };

	# Verify that no source has been updated since the cache was built.
	# If a source does not implement updated(), skip the timestamp check for
	# it (the data is assumed stable; the cache stays valid indefinitely for
	# that source unless add_database() is called or the object is destroyed).
	for my $i (0 .. $n - 1) {
		my $cached_ts = $cache->{updated}{$i} // next;   # not captured → skip
		my $current_ts;
		do { local $@; $current_ts = eval { $self->{_dbs}[$i]->updated() } };
		next unless defined $current_ts;                  # no updated() → skip
		return 0 if $current_ts != $cached_ts;
	}

	return 1;
}

# _build_sqlite_cache()
# Purpose: Create (or rebuild) the persistent SQLite join cache.  Spills each
#          source database into a temp SQLite file using filter-only criteria;
#          SQLite-backed sources are zero-copy ATTACHed instead of spilled.
#          Query-time criteria are NOT applied here — they become WHERE clauses
#          in the per-call SQL generated by _sqlite_join.
# _sql_quote_identifier( $name ) -> $quoted
# Purpose: Produce a properly double-quoted SQL identifier, escaping any
#          embedded double-quote characters by doubling them (SQL standard).
#          Defence-in-depth: prevents SQL identifier injection when DA-supplied
#          column names or table names contain literal double-quote characters.
#          SQLite, like all ANSI SQL databases, represents a literal " inside a
#          double-quoted identifier as ""; this routine applies that transform.
# Entry:   $name — raw identifier string (column name, table name, or alias).
# Exit:    Returns the double-quoted, injection-safe SQL identifier string.
sub _sql_quote_identifier {
	my ($name) = @_;
	(my $safe = $name) =~ s/"/""/g;
	return "\"$safe\"";
}

# Entry:   _dbs, _join_map, _filters, _tmpdir must be set.
# Exit:    $self->{_sqlite_cache} holds {dbh, tmpfile, table_refs, source_cols,
#          is_attached, updated, n}.  Any previous cache is disconnected first.
#          Each spilled table has a B-tree index on its join column.
# Effects: Creates a File::Temp file (SUFFIX='.db', DIR=_tmpdir, UNLINK=1, EXLOCK=0).
#          Croaks with error_sqlite_connect if DBI::connect fails.
sub _build_sqlite_cache :Protected {
	my ($self) = @_;

	# Disconnect any previous cache to release the old temp file.
	if (my $old = delete $self->{_sqlite_cache}) {
		local $@;
		eval { $old->{dbh}->disconnect } if $old->{dbh};
	}

	require DBI;
	require File::Temp;

	my $join_col = $self->{_join_col};
	my $n        = scalar @{ $self->{_dbs} };

	# EXLOCK => 0: before 0.2307 File::Temp defaults to O_EXLOCK, as Perl 5.28's copy
	# does.  On a BSD that lock stops SQLite writing to the file: CREATE TABLE waits
	# out the busy timeout, then fails with "database is locked".
	my $tmpfile = File::Temp->new(
		SUFFIX => '.db',
		DIR    => $self->{_tmpdir},
		UNLINK => 1,
		EXLOCK => 0,
	);

	my $tmpdbh = DBI->connect(
		'dbi:SQLite:dbname=' . $tmpfile->filename, '', '',
		{ RaiseError => 1, PrintError => 0, AutoCommit => 1 },
	) or croak $self->_err('error_sqlite_connect', DBI->errstr // 'unknown error');

	my (@table_refs, @source_cols, @is_attached);

	for my $i (0 .. $n - 1) {
		my $db       = $self->{_dbs}[$i];
		my $local_jc = $self->{_join_map}{$i} // $join_col;

		# Zero-copy ATTACH path: unconditionally available when the source
		# implements dbi_source() returning a live SQLite handle.  Query-time
		# criteria for this source will go into the SQL WHERE clause.
		# eval wraps can() to suppress ISA warnings from stub packages in tests.
		if (do { local $@; eval { $db->can('dbi_source') } }) {
			# Probe dbi_source() in an isolated scope: local $@ prevents leaking
			# eval failure into the caller's $@; local $SIG{__WARN__} suppresses
			# spurious warnings from inherited dbi_source() probing non-SQLite DAs
			# (e.g. Database::Abstraction 0.46 base-class dbi_source() calling
			# _open() on a DA with no backing file).
			my $src = do {
				local $SIG{__WARN__} = sub {};
				local $@;
				eval { $db->dbi_source() }
			};
			if ($src && ref($src) eq 'HASH' && $src->{dbh} && $src->{table}
				&& eval { $src->{dbh}{Driver}{Name} } eq 'SQLite') {
				my ($db_file) = $src->{dbh}->selectrow_array(
					"SELECT file FROM pragma_database_list WHERE name='main'"
				);
				my $alias = "ext$i";
				$tmpdbh->do(sprintf("ATTACH DATABASE %s AS %s",
					$tmpdbh->quote($db_file), $alias));
				$table_refs[$i]  = $alias . '.' . _sql_quote_identifier($src->{table});
				$is_attached[$i] = 1;
				# Transitive reduction: new() and add_database() both validate
				# can('columns') before registering any DA (P1 invariant).
				# The else branch is dead code; the guard is vacuous.
				$source_cols[$i] = $db->columns();
				next;
			}
		}

		# Spill path: fetch rows using filter-only criteria.  Query-time
		# criteria are NOT applied here — they become WHERE clauses per call.
		my $filter_crit = $self->{_filters}{$i} // {};
		my $rows        = $db->selectall_arrayref($filter_crit) // [];

		# No need to check if $rows exists or not
		# Transitive reduction (P1 invariant): can('columns') is guaranteed for
		# all _dbs elements
		$source_cols[$i] = $db->columns();

		my $tbl  = "t$i";
		my $cols = $source_cols[$i] // [];

		my $col_defs = join(', ', map { _sql_quote_identifier($_) . ' TEXT' } @{$cols});
		$tmpdbh->do('CREATE TABLE ' . _sql_quote_identifier($tbl) . " ($col_defs)");
		# Index on the join column: upgrades ON-clause equality lookups from
		# an O(N²) full-table nested-loop scan to O(N log N) b-tree seek.
		# SQLite query planner uses it for INNER JOIN / LEFT JOIN ON expressions.
		$tmpdbh->do('CREATE INDEX ' . _sql_quote_identifier("${tbl}_jc")
			. ' ON ' . _sql_quote_identifier($tbl)
			. ' (' . _sql_quote_identifier($local_jc) . ')');

		if (@{$rows}) {
			my $col_list     = join(', ', map { _sql_quote_identifier($_) } @{$cols});
			my $placeholders = join(', ', ('?') x scalar @{$cols});
			my $sth = $tmpdbh->prepare(
				'INSERT INTO ' . _sql_quote_identifier($tbl) . " ($col_list) VALUES ($placeholders)"
			);
			my $batch = 0;
			$tmpdbh->begin_work;
			for my $row (@{$rows}) {
				$sth->execute(map { $row->{$_} } @{$cols});
				if (++$batch >= 1_000) {
					$tmpdbh->commit;
					$tmpdbh->begin_work;
					$batch = 0;
				}
			}
			$tmpdbh->commit;
		}
		$table_refs[$i]  = _sql_quote_identifier($tbl);
		$is_attached[$i] = 0;
	}

	# Snapshot updated() timestamps for cache-validity checks.
	my %updated;
	for my $i (0 .. $n - 1) {
		local $@;
		my $ts = eval { $self->{_dbs}[$i]->updated() };
		$updated{$i} = $ts unless $@;
	}

	$self->{_sqlite_cache} = {
		dbh         => $tmpdbh,
		tmpfile     => $tmpfile,
		table_refs  => \@table_refs,
		source_cols => \@source_cols,
		is_attached => \@is_attached,
		updated     => \%updated,
		n           => $n,
	};

	return;
}

# _sqlite_join( \%params ) -> \@merged_rows
#
# Purpose: Join via a persistent SQLite database cache.  The first call (or
#          any call after a source updated() changes) spills source data into
#          a File::Temp SQLite file via _build_sqlite_cache; subsequent calls
#          reuse the same file and handle.  A single SQL JOIN with a per-call
#          WHERE clause (built from query-time criteria) produces the result.
#          For 'auto' mode, uses count() or dbi_source() COUNT(*) to check
#          the threshold without fetching rows; falls back to
#          _joined_query_array when count <= $self->{_max_array_rows} or when
#          no count method is available.
# Entry:   $params is the query criteria hashref.
# Exit:    Returns arrayref of merged hashrefs sorted by join_column.
# Effects: On the first call (or after cache invalidation), creates a
#          File::Temp SQLite file in _tmpdir; the file persists until the
#          Database::Join object is destroyed or the source data changes.
sub _sqlite_join :Protected {
	my ($self, $params, %opts) = @_;
	my $count_only   = $opts{count_only} // 0;
	my $sort_by      = $opts{sort_by};
	my $limit        = $opts{limit};
	my $offset       = $opts{offset};
	my $create_table = $opts{create_table};  # when set, materialize into a real table
	my $distinct     = $opts{distinct};
	my $columns      = $opts{columns};

	# Transitive reduction: _validate_pagination is the single validation site.
	# count() and dbi_source() never supply limit/offset (both methods delete them
	# before calling _sqlite_join), so for those callers this is a cheap undef-check.
	($limit, $offset) = $self->_validate_pagination($limit, $offset);

	my $backend   = $self->{_backend};
	my $join_col  = $self->{_join_col};
	my $join_type = $self->{_join_type};
	my $n         = scalar @{ $self->{_dbs} };

	my ($per_db_query, $per_db_full, $had_criteria) = $self->_sqlite_criteria($params);

	# For 'auto' mode: check total row count without fetching rows.
	# Count(*) is used for dbi_source() sources; count() for others.
	# If any source supports neither, fall back to the array path.
	# Skipped when create_table is set — dbi_source() has already committed to
	# the SQLite path and we must materialise regardless of row count.
	if ($backend eq 'auto' && !defined $create_table) {
		my $total     = 0;
		my $can_count = 1;
		for my $i (0 .. $n - 1) {
			my $db  = $self->{_dbs}[$i];
			# dbi_source() path: COUNT(*) against the entire source table
			# (no WHERE) gives a conservative upper bound on the spilled size.
			if (do { local $@; eval { $db->can('dbi_source') } }) {
				my $src = do {
					local $SIG{__WARN__} = sub {};
					local $@;
					eval { $db->dbi_source() }
				};
				if ($src && ref($src) eq 'HASH' && $src->{dbh} && $src->{table}
					&& eval { $src->{dbh}{Driver}{Name} } eq 'SQLite') {
					my ($cnt) = $src->{dbh}->selectrow_array(
						'SELECT COUNT(*) FROM '
						. _sql_quote_identifier($src->{table})
					);
					$total += $cnt // 0;
					next;
				}
			}
			# count() path: only use it when the DA's own class directly defines
			# count() (not inherited).  Database::Abstraction's inherited count($entry)
			# takes a key argument and emits uninitialized-value warnings when called
			# with no args, so we must not invoke it for the threshold probe.
			my $pkg = ref($db) // '';
			if ($pkg && do { no strict 'refs'; defined &{"${pkg}::count"} }) {
				my ($cnt, $failed);
				do { local $@; $cnt = eval { $db->count() }; $failed = $@ };
				if ($failed) {
					$can_count = 0;
					last;
				}
				$total += $cnt // 0;
				next;
			}
			$can_count = 0;
			last;
		}
		if (!$can_count || $total <= $self->{_max_array_rows}) {
			my $rows = $self->_joined_query_array($params,
				sort_by => $sort_by, limit => $limit, offset => $offset);
			return $count_only ? scalar @{$rows} : $rows;
		}
	}

	# Ensure the SQLite cache is valid; rebuild if stale or absent.
	$self->_build_sqlite_cache() unless $self->_cache_fresh();

	my $cache       = $self->{_sqlite_cache};
	my $tmpdbh      = $cache->{dbh};
	my @table_refs  = @{ $cache->{table_refs}  };
	my @source_cols = @{ $cache->{source_cols} };
	my @is_attached = @{ $cache->{is_attached} };

	my ($where_sql, $bind_vals_ref) = $self->_sqlite_where(
		$per_db_query, $per_db_full, \@table_refs, \@is_attached);
	my @bind_vals = @{$bind_vals_ref};

	my $local_jc_0 = $self->{_join_map}{0} // $join_col;

	# Build JOIN clauses.  Hoisted before the SELECT list so the count_only
	# path can return early without building the (unused) column expressions.
	my $from     = $table_refs[0];
	my $join_sql = $self->_sqlite_join_clause(\@table_refs, $had_criteria, $local_jc_0);

	# COUNT(*) short-circuit: WHERE and JOIN are built; SELECT list and ORDER BY
	# are not needed.  selectrow_array returns a single integer without fetching rows.
	if ($count_only) {
		my ($cnt) = $tmpdbh->selectrow_array(
			'SELECT COUNT(*) FROM ' . $from . $join_sql . $where_sql,
			undef,
			@bind_vals,
		);
		return $cnt // 0;
	}

	# Build SELECT clause.
	# Walk sources in order, applying collision_prefix renaming exactly as
	# _build_col_index does: first occurrence of a column name wins; subsequent
	# occurrences in a source that has a collision_prefix are published as
	# "$prefix.$col"; removed columns are omitted.
	my %pub_seen;
	my @selects;
	my @select_pubs;  # parallel to @selects: published column name for each expression

	# Join-column expression: for outer joins, use COALESCE across all sources
	# so that B-only (primary-absent) rows carry their join key rather than NULL.
	unless ($self->{_removed_cols}{$join_col}) {
		my $jc_expr;
		if ($join_type eq 'outer' && $n > 1) {
			$jc_expr = 'COALESCE('
			         . join(', ', map {
			               my $lc = $self->{_join_map}{$_} // $join_col;
			               $table_refs[$_] . '.' . _sql_quote_identifier($lc)
			           } 0 .. $n - 1)
			         . ') AS ' . _sql_quote_identifier($join_col);
		} else {
			$jc_expr = $table_refs[0] . '.' . _sql_quote_identifier($local_jc_0);
			$jc_expr .= ' AS ' . _sql_quote_identifier($join_col) if $local_jc_0 ne $join_col;
		}
		push @selects, $jc_expr;
		push @select_pubs, $join_col;
		$pub_seen{$join_col} = 1;
	}

	# Non-join columns from the primary table.
	for my $col (@{$source_cols[0] // []}) {
		next if $col eq $local_jc_0;	# join column already handled above
		next if $self->{_removed_cols}{$col};
		$pub_seen{$col} = 1;
		push @selects, $table_refs[0] . '.' . _sql_quote_identifier($col);
		push @select_pubs, $col;
	}

	# Non-join columns from secondary tables, with collision_prefix renaming.
	for my $i (1 .. $n - 1) {
		my $local_jc = $self->{_join_map}{$i} // $join_col;
		my $prefix   = $self->{_collision_prefix}{$i};
		for my $col (@{$source_cols[$i] // []}) {
			next if $col eq $local_jc;	# join key already contributed above
			my $pub = $col;
			$pub = "$prefix.$col"
				if defined $prefix && exists $pub_seen{$col} && $col ne $join_col;
			next if $self->{_removed_cols}{$pub};
			$pub_seen{$pub} = 1;
			my $expr = $table_refs[$i] . '.' . _sql_quote_identifier($col);
			$expr   .= ' AS ' . _sql_quote_identifier($pub) if $pub ne $col;
			push @selects, $expr;
			push @select_pubs, $pub;
		}
	}

	# distinct + column projection: filter SELECT list to requested columns only.
	# When both distinct and columns are specified, project to those columns and
	# apply DISTINCT so the SQL engine deduplicates before returning rows.
	# Without columns, DISTINCT applies to all selected columns.
	if ($distinct && $columns && @{$columns}) {
		my %want = map { $_ => 1 } @{$columns};
		my @filtered;
		for my $j (0 .. $#selects) {
			push @filtered, $selects[$j] if $want{ $select_pubs[$j] };
		}
		@selects = @filtered;
	}

	# dbi_source() materialisation path: CREATE TABLE name AS SELECT ...
	# Executed BEFORE ORDER BY / LIMIT / OFFSET because they are irrelevant here —
	# the parent join will impose its own ordering and pagination per-call.
	# _sql_quote_identifier guards against any injection via the table name.
	# D~: $sort_by, $limit, $offset are dead stores on this path.  They were
	# parsed and validated above (shared with the normal query path) but the
	# caller of create_table always passes undef for these, so _validate_pagination
	# is a no-op and the variables are harmlessly abandoned at this return.
	if (defined $create_table) {
		my $mat_sql = 'SELECT ' . join(', ', @selects)
		            . ' FROM ' . $from . $join_sql . $where_sql;
		# Qualify with main: an unqualified name is looked up in the attached
		# databases too, so the DROP deleted an attached inner join's own
		# _dj_result (ext0._dj_result) before the SELECT below read it.
		$tmpdbh->do('DROP TABLE IF EXISTS main.' . _sql_quote_identifier($create_table));
		$tmpdbh->do('CREATE TABLE main.' . _sql_quote_identifier($create_table)
		          . ' AS ' . $mat_sql,
		          undef, @bind_vals);
		return;
	}

	# ORDER BY: default is join_column ascending.  Caller may override via
	# sort_by => 'col' or sort_by => ['col', 'DESC'].
	# For the join column on an outer join, reference the COALESCE alias.
	# For any other column, reference the published SELECT-list alias —
	# SQLite resolves ORDER BY aliases from the SELECT clause.
	my ($ob_col, $ob_dir) = ($join_col, 'ASC');
	if (defined $sort_by) {
		my ($req_col, $req_dir) = ref($sort_by) eq 'ARRAY' ? @{$sort_by} : ($sort_by, 'ASC');
		$req_dir = uc($req_dir // 'ASC');
		unless ($req_dir eq 'ASC' || $req_dir eq 'DESC') {
			carp "Database::Join: sort_by direction '$req_dir' is not supported; using ASC";
			$req_dir = 'ASC';
		}
		if ($req_col ne $join_col && !exists $self->{_col_db}{$req_col}) {
			carp "Database::Join: sort_by column '$req_col' is not in the merged view; result sorted by join_column";
		} else {
			($ob_col, $ob_dir) = ($req_col, $req_dir);
		}
	}
	my $order_expr = ($ob_col eq $join_col)
	    ? (($join_type eq 'outer' && $n > 1)
	          ? _sql_quote_identifier($join_col)
	          : $table_refs[0] . '.' . _sql_quote_identifier($local_jc_0))
	    : _sql_quote_identifier($ob_col);
	my $select_kw = $distinct ? 'SELECT DISTINCT' : 'SELECT';
	my $sql = $select_kw . ' '
	        . join(', ', @selects)
	        . ' FROM ' . $from . $join_sql
	        . $where_sql
	        . ' ORDER BY ' . $order_expr . ($ob_dir eq 'DESC' ? ' DESC' : '');

	# LIMIT / OFFSET pagination — appended after ORDER BY as bind parameters
	# (never interpolated) to prevent any SQL injection from caller values.
	# OFFSET without LIMIT uses LIMIT -1 (SQLite extension: "all rows from offset").
	my @page_bind;
	if (defined $limit) {
		$sql .= ' LIMIT ?';
		push @page_bind, $limit;
		if (defined $offset) {
			$sql .= ' OFFSET ?';
			push @page_bind, $offset;
		}
	} elsif (defined $offset) {
		$sql .= ' LIMIT -1 OFFSET ?';
		push @page_bind, $offset;
	}

	# prepare_cached reuses the parsed statement when the same SQL is executed
	# again (e.g. identical criteria pattern in a pagination or batch loop),
	# avoiding repeated statement compilation overhead.  fetchall_arrayref
	# always exhausts the result set, so the handle is never left active.
	my $sth = $tmpdbh->prepare_cached($sql);
	$sth->execute(@bind_vals, @page_bind);
	return $sth->fetchall_arrayref({});
}

# _sqlite_criteria( \%params ) -> ( $per_db_query, \@per_db_full, \@had_criteria )
# Purpose: Partition query-time criteria and overlay per-db filters.
# Extracted from _sqlite_join so _sqlite_aggregate can reuse the same logic.
sub _sqlite_criteria :Protected {
	my ($self, $params) = @_;
	my $join_col = $self->{_join_col};
	my $n        = scalar @{ $self->{_dbs} };

	my $per_db_query = _respell_list_ops($self->_partition_criteria($params), 0);

	# Inject mandatory_filters into per_db_query BEFORE building per_db_full.
	# Injecting here ensures they are present in:
	#   - per_db_query (used by _sqlite_where for non-attached/spilled sources)
	#   - per_db_full  (built below by merging base_filter + per_db_query, so
	#                   mandatory criteria flow through automatically for attached sources)
	# Mandatory wins over any caller-supplied value for the same column: the
	# assignment overwrites any prior value in that slot.
	if (my $mf = $self->{_mandatory_filters}) {
		for my $pred (@{$mf}) {
			my ($col, $op, $val) = @{$pred}{qw(col op val)};
			my $db_idx = $self->{_col_db}{$col} // next;
			my $orig   = $self->{_col_unrename}[$db_idx]{$col} // $col;
			$per_db_query->[$db_idx]{$orig} = _mandatory_op_to_crit($op, $val);
		}
	}

	my @per_db_full;
	for my $i (0 .. $n - 1) {
		my $base = $self->{_filters}{$i} // {};
		$per_db_full[$i] = %{$base}
			? _merge_criteria($base, $per_db_query->[$i])
			: $per_db_query->[$i];
	}

	my @had_criteria;
	for my $i (1 .. $n - 1) {
		my $local_jc   = $self->{_join_map}{$i} // $join_col;
		my $has_filter = !!%{ $self->{_filters}{$i} // {} };
		# O(1) arithmetic: count total keys, subtract 1 when the join-col key
		# is present — same approach as _joined_query_array; avoids a full hash
		# copy just to delete one key and test emptiness.
		my $crit = $per_db_query->[$i];
		my $own  = (keys %{$crit}) - (exists $crit->{$local_jc} ? 1 : 0);
		$had_criteria[$i] = $has_filter || $own;
	}

	return ($per_db_query, \@per_db_full, \@had_criteria);
}

# _sqlite_where( $per_db_query, \@per_db_full, \@table_refs, \@is_attached )
#     -> ( $where_sql, \@bind_vals )
# Purpose: Build the WHERE clause and bind-value list from per-call criteria.
# Extracted from _sqlite_join for reuse by _sqlite_aggregate.
sub _sqlite_where :Protected {
	my ($self, $per_db_query, $per_db_full, $table_refs, $is_attached) = @_;
	my $join_col = $self->{_join_col};
	my $n        = scalar @{ $self->{_dbs} };

	my (@where_parts, @bind_vals);
	for my $i (0 .. $n - 1) {
		my $crit = $is_attached->[$i] ? $per_db_full->[$i] : $per_db_query->[$i];
		next unless %{$crit};
		my $tref       = $table_refs->[$i];
		my $local_jc_i = $i > 0 ? ($self->{_join_map}{$i} // $join_col) : undef;
		for my $col (sort keys %{$crit}) {
			next if defined $local_jc_i && $col eq $local_jc_i;
			my $val = $crit->{$col};
			if (ref($val) eq 'HASH') {
				for my $op (sort keys %{$val}) {
					if ($SAFE_LIST_OPS{$op}) {
						my $arr = $val->{$op};
						unless (ref($arr) eq 'ARRAY') {
							carp "Database::Join: operator '$op' requires an arrayref value; criterion skipped";
							next;
						}
						my @items = @{$arr};
						if (!@items) {
							push @where_parts, '1 = 0' if $op eq 'IN';
							next;
						}
						push @where_parts,
							$tref . '.' . _sql_quote_identifier($col)
							. " $op (" . join(', ', ('?') x scalar @items) . ')';
						push @bind_vals, @items;
						next;
					}
					if ($SAFE_NOARG_OPS{$op}) {
						push @where_parts,
							$tref . '.' . _sql_quote_identifier($col) . " $op";
						next;
					}
					unless ($SAFE_SQL_OPS{$op}) {
						carp "Database::Join: operator '$op' is not supported on the SQLite backend; criterion skipped (use the array backend or a supported operator)";
						next;
					}
					push @where_parts,
						$tref . '.' . _sql_quote_identifier($col) . " $op ?";
					push @bind_vals, $val->{$op};
				}
			} elsif (!defined $val) {
				push @where_parts,
					$tref . '.' . _sql_quote_identifier($col) . ' IS NULL';
			} else {
				push @where_parts,
					$tref . '.' . _sql_quote_identifier($col) . ' = ?';
				push @bind_vals, $val;
			}
		}
	}
	my $where_sql = @where_parts ? ' WHERE ' . join(' AND ', @where_parts) : '';
	return ($where_sql, \@bind_vals);
}

# _sqlite_join_clause( \@table_refs, \@had_criteria, $local_jc_0 ) -> $join_sql
# Purpose: Build the JOIN … ON … clause string.
# Extracted from _sqlite_join for reuse by _sqlite_aggregate.
sub _sqlite_join_clause :Protected {
	my ($self, $table_refs, $had_criteria, $local_jc_0) = @_;
	my $join_col  = $self->{_join_col};
	my $join_type = $self->{_join_type};
	my $n         = scalar @{ $self->{_dbs} };

	my $join_sql = '';
	for my $i (1 .. $n - 1) {
		my $local_jc = $self->{_join_map}{$i} // $join_col;
		my $join_kw  = ($had_criteria->[$i] || $join_type eq 'inner') ? 'JOIN'
		             : ($join_type eq 'outer')                        ? 'FULL OUTER JOIN'
		             :                                                   'LEFT JOIN';
		$join_sql .= " $join_kw $table_refs->[$i]"
		          . ' ON ' . $table_refs->[0] . '.' . _sql_quote_identifier($local_jc_0)
		          . ' = '  . $table_refs->[$i] . '.' . _sql_quote_identifier($local_jc);
	}
	return $join_sql;
}

# _validate_having( \%having, \%valid_keys )
# Purpose: Recursively validate a having hashref; croak on unknown keys or operators.
# Entry:   $having is the caller's having hashref; $valid_keys maps allowed keys to 1.
# Effects: Croaks on first violation; returns normally when the spec is clean.
sub _validate_having :Protected {
	my ($self, $having, $valid_keys) = @_;
	for my $key (keys %{$having}) {
		if ($key eq '-or' || $key eq '-and') {
			my $list = $having->{$key};
			croak $self->_err('error_aggregate_having_key', $key)
				unless ref($list) eq 'ARRAY';
			for my $sub (@{$list}) {
				$self->_validate_having($sub, $valid_keys);
			}
			next;
		}
		croak $self->_err('error_aggregate_having_key', $key)
			unless exists $valid_keys->{$key};
		my $val = $having->{$key};
		if (ref($val) eq 'HASH') {
			for my $op (keys %{$val}) {
				unless ($SAFE_SQL_OPS{$op} || $SAFE_LIST_OPS{$op} || $SAFE_NOARG_OPS{$op}) {
					croak $self->_err('error_aggregate_having_operator', $op, $key);
				}
			}
		}
	}
}

# _validate_aggregate_spec( \%params ) -> \%spec
# Purpose: Extract and validate aggregate-specific keys from %params, leaving
#          criteria keys in place for _partition_criteria to route.
# Entry:   $params is the raw caller hashref (mutated: aggregate keys deleted).
# Exit:    Returns a spec hashref:
#            by       => [ { name, owner, db_col }, ... ]
#            measures => [ { fn, col, as, owner, db_col, is_numeric }, ... ]
#            aliases  => { alias => 1, ... }
#            having   => \%having or undef
#            sort     => [ col, dir ] or undef
#            limit    => positive int or undef
#            offset   => non-neg int or undef
sub _validate_aggregate_spec :Protected {
	my ($self, $params) = @_;

	my $join_col = $self->{_join_col};
	my $n        = scalar @{ $self->{_dbs} };

	my $by_raw       = delete $params->{by};
	my $measures_raw = delete $params->{measures};
	my $having_raw   = delete $params->{having};
	my $sort_by_raw  = delete $params->{sort_by};
	my $limit_raw    = delete $params->{limit};
	my $offset_raw   = delete $params->{offset};

	my ($limit, $offset) = $self->_validate_pagination($limit_raw, $offset_raw);

	# by: default empty (grand total); must be arrayref of known, unambiguous columns.
	$by_raw = [] unless defined $by_raw;
	croak $self->_err('error_aggregate_by_invalid')
		unless ref($by_raw) eq 'ARRAY';

	my @by_names;
	for my $col (@{$by_raw}) {
		croak $self->_err('error_aggregate_by_invalid')
			unless defined $col && length $col;
		my $owner = $self->{_col_db}{$col};
		croak $self->_err('error_aggregate_col_unknown', $col)
			unless defined $owner;
		# Ambiguity: any DB other than the owner also has the raw column name
		# without renaming it via collision_prefix → last-wins applied silently.
		if ($col ne $join_col && index($col, '.') < 0) {
			for my $j (0 .. $n - 1) {
				next if $j == $owner;
				if ($self->{_db_cols}[$j]{$col}
						&& !exists $self->{_col_rename}[$j]{$col}) {
					croak $self->_err('error_col_conflict', $col);
				}
			}
		}
		my $db_col = $self->{_col_unrename}[$owner]{$col} // $col;
		push @by_names, { name => $col, owner => $owner, db_col => $db_col };
	}

	# measures: required non-empty arrayref of hashrefs.
	croak $self->_err('error_aggregate_measures_required')
		unless ref($measures_raw) eq 'ARRAY' && @{$measures_raw};

	my (@measures, %aliases, %by_name_set);
	$by_name_set{ $_->{name} } = 1 for @by_names;

	for my $m (@{$measures_raw}) {
		croak $self->_err('error_aggregate_measure_ref', ref($m) || 'SCALAR')
			unless ref($m) eq 'HASH';

		my $fn = lc($m->{fn} // '');
		croak $self->_err('error_aggregate_fn_unknown', $m->{fn} // '')
			unless $AGGREGATE_FNS{$fn};

		my $col = $m->{col};
		my ($m_owner, $m_db_col, $m_is_numeric);
		if (defined $col) {
			my $col_owner = $self->{_col_db}{$col};
			croak $self->_err('error_aggregate_col_unknown', $col)
				unless defined $col_owner;
			if ($col ne $join_col && index($col, '.') < 0) {
				for my $j (0 .. $n - 1) {
					next if $j == $col_owner;
					if ($self->{_db_cols}[$j]{$col}
							&& !exists $self->{_col_rename}[$j]{$col}) {
						croak $self->_err('error_col_conflict', $col);
					}
				}
			}
			$m_owner  = $col_owner;
			$m_db_col = $self->{_col_unrename}[$col_owner]{$col} // $col;
			my $schema = do { local $@; eval { $self->{_dbs}[$col_owner]->schema() } } // {};
			my $entry  = $schema->{$m_db_col};
			my $type   = uc(ref($entry) eq 'HASH' ? ($entry->{type} // '') : ($entry // ''));
			$m_is_numeric = ($type =~ /INT|REAL|FLOAT|DOUBLE|DECIMAL|NUMERIC/) ? 1 : 0;
		} else {
			croak $self->_err('error_aggregate_col_required', $fn)
				if $fn ne 'count';
		}

		my $as = $m->{as};
		croak $self->_err('error_aggregate_as_required')
			unless defined $as && length $as;
		croak $self->_err('error_aggregate_as_invalid', $as)
			unless $as =~ /^\w+\z/;
		croak $self->_err('error_aggregate_as_duplicate', $as)
			if exists $aliases{$as};
		croak $self->_err('error_aggregate_as_collision', $as)
			if exists $by_name_set{$as};

		$aliases{$as} = 1;
		push @measures, {
			fn         => $fn,
			col        => $col,
			as         => $as,
			owner      => $m_owner,
			db_col     => $m_db_col,
			is_numeric => $m_is_numeric,
		};
	}

	# having: validate keys and operators recursively.
	my %valid_having_keys = (%by_name_set, %aliases);
	if (defined $having_raw && %{$having_raw}) {
		$self->_validate_having($having_raw, \%valid_having_keys);
	}

	# sort_by: name must be a by-column or measure alias; direction ASC/DESC.
	my ($sort_col, $sort_dir) = (undef, 'ASC');
	if (defined $sort_by_raw) {
		my ($req_col, $req_dir);
		if (ref($sort_by_raw) eq 'ARRAY') {
			($req_col, $req_dir) = @{$sort_by_raw};
		} else {
			($req_col, $req_dir) = ($sort_by_raw, 'ASC');
		}
		$req_dir = uc($req_dir // 'ASC');
		unless ($req_dir eq 'ASC' || $req_dir eq 'DESC') {
			carp "Database::Join: sort_by direction '$req_dir' is not supported; using ASC";
			$req_dir = 'ASC';
		}
		if (exists $valid_having_keys{$req_col}) {
			($sort_col, $sort_dir) = ($req_col, $req_dir);
		} else {
			carp $self->_err('warn_aggregate_sort_key', $req_col);
		}
	}

	return {
		by       => \@by_names,
		measures => \@measures,
		aliases  => \%aliases,
		having   => $having_raw,
		sort     => defined($sort_col) ? [$sort_col, $sort_dir] : undef,
		limit    => $limit,
		offset   => $offset,
	};
}

# _normalise_aggregate( \@rows, \@measures )
# Purpose: Apply empty-set normalisation to fetched/folded group rows.
#   sum/count/count_distinct: NULL → 0
#   avg/min/max:              NULL stays undef
# Called on both SQLite and array paths so they cannot drift.
sub _normalise_aggregate :Protected {
	my ($self, $rows, $measures) = @_;
	for my $row (@{$rows}) {
		for my $m (@{$measures}) {
			my $fn = $m->{fn};
			next if defined $row->{ $m->{as} };
			if ($fn eq 'sum' || $fn eq 'count' || $fn eq 'count_distinct') {
				$row->{ $m->{as} } = 0;
			}
		}
	}
}

# _match_having_criterion( $value, $criterion, $key ) -> bool
# Purpose: Evaluate one leaf HAVING condition on the Perl array path.
#   Implements three-valued logic: a NULL (undef) lhs satisfies only IS NULL.
sub _match_having_criterion :Protected {
	my ($self, $value, $criterion, $key) = @_;

	# Empty-list short-circuits precede three-valued logic:
	#   NOT IN () → always true (vacuously nothing to exclude, including NULL).
	#   IN ()     → always false.
	if (ref($criterion) eq 'HASH') {
		if (exists $criterion->{'NOT IN'}
				&& ref($criterion->{'NOT IN'}) eq 'ARRAY'
				&& !@{ $criterion->{'NOT IN'} }) {
			return 1;
		}
		if (exists $criterion->{'IN'}
				&& ref($criterion->{'IN'}) eq 'ARRAY'
				&& !@{ $criterion->{'IN'} }) {
			return 0;
		}
	}

	if (!defined $value) {
		# NULL satisfies: (1) bare undef criterion (IS NULL shorthand), or (2) IS NULL.
		return 1 unless defined $criterion;
		return (ref($criterion) eq 'HASH' && exists $criterion->{'IS NULL'}) ? 1 : 0;
	}
	if (!defined $criterion) {
		# bare undef means IS NULL; value is defined → false
		return 0;
	}
	if (ref($criterion) eq 'HASH') {
		for my $op (keys %{$criterion}) {
			my $rhs = $criterion->{$op};
			if ($SAFE_NOARG_OPS{$op}) {
				return 0 if $op eq 'IS NULL';   # value is defined
				# IS NOT NULL → pass
			} elsif ($SAFE_LIST_OPS{$op}) {
				my @items = ref($rhs) eq 'ARRAY' ? @{$rhs} : ();
				if ($op eq 'IN') {
					return 0 unless grep { defined $_ && $_ eq $value } @items;
				} else {
					return 0 if grep { defined $_ && $_ eq $value } @items;
				}
			} elsif ($SAFE_SQL_OPS{$op}) {
				my $num = looks_like_number($value) && looks_like_number($rhs);
				my $ok;
				if    ($op eq '=')        { $ok = $num ? $value == $rhs : $value eq $rhs }
				elsif ($op eq '!=')       { $ok = $num ? $value != $rhs : $value ne $rhs }
				elsif ($op eq '>')        { $ok = $num ? $value > $rhs  : $value gt $rhs }
				elsif ($op eq '<')        { $ok = $num ? $value < $rhs  : $value lt $rhs }
				elsif ($op eq '>=')       { $ok = $num ? $value >= $rhs : $value ge $rhs }
				elsif ($op eq '<=')       { $ok = $num ? $value <= $rhs : $value le $rhs }
				elsif ($op eq 'LIKE') {
					my $pat = quotemeta($rhs);
					$pat =~ s/\\%/.*/g;
					$pat =~ s/\\_/./g;
					$ok = ($value =~ /\A$pat\z/i);
				} elsif ($op eq 'NOT LIKE') {
					my $pat = quotemeta($rhs);
					$pat =~ s/\\%/.*/g;
					$pat =~ s/\\_/./g;
					$ok = ($value !~ /\A$pat\z/i);
				} else {
					$ok = 0;
				}
				return 0 unless $ok;
			} else {
				croak $self->_err('error_aggregate_having_operator', $op, $key);
			}
		}
		return 1;
	}
	# Bare scalar: equality
	return looks_like_number($value) && looks_like_number($criterion)
		? ($value == $criterion ? 1 : 0)
		: ($value eq $criterion ? 1 : 0);
}

# _match_criteria( $row, \%criteria ) -> bool
# Purpose: Evaluate a HAVING criteria hashref against a folded group row.
# Supports -or / -and groupings recursively; delegates leaves to
# _match_having_criterion.  Used by the array path's aggregate() only.
sub _match_criteria :Protected {
	my ($self, $row, $criteria) = @_;
	for my $key (keys %{$criteria}) {
		if ($key eq '-or') {
			my $any = 0;
			for my $sub (@{ $criteria->{$key} }) {
				if ($self->_match_criteria($row, $sub)) { $any = 1; last }
			}
			return 0 unless $any;
		} elsif ($key eq '-and') {
			for my $sub (@{ $criteria->{$key} }) {
				return 0 unless $self->_match_criteria($row, $sub);
			}
		} else {
			my $val = exists $row->{$key} ? $row->{$key} : undef;
			return 0 unless $self->_match_having_criterion($val, $criteria->{$key}, $key);
		}
	}
	return 1;
}

# _fold_aggregate( \@merged_rows, \%spec ) -> \@groups
# Purpose: Group merged rows and compute aggregate measures in Perl.
# Used by the array backend path of aggregate().
sub _fold_aggregate :Protected {
	my ($self, $rows, $spec) = @_;
	my @by      = @{ $spec->{by} };
	my @measures = @{ $spec->{measures} };

	my (%groups, @order);

	my $new_group = sub {
		my ($row) = @_;
		my %g;
		for my $b (@by) {
			$g{ $b->{name} } = exists $row->{ $b->{name} }
				? $row->{ $b->{name} } : undef;
		}
		for my $m (@measures) {
			my ($fn, $as) = ($m->{fn}, $m->{as});
			if    ($fn eq 'sum')            { $g{"${as}__sum"} = 0; $g{"${as}__bad"} = 0; $g{"${as}__badval"} = undef }
			elsif ($fn eq 'avg')            { $g{"${as}__sum"} = 0; $g{"${as}__cnt"} = 0; $g{"${as}__bad"} = 0; $g{"${as}__badval"} = undef }
			elsif ($fn eq 'min' || $fn eq 'max') { $g{"${as}__val"} = undef }
			elsif ($fn eq 'count')          { $g{"${as}__cnt"} = 0 }
			elsif ($fn eq 'count_distinct') { $g{"${as}__seen"} = {} }
		}
		return \%g;
	};

	for my $row (@{$rows}) {
		my $key = join("\x00",
			map { defined $row->{ $_->{name} } ? $row->{ $_->{name} } : '' }
			@by);
		my $g = $groups{$key} //= do { push @order, $key; $new_group->($row) };

		for my $m (@measures) {
			my ($fn, $as, $col) = ($m->{fn}, $m->{as}, $m->{col});
			my $val = defined $col
				? (exists $row->{$col} ? $row->{$col} : undef)
				: undef;

			if ($fn eq 'sum') {
				if (defined $val && $val ne '' && looks_like_number($val)) {
					$g->{"${as}__sum"} += $val;
				} elsif (defined $val && $val ne '') {
					$g->{"${as}__bad"}++;
					$g->{"${as}__badval"} //= $val;
				}
			} elsif ($fn eq 'avg') {
				if (defined $val && $val ne '' && looks_like_number($val)) {
					$g->{"${as}__sum"} += $val;
					$g->{"${as}__cnt"}++;
				} elsif (defined $val && $val ne '') {
					$g->{"${as}__bad"}++;
					$g->{"${as}__badval"} //= $val;
				}
			} elsif ($fn eq 'min') {
				if (defined $val) {
					my $cur = $g->{"${as}__val"};
					if (!defined $cur) {
						$g->{"${as}__val"} = $val;
					} else {
						my $num = looks_like_number($cur) && looks_like_number($val);
						$g->{"${as}__val"} = $val if $num ? $val < $cur : $val lt $cur;
					}
				}
			} elsif ($fn eq 'max') {
				if (defined $val) {
					my $cur = $g->{"${as}__val"};
					if (!defined $cur) {
						$g->{"${as}__val"} = $val;
					} else {
						my $num = looks_like_number($cur) && looks_like_number($val);
						$g->{"${as}__val"} = $val if $num ? $val > $cur : $val gt $cur;
					}
				}
			} elsif ($fn eq 'count') {
				if (!defined $col) {
					$g->{"${as}__cnt"}++;
				} else {
					$g->{"${as}__cnt"}++ if defined $val;
				}
			} elsif ($fn eq 'count_distinct') {
				$g->{"${as}__seen"}{$val} = 1 if defined $val;
			}
		}
	}

	# Grand total with no rows and no by: synthesise one zeroed row.
	if (!@by && !@order) {
		push @order, '';
		$groups{''} = $new_group->({});
	}

	# Finalise accumulators into result rows.
	my (@result, %bad_warned);
	for my $key (@order) {
		my $g = $groups{$key};
		my %row;
		for my $b (@by)     { $row{ $b->{name} } = $g->{ $b->{name} } }
		for my $m (@measures) {
			my ($fn, $as, $col) = ($m->{fn}, $m->{as}, $m->{col} // '(row)');
			if ($fn eq 'sum') {
				if ($g->{"${as}__bad"} && !$bad_warned{$as}) {
					carp $self->_err('warn_aggregate_non_numeric',
						$col, $g->{"${as}__bad"}, $g->{"${as}__badval"});
					$bad_warned{$as} = 1;
				}
				$row{$as} = $g->{"${as}__sum"};
			} elsif ($fn eq 'avg') {
				if ($g->{"${as}__bad"} && !$bad_warned{$as}) {
					carp $self->_err('warn_aggregate_non_numeric',
						$col, $g->{"${as}__bad"}, $g->{"${as}__badval"});
					$bad_warned{$as} = 1;
				}
				$row{$as} = $g->{"${as}__cnt"}
					? $g->{"${as}__sum"} / $g->{"${as}__cnt"}
					: undef;
			} elsif ($fn eq 'min' || $fn eq 'max') {
				$row{$as} = $g->{"${as}__val"};
			} elsif ($fn eq 'count') {
				$row{$as} = $g->{"${as}__cnt"};
			} elsif ($fn eq 'count_distinct') {
				$row{$as} = scalar keys %{ $g->{"${as}__seen"} };
			}
		}
		push @result, \%row;
	}
	return \@result;
}

# _sort_and_page( \@rows, \%spec )
# Purpose: Sort and splice the array-path aggregate result in place.
# Order of operations: sort → offset → limit (matching GROUP BY semantics).
sub _sort_and_page :Protected {
	my ($self, $rows, $spec) = @_;
	my $sort   = $spec->{sort};
	my $limit  = $spec->{limit};
	my $offset = $spec->{offset};
	my @by     = @{ $spec->{by} };

	if (defined $sort) {
		my ($sc, $sd) = @{$sort};
		@{$rows} = sort {
			my ($va, $vb) = ($a->{$sc}, $b->{$sc});
			my $cmp;
			if    (!defined $va && !defined $vb) { $cmp = 0 }
			elsif (!defined $va)                 { $cmp = -1 }
			elsif (!defined $vb)                 { $cmp = 1 }
			else {
				$cmp = looks_like_number($va) && looks_like_number($vb)
					? $va <=> $vb : $va cmp $vb;
			}
			$sd eq 'DESC' ? -$cmp : $cmp;
		} @{$rows};
	} elsif (@by) {
		@{$rows} = sort {
			my $cmp = 0;
			for my $dim (@by) {
				my $k = $dim->{name};
				my ($va, $vb) = ($a->{$k}, $b->{$k});
				if    (!defined $va && !defined $vb) { $cmp = 0 }
				elsif (!defined $va)                 { $cmp = -1 }
				elsif (!defined $vb)                 { $cmp = 1 }
				else {
					$cmp = looks_like_number($va) && looks_like_number($vb)
						? $va <=> $vb : $va cmp $vb;
				}
				last if $cmp;
			}
			$cmp;
		} @{$rows};
	}

	splice(@{$rows}, 0, $offset) if defined $offset && $offset > 0;
	splice(@{$rows}, $limit)     if defined $limit  && $limit < scalar @{$rows};
}

# _having_to_sql( \%having, \%have_map ) -> ( $sql_fragment, \@binds )
# Purpose: Recursively convert a having hashref to a SQL fragment with bind values.
# $have_map maps every valid key to { expr => SQL_expr, is_agg => bool }.
#   is_agg => 1  means the expression is an aggregate function → CAST(? AS REAL)
#   is_agg => 0  means it is a group-by column expression → plain ?
# Supports -or / -and recursion; delegates leaves to the same three operator tables
# as _sqlite_where (_sqlite_join's WHERE builder), for vocabulary consistency.
sub _having_to_sql :Protected {
	my ($self, $having, $have_map) = @_;
	my (@parts, @binds);

	for my $key (sort keys %{$having}) {
		if ($key eq '-or') {
			my (@sp, @sb);
			for my $sub (@{ $having->{$key} }) {
				my ($s, $b) = $self->_having_to_sql($sub, $have_map);
				push @sp, $s if length $s;
				push @sb, @{$b};
			}
			if (@sp) {
				push @parts, '(' . join(' OR ', @sp) . ')';
				push @binds, @sb;
			}
			next;
		}
		if ($key eq '-and') {
			my (@sp, @sb);
			for my $sub (@{ $having->{$key} }) {
				my ($s, $b) = $self->_having_to_sql($sub, $have_map);
				push @sp, $s if length $s;
				push @sb, @{$b};
			}
			if (@sp) {
				push @parts, '(' . join(' AND ', @sp) . ')';
				push @binds, @sb;
			}
			next;
		}

		my $entry  = $have_map->{$key};
		my $expr   = $entry ? $entry->{expr}   : _sql_quote_identifier($key);
		my $is_agg = $entry ? $entry->{is_agg} : 0;
		my $val    = $having->{$key};

		if (!defined $val) {
			push @parts, "$expr IS NULL";
		} elsif (ref($val) eq 'HASH') {
			for my $op (sort keys %{$val}) {
				if ($SAFE_NOARG_OPS{$op}) {
					push @parts, "$expr $op";
				} elsif ($SAFE_LIST_OPS{$op}) {
					my $arr   = $val->{$op};
					my @items = ref($arr) eq 'ARRAY' ? @{$arr} : ();
					if (!@items) {
						push @parts, '1 = 0' if $op eq 'IN';
						next;
					}
					push @parts,
						"$expr $op (" . join(', ', ('?') x scalar @items) . ')';
					push @binds, @items;
				} elsif ($SAFE_SQL_OPS{$op}) {
					my $bind = $is_agg ? 'CAST(? AS REAL)' : '?';
					push @parts, "$expr $op $bind";
					push @binds, $val->{$op};
				} else {
					croak $self->_err('error_aggregate_having_operator', $op, $key);
				}
			}
		} else {
			push @parts, "$expr = ?";
			push @binds, $val;
		}
	}

	return (join(' AND ', @parts), \@binds);
}

# _sqlite_aggregate( \%params, \%spec ) -> \@group_rows
# Purpose: Execute an aggregate query against the SQLite spill cache.
# Builds SELECT … GROUP BY … HAVING … ORDER BY … SQL from the spec returned
# by _validate_aggregate_spec, reusing the three extracted _sqlite_* builders
# so criteria semantics stay identical to _sqlite_join.
sub _sqlite_aggregate :Protected {
	my ($self, $params, $spec) = @_;
	my $join_col  = $self->{_join_col};
	my $join_type = $self->{_join_type};
	my $n         = scalar @{ $self->{_dbs} };

	my ($per_db_query, $per_db_full, $had_criteria) = $self->_sqlite_criteria($params);

	$self->_build_sqlite_cache() unless $self->_cache_fresh();
	my $cache       = $self->{_sqlite_cache};
	my $tmpdbh      = $cache->{dbh};
	my @table_refs  = @{ $cache->{table_refs}  };
	my @is_attached = @{ $cache->{is_attached} };

	my $local_jc_0 = $self->{_join_map}{0} // $join_col;
	my $from        = $table_refs[0];

	my ($where_sql, $where_binds) = $self->_sqlite_where(
		$per_db_query, $per_db_full, \@table_refs, \@is_attached);
	my $join_sql = $self->_sqlite_join_clause(\@table_refs, $had_criteria, $local_jc_0);

	# Build by-column expressions (GROUP BY / SELECT / ORDER BY).
	my @by_exprs;
	my @by_select;
	my %have_map;   # key => { expr, is_agg } for _having_to_sql

	for my $b (@{ $spec->{by} }) {
		my ($bname, $owner, $db_col) = @{$b}{qw(name owner db_col)};
		my $expr;
		if ($bname eq $join_col) {
			if ($join_type eq 'outer' && $n > 1) {
				$expr = 'COALESCE('
				      . join(', ', map {
				            my $lc = $self->{_join_map}{$_} // $join_col;
				            $table_refs[$_] . '.' . _sql_quote_identifier($lc)
				        } 0 .. $n - 1)
				      . ')';
			} else {
				$expr = $table_refs[0] . '.' . _sql_quote_identifier($local_jc_0);
			}
		} else {
			$expr = $table_refs[$owner] . '.' . _sql_quote_identifier($db_col);
		}
		push @by_exprs, $expr;
		# Dotted names (collision_prefix) need an AS alias so fetchall_arrayref({})
		# returns the right key.
		push @by_select, ($bname =~ /\./)
			? "$expr AS " . _sql_quote_identifier($bname)
			: $expr;
		$have_map{$bname} = { expr => $expr, is_agg => 0 };
	}

	# Build measure expressions (SELECT list / HAVING substitution).
	my @measure_select;
	for my $m (@{ $spec->{measures} }) {
		my ($fn, $as, $owner, $db_col, $is_numeric) =
			@{$m}{qw(fn as owner db_col is_numeric)};
		$is_numeric //= 0;

		my $col_ref = defined $db_col
			? $table_refs[$owner] . '.' . _sql_quote_identifier($db_col)
			: undef;

		my $sql_expr;
		if    ($fn eq 'sum')            { $sql_expr = "SUM(CAST($col_ref AS REAL))" }
		elsif ($fn eq 'avg')            { $sql_expr = "AVG(CAST($col_ref AS REAL))" }
		elsif ($fn eq 'min')            {
			$sql_expr = $is_numeric ? "MIN(CAST($col_ref AS REAL))" : "MIN($col_ref)" }
		elsif ($fn eq 'max')            {
			$sql_expr = $is_numeric ? "MAX(CAST($col_ref AS REAL))" : "MAX($col_ref)" }
		elsif ($fn eq 'count')          {
			$sql_expr = defined $col_ref ? "COUNT($col_ref)" : 'COUNT(*)' }
		elsif ($fn eq 'count_distinct') { $sql_expr = "COUNT(DISTINCT $col_ref)" }

		push @measure_select, "$sql_expr AS " . _sql_quote_identifier($as);
		$have_map{$as} = { expr => $sql_expr, is_agg => 1 };
	}

	my $groupby_sql = @by_exprs
		? ' GROUP BY ' . join(', ', @by_exprs)
		: '';

	# HAVING clause.
	my ($having_sql, $having_binds) = ('', []);
	if (defined $spec->{having} && %{ $spec->{having} }) {
		my ($h_sql, $h_binds) = $self->_having_to_sql($spec->{having}, \%have_map);
		if (length $h_sql) {
			$having_sql   = ' HAVING ' . $h_sql;
			$having_binds = $h_binds;
		}
	}

	# ORDER BY: default = by expressions ascending; override via spec->{sort}.
	my $order_sql;
	if (defined $spec->{sort}) {
		my ($sc, $sd) = @{ $spec->{sort} };
		my $sort_expr = $have_map{$sc} ? $have_map{$sc}{expr}
		                               : _sql_quote_identifier($sc);
		$order_sql = ' ORDER BY ' . $sort_expr . ($sd eq 'DESC' ? ' DESC' : '');
	} elsif (@by_exprs) {
		$order_sql = ' ORDER BY ' . join(', ', @by_exprs);
	} else {
		$order_sql = '';
	}

	my $sql = 'SELECT '
	        . join(', ', @by_select, @measure_select)
	        . ' FROM ' . $from . $join_sql
	        . $where_sql
	        . $groupby_sql
	        . $having_sql
	        . $order_sql;

	my @page_bind;
	my ($limit, $offset) = ($spec->{limit}, $spec->{offset});
	if (defined $limit) {
		$sql .= ' LIMIT ?';
		push @page_bind, $limit;
		if (defined $offset) { $sql .= ' OFFSET ?'; push @page_bind, $offset }
	} elsif (defined $offset) {
		$sql .= ' LIMIT -1 OFFSET ?';
		push @page_bind, $offset;
	}

	my $sth = $tmpdbh->prepare_cached($sql);
	$sth->execute(@{$where_binds}, @{$having_binds}, @page_bind);
	my $rows = $sth->fetchall_arrayref({}) // [];

	$self->_normalise_aggregate($rows, $spec->{measures});

	# Grand total with no by and no matching rows: synthesise one normalised row.
	if (!@{ $spec->{by} } && !@{$rows}) {
		my %row = map { $_->{as} => undef } @{ $spec->{measures} };
		$self->_normalise_aggregate([\%row], $spec->{measures});
		return [\%row];
	}

	return $rows;
}

# _mandatory_op_to_crit( $op, $val ) -> $criterion_value
# Purpose: Convert a mandatory_filter {col, op, val} operator name to the
#          internal criteria format used by _sqlite_where.
# Entry:   $op is one of: eq ne lt lte gt gte like contains.
#          $val is the comparison value.
# Exit:    Returns a plain scalar (for eq) or an operator hashref.
sub _mandatory_op_to_crit {
	my ($op, $val) = @_;
	return $val                  if $op eq 'eq';
	return { '!='  => $val }     if $op eq 'ne';
	return { '<'   => $val }     if $op eq 'lt';
	return { '<='  => $val }     if $op eq 'lte';
	return { '>'   => $val }     if $op eq 'gt';
	return { '>='  => $val }     if $op eq 'gte';
	return { LIKE  => $val }     if $op eq 'like';
	return { LIKE  => "%$val%" } if $op eq 'contains';
	return $val;  # unreachable: validated at construction
}

# _pass_mandatory_filters( \%row, \@filters ) -> bool
# Purpose: Test a single merged row against all mandatory_filter predicates.
# Entry:   $row is a merged row hashref; $filters is the _mandatory_filters arrayref.
# Exit:    Returns 1 if ALL predicates pass, 0 if any fails.
# Perl-side evaluation mirrors the SQL semantics produced by _mandatory_op_to_crit.
sub _pass_mandatory_filters {
	my ($row, $filters) = @_;
	for my $pred (@{$filters}) {
		my ($col, $op, $val) = @{$pred}{qw(col op val)};
		my $rv = $row->{$col};
		return 0 unless defined $rv;
		if    ($op eq 'eq')       { return 0 unless $rv eq $val }
		elsif ($op eq 'ne')       { return 0 unless $rv ne $val }
		elsif ($op eq 'lt')       { return 0 unless $rv lt $val }
		elsif ($op eq 'lte')      { return 0 unless $rv le $val }
		elsif ($op eq 'gt')       { return 0 unless $rv gt $val }
		elsif ($op eq 'gte')      { return 0 unless $rv ge $val }
		elsif ($op eq 'contains') { return 0 unless index($rv, $val) >= 0 }
		elsif ($op eq 'like') {
			# _re was pre-compiled at construction time; no per-row regex build.
			return 0 unless $rv =~ $pred->{_re};
		}
	}
	return 1;
}

# _apply_distinct_array( \@rows, \@columns ) -> \@deduped_rows
# Purpose: Deduplicate an array of merged row hashrefs.
# Entry:   $rows is the full merged result arrayref (already sorted when called
#          from _joined_query_array — distinct is applied before sort, but
#          that is fine since dedup preserves relative order).
#          $columns: when provided, project each row to only those columns and
#          deduplicate on their combined value; when absent, deduplicate on all
#          columns (full-row equality).
# Exit:    Returns a new arrayref; first occurrence of each distinct key wins.
sub _apply_distinct_array {
	my ($rows, $columns) = @_;
	my %seen;
	my @result;
	if ($columns && @{$columns}) {
		my @cols = @{$columns};
		for my $row (@{$rows}) {
			my $key = join("\0", map { $row->{$_} // '' } @cols);
			next if $seen{$key}++;
			push @result, { map { $_ => $row->{$_} } @cols };
		}
	} else {
		# Column order is constant across all rows in a merged result.
		# Hoist the sort outside the loop: O(C log C) once instead of per-row.
		my @col_order = @{$rows} ? sort keys %{ $rows->[0] } : ();
		for my $row (@{$rows}) {
			my $key = join("\0", map { ($row->{$_} // '') } @col_order);
			next if $seen{$key}++;
			push @result, $row;
		}
	}
	return \@result;
}

# _merge_criteria( \%base, \%extra ) -> \%merged
# Purpose: Merge two criteria hashrefs for the same database column set.
# Entry:   %base is the permanent filter; %extra is the query-time criteria.
# Exit:    Returns a new hashref with both applied.
# Merging rule: when both values for the same column are operator hashrefs
#   (e.g. { '>' => 60 } and { '<' => 365 }), the operators are combined
#   so both constraints apply simultaneously (AND semantics).
#   Otherwise the extra (query-time) value overwrites the base value.
sub _merge_criteria :Protected {
	my ($base, $extra) = @_;
	my %merged = %{$base};
	for my $col (keys %{$extra}) {
		if (exists $merged{$col}
		        && ref($merged{$col}) eq 'HASH'
		        && ref($extra->{$col}) eq 'HASH') {
			$merged{$col} = { %{ $merged{$col} }, %{ $extra->{$col} } };
		} else {
			$merged{$col} = $extra->{$col};
		}
	}
	return \%merged;
}

# _copy_criteria( \%criteria ) -> \%copy
# Purpose: Return a two-level deep copy of a single criteria hashref so that
#          post-construction mutation of the caller's hash cannot change the
#          stored filter.  Operator sub-hashrefs (e.g. { '>' => 80 }) are
#          shallow-copied one additional level, matching the broadcast-copy
#          idiom used in _partition_criteria for join-column criteria.
# Entry:   $criteria is a hashref (may be undef).
# Exit:    Returns a new hashref; never returns the input reference itself.
sub _copy_criteria {
	my ($criteria) = @_;
	return {} unless $criteria && %{$criteria};
	return {
		map {
			$_ => ref($criteria->{$_}) eq 'HASH'
				? { %{ $criteria->{$_} } }  # shallow-copy operator sub-hashref
				: $criteria->{$_}
		} keys %{$criteria}
	};
}

# _copy_filters( \%filters ) -> \%copy
# Purpose: Deep-copy the filters hashref (db_index => criteria_hashref) so
#          that post-construction mutation of the caller's hash cannot silently
#          bypass the inner-join row-security guarantee.
# Entry:   $filters may be undef.
# Exit:    Returns a new hashref; never returns the input reference itself.
sub _copy_filters {
	my ($filters) = @_;
	return {} unless $filters && %{$filters};
	return { map { $_ => _copy_criteria($filters->{$_}) } keys %{$filters} };
}

# _msg( $i18n, $key, @sprintf_args ) -> $string
# Purpose: Format a user-facing message, routing through the i18n object when
#          one is provided.  Falls back to the built-in %MESSAGES dictionary.
# Entry:   $i18n may be undef.  $key must be a key in %MESSAGES.
# Exit:    Returns the formatted string.
sub _msg :Protected {
	my ($i18n, $key, @args) = @_;

	if ($i18n && $i18n->can('translate')) {
		return $i18n->translate($key, @args);
	}

	my $fmt = $MESSAGES{$key}
		# TODO: Needs a test to find out whether error_unknown_message can ever
		# be reached.  Every caller passes a literal key that exists in
		# %MESSAGES, so this fallback may be dead code, in which case it should
		# be removed with its POD entry.  No way to reach it is known: a custom
		# i18n translate() returns before this line, whatever it gives back.
		// sprintf($MESSAGES{error_unknown_message}, $key);

	return @args ? sprintf($fmt, @args) : $fmt;
}

1;

__END__

=head1 ENCODING

C<Database::Join> is a routing and merge layer written in pure Perl.  It never
inspects, re-encodes, or transforms the I<content> of strings -- only their
identity (via C<eq> / hash-key equality) and, on the array backend, their
numeric interpretation (via C<looks_like_number>).

=over 4

=item Column names

Column names are exactly what each component C<Database::Abstraction> object
returns from its own C<columns()> method.  C<Database::Join> compares them with
C<eq> (byte-level equality) and builds its internal routing index from them.
ASCII column names (letters, digits, underscore) are safe everywhere.
Non-ASCII column names work as long as every component database returns them
in the same byte encoding and your Perl source file is loaded in the same
encoding.  Mixed encodings between component databases are not supported.

=item Join-key values (the join_column)

The join-column value is used as a hash key internally (C<$hash{$key}>).
Perl uses byte-level equality for hash keys, so any value that round-trips
correctly through your component databases works as a join key, including
non-ASCII strings, emoji, and other Unicode text, as long as all component
databases return the same bytes for the same conceptual key.

    # A Japanese city name as a join key works fine
    my $rows = $join->selectall_arrayref(entry => "\x{6771}\x{4EAC}");

=item Criteria values and row data

Criterion values and merged row values are passed verbatim between the caller
and the component databases.  C<Database::Join> does not examine them.  Full
UTF-8 text (including multi-byte characters, accented letters, CJK ideographs,
and emoji) round-trips safely provided the underlying component databases handle
UTF-8 correctly.

    # Emoji in a criterion value -- works if the DA supports it
    my $rows = $join->selectall_arrayref(mood => "\x{1F600}");

=item SQLite backend: UTF-8 round-trip guarantee

When the SQLite path is active (C<backend =E<gt> 'sqlite'> or C<'auto'>),
values are inserted into the temporary C<DBD::SQLite> database exclusively
through DBI prepared-statement placeholders -- never by string interpolation.
C<DBD::SQLite> operates in UTF-8 mode by default (C<sqlite_unicode =E<gt> 1>
in newer releases), so multi-byte UTF-8 text round-trips without corruption.
Binary blobs containing null bytes may not round-trip correctly; use the array
backend if you need binary-safe joins.

=item Sorting on the array backend uses Perl string comparison

The array backend sorts with Perl's C<cmp> (byte-level lexicographic order).
This is correct for pure-ASCII data and for consistently-encoded UTF-8 data
where byte order matches Unicode code-point order (e.g. sorting within a
single script).  For locale-aware sorting (e.g. sorting German umlauts in
German alphabetical order) switch to the SQLite backend, which delegates to
SQLite's C<ORDER BY> (locale support depends on how SQLite was compiled).

=item Measure aliases in aggregate()

The C<as> alias for each measure must match C</^\w+\z/a> -- ASCII word
characters only (letters, digits, underscore).  Full Unicode identifiers
are not supported as aliases.

=item AmberDB and host:path tables

An AmberDB table stores plain values and gives the fields no names, so name
them with the C<column_names> argument of C<Database::Abstraction>.  How
non-ASCII text is stored and returned is decided by AmberDB, not by this
module; it is passed through unchanged.  The same applies to a table fetched
with C<hostname:path>: the bytes are those of the remote file.

=item i18n messages

All internal error and warning messages route through the optional C<i18n>
object via a C<translate($key, @args)> call.  The translation dictionary
controls the final encoding and character set of those user-visible strings.

=back

=head1 MESSAGES

The following messages can be produced by C<Database::Join>.  All messages
can be localised by supplying an C<i18n> object to C<new>.

=over 4

=item C<error_no_databases>

B<When:> The C<databases> arrayref passed to C<new> is empty.

B<Fix:> Pass at least one C<Database::Abstraction> subclass object.

=item C<error_invalid_db>

B<When:> An element of the C<databases> array (or the argument to
C<add_database>) is not an object, or is not a C<Database::Abstraction>
subclass.

B<Fix:> Instantiate the component database with its own C<new> method before
passing it to C<Database::Join>.

=item C<error_join_col_missing>

B<When:> The join key column (or its C<join_map> alias) does not exist in one
of the component databases.

B<Fix:> Either add the column to the database, change C<join_column> to a
column that is present everywhere, or use C<join_map> to declare the local
alias for databases that call it something different.

=item C<error_remove_join_col>

B<When:> C<remove_column> is called with the name of the join key column.

B<Fix:> The join key is required for the merge to work and cannot be hidden.
Remove a different column.

=item C<error_invalid_prefix>

B<When:> A value in the C<collision_prefix> hashref is a reference (e.g. a
hashref or arrayref) rather than a plain string.

B<Fix:> All C<collision_prefix> values must be plain strings.  A reference
would be stringified to C<HASH(0x...)> or C<ARRAY(0x...)>, leaking a heap
address into every column name returned by C<columns()>, C<schema()>, and all
query results.  Pass a plain string such as C<'db2'> or C<'secondary'>.

=item C<warn_unknown_column> (carp)

B<When:> A criterion is passed for a column that does not exist in any
component database (or has been removed with C<remove_column>).

B<Fix:> Check the column name spelling.  The criterion is ignored.

=item C<error_join_criterion>

B<When:> A criterion hashref contains a C<join =E<gt>> key (the
C<Database::Abstraction> SQL-JOIN syntax).

B<Fix:> C<join =E<gt>> targets a single table inside one DA; it cannot be
routed through a merged view.  Express multi-table relationships by adding
the joined table as a separate C<Database::Abstraction> object in the
C<databases =E<gt> []> constructor list instead.

=item C<error_query_unsupported>

B<When:> C<query()> is called on a C<Database::Join> object.

B<Fix:> Use C<selectall_arrayref>, C<selectall_array>, C<fetchrow_hashref>,
or C<count> instead.

=item C<error_col_conflict>

B<When:> C<aggregate()> is given a column (in C<measures> or C<by>)
that exists in more than one component database and has not been given a
C<collision_prefix>.  The merged view can hold only one value for that name, so
the answer would depend on which database happened to win.

B<Fix:> Give the later database a C<collision_prefix> and ask for the prefixed
name (for example C<'db2.score'>), or remove the column from one database with
C<remove_columns>.

=item C<error_invalid_callback>

B<When:> The first argument to C<each_row> is not a code reference.

B<Fix:> Pass a subroutine reference, for example C<< sub { my ($row) = @_; ... } >>.

=item C<error_mandatory_filter_ref>

B<When:> An element of the C<mandatory_filters> array passed to C<new> is not a
hashref with C<col>, C<op> and C<val> keys.  The message gives the position of
the bad element, counting from zero.

B<Fix:> Write each predicate as C<< { col => 'status', op => 'eq', val => 'active' } >>.

=item C<error_mandatory_filter_col>

B<When:> The C<col> of a C<mandatory_filters> predicate is not a column of the
merged view (it may be misspelled, or hidden with C<remove_columns>).

B<Fix:> Use a name from C<< $join->columns() >>.  A predicate on an unknown
column is refused rather than ignored, because ignoring it would remove the
restriction.

=item C<error_mandatory_filter_op>

B<When:> The C<op> of a C<mandatory_filters> predicate is not one of C<eq>,
C<ne>, C<lt>, C<lte>, C<gt>, C<gte>, C<like> or C<contains>.

B<Fix:> Use one of the listed operators.

=item C<warn_schema_type_mismatch> (carp)

B<When:> C<new> or C<add_database> finds a column that two or more databases
share, without a C<collision_prefix>, and their C<schema()> types differ (for
example C<INTEGER> in one and C<TEXT> in another).  The join column and
prefixed columns are not checked.

B<Fix:> Give the later database a C<collision_prefix> so both values are kept,
or make the types agree.  The warning is only advice; the join still works, but
the later database's value silently replaces the earlier one.

=item C<error_unknown_message>

B<When:> The module asked for a message key that does not exist in its own
list, so it could not build the text of an error.  Every message the module
raises uses a key that does exist, and no way to cause this is known, so you
should never see it.  An C<i18n> object is asked before this list is, so
its own gaps never cause it.

B<Fix:> If you ever see this message, it is a bug in C<Database::Join>; please
report it, together with the key it names.

=item C<error_group_by_unsupported>

B<When:> C<group_by()> is called on a C<Database::Join> object.

B<Fix:> Use C<aggregate()> instead.  The fluent C<Database::Abstraction::Query>
chain targets a single component DA, not the merged view.

=item C<error_execute_unsupported>

B<When:> C<execute()> is called on a C<Database::Join> object.

B<Fix:> Use the Perl-level query methods instead.  Raw SQL cannot span
heterogeneous database backends.

=item C<error_invalid_backend>

B<When:> The C<backend> parameter passed to C<new> is not one of C<'array'>,
C<'sqlite'>, or C<'auto'>.

B<Fix:> Use exactly one of those three strings.  The check is case-sensitive;
C<'SQLite'> or C<'Auto'> will not be accepted.

=item C<error_sqlite_connect>

B<When:> The SQLite join backend fails to open the temporary SQLite database
file.  Common causes: the C<tmpdir> directory is not writable, the filesystem
has no free space, or C<DBD::SQLite> is not installed.

B<Fix:> Check that the directory given by C<tmpdir> (or the system temp
directory if C<tmpdir> was not set) is writable and has sufficient free space.
Verify that C<DBD::SQLite> 1.70 or later is installed.

=item C<error_aggregate_measures_required>

B<When:> C<aggregate()> is called without a C<measures> key, or with
C<measures => []>.

B<Fix:> Pass a non-empty arrayref: C<< measures => [{ fn => 'count', as => 'n' }] >>.

=item C<error_aggregate_measure_ref>

B<When:> One of the elements in the C<measures> arrayref is not a hashref (it
is a scalar, arrayref, or other non-hash reference).

B<Fix:> Every element of C<measures> must be a plain hashref with at least
C<fn> and C<as> keys.

=item C<error_aggregate_fn_unknown>

B<When:> The C<fn> value in a measure hashref is not one of: C<sum>, C<avg>,
C<min>, C<max>, C<count>, C<count_distinct> (case-insensitive).

B<Fix:> Use a supported function name.  C<median>, C<stddev> and window
functions are not implemented.

=item C<error_aggregate_col_required>

B<When:> The C<col> field is missing from a measure whose C<fn> requires a
column (any function except plain C<count>).

B<Fix:> Add C<< col => 'column_name' >> to the measure hashref.  C<count>
without C<col> emits C<COUNT(*)>; all other functions require a column.

=item C<error_aggregate_col_unknown>

B<When:> The C<col> in a measure, or a name in C<by>, refers to a column that
is not in the merged view (either never existed or was hidden with
C<remove_column>).

B<Fix:> Check C<< $join->columns() >> for the correct published name.
C<collision_prefix>-renamed columns are accessed as C<"prefix.col">.

=item C<error_aggregate_as_required>

B<When:> A measure hashref has no C<as> key, or its value is C<undef> or the
empty string.

B<Fix:> Every measure must have a non-empty C<as> alias: C<< as => 'total' >>.

=item C<error_aggregate_as_invalid>

B<When:> A measure alias (C<as>) contains characters other than word
characters (C<\w>: letters, digits, underscore).

B<Fix:> Use a plain word for the alias: C<< as => 'total' >>, not
C<< as => 'total score' >> or C<< as => 'total-score' >>.

=item C<error_aggregate_as_duplicate>

B<When:> Two or more measures share the same C<as> alias.

B<Fix:> Choose a unique alias for each measure.

=item C<error_aggregate_as_collision>

B<When:> A measure's C<as> alias is the same as one of the C<by> column names.

B<Fix:> Choose an alias that does not match any grouping dimension.

=item C<error_aggregate_by_invalid>

B<When:> The C<by> parameter is present but is not an arrayref.

B<Fix:> Pass an arrayref (possibly empty for a grand total):
C<< by => ['region'] >> or C<< by => [] >>.

=item C<error_aggregate_having_key>

B<When:> A key in the C<having> hashref is not one of the C<by> column names,
a measure alias, C<-or>, or C<-and>.

B<Fix:> Only filter on names that appear in the aggregate output.

=item C<error_aggregate_having_operator>

B<When:> An operator hashref inside C<having> uses an operator that is not in
C<%SAFE_SQL_OPS>, C<%SAFE_LIST_OPS>, or C<%SAFE_NOARG_OPS>.

B<Fix:> Use a supported operator.  C<BETWEEN> is not supported; write it as
two constraints: C<< { '>=' => $lo, '<=' => $hi } >>.

=item C<warn_aggregate_sort_key> (carp)

B<When:> The column or alias named by C<sort_by> in C<aggregate()> is not one
of the C<by> columns or measure aliases.

B<Fix:> Use a column name from C<by> or a measure alias from C<measures>.
The sort falls back to the default group ordering (C<by> columns ascending).

=item C<warn_aggregate_non_numeric> (carp)

B<When:> The array backend encounters one or more non-numeric values in a
column that is the target of a C<sum> or C<avg> measure.  The SQLite backend
coerces non-numeric values to C<0.0> via C<CAST> and emits no warning.

B<Fix:> Clean the data before joining, or switch to the SQLite backend if
coercion to zero is acceptable.

    # Example: the warning names the column, the count, and the first bad value
    # "aggregate: column "score" has 2 non-numeric value(s), skipped, e.g. "n/a""

=back

=head1 REPOSITORY

L<https://github.com/nigelhorne/Database-Join>

=head1 SUPPORT

This module is provided as-is without any warranty.

=head1 SEE ALSO

=over 4

=item * L<Configure an Object at Runtime|Object::Configure>

=item * L<Test Dashboard|https://nigelhorne.github.io/Database-Join/coverage/>

=item * L<Database::Abstraction>

=back

=head1 SECURITY CONSIDERATIONS

C<Database::Join> is a pure in-memory routing and merge layer.  It never
generates SQL strings, never opens files, and never calls C<system()>,
C<exec()>, or C<eval()>.  The security properties described below are
architectural guarantees, not run-time checks.

=head2 What Database::Join guarantees

=over 4

=item Criteria partition isolation

Every criterion you pass to a query method is routed to I<exactly one>
component database (the one that owns that column), or to I<all> databases
when the criterion is on the join key column.  A hostile value in a criterion
for column C<name> (owned by database A) will never reach database B.

=item Unknown columns are rejected before reaching any database

If a criterion column name is not present in any component database (or has
been hidden with C<remove_column>), C<Database::Join> logs a C<carp> warning
and silently drops the criterion.  No database receives the hostile key.

=item AUTOLOAD only accepts word-character column names

Perl's method dispatch extracts the column name via C<\w+>, which matches only
C<[A-Za-z0-9_]>.  Hostile method names with shell metacharacters, quotes, or
spaces cannot reach the AUTOLOAD dispatch path.  Private names (starting with
C<_>) are additionally blocked with an explicit C<croak>.

=item No value sanitisation (by design)

C<Database::Join> does I<not> sanitise, HTML-encode, or validate the
I<values> in criteria hashrefs.  Preventing SQL injection is the
responsibility of the underlying C<Database::Abstraction> objects (which use
parameterised queries).  Preventing XSS or header injection is the
responsibility of the CGI or web layer that renders the output.

=item Taint-mode compatible (array path)

The array merge path contains no C<system()>, C<exec()>, backtick,
C<open(PIPE)>, or C<eval STRING> calls.  It neither opens files nor constructs
shell commands.  The AUTOLOAD regex C</ :: (\w++) \z /x> uses a possessive
quantifier (C<\w++>) and a strict end-of-string anchor (C<\z>) and produces
an I<untainted> capture, so the column name used for dispatch is clean under
C<-T>.  Criteria values are passed verbatim to component C<Database::Abstraction>
objects; those objects are responsible for handling tainted values at the SQL
parameterisation layer.

=item SQLite backend: column names are quoted, values are parametrised

When the SQLite path is active, C<Database::Join> generates SQL internally.
All column and table names are double-quoted (SQL identifier quoting) before
being embedded in statement strings.  All row values are passed to SQLite
exclusively through DBI prepared statement placeholders -- never by string
interpolation.  A hostile value in a source row therefore cannot inject SQL
into the temporary database.

The temporary SQLite file is created by C<File::Temp> using a securely random,
unpredictable filename.  No C<system()> or shell command is used to create or
remove it.  The connection is made with C<DBI-E<gt>connect(..., { RaiseError =E<gt> 1,
PrintError =E<gt> 0 })> and is closed before the method returns.  Column names
in the generated SQL come from C<columns()>, which is produced by
C<Database::Abstraction> at construction time -- they are not derived from
caller-supplied criteria values.

=item Operator hashref broadcast copy

When the same join-key criterion (an operator hashref such as
C<< { '>' => 'A' } >>) is broadcast to multiple component databases, each
database receives its own I<shallow copy> of the hashref.  A component database
that mutates the hashref's contents at the top level cannot affect what
subsequent databases receive.

=item collision_prefix value type guard

C<_build_col_index> rejects any C<collision_prefix> value that is a reference
(hashref, arrayref, coderef, etc.) with an immediate C<croak>.  A reference
value would stringify to C<"HASH(0x...)">, leaking a heap address into every
column name, C<columns()> listing, and merged row returned to the caller.  The
guard fires before any column name is constructed.

=item Filter deep-copy isolation

The C<filters> constructor parameter and the C<filter> option of
C<add_database()> are I<deep-copied> at the point of use.  The caller's
original hashrefs are never stored; post-construction mutation of those
hashrefs cannot widen or bypass the configured row-security constraints.

=item mandatory_filters cannot be overridden or bypassed at query time

Predicates stored in C<_mandatory_filters> are applied unconditionally to every
query result, after the in-memory merge (array path) or as parameterised SQL
C<WHERE> clauses (SQLite path).  There is no query-time parameter that suppresses
or modifies them.  Caller-supplied criteria are ANDed with the mandatory
predicates -- they can only further restrict the result set, never widen it.

Each predicate is a shallow copy of the caller-supplied hashref; post-construction
mutation of the original C<mandatory_filters> arrayref or its elements has no
effect on the stored predicates.

Values are always passed to the SQLite engine via DBI bind parameters, never by
string interpolation.  A hostile C<val> in a predicate cannot inject SQL.

=back

=head2 What the caller is responsible for

=over 4

=item Sanitise values before building criteria

DJ passes criterion values verbatim to component databases.  If your
application accepts user-supplied filter values (e.g. from a CGI query
string), those values I<must> be validated or sanitised by your application
before being passed to DJ.

=item Restrict which columns the caller can filter on

Any column in C<columns()> can be used as a filter criterion.  If a column
should not be filterable by end users (e.g. an internal status flag), hide it
with C<remove_column> so that queries on it are silently dropped.

=item Do not expose the joined view directly to user-supplied criteria

DJ is not a firewall.  It faithfully routes user input to component databases.
Wrap DJ calls in a thin service layer that whitelists the permitted criterion
columns and validates their values.

=back

=head3 API SPECIFICATION (security surface)

    Input accepted by all query methods and passed through DJ to component databases:

    Criterion values:
        type: scalar string | operator hashref { OP => scalar }
        validation: NONE (DJ trusts the caller; component DA is responsible)
        max size: unconstrained (OOM risk on very large values)

    Column name keys in criteria:
        type: string
        validation: must be present in _col_db (else carp + drop)
        character set: any Perl string (including control chars); DJ does
                       not impose a character-set restriction on criteria KEYS

    AUTOLOAD method-name-as-column:
        type: \w+ (enforced by Perl regex /::(\w+)$/)
        validation: must not start with '_'; must be in _col_db

=encoding UTF-8

=head1 FORMAL SPECIFICATION

Z calculus schemas for the key invariants and operations.
Unicode is used throughout this section as required by Z notation.

    ─── Database_Join ─────────────────────────────────────────────────
    dbs            : seq DATABASE_ABSTRACTION
    join_col       : NAME
    join_type      : {left, inner, outer}
    join_map       : ℕ ⇸ NAME
    filters        : ℕ ⇸ CRITERIA
    col_db         : NAME ⇸ ℕ
    removed        : ℙ NAME
    backend        : {array, sqlite, auto}
    max_array_rows : ℕ
    tmpdir         : PATH
    ───────────────────────────────────────────────────────────────────
    #dbs ≥ 1
    dom join_map ⊆ 0 ‥ (#dbs - 1)
    dom filters  ⊆ 0 ‥ (#dbs - 1)
    dom col_db   = (⋃ { i : 0 ‥ #dbs-1 • ran((dbs i).columns) }) \ removed
    join_col ∉ removed
    ∀ i : 0 ‥ #dbs-1 •
        local_jc(i) = if i ∈ dom join_map then join_map(i) else join_col
    ∀ i : 0 ‥ #dbs-1 •
        local_jc(i) ∈ ran((dbs i).columns)

    ─── Init ──────────────────────────────────────────────────────────
    ΔDatabase_Join
    dbs?            : seq DATABASE_ABSTRACTION
    join_col?       : NAME
    join_type?      : {left, inner, outer}
    join_map?       : ℕ ⇸ NAME
    filters?        : ℕ ⇸ CRITERIA
    base_criteria?  : CRITERIA              -- optional; column-name keyed
    removed?        : ℙ NAME
    backend?        : {array, sqlite, auto}   -- default auto
    max_array_rows? : ℕ                      -- default 10000
    tmpdir?         : PATH                    -- default File::Spec->tmpdir
    ───────────────────────────────────────────────────────────────────
    #dbs? ≥ 1
    dbs'            = dbs?
    join_col'       = join_col?
    join_type'      = join_type?
    join_map'       = join_map?
    -- base_criteria is partitioned by column ownership and merged into filters:
    -- bc_slice(i) = partition(base_criteria?, i)
    -- filters'(i) = merge_criteria(bc_slice(i), filters?(i))
    --             when bc_slice(i) ≠ ∅; otherwise filters?(i)
    -- (filters? wins on plain-scalar conflicts; operator hashrefs are ANDed)
    filters'        = ∀ i : 0 ‥ #dbs?-1 •
                          merge_criteria(partition(base_criteria?, i), filters?(i) ∪ ∅)
    col_db'         = buildColIndex(dbs?, join_col?, join_map?)
    removed'        = removed?
    backend'        = backend?
    max_array_rows' = max_array_rows?
    tmpdir'         = tmpdir?

    ─── SelectAllArrayref ─────────────────────────────────────────────
    ΞDatabase_Join        -- state unchanged
    criteria? : CRITERIA
    result!   : seq MERGED_ROW
    ───────────────────────────────────────────────────────────────────
    ∀ c : dom criteria? • c ∈ dom col_db ∪ {join_col}
    result! = joinedQuery(criteria?)
    result! is sorted ascending by join_col value

    ─── AddDatabase ───────────────────────────────────────────────────
    ΔDatabase_Join
    db?         : DATABASE_ABSTRACTION
    local_jc?   : NAME   -- optional; defaults to join_col
    filter?     : CRITERIA   -- optional
    remove?     : ℙ NAME     -- optional
    ───────────────────────────────────────────────────────────────────
    db?.isa('Database::Abstraction')
    local_jc? ∈ ran(db?.columns)
    dbs'      = dbs ^ ⟨db?⟩
    col_db'   = col_db ⊕ { c ↦ #dbs | c ∈ ran(db?.columns) \ {local_jc?} \ removed }
    filters'  = if filter? ≠ ∅ then filters ⊕ {#dbs ↦ filter?} else filters
    join_map' = if local_jc? ≠ join_col
                then join_map ⊕ {#dbs ↦ local_jc?}
                else join_map
    removed'  = removed ∪ remove?

    ─── RemoveColumn ──────────────────────────────────────────────────
    ΔDatabase_Join
    col? : NAME
    ───────────────────────────────────────────────────────────────────
    col? ≠ join_col
    removed'  = removed ∪ {col?}
    col_db'   = col_db \ {col?}
    join_map' = join_map
    filters'  = filters
    dbs'      = dbs

=head2 collision_prefix

    ─── CollisionPrefix ───────────────────────────────────────────────
    collision_prefix : ℕ ⇸ STRING
    dbs              : seq DATABASE_ABSTRACTION
    col_db           : NAME ⇸ ℕ
    ───────────────────────────────────────────────────────────────────
    -- Only secondary databases (index > 0) carry a meaningful prefix:
    dom collision_prefix ⊆ 1 ‥ (#dbs - 1)

    -- Published name for column col from database i:
    published(i, col) ==
        if i ∈ dom collision_prefix ∧ col ∈ dom col_db ∧ col_db(col) < i
        then (collision_prefix i) ^ "." ^ col
        else col

    -- col_db routes the published name to the owning database:
    col_db(published(i, col)) = i

    -- The original column name is never removed from an earlier database:
    ∀ i : 1 ‥ #dbs-1; col : columns(dbs i) •
        published(i, col) ≠ col  ⟹
            ∃ j : 0 ‥ i-1 • col ∈ dom col_db ∧ col_db(col) = j

=head2 join_map

    ─── JoinMap ───────────────────────────────────────────────────────
    join_map : ℕ ⇸ NAME
    dbs      : seq DATABASE_ABSTRACTION
    join_col : NAME
    ───────────────────────────────────────────────────────────────────
    dom join_map ⊆ 0 ‥ (#dbs - 1)
    ∀ i : dom join_map • (join_map i) ∈ ran(dbs i).columns
    ∀ i : 0 ‥ (#dbs - 1) \ dom join_map •
        join_col ∈ ran(dbs i).columns

    -- Resolution of the local join-key name for database i:
    local_jc(i) == if i ∈ dom join_map then join_map(i) else join_col

    -- The canonical name is always join_col; local_jc is never exposed.

=head2 SECURITY INVARIANTS

    ─── PartitionIsolation ─────────────────────────────────────────────
    -- For every query call with criteria C and column col ≠ join_col:
    ∀ i : 0 ‥ #dbs-1 •
        i ≠ _col_db(col)  ⟹  col ∉ dom(per_db(i))

    -- Unknown column is dropped before any database sees it:
    col ∉ dom(_col_db) ∧ col ≠ join_col  ⟹
        (∀ i : 0 ‥ #dbs-1 • col ∉ dom(per_db(i)))

    ─── NoCodeExecution ────────────────────────────────────────────────
    -- DJ contains no call to system(), exec(), open(PIPE), or eval().
    -- Hostile criterion values therefore cannot achieve code execution
    -- within the Database::Join layer.
    ∀ v : VALUE • _joined_query({col ↦ v}) ≠ ⊥ due to code injection

=head2 filters

    ─── Filters ─────────────────────────────────────────────────────
    filters  : ℕ ⇸ CRITERIA
    dbs      : seq DATABASE_ABSTRACTION
    ─────────────────────────────────────────────────────────────────
    dom filters ⊆ 0 ‥ (#dbs - 1)

    -- A filtered database i always contributes to key-set intersection.
    -- For each query with criteria C:
    effective_criteria(i, C) ==
        if i ∈ dom filters
        then merge_criteria(filters(i), partition(C, i))
        else partition(C, i)

    -- Criteria merging (AND semantics for operator hashrefs):
    merge_criteria(base, extra) ==
        { col : dom base ∪ dom extra •
            if col ∈ dom base ∩ dom extra
               ∧ base(col) ∈ HASHREF ∧ extra(col) ∈ HASHREF
            then col ↦ base(col) ∪ extra(col)   -- operator union
            else col ↦ (if col ∈ dom extra then extra(col) else base(col)) }

=head2 base_criteria

    ─── BaseCriteria ────────────────────────────────────────────────
    base_criteria : CRITERIA              -- column-name keyed
    col_db        : NAME ⇸ ℕ
    filters       : ℕ ⇸ CRITERIA         -- after Init
    ─────────────────────────────────────────────────────────────────
    -- base_criteria is applied once at construction by partitioning
    -- its columns into per-db slices and merging into filters:
    ∀ i : 0 ‥ #dbs-1 •
        bc_slice(i) = partition(base_criteria, i)
        filters(i)  = merge_criteria(bc_slice(i), filters_explicit(i))

    -- where filters_explicit is the filters parameter as supplied.
    -- merge_criteria semantics: explicit filters win on plain-scalar
    -- conflicts; operator hashrefs are combined (AND).

    -- Unknown columns are dropped (warn_unknown_column carp);
    -- the join_column is broadcast to all databases.

    -- Key-set semantics: any database that receives a non-empty
    -- bc_slice acts as an inner-join partner (same as filters).

=head2 aggregate

    ─── AggregateSpec ─────────────────────────────────────────────────
    MEASURE ::= { fn : AGGFN; col : NAME?; as : ALIAS }
    AGGFN   ::= sum | avg | min | max | count | count_distinct
    ALIAS   ::= \w+
    SPEC    ::= { by : seq NAME; measures : seq MEASURE;
                  having : CRITERIA?;
                  sort_by : NAME × {ASC,DESC}?; limit : ℕ?; offset : ℕ? }
    ─────────────────────────────────────────────────────────────────
    -- Pre-conditions (checked by _validate_aggregate_spec):
    ∀ m : measures •
        m.fn ∈ {sum, avg, min, max, count, count_distinct}
        ∧ (m.fn ≠ count ∨ m.fn = count_distinct ⟹ m.col ≠ ∅)
        ∧ m.as matches /^\w+\z/
    ∀ name : by • name ∈ dom col_db
    ∀ m : measures • m.col ≠ ∅ ⟹ m.col ∈ dom col_db
    # aliases are unique and do not collide with 'by' names:
    ∀ i,j : 0 ‥ #measures-1 • i ≠ j ⟹ measures(i).as ≠ measures(j).as
    ∀ m : measures; b : by • m.as ≠ b

    ─── Aggregate ─────────────────────────────────────────────────────
    ΞDatabase_Join               -- state unchanged (Xi-transition)
    criteria?  : CRITERIA        -- pre-aggregation WHERE
    spec?      : SPEC
    result!    : seq GROUP_ROW
    ─────────────────────────────────────────────────────────────────
    -- GROUP_ROW has exactly the by-columns plus the measure aliases.
    -- Group key: tuple of by-column values from a merged row.
    group_key(row, by) == { b : by • b ↦ row(b) }

    -- Fold function on the array backend:
    fold(rows, spec) ==
        let G = { k : IMAGE(group_key(r, by) | r : rows) • k ↦ {} }
        for r : rows:
            G[group_key(r, by)] += r   -- accumulate per measure.fn
        for g : dom G:
            G[g] = { b : by • b ↦ g(b) }
                 ∪ { m : measures • m.as ↦ apply(m.fn, m.col, G[g].rows) }
        result_pre = ran G

    -- apply: maps aggregate function to its computed value.
    apply(count, ∅, rows)         == #rows
    apply(count_distinct, col, rows) == #{ r : rows • r(col) }
    apply(sum, col, rows)         == Σ { r : rows | is_num(r(col)) • r(col) }
    apply(avg, col, rows)         == sum(col, rows) / #{ r | is_num(r(col)) }
    apply(min, col, rows)         == min { r : rows • r(col) }
    apply(max, col, rows)         == max { r : rows • r(col) }

    -- Post-aggregation HAVING filter:
    result_having = [ g : result_pre | matches_having(g, spec.having) ]

    -- Grand total (by = []):
    #by = 0 ⟹ #result! = 1
    #by > 0 ∧ #result_having = 0 ⟹ result! = []

    -- Final result:
    result! = sort_and_page(result_having, spec)

    -- Backend dispatch:
    backend ∈ {sqlite, auto} ⟹ aggregation pushed to SQLite GROUP BY
    backend = array           ⟹ fold() applied in Perl

    -- Correctness invariant (both paths return identical rows):
    ∀ criteria?, spec? •
        _sqlite_aggregate(criteria?, spec?) = _fold_aggregate(rows(criteria?), spec?)

=head2 selectall_arrayref

    selectall_arrayref : CRITERIA → seq MERGED_ROW
    pre:  ∀ col : dom criteria • col ∈ dom self._col_db ∪ {self._join_col}
    post: result = _joined_query(criteria)
          result is sorted ascending by join_col value

=head2 _respell_list_ops

    -- Re-spell the set operators for the backend that will run the query.
    respell : seq CRITERIA x BOOL -> seq CRITERIA
    toDA  == { IN |-> -in, NOT IN |-> -not_in }
    toSQL == { -in |-> IN, -not_in |-> NOT IN }

    post: for_da   => every operator in dom toDA is replaced by toDA(op)
          !for_da  => every operator in dom toSQL is replaced by toSQL(op)
          every other operator, and every operand, is unchanged
          the caller's own criteria hashrefs are never modified

=head2 selectall_array

    selectall_array : CRITERIA → seq MERGED_ROW | MERGED_ROW?
    pre:  same as selectall_arrayref
    post: wantarray  => result = @{ selectall_arrayref(criteria) }
          !wantarray => result = selectall_arrayref(criteria)[0]  (or undef)

=head2 fetchrow_hashref

    fetchrow_hashref : CRITERIA → MERGED_ROW?
    post: result = selectall_arrayref(criteria)[0]  (or undef if empty)

=head2 count

    count : CRITERIA → ℕ
    post: result = #selectall_arrayref(criteria)

=head2 columns

    columns : → seq NAME
    post: result = sort(
              (⋃ { i : 0 ‥ #dbs-1 • ran(dbs(i).columns) }
               \ dom removed_cols
               \ { local_jc(i) | i ∈ dom join_map ∧ local_jc(i) ≠ join_col })
          )

=head2 schema

    schema : → NAME ⇸ SCHEMA_INFO
    post: dom(result) = ran(columns())
          ∀ col : dom(result) •
              result(col) = (last database containing col).schema()(col)

=head2 updated

    updated : → ℕ
    post: result = max { i : 0 ‥ #dbs-1 • dbs(i).updated() }

=head2 remove_column

    remove_column : NAME → Database_Join
    pre:  col ≠ self._join_col
    post: self'._removed_cols = self._removed_cols ∪ {col}
          self'._col_db       = self._col_db \ {col}
          self'._col_cache    = undef
          self'._schema_cache = undef

=head2 AUTOLOAD

    AUTOLOAD : NAME × CRITERIA → VALUE | seq VALUE
    pre:  col ∈ dom self._col_db
          col does not begin with '_'
    post: let rows = _joined_query(criteria)
          wantarray  => result = { r : rows • r(col) }
          !wantarray => result = rows(0)(col)  (or undef if rows is empty)

=head2 backend

    ─── BackendDispatch ───────────────────────────────────────────────
    backend        : {array, sqlite, auto}
    max_array_rows : ℕ
    ───────────────────────────────────────────────────────────────────

    -- row_count(db): cheaply count rows in a component database.
    -- Uses dbi_source() COUNT(*) SQL for SQLite-backed sources,
    -- or the DA's own count() method when defined in its own package.
    -- Returns ⊥ (bottom / unknown) when neither is available.
    row_count(db) ==
        if (db has dbi_source() returning a SQLite dbh)
        then SELECT COUNT(*) FROM source_table
        else if (defined &{ref(db) ^ "::count"})
        then db.count()
        else ⊥

    -- Combined row count across all component databases.
    -- If any database returns ⊥, total is ⊥ (cannot determine).
    total_count ==
        if ∀ i : 0 ‥ #dbs-1 • row_count(dbs i) ≠ ⊥
        then Σ { i : 0 ‥ #dbs-1 • row_count(dbs i) }
        else ⊥

    -- Dispatch rule for _joined_query:
    use_sqlite(C) ==
        backend = 'sqlite'
        ∨ (backend = 'auto' ∧ total_count ≠ ⊥ ∧ total_count > max_array_rows)

    _joined_query(C) ==
        if use_sqlite(C)
        then _sqlite_join(C)
        else _joined_query_array(C)

    -- Result identity invariant: both paths return identical rows.
    ∀ C : CRITERIA •
        _sqlite_join(C) = _joined_query_array(C)

=head1 STATE DIAGRAM

C<Database::Join> objects follow three independent finite state machines (FSMs).
Each FSM is described with an ASCII diagram showing valid states (boxes), the
triggers that cause transitions (arrows), and important side-effects.

=head2 FSM 1: Object Lifecycle

Governs the structural state of a C<Database::Join> instance.
Query methods (C<selectall_arrayref>, C<selectall_array>, C<fetchrow_hashref>,
C<count>, C<aggregate>, C<each_row>, C<columns>, C<schema>, C<updated>) are
schema-preserving (Xi-transitions) and are not shown because they do not change
state.  C<aggregate()> additionally triggers the SQLite cache lifecycle (FSM 2)
when the backend is C<'sqlite'> or C<'auto'>, just like any other query method.

    [pre-creation]
         |
         | new( databases => [...], join_column => '...' )
         |   Side-effect: _col_db routing table built;
         |                _autoload_pk set from autoload_pk param (default: join_column)
         v
    [CONSTRUCTED] <-----------------------------------------+
         |    |                                              |
         |    +--------------------------------------------+ |
         |    (query methods: no structural change)         | |
         |                                                  | |
         |-- remove_column( col ) -------> [COL_REMOVED] <--+ |
         |                                      |    |        |
         |   Side-effect: col removed from       |    |        |
         |   _col_db; _col_cache and             +----+        |
         |   _schema_cache cleared.              (idempotent;  |
         |   Join column cannot be removed.)      chainable)   |
         |                                                     |
         +-- add_database( db ) ----------> [DB_ADDED] <------+
                                                |    |
             Side-effect: new columns added;    |    | add_database( db )
             _col_db extended; SQLite cache     |    | (chainable; each
             invalidated (if any).              +----+  extends the view)

    Note: COL_REMOVED and DB_ADDED are not mutually exclusive.
    Both transitions are legal on any valid object, in any order.

    Illegal triggers (always croak; object state is not changed):

      Trigger                              Error
      -----------------------------------  ---------------------------------
      new( databases => [] )               error_no_databases
      remove_column( join_column )         error_remove_join_column
      add_database( non-reference )        error_invalid_database
      new() with join_col absent from DB   error_join_col_absent

=head2 FSM 2: SQLite Cache Lifecycle

Governs the temporary SQLite cache used by the C<backend='sqlite'> and
C<backend='auto'> join paths.  The cache does not exist until the first
query on the SQLite path.

    [ABSENT] <----- add_database( db )
       |                  |
       |  (no temp file)  | Side-effect: old DBI handle disconnected;
       |                  |   _sqlite_cache deleted.
       |                  |
       |                  +<-------------------------------------------+
       |                                                               |
       | first query on SQLite path                                    |
       | Side-effect: File::Temp db created in tmpdir;                 |
       |   DBI connected; sources ATTACHed or spilled;                 |
       |   _sqlite_cache = { dbh, tmpfile, n, updated, ... }           |
       v                                                               |
    [FRESH] <--+                                                       |
       |        |                                                      |
       |        | subsequent queries                                   |
       |        | (cache reused; refaddr of _sqlite_cache unchanged)   |
       +--------+                                                      |
       |                                                               |
       | updated() timestamp of any source DA changes                  |
       | -- OR -- source row count changes                             |
       | Side-effect: none yet (_cache_fresh returns false)            |
       v                                                               |
    [STALE]                                                            |
       |                                                               |
       | next query                                                    |
       | Side-effect: old DBI handle disconnected; old temp file       |
       |   unlinked; new temp file built from current source data.     |
       +---------------------------------------------------------------+
       (transitions to FRESH)

    On object DESTROY:
      FRESH/STALE:  DBI handle disconnected; File::Temp object released
                    (temp file unlinked by File::Temp DESTROY).
      ABSENT:       No temp file exists; no-op.

=head2 FSM 3: Column Visibility (per column)

Each column in the logical view independently follows a two-state machine.
Transition from VISIBLE to REMOVED is one-way: C<add_database> never
restores a column that is in C<_removed_cols>.

    [VISIBLE] <-- initial state for every column at construction
         |    |
         |    | query / columns() / schema()
         |    | (column present in results; no state change)
         +----+
         |
         | remove_column( col )
         | Side-effect: col deleted from _col_db;
         |   _col_cache and _schema_cache cleared.
         v
    [REMOVED] <---+
         |         |
         |         | remove_column( col ) again
         |         | (idempotent; no error; no second side-effect)
         +---------+

    One-way invariant:
      If col is in _removed_cols, then add_database( db_that_has_col )
      does NOT re-add it.  Formal: col_db' = col_db ⊕ { c | c in
      ran(db.columns) \ {local_jc} \ removed }.

    Illegal trigger:
      remove_column( join_column )  -- error_remove_join_column (croaks;
                                       state unchanged)

=head1 AUTHOR

Nigel Horne, C<< <njh@nigelhorne.com> >>

=head1 LICENSE AND COPYRIGHT

Copyright (C) 2026 Nigel Horne.

Usage is subject to the GPL2 licence terms.
If you use it, please let me know.

=cut
