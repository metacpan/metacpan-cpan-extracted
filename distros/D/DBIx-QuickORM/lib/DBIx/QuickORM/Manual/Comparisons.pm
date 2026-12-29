package DBIx::QuickORM::Manual::Comparisons;
use strict;
use warnings;

our $VERSION = '0.000041';

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Manual::Comparisons - QuickORM compared with other Perl ORMs, with benchmarks.

=head1 DESCRIPTION

This page compares QuickORM with DBIx::Class, DBIO, Rose::DB::Object,
DBIx::DataModel and Teng. It compares both features and performance. On speed, it
also compares QuickORM's three lookup tables
(L<DBIx::QuickORM::Manual::Glossary/lookup table>), its C<read_back> settings (L<DBIx::QuickORM::Manual::Glossary/read_back>), and
four databases. The benchmarks were run on one machine, on localhost and over
an emulated network link.

Use it to choose an ORM, a lookup table or a database, and to see when the
ORM's own speed stops mattering. For the faster alternatives within QuickORM, see
L<DBIx::QuickORM::Manual::Optimizations>.

=head1 AT A GLANCE

=head2 Features

=head3 Where QuickORM has more features

=over 4

=item * A row cache by default. C<Identity>, the default lookup table, keeps one object for each row, so a repeated C<find()> by key sends no query. Before each write, the ORM checks that the row data is canonical (L<DBIx::QuickORM::Manual::Glossary/canonical copy>) and was not rolled back. Rose::DB::Object has a row cache as an opt-in class.

=item * C<UPDATE ... RETURNING> on PostgreSQL, SQLite, DuckDB and Firebird, and C<OUTPUT> on SQL Server. The update returns the stored row, so reading it back needs no second query. No other ORM here uses it.

=item * A choice of how the row is read back after each write. You set the C<read_back> mode for the ORM, for a table, for a handle, or for one call (L<DBIx::QuickORM::Manual::ReadBack>).

=item * C<cas_update()> writes the changes only if the compared fields in the database still match the row. With Teng, you write the extra C<WHERE> for C<update()> on a row yourself.

=item * Background queries are built in. C<async()>, C<aside()> and C<forked()> run a query while your code goes on (L<DBIx::QuickORM::Manual::Background>). DBIO has background queries in separate distributions, such as DBIO-Async and DBIO-Forked.

=item * Nested transactions are savepoints. DBIx::Class and DBIO make a nested transaction a savepoint only when C<auto_savepoint> is set.

=item * Upserts of many rows. C<upsert_many()> inserts many rows, and updates each stored row that has the same values for the chosen unique key, in multi-row statements where the database allows it (L<DBIx::QuickORM::Manual::Upsert>). DBIO's C<upsert()> and Rose::DB::Object's C<insert_or_update_on_duplicate_key()> write one row at a time.

=item * Failover. The C<pool> option can list several primaries and fallbacks. When the main connection's server is down, the ORM opens the main connection on the first server it can reach, in failover order (L<DBIx::QuickORM::Manual::Failover>). The other ORMs send writes to one server.

=back

=head3 Where other ORMs have more features

=over 4

=item * More databases with direct support. DBIx::Class supports many, including DB2, Sybase and Informix. DBIO supports DB2, Sybase, Informix and ClickHouse through separate distributions. Rose::DB::Object supports Informix.

QuickORM has dialects for PostgreSQL, MySQL, MariaDB, SQLite, DuckDB, Oracle, SQL Server, Firebird and Exasol. Its generic dialect, L<DBIx::QuickORM::Dialect::Generic>, can support most other DBI databases once you set a few options. QuickORM is also designed to make a dialect of your own easy to add (L<DBIx::QuickORM::Manual::CustomDialect>).

DBIx::DataModel and Teng run on any DBI database without a dialect. Teng reads generated keys only through DBD::mysql, DBD::Pg and DBD::SQLite. With any other driver except DBD::Oracle, C<fast_insert()> dies after the row is written, and so does C<insert()> when it must read the new key. On Oracle neither dies, and neither gets the key.

=item * Schema upgrades. L<DBIx::Class::Schema::Versioned> upgrades a database to the current schema version with SQL diff files. L<DBIO::DeploymentHandler> compares the live database with the code and applies the difference. QuickORM creates tables, but does not change tables that already exist.

=item * Extensions. DBIx::Class has many extension distributions on CPAN, such as L<DBIx::Class::Helpers> and L<DBIx::Class::Candy>.

=item * Result shapes. The C<-result_as> option of DBIx::DataModel returns results in many shapes, such as JSON, YAML, TSV, an Excel file or a subquery.

=back

=head3 What they all have

=over 4

=item * All six ORMs have transactions, joins in one query, and updates and deletes by a condition. All but Teng have relationships.

=back

See L</FEATURES> for the full table.

=head2 Speed

QuickORM figures are for C<Identity>, its default lookup table, unless a line
says otherwise.

=head3 Where QuickORM is faster

=over 4

=item * Reading many rows. Fetching all rows and iterating are 1.4x to 2.3x faster than Rose::DB::Object and Teng, and iterating is 1.9x to 2.0x faster than DBIx::Class.

=item * Finding a row by key: 4.2x to 7.1x faster than DBIx::Class. Rose::DB::Object is about even with C<Identity> here.

=item * A row already in cache. When a foreign key points to a row that C<Identity> has in its cache (L<DBIx::QuickORM::Manual::Caching>), following the key sends no query. Following a foreign key this way runs about 8,500 times a second, 1.1x to 2.0x faster than Rose::DB::Object, the next fastest, and 9.0x to 10x faster than DBIx::Class.

=item * Writes that read the row back with a C<SELECT> (C<txn>) are 2.2x to 4.9x faster than DBIx::Class. Only QuickORM uses C<UPDATE ... RETURNING>.

=item * Joins: 3.9x to 4.5x faster than DBIx::Class. Rose::DB::Object is up to 1.10x faster than C<Identity>, and QuickORM's fastest lookup table is 1.07x to 1.14x faster than Rose::DB::Object.

=item * Inserting many rows. C<insert_many()> sends multi-row statements. On the three server databases (MariaDB, MySQL and PostgreSQL) it runs 2.0x to 3.5x faster than DBIx::Class and DBIO, and 8.2x to 10x faster than DBIx::DataModel. Teng is about even with it there.

=item * Over a network. A multi-row insert on the LAN stays at its localhost rate, 15,800 to 24,200 rows a second. That is 4.2x to 6.4x the rate of DBIx::Class, against 2.0x to 3.0x on localhost.

=back

=head3 Overall

This section compares C<Identity> with each other ORM on localhost. Above 1x,
QuickORM is faster.

=over 4

=item * Each figure is C<Identity>'s rate divided by the other ORM's rate, as a geometric mean over the operations both ORMs have.

=item * Each range runs from the lowest to the highest of the four databases.

=item * Writes of one row: the rows of the Autocommit, In TXN, Own TXN and Own savepoint tables.

=item * The other operations: the rows of the "Reads and writes without read_back" tables, except C<rebuild in process>, and except updating and deleting many rows, which are too noisy (see L</HOW THE BENCHMARKS WERE RUN>). Every geometric mean on this page leaves those out.

=back

The figures for each ORM:

=over 4

=item * DBIx::Class: 1.9x to 2.4x on writes of one row, 1.8x to 2.2x on the other operations

=item * DBIO: 3.7x to 4.9x on writes of one row, 3.9x to 5.6x on the other operations

=item * Rose::DB::Object: 0.90x to 1.08x on writes of one row, 1.2x to 1.4x on the other operations

=item * DBIx::DataModel: 1.5x to 1.8x on writes of one row, 2.9x to 4.4x on the other operations

=item * Teng: 0.99x to 1.5x on writes of one row, 1.1x to 1.5x on the other operations. With Teng's ping before each statement turned off (C<no_ping>), 0.90x to 1.2x on writes of one row and 1.1x to 1.5x on the other operations.

=back

=head3 Where other ORMs are faster

=over 4

=item * Rose::DB::Object updates one row 1.3x to 2.1x faster than QuickORM's fastest lookup table when nothing is read back, and up to 1.4x faster when the row is read back. It deletes one row 1.3x to 1.5x faster, and follows a key to a row not in cache 1.2x to 1.4x faster.

=item * Teng inserts one row up to 1.4x faster than QuickORM's fastest lookup table when nothing is read back and each insert runs in its own transaction, on SQLite, MariaDB and MySQL. On SQLite it is also 1.11x faster in the In TXN table. Teng's C<fast_insert()> returns only the new key, and QuickORM returns a row object.

=item * With Teng's ping turned off (C<no_ping>), that lead grows to up to 1.5x. Teng is then also 1.15x to 1.20x faster on MariaDB and SQLite in the Autocommit and In TXN tables, and 1.13x faster on PostgreSQL in the Own TXN table.

=item * Teng updates one row 1.14x to 1.22x faster on SQLite when nothing is read back. With its ping turned off, it is 1.15x to 1.30x faster on MariaDB, MySQL and SQLite.

=item * Teng deletes many rows 1.1x to 1.2x faster on PostgreSQL and SQLite, and updates many rows 1.2x faster on SQLite.

=item * DBIx::DataModel and Teng read a DateTime field 1.1x to 1.4x faster than QuickORM and DBIx::Class, and so does Rose::DB::Object on three of the four databases.

=item * DBIx::Class is about even with QuickORM on reading a DateTime, and on updating and deleting many rows. It is also about even on fetching rows without reading their JSON, and on reading JSON.

=item * Rebuilding the ORM in a running process is 1.5x to 5.0x faster in Rose::DB::Object, DBIx::DataModel and Teng (with or without its ping) than in QuickORM's fastest lookup table. It is 1.1x to 1.6x faster in DBIx::Class than in that lookup table. That comparison is not like for like (see L</HOW THE BENCHMARKS WERE RUN>).

=back

=head3 Lookup tables

C<Identity>, the default, is the safest, and costs a little speed for it.
C<Scoped> is a good balance of transaction safety and speed. C<Unchecked> has
no safety net. Even C<Identity> is faster than DBIx::Class at the same work,
and its checks and its cache are useful. See L</LOOKUP TABLES>.

=head3 Databases

=over 4

=item * On localhost, SQLite is the fastest on 19 of the 31 operations measured on all four databases. It runs inside the process, with no server to reach.

=item * Of the three server databases on localhost, PostgreSQL is the fastest on writes of one row, at 1.08x the rate of MariaDB and 1.11x the rate of MySQL as a geometric mean. MariaDB is the fastest on the other operations, at 1.34x the rate of PostgreSQL and 1.72x the rate of MySQL. MySQL is the slowest of the three.

=item * On the LAN, PostgreSQL is still the fastest on writes of one row, at 1.07x the rate of MariaDB and 1.09x the rate of MySQL as a geometric mean. On the other operations MariaDB is 1.34x faster than PostgreSQL and 1.73x faster than MySQL.

=back

See L</DATABASES ON LOCALHOST> and L</OVER A NETWORK>.

=head3 Speed over a network

=over 4

=item * On the LAN, about 0.16 ms a round trip, the ORM's own speed still matters. C<Identity>'s lead over DBIx::Class, as a geometric mean over the operations measured both on localhost and on the LAN, is 1.79x to 2.01x, against 2.01x to 2.27x on localhost.

=item * On the LAN, work that saves round trips keeps or widens its lead. That covers a multi-row insert, iterating over many rows, a join, and a row already in cache.

=back

=head1 THE ORMS

=over 4

=item * L<DBIx::Class> 0.082844 on L<DBD::MariaDB> for MariaDB and MySQL, through L<DBIx::Class::Storage::DBI::MariaDB>. An earlier run on L<DBD::mysql> was about even with DBD::MariaDB. Its C<populate()> in void context prepares one C<INSERT> and runs it once per row.

=item * L<DBIO> 0.900007, a fork of DBIx::Class, with its PostgreSQL, MySQL and SQLite drivers. Its reads of many rows are slow due to L<#16|https://codeberg.org/dbio/dbio/issues/16>, fixed upstream but not yet released. These are the numbers for the released version.

=item * L<Rose::DB::Object> 0.823. It has no multi-row insert and no aggregate call, so those operations show C<->. On PostgreSQL, C<save()> on a new row first selects the key from the sequence, which costs a round trip of its own.

=item * L<DBIx::DataModel> 3.14. It applies its type handlers to every row it fetches, so it decodes JSON and builds a DateTime whether or not the code reads them. Its multi-row insert prepares and runs one C<INSERT> per row.

=item * L<Teng> 0.34. It has no relationships, so following a key and the join show C<->. It reads MySQL and MariaDB insert keys from C<mysql_insertid>, so it runs on L<DBD::mysql> there. On PostgreSQL, it reads the new key with a second statement after the C<INSERT>. It pings the connection before each statement unless C<no_ping> is set. Its C<bulk_insert()> sends one multi-row C<INSERT> on DBD::mysql and DBD::Pg, and one C<INSERT> per row on SQLite.

=back

None of the other five ORMs has C<UPDATE ... RETURNING>, or sends a write and
the C<SELECT> that reads it back in one request, so the tables show C<-> for
them in those rows. Only DBIx::Class and DBIO have savepoints, so the Own
savepoint tables show C<-> for the other three.

=head1 FEATURES

This table compares what each ORM can do, from reading the schema to the
databases it supports. Each cell was checked against the ORM's own
documentation or source, at the versions in L</THE ORMS>.

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th>Feature</th><th>QuickORM</th><th>DBIx::Class</th><th>DBIO</th><th>Rose::DB::Object</th><th>DBIx::DataModel</th><th>Teng</th></tr>
</thead>
<tbody>
<tr><td>Reads its schema from the database at run time</td><td>Yes, by scanning the database</td><td>With DBIx::Class::Schema::Loader, a separate distribution</td><td>No, it generates class files</td><td>Yes, Rose::DB::Object::Loader</td><td>No, it generates source</td><td>Yes, Teng::Schema::Loader</td></tr>
<tr><td>Relationships</td><td>Yes</td><td>Yes</td><td>Yes</td><td>Yes</td><td>Yes</td><td>No</td></tr>
<tr><td>Query object</td><td>Handle</td><td>ResultSet</td><td>ResultSet</td><td>No</td><td>Partly, a statement for selects only</td><td>No</td></tr>
<tr><td>Joins in one query</td><td>Yes, a join row holding a row object for each table</td><td>Yes, with prefetch</td><td>Yes, with prefetch</td><td>Yes, with the related objects</td><td>Yes, as flat rows</td><td>Through search() options, as rows of one table</td></tr>
<tr><td>Row cache: one object per row, and a repeated find by key sends no query</td><td>Yes, by default (Identity)</td><td>No</td><td>No</td><td>Opt-in, Rose::DB::Object::Cached</td><td>No</td><td>No</td></tr>
<tr><td>Transactions</td><td>txn()</td><td>txn_do()</td><td>txn_do()</td><td>do_transaction()</td><td>do_transaction()</td><td>txn_scope()</td></tr>
<tr><td>Nested transactions as savepoints</td><td>Yes</td><td>Opt-in, auto_savepoint</td><td>Opt-in, auto_savepoint</td><td>No</td><td>No, only the outer one commits</td><td>No, only the outer one commits</td></tr>
<tr><td>INSERT ... RETURNING</td><td>PostgreSQL, SQLite, MariaDB, DuckDB, Firebird, and SQL Server through OUTPUT</td><td>PostgreSQL, Oracle, Firebird</td><td>PostgreSQL, MariaDB, SQLite, Oracle, Firebird, DuckDB</td><td>No</td><td>The key, on PostgreSQL and Oracle, and columns named with -returning</td><td>No</td></tr>
<tr><td>UPDATE ... RETURNING</td><td>PostgreSQL, SQLite, DuckDB, Firebird, and SQL Server through OUTPUT</td><td>No</td><td>No</td><td>No</td><td>No</td><td>No</td></tr>
<tr><td>Inserting many rows</td><td>Multi-row INSERT</td><td>One prepared INSERT, run once per row</td><td>One prepared INSERT, run once per row</td><td>No</td><td>A new INSERT for each row</td><td>Multi-row INSERT on DBD::mysql and DBD::Pg. One INSERT per row on other drivers</td></tr>
<tr><td>Upsert: insert, or update the row with the same unique key</td><td>upsert(), upsert_many(). One statement on PostgreSQL, SQLite, DuckDB, MySQL and MariaDB in most cases. Elsewhere a read and then a write, and the read locks the row except on Firebird and Exasol</td><td>No, update_or_create() reads and then writes</td><td>upsert(), one statement on PostgreSQL, SQLite, MySQL and MariaDB. No many-row form</td><td>insert_or_update_on_duplicate_key(), one statement on MySQL and MariaDB, a read and then a write elsewhere</td><td>No</td><td>No. The Replace plugin sends REPLACE INTO, which deletes the old row</td></tr>
<tr><td>Updating or deleting rows by a condition</td><td>Yes</td><td>Yes</td><td>Yes</td><td>Yes</td><td>Yes</td><td>Yes</td></tr>
<tr><td>Aggregates and GROUP BY</td><td>Yes</td><td>Yes</td><td>Yes</td><td>A count only</td><td>Yes</td><td>Through search() options, and a count plugin</td></tr>
<tr><td>When dates and JSON become Perl objects</td><td>When the code reads the field</td><td>When the code reads the field</td><td>When the code reads the field</td><td>When the code reads the field</td><td>When the row is fetched, for every row</td><td>When the code reads the field</td></tr>
<tr><td>Plain hashrefs</td><td>bare(), data_only()</td><td>HashRefInflator</td><td>HashRefInflator</td><td>No</td><td>Other shapes through -result_as</td><td>suppress_row_objects</td></tr>
<tr><td>Creating tables from the schema</td><td>build_schema()</td><td>deploy(), through SQL::Translator</td><td>deploy()</td><td>No</td><td>No</td><td>No</td></tr>
<tr><td>Ping before a statement</td><td>Opt-in, ping_after</td><td>No</td><td>No</td><td>No</td><td>No</td><td>Yes, by default</td></tr>
<tr><td>Update only if the row is unchanged</td><td>cas_update()</td><td>No</td><td>No</td><td>No</td><td>No</td><td>An extra WHERE in update() on a row</td></tr>
<tr><td>Queries in the background</td><td>async(), aside(), forked()</td><td>No</td><td>With separate distributions, such as DBIO-Async and DBIO-Forked</td><td>No</td><td>No</td><td>No</td></tr>
<tr><td>Cached prepared statements</td><td>Yes</td><td>Yes</td><td>Yes</td><td>Yes</td><td>Opt-in</td><td>No</td></tr>
<tr><td>Read replicas</td><td>pool, replica()</td><td>Replicated storage, marked beta</td><td>DBIO::Replicated</td><td>No</td><td>No</td><td>No</td></tr>
<tr><td>Failover to another primary</td><td>pool, with several primaries or fallbacks</td><td>No, Replicated storage has one master</td><td>No, DBIO::Replicated has one master</td><td>No</td><td>No</td><td>No</td></tr>
<tr><td>Databases</td><td>PostgreSQL, MySQL, MariaDB, SQLite, DuckDB, Oracle, SQL Server, Firebird, Exasol. Most other DBI databases through the generic dialect with a few options, or a dialect of your own</td><td>Many, including PostgreSQL, MySQL, SQLite, Oracle, SQL Server, DB2</td><td>PostgreSQL, MySQL, MariaDB, SQLite, DuckDB, Oracle, SQL Server, DB2, Firebird, Sybase, Informix, ClickHouse, each a separate distribution</td><td>PostgreSQL, MySQL, MariaDB, SQLite, Oracle, Informix</td><td>Any DBI database</td><td>Any DBI database, with generated keys only through DBD::mysql, DBD::Pg and DBD::SQLite</td></tr>
<tr><td>Driver for MySQL and MariaDB</td><td>Either</td><td>DBD::mysql, or DBD::MariaDB with a separate storage distribution</td><td>Either</td><td>Either</td><td>Either</td><td>DBD::mysql</td></tr>
</tbody>
</table>

=end html

=head1 HOW THE BENCHMARKS WERE RUN

=over 4

=item * Every run, on localhost and over the emulated network, used one dedicated machine running nothing else, an Intel i7-8750H laptop.

=item * Turbo was off, so the cores ran at a steady 2.2 GHz. The rates are about 2.5 times lower than the same laptop gives with turbo on, and lower still than a fast desktop. Compare ratios, not rates.

=item * The database servers ran on three cores of their own, six hardware threads. The ORMs ran on one hardware thread of a fourth core, with that core's second hardware thread left idle. Everything else ran on the remaining two cores. Deep CPU idle states were off on the four cores of the servers and the ORMs, so waking a core added no delay to a round trip.

=item * On localhost the ORMs reached the servers over 127.0.0.1. Over the network the servers and the ORMs ran in two network namespaces on the same machine, joined by a virtual Ethernet pair. The link added 65 µs of delay in each direction, for a measured round trip of 0.16 ms.

=item * QuickORM and the benchmark scripts were at commit 036cdedd9. The other ORMs are the released versions in L</THE ORMS>. All the ORMs ran overnight from 2026-12-27 to 2026-12-28, with the same settings.

=item * MariaDB 12.3.4, MySQL 8.4.13, PostgreSQL 18.7 and SQLite 3.51.1, with throwaway servers keeping their data on tmpfs. The servers started once for the localhost run and once for the LAN run.

=item * Each scenario ran in a fresh process. A pass is the median of nine runs. Each rate is the median of three passes. Rates are operations a second.

=item * Each operation on one row runs 500 times in a run on localhost, or 200 times for the Own TXN and Own savepoint writes and for counts. On the LAN it runs 100 times.

=item * Setting up the tables is not timed. Each run copies the seed rows from tables kept on the server, so setup sends no rows over the link or through the added delay.

=item * The network runs skip four operations whose time goes to the ORM, not to the database: reading a DateTime, reading JSON, fetching users without reading JSON, and rebuilding in process.

=item * The tables are HTML. They show on MetaCPAN and other HTML views of this page, not in C<perldoc>.

=item * In the tables under L</OVER A NETWORK>, the best rate in each column group is in bold. In all the other tables, the best rate in each row is in bold. That includes the tables under L</ALL ORMS OVER A NETWORK>.

=item * A C<-> means the ORM has no form of that operation, or that the cell was not measured. For example, the network columns show C<-> for operations that the network runs skip. In a table with one column per database, C<-> means the database does not support that row. In the other tables, a row that the database does not support is left out.

=item * Writes run in four contexts, one table each. In the Autocommit table, no transaction is open. In the In TXN table, all the writes run in one transaction. In the Own TXN table, each write runs in a transaction of its own. In the Own savepoint table, one transaction is open, and each write runs in a nested transaction, which is a savepoint.

=item * A single cell can move by up to about 10% from one run to another, so a difference under 10% in one cell is about even. A geometric mean over many rows, or a figure measured many times, is steadier, so smaller differences are given for those.

=item * Writes of one row were steady. No cell varied by more than 7% between passes, on localhost or on the LAN.

=item * Two rows are too noisy to use, on localhost and on the LAN. On MariaDB, deleting many rows varied twofold or more between passes for five of the nine ORM columns. On PostgreSQL, updating many rows varied by 1.6x to 1.7x for five of the nine columns. On PostgreSQL, Rose::DB::Object's fetch of documents without reading JSON is also noisy on localhost and on the LAN. It varied by 1.18x to 1.23x.

=item * The benchmark has its own C<users> and C<posts> tables, modeled on L<DBIx::QuickORM::Manual::DocSchema>, plus C<docs> rows holding about 6 KB of JSON each.

=item * Each ORM runs its own usual form of each operation, so the rows are not like for like in detail. For example, Teng's C<fast_insert()> returns the new key, and QuickORM's C<insert()> returns a row object.

=item * C<rebuild in process> builds a new ORM in the running process and finds one row. It is not like for like. QuickORM reuses what it already read from the database. DBIx::Class clones its compiled classes. The other ORMs build little or nothing. Startup in a fresh process is not measured here (see L<DBIx::QuickORM::Manual::DBIC/"Startup">).

=item * Each write row is labeled with how the row was read back. The other ORMs have no C<read_back>, so each runs its nearest form:

=over 4

=item * C<off> - The row is not read back. For QuickORM this is the C<read_back> mode C<'off'>. For the other ORMs it is a plain insert or update.

=item * C<returning> - C<RETURNING> gets the row back. QuickORM does this in the modes C<'compat'>, C<'full'> and C<'strict'>. For the other ORMs this is an insert only.

=item * C<txn> - The write and a read of the row run in one transaction. The read uses C<FOR UPDATE> where the database supports it. For QuickORM this is the mode C<'txn'>.

=back

=item * The benchmark lives in the repository's F<agent_scripts/bench>, not in the CPAN distribution.

=back

=head1 LOOKUP TABLES

The lookup table decides whether the ORM caches rows, and which checks it runs
before a write (L<DBIx::QuickORM::Manual::Glossary/lookup table>). Choose it
with the C<lookup> argument:

    my $orm = DBIx::QuickORM->new(connect => $connect, lookup => 'Scoped');

=over 4

=item * C<Identity>, the default, is the safest. It keeps one canonical copy (L<DBIx::QuickORM::Manual::Glossary/canonical copy>) of each row, so C<find()> sends no query when the row is already in cache. Before each write, the ORM checks that the row data is canonical and was not rolled back. That costs a little speed.

=item * C<Scoped> is a good balance of transaction safety and speed. It keeps no cache. Inside a transaction, it refuses to write row data fetched outside that transaction, and it refuses rolled-back row data.

=item * C<Unchecked> has no safety net. It keeps no cache and checks nothing, except that a row inserted in a rolled-back transaction cannot be written or inserted again.

=back

These figures are rates compared with C<Identity>, on localhost, across all
four databases. Above 1x is faster than C<Identity>.

=over 4

=item * On writes of one row, C<Scoped> is 1.04x to 1.05x the rate of C<Identity> as a geometric mean for each database, and C<Unchecked> is 1.05x to 1.07x. Across every write row on every database, C<Scoped> runs at 1.01x to 1.09x and C<Unchecked> at 1.00x to 1.14x.

=item * Under C<Scoped> and C<Unchecked>, a C<find()> by key is 1.07x to 1.13x faster, a join 1.12x to 1.19x, fetching all rows 1.10x to 1.21x, iterating 1.06x to 1.12x, and deleting one row 1.11x to 1.20x.

=item * When a foreign key points to a row that C<Identity> has in cache, following it under C<Scoped> or C<Unchecked> is 1.6x to 2.5x slower, because they keep no cache and send a query.

=item * Counts, aggregates, DateTime reads, and inserts and updates of many rows are about even.

=back

Even C<Identity> is faster than DBIx::Class: 4.2x to 7.1x on a C<find()> by
key, 3.9x to 4.5x on a join, and 1.1x to 2.2x on writes of one row that read
nothing back. Its checks catch writes from stale data, and a repeated
C<find()> sends no query while the row is still in cache
(L<DBIx::QuickORM::Manual::Caching>).

The tables in L</ALL ORMS ON LOCALHOST> have one QuickORM column for each
lookup table.

=head1 NON-DEFAULT SETTINGS

=head2 read_back

    my $orm = DBIx::QuickORM->new(connect => $connect, read_back => 'off');

C<read_back> sets how a row gets its data after a write
(L<DBIx::QuickORM::Manual::ReadBack>). The default reads the row back with
C<RETURNING> where the database has it, and with a C<SELECT> elsewhere, such as
for writes on MySQL and updates on MariaDB. What each way costs in round trips to
the database:

=over 4

=item * C<off>, or C<RETURNING>: one, the write itself.

=item * A C<SELECT>: four in autocommit (C<BEGIN>, the write, the C<SELECT> and C<COMMIT>), and two inside a transaction that is already open.

=back

C<RETURNING> needs fewer round trips than a separate C<SELECT>, so it is
faster. The difference grows with the delay to the database.

=head2 Teng without its ping

Teng pings the connection before each statement by default. The "no ping"
sub-column in the tables is Teng with C<< no_ping => 1 >>. On localhost that
makes writes of one row, finds by key, deletes of one row and counts 1.05x to
1.16x faster as a geometric mean. The gain
is largest on PostgreSQL. Over the LAN each ping is a round trip of its own.
Writes of one row run 1.37x to 1.45x faster as a geometric mean, the most on
PostgreSQL. The other operations run 1.09x to 1.16x faster.

=head1 ALL ORMS ON LOCALHOST

Each ORM is one column. Teng has a sub-column without its ping, and QuickORM
one per lookup table.

Rates are operations a second. Some rows count a different unit:

=over 4

=item * Per row: insert many, fetch all, iterate, join, read a DateTime, read JSON, and the three rows that fetch users or documents.

=item * Per call: update many, delete many, aggregate, and rebuild in process.

=item * Per user: follow a key back to many rows. Each user has 10 posts.

=back

=for comment generated begin orms-local

=head2 MariaDB 12.3

=head3 Autocommit

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th rowspan="2">Write</th><th rowspan="2">DBIx::Class</th><th rowspan="2">DBIO</th><th rowspan="2">Rose::DB::Object</th><th rowspan="2">DBIx::DataModel</th><th colspan="2">Teng</th><th colspan="3">QuickORM</th></tr>
<tr><th>default</th><th>no ping</th><th>Identity</th><th>Scoped</th><th>Unchecked</th></tr>
</thead>
<tbody>
<tr><td>insert one, off</td><td>1.6k/s</td><td>690/s</td><td>2.4k/s</td><td>2.2k/s</td><td>3.2k/s</td><td><strong>3.7k/s</strong></td><td>3.0k/s</td><td>3.1k/s</td><td>3.1k/s</td></tr>
<tr><td>insert one, returning</td><td>-</td><td>699/s</td><td>-</td><td>2.0k/s</td><td>-</td><td>-</td><td>2.8k/s</td><td>2.9k/s</td><td><strong>2.9k/s</strong></td></tr>
<tr><td>insert one, txn</td><td>507/s</td><td>299/s</td><td>1.1k/s</td><td>678/s</td><td>1.1k/s</td><td>1.2k/s</td><td>1.4k/s</td><td><strong>1.4k/s</strong></td><td>1.4k/s</td></tr>
<tr><td>update one, off</td><td>1.9k/s</td><td>819/s</td><td><strong>4.3k/s</strong></td><td>2.5k/s</td><td>3.3k/s</td><td>3.7k/s</td><td>2.9k/s</td><td>3.1k/s</td><td>3.2k/s</td></tr>
<tr><td>update one, txn</td><td>533/s</td><td>317/s</td><td><strong>1.5k/s</strong></td><td>701/s</td><td>1.1k/s</td><td>1.2k/s</td><td>1.4k/s</td><td>1.4k/s</td><td>1.4k/s</td></tr>
</tbody>
</table>

=end html

=head3 In TXN

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th rowspan="2">Write</th><th rowspan="2">DBIx::Class</th><th rowspan="2">DBIO</th><th rowspan="2">Rose::DB::Object</th><th rowspan="2">DBIx::DataModel</th><th colspan="2">Teng</th><th colspan="3">QuickORM</th></tr>
<tr><th>default</th><th>no ping</th><th>Identity</th><th>Scoped</th><th>Unchecked</th></tr>
</thead>
<tbody>
<tr><td>insert one, off</td><td>1.8k/s</td><td>731/s</td><td>2.5k/s</td><td>2.3k/s</td><td>3.5k/s</td><td><strong>3.9k/s</strong></td><td>3.0k/s</td><td>3.2k/s</td><td>3.2k/s</td></tr>
<tr><td>insert one, returning</td><td>-</td><td>750/s</td><td>-</td><td>2.1k/s</td><td>-</td><td>-</td><td>2.8k/s</td><td>2.9k/s</td><td><strong>3.0k/s</strong></td></tr>
<tr><td>insert one, txn</td><td>599/s</td><td>333/s</td><td>1.5k/s</td><td>830/s</td><td>1.5k/s</td><td>1.7k/s</td><td>1.9k/s</td><td>1.9k/s</td><td><strong>2.0k/s</strong></td></tr>
<tr><td>update one, off</td><td>2.4k/s</td><td>892/s</td><td><strong>4.6k/s</strong></td><td>2.6k/s</td><td>3.5k/s</td><td>4.0k/s</td><td>3.1k/s</td><td>3.2k/s</td><td>3.3k/s</td></tr>
<tr><td>update one, txn</td><td>639/s</td><td>357/s</td><td><strong>2.3k/s</strong></td><td>861/s</td><td>1.5k/s</td><td>1.7k/s</td><td>1.9k/s</td><td>1.9k/s</td><td>2.0k/s</td></tr>
</tbody>
</table>

=end html

=head3 Own TXN

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th rowspan="2">Write</th><th rowspan="2">DBIx::Class</th><th rowspan="2">DBIO</th><th rowspan="2">Rose::DB::Object</th><th rowspan="2">DBIx::DataModel</th><th colspan="2">Teng</th><th colspan="3">QuickORM</th></tr>
<tr><th>default</th><th>no ping</th><th>Identity</th><th>Scoped</th><th>Unchecked</th></tr>
</thead>
<tbody>
<tr><td>insert one, off</td><td>1.2k/s</td><td>587/s</td><td>1.6k/s</td><td>1.5k/s</td><td>2.0k/s</td><td><strong>2.3k/s</strong></td><td>1.4k/s</td><td>1.5k/s</td><td>1.5k/s</td></tr>
<tr><td>insert one, returning</td><td>-</td><td>604/s</td><td>-</td><td>1.4k/s</td><td>-</td><td>-</td><td>1.4k/s</td><td>1.4k/s</td><td><strong>1.4k/s</strong></td></tr>
<tr><td>insert one, txn</td><td>505/s</td><td>296/s</td><td>1.1k/s</td><td>680/s</td><td>1.1k/s</td><td><strong>1.2k/s</strong></td><td>1.1k/s</td><td>1.1k/s</td><td>1.1k/s</td></tr>
</tbody>
</table>

=end html

=head3 Own savepoint

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th rowspan="2">Write</th><th rowspan="2">DBIx::Class</th><th rowspan="2">DBIO</th><th rowspan="2">Rose::DB::Object</th><th rowspan="2">DBIx::DataModel</th><th colspan="2">Teng</th><th colspan="3">QuickORM</th></tr>
<tr><th>default</th><th>no ping</th><th>Identity</th><th>Scoped</th><th>Unchecked</th></tr>
</thead>
<tbody>
<tr><td>insert one, off</td><td>1.2k/s</td><td>608/s</td><td>-</td><td>-</td><td>-</td><td>-</td><td>1.7k/s</td><td>1.8k/s</td><td><strong>1.8k/s</strong></td></tr>
<tr><td>insert one, returning</td><td>-</td><td>621/s</td><td>-</td><td>-</td><td>-</td><td>-</td><td>1.6k/s</td><td>1.7k/s</td><td><strong>1.7k/s</strong></td></tr>
<tr><td>insert one, txn</td><td>520/s</td><td>302/s</td><td>-</td><td>-</td><td>-</td><td>-</td><td>1.2k/s</td><td>1.3k/s</td><td><strong>1.3k/s</strong></td></tr>
</tbody>
</table>

=end html

=head3 Reads and writes without read_back

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th rowspan="2">Operation</th><th rowspan="2">DBIx::Class</th><th rowspan="2">DBIO</th><th rowspan="2">Rose::DB::Object</th><th rowspan="2">DBIx::DataModel</th><th colspan="2">Teng</th><th colspan="3">QuickORM</th></tr>
<tr><th>default</th><th>no ping</th><th>Identity</th><th>Scoped</th><th>Unchecked</th></tr>
</thead>
<tbody>
<tr><td>find one by key</td><td>1.1k/s</td><td>686/s</td><td>6.3k/s</td><td>1.5k/s</td><td>3.7k/s</td><td>4.2k/s</td><td>6.6k/s</td><td>7.2k/s</td><td><strong>7.3k/s</strong></td></tr>
<tr><td>fetch all</td><td>89.4k/s</td><td>10.9k/s</td><td>42.1k/s</td><td>8.4k/s</td><td>54.1k/s</td><td>54.2k/s</td><td>95.2k/s</td><td>106.4k/s</td><td><strong>115.4k/s</strong></td></tr>
<tr><td>iterate</td><td>31.5k/s</td><td>8.3k/s</td><td>36.4k/s</td><td>7.8k/s</td><td>38.2k/s</td><td>38.5k/s</td><td>61.6k/s</td><td>65.7k/s</td><td><strong>69.1k/s</strong></td></tr>
<tr><td>follow a key to one row</td><td>918/s</td><td>575/s</td><td><strong>5.9k/s</strong></td><td>1.5k/s</td><td>-</td><td>-</td><td>4.2k/s</td><td>4.5k/s</td><td>4.5k/s</td></tr>
<tr><td>follow a key to one cached row</td><td>924/s</td><td>578/s</td><td>5.9k/s</td><td>1.5k/s</td><td>-</td><td>-</td><td><strong>8.7k/s</strong></td><td>4.4k/s</td><td>4.5k/s</td></tr>
<tr><td>follow a key back to many rows</td><td>870/s</td><td>395/s</td><td>1.3k/s</td><td>559/s</td><td>-</td><td>-</td><td>2.1k/s</td><td>2.3k/s</td><td><strong>2.3k/s</strong></td></tr>
<tr><td>insert many (1000)</td><td>8.0k/s</td><td>6.9k/s</td><td>-</td><td>2.4k/s</td><td>26.0k/s</td><td><strong>26.1k/s</strong></td><td>24.4k/s</td><td>24.3k/s</td><td>24.3k/s</td></tr>
<tr><td>update many (1000)</td><td>113/s</td><td>103/s</td><td>110/s</td><td>116/s</td><td>118/s</td><td><strong>118/s</strong></td><td>115/s</td><td>114/s</td><td>116/s</td></tr>
<tr><td>delete one</td><td>2.4k/s</td><td>1.4k/s</td><td><strong>5.8k/s</strong></td><td>3.5k/s</td><td>3.9k/s</td><td>4.5k/s</td><td>3.8k/s</td><td>4.3k/s</td><td>4.4k/s</td></tr>
<tr><td>delete many (1000)</td><td>40/s</td><td>39/s</td><td>35/s</td><td>38/s</td><td><strong>93/s</strong></td><td>41/s</td><td>37/s</td><td>38/s</td><td>37/s</td></tr>
<tr><td>aggregate</td><td>106/s</td><td>11/s</td><td>-</td><td>71/s</td><td>83/s</td><td>85/s</td><td>149/s</td><td><strong>150/s</strong></td><td>149/s</td></tr>
<tr><td>join</td><td>3.6k/s</td><td>2.1k/s</td><td>16.6k/s</td><td>8.0k/s</td><td>-</td><td>-</td><td>15.9k/s</td><td>18.3k/s</td><td><strong>18.8k/s</strong></td></tr>
<tr><td>read a DateTime</td><td>6.0k/s</td><td>3.7k/s</td><td>6.9k/s</td><td>8.0k/s</td><td><strong>8.2k/s</strong></td><td>8.1k/s</td><td>5.9k/s</td><td>6.0k/s</td><td>6.0k/s</td></tr>
<tr><td>read JSON</td><td>45.4k/s</td><td>9.8k/s</td><td>27.3k/s</td><td>8.0k/s</td><td>48.2k/s</td><td>48.1k/s</td><td>49.9k/s</td><td>53.3k/s</td><td><strong>55.0k/s</strong></td></tr>
<tr><td>fetch users without reading JSON</td><td>89.1k/s</td><td>10.8k/s</td><td>34.2k/s</td><td>8.1k/s</td><td>49.2k/s</td><td>49.1k/s</td><td>92.4k/s</td><td>104.4k/s</td><td><strong>112.9k/s</strong></td></tr>
<tr><td>fetch documents without reading JSON</td><td>38.7k/s</td><td>11.2k/s</td><td>26.1k/s</td><td>3.6k/s</td><td>29.5k/s</td><td>29.5k/s</td><td>37.3k/s</td><td>38.7k/s</td><td><strong>40.2k/s</strong></td></tr>
<tr><td>fetch documents and read JSON</td><td>3.6k/s</td><td>3.0k/s</td><td>3.5k/s</td><td>3.6k/s</td><td>3.6k/s</td><td>3.6k/s</td><td><strong>3.9k/s</strong></td><td>3.8k/s</td><td>3.9k/s</td></tr>
<tr><td>count</td><td>1.2k/s</td><td>934/s</td><td>2.5k/s</td><td>2.3k/s</td><td>6.3k/s</td><td>7.8k/s</td><td>7.8k/s</td><td>7.8k/s</td><td><strong>7.9k/s</strong></td></tr>
<tr><td>rebuild in process (not like for like)</td><td>460/s</td><td>308/s</td><td>1.1k/s</td><td>758/s</td><td>1.4k/s</td><td><strong>1.5k/s</strong></td><td>293/s</td><td>296/s</td><td>296/s</td></tr>
</tbody>
</table>

=end html

=head2 MySQL 8.4

=head3 Autocommit

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th rowspan="2">Write</th><th rowspan="2">DBIx::Class</th><th rowspan="2">DBIO</th><th rowspan="2">Rose::DB::Object</th><th rowspan="2">DBIx::DataModel</th><th colspan="2">Teng</th><th colspan="3">QuickORM</th></tr>
<tr><th>default</th><th>no ping</th><th>Identity</th><th>Scoped</th><th>Unchecked</th></tr>
</thead>
<tbody>
<tr><td>insert one, off</td><td>1.4k/s</td><td>729/s</td><td>2.1k/s</td><td>2.0k/s</td><td>2.8k/s</td><td><strong>3.1k/s</strong></td><td>2.8k/s</td><td>2.9k/s</td><td>2.9k/s</td></tr>
<tr><td>insert one, txn</td><td>488/s</td><td>304/s</td><td>1.0k/s</td><td>652/s</td><td>1.0k/s</td><td>1.1k/s</td><td>1.3k/s</td><td>1.3k/s</td><td><strong>1.4k/s</strong></td></tr>
<tr><td>update one, off</td><td>1.7k/s</td><td>789/s</td><td><strong>3.6k/s</strong></td><td>2.2k/s</td><td>2.8k/s</td><td>3.1k/s</td><td>2.5k/s</td><td>2.6k/s</td><td>2.7k/s</td></tr>
<tr><td>update one, txn</td><td>509/s</td><td>310/s</td><td><strong>1.3k/s</strong></td><td>664/s</td><td>997/s</td><td>1.1k/s</td><td>1.2k/s</td><td>1.3k/s</td><td>1.3k/s</td></tr>
</tbody>
</table>

=end html

=head3 In TXN

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th rowspan="2">Write</th><th rowspan="2">DBIx::Class</th><th rowspan="2">DBIO</th><th rowspan="2">Rose::DB::Object</th><th rowspan="2">DBIx::DataModel</th><th colspan="2">Teng</th><th colspan="3">QuickORM</th></tr>
<tr><th>default</th><th>no ping</th><th>Identity</th><th>Scoped</th><th>Unchecked</th></tr>
</thead>
<tbody>
<tr><td>insert one, off</td><td>1.8k/s</td><td>812/s</td><td>2.5k/s</td><td>2.3k/s</td><td>3.3k/s</td><td><strong>3.8k/s</strong></td><td>3.2k/s</td><td>3.4k/s</td><td>3.4k/s</td></tr>
<tr><td>insert one, txn</td><td>602/s</td><td>347/s</td><td>1.6k/s</td><td>832/s</td><td>1.5k/s</td><td>1.7k/s</td><td>2.0k/s</td><td><strong>2.1k/s</strong></td><td>2.1k/s</td></tr>
<tr><td>update one, off</td><td>2.4k/s</td><td>884/s</td><td><strong>4.6k/s</strong></td><td>2.5k/s</td><td>3.4k/s</td><td>3.9k/s</td><td>3.0k/s</td><td>3.2k/s</td><td>3.3k/s</td></tr>
<tr><td>update one, txn</td><td>641/s</td><td>357/s</td><td><strong>2.3k/s</strong></td><td>860/s</td><td>1.5k/s</td><td>1.7k/s</td><td>1.9k/s</td><td>2.0k/s</td><td>2.0k/s</td></tr>
</tbody>
</table>

=end html

=head3 Own TXN

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th rowspan="2">Write</th><th rowspan="2">DBIx::Class</th><th rowspan="2">DBIO</th><th rowspan="2">Rose::DB::Object</th><th rowspan="2">DBIx::DataModel</th><th colspan="2">Teng</th><th colspan="3">QuickORM</th></tr>
<tr><th>default</th><th>no ping</th><th>Identity</th><th>Scoped</th><th>Unchecked</th></tr>
</thead>
<tbody>
<tr><td>insert one, off</td><td>1.1k/s</td><td>615/s</td><td>1.4k/s</td><td>1.3k/s</td><td>1.7k/s</td><td><strong>1.9k/s</strong></td><td>1.3k/s</td><td>1.4k/s</td><td>1.4k/s</td></tr>
<tr><td>insert one, txn</td><td>480/s</td><td>304/s</td><td>1.0k/s</td><td>651/s</td><td>1.0k/s</td><td><strong>1.1k/s</strong></td><td>1.1k/s</td><td>1.1k/s</td><td>1.1k/s</td></tr>
</tbody>
</table>

=end html

=head3 Own savepoint

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th rowspan="2">Write</th><th rowspan="2">DBIx::Class</th><th rowspan="2">DBIO</th><th rowspan="2">Rose::DB::Object</th><th rowspan="2">DBIx::DataModel</th><th colspan="2">Teng</th><th colspan="3">QuickORM</th></tr>
<tr><th>default</th><th>no ping</th><th>Identity</th><th>Scoped</th><th>Unchecked</th></tr>
</thead>
<tbody>
<tr><td>insert one, off</td><td>1.2k/s</td><td>660/s</td><td>-</td><td>-</td><td>-</td><td>-</td><td>1.7k/s</td><td>1.7k/s</td><td><strong>1.8k/s</strong></td></tr>
<tr><td>insert one, txn</td><td>511/s</td><td>316/s</td><td>-</td><td>-</td><td>-</td><td>-</td><td>1.3k/s</td><td>1.3k/s</td><td><strong>1.3k/s</strong></td></tr>
</tbody>
</table>

=end html

=head3 Reads and writes without read_back

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th rowspan="2">Operation</th><th rowspan="2">DBIx::Class</th><th rowspan="2">DBIO</th><th rowspan="2">Rose::DB::Object</th><th rowspan="2">DBIx::DataModel</th><th colspan="2">Teng</th><th colspan="3">QuickORM</th></tr>
<tr><th>default</th><th>no ping</th><th>Identity</th><th>Scoped</th><th>Unchecked</th></tr>
</thead>
<tbody>
<tr><td>find one by key</td><td>1.1k/s</td><td>656/s</td><td>4.4k/s</td><td>1.4k/s</td><td>2.9k/s</td><td>3.3k/s</td><td>4.5k/s</td><td>4.9k/s</td><td><strong>4.9k/s</strong></td></tr>
<tr><td>fetch all</td><td>80.2k/s</td><td>10.7k/s</td><td>39.7k/s</td><td>8.3k/s</td><td>50.5k/s</td><td>50.5k/s</td><td>84.7k/s</td><td>94.2k/s</td><td><strong>100.2k/s</strong></td></tr>
<tr><td>iterate</td><td>30.4k/s</td><td>8.2k/s</td><td>34.5k/s</td><td>7.7k/s</td><td>36.6k/s</td><td>37.1k/s</td><td>57.0k/s</td><td>60.7k/s</td><td><strong>64.0k/s</strong></td></tr>
<tr><td>follow a key to one row</td><td>862/s</td><td>557/s</td><td><strong>4.2k/s</strong></td><td>1.3k/s</td><td>-</td><td>-</td><td>3.3k/s</td><td>3.4k/s</td><td>3.4k/s</td></tr>
<tr><td>follow a key to one cached row</td><td>866/s</td><td>559/s</td><td>4.2k/s</td><td>1.3k/s</td><td>-</td><td>-</td><td><strong>8.6k/s</strong></td><td>3.4k/s</td><td>3.4k/s</td></tr>
<tr><td>follow a key back to many rows</td><td>791/s</td><td>382/s</td><td>1.1k/s</td><td>525/s</td><td>-</td><td>-</td><td>1.7k/s</td><td>1.8k/s</td><td><strong>1.8k/s</strong></td></tr>
<tr><td>insert many (1000)</td><td>7.5k/s</td><td>6.6k/s</td><td>-</td><td>2.1k/s</td><td>24.2k/s</td><td><strong>24.4k/s</strong></td><td>22.5k/s</td><td>22.7k/s</td><td>22.7k/s</td></tr>
<tr><td>update many (1000)</td><td>65/s</td><td>62/s</td><td>64/s</td><td>65/s</td><td><strong>67/s</strong></td><td>66/s</td><td>65/s</td><td>65/s</td><td>64/s</td></tr>
<tr><td>delete one</td><td>2.2k/s</td><td>1.3k/s</td><td><strong>4.6k/s</strong></td><td>3.0k/s</td><td>3.3k/s</td><td>3.7k/s</td><td>3.2k/s</td><td>3.5k/s</td><td>3.6k/s</td></tr>
<tr><td>delete many (1000)</td><td>85/s</td><td>82/s</td><td>87/s</td><td>88/s</td><td><strong>89/s</strong></td><td>88/s</td><td>86/s</td><td>82/s</td><td>83/s</td></tr>
<tr><td>aggregate</td><td>30/s</td><td>9/s</td><td>-</td><td>26/s</td><td>28/s</td><td>28/s</td><td><strong>33/s</strong></td><td>32/s</td><td>31/s</td></tr>
<tr><td>join</td><td>3.6k/s</td><td>2.1k/s</td><td>15.8k/s</td><td>7.7k/s</td><td>-</td><td>-</td><td>15.0k/s</td><td>16.8k/s</td><td><strong>17.3k/s</strong></td></tr>
<tr><td>read a DateTime</td><td>6.0k/s</td><td>3.7k/s</td><td>6.7k/s</td><td>7.9k/s</td><td><strong>8.0k/s</strong></td><td>8.0k/s</td><td>5.8k/s</td><td>5.8k/s</td><td>5.8k/s</td></tr>
<tr><td>read JSON</td><td>41.7k/s</td><td>9.6k/s</td><td>25.8k/s</td><td>7.9k/s</td><td>44.0k/s</td><td>43.9k/s</td><td>42.2k/s</td><td>44.0k/s</td><td><strong>45.9k/s</strong></td></tr>
<tr><td>fetch users without reading JSON</td><td>75.6k/s</td><td>10.6k/s</td><td>32.3k/s</td><td>8.0k/s</td><td>44.5k/s</td><td>45.2k/s</td><td>69.3k/s</td><td>76.0k/s</td><td><strong>80.0k/s</strong></td></tr>
<tr><td>fetch documents without reading JSON</td><td><strong>5.8k/s</strong></td><td>4.3k/s</td><td>5.4k/s</td><td>2.4k/s</td><td>5.5k/s</td><td>5.6k/s</td><td>5.7k/s</td><td>5.7k/s</td><td>5.7k/s</td></tr>
<tr><td>fetch documents and read JSON</td><td>2.4k/s</td><td>2.0k/s</td><td>2.3k/s</td><td>2.4k/s</td><td>2.3k/s</td><td>2.3k/s</td><td>2.4k/s</td><td>2.4k/s</td><td><strong>2.4k/s</strong></td></tr>
<tr><td>count</td><td>303/s</td><td>281/s</td><td>346/s</td><td>340/s</td><td>375/s</td><td><strong>381/s</strong></td><td>379/s</td><td>381/s</td><td>381/s</td></tr>
<tr><td>rebuild in process (not like for like)</td><td>422/s</td><td>291/s</td><td>938/s</td><td>676/s</td><td>1.1k/s</td><td><strong>1.2k/s</strong></td><td>284/s</td><td>287/s</td><td>287/s</td></tr>
</tbody>
</table>

=end html

=head2 PostgreSQL 18

=head3 Autocommit

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th rowspan="2">Write</th><th rowspan="2">DBIx::Class</th><th rowspan="2">DBIO</th><th rowspan="2">Rose::DB::Object</th><th rowspan="2">DBIx::DataModel</th><th colspan="2">Teng</th><th colspan="3">QuickORM</th></tr>
<tr><th>default</th><th>no ping</th><th>Identity</th><th>Scoped</th><th>Unchecked</th></tr>
</thead>
<tbody>
<tr><td>insert one, off</td><td>1.4k/s</td><td>694/s</td><td>1.6k/s</td><td>1.8k/s</td><td>1.9k/s</td><td>2.3k/s</td><td>3.1k/s</td><td>3.1k/s</td><td><strong>3.1k/s</strong></td></tr>
<tr><td>insert one, returning</td><td>1.5k/s</td><td>717/s</td><td>-</td><td>1.7k/s</td><td>-</td><td>-</td><td>2.9k/s</td><td><strong>3.0k/s</strong></td><td>3.0k/s</td></tr>
<tr><td>insert one, txn</td><td>527/s</td><td>314/s</td><td>1.1k/s</td><td>636/s</td><td>866/s</td><td>1.0k/s</td><td>1.5k/s</td><td><strong>1.5k/s</strong></td><td>1.5k/s</td></tr>
<tr><td>update one, off</td><td>2.3k/s</td><td>881/s</td><td><strong>5.2k/s</strong></td><td>2.2k/s</td><td>2.7k/s</td><td>3.2k/s</td><td>3.1k/s</td><td>3.3k/s</td><td>3.4k/s</td></tr>
<tr><td>update one, returning</td><td>-</td><td>-</td><td>-</td><td>-</td><td>-</td><td>-</td><td>2.7k/s</td><td>2.9k/s</td><td><strong>3.0k/s</strong></td></tr>
<tr><td>update one, txn</td><td>603/s</td><td>344/s</td><td><strong>2.0k/s</strong></td><td>685/s</td><td>1.0k/s</td><td>1.2k/s</td><td>1.5k/s</td><td>1.6k/s</td><td>1.6k/s</td></tr>
</tbody>
</table>

=end html

=head3 In TXN

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th rowspan="2">Write</th><th rowspan="2">DBIx::Class</th><th rowspan="2">DBIO</th><th rowspan="2">Rose::DB::Object</th><th rowspan="2">DBIx::DataModel</th><th colspan="2">Teng</th><th colspan="3">QuickORM</th></tr>
<tr><th>default</th><th>no ping</th><th>Identity</th><th>Scoped</th><th>Unchecked</th></tr>
</thead>
<tbody>
<tr><td>insert one, off</td><td>1.6k/s</td><td>753/s</td><td>1.7k/s</td><td>1.8k/s</td><td>2.0k/s</td><td>2.5k/s</td><td>3.0k/s</td><td>3.1k/s</td><td><strong>3.2k/s</strong></td></tr>
<tr><td>insert one, returning</td><td>1.7k/s</td><td>774/s</td><td>-</td><td>1.8k/s</td><td>-</td><td>-</td><td>2.9k/s</td><td>3.1k/s</td><td><strong>3.1k/s</strong></td></tr>
<tr><td>insert one, txn</td><td>594/s</td><td>345/s</td><td>1.3k/s</td><td>727/s</td><td>1.0k/s</td><td>1.2k/s</td><td>2.1k/s</td><td>2.2k/s</td><td><strong>2.2k/s</strong></td></tr>
<tr><td>update one, off</td><td>3.0k/s</td><td>953/s</td><td><strong>5.8k/s</strong></td><td>2.3k/s</td><td>3.0k/s</td><td>3.3k/s</td><td>3.4k/s</td><td>3.5k/s</td><td>3.7k/s</td></tr>
<tr><td>update one, returning</td><td>-</td><td>-</td><td>-</td><td>-</td><td>-</td><td>-</td><td>2.9k/s</td><td>3.1k/s</td><td><strong>3.2k/s</strong></td></tr>
<tr><td>update one, txn</td><td>714/s</td><td>379/s</td><td><strong>2.9k/s</strong></td><td>787/s</td><td>1.3k/s</td><td>1.4k/s</td><td>2.2k/s</td><td>2.3k/s</td><td>2.4k/s</td></tr>
</tbody>
</table>

=end html

=head3 Own TXN

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th rowspan="2">Write</th><th rowspan="2">DBIx::Class</th><th rowspan="2">DBIO</th><th rowspan="2">Rose::DB::Object</th><th rowspan="2">DBIx::DataModel</th><th colspan="2">Teng</th><th colspan="3">QuickORM</th></tr>
<tr><th>default</th><th>no ping</th><th>Identity</th><th>Scoped</th><th>Unchecked</th></tr>
</thead>
<tbody>
<tr><td>insert one, off</td><td>1.2k/s</td><td>627/s</td><td>1.3k/s</td><td>1.4k/s</td><td>1.5k/s</td><td><strong>1.9k/s</strong></td><td>1.6k/s</td><td>1.6k/s</td><td>1.6k/s</td></tr>
<tr><td>insert one, returning</td><td>1.2k/s</td><td>645/s</td><td>-</td><td>1.3k/s</td><td>-</td><td>-</td><td>1.5k/s</td><td>1.6k/s</td><td><strong>1.6k/s</strong></td></tr>
<tr><td>insert one, txn</td><td>519/s</td><td>317/s</td><td>1.1k/s</td><td>633/s</td><td>862/s</td><td>1.0k/s</td><td>1.3k/s</td><td>1.3k/s</td><td><strong>1.3k/s</strong></td></tr>
</tbody>
</table>

=end html

=head3 Own savepoint

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th rowspan="2">Write</th><th rowspan="2">DBIx::Class</th><th rowspan="2">DBIO</th><th rowspan="2">Rose::DB::Object</th><th rowspan="2">DBIx::DataModel</th><th colspan="2">Teng</th><th colspan="3">QuickORM</th></tr>
<tr><th>default</th><th>no ping</th><th>Identity</th><th>Scoped</th><th>Unchecked</th></tr>
</thead>
<tbody>
<tr><td>insert one, off</td><td>1.1k/s</td><td>616/s</td><td>-</td><td>-</td><td>-</td><td>-</td><td>1.6k/s</td><td><strong>1.7k/s</strong></td><td>1.7k/s</td></tr>
<tr><td>insert one, returning</td><td>1.2k/s</td><td>633/s</td><td>-</td><td>-</td><td>-</td><td>-</td><td>1.6k/s</td><td><strong>1.7k/s</strong></td><td>1.7k/s</td></tr>
<tr><td>insert one, txn</td><td>520/s</td><td>313/s</td><td>-</td><td>-</td><td>-</td><td>-</td><td>1.3k/s</td><td>1.4k/s</td><td><strong>1.4k/s</strong></td></tr>
</tbody>
</table>

=end html

=head3 Reads and writes without read_back

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th rowspan="2">Operation</th><th rowspan="2">DBIx::Class</th><th rowspan="2">DBIO</th><th rowspan="2">Rose::DB::Object</th><th rowspan="2">DBIx::DataModel</th><th colspan="2">Teng</th><th colspan="3">QuickORM</th></tr>
<tr><th>default</th><th>no ping</th><th>Identity</th><th>Scoped</th><th>Unchecked</th></tr>
</thead>
<tbody>
<tr><td>find one by key</td><td>1.1k/s</td><td>695/s</td><td>5.6k/s</td><td>1.3k/s</td><td>2.4k/s</td><td>2.8k/s</td><td>5.8k/s</td><td>6.3k/s</td><td><strong>6.4k/s</strong></td></tr>
<tr><td>fetch all</td><td>81.1k/s</td><td>10.7k/s</td><td>40.1k/s</td><td>7.7k/s</td><td>50.1k/s</td><td>49.7k/s</td><td>86.0k/s</td><td>94.8k/s</td><td><strong>102.1k/s</strong></td></tr>
<tr><td>iterate</td><td>30.8k/s</td><td>8.2k/s</td><td>34.3k/s</td><td>7.2k/s</td><td>41.0k/s</td><td>41.4k/s</td><td>57.2k/s</td><td>60.8k/s</td><td><strong>64.0k/s</strong></td></tr>
<tr><td>follow a key to one row</td><td>919/s</td><td>587/s</td><td><strong>5.3k/s</strong></td><td>1.2k/s</td><td>-</td><td>-</td><td>3.8k/s</td><td>4.0k/s</td><td>4.1k/s</td></tr>
<tr><td>follow a key to one cached row</td><td>916/s</td><td>588/s</td><td>5.3k/s</td><td>1.2k/s</td><td>-</td><td>-</td><td><strong>8.4k/s</strong></td><td>4.0k/s</td><td>4.0k/s</td></tr>
<tr><td>follow a key back to many rows</td><td>854/s</td><td>397/s</td><td>1.1k/s</td><td>491/s</td><td>-</td><td>-</td><td>1.9k/s</td><td>2.1k/s</td><td><strong>2.1k/s</strong></td></tr>
<tr><td>insert many (1000)</td><td>7.9k/s</td><td>7.3k/s</td><td>-</td><td>1.9k/s</td><td>15.8k/s</td><td><strong>15.9k/s</strong></td><td>15.8k/s</td><td>15.7k/s</td><td>15.8k/s</td></tr>
<tr><td>update many (1000)</td><td>80/s</td><td>50/s</td><td>79/s</td><td>82/s</td><td><strong>83/s</strong></td><td>53/s</td><td>52/s</td><td>52/s</td><td>52/s</td></tr>
<tr><td>delete one</td><td>3.1k/s</td><td>1.5k/s</td><td><strong>7.9k/s</strong></td><td>3.2k/s</td><td>3.4k/s</td><td>4.1k/s</td><td>4.5k/s</td><td>5.3k/s</td><td>5.4k/s</td></tr>
<tr><td>delete many (1000)</td><td>447/s</td><td>372/s</td><td>450/s</td><td>507/s</td><td>541/s</td><td><strong>575/s</strong></td><td>482/s</td><td>473/s</td><td>480/s</td></tr>
<tr><td>aggregate</td><td>59/s</td><td>10/s</td><td>-</td><td>48/s</td><td>50/s</td><td>50/s</td><td><strong>71/s</strong></td><td>71/s</td><td>71/s</td></tr>
<tr><td>join</td><td>3.5k/s</td><td>2.1k/s</td><td>15.4k/s</td><td>7.1k/s</td><td>-</td><td>-</td><td>14.0k/s</td><td>16.2k/s</td><td><strong>16.6k/s</strong></td></tr>
<tr><td>read a DateTime</td><td>6.0k/s</td><td>3.7k/s</td><td>6.0k/s</td><td>7.4k/s</td><td><strong>7.4k/s</strong></td><td>7.4k/s</td><td>5.9k/s</td><td>5.9k/s</td><td>5.9k/s</td></tr>
<tr><td>read JSON</td><td>43.2k/s</td><td>9.6k/s</td><td>25.9k/s</td><td>7.4k/s</td><td>43.5k/s</td><td>44.3k/s</td><td>47.4k/s</td><td>49.9k/s</td><td><strong>51.4k/s</strong></td></tr>
<tr><td>fetch users without reading JSON</td><td>79.6k/s</td><td>10.7k/s</td><td>32.0k/s</td><td>7.5k/s</td><td>44.8k/s</td><td>44.9k/s</td><td>83.4k/s</td><td>91.8k/s</td><td><strong>98.9k/s</strong></td></tr>
<tr><td>fetch documents without reading JSON</td><td>37.5k/s</td><td>11.2k/s</td><td>22.7k/s</td><td>3.7k/s</td><td>28.8k/s</td><td>28.8k/s</td><td>39.1k/s</td><td>40.6k/s</td><td><strong>42.0k/s</strong></td></tr>
<tr><td>fetch documents and read JSON</td><td>3.6k/s</td><td>2.9k/s</td><td>3.5k/s</td><td>3.6k/s</td><td>3.6k/s</td><td>3.6k/s</td><td>3.8k/s</td><td>3.9k/s</td><td><strong>3.9k/s</strong></td></tr>
<tr><td>count</td><td>335/s</td><td>311/s</td><td>385/s</td><td>379/s</td><td>420/s</td><td>429/s</td><td>435/s</td><td>435/s</td><td><strong>435/s</strong></td></tr>
<tr><td>rebuild in process (not like for like)</td><td>163/s</td><td>138/s</td><td><strong>209/s</strong></td><td>187/s</td><td>202/s</td><td>204/s</td><td>128/s</td><td>128/s</td><td>127/s</td></tr>
</tbody>
</table>

=end html

=head2 SQLite

=head3 Autocommit

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th rowspan="2">Write</th><th rowspan="2">DBIx::Class</th><th rowspan="2">DBIO</th><th rowspan="2">Rose::DB::Object</th><th rowspan="2">DBIx::DataModel</th><th colspan="2">Teng</th><th colspan="3">QuickORM</th></tr>
<tr><th>default</th><th>no ping</th><th>Identity</th><th>Scoped</th><th>Unchecked</th></tr>
</thead>
<tbody>
<tr><td>insert one, off</td><td>1.5k/s</td><td>662/s</td><td>2.2k/s</td><td>2.1k/s</td><td>3.2k/s</td><td><strong>3.4k/s</strong></td><td>2.9k/s</td><td>3.0k/s</td><td>3.0k/s</td></tr>
<tr><td>insert one, returning</td><td>-</td><td>685/s</td><td>-</td><td>1.9k/s</td><td>-</td><td>-</td><td>2.8k/s</td><td><strong>2.9k/s</strong></td><td>2.9k/s</td></tr>
<tr><td>insert one, txn</td><td>583/s</td><td>321/s</td><td>1.6k/s</td><td>785/s</td><td>1.6k/s</td><td>1.6k/s</td><td>1.9k/s</td><td><strong>2.0k/s</strong></td><td>2.0k/s</td></tr>
<tr><td>update one, off</td><td>2.1k/s</td><td>832/s</td><td><strong>5.0k/s</strong></td><td>2.5k/s</td><td>3.8k/s</td><td>3.9k/s</td><td>3.0k/s</td><td>3.3k/s</td><td>3.4k/s</td></tr>
<tr><td>update one, returning</td><td>-</td><td>-</td><td>-</td><td>-</td><td>-</td><td>-</td><td>2.6k/s</td><td>2.8k/s</td><td><strong>2.8k/s</strong></td></tr>
<tr><td>update one, txn</td><td>640/s</td><td>351/s</td><td><strong>2.7k/s</strong></td><td>836/s</td><td>1.7k/s</td><td>1.7k/s</td><td>1.9k/s</td><td>2.0k/s</td><td>2.1k/s</td></tr>
</tbody>
</table>

=end html

=head3 In TXN

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th rowspan="2">Write</th><th rowspan="2">DBIx::Class</th><th rowspan="2">DBIO</th><th rowspan="2">Rose::DB::Object</th><th rowspan="2">DBIx::DataModel</th><th colspan="2">Teng</th><th colspan="3">QuickORM</th></tr>
<tr><th>default</th><th>no ping</th><th>Identity</th><th>Scoped</th><th>Unchecked</th></tr>
</thead>
<tbody>
<tr><td>insert one, off</td><td>2.2k/s</td><td>780/s</td><td>3.2k/s</td><td>2.9k/s</td><td>5.3k/s</td><td><strong>5.7k/s</strong></td><td>4.4k/s</td><td>4.6k/s</td><td>4.8k/s</td></tr>
<tr><td>insert one, returning</td><td>-</td><td>813/s</td><td>-</td><td>2.5k/s</td><td>-</td><td>-</td><td>4.3k/s</td><td>4.5k/s</td><td><strong>4.6k/s</strong></td></tr>
<tr><td>insert one, txn</td><td>701/s</td><td>359/s</td><td>2.4k/s</td><td>966/s</td><td>2.3k/s</td><td>2.4k/s</td><td>3.4k/s</td><td>3.6k/s</td><td><strong>3.7k/s</strong></td></tr>
<tr><td>update one, off</td><td>3.7k/s</td><td>1.0k/s</td><td><strong>11.4k/s</strong></td><td>3.6k/s</td><td>6.6k/s</td><td>7.0k/s</td><td>4.8k/s</td><td>5.2k/s</td><td>5.4k/s</td></tr>
<tr><td>update one, returning</td><td>-</td><td>-</td><td>-</td><td>-</td><td>-</td><td>-</td><td>3.9k/s</td><td>4.2k/s</td><td><strong>4.4k/s</strong></td></tr>
<tr><td>update one, txn</td><td>789/s</td><td>392/s</td><td><strong>5.8k/s</strong></td><td>1.0k/s</td><td>2.5k/s</td><td>2.7k/s</td><td>3.6k/s</td><td>3.9k/s</td><td>4.1k/s</td></tr>
</tbody>
</table>

=end html

=head3 Own TXN

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th rowspan="2">Write</th><th rowspan="2">DBIx::Class</th><th rowspan="2">DBIO</th><th rowspan="2">Rose::DB::Object</th><th rowspan="2">DBIx::DataModel</th><th colspan="2">Teng</th><th colspan="3">QuickORM</th></tr>
<tr><th>default</th><th>no ping</th><th>Identity</th><th>Scoped</th><th>Unchecked</th></tr>
</thead>
<tbody>
<tr><td>insert one, off</td><td>1.3k/s</td><td>625/s</td><td>1.9k/s</td><td>1.8k/s</td><td>2.7k/s</td><td><strong>2.9k/s</strong></td><td>1.8k/s</td><td>1.9k/s</td><td>1.9k/s</td></tr>
<tr><td>insert one, returning</td><td>-</td><td>644/s</td><td>-</td><td>1.6k/s</td><td>-</td><td>-</td><td>1.8k/s</td><td>1.8k/s</td><td><strong>1.9k/s</strong></td></tr>
<tr><td>insert one, txn</td><td>574/s</td><td>320/s</td><td>1.6k/s</td><td>786/s</td><td>1.6k/s</td><td>1.7k/s</td><td>1.6k/s</td><td>1.7k/s</td><td><strong>1.7k/s</strong></td></tr>
</tbody>
</table>

=end html

=head3 Own savepoint

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th rowspan="2">Write</th><th rowspan="2">DBIx::Class</th><th rowspan="2">DBIO</th><th rowspan="2">Rose::DB::Object</th><th rowspan="2">DBIx::DataModel</th><th colspan="2">Teng</th><th colspan="3">QuickORM</th></tr>
<tr><th>default</th><th>no ping</th><th>Identity</th><th>Scoped</th><th>Unchecked</th></tr>
</thead>
<tbody>
<tr><td>insert one, off</td><td>1.3k/s</td><td>617/s</td><td>-</td><td>-</td><td>-</td><td>-</td><td>2.4k/s</td><td>2.6k/s</td><td><strong>2.7k/s</strong></td></tr>
<tr><td>insert one, returning</td><td>-</td><td>634/s</td><td>-</td><td>-</td><td>-</td><td>-</td><td>2.4k/s</td><td>2.6k/s</td><td><strong>2.6k/s</strong></td></tr>
<tr><td>insert one, txn</td><td>569/s</td><td>319/s</td><td>-</td><td>-</td><td>-</td><td>-</td><td>2.1k/s</td><td>2.2k/s</td><td><strong>2.3k/s</strong></td></tr>
</tbody>
</table>

=end html

=head3 Reads and writes without read_back

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th rowspan="2">Operation</th><th rowspan="2">DBIx::Class</th><th rowspan="2">DBIO</th><th rowspan="2">Rose::DB::Object</th><th rowspan="2">DBIx::DataModel</th><th colspan="2">Teng</th><th colspan="3">QuickORM</th></tr>
<tr><th>default</th><th>no ping</th><th>Identity</th><th>Scoped</th><th>Unchecked</th></tr>
</thead>
<tbody>
<tr><td>find one by key</td><td>1.2k/s</td><td>699/s</td><td>7.9k/s</td><td>1.5k/s</td><td>4.3k/s</td><td>4.4k/s</td><td>8.4k/s</td><td>9.5k/s</td><td><strong>9.5k/s</strong></td></tr>
<tr><td>fetch all</td><td>84.8k/s</td><td>10.8k/s</td><td>40.0k/s</td><td>7.1k/s</td><td>53.1k/s</td><td>51.8k/s</td><td>89.9k/s</td><td>100.4k/s</td><td><strong>108.2k/s</strong></td></tr>
<tr><td>iterate</td><td>30.4k/s</td><td>8.2k/s</td><td>34.5k/s</td><td>6.7k/s</td><td>39.5k/s</td><td>40.0k/s</td><td>59.6k/s</td><td>63.1k/s</td><td><strong>67.0k/s</strong></td></tr>
<tr><td>follow a key to one row</td><td>935/s</td><td>585/s</td><td><strong>7.3k/s</strong></td><td>1.4k/s</td><td>-</td><td>-</td><td>4.8k/s</td><td>5.2k/s</td><td>5.2k/s</td></tr>
<tr><td>follow a key to one cached row</td><td>938/s</td><td>588/s</td><td>7.4k/s</td><td>1.4k/s</td><td>-</td><td>-</td><td><strong>8.4k/s</strong></td><td>5.2k/s</td><td>5.2k/s</td></tr>
<tr><td>follow a key back to many rows</td><td>885/s</td><td>399/s</td><td>1.3k/s</td><td>492/s</td><td>-</td><td>-</td><td>2.2k/s</td><td>2.4k/s</td><td><strong>2.4k/s</strong></td></tr>
<tr><td>insert many (1000)</td><td>35.2k/s</td><td>25.2k/s</td><td>-</td><td>2.3k/s</td><td>5.9k/s</td><td>6.2k/s</td><td>36.4k/s</td><td><strong>36.6k/s</strong></td><td>36.5k/s</td></tr>
<tr><td>update many (1000)</td><td>639/s</td><td>454/s</td><td>548/s</td><td>709/s</td><td>841/s</td><td><strong>848/s</strong></td><td>697/s</td><td>697/s</td><td>697/s</td></tr>
<tr><td>delete one</td><td>2.6k/s</td><td>1.4k/s</td><td><strong>6.4k/s</strong></td><td>3.5k/s</td><td>4.5k/s</td><td>4.7k/s</td><td>4.0k/s</td><td>4.5k/s</td><td>4.6k/s</td></tr>
<tr><td>delete many (1000)</td><td>373/s</td><td>319/s</td><td>379/s</td><td>411/s</td><td>438/s</td><td><strong>440/s</strong></td><td>394/s</td><td>394/s</td><td>394/s</td></tr>
<tr><td>aggregate</td><td>68/s</td><td>11/s</td><td>-</td><td>52/s</td><td>57/s</td><td>58/s</td><td>84/s</td><td>85/s</td><td><strong>85/s</strong></td></tr>
<tr><td>join</td><td>3.5k/s</td><td>2.0k/s</td><td>15.5k/s</td><td>6.6k/s</td><td>-</td><td>-</td><td>14.2k/s</td><td>16.4k/s</td><td><strong>16.9k/s</strong></td></tr>
<tr><td>read a DateTime</td><td>5.6k/s</td><td>3.6k/s</td><td><strong>7.5k/s</strong></td><td>6.8k/s</td><td>6.8k/s</td><td>7.0k/s</td><td>5.8k/s</td><td>5.9k/s</td><td>5.9k/s</td></tr>
<tr><td>read JSON</td><td>43.4k/s</td><td>9.6k/s</td><td>26.1k/s</td><td>6.8k/s</td><td>45.6k/s</td><td>45.4k/s</td><td>47.4k/s</td><td>50.8k/s</td><td><strong>52.7k/s</strong></td></tr>
<tr><td>fetch users without reading JSON</td><td>81.2k/s</td><td>10.6k/s</td><td>32.5k/s</td><td>6.8k/s</td><td>46.2k/s</td><td>46.6k/s</td><td>84.3k/s</td><td>94.1k/s</td><td><strong>101.1k/s</strong></td></tr>
<tr><td>fetch documents without reading JSON</td><td>64.5k/s</td><td>12.7k/s</td><td>34.6k/s</td><td>3.8k/s</td><td>41.2k/s</td><td>41.3k/s</td><td>64.1k/s</td><td>69.2k/s</td><td><strong>72.9k/s</strong></td></tr>
<tr><td>fetch documents and read JSON</td><td>3.7k/s</td><td>3.1k/s</td><td>3.5k/s</td><td>3.7k/s</td><td>3.6k/s</td><td>3.7k/s</td><td>4.0k/s</td><td><strong>4.0k/s</strong></td><td>4.0k/s</td></tr>
<tr><td>count</td><td>1.3k/s</td><td>981/s</td><td>2.6k/s</td><td>2.3k/s</td><td>7.8k/s</td><td>8.4k/s</td><td><strong>9.4k/s</strong></td><td>9.4k/s</td><td>9.3k/s</td></tr>
<tr><td>rebuild in process (not like for like)</td><td>520/s</td><td>357/s</td><td><strong>1.3k/s</strong></td><td>835/s</td><td>1.3k/s</td><td>1.3k/s</td><td>458/s</td><td>463/s</td><td>461/s</td></tr>
</tbody>
</table>

=end html

=for comment generated end orms-local

=head1 DATABASES ON LOCALHOST

These tables show QuickORM with C<Identity> on each database. A C<-> means the
database does not have C<RETURNING> for that write.

=for comment generated begin databases

=head2 Autocommit

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th>Write</th><th>MariaDB 12.3</th><th>MySQL 8.4</th><th>PostgreSQL 18</th><th>SQLite</th></tr>
</thead>
<tbody>
<tr><td>insert one, off</td><td>3.0k/s</td><td>2.8k/s</td><td><strong>3.1k/s</strong></td><td>2.9k/s</td></tr>
<tr><td>insert one, returning</td><td>2.8k/s</td><td>-</td><td><strong>2.9k/s</strong></td><td>2.8k/s</td></tr>
<tr><td>insert one, txn</td><td>1.4k/s</td><td>1.3k/s</td><td>1.5k/s</td><td><strong>1.9k/s</strong></td></tr>
<tr><td>update one, off</td><td>2.9k/s</td><td>2.5k/s</td><td><strong>3.1k/s</strong></td><td>3.0k/s</td></tr>
<tr><td>update one, returning</td><td>-</td><td>-</td><td><strong>2.7k/s</strong></td><td>2.6k/s</td></tr>
<tr><td>update one, txn</td><td>1.4k/s</td><td>1.2k/s</td><td>1.5k/s</td><td><strong>1.9k/s</strong></td></tr>
</tbody>
</table>

=end html

=head2 In TXN

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th>Write</th><th>MariaDB 12.3</th><th>MySQL 8.4</th><th>PostgreSQL 18</th><th>SQLite</th></tr>
</thead>
<tbody>
<tr><td>insert one, off</td><td>3.0k/s</td><td>3.2k/s</td><td>3.0k/s</td><td><strong>4.4k/s</strong></td></tr>
<tr><td>insert one, returning</td><td>2.8k/s</td><td>-</td><td>2.9k/s</td><td><strong>4.3k/s</strong></td></tr>
<tr><td>insert one, txn</td><td>1.9k/s</td><td>2.0k/s</td><td>2.1k/s</td><td><strong>3.4k/s</strong></td></tr>
<tr><td>update one, off</td><td>3.1k/s</td><td>3.0k/s</td><td>3.4k/s</td><td><strong>4.8k/s</strong></td></tr>
<tr><td>update one, returning</td><td>-</td><td>-</td><td>2.9k/s</td><td><strong>3.9k/s</strong></td></tr>
<tr><td>update one, txn</td><td>1.9k/s</td><td>1.9k/s</td><td>2.2k/s</td><td><strong>3.6k/s</strong></td></tr>
</tbody>
</table>

=end html

=head2 Own TXN

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th>Write</th><th>MariaDB 12.3</th><th>MySQL 8.4</th><th>PostgreSQL 18</th><th>SQLite</th></tr>
</thead>
<tbody>
<tr><td>insert one, off</td><td>1.4k/s</td><td>1.3k/s</td><td>1.6k/s</td><td><strong>1.8k/s</strong></td></tr>
<tr><td>insert one, returning</td><td>1.4k/s</td><td>-</td><td>1.5k/s</td><td><strong>1.8k/s</strong></td></tr>
<tr><td>insert one, txn</td><td>1.1k/s</td><td>1.1k/s</td><td>1.3k/s</td><td><strong>1.6k/s</strong></td></tr>
</tbody>
</table>

=end html

=head2 Own savepoint

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th>Write</th><th>MariaDB 12.3</th><th>MySQL 8.4</th><th>PostgreSQL 18</th><th>SQLite</th></tr>
</thead>
<tbody>
<tr><td>insert one, off</td><td>1.7k/s</td><td>1.7k/s</td><td>1.6k/s</td><td><strong>2.4k/s</strong></td></tr>
<tr><td>insert one, returning</td><td>1.6k/s</td><td>-</td><td>1.6k/s</td><td><strong>2.4k/s</strong></td></tr>
<tr><td>insert one, txn</td><td>1.2k/s</td><td>1.3k/s</td><td>1.3k/s</td><td><strong>2.1k/s</strong></td></tr>
</tbody>
</table>

=end html

=head2 Reads and writes without read_back

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th>Operation</th><th>MariaDB 12.3</th><th>MySQL 8.4</th><th>PostgreSQL 18</th><th>SQLite</th></tr>
</thead>
<tbody>
<tr><td>find one by key</td><td>6.6k/s</td><td>4.5k/s</td><td>5.8k/s</td><td><strong>8.4k/s</strong></td></tr>
<tr><td>fetch all</td><td><strong>95.2k/s</strong></td><td>84.7k/s</td><td>86.0k/s</td><td>89.9k/s</td></tr>
<tr><td>iterate</td><td><strong>61.6k/s</strong></td><td>57.0k/s</td><td>57.2k/s</td><td>59.6k/s</td></tr>
<tr><td>follow a key to one row</td><td>4.2k/s</td><td>3.3k/s</td><td>3.8k/s</td><td><strong>4.8k/s</strong></td></tr>
<tr><td>follow a key to one cached row</td><td><strong>8.7k/s</strong></td><td>8.6k/s</td><td>8.4k/s</td><td>8.4k/s</td></tr>
<tr><td>follow a key back to many rows</td><td>2.1k/s</td><td>1.7k/s</td><td>1.9k/s</td><td><strong>2.2k/s</strong></td></tr>
<tr><td>insert many (1000)</td><td>24.4k/s</td><td>22.5k/s</td><td>15.8k/s</td><td><strong>36.4k/s</strong></td></tr>
<tr><td>update many (1000)</td><td>115/s</td><td>65/s</td><td>52/s</td><td><strong>697/s</strong></td></tr>
<tr><td>delete one</td><td>3.8k/s</td><td>3.2k/s</td><td><strong>4.5k/s</strong></td><td>4.0k/s</td></tr>
<tr><td>delete many (1000)</td><td>37/s</td><td>86/s</td><td><strong>482/s</strong></td><td>394/s</td></tr>
<tr><td>aggregate</td><td><strong>149/s</strong></td><td>33/s</td><td>71/s</td><td>84/s</td></tr>
<tr><td>join</td><td><strong>15.9k/s</strong></td><td>15.0k/s</td><td>14.0k/s</td><td>14.2k/s</td></tr>
<tr><td>read a DateTime</td><td><strong>5.9k/s</strong></td><td>5.8k/s</td><td>5.9k/s</td><td>5.8k/s</td></tr>
<tr><td>read JSON</td><td><strong>49.9k/s</strong></td><td>42.2k/s</td><td>47.4k/s</td><td>47.4k/s</td></tr>
<tr><td>fetch users without reading JSON</td><td><strong>92.4k/s</strong></td><td>69.3k/s</td><td>83.4k/s</td><td>84.3k/s</td></tr>
<tr><td>fetch documents without reading JSON</td><td>37.3k/s</td><td>5.7k/s</td><td>39.1k/s</td><td><strong>64.1k/s</strong></td></tr>
<tr><td>fetch documents and read JSON</td><td>3.9k/s</td><td>2.4k/s</td><td>3.8k/s</td><td><strong>4.0k/s</strong></td></tr>
<tr><td>count</td><td>7.8k/s</td><td>379/s</td><td>435/s</td><td><strong>9.4k/s</strong></td></tr>
<tr><td>rebuild in process (not like for like)</td><td>293/s</td><td>284/s</td><td>128/s</td><td><strong>458/s</strong></td></tr>
</tbody>
</table>

=end html

=for comment generated end databases

=head1 OVER A NETWORK

The same benchmark was run again over an emulated network on the same
machine. The database servers and the ORMs ran in two network namespaces,
joined by a virtual link with a delay added in each direction. SQLite has no
server, so it is not in these tables. A round trip takes 0.16 ms, which
is typical of a fast wired network inside one data center. This page calls it
the LAN.

The localhost columns repeat the figures from L</ALL ORMS ON LOCALHOST>. Both
runs used the same machine and the same settings, so the delay is the only
difference between them, apart from how many times each operation
runs, and the operations the network runs skip (see
L</HOW THE BENCHMARKS WERE RUN>).

What the run shows:

=over 4

=item * A row in cache under C<Identity> needs no round trip. Following a key to it runs at 8,400 to 8,700 a second on localhost and on the LAN.

=item * C<insert_many()> sends multi-row statements, so it is about as fast on the LAN as on localhost, at 15,800 to 24,200 rows a second. DBIx::Class sends one statement per row, so it falls to about half its localhost rate, at 3,700 to 3,800 rows a second.

=item * Iterating and joins send one query for many rows. They run within 2% of their rate on localhost. A find of one row by key runs 1.6x to 1.9x slower than it does on localhost.

=back

=for comment generated begin network-levels

=head2 MariaDB 12.3

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th rowspan="2">Operation</th><th colspan="2">Localhost</th><th colspan="2">LAN</th></tr>
<tr><th>DBIx::Class</th><th>Identity</th><th>DBIx::Class</th><th>Identity</th></tr>
</thead>
<tbody>
<tr><td>insert one, autocommit, off</td><td>1.6k/s</td><td><strong>3.0k/s</strong></td><td>1.3k/s</td><td><strong>2.1k/s</strong></td></tr>
<tr><td>insert one, autocommit, returning</td><td>-</td><td><strong>2.8k/s</strong></td><td>-</td><td><strong>2.0k/s</strong></td></tr>
<tr><td>insert one, autocommit, txn</td><td>507/s</td><td><strong>1.4k/s</strong></td><td>370/s</td><td><strong>786/s</strong></td></tr>
<tr><td>update one, autocommit, off</td><td>1.9k/s</td><td><strong>2.9k/s</strong></td><td>1.5k/s</td><td><strong>2.1k/s</strong></td></tr>
<tr><td>update one, autocommit, txn</td><td>533/s</td><td><strong>1.4k/s</strong></td><td>386/s</td><td><strong>775/s</strong></td></tr>
<tr><td>insert one, in txn, off</td><td>1.8k/s</td><td><strong>3.0k/s</strong></td><td>1.5k/s</td><td><strong>2.1k/s</strong></td></tr>
<tr><td>insert one, in txn, returning</td><td>-</td><td><strong>2.8k/s</strong></td><td>-</td><td><strong>2.0k/s</strong></td></tr>
<tr><td>insert one, in txn, txn</td><td>599/s</td><td><strong>1.9k/s</strong></td><td>509/s</td><td><strong>1.2k/s</strong></td></tr>
<tr><td>update one, in txn, off</td><td>2.4k/s</td><td><strong>3.1k/s</strong></td><td>1.8k/s</td><td><strong>2.1k/s</strong></td></tr>
<tr><td>update one, in txn, txn</td><td>639/s</td><td><strong>1.9k/s</strong></td><td>541/s</td><td><strong>1.2k/s</strong></td></tr>
<tr><td>insert one, own txn, off</td><td>1.2k/s</td><td><strong>1.4k/s</strong></td><td>712/s</td><td><strong>792/s</strong></td></tr>
<tr><td>insert one, own txn, returning</td><td>-</td><td><strong>1.4k/s</strong></td><td>-</td><td><strong>774/s</strong></td></tr>
<tr><td>insert one, own txn, txn</td><td>505/s</td><td><strong>1.1k/s</strong></td><td>373/s</td><td><strong>622/s</strong></td></tr>
<tr><td>insert one, own savepoint, off</td><td>1.2k/s</td><td><strong>1.7k/s</strong></td><td>814/s</td><td><strong>979/s</strong></td></tr>
<tr><td>insert one, own savepoint, returning</td><td>-</td><td><strong>1.6k/s</strong></td><td>-</td><td><strong>949/s</strong></td></tr>
<tr><td>insert one, own savepoint, txn</td><td>520/s</td><td><strong>1.2k/s</strong></td><td>399/s</td><td><strong>734/s</strong></td></tr>
<tr><td>find one by key</td><td>1.1k/s</td><td><strong>6.6k/s</strong></td><td>998/s</td><td><strong>3.5k/s</strong></td></tr>
<tr><td>fetch all</td><td>89.4k/s</td><td><strong>95.2k/s</strong></td><td>88.4k/s</td><td><strong>93.9k/s</strong></td></tr>
<tr><td>iterate</td><td>31.5k/s</td><td><strong>61.6k/s</strong></td><td>31.3k/s</td><td><strong>61.2k/s</strong></td></tr>
<tr><td>follow a key to one row</td><td>918/s</td><td><strong>4.2k/s</strong></td><td>820/s</td><td><strong>2.6k/s</strong></td></tr>
<tr><td>follow a key to one cached row</td><td>924/s</td><td><strong>8.7k/s</strong></td><td>821/s</td><td><strong>8.6k/s</strong></td></tr>
<tr><td>follow a key back to many rows</td><td>870/s</td><td><strong>2.1k/s</strong></td><td>777/s</td><td><strong>1.6k/s</strong></td></tr>
<tr><td>insert many (1000)</td><td>8.0k/s</td><td><strong>24.4k/s</strong></td><td>3.8k/s</td><td><strong>24.2k/s</strong></td></tr>
<tr><td>update many (1000)</td><td>113/s</td><td><strong>115/s</strong></td><td>111/s</td><td><strong>115/s</strong></td></tr>
<tr><td>delete one</td><td>2.4k/s</td><td><strong>3.8k/s</strong></td><td>1.8k/s</td><td><strong>2.5k/s</strong></td></tr>
<tr><td>delete many (1000)</td><td><strong>40/s</strong></td><td>37/s</td><td>34/s</td><td><strong>38/s</strong></td></tr>
<tr><td>aggregate</td><td>106/s</td><td><strong>149/s</strong></td><td>105/s</td><td><strong>146/s</strong></td></tr>
<tr><td>join</td><td>3.6k/s</td><td><strong>15.9k/s</strong></td><td>3.6k/s</td><td><strong>16.1k/s</strong></td></tr>
<tr><td>read a DateTime</td><td><strong>6.0k/s</strong></td><td>5.9k/s</td><td>-</td><td>-</td></tr>
<tr><td>read JSON</td><td>45.4k/s</td><td><strong>49.9k/s</strong></td><td>-</td><td>-</td></tr>
<tr><td>fetch users without reading JSON</td><td>89.1k/s</td><td><strong>92.4k/s</strong></td><td>-</td><td>-</td></tr>
<tr><td>fetch documents without reading JSON</td><td><strong>38.7k/s</strong></td><td>37.3k/s</td><td><strong>32.7k/s</strong></td><td>32.1k/s</td></tr>
<tr><td>fetch documents and read JSON</td><td>3.6k/s</td><td><strong>3.9k/s</strong></td><td>3.5k/s</td><td><strong>3.7k/s</strong></td></tr>
<tr><td>count</td><td>1.2k/s</td><td><strong>7.8k/s</strong></td><td>1.1k/s</td><td><strong>3.8k/s</strong></td></tr>
<tr><td>rebuild in process (not like for like)</td><td><strong>460/s</strong></td><td>293/s</td><td>-</td><td>-</td></tr>
</tbody>
</table>

=end html

=head2 MySQL 8.4

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th rowspan="2">Operation</th><th colspan="2">Localhost</th><th colspan="2">LAN</th></tr>
<tr><th>DBIx::Class</th><th>Identity</th><th>DBIx::Class</th><th>Identity</th></tr>
</thead>
<tbody>
<tr><td>insert one, autocommit, off</td><td>1.4k/s</td><td><strong>2.8k/s</strong></td><td>1.2k/s</td><td><strong>2.0k/s</strong></td></tr>
<tr><td>insert one, autocommit, txn</td><td>488/s</td><td><strong>1.3k/s</strong></td><td>361/s</td><td><strong>771/s</strong></td></tr>
<tr><td>update one, autocommit, off</td><td>1.7k/s</td><td><strong>2.5k/s</strong></td><td>1.4k/s</td><td><strong>1.8k/s</strong></td></tr>
<tr><td>update one, autocommit, txn</td><td>509/s</td><td><strong>1.2k/s</strong></td><td>378/s</td><td><strong>740/s</strong></td></tr>
<tr><td>insert one, in txn, off</td><td>1.8k/s</td><td><strong>3.2k/s</strong></td><td>1.4k/s</td><td><strong>2.2k/s</strong></td></tr>
<tr><td>insert one, in txn, txn</td><td>602/s</td><td><strong>2.0k/s</strong></td><td>509/s</td><td><strong>1.3k/s</strong></td></tr>
<tr><td>update one, in txn, off</td><td>2.4k/s</td><td><strong>3.0k/s</strong></td><td>1.7k/s</td><td><strong>2.1k/s</strong></td></tr>
<tr><td>update one, in txn, txn</td><td>641/s</td><td><strong>1.9k/s</strong></td><td>539/s</td><td><strong>1.2k/s</strong></td></tr>
<tr><td>insert one, own txn, off</td><td>1.1k/s</td><td><strong>1.3k/s</strong></td><td>671/s</td><td><strong>763/s</strong></td></tr>
<tr><td>insert one, own txn, txn</td><td>480/s</td><td><strong>1.1k/s</strong></td><td>359/s</td><td><strong>607/s</strong></td></tr>
<tr><td>insert one, own savepoint, off</td><td>1.2k/s</td><td><strong>1.7k/s</strong></td><td>803/s</td><td><strong>985/s</strong></td></tr>
<tr><td>insert one, own savepoint, txn</td><td>511/s</td><td><strong>1.3k/s</strong></td><td>402/s</td><td><strong>738/s</strong></td></tr>
<tr><td>find one by key</td><td>1.1k/s</td><td><strong>4.5k/s</strong></td><td>927/s</td><td><strong>2.8k/s</strong></td></tr>
<tr><td>fetch all</td><td>80.2k/s</td><td><strong>84.7k/s</strong></td><td>79.3k/s</td><td><strong>83.8k/s</strong></td></tr>
<tr><td>iterate</td><td>30.4k/s</td><td><strong>57.0k/s</strong></td><td>30.1k/s</td><td><strong>56.6k/s</strong></td></tr>
<tr><td>follow a key to one row</td><td>862/s</td><td><strong>3.3k/s</strong></td><td>777/s</td><td><strong>2.2k/s</strong></td></tr>
<tr><td>follow a key to one cached row</td><td>866/s</td><td><strong>8.6k/s</strong></td><td>777/s</td><td><strong>8.6k/s</strong></td></tr>
<tr><td>follow a key back to many rows</td><td>791/s</td><td><strong>1.7k/s</strong></td><td>714/s</td><td><strong>1.4k/s</strong></td></tr>
<tr><td>insert many (1000)</td><td>7.5k/s</td><td><strong>22.5k/s</strong></td><td>3.7k/s</td><td><strong>22.5k/s</strong></td></tr>
<tr><td>update many (1000)</td><td>65/s</td><td><strong>65/s</strong></td><td>64/s</td><td><strong>64/s</strong></td></tr>
<tr><td>delete one</td><td>2.2k/s</td><td><strong>3.2k/s</strong></td><td>1.7k/s</td><td><strong>2.2k/s</strong></td></tr>
<tr><td>delete many (1000)</td><td>85/s</td><td><strong>86/s</strong></td><td><strong>83/s</strong></td><td>80/s</td></tr>
<tr><td>aggregate</td><td>30/s</td><td><strong>33/s</strong></td><td>30/s</td><td><strong>32/s</strong></td></tr>
<tr><td>join</td><td>3.6k/s</td><td><strong>15.0k/s</strong></td><td>3.5k/s</td><td><strong>14.9k/s</strong></td></tr>
<tr><td>read a DateTime</td><td><strong>6.0k/s</strong></td><td>5.8k/s</td><td>-</td><td>-</td></tr>
<tr><td>read JSON</td><td>41.7k/s</td><td><strong>42.2k/s</strong></td><td>-</td><td>-</td></tr>
<tr><td>fetch users without reading JSON</td><td><strong>75.6k/s</strong></td><td>69.3k/s</td><td>-</td><td>-</td></tr>
<tr><td>fetch documents without reading JSON</td><td><strong>5.8k/s</strong></td><td>5.7k/s</td><td><strong>5.6k/s</strong></td><td>5.5k/s</td></tr>
<tr><td>fetch documents and read JSON</td><td>2.4k/s</td><td><strong>2.4k/s</strong></td><td>2.3k/s</td><td><strong>2.4k/s</strong></td></tr>
<tr><td>count</td><td>303/s</td><td><strong>379/s</strong></td><td>290/s</td><td><strong>362/s</strong></td></tr>
<tr><td>rebuild in process (not like for like)</td><td><strong>422/s</strong></td><td>284/s</td><td>-</td><td>-</td></tr>
</tbody>
</table>

=end html

=head2 PostgreSQL 18

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th rowspan="2">Operation</th><th colspan="2">Localhost</th><th colspan="2">LAN</th></tr>
<tr><th>DBIx::Class</th><th>Identity</th><th>DBIx::Class</th><th>Identity</th></tr>
</thead>
<tbody>
<tr><td>insert one, autocommit, off</td><td>1.4k/s</td><td><strong>3.1k/s</strong></td><td>1.2k/s</td><td><strong>2.1k/s</strong></td></tr>
<tr><td>insert one, autocommit, returning</td><td>1.5k/s</td><td><strong>2.9k/s</strong></td><td>1.2k/s</td><td><strong>2.1k/s</strong></td></tr>
<tr><td>insert one, autocommit, txn</td><td>527/s</td><td><strong>1.5k/s</strong></td><td>404/s</td><td><strong>818/s</strong></td></tr>
<tr><td>update one, autocommit, off</td><td>2.3k/s</td><td><strong>3.1k/s</strong></td><td>1.7k/s</td><td><strong>2.2k/s</strong></td></tr>
<tr><td>update one, autocommit, returning</td><td>-</td><td><strong>2.7k/s</strong></td><td>-</td><td><strong>2.0k/s</strong></td></tr>
<tr><td>update one, autocommit, txn</td><td>603/s</td><td><strong>1.5k/s</strong></td><td>456/s</td><td><strong>819/s</strong></td></tr>
<tr><td>insert one, in txn, off</td><td>1.6k/s</td><td><strong>3.0k/s</strong></td><td>1.3k/s</td><td><strong>2.1k/s</strong></td></tr>
<tr><td>insert one, in txn, returning</td><td>1.7k/s</td><td><strong>2.9k/s</strong></td><td>1.4k/s</td><td><strong>2.0k/s</strong></td></tr>
<tr><td>insert one, in txn, txn</td><td>594/s</td><td><strong>2.1k/s</strong></td><td>521/s</td><td><strong>1.3k/s</strong></td></tr>
<tr><td>update one, in txn, off</td><td>3.0k/s</td><td><strong>3.4k/s</strong></td><td>2.1k/s</td><td><strong>2.2k/s</strong></td></tr>
<tr><td>update one, in txn, returning</td><td>-</td><td><strong>2.9k/s</strong></td><td>-</td><td><strong>2.0k/s</strong></td></tr>
<tr><td>update one, in txn, txn</td><td>714/s</td><td><strong>2.2k/s</strong></td><td>591/s</td><td><strong>1.4k/s</strong></td></tr>
<tr><td>insert one, own txn, off</td><td>1.2k/s</td><td><strong>1.6k/s</strong></td><td>783/s</td><td><strong>948/s</strong></td></tr>
<tr><td>insert one, own txn, returning</td><td>1.2k/s</td><td><strong>1.5k/s</strong></td><td>798/s</td><td><strong>940/s</strong></td></tr>
<tr><td>insert one, own txn, txn</td><td>519/s</td><td><strong>1.3k/s</strong></td><td>411/s</td><td><strong>748/s</strong></td></tr>
<tr><td>insert one, own savepoint, off</td><td>1.1k/s</td><td><strong>1.6k/s</strong></td><td>767/s</td><td><strong>973/s</strong></td></tr>
<tr><td>insert one, own savepoint, returning</td><td>1.2k/s</td><td><strong>1.6k/s</strong></td><td>780/s</td><td><strong>960/s</strong></td></tr>
<tr><td>insert one, own savepoint, txn</td><td>520/s</td><td><strong>1.3k/s</strong></td><td>404/s</td><td><strong>761/s</strong></td></tr>
<tr><td>find one by key</td><td>1.1k/s</td><td><strong>5.8k/s</strong></td><td>990/s</td><td><strong>3.2k/s</strong></td></tr>
<tr><td>fetch all</td><td>81.1k/s</td><td><strong>86.0k/s</strong></td><td>79.5k/s</td><td><strong>84.7k/s</strong></td></tr>
<tr><td>iterate</td><td>30.8k/s</td><td><strong>57.2k/s</strong></td><td>31.1k/s</td><td><strong>56.5k/s</strong></td></tr>
<tr><td>follow a key to one row</td><td>919/s</td><td><strong>3.8k/s</strong></td><td>817/s</td><td><strong>2.5k/s</strong></td></tr>
<tr><td>follow a key to one cached row</td><td>916/s</td><td><strong>8.4k/s</strong></td><td>816/s</td><td><strong>8.4k/s</strong></td></tr>
<tr><td>follow a key back to many rows</td><td>854/s</td><td><strong>1.9k/s</strong></td><td>769/s</td><td><strong>1.5k/s</strong></td></tr>
<tr><td>insert many (1000)</td><td>7.9k/s</td><td><strong>15.8k/s</strong></td><td>3.8k/s</td><td><strong>15.8k/s</strong></td></tr>
<tr><td>update many (1000)</td><td><strong>80/s</strong></td><td>52/s</td><td><strong>79/s</strong></td><td>52/s</td></tr>
<tr><td>delete one</td><td>3.1k/s</td><td><strong>4.5k/s</strong></td><td>2.2k/s</td><td><strong>2.8k/s</strong></td></tr>
<tr><td>delete many (1000)</td><td>447/s</td><td><strong>482/s</strong></td><td>419/s</td><td><strong>441/s</strong></td></tr>
<tr><td>aggregate</td><td>59/s</td><td><strong>71/s</strong></td><td>58/s</td><td><strong>70/s</strong></td></tr>
<tr><td>join</td><td>3.5k/s</td><td><strong>14.0k/s</strong></td><td>3.5k/s</td><td><strong>14.0k/s</strong></td></tr>
<tr><td>read a DateTime</td><td><strong>6.0k/s</strong></td><td>5.9k/s</td><td>-</td><td>-</td></tr>
<tr><td>read JSON</td><td>43.2k/s</td><td><strong>47.4k/s</strong></td><td>-</td><td>-</td></tr>
<tr><td>fetch users without reading JSON</td><td>79.6k/s</td><td><strong>83.4k/s</strong></td><td>-</td><td>-</td></tr>
<tr><td>fetch documents without reading JSON</td><td>37.5k/s</td><td><strong>39.1k/s</strong></td><td>31.5k/s</td><td><strong>31.8k/s</strong></td></tr>
<tr><td>fetch documents and read JSON</td><td>3.6k/s</td><td><strong>3.8k/s</strong></td><td>3.6k/s</td><td><strong>3.8k/s</strong></td></tr>
<tr><td>count</td><td>335/s</td><td><strong>435/s</strong></td><td>320/s</td><td><strong>410/s</strong></td></tr>
<tr><td>rebuild in process (not like for like)</td><td><strong>163/s</strong></td><td>128/s</td><td>-</td><td>-</td></tr>
</tbody>
</table>

=end html

=for comment generated end network-levels

=head2 The three servers over a network

This table shows QuickORM with C<Identity> on each server database, over the
LAN.

=for comment generated begin network-dbs

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th>Operation</th><th>MariaDB 12.3</th><th>MySQL 8.4</th><th>PostgreSQL 18</th></tr>
</thead>
<tbody>
<tr><td>insert one, autocommit, off</td><td><strong>2.1k/s</strong></td><td>2.0k/s</td><td>2.1k/s</td></tr>
<tr><td>insert one, autocommit, returning</td><td>2.0k/s</td><td>-</td><td><strong>2.1k/s</strong></td></tr>
<tr><td>insert one, autocommit, txn</td><td>786/s</td><td>771/s</td><td><strong>818/s</strong></td></tr>
<tr><td>update one, autocommit, off</td><td>2.1k/s</td><td>1.8k/s</td><td><strong>2.2k/s</strong></td></tr>
<tr><td>update one, autocommit, returning</td><td>-</td><td>-</td><td><strong>2.0k/s</strong></td></tr>
<tr><td>update one, autocommit, txn</td><td>775/s</td><td>740/s</td><td><strong>819/s</strong></td></tr>
<tr><td>insert one, in txn, off</td><td>2.1k/s</td><td><strong>2.2k/s</strong></td><td>2.1k/s</td></tr>
<tr><td>insert one, in txn, returning</td><td>2.0k/s</td><td>-</td><td><strong>2.0k/s</strong></td></tr>
<tr><td>insert one, in txn, txn</td><td>1.2k/s</td><td>1.3k/s</td><td><strong>1.3k/s</strong></td></tr>
<tr><td>update one, in txn, off</td><td>2.1k/s</td><td>2.1k/s</td><td><strong>2.2k/s</strong></td></tr>
<tr><td>update one, in txn, returning</td><td>-</td><td>-</td><td><strong>2.0k/s</strong></td></tr>
<tr><td>update one, in txn, txn</td><td>1.2k/s</td><td>1.2k/s</td><td><strong>1.4k/s</strong></td></tr>
<tr><td>insert one, own txn, off</td><td>792/s</td><td>763/s</td><td><strong>948/s</strong></td></tr>
<tr><td>insert one, own txn, returning</td><td>774/s</td><td>-</td><td><strong>940/s</strong></td></tr>
<tr><td>insert one, own txn, txn</td><td>622/s</td><td>607/s</td><td><strong>748/s</strong></td></tr>
<tr><td>insert one, own savepoint, off</td><td>979/s</td><td><strong>985/s</strong></td><td>973/s</td></tr>
<tr><td>insert one, own savepoint, returning</td><td>949/s</td><td>-</td><td><strong>960/s</strong></td></tr>
<tr><td>insert one, own savepoint, txn</td><td>734/s</td><td>738/s</td><td><strong>761/s</strong></td></tr>
<tr><td>find one by key</td><td><strong>3.5k/s</strong></td><td>2.8k/s</td><td>3.2k/s</td></tr>
<tr><td>fetch all</td><td><strong>93.9k/s</strong></td><td>83.8k/s</td><td>84.7k/s</td></tr>
<tr><td>iterate</td><td><strong>61.2k/s</strong></td><td>56.6k/s</td><td>56.5k/s</td></tr>
<tr><td>follow a key to one row</td><td><strong>2.6k/s</strong></td><td>2.2k/s</td><td>2.5k/s</td></tr>
<tr><td>follow a key to one cached row</td><td>8.6k/s</td><td><strong>8.6k/s</strong></td><td>8.4k/s</td></tr>
<tr><td>follow a key back to many rows</td><td><strong>1.6k/s</strong></td><td>1.4k/s</td><td>1.5k/s</td></tr>
<tr><td>insert many (1000)</td><td><strong>24.2k/s</strong></td><td>22.5k/s</td><td>15.8k/s</td></tr>
<tr><td>update many (1000)</td><td><strong>115/s</strong></td><td>64/s</td><td>52/s</td></tr>
<tr><td>delete one</td><td>2.5k/s</td><td>2.2k/s</td><td><strong>2.8k/s</strong></td></tr>
<tr><td>delete many (1000)</td><td>38/s</td><td>80/s</td><td><strong>441/s</strong></td></tr>
<tr><td>aggregate</td><td><strong>146/s</strong></td><td>32/s</td><td>70/s</td></tr>
<tr><td>join</td><td><strong>16.1k/s</strong></td><td>14.9k/s</td><td>14.0k/s</td></tr>
<tr><td>fetch documents without reading JSON</td><td><strong>32.1k/s</strong></td><td>5.5k/s</td><td>31.8k/s</td></tr>
<tr><td>fetch documents and read JSON</td><td>3.7k/s</td><td>2.4k/s</td><td><strong>3.8k/s</strong></td></tr>
<tr><td>count</td><td><strong>3.8k/s</strong></td><td>362/s</td><td>410/s</td></tr>
</tbody>
</table>

=end html

=for comment generated end network-dbs

=head1 ALL ORMS OVER A NETWORK

=head2 LAN

=for comment generated begin orms-net

=head3 MariaDB 12.3

=head4 Autocommit

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th rowspan="2">Write</th><th rowspan="2">DBIx::Class</th><th rowspan="2">DBIO</th><th rowspan="2">Rose::DB::Object</th><th rowspan="2">DBIx::DataModel</th><th colspan="2">Teng</th><th colspan="3">QuickORM</th></tr>
<tr><th>default</th><th>no ping</th><th>Identity</th><th>Scoped</th><th>Unchecked</th></tr>
</thead>
<tbody>
<tr><td>insert one, off</td><td>1.3k/s</td><td>618/s</td><td>1.8k/s</td><td>1.7k/s</td><td>1.7k/s</td><td><strong>2.4k/s</strong></td><td>2.1k/s</td><td>2.2k/s</td><td>2.2k/s</td></tr>
<tr><td>insert one, returning</td><td>-</td><td>633/s</td><td>-</td><td>1.6k/s</td><td>-</td><td>-</td><td>2.0k/s</td><td>2.1k/s</td><td><strong>2.1k/s</strong></td></tr>
<tr><td>insert one, txn</td><td>370/s</td><td>245/s</td><td>634/s</td><td>461/s</td><td>495/s</td><td>660/s</td><td>786/s</td><td>790/s</td><td><strong>792/s</strong></td></tr>
<tr><td>update one, off</td><td>1.5k/s</td><td>735/s</td><td><strong>2.7k/s</strong></td><td>1.8k/s</td><td>1.7k/s</td><td>2.4k/s</td><td>2.1k/s</td><td>2.2k/s</td><td>2.2k/s</td></tr>
<tr><td>update one, txn</td><td>386/s</td><td>260/s</td><td>735/s</td><td>473/s</td><td>497/s</td><td>664/s</td><td>775/s</td><td>793/s</td><td><strong>796/s</strong></td></tr>
</tbody>
</table>

=end html

=head4 In TXN

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th rowspan="2">Write</th><th rowspan="2">DBIx::Class</th><th rowspan="2">DBIO</th><th rowspan="2">Rose::DB::Object</th><th rowspan="2">DBIx::DataModel</th><th colspan="2">Teng</th><th colspan="3">QuickORM</th></tr>
<tr><th>default</th><th>no ping</th><th>Identity</th><th>Scoped</th><th>Unchecked</th></tr>
</thead>
<tbody>
<tr><td>insert one, off</td><td>1.5k/s</td><td>661/s</td><td>1.8k/s</td><td>1.7k/s</td><td>1.7k/s</td><td><strong>2.5k/s</strong></td><td>2.1k/s</td><td>2.1k/s</td><td>2.2k/s</td></tr>
<tr><td>insert one, returning</td><td>-</td><td>678/s</td><td>-</td><td>1.6k/s</td><td>-</td><td>-</td><td>2.0k/s</td><td>2.0k/s</td><td><strong>2.1k/s</strong></td></tr>
<tr><td>insert one, txn</td><td>509/s</td><td>303/s</td><td>1.1k/s</td><td>665/s</td><td>806/s</td><td>1.1k/s</td><td>1.2k/s</td><td>1.2k/s</td><td><strong>1.3k/s</strong></td></tr>
<tr><td>update one, off</td><td>1.8k/s</td><td>788/s</td><td><strong>2.8k/s</strong></td><td>1.9k/s</td><td>1.7k/s</td><td>2.5k/s</td><td>2.1k/s</td><td>2.2k/s</td><td>2.2k/s</td></tr>
<tr><td>update one, txn</td><td>541/s</td><td>325/s</td><td><strong>1.4k/s</strong></td><td>691/s</td><td>811/s</td><td>1.1k/s</td><td>1.2k/s</td><td>1.3k/s</td><td>1.3k/s</td></tr>
</tbody>
</table>

=end html

=head4 Own TXN

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th rowspan="2">Write</th><th rowspan="2">DBIx::Class</th><th rowspan="2">DBIO</th><th rowspan="2">Rose::DB::Object</th><th rowspan="2">DBIx::DataModel</th><th colspan="2">Teng</th><th colspan="3">QuickORM</th></tr>
<tr><th>default</th><th>no ping</th><th>Identity</th><th>Scoped</th><th>Unchecked</th></tr>
</thead>
<tbody>
<tr><td>insert one, off</td><td>712/s</td><td>444/s</td><td>841/s</td><td>809/s</td><td>749/s</td><td><strong>999/s</strong></td><td>792/s</td><td>804/s</td><td>807/s</td></tr>
<tr><td>insert one, returning</td><td>-</td><td>452/s</td><td>-</td><td>780/s</td><td>-</td><td>-</td><td>774/s</td><td>789/s</td><td><strong>792/s</strong></td></tr>
<tr><td>insert one, txn</td><td>373/s</td><td>247/s</td><td>633/s</td><td>461/s</td><td>497/s</td><td><strong>662/s</strong></td><td>622/s</td><td>631/s</td><td>633/s</td></tr>
</tbody>
</table>

=end html

=head4 Own savepoint

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th rowspan="2">Write</th><th rowspan="2">DBIx::Class</th><th rowspan="2">DBIO</th><th rowspan="2">Rose::DB::Object</th><th rowspan="2">DBIx::DataModel</th><th colspan="2">Teng</th><th colspan="3">QuickORM</th></tr>
<tr><th>default</th><th>no ping</th><th>Identity</th><th>Scoped</th><th>Unchecked</th></tr>
</thead>
<tbody>
<tr><td>insert one, off</td><td>814/s</td><td>486/s</td><td>-</td><td>-</td><td>-</td><td>-</td><td>979/s</td><td>1.0k/s</td><td><strong>1.0k/s</strong></td></tr>
<tr><td>insert one, returning</td><td>-</td><td>496/s</td><td>-</td><td>-</td><td>-</td><td>-</td><td>949/s</td><td>980/s</td><td><strong>991/s</strong></td></tr>
<tr><td>insert one, txn</td><td>399/s</td><td>260/s</td><td>-</td><td>-</td><td>-</td><td>-</td><td>734/s</td><td>750/s</td><td><strong>755/s</strong></td></tr>
</tbody>
</table>

=end html

=head4 Reads and writes without read_back

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th rowspan="2">Operation</th><th rowspan="2">DBIx::Class</th><th rowspan="2">DBIO</th><th rowspan="2">Rose::DB::Object</th><th rowspan="2">DBIx::DataModel</th><th colspan="2">Teng</th><th colspan="3">QuickORM</th></tr>
<tr><th>default</th><th>no ping</th><th>Identity</th><th>Scoped</th><th>Unchecked</th></tr>
</thead>
<tbody>
<tr><td>find one by key</td><td>998/s</td><td>623/s</td><td>3.4k/s</td><td>1.2k/s</td><td>1.8k/s</td><td>2.6k/s</td><td>3.5k/s</td><td>3.6k/s</td><td><strong>3.6k/s</strong></td></tr>
<tr><td>fetch all</td><td>88.4k/s</td><td>10.8k/s</td><td>41.5k/s</td><td>8.4k/s</td><td>53.7k/s</td><td>54.1k/s</td><td>93.9k/s</td><td>105.1k/s</td><td><strong>113.3k/s</strong></td></tr>
<tr><td>iterate</td><td>31.3k/s</td><td>8.2k/s</td><td>35.7k/s</td><td>7.7k/s</td><td>38.2k/s</td><td>38.1k/s</td><td>61.2k/s</td><td>65.0k/s</td><td><strong>68.1k/s</strong></td></tr>
<tr><td>follow a key to one row</td><td>820/s</td><td>536/s</td><td><strong>3.3k/s</strong></td><td>1.2k/s</td><td>-</td><td>-</td><td>2.6k/s</td><td>2.8k/s</td><td>2.8k/s</td></tr>
<tr><td>follow a key to one cached row</td><td>821/s</td><td>537/s</td><td>3.3k/s</td><td>1.2k/s</td><td>-</td><td>-</td><td><strong>8.6k/s</strong></td><td>2.8k/s</td><td>2.8k/s</td></tr>
<tr><td>follow a key back to many rows</td><td>777/s</td><td>374/s</td><td>1.1k/s</td><td>517/s</td><td>-</td><td>-</td><td>1.6k/s</td><td>1.7k/s</td><td><strong>1.7k/s</strong></td></tr>
<tr><td>insert many (1000)</td><td>3.8k/s</td><td>3.5k/s</td><td>-</td><td>1.8k/s</td><td>25.9k/s</td><td><strong>26.1k/s</strong></td><td>24.2k/s</td><td>24.2k/s</td><td>24.1k/s</td></tr>
<tr><td>update many (1000)</td><td>111/s</td><td>104/s</td><td>109/s</td><td>114/s</td><td>114/s</td><td><strong>118/s</strong></td><td>115/s</td><td>113/s</td><td>114/s</td></tr>
<tr><td>delete one</td><td>1.8k/s</td><td>1.1k/s</td><td><strong>3.2k/s</strong></td><td>2.3k/s</td><td>1.9k/s</td><td>2.8k/s</td><td>2.5k/s</td><td>2.7k/s</td><td>2.7k/s</td></tr>
<tr><td>delete many (1000)</td><td>34/s</td><td>39/s</td><td>38/s</td><td>92/s</td><td>40/s</td><td>41/s</td><td>38/s</td><td><strong>98/s</strong></td><td>97/s</td></tr>
<tr><td>aggregate</td><td>105/s</td><td>11/s</td><td>-</td><td>70/s</td><td>83/s</td><td>85/s</td><td>146/s</td><td><strong>147/s</strong></td><td>146/s</td></tr>
<tr><td>join</td><td>3.6k/s</td><td>2.1k/s</td><td>16.3k/s</td><td>7.9k/s</td><td>-</td><td>-</td><td>16.1k/s</td><td>18.2k/s</td><td><strong>18.8k/s</strong></td></tr>
<tr><td>fetch documents without reading JSON</td><td>32.7k/s</td><td>10.6k/s</td><td>23.2k/s</td><td>3.6k/s</td><td>25.6k/s</td><td>26.0k/s</td><td>32.1k/s</td><td>33.0k/s</td><td><strong>33.8k/s</strong></td></tr>
<tr><td>fetch documents and read JSON</td><td>3.5k/s</td><td>2.9k/s</td><td>3.5k/s</td><td>3.5k/s</td><td>3.5k/s</td><td>3.6k/s</td><td>3.7k/s</td><td><strong>3.8k/s</strong></td><td>3.7k/s</td></tr>
<tr><td>count</td><td>1.1k/s</td><td>825/s</td><td>1.9k/s</td><td>1.7k/s</td><td>2.3k/s</td><td>3.7k/s</td><td><strong>3.8k/s</strong></td><td>3.8k/s</td><td>3.8k/s</td></tr>
</tbody>
</table>

=end html

=head3 MySQL 8.4

=head4 Autocommit

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th rowspan="2">Write</th><th rowspan="2">DBIx::Class</th><th rowspan="2">DBIO</th><th rowspan="2">Rose::DB::Object</th><th rowspan="2">DBIx::DataModel</th><th colspan="2">Teng</th><th colspan="3">QuickORM</th></tr>
<tr><th>default</th><th>no ping</th><th>Identity</th><th>Scoped</th><th>Unchecked</th></tr>
</thead>
<tbody>
<tr><td>insert one, off</td><td>1.2k/s</td><td>657/s</td><td>1.6k/s</td><td>1.5k/s</td><td>1.6k/s</td><td><strong>2.1k/s</strong></td><td>2.0k/s</td><td>2.1k/s</td><td>2.1k/s</td></tr>
<tr><td>insert one, txn</td><td>361/s</td><td>249/s</td><td>603/s</td><td>444/s</td><td>474/s</td><td>630/s</td><td>771/s</td><td>767/s</td><td><strong>771/s</strong></td></tr>
<tr><td>update one, off</td><td>1.4k/s</td><td>708/s</td><td><strong>2.4k/s</strong></td><td>1.7k/s</td><td>1.6k/s</td><td>2.2k/s</td><td>1.8k/s</td><td>1.9k/s</td><td>2.0k/s</td></tr>
<tr><td>update one, txn</td><td>378/s</td><td>255/s</td><td>696/s</td><td>456/s</td><td>476/s</td><td>630/s</td><td>740/s</td><td>758/s</td><td><strong>760/s</strong></td></tr>
</tbody>
</table>

=end html

=head4 In TXN

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th rowspan="2">Write</th><th rowspan="2">DBIx::Class</th><th rowspan="2">DBIO</th><th rowspan="2">Rose::DB::Object</th><th rowspan="2">DBIx::DataModel</th><th colspan="2">Teng</th><th colspan="3">QuickORM</th></tr>
<tr><th>default</th><th>no ping</th><th>Identity</th><th>Scoped</th><th>Unchecked</th></tr>
</thead>
<tbody>
<tr><td>insert one, off</td><td>1.4k/s</td><td>723/s</td><td>1.8k/s</td><td>1.7k/s</td><td>1.7k/s</td><td><strong>2.4k/s</strong></td><td>2.2k/s</td><td>2.2k/s</td><td>2.3k/s</td></tr>
<tr><td>insert one, txn</td><td>509/s</td><td>315/s</td><td>1.1k/s</td><td>665/s</td><td>807/s</td><td>1.1k/s</td><td>1.3k/s</td><td>1.3k/s</td><td><strong>1.3k/s</strong></td></tr>
<tr><td>update one, off</td><td>1.7k/s</td><td>785/s</td><td><strong>2.8k/s</strong></td><td>1.8k/s</td><td>1.7k/s</td><td>2.5k/s</td><td>2.1k/s</td><td>2.2k/s</td><td>2.2k/s</td></tr>
<tr><td>update one, txn</td><td>539/s</td><td>325/s</td><td><strong>1.4k/s</strong></td><td>696/s</td><td>812/s</td><td>1.1k/s</td><td>1.2k/s</td><td>1.3k/s</td><td>1.3k/s</td></tr>
</tbody>
</table>

=end html

=head4 Own TXN

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th rowspan="2">Write</th><th rowspan="2">DBIx::Class</th><th rowspan="2">DBIO</th><th rowspan="2">Rose::DB::Object</th><th rowspan="2">DBIx::DataModel</th><th colspan="2">Teng</th><th colspan="3">QuickORM</th></tr>
<tr><th>default</th><th>no ping</th><th>Identity</th><th>Scoped</th><th>Unchecked</th></tr>
</thead>
<tbody>
<tr><td>insert one, off</td><td>671/s</td><td>459/s</td><td>794/s</td><td>760/s</td><td>704/s</td><td><strong>925/s</strong></td><td>763/s</td><td>774/s</td><td>785/s</td></tr>
<tr><td>insert one, txn</td><td>359/s</td><td>249/s</td><td>603/s</td><td>445/s</td><td>474/s</td><td><strong>630/s</strong></td><td>607/s</td><td>614/s</td><td>618/s</td></tr>
</tbody>
</table>

=end html

=head4 Own savepoint

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th rowspan="2">Write</th><th rowspan="2">DBIx::Class</th><th rowspan="2">DBIO</th><th rowspan="2">Rose::DB::Object</th><th rowspan="2">DBIx::DataModel</th><th colspan="2">Teng</th><th colspan="3">QuickORM</th></tr>
<tr><th>default</th><th>no ping</th><th>Identity</th><th>Scoped</th><th>Unchecked</th></tr>
</thead>
<tbody>
<tr><td>insert one, off</td><td>803/s</td><td>513/s</td><td>-</td><td>-</td><td>-</td><td>-</td><td>985/s</td><td>1.0k/s</td><td><strong>1.0k/s</strong></td></tr>
<tr><td>insert one, txn</td><td>402/s</td><td>267/s</td><td>-</td><td>-</td><td>-</td><td>-</td><td>738/s</td><td>756/s</td><td><strong>756/s</strong></td></tr>
</tbody>
</table>

=end html

=head4 Reads and writes without read_back

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th rowspan="2">Operation</th><th rowspan="2">DBIx::Class</th><th rowspan="2">DBIO</th><th rowspan="2">Rose::DB::Object</th><th rowspan="2">DBIx::DataModel</th><th colspan="2">Teng</th><th colspan="3">QuickORM</th></tr>
<tr><th>default</th><th>no ping</th><th>Identity</th><th>Scoped</th><th>Unchecked</th></tr>
</thead>
<tbody>
<tr><td>find one by key</td><td>927/s</td><td>602/s</td><td>2.7k/s</td><td>1.2k/s</td><td>1.6k/s</td><td>2.2k/s</td><td>2.8k/s</td><td>2.9k/s</td><td><strong>2.9k/s</strong></td></tr>
<tr><td>fetch all</td><td>79.3k/s</td><td>10.7k/s</td><td>39.7k/s</td><td>8.4k/s</td><td>49.5k/s</td><td>50.2k/s</td><td>83.8k/s</td><td>92.4k/s</td><td><strong>98.8k/s</strong></td></tr>
<tr><td>iterate</td><td>30.1k/s</td><td>8.2k/s</td><td>34.8k/s</td><td>7.7k/s</td><td>36.1k/s</td><td>36.3k/s</td><td>56.6k/s</td><td>60.2k/s</td><td><strong>63.0k/s</strong></td></tr>
<tr><td>follow a key to one row</td><td>777/s</td><td>518/s</td><td><strong>2.7k/s</strong></td><td>1.1k/s</td><td>-</td><td>-</td><td>2.2k/s</td><td>2.3k/s</td><td>2.3k/s</td></tr>
<tr><td>follow a key to one cached row</td><td>777/s</td><td>520/s</td><td>2.7k/s</td><td>1.1k/s</td><td>-</td><td>-</td><td><strong>8.6k/s</strong></td><td>2.3k/s</td><td>2.3k/s</td></tr>
<tr><td>follow a key back to many rows</td><td>714/s</td><td>360/s</td><td>987/s</td><td>489/s</td><td>-</td><td>-</td><td>1.4k/s</td><td>1.4k/s</td><td><strong>1.5k/s</strong></td></tr>
<tr><td>insert many (1000)</td><td>3.7k/s</td><td>3.4k/s</td><td>-</td><td>1.7k/s</td><td>23.9k/s</td><td><strong>24.2k/s</strong></td><td>22.5k/s</td><td>22.4k/s</td><td>22.5k/s</td></tr>
<tr><td>update many (1000)</td><td>64/s</td><td>62/s</td><td>63/s</td><td>65/s</td><td>64/s</td><td><strong>65/s</strong></td><td>64/s</td><td>63/s</td><td>63/s</td></tr>
<tr><td>delete one</td><td>1.7k/s</td><td>1.1k/s</td><td><strong>2.8k/s</strong></td><td>2.1k/s</td><td>1.7k/s</td><td>2.4k/s</td><td>2.2k/s</td><td>2.4k/s</td><td>2.3k/s</td></tr>
<tr><td>delete many (1000)</td><td>83/s</td><td>80/s</td><td>85/s</td><td>86/s</td><td>86/s</td><td><strong>88/s</strong></td><td>80/s</td><td>74/s</td><td>82/s</td></tr>
<tr><td>aggregate</td><td>30/s</td><td>9/s</td><td>-</td><td>26/s</td><td>28/s</td><td>27/s</td><td>32/s</td><td><strong>32/s</strong></td><td>32/s</td></tr>
<tr><td>join</td><td>3.5k/s</td><td>2.1k/s</td><td>15.8k/s</td><td>7.7k/s</td><td>-</td><td>-</td><td>14.9k/s</td><td>16.7k/s</td><td><strong>17.2k/s</strong></td></tr>
<tr><td>fetch documents without reading JSON</td><td><strong>5.6k/s</strong></td><td>4.1k/s</td><td>5.3k/s</td><td>2.3k/s</td><td>5.4k/s</td><td>5.3k/s</td><td>5.5k/s</td><td>5.5k/s</td><td>5.5k/s</td></tr>
<tr><td>fetch documents and read JSON</td><td>2.3k/s</td><td>2.0k/s</td><td>2.3k/s</td><td>2.3k/s</td><td>2.3k/s</td><td>2.3k/s</td><td>2.4k/s</td><td>2.4k/s</td><td><strong>2.4k/s</strong></td></tr>
<tr><td>count</td><td>290/s</td><td>270/s</td><td>330/s</td><td>325/s</td><td>341/s</td><td>362/s</td><td>362/s</td><td>361/s</td><td><strong>362/s</strong></td></tr>
</tbody>
</table>

=end html

=head3 PostgreSQL 18

=head4 Autocommit

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th rowspan="2">Write</th><th rowspan="2">DBIx::Class</th><th rowspan="2">DBIO</th><th rowspan="2">Rose::DB::Object</th><th rowspan="2">DBIx::DataModel</th><th colspan="2">Teng</th><th colspan="3">QuickORM</th></tr>
<tr><th>default</th><th>no ping</th><th>Identity</th><th>Scoped</th><th>Unchecked</th></tr>
</thead>
<tbody>
<tr><td>insert one, off</td><td>1.2k/s</td><td>633/s</td><td>1.1k/s</td><td>1.4k/s</td><td>933/s</td><td>1.4k/s</td><td>2.1k/s</td><td>2.2k/s</td><td><strong>2.2k/s</strong></td></tr>
<tr><td>insert one, returning</td><td>1.2k/s</td><td>653/s</td><td>-</td><td>1.4k/s</td><td>-</td><td>-</td><td>2.1k/s</td><td>2.1k/s</td><td><strong>2.1k/s</strong></td></tr>
<tr><td>insert one, txn</td><td>404/s</td><td>266/s</td><td>608/s</td><td>467/s</td><td>416/s</td><td>597/s</td><td>818/s</td><td>824/s</td><td><strong>824/s</strong></td></tr>
<tr><td>update one, off</td><td>1.7k/s</td><td>782/s</td><td><strong>3.0k/s</strong></td><td>1.7k/s</td><td>1.6k/s</td><td>2.2k/s</td><td>2.2k/s</td><td>2.3k/s</td><td>2.3k/s</td></tr>
<tr><td>update one, returning</td><td>-</td><td>-</td><td>-</td><td>-</td><td>-</td><td>-</td><td>2.0k/s</td><td>2.1k/s</td><td><strong>2.1k/s</strong></td></tr>
<tr><td>update one, txn</td><td>456/s</td><td>290/s</td><td><strong>938/s</strong></td><td>498/s</td><td>506/s</td><td>708/s</td><td>819/s</td><td>836/s</td><td>842/s</td></tr>
</tbody>
</table>

=end html

=head4 In TXN

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th rowspan="2">Write</th><th rowspan="2">DBIx::Class</th><th rowspan="2">DBIO</th><th rowspan="2">Rose::DB::Object</th><th rowspan="2">DBIx::DataModel</th><th colspan="2">Teng</th><th colspan="3">QuickORM</th></tr>
<tr><th>default</th><th>no ping</th><th>Identity</th><th>Scoped</th><th>Unchecked</th></tr>
</thead>
<tbody>
<tr><td>insert one, off</td><td>1.3k/s</td><td>671/s</td><td>1.2k/s</td><td>1.4k/s</td><td>956/s</td><td>1.5k/s</td><td>2.1k/s</td><td>2.2k/s</td><td><strong>2.2k/s</strong></td></tr>
<tr><td>insert one, returning</td><td>1.4k/s</td><td>692/s</td><td>-</td><td>1.4k/s</td><td>-</td><td>-</td><td>2.0k/s</td><td>2.1k/s</td><td><strong>2.1k/s</strong></td></tr>
<tr><td>insert one, txn</td><td>521/s</td><td>312/s</td><td>833/s</td><td>600/s</td><td>558/s</td><td>806/s</td><td>1.3k/s</td><td>1.3k/s</td><td><strong>1.4k/s</strong></td></tr>
<tr><td>update one, off</td><td>2.1k/s</td><td>848/s</td><td><strong>3.2k/s</strong></td><td>1.7k/s</td><td>1.6k/s</td><td>2.3k/s</td><td>2.2k/s</td><td>2.3k/s</td><td>2.4k/s</td></tr>
<tr><td>update one, returning</td><td>-</td><td>-</td><td>-</td><td>-</td><td>-</td><td>-</td><td>2.0k/s</td><td>2.1k/s</td><td><strong>2.2k/s</strong></td></tr>
<tr><td>update one, txn</td><td>591/s</td><td>344/s</td><td><strong>1.6k/s</strong></td><td>649/s</td><td>739/s</td><td>1.0k/s</td><td>1.4k/s</td><td>1.4k/s</td><td>1.4k/s</td></tr>
</tbody>
</table>

=end html

=head4 Own TXN

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th rowspan="2">Write</th><th rowspan="2">DBIx::Class</th><th rowspan="2">DBIO</th><th rowspan="2">Rose::DB::Object</th><th rowspan="2">DBIx::DataModel</th><th colspan="2">Teng</th><th colspan="3">QuickORM</th></tr>
<tr><th>default</th><th>no ping</th><th>Identity</th><th>Scoped</th><th>Unchecked</th></tr>
</thead>
<tbody>
<tr><td>insert one, off</td><td>783/s</td><td>495/s</td><td>766/s</td><td>873/s</td><td>611/s</td><td>916/s</td><td>948/s</td><td>969/s</td><td><strong>976/s</strong></td></tr>
<tr><td>insert one, returning</td><td>798/s</td><td>506/s</td><td>-</td><td>865/s</td><td>-</td><td>-</td><td>940/s</td><td>958/s</td><td><strong>961/s</strong></td></tr>
<tr><td>insert one, txn</td><td>411/s</td><td>267/s</td><td>609/s</td><td>469/s</td><td>415/s</td><td>599/s</td><td>748/s</td><td>759/s</td><td><strong>762/s</strong></td></tr>
</tbody>
</table>

=end html

=head4 Own savepoint

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th rowspan="2">Write</th><th rowspan="2">DBIx::Class</th><th rowspan="2">DBIO</th><th rowspan="2">Rose::DB::Object</th><th rowspan="2">DBIx::DataModel</th><th colspan="2">Teng</th><th colspan="3">QuickORM</th></tr>
<tr><th>default</th><th>no ping</th><th>Identity</th><th>Scoped</th><th>Unchecked</th></tr>
</thead>
<tbody>
<tr><td>insert one, off</td><td>767/s</td><td>487/s</td><td>-</td><td>-</td><td>-</td><td>-</td><td>973/s</td><td>999/s</td><td><strong>1.0k/s</strong></td></tr>
<tr><td>insert one, returning</td><td>780/s</td><td>499/s</td><td>-</td><td>-</td><td>-</td><td>-</td><td>960/s</td><td>991/s</td><td><strong>993/s</strong></td></tr>
<tr><td>insert one, txn</td><td>404/s</td><td>265/s</td><td>-</td><td>-</td><td>-</td><td>-</td><td>761/s</td><td>776/s</td><td><strong>780/s</strong></td></tr>
</tbody>
</table>

=end html

=head4 Reads and writes without read_back

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th rowspan="2">Operation</th><th rowspan="2">DBIx::Class</th><th rowspan="2">DBIO</th><th rowspan="2">Rose::DB::Object</th><th rowspan="2">DBIx::DataModel</th><th colspan="2">Teng</th><th colspan="3">QuickORM</th></tr>
<tr><th>default</th><th>no ping</th><th>Identity</th><th>Scoped</th><th>Unchecked</th></tr>
</thead>
<tbody>
<tr><td>find one by key</td><td>990/s</td><td>634/s</td><td>3.1k/s</td><td>1.1k/s</td><td>1.4k/s</td><td>2.0k/s</td><td>3.2k/s</td><td>3.4k/s</td><td><strong>3.4k/s</strong></td></tr>
<tr><td>fetch all</td><td>79.5k/s</td><td>10.6k/s</td><td>39.3k/s</td><td>7.8k/s</td><td>48.9k/s</td><td>50.1k/s</td><td>84.7k/s</td><td>93.5k/s</td><td><strong>100.1k/s</strong></td></tr>
<tr><td>iterate</td><td>31.1k/s</td><td>8.2k/s</td><td>34.1k/s</td><td>7.1k/s</td><td>41.4k/s</td><td>40.8k/s</td><td>56.5k/s</td><td>60.2k/s</td><td><strong>63.2k/s</strong></td></tr>
<tr><td>follow a key to one row</td><td>817/s</td><td>542/s</td><td><strong>3.0k/s</strong></td><td>1.1k/s</td><td>-</td><td>-</td><td>2.5k/s</td><td>2.6k/s</td><td>2.6k/s</td></tr>
<tr><td>follow a key to one cached row</td><td>816/s</td><td>547/s</td><td>3.0k/s</td><td>1.1k/s</td><td>-</td><td>-</td><td><strong>8.4k/s</strong></td><td>2.6k/s</td><td>2.6k/s</td></tr>
<tr><td>follow a key back to many rows</td><td>769/s</td><td>376/s</td><td>968/s</td><td>461/s</td><td>-</td><td>-</td><td>1.5k/s</td><td>1.6k/s</td><td><strong>1.6k/s</strong></td></tr>
<tr><td>insert many (1000)</td><td>3.8k/s</td><td>3.6k/s</td><td>-</td><td>1.5k/s</td><td>15.7k/s</td><td><strong>15.9k/s</strong></td><td>15.8k/s</td><td>15.8k/s</td><td>15.8k/s</td></tr>
<tr><td>update many (1000)</td><td>79/s</td><td>50/s</td><td>78/s</td><td>81/s</td><td><strong>81/s</strong></td><td>52/s</td><td>52/s</td><td>52/s</td><td>52/s</td></tr>
<tr><td>delete one</td><td>2.2k/s</td><td>1.3k/s</td><td><strong>3.8k/s</strong></td><td>2.2k/s</td><td>1.8k/s</td><td>2.6k/s</td><td>2.8k/s</td><td>3.1k/s</td><td>3.1k/s</td></tr>
<tr><td>delete many (1000)</td><td>419/s</td><td>349/s</td><td>426/s</td><td>470/s</td><td>470/s</td><td><strong>532/s</strong></td><td>441/s</td><td>446/s</td><td>449/s</td></tr>
<tr><td>aggregate</td><td>58/s</td><td>10/s</td><td>-</td><td>48/s</td><td>50/s</td><td>51/s</td><td>70/s</td><td><strong>70/s</strong></td><td>70/s</td></tr>
<tr><td>join</td><td>3.5k/s</td><td>2.1k/s</td><td>15.4k/s</td><td>7.1k/s</td><td>-</td><td>-</td><td>14.0k/s</td><td>16.0k/s</td><td><strong>16.6k/s</strong></td></tr>
<tr><td>fetch documents without reading JSON</td><td>31.5k/s</td><td>10.5k/s</td><td>19.6k/s</td><td>3.6k/s</td><td>24.6k/s</td><td>24.9k/s</td><td>31.8k/s</td><td>33.2k/s</td><td><strong>34.0k/s</strong></td></tr>
<tr><td>fetch documents and read JSON</td><td>3.6k/s</td><td>2.9k/s</td><td>3.4k/s</td><td>3.5k/s</td><td>3.5k/s</td><td>3.5k/s</td><td>3.8k/s</td><td><strong>3.8k/s</strong></td><td>3.8k/s</td></tr>
<tr><td>count</td><td>320/s</td><td>298/s</td><td>365/s</td><td>360/s</td><td>377/s</td><td>405/s</td><td><strong>410/s</strong></td><td>410/s</td><td>410/s</td></tr>
</tbody>
</table>

=end html

=for comment generated end orms-net

=head1 SEE ALSO

=over 4

=item * L<DBIx::QuickORM::Manual::Optimizations> - The faster alternatives within QuickORM, and what each gives up.

=item * L<DBIx::QuickORM::Manual::DBIC> - The same tasks side by side with DBIx::Class, and startup times.

=item * L<DBIx::QuickORM::Manual::Caching> - What the row cache does.

=item * L<DBIx::QuickORM::Manual::ReadBack> - The C<read_back> modes.

=item * L<DBIx::QuickORM::Manual::Dialects> - What differs between the databases.

=back

=head1 SOURCE

The source code repository for DBIx-QuickORM can be found at
L<https://github.com/exodist/DBIx-QuickORM>.

=head1 MAINTAINERS

=over 4

=item Chad Granum E<lt>exodist7@gmail.comE<gt>

=back

=head1 AUTHORS

=over 4

=item Chad Granum E<lt>exodist7@gmail.comE<gt>

=back

=head1 COPYRIGHT

Copyright Chad Granum E<lt>exodist7@gmail.comE<gt>.

This program is free software; you can redistribute it and/or
modify it under the same terms as Perl itself.

See L<https://dev.perl.org/licenses/>

=cut
