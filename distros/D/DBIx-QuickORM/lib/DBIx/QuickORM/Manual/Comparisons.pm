package DBIx::QuickORM::Manual::Comparisons;
use strict;
use warnings;

our $VERSION = '0.000042';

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
four databases. The benchmarks were run on localhost, and on the same machine
over an emulated network link.

Use it to choose an ORM, a lookup table or a database, and to see when the
ORM's own speed stops mattering. For the faster alternatives within QuickORM, see
L<DBIx::QuickORM::Manual::Optimizations>.

The tables on this page are HTML, so C<perldoc> shows only their headings. Read
them on L<MetaCPAN|https://metacpan.org/pod/DBIx::QuickORM::Manual::Comparisons>.

=head1 AT A GLANCE

=head2 Features

=head3 Where QuickORM has more features

=over 4

=item * A row cache by default. C<Identity>, the default lookup table, keeps one copy of each row's data, so a repeated C<find()> by key sends no query while your code still has the row. Before each write, the ORM checks that the row data is canonical (L<DBIx::QuickORM::Manual::Glossary/canonical copy>) and was not rolled back. Rose::DB::Object has a row cache as an opt-in class.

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

=item * Reading many rows. Fetching all rows and iterating are 1.9x to 2.4x faster than Rose::DB::Object and Teng. Compared with DBIx::Class, fetching all rows is 1.2x faster, and iterating 2.4x to 2.6x.

=item * Finding a row by key: 8.0x to 14x faster than DBIx::Class, and 1.1x to 1.3x faster than Rose::DB::Object.

=item * A row already in cache. When a foreign key points to a row that C<Identity> has in its cache (L<DBIx::QuickORM::Manual::Caching>), following the key sends no query. Following a foreign key this way runs about 40,000 times a second, 1.5x to 2.8x faster than Rose::DB::Object, the next fastest, and 21x to 24x faster than DBIx::Class.

=item * Writes that read the row back with a C<SELECT> (C<txn>) are 4.0x to 8.4x faster than DBIx::Class. Only QuickORM uses C<UPDATE ... RETURNING>.

=item * Joins: 6.7x to 7.3x faster than DBIx::Class, and 1.20x to 1.25x faster than Rose::DB::Object.

=item * Inserting many rows. C<insert_many()> sends multi-row statements. On the three server databases (MariaDB, MySQL and PostgreSQL) it runs 2.4x to 4.1x faster than DBIx::Class and DBIO, 11x to 14x faster than DBIx::DataModel, and 1.1x to 1.2x faster than Teng.

=item * Reading JSON: 1.4x to 1.5x faster than DBIx::Class.

=item * Over a network. On the LAN, a multi-row insert stays within about 6% of its localhost rate, at 63,900 to 94,100 rows a second. That is 12x to 18x the rate of DBIx::Class, against 2.4x to 3.5x on localhost.

=back

=head3 Overall

This section compares C<Identity> with each other ORM on localhost. Above 1x,
QuickORM is faster.

=over 4

=item * Each figure is C<Identity>'s rate divided by the other ORM's rate, as a geometric mean over the operations both ORMs have.

=item * Each range runs from the lowest to the highest of the four databases.

=item * Writes of one row: the rows of the Autocommit, In TXN, Own TXN and Own savepoint tables.

=item * The other operations: the rows of the "Reads and writes without read_back" tables, except C<rebuild in process> and C<reconnect in process>, and except updating and deleting many rows, which are too noisy (see L</HOW THE BENCHMARKS WERE RUN>). Every geometric mean on this page leaves those out.

=back

The figures for each ORM:

=over 4

=item * DBIx::Class: 2.8x to 4.0x on writes of one row, 2.5x to 3.1x on the other operations

=item * DBIO: 5.9x to 8.5x on writes of one row, 5.3x to 7.9x on the other operations

=item * Rose::DB::Object: 1.05x to 1.22x on writes of one row, 1.4x to 1.6x on the other operations

=item * DBIx::DataModel: 2.0x to 2.6x on writes of one row, 3.6x to 5.8x on the other operations

=item * Teng: 1.15x to 1.7x on writes of one row, 1.3x to 1.8x on the other operations. With Teng's ping before each statement turned off (C<no_ping>), 1.04x to 1.4x on writes of one row and 1.25x to 1.7x on the other operations.

=back

=head3 Where other ORMs are faster

=over 4

=item * Rose::DB::Object updates one row 1.2x to 1.9x faster than QuickORM's fastest lookup table when nothing is read back. In the In TXN table it is 1.1x to 1.5x faster when the row is read back with a C<SELECT>. It deletes one row 1.1x to 1.3x faster. It follows a key to a row not in cache 1.1x to 1.25x faster than C<Identity>, and is about even with the fastest lookup table there.

=item * Teng inserts one row 1.2x faster than QuickORM's fastest lookup table on SQLite, when nothing is read back and each insert runs in its own transaction. Teng's C<fast_insert()> returns only the new key, and QuickORM returns a row object.

=item * With Teng's ping turned off (C<no_ping>), that lead grows to 1.3x. Teng is then also 1.1x faster on MariaDB in the Own TXN table, and on MariaDB and SQLite in the In TXN table.

=item * Against C<Identity>, Teng also updates one row 1.1x to 1.3x faster on SQLite when nothing is read back, and inserts one row 1.2x faster there in the In TXN table. With its ping turned off, it updates one row 1.1x to 1.4x faster on MariaDB, MySQL and SQLite.

=item * Teng deletes many rows 1.1x faster on PostgreSQL and SQLite.

=item * DBIx::DataModel and Teng read a DateTime field 1.2x to 1.4x faster than QuickORM and DBIx::Class. Rose::DB::Object reads it 1.2x to 1.5x faster on MariaDB, MySQL and SQLite.

=item * DBIx::Class is about even with QuickORM on reading a DateTime, and on fetching documents without reading their JSON.

=item * Rebuilding the ORM in a running process is 1.3x to 5.1x faster in Rose::DB::Object, DBIx::DataModel and Teng (with or without its ping) than in QuickORM's fastest lookup table. It is 1.15x faster in DBIx::Class than in that lookup table on the three servers, and about even on SQLite. That comparison is not like for like (see L</HOW THE BENCHMARKS WERE RUN>).

=back

=head3 Lookup tables

C<Identity>, the default, is the safest, and costs a little speed for it.
C<Scoped> is a good balance of transaction safety and speed. C<Unchecked> has
no safety net. Even C<Identity> is faster than DBIx::Class at the same work,
and its checks and its cache are useful. See L</LOOKUP TABLES>.

=head3 Databases

=over 4

=item * On localhost, SQLite is the fastest on 22 of the 31 operations measured on all four databases, not counting the two that rebuild or reconnect the ORM. It runs inside the process, with no server to reach.

=item * Of the three server databases on localhost, PostgreSQL is the fastest on writes of one row, at 1.06x the rate of MariaDB and 1.16x the rate of MySQL as a geometric mean. MariaDB is the fastest on the other operations, at 1.27x the rate of PostgreSQL and 1.75x the rate of MySQL. MySQL is the slowest of the three.

=item * On the LAN, the three are close on writes of one row: PostgreSQL runs at 1.02x the rate of MariaDB and 1.05x the rate of MySQL as a geometric mean. On the other operations MariaDB runs at 1.18x the rate of PostgreSQL and 1.58x the rate of MySQL.

=back

See L</DATABASES ON LOCALHOST> and L</OVER A NETWORK>.

=head3 Speed over a network

=over 4

=item * On the LAN, about 0.16 ms a round trip, the ORM's own speed still matters. C<Identity>'s lead over DBIx::Class, as a geometric mean over the operations measured both on localhost and on the LAN, is 2.03x to 2.32x, against 2.90x to 3.40x on localhost.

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

This table compares what each ORM can do. Each cell was checked against the
ORM's own documentation or source, at the versions in L</THE ORMS>.

=over 4

=item * C<opt-in> - You turn it on with an option, a class or a flag.

=item * C<with loader> - It needs the ORM's loader class.

=item * C<with add-on> - It needs a separate distribution.

=item * C<for some dbs> - The ORM does it on some databases, and not on others that could do it.

=item * C<*1> - See the note with that number below the table.

=back

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th>Feature</th><th>QuickORM</th><th>DBIx::Class</th><th>DBIO</th><th>Rose::DB::Object</th><th>DBIx::DataModel</th><th>Teng</th></tr>
</thead>
<tbody>
<tr><td>Reads the schema at run time</td><td>yes</td><td>with loader <a href="#feature-note-1">*1</a></td><td>no</td><td>with loader</td><td>no</td><td>with loader</td></tr>
<tr><td>Relationships</td><td>yes</td><td>yes</td><td>yes</td><td>yes</td><td>yes</td><td>no</td></tr>
<tr><td>Query object</td><td>yes</td><td>yes</td><td>yes</td><td>no</td><td>partial <a href="#feature-note-2">*2</a></td><td>no</td></tr>
<tr><td>Joins in one query</td><td>yes</td><td>yes</td><td>yes</td><td>yes</td><td>yes</td><td>partial <a href="#feature-note-3">*3</a></td></tr>
<tr><td>Row cache</td><td>yes</td><td>no</td><td>no</td><td>opt-in</td><td>no</td><td>no</td></tr>
<tr><td>Transactions</td><td>yes</td><td>yes</td><td>yes</td><td>yes</td><td>yes</td><td>yes</td></tr>
<tr><td>Nested transactions as savepoints</td><td>yes</td><td>opt-in</td><td>opt-in</td><td>no</td><td>no</td><td>no</td></tr>
<tr><td>INSERT ... RETURNING</td><td>yes</td><td>for some dbs</td><td>yes</td><td>no</td><td>opt-in <a href="#feature-note-4">*4</a></td><td>no</td></tr>
<tr><td>UPDATE ... RETURNING</td><td>for some dbs</td><td>no</td><td>no</td><td>no</td><td>no</td><td>no</td></tr>
<tr><td>Multi-row INSERT</td><td>yes</td><td>no <a href="#feature-note-5">*5</a></td><td>no <a href="#feature-note-5">*5</a></td><td>no</td><td>no <a href="#feature-note-5">*5</a></td><td>for some dbs</td></tr>
<tr><td>Upsert in one statement</td><td>for some dbs</td><td>no <a href="#feature-note-6">*6</a></td><td>for some dbs</td><td>for some dbs</td><td>no</td><td>no <a href="#feature-note-7">*7</a></td></tr>
<tr><td>Upsert of many rows in one call</td><td>yes</td><td>no</td><td>no</td><td>no</td><td>no</td><td>no</td></tr>
<tr><td>Update or delete by a condition</td><td>yes</td><td>yes</td><td>yes</td><td>yes</td><td>yes</td><td>yes</td></tr>
<tr><td>Aggregates and GROUP BY</td><td>yes</td><td>yes</td><td>yes</td><td>partial <a href="#feature-note-8">*8</a></td><td>yes</td><td>yes</td></tr>
<tr><td>Inflates only the fields that are read</td><td>yes</td><td>yes</td><td>yes</td><td>yes</td><td>no</td><td>yes</td></tr>
<tr><td>Rows as plain hashrefs</td><td>yes</td><td>yes</td><td>yes</td><td>no</td><td>yes</td><td>yes</td></tr>
<tr><td>Creates tables from the schema</td><td>yes</td><td>yes</td><td>yes</td><td>no</td><td>no</td><td>no</td></tr>
<tr><td>Ping before a statement</td><td>opt-in</td><td>no</td><td>no</td><td>no</td><td>no</td><td>yes</td></tr>
<tr><td>Update only if the row is unchanged</td><td>yes</td><td>no</td><td>no</td><td>no</td><td>no</td><td>partial <a href="#feature-note-9">*9</a></td></tr>
<tr><td>Background queries</td><td>yes</td><td>no</td><td>with add-on <a href="#feature-note-10">*10</a></td><td>no</td><td>no</td><td>no</td></tr>
<tr><td>Cached prepared statements</td><td>yes</td><td>yes</td><td>yes</td><td>yes</td><td>opt-in</td><td>no</td></tr>
<tr><td>Read replicas</td><td>yes</td><td>yes <a href="#feature-note-11">*11</a></td><td>yes</td><td>no</td><td>no</td><td>no</td></tr>
<tr><td>Failover to another primary</td><td>yes</td><td>no</td><td>no</td><td>no</td><td>no</td><td>no</td></tr>
<tr><td>Runs on DBD::MariaDB</td><td>yes</td><td>with add-on <a href="#feature-note-12">*12</a></td><td>yes</td><td>yes</td><td>yes</td><td>no</td></tr>
<tr><td>Databases</td><td>9 or more <a href="#feature-note-13">*13</a></td><td>many <a href="#feature-note-13">*13</a></td><td>12 <a href="#feature-note-13">*13</a></td><td>6 <a href="#feature-note-13">*13</a></td><td>any</td><td>any <a href="#feature-note-13">*13</a></td></tr>
</tbody>
</table>

=end html

B<NOTES:>

=over 4

=item 1.

DBIx::Class::Schema::Loader is a distribution of its own. The loaders of Rose::DB::Object and Teng come with them.

=for html <a id="feature-note-1"></a>

=item 2.

DBIx::DataModel has a statement object for selects only.

=for html <a id="feature-note-2"></a>

=item 3.

Teng joins through options of C<search()>, and returns the result as rows of one table.

=for html <a id="feature-note-3"></a>

=item 4.

DBIx::DataModel gets the key this way on PostgreSQL and Oracle. For other fields, name them with C<-returning>.

=for html <a id="feature-note-4"></a>

=item 5.

DBIx::Class, DBIO and DBIx::DataModel have a call that inserts many rows, but it runs one C<INSERT> for each row.

=for html <a id="feature-note-5"></a>

=item 6.

C<update_or_create()> reads the row and then writes it.

=for html <a id="feature-note-6"></a>

=item 7.

Teng's Replace plugin sends C<REPLACE INTO>, which deletes the old row.

=for html <a id="feature-note-7"></a>

=item 8.

Rose::DB::Object can count rows. It has no other aggregates.

=for html <a id="feature-note-8"></a>

=item 9.

With Teng, you add the C<WHERE> for the old values to C<update()> yourself.

=for html <a id="feature-note-9"></a>

=item 10.

DBIO has separate distributions for this, such as DBIO-Async and DBIO-Forked.

=for html <a id="feature-note-10"></a>

=item 11.

DBIx::Class marks its Replicated storage as beta.

=for html <a id="feature-note-11"></a>

=item 12.

DBIx::Class needs L<DBIx::Class::Storage::DBI::MariaDB>, a separate distribution.

=for html <a id="feature-note-12"></a>

=item 13.

These are the databases with direct support. QuickORM has nine dialects, and its generic dialect can run most other DBI databases. DBIO has a separate distribution for each. Teng reads generated keys only with DBD::mysql, DBD::Pg and DBD::SQLite.

=for html <a id="feature-note-13"></a>

=back

=head1 HOW THE BENCHMARKS WERE RUN

=over 4

=item * The localhost run and the network run were on 2026-12-29, on a laptop with an Intel i9-13900HX that ran nothing else, with QuickORM at commit 25e2c1998.

=item * Turbo was off, so the cores ran at a steady 2.2 GHz. The rates are lower than the same laptop gives with turbo on. Compare ratios, not rates.

=item * The database servers ran on three cores of their own, six hardware threads. The ORMs ran on one hardware thread of a fourth core, with that core's second hardware thread left idle. Everything else ran on other cores. Deep CPU idle states were off on the four cores of the servers and the ORMs, so waking a core added no delay to a round trip.

=item * On localhost the ORMs reached the servers over 127.0.0.1. For the network run, the servers and the ORMs were in two network namespaces on the same machine, joined by a virtual Ethernet pair. The link added 75 µs of delay in each direction, for a measured round trip of 0.16 ms.

=item * The other ORMs are the released versions in L</THE ORMS>. All the ORMs of a run had the same settings.

=item * MariaDB 12.3.4, MySQL 8.4.13, PostgreSQL 18.7 and SQLite 3.55.0, with throwaway servers keeping their data on tmpfs. The servers started once for each pass.

=item * Each scenario ran in a fresh process. A pass is the median of nine runs. Each rate is the median of three passes. Rates are operations a second.

=item * Each operation on one row runs 500 times in a run on localhost, or 200 times for the Own TXN and Own savepoint writes and for counts. On the LAN it runs 100 times.

=item * Setting up the tables is not timed. Each run copies the seed rows from tables kept on the server, so setup sends no rows over the link or through the added delay.

=item * The network run skipped four operations whose time goes to the ORM, not to the database: reading a DateTime, reading JSON, fetching users without reading JSON, and rebuilding in process.

=item * In the tables under L</OVER A NETWORK>, the best rate in each column group is in bold. In all the other tables, the best rate in each row is in bold. That includes the tables under L</ALL ORMS OVER A NETWORK>.

=item * A C<-> means the ORM has no form of that operation, or that the cell was not measured. For example, the network columns show C<-> for operations that the network run skipped. In a table with one column per database, C<-> means the database does not support that row. In the other tables, a row that the database does not support is left out.

=item * Writes run in four contexts, one table each. In the Autocommit table, no transaction is open. In the In TXN table, all the writes run in one transaction. In the Own TXN table, each write runs in a transaction of its own. In the Own savepoint table, one transaction is open, and each write runs in a nested transaction, which is a savepoint.

=item * A single cell can move by up to about 10% from one run to another, so a difference under 10% in one cell is about even. A geometric mean over many rows, or a figure measured many times, is steadier, so smaller differences are given for those.

=item * Writes of one row were steady. No cell varied by more than 9% between passes on localhost, or by more than 5% on the LAN.

=item * Deleting many rows is too noisy to use on MariaDB and MySQL. Between passes on localhost, it varied by 1.3x to 3.1x for four of the nine ORM columns on MariaDB, and by 1.5x to 1.8x for seven on MySQL. Raw DBI varied by 3.0x on MariaDB.

=item * Updating many rows on PostgreSQL is not usable either. The first ORM to run in a process gets about half the rate of the next one, whichever ORM it is. The columns with a rate of about 90 ran first in at least two of their three passes.

=item * On PostgreSQL, Rose::DB::Object's fetch of documents without reading JSON varied by 1.27x between passes on localhost. Inserting many rows on MySQL varied by 1.17x with C<Unchecked>.

=item * On the LAN, the same operations were too noisy to use: deleting many rows on MariaDB and MySQL, and updating many rows on PostgreSQL. Inserting many rows on MySQL varied by 1.24x with C<Identity>.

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

=item * C<Unchecked> has no safety net. It keeps no cache and does not check whether row data is current. The ORM still refuses to update or delete a row object that was deleted or never inserted, or whose insert was rolled back.

=back

These figures are rates compared with C<Identity>, on localhost, across all
four databases. Above 1x is faster than C<Identity>.

=over 4

=item * On writes of one row, C<Scoped> is 1.06x to 1.09x the rate of C<Identity> as a geometric mean for each database, and C<Unchecked> is 1.08x to 1.13x. Across every write row on every database, C<Scoped> runs at 1.03x to 1.16x and C<Unchecked> at 1.03x to 1.27x.

=item * Under C<Scoped> and C<Unchecked>, a C<find()> by key is 1.08x to 1.18x faster, a join 1.09x to 1.24x, fetching all rows 1.06x to 1.19x, iterating 1.07x to 1.14x, and deleting one row 1.12x to 1.23x.

=item * When a foreign key points to a row that C<Identity> has in cache, following it under C<Scoped> or C<Unchecked> is 1.6x to 2.9x slower, because they keep no cache and send a query.

=item * Counts, aggregates, DateTime reads, and inserts and updates of many rows are about even. Inserting many rows on MySQL measured 15% slower under C<Unchecked>, but that cell is noisy.

=back

Even C<Identity> is faster than DBIx::Class: 8.0x to 14x on a C<find()> by
key, 6.7x to 7.3x on a join, and 1.4x to 2.8x on writes of one row that read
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
sub-column in the tables is Teng with C<< no_ping => 1 >>. That makes Teng
faster by these geometric means:

=over 4

=item * On localhost - 1.04x to 1.21x over writes of one row, finds by key, deletes of one row and counts. The gain is largest on PostgreSQL.

=item * Over the LAN, where each ping is a round trip of its own - 1.59x to 1.68x on writes of one row, the most on PostgreSQL, and 1.19x to 1.28x on the other operations.

=back

=head1 ALL ORMS ON LOCALHOST

Each ORM is one column. Teng has a sub-column without its ping, and QuickORM
one per lookup table.

Rates are operations a second. Some rows count a different unit:

=over 4

=item * Per row: insert many, fetch all, iterate, join, read a DateTime, read JSON, and the three rows that fetch users or documents.

=item * Per call: update many, delete many, aggregate, rebuild in process, and reconnect in process.

=item * Per user: read a short list, of 5 posts each, and follow a key back to many rows, of 10 posts each.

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
<tr><td>insert one, off</td><td>4.2k/s</td><td>1.5k/s</td><td>7.1k/s</td><td>6.3k/s</td><td>10.2k/s</td><td><strong>12.0k/s</strong></td><td>10.6k/s</td><td>11.2k/s</td><td>11.3k/s</td></tr>
<tr><td>insert one, returning</td><td>-</td><td>1.6k/s</td><td>-</td><td>5.9k/s</td><td>-</td><td>-</td><td>9.9k/s</td><td>10.4k/s</td><td><strong>10.5k/s</strong></td></tr>
<tr><td>insert one, txn</td><td>980/s</td><td>565/s</td><td>3.3k/s</td><td>1.5k/s</td><td>3.1k/s</td><td>3.6k/s</td><td>5.1k/s</td><td>5.2k/s</td><td><strong>5.2k/s</strong></td></tr>
<tr><td>update one, off</td><td>5.6k/s</td><td>1.9k/s</td><td><strong>15.6k/s</strong></td><td>7.5k/s</td><td>10.6k/s</td><td>12.7k/s</td><td>10.6k/s</td><td>11.9k/s</td><td>12.3k/s</td></tr>
<tr><td>update one, txn</td><td>1.0k/s</td><td>599/s</td><td>4.7k/s</td><td>1.6k/s</td><td>3.2k/s</td><td>3.6k/s</td><td>5.0k/s</td><td>5.3k/s</td><td><strong>5.3k/s</strong></td></tr>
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
<tr><td>insert one, off</td><td>5.0k/s</td><td>1.7k/s</td><td>7.4k/s</td><td>6.5k/s</td><td>10.7k/s</td><td><strong>12.8k/s</strong></td><td>10.2k/s</td><td>10.9k/s</td><td>11.3k/s</td></tr>
<tr><td>insert one, returning</td><td>-</td><td>1.7k/s</td><td>-</td><td>6.0k/s</td><td>-</td><td>-</td><td>9.5k/s</td><td>10.1k/s</td><td><strong>10.4k/s</strong></td></tr>
<tr><td>insert one, txn</td><td>1.1k/s</td><td>633/s</td><td>4.6k/s</td><td>1.9k/s</td><td>4.4k/s</td><td>5.0k/s</td><td>6.4k/s</td><td>6.6k/s</td><td><strong>6.8k/s</strong></td></tr>
<tr><td>update one, off</td><td>7.0k/s</td><td>2.2k/s</td><td><strong>17.1k/s</strong></td><td>7.9k/s</td><td>11.3k/s</td><td>13.5k/s</td><td>10.8k/s</td><td>11.9k/s</td><td>12.7k/s</td></tr>
<tr><td>update one, txn</td><td>1.3k/s</td><td>685/s</td><td><strong>7.9k/s</strong></td><td>2.0k/s</td><td>4.4k/s</td><td>5.1k/s</td><td>6.4k/s</td><td>6.8k/s</td><td>7.0k/s</td></tr>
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
<tr><td>insert one, off</td><td>3.2k/s</td><td>1.3k/s</td><td>4.6k/s</td><td>4.1k/s</td><td>5.6k/s</td><td><strong>6.7k/s</strong></td><td>5.6k/s</td><td>5.9k/s</td><td>6.0k/s</td></tr>
<tr><td>insert one, returning</td><td>-</td><td>1.3k/s</td><td>-</td><td>3.9k/s</td><td>-</td><td>-</td><td>5.4k/s</td><td>5.7k/s</td><td><strong>5.8k/s</strong></td></tr>
<tr><td>insert one, txn</td><td>984/s</td><td>567/s</td><td>3.3k/s</td><td>1.5k/s</td><td>3.1k/s</td><td>3.6k/s</td><td>4.2k/s</td><td>4.4k/s</td><td><strong>4.4k/s</strong></td></tr>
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
<tr><td>insert one, off</td><td>3.4k/s</td><td>1.4k/s</td><td>-</td><td>-</td><td>-</td><td>-</td><td>5.7k/s</td><td>6.1k/s</td><td><strong>6.1k/s</strong></td></tr>
<tr><td>insert one, returning</td><td>-</td><td>1.4k/s</td><td>-</td><td>-</td><td>-</td><td>-</td><td>5.4k/s</td><td>5.8k/s</td><td><strong>5.9k/s</strong></td></tr>
<tr><td>insert one, txn</td><td>994/s</td><td>568/s</td><td>-</td><td>-</td><td>-</td><td>-</td><td>4.2k/s</td><td>4.5k/s</td><td><strong>4.6k/s</strong></td></tr>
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
<tr><td>find one by key</td><td>2.3k/s</td><td>1.3k/s</td><td>20.0k/s</td><td>3.5k/s</td><td>10.2k/s</td><td>12.0k/s</td><td>25.3k/s</td><td>28.3k/s</td><td><strong>28.7k/s</strong></td></tr>
<tr><td>fetch all</td><td>250.8k/s</td><td>32.2k/s</td><td>129.4k/s</td><td>26.8k/s</td><td>139.1k/s</td><td>141.6k/s</td><td>313.2k/s</td><td>346.6k/s</td><td><strong>365.5k/s</strong></td></tr>
<tr><td>iterate</td><td>96.5k/s</td><td>25.8k/s</td><td>117.8k/s</td><td>25.7k/s</td><td>113.0k/s</td><td>110.1k/s</td><td>249.3k/s</td><td>266.3k/s</td><td><strong>282.5k/s</strong></td></tr>
<tr><td>read a short list</td><td>2.2k/s</td><td>1.0k/s</td><td>4.2k/s</td><td>1.7k/s</td><td>6.5k/s</td><td>7.2k/s</td><td>6.8k/s</td><td>7.2k/s</td><td><strong>7.3k/s</strong></td></tr>
<tr><td>follow a key to one row</td><td>1.8k/s</td><td>1.0k/s</td><td>19.0k/s</td><td>3.4k/s</td><td>-</td><td>-</td><td>16.9k/s</td><td>19.1k/s</td><td><strong>19.3k/s</strong></td></tr>
<tr><td>follow a key to one cached row</td><td>1.8k/s</td><td>1.0k/s</td><td>18.8k/s</td><td>3.4k/s</td><td>-</td><td>-</td><td><strong>40.2k/s</strong></td><td>19.0k/s</td><td>19.1k/s</td></tr>
<tr><td>follow a key back to many rows</td><td>1.7k/s</td><td>804/s</td><td>3.7k/s</td><td>1.4k/s</td><td>-</td><td>-</td><td>8.7k/s</td><td>9.8k/s</td><td><strong>9.9k/s</strong></td></tr>
<tr><td>insert many (1000)</td><td>27.1k/s</td><td>23.7k/s</td><td>-</td><td>7.1k/s</td><td>83.7k/s</td><td>83.7k/s</td><td>96.0k/s</td><td><strong>96.1k/s</strong></td><td>95.5k/s</td></tr>
<tr><td>update many (1000)</td><td>283/s</td><td>258/s</td><td>283/s</td><td>295/s</td><td>303/s</td><td><strong>303/s</strong></td><td>302/s</td><td>300/s</td><td>301/s</td></tr>
<tr><td>delete one</td><td>7.1k/s</td><td>3.8k/s</td><td><strong>21.0k/s</strong></td><td>11.5k/s</td><td>13.1k/s</td><td>16.3k/s</td><td>14.5k/s</td><td>16.9k/s</td><td>17.2k/s</td></tr>
<tr><td>delete many (1000)</td><td>66/s</td><td>82/s</td><td>69/s</td><td>67/s</td><td>85/s</td><td><strong>89/s</strong></td><td>80/s</td><td>79/s</td><td>80/s</td></tr>
<tr><td>aggregate</td><td>305/s</td><td>33/s</td><td>-</td><td>220/s</td><td>217/s</td><td>223/s</td><td>489/s</td><td><strong>491/s</strong></td><td>490/s</td></tr>
<tr><td>join</td><td>8.9k/s</td><td>5.4k/s</td><td>52.0k/s</td><td>24.8k/s</td><td>-</td><td>-</td><td>65.0k/s</td><td>70.8k/s</td><td><strong>72.9k/s</strong></td></tr>
<tr><td>read a DateTime</td><td>17.4k/s</td><td>10.8k/s</td><td>22.0k/s</td><td>24.7k/s</td><td>24.9k/s</td><td><strong>24.9k/s</strong></td><td>18.1k/s</td><td>18.6k/s</td><td>18.4k/s</td></tr>
<tr><td>read JSON</td><td>132.6k/s</td><td>28.7k/s</td><td>84.9k/s</td><td>25.3k/s</td><td>123.1k/s</td><td>128.0k/s</td><td>202.5k/s</td><td>218.2k/s</td><td><strong>232.5k/s</strong></td></tr>
<tr><td>fetch users without reading JSON</td><td>252.5k/s</td><td>32.0k/s</td><td>107.5k/s</td><td>25.5k/s</td><td>129.1k/s</td><td>127.3k/s</td><td>303.7k/s</td><td>325.8k/s</td><td><strong>355.1k/s</strong></td></tr>
<tr><td>fetch documents without reading JSON</td><td>77.7k/s</td><td>28.3k/s</td><td>62.7k/s</td><td>10.1k/s</td><td>62.7k/s</td><td>63.7k/s</td><td>76.9k/s</td><td>78.9k/s</td><td><strong>80.3k/s</strong></td></tr>
<tr><td>fetch documents and read JSON</td><td>9.7k/s</td><td>8.1k/s</td><td>9.8k/s</td><td>9.5k/s</td><td>9.5k/s</td><td>9.9k/s</td><td>10.9k/s</td><td>10.9k/s</td><td><strong>11.1k/s</strong></td></tr>
<tr><td>count</td><td>2.7k/s</td><td>1.9k/s</td><td>7.2k/s</td><td>6.2k/s</td><td>18.0k/s</td><td>24.7k/s</td><td>29.2k/s</td><td><strong>29.5k/s</strong></td><td>29.3k/s</td></tr>
<tr><td>rebuild in process (not like for like)</td><td>752/s</td><td>528/s</td><td>2.2k/s</td><td>1.2k/s</td><td>3.1k/s</td><td><strong>3.3k/s</strong></td><td>646/s</td><td>645/s</td><td>650/s</td></tr>
<tr><td>reconnect in process</td><td>995/s</td><td>708/s</td><td>-</td><td>-</td><td>-</td><td>-</td><td>1.3k/s</td><td>1.3k/s</td><td><strong>1.3k/s</strong></td></tr>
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
<tr><td>insert one, off</td><td>3.8k/s</td><td>1.6k/s</td><td>6.2k/s</td><td>5.5k/s</td><td>8.2k/s</td><td>9.3k/s</td><td>9.1k/s</td><td>9.4k/s</td><td><strong>9.6k/s</strong></td></tr>
<tr><td>insert one, txn</td><td>955/s</td><td>578/s</td><td>3.0k/s</td><td>1.4k/s</td><td>2.8k/s</td><td>3.2k/s</td><td>4.5k/s</td><td>4.6k/s</td><td><strong>4.7k/s</strong></td></tr>
<tr><td>update one, off</td><td>4.9k/s</td><td>1.9k/s</td><td><strong>11.6k/s</strong></td><td>6.4k/s</td><td>8.6k/s</td><td>9.8k/s</td><td>8.6k/s</td><td>9.4k/s</td><td>9.6k/s</td></tr>
<tr><td>update one, txn</td><td>991/s</td><td>591/s</td><td>4.1k/s</td><td>1.5k/s</td><td>2.8k/s</td><td>3.2k/s</td><td>4.3k/s</td><td>4.5k/s</td><td><strong>4.6k/s</strong></td></tr>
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
<tr><td>insert one, off</td><td>4.9k/s</td><td>2.0k/s</td><td>7.1k/s</td><td>6.2k/s</td><td>10.0k/s</td><td><strong>11.8k/s</strong></td><td>10.2k/s</td><td>11.0k/s</td><td>11.3k/s</td></tr>
<tr><td>insert one, txn</td><td>1.2k/s</td><td>665/s</td><td>4.5k/s</td><td>1.9k/s</td><td>4.3k/s</td><td>5.0k/s</td><td>6.3k/s</td><td>6.5k/s</td><td><strong>6.6k/s</strong></td></tr>
<tr><td>update one, off</td><td>6.9k/s</td><td>2.3k/s</td><td><strong>16.1k/s</strong></td><td>7.6k/s</td><td>10.7k/s</td><td>12.9k/s</td><td>10.4k/s</td><td>11.3k/s</td><td>11.9k/s</td></tr>
<tr><td>update one, txn</td><td>1.3k/s</td><td>696/s</td><td><strong>7.7k/s</strong></td><td>2.0k/s</td><td>4.4k/s</td><td>5.1k/s</td><td>6.2k/s</td><td>6.5k/s</td><td>6.7k/s</td></tr>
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
<tr><td>insert one, off</td><td>2.8k/s</td><td>1.4k/s</td><td>4.0k/s</td><td>3.7k/s</td><td>4.7k/s</td><td><strong>5.5k/s</strong></td><td>5.0k/s</td><td>5.3k/s</td><td>5.3k/s</td></tr>
<tr><td>insert one, txn</td><td>957/s</td><td>581/s</td><td>3.0k/s</td><td>1.4k/s</td><td>2.8k/s</td><td>3.2k/s</td><td>3.8k/s</td><td>4.0k/s</td><td><strong>4.0k/s</strong></td></tr>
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
<tr><td>insert one, off</td><td>3.2k/s</td><td>1.5k/s</td><td>-</td><td>-</td><td>-</td><td>-</td><td>5.5k/s</td><td>5.9k/s</td><td><strong>6.0k/s</strong></td></tr>
<tr><td>insert one, txn</td><td>991/s</td><td>598/s</td><td>-</td><td>-</td><td>-</td><td>-</td><td>4.1k/s</td><td>4.4k/s</td><td><strong>4.4k/s</strong></td></tr>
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
<tr><td>find one by key</td><td>2.2k/s</td><td>1.2k/s</td><td>15.5k/s</td><td>3.3k/s</td><td>8.7k/s</td><td>10.1k/s</td><td>17.5k/s</td><td>18.9k/s</td><td><strong>19.1k/s</strong></td></tr>
<tr><td>fetch all</td><td>237.6k/s</td><td>31.5k/s</td><td>124.8k/s</td><td>26.4k/s</td><td>134.8k/s</td><td>140.0k/s</td><td>290.1k/s</td><td>306.1k/s</td><td><strong>335.6k/s</strong></td></tr>
<tr><td>iterate</td><td>94.7k/s</td><td>25.5k/s</td><td>112.1k/s</td><td>25.4k/s</td><td>109.1k/s</td><td>109.6k/s</td><td>227.4k/s</td><td>243.1k/s</td><td><strong>258.4k/s</strong></td></tr>
<tr><td>read a short list</td><td>2.0k/s</td><td>1.0k/s</td><td>3.7k/s</td><td>1.6k/s</td><td>5.4k/s</td><td><strong>5.9k/s</strong></td><td>5.6k/s</td><td>5.8k/s</td><td>5.8k/s</td></tr>
<tr><td>follow a key to one row</td><td>1.7k/s</td><td>1.0k/s</td><td><strong>14.6k/s</strong></td><td>3.2k/s</td><td>-</td><td>-</td><td>12.5k/s</td><td>13.8k/s</td><td>13.9k/s</td></tr>
<tr><td>follow a key to one cached row</td><td>1.7k/s</td><td>1.0k/s</td><td>14.5k/s</td><td>3.3k/s</td><td>-</td><td>-</td><td><strong>40.4k/s</strong></td><td>13.8k/s</td><td>14.0k/s</td></tr>
<tr><td>follow a key back to many rows</td><td>1.6k/s</td><td>783/s</td><td>3.3k/s</td><td>1.3k/s</td><td>-</td><td>-</td><td>6.6k/s</td><td>7.2k/s</td><td><strong>7.3k/s</strong></td></tr>
<tr><td>insert many (1000)</td><td>23.0k/s</td><td>20.7k/s</td><td>-</td><td>6.0k/s</td><td>71.6k/s</td><td>71.9k/s</td><td>79.6k/s</td><td><strong>80.3k/s</strong></td><td>67.3k/s</td></tr>
<tr><td>update many (1000)</td><td>169/s</td><td>162/s</td><td>170/s</td><td>175/s</td><td>174/s</td><td><strong>178/s</strong></td><td>176/s</td><td>176/s</td><td>175/s</td></tr>
<tr><td>delete one</td><td>6.1k/s</td><td>3.5k/s</td><td><strong>13.4k/s</strong></td><td>9.1k/s</td><td>10.0k/s</td><td>11.7k/s</td><td>10.7k/s</td><td>11.9k/s</td><td>12.1k/s</td></tr>
<tr><td>delete many (1000)</td><td>187/s</td><td>127/s</td><td>138/s</td><td>201/s</td><td><strong>220/s</strong></td><td>207/s</td><td>153/s</td><td>142/s</td><td>131/s</td></tr>
<tr><td>aggregate</td><td>72/s</td><td>24/s</td><td>-</td><td>65/s</td><td>66/s</td><td>65/s</td><td>79/s</td><td><strong>80/s</strong></td><td>79/s</td></tr>
<tr><td>join</td><td>8.8k/s</td><td>5.4k/s</td><td>50.4k/s</td><td>24.8k/s</td><td>-</td><td>-</td><td>61.2k/s</td><td>69.3k/s</td><td><strong>73.6k/s</strong></td></tr>
<tr><td>read a DateTime</td><td>17.4k/s</td><td>10.5k/s</td><td>21.7k/s</td><td><strong>24.8k/s</strong></td><td>24.5k/s</td><td>24.2k/s</td><td>17.5k/s</td><td>18.7k/s</td><td>18.0k/s</td></tr>
<tr><td>read JSON</td><td>119.5k/s</td><td>28.3k/s</td><td>80.2k/s</td><td>24.8k/s</td><td>110.8k/s</td><td>114.4k/s</td><td>163.5k/s</td><td>173.7k/s</td><td><strong>179.1k/s</strong></td></tr>
<tr><td>fetch users without reading JSON</td><td>213.8k/s</td><td>31.3k/s</td><td>100.5k/s</td><td>25.1k/s</td><td>121.4k/s</td><td>122.5k/s</td><td>221.9k/s</td><td>237.9k/s</td><td><strong>250.2k/s</strong></td></tr>
<tr><td>fetch documents without reading JSON</td><td><strong>17.4k/s</strong></td><td>12.6k/s</td><td>16.1k/s</td><td>6.9k/s</td><td>16.4k/s</td><td>16.5k/s</td><td>17.1k/s</td><td>17.2k/s</td><td>17.3k/s</td></tr>
<tr><td>fetch documents and read JSON</td><td>6.8k/s</td><td>5.8k/s</td><td>6.5k/s</td><td>6.5k/s</td><td>6.4k/s</td><td>6.6k/s</td><td>7.3k/s</td><td><strong>7.3k/s</strong></td><td>7.2k/s</td></tr>
<tr><td>count</td><td>779/s</td><td>698/s</td><td>965/s</td><td>945/s</td><td>1.1k/s</td><td>1.1k/s</td><td>1.1k/s</td><td><strong>1.1k/s</strong></td><td>1.1k/s</td></tr>
<tr><td>rebuild in process (not like for like)</td><td>715/s</td><td>502/s</td><td>2.0k/s</td><td>1.2k/s</td><td>2.5k/s</td><td><strong>2.6k/s</strong></td><td>609/s</td><td>605/s</td><td>614/s</td></tr>
<tr><td>reconnect in process</td><td>943/s</td><td>672/s</td><td>-</td><td>-</td><td>-</td><td>-</td><td>1.1k/s</td><td>1.1k/s</td><td><strong>1.2k/s</strong></td></tr>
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
<tr><td>insert one, off</td><td>3.8k/s</td><td>1.6k/s</td><td>4.9k/s</td><td>5.2k/s</td><td>6.1k/s</td><td>7.8k/s</td><td>10.8k/s</td><td>11.4k/s</td><td><strong>11.6k/s</strong></td></tr>
<tr><td>insert one, returning</td><td>4.0k/s</td><td>1.7k/s</td><td>-</td><td>5.2k/s</td><td>-</td><td>-</td><td>10.4k/s</td><td>11.0k/s</td><td><strong>11.2k/s</strong></td></tr>
<tr><td>insert one, txn</td><td>1.0k/s</td><td>606/s</td><td>3.1k/s</td><td>1.4k/s</td><td>2.6k/s</td><td>3.1k/s</td><td>5.6k/s</td><td>5.8k/s</td><td><strong>5.8k/s</strong></td></tr>
<tr><td>update one, off</td><td>6.3k/s</td><td>2.1k/s</td><td><strong>17.9k/s</strong></td><td>6.8k/s</td><td>8.9k/s</td><td>10.8k/s</td><td>11.2k/s</td><td>12.8k/s</td><td>13.1k/s</td></tr>
<tr><td>update one, returning</td><td>-</td><td>-</td><td>-</td><td>-</td><td>-</td><td>-</td><td>9.7k/s</td><td>10.9k/s</td><td><strong>10.9k/s</strong></td></tr>
<tr><td>update one, txn</td><td>1.1k/s</td><td>648/s</td><td><strong>6.2k/s</strong></td><td>1.5k/s</td><td>3.0k/s</td><td>3.6k/s</td><td>5.6k/s</td><td>5.9k/s</td><td>5.9k/s</td></tr>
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
<tr><td>insert one, off</td><td>4.4k/s</td><td>1.8k/s</td><td>5.1k/s</td><td>5.4k/s</td><td>6.4k/s</td><td>8.2k/s</td><td>10.3k/s</td><td>11.2k/s</td><td><strong>11.3k/s</strong></td></tr>
<tr><td>insert one, returning</td><td>4.7k/s</td><td>1.9k/s</td><td>-</td><td>5.4k/s</td><td>-</td><td>-</td><td>9.9k/s</td><td>10.7k/s</td><td><strong>11.0k/s</strong></td></tr>
<tr><td>insert one, txn</td><td>1.2k/s</td><td>655/s</td><td>3.8k/s</td><td>1.6k/s</td><td>3.1k/s</td><td>3.8k/s</td><td>7.1k/s</td><td>7.5k/s</td><td><strong>7.6k/s</strong></td></tr>
<tr><td>update one, off</td><td>8.4k/s</td><td>2.5k/s</td><td><strong>20.4k/s</strong></td><td>7.2k/s</td><td>9.8k/s</td><td>11.3k/s</td><td>11.8k/s</td><td>12.9k/s</td><td>13.9k/s</td></tr>
<tr><td>update one, returning</td><td>-</td><td>-</td><td>-</td><td>-</td><td>-</td><td>-</td><td>10.1k/s</td><td>10.9k/s</td><td><strong>11.6k/s</strong></td></tr>
<tr><td>update one, txn</td><td>1.4k/s</td><td>722/s</td><td><strong>10.1k/s</strong></td><td>1.9k/s</td><td>3.9k/s</td><td>4.6k/s</td><td>7.5k/s</td><td>7.9k/s</td><td>8.2k/s</td></tr>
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
<tr><td>insert one, off</td><td>3.1k/s</td><td>1.4k/s</td><td>3.9k/s</td><td>3.9k/s</td><td>4.4k/s</td><td>5.8k/s</td><td>5.6k/s</td><td>5.9k/s</td><td><strong>6.0k/s</strong></td></tr>
<tr><td>insert one, returning</td><td>3.2k/s</td><td>1.5k/s</td><td>-</td><td>3.9k/s</td><td>-</td><td>-</td><td>5.5k/s</td><td>5.8k/s</td><td><strong>5.8k/s</strong></td></tr>
<tr><td>insert one, txn</td><td>997/s</td><td>600/s</td><td>3.1k/s</td><td>1.4k/s</td><td>2.5k/s</td><td>3.1k/s</td><td>4.5k/s</td><td>4.7k/s</td><td><strong>4.8k/s</strong></td></tr>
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
<tr><td>insert one, off</td><td>3.0k/s</td><td>1.4k/s</td><td>-</td><td>-</td><td>-</td><td>-</td><td>5.6k/s</td><td>6.1k/s</td><td><strong>6.1k/s</strong></td></tr>
<tr><td>insert one, returning</td><td>3.1k/s</td><td>1.4k/s</td><td>-</td><td>-</td><td>-</td><td>-</td><td>5.5k/s</td><td>5.9k/s</td><td><strong>6.1k/s</strong></td></tr>
<tr><td>insert one, txn</td><td>1.0k/s</td><td>594/s</td><td>-</td><td>-</td><td>-</td><td>-</td><td>4.5k/s</td><td>4.8k/s</td><td><strong>4.9k/s</strong></td></tr>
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
<tr><td>find one by key</td><td>2.3k/s</td><td>1.3k/s</td><td>19.7k/s</td><td>3.1k/s</td><td>7.8k/s</td><td>9.3k/s</td><td>22.4k/s</td><td>24.9k/s</td><td><strong>25.1k/s</strong></td></tr>
<tr><td>fetch all</td><td>236.3k/s</td><td>31.8k/s</td><td>126.8k/s</td><td>24.3k/s</td><td>136.8k/s</td><td>135.4k/s</td><td>284.9k/s</td><td>307.7k/s</td><td><strong>329.7k/s</strong></td></tr>
<tr><td>iterate</td><td>96.3k/s</td><td>25.5k/s</td><td>113.3k/s</td><td>22.4k/s</td><td>119.3k/s</td><td>116.7k/s</td><td>227.4k/s</td><td>249.4k/s</td><td><strong>257.2k/s</strong></td></tr>
<tr><td>read a short list</td><td>2.2k/s</td><td>1.1k/s</td><td>3.6k/s</td><td>1.5k/s</td><td>5.2k/s</td><td><strong>5.9k/s</strong></td><td>5.5k/s</td><td>5.8k/s</td><td>5.8k/s</td></tr>
<tr><td>follow a key to one row</td><td>1.8k/s</td><td>1.1k/s</td><td><strong>18.4k/s</strong></td><td>2.9k/s</td><td>-</td><td>-</td><td>15.5k/s</td><td>17.3k/s</td><td>17.5k/s</td></tr>
<tr><td>follow a key to one cached row</td><td>1.8k/s</td><td>1.1k/s</td><td>18.5k/s</td><td>2.9k/s</td><td>-</td><td>-</td><td><strong>39.8k/s</strong></td><td>17.2k/s</td><td>17.6k/s</td></tr>
<tr><td>follow a key back to many rows</td><td>1.7k/s</td><td>809/s</td><td>3.4k/s</td><td>1.2k/s</td><td>-</td><td>-</td><td>8.2k/s</td><td>9.1k/s</td><td><strong>9.5k/s</strong></td></tr>
<tr><td>insert many (1000)</td><td>27.0k/s</td><td>24.9k/s</td><td>-</td><td>5.7k/s</td><td>53.8k/s</td><td>54.4k/s</td><td><strong>64.7k/s</strong></td><td>64.4k/s</td><td>64.5k/s</td></tr>
<tr><td>update many (1000)</td><td>188/s</td><td>86/s</td><td>185/s</td><td>192/s</td><td><strong>194/s</strong></td><td>90/s</td><td>90/s</td><td>90/s</td><td>87/s</td></tr>
<tr><td>delete one</td><td>8.8k/s</td><td>4.3k/s</td><td><strong>27.4k/s</strong></td><td>10.9k/s</td><td>11.9k/s</td><td>15.3k/s</td><td>17.4k/s</td><td>20.9k/s</td><td>21.5k/s</td></tr>
<tr><td>delete many (1000)</td><td>1.1k/s</td><td>865/s</td><td>1.1k/s</td><td>1.3k/s</td><td>1.4k/s</td><td><strong>1.5k/s</strong></td><td>1.3k/s</td><td>1.3k/s</td><td>1.3k/s</td></tr>
<tr><td>aggregate</td><td>215/s</td><td>31/s</td><td>-</td><td>174/s</td><td>164/s</td><td>163/s</td><td><strong>299/s</strong></td><td>297/s</td><td>295/s</td></tr>
<tr><td>join</td><td>8.8k/s</td><td>5.4k/s</td><td>49.1k/s</td><td>22.1k/s</td><td>-</td><td>-</td><td>58.9k/s</td><td>67.8k/s</td><td><strong>72.9k/s</strong></td></tr>
<tr><td>read a DateTime</td><td>16.7k/s</td><td>10.7k/s</td><td>18.3k/s</td><td><strong>22.5k/s</strong></td><td>21.8k/s</td><td>22.0k/s</td><td>17.1k/s</td><td>17.3k/s</td><td>17.7k/s</td></tr>
<tr><td>read JSON</td><td>128.7k/s</td><td>28.5k/s</td><td>81.4k/s</td><td>23.1k/s</td><td>119.8k/s</td><td>118.2k/s</td><td>191.3k/s</td><td>204.5k/s</td><td><strong>214.1k/s</strong></td></tr>
<tr><td>fetch users without reading JSON</td><td>238.5k/s</td><td>31.8k/s</td><td>102.4k/s</td><td>22.8k/s</td><td>122.2k/s</td><td>126.4k/s</td><td>276.5k/s</td><td>298.5k/s</td><td><strong>320.2k/s</strong></td></tr>
<tr><td>fetch documents without reading JSON</td><td>88.9k/s</td><td>30.1k/s</td><td>58.6k/s</td><td>9.9k/s</td><td>67.9k/s</td><td>68.9k/s</td><td>95.5k/s</td><td>97.2k/s</td><td><strong>99.5k/s</strong></td></tr>
<tr><td>fetch documents and read JSON</td><td>10.2k/s</td><td>8.3k/s</td><td>9.8k/s</td><td>9.8k/s</td><td>9.8k/s</td><td>9.8k/s</td><td><strong>11.4k/s</strong></td><td>11.1k/s</td><td>11.3k/s</td></tr>
<tr><td>count</td><td>1.3k/s</td><td>1.1k/s</td><td>1.8k/s</td><td>1.8k/s</td><td>2.1k/s</td><td>2.2k/s</td><td><strong>2.2k/s</strong></td><td>2.2k/s</td><td>2.2k/s</td></tr>
<tr><td>rebuild in process (not like for like)</td><td>283/s</td><td>247/s</td><td><strong>366/s</strong></td><td>319/s</td><td>359/s</td><td>362/s</td><td>246/s</td><td>242/s</td><td>245/s</td></tr>
<tr><td>reconnect in process</td><td>307/s</td><td>275/s</td><td>-</td><td>-</td><td>-</td><td>-</td><td>315/s</td><td><strong>316/s</strong></td><td>316/s</td></tr>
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
<tr><td>insert one, off</td><td>3.9k/s</td><td>1.4k/s</td><td>6.8k/s</td><td>6.0k/s</td><td>11.0k/s</td><td>11.4k/s</td><td>10.9k/s</td><td>11.5k/s</td><td><strong>11.5k/s</strong></td></tr>
<tr><td>insert one, returning</td><td>-</td><td>1.5k/s</td><td>-</td><td>5.4k/s</td><td>-</td><td>-</td><td>10.7k/s</td><td>11.2k/s</td><td><strong>11.3k/s</strong></td></tr>
<tr><td>insert one, txn</td><td>1.1k/s</td><td>595/s</td><td>4.5k/s</td><td>1.5k/s</td><td>4.7k/s</td><td>4.8k/s</td><td>8.2k/s</td><td><strong>8.5k/s</strong></td><td>8.5k/s</td></tr>
<tr><td>update one, off</td><td>5.9k/s</td><td>1.9k/s</td><td><strong>18.8k/s</strong></td><td>7.6k/s</td><td>13.1k/s</td><td>13.5k/s</td><td>11.8k/s</td><td>13.5k/s</td><td>13.9k/s</td></tr>
<tr><td>update one, returning</td><td>-</td><td>-</td><td>-</td><td>-</td><td>-</td><td>-</td><td>9.8k/s</td><td>11.0k/s</td><td><strong>11.2k/s</strong></td></tr>
<tr><td>update one, txn</td><td>1.1k/s</td><td>644/s</td><td><strong>9.4k/s</strong></td><td>1.6k/s</td><td>5.0k/s</td><td>5.2k/s</td><td>8.2k/s</td><td>9.0k/s</td><td>9.2k/s</td></tr>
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
<tr><td>insert one, off</td><td>5.7k/s</td><td>1.9k/s</td><td>9.0k/s</td><td>7.7k/s</td><td>17.3k/s</td><td><strong>18.2k/s</strong></td><td>14.5k/s</td><td>16.0k/s</td><td>16.5k/s</td></tr>
<tr><td>insert one, returning</td><td>-</td><td>1.9k/s</td><td>-</td><td>6.9k/s</td><td>-</td><td>-</td><td>14.1k/s</td><td>15.4k/s</td><td><strong>16.1k/s</strong></td></tr>
<tr><td>insert one, txn</td><td>1.3k/s</td><td>690/s</td><td>6.7k/s</td><td>2.1k/s</td><td>6.7k/s</td><td>6.9k/s</td><td>11.2k/s</td><td>12.1k/s</td><td><strong>12.5k/s</strong></td></tr>
<tr><td>update one, off</td><td>9.6k/s</td><td>2.7k/s</td><td><strong>41.0k/s</strong></td><td>10.1k/s</td><td>21.6k/s</td><td>22.9k/s</td><td>16.7k/s</td><td>19.3k/s</td><td>21.1k/s</td></tr>
<tr><td>update one, returning</td><td>-</td><td>-</td><td>-</td><td>-</td><td>-</td><td>-</td><td>13.4k/s</td><td>14.8k/s</td><td><strong>16.1k/s</strong></td></tr>
<tr><td>update one, txn</td><td>1.5k/s</td><td>759/s</td><td><strong>20.3k/s</strong></td><td>2.3k/s</td><td>7.3k/s</td><td>7.6k/s</td><td>11.7k/s</td><td>13.0k/s</td><td>13.9k/s</td></tr>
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
<tr><td>insert one, off</td><td>3.5k/s</td><td>1.3k/s</td><td>5.7k/s</td><td>4.9k/s</td><td>9.2k/s</td><td><strong>9.8k/s</strong></td><td>6.8k/s</td><td>7.3k/s</td><td>7.5k/s</td></tr>
<tr><td>insert one, returning</td><td>-</td><td>1.4k/s</td><td>-</td><td>4.3k/s</td><td>-</td><td>-</td><td>6.6k/s</td><td>7.1k/s</td><td><strong>7.3k/s</strong></td></tr>
<tr><td>insert one, txn</td><td>1.1k/s</td><td>588/s</td><td>4.6k/s</td><td>1.5k/s</td><td>4.7k/s</td><td>4.9k/s</td><td>5.9k/s</td><td>6.3k/s</td><td><strong>6.5k/s</strong></td></tr>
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
<tr><td>insert one, off</td><td>3.3k/s</td><td>1.3k/s</td><td>-</td><td>-</td><td>-</td><td>-</td><td>8.6k/s</td><td>9.6k/s</td><td><strong>9.9k/s</strong></td></tr>
<tr><td>insert one, returning</td><td>-</td><td>1.3k/s</td><td>-</td><td>-</td><td>-</td><td>-</td><td>8.5k/s</td><td>9.4k/s</td><td><strong>9.7k/s</strong></td></tr>
<tr><td>insert one, txn</td><td>1.0k/s</td><td>580/s</td><td>-</td><td>-</td><td>-</td><td>-</td><td>7.3k/s</td><td>8.2k/s</td><td><strong>8.3k/s</strong></td></tr>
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
<tr><td>find one by key</td><td>2.5k/s</td><td>1.3k/s</td><td>28.6k/s</td><td>3.4k/s</td><td>13.0k/s</td><td>13.3k/s</td><td>35.4k/s</td><td>41.2k/s</td><td><strong>42.0k/s</strong></td></tr>
<tr><td>fetch all</td><td>247.3k/s</td><td>31.9k/s</td><td>125.4k/s</td><td>22.6k/s</td><td>141.9k/s</td><td>144.2k/s</td><td>296.3k/s</td><td>331.6k/s</td><td><strong>351.6k/s</strong></td></tr>
<tr><td>iterate</td><td>96.2k/s</td><td>25.7k/s</td><td>113.3k/s</td><td>21.1k/s</td><td>119.7k/s</td><td>118.4k/s</td><td>238.9k/s</td><td>254.9k/s</td><td><strong>266.0k/s</strong></td></tr>
<tr><td>read a short list</td><td>2.4k/s</td><td>1.1k/s</td><td>4.3k/s</td><td>1.5k/s</td><td>7.7k/s</td><td><strong>7.8k/s</strong></td><td>7.1k/s</td><td>7.3k/s</td><td>7.5k/s</td></tr>
<tr><td>follow a key to one row</td><td>1.9k/s</td><td>1.1k/s</td><td><strong>26.5k/s</strong></td><td>3.3k/s</td><td>-</td><td>-</td><td>21.2k/s</td><td>24.4k/s</td><td>24.9k/s</td></tr>
<tr><td>follow a key to one cached row</td><td>1.9k/s</td><td>1.1k/s</td><td>26.6k/s</td><td>3.2k/s</td><td>-</td><td>-</td><td><strong>39.5k/s</strong></td><td>24.5k/s</td><td>24.7k/s</td></tr>
<tr><td>follow a key back to many rows</td><td>1.8k/s</td><td>817/s</td><td>3.8k/s</td><td>1.2k/s</td><td>-</td><td>-</td><td>9.6k/s</td><td>10.9k/s</td><td><strong>11.4k/s</strong></td></tr>
<tr><td>insert many (1000)</td><td>120.6k/s</td><td>87.0k/s</td><td>-</td><td>6.8k/s</td><td>19.1k/s</td><td>19.9k/s</td><td><strong>193.3k/s</strong></td><td>192.0k/s</td><td>192.9k/s</td></tr>
<tr><td>update many (1000)</td><td>1.7k/s</td><td>1.1k/s</td><td>1.6k/s</td><td>2.1k/s</td><td>2.7k/s</td><td><strong>2.7k/s</strong></td><td>2.5k/s</td><td>2.5k/s</td><td>2.5k/s</td></tr>
<tr><td>delete one</td><td>7.7k/s</td><td>3.7k/s</td><td><strong>24.5k/s</strong></td><td>11.6k/s</td><td>16.7k/s</td><td>17.2k/s</td><td>15.8k/s</td><td>18.8k/s</td><td>19.1k/s</td></tr>
<tr><td>delete many (1000)</td><td>1.0k/s</td><td>831/s</td><td>1.1k/s</td><td>1.3k/s</td><td>1.5k/s</td><td><strong>1.6k/s</strong></td><td>1.4k/s</td><td>1.4k/s</td><td>1.4k/s</td></tr>
<tr><td>aggregate</td><td>232/s</td><td>32/s</td><td>-</td><td>179/s</td><td>175/s</td><td>172/s</td><td>324/s</td><td>326/s</td><td><strong>326/s</strong></td></tr>
<tr><td>join</td><td>8.8k/s</td><td>5.4k/s</td><td>50.1k/s</td><td>21.0k/s</td><td>-</td><td>-</td><td>61.6k/s</td><td>67.9k/s</td><td><strong>74.8k/s</strong></td></tr>
<tr><td>read a DateTime</td><td>15.8k/s</td><td>10.0k/s</td><td><strong>24.0k/s</strong></td><td>21.0k/s</td><td>20.9k/s</td><td>21.0k/s</td><td>17.3k/s</td><td>17.4k/s</td><td>17.6k/s</td></tr>
<tr><td>read JSON</td><td>127.9k/s</td><td>28.6k/s</td><td>81.5k/s</td><td>21.7k/s</td><td>118.0k/s</td><td>120.4k/s</td><td>193.9k/s</td><td>207.6k/s</td><td><strong>215.9k/s</strong></td></tr>
<tr><td>fetch users without reading JSON</td><td>240.7k/s</td><td>32.0k/s</td><td>103.0k/s</td><td>21.3k/s</td><td>129.6k/s</td><td>124.9k/s</td><td>280.9k/s</td><td>305.8k/s</td><td><strong>326.9k/s</strong></td></tr>
<tr><td>fetch documents without reading JSON</td><td>170.6k/s</td><td>36.2k/s</td><td>107.0k/s</td><td>10.8k/s</td><td>103.5k/s</td><td>109.1k/s</td><td>179.4k/s</td><td>193.8k/s</td><td><strong>199.0k/s</strong></td></tr>
<tr><td>fetch documents and read JSON</td><td>10.3k/s</td><td>8.5k/s</td><td>10.1k/s</td><td>10.3k/s</td><td>10.2k/s</td><td>10.2k/s</td><td>11.6k/s</td><td>11.7k/s</td><td><strong>12.0k/s</strong></td></tr>
<tr><td>count</td><td>2.9k/s</td><td>2.1k/s</td><td>7.8k/s</td><td>6.6k/s</td><td>29.2k/s</td><td>30.5k/s</td><td><strong>41.1k/s</strong></td><td>41.1k/s</td><td>40.7k/s</td></tr>
<tr><td>rebuild in process (not like for like)</td><td>874/s</td><td>589/s</td><td>2.9k/s</td><td>1.4k/s</td><td>3.1k/s</td><td><strong>3.1k/s</strong></td><td>875/s</td><td>894/s</td><td>896/s</td></tr>
<tr><td>reconnect in process</td><td>1.1k/s</td><td>789/s</td><td>-</td><td>-</td><td>-</td><td>-</td><td>1.8k/s</td><td><strong>1.9k/s</strong></td><td>1.9k/s</td></tr>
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
<tr><td>insert one, off</td><td>10.6k/s</td><td>9.1k/s</td><td>10.8k/s</td><td><strong>10.9k/s</strong></td></tr>
<tr><td>insert one, returning</td><td>9.9k/s</td><td>-</td><td>10.4k/s</td><td><strong>10.7k/s</strong></td></tr>
<tr><td>insert one, txn</td><td>5.1k/s</td><td>4.5k/s</td><td>5.6k/s</td><td><strong>8.2k/s</strong></td></tr>
<tr><td>update one, off</td><td>10.6k/s</td><td>8.6k/s</td><td>11.2k/s</td><td><strong>11.8k/s</strong></td></tr>
<tr><td>update one, returning</td><td>-</td><td>-</td><td>9.7k/s</td><td><strong>9.8k/s</strong></td></tr>
<tr><td>update one, txn</td><td>5.0k/s</td><td>4.3k/s</td><td>5.6k/s</td><td><strong>8.2k/s</strong></td></tr>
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
<tr><td>insert one, off</td><td>10.2k/s</td><td>10.2k/s</td><td>10.3k/s</td><td><strong>14.5k/s</strong></td></tr>
<tr><td>insert one, returning</td><td>9.5k/s</td><td>-</td><td>9.9k/s</td><td><strong>14.1k/s</strong></td></tr>
<tr><td>insert one, txn</td><td>6.4k/s</td><td>6.3k/s</td><td>7.1k/s</td><td><strong>11.2k/s</strong></td></tr>
<tr><td>update one, off</td><td>10.8k/s</td><td>10.4k/s</td><td>11.8k/s</td><td><strong>16.7k/s</strong></td></tr>
<tr><td>update one, returning</td><td>-</td><td>-</td><td>10.1k/s</td><td><strong>13.4k/s</strong></td></tr>
<tr><td>update one, txn</td><td>6.4k/s</td><td>6.2k/s</td><td>7.5k/s</td><td><strong>11.7k/s</strong></td></tr>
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
<tr><td>insert one, off</td><td>5.6k/s</td><td>5.0k/s</td><td>5.6k/s</td><td><strong>6.8k/s</strong></td></tr>
<tr><td>insert one, returning</td><td>5.4k/s</td><td>-</td><td>5.5k/s</td><td><strong>6.6k/s</strong></td></tr>
<tr><td>insert one, txn</td><td>4.2k/s</td><td>3.8k/s</td><td>4.5k/s</td><td><strong>5.9k/s</strong></td></tr>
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
<tr><td>insert one, off</td><td>5.7k/s</td><td>5.5k/s</td><td>5.6k/s</td><td><strong>8.6k/s</strong></td></tr>
<tr><td>insert one, returning</td><td>5.4k/s</td><td>-</td><td>5.5k/s</td><td><strong>8.5k/s</strong></td></tr>
<tr><td>insert one, txn</td><td>4.2k/s</td><td>4.1k/s</td><td>4.5k/s</td><td><strong>7.3k/s</strong></td></tr>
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
<tr><td>find one by key</td><td>25.3k/s</td><td>17.5k/s</td><td>22.4k/s</td><td><strong>35.4k/s</strong></td></tr>
<tr><td>fetch all</td><td><strong>313.2k/s</strong></td><td>290.1k/s</td><td>284.9k/s</td><td>296.3k/s</td></tr>
<tr><td>iterate</td><td><strong>249.3k/s</strong></td><td>227.4k/s</td><td>227.4k/s</td><td>238.9k/s</td></tr>
<tr><td>read a short list</td><td>6.8k/s</td><td>5.6k/s</td><td>5.5k/s</td><td><strong>7.1k/s</strong></td></tr>
<tr><td>follow a key to one row</td><td>16.9k/s</td><td>12.5k/s</td><td>15.5k/s</td><td><strong>21.2k/s</strong></td></tr>
<tr><td>follow a key to one cached row</td><td>40.2k/s</td><td><strong>40.4k/s</strong></td><td>39.8k/s</td><td>39.5k/s</td></tr>
<tr><td>follow a key back to many rows</td><td>8.7k/s</td><td>6.6k/s</td><td>8.2k/s</td><td><strong>9.6k/s</strong></td></tr>
<tr><td>insert many (1000)</td><td>96.0k/s</td><td>79.6k/s</td><td>64.7k/s</td><td><strong>193.3k/s</strong></td></tr>
<tr><td>update many (1000)</td><td>302/s</td><td>176/s</td><td>90/s</td><td><strong>2.5k/s</strong></td></tr>
<tr><td>delete one</td><td>14.5k/s</td><td>10.7k/s</td><td><strong>17.4k/s</strong></td><td>15.8k/s</td></tr>
<tr><td>delete many (1000)</td><td>80/s</td><td>153/s</td><td>1.3k/s</td><td><strong>1.4k/s</strong></td></tr>
<tr><td>aggregate</td><td><strong>489/s</strong></td><td>79/s</td><td>299/s</td><td>324/s</td></tr>
<tr><td>join</td><td><strong>65.0k/s</strong></td><td>61.2k/s</td><td>58.9k/s</td><td>61.6k/s</td></tr>
<tr><td>read a DateTime</td><td><strong>18.1k/s</strong></td><td>17.5k/s</td><td>17.1k/s</td><td>17.3k/s</td></tr>
<tr><td>read JSON</td><td><strong>202.5k/s</strong></td><td>163.5k/s</td><td>191.3k/s</td><td>193.9k/s</td></tr>
<tr><td>fetch users without reading JSON</td><td><strong>303.7k/s</strong></td><td>221.9k/s</td><td>276.5k/s</td><td>280.9k/s</td></tr>
<tr><td>fetch documents without reading JSON</td><td>76.9k/s</td><td>17.1k/s</td><td>95.5k/s</td><td><strong>179.4k/s</strong></td></tr>
<tr><td>fetch documents and read JSON</td><td>10.9k/s</td><td>7.3k/s</td><td>11.4k/s</td><td><strong>11.6k/s</strong></td></tr>
<tr><td>count</td><td>29.2k/s</td><td>1.1k/s</td><td>2.2k/s</td><td><strong>41.1k/s</strong></td></tr>
<tr><td>rebuild in process (not like for like)</td><td>646/s</td><td>609/s</td><td>246/s</td><td><strong>875/s</strong></td></tr>
<tr><td>reconnect in process</td><td>1.3k/s</td><td>1.1k/s</td><td>315/s</td><td><strong>1.8k/s</strong></td></tr>
</tbody>
</table>

=end html

=for comment generated end databases

=head1 OVER A NETWORK

The same benchmark also ran over an emulated network. The database servers and
the ORMs ran in two network namespaces, joined by a virtual link with a delay
added in each direction. SQLite has no server, so it is not in these tables. A
round trip takes 0.16 ms, which is typical of a fast wired network inside one data center. This page calls it
the LAN.

The localhost columns repeat the figures of L</ALL ORMS ON LOCALHOST>. Both runs
used the same machine, so the delay is the only difference between the
localhost and the LAN columns, apart from how many times each operation runs
(see L</HOW THE BENCHMARKS WERE RUN>).

What the run shows:

=over 4

=item * A row in cache under C<Identity> needs no round trip. Following a key to it runs about 40,000 times a second on localhost and on the LAN.

=item * C<insert_many()> sends multi-row statements, so it is about as fast on the LAN as on localhost, at 63,900 to 94,100 rows a second. DBIx::Class sends one statement per row, so it falls to about a fifth of its localhost rate, at 5,000 to 5,200 rows a second.

=item * Iterating and joins send one query for many rows. They run within 5% of their rate on localhost.

=item * A find of one row by key needs one round trip, and runs 3.7x to 4.9x slower than on localhost. It is still 2.9x to 3.0x faster than in DBIx::Class, against 8.0x to 11x on localhost.

=item * Reconnecting in a running process is 1.07x to 1.12x faster in DBIx::Class on the LAN. On localhost it is 1.03x to 1.28x faster in QuickORM.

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
<tr><td>insert one, autocommit, off</td><td>4.2k/s</td><td><strong>10.6k/s</strong></td><td>2.4k/s</td><td><strong>4.0k/s</strong></td></tr>
<tr><td>insert one, autocommit, returning</td><td>-</td><td><strong>9.9k/s</strong></td><td>-</td><td><strong>3.9k/s</strong></td></tr>
<tr><td>insert one, autocommit, txn</td><td>980/s</td><td><strong>5.1k/s</strong></td><td>545/s</td><td><strong>1.2k/s</strong></td></tr>
<tr><td>update one, autocommit, off</td><td>5.6k/s</td><td><strong>10.6k/s</strong></td><td>2.9k/s</td><td><strong>4.0k/s</strong></td></tr>
<tr><td>update one, autocommit, txn</td><td>1.0k/s</td><td><strong>5.0k/s</strong></td><td>573/s</td><td><strong>1.2k/s</strong></td></tr>
<tr><td>insert one, in txn, off</td><td>5.0k/s</td><td><strong>10.2k/s</strong></td><td>2.8k/s</td><td><strong>3.9k/s</strong></td></tr>
<tr><td>insert one, in txn, returning</td><td>-</td><td><strong>9.5k/s</strong></td><td>-</td><td><strong>3.8k/s</strong></td></tr>
<tr><td>insert one, in txn, txn</td><td>1.1k/s</td><td><strong>6.4k/s</strong></td><td>830/s</td><td><strong>2.1k/s</strong></td></tr>
<tr><td>update one, in txn, off</td><td>7.0k/s</td><td><strong>10.8k/s</strong></td><td>3.3k/s</td><td><strong>4.0k/s</strong></td></tr>
<tr><td>update one, in txn, txn</td><td>1.3k/s</td><td><strong>6.4k/s</strong></td><td>891/s</td><td><strong>2.1k/s</strong></td></tr>
<tr><td>insert one, own txn, off</td><td>3.2k/s</td><td><strong>5.6k/s</strong></td><td>1.1k/s</td><td><strong>1.5k/s</strong></td></tr>
<tr><td>insert one, own txn, returning</td><td>-</td><td><strong>5.4k/s</strong></td><td>-</td><td><strong>1.5k/s</strong></td></tr>
<tr><td>insert one, own txn, txn</td><td>984/s</td><td><strong>4.2k/s</strong></td><td>547/s</td><td><strong>1.2k/s</strong></td></tr>
<tr><td>insert one, own savepoint, off</td><td>3.4k/s</td><td><strong>5.7k/s</strong></td><td>1.3k/s</td><td><strong>1.5k/s</strong></td></tr>
<tr><td>insert one, own savepoint, returning</td><td>-</td><td><strong>5.4k/s</strong></td><td>-</td><td><strong>1.5k/s</strong></td></tr>
<tr><td>insert one, own savepoint, txn</td><td>994/s</td><td><strong>4.2k/s</strong></td><td>600/s</td><td><strong>1.2k/s</strong></td></tr>
<tr><td>find one by key</td><td>2.3k/s</td><td><strong>25.3k/s</strong></td><td>1.7k/s</td><td><strong>5.2k/s</strong></td></tr>
<tr><td>fetch all</td><td>250.8k/s</td><td><strong>313.2k/s</strong></td><td>243.2k/s</td><td><strong>296.0k/s</strong></td></tr>
<tr><td>iterate</td><td>96.5k/s</td><td><strong>249.3k/s</strong></td><td>96.1k/s</td><td><strong>242.7k/s</strong></td></tr>
<tr><td>read a short list</td><td>2.2k/s</td><td><strong>6.8k/s</strong></td><td>1.6k/s</td><td><strong>3.3k/s</strong></td></tr>
<tr><td>follow a key to one row</td><td>1.8k/s</td><td><strong>16.9k/s</strong></td><td>1.4k/s</td><td><strong>4.7k/s</strong></td></tr>
<tr><td>follow a key to one cached row</td><td>1.8k/s</td><td><strong>40.2k/s</strong></td><td>1.4k/s</td><td><strong>39.5k/s</strong></td></tr>
<tr><td>follow a key back to many rows</td><td>1.7k/s</td><td><strong>8.7k/s</strong></td><td>1.4k/s</td><td><strong>3.7k/s</strong></td></tr>
<tr><td>insert many (1000)</td><td>27.1k/s</td><td><strong>96.0k/s</strong></td><td>5.2k/s</td><td><strong>94.1k/s</strong></td></tr>
<tr><td>update many (1000)</td><td>283/s</td><td><strong>302/s</strong></td><td>269/s</td><td><strong>287/s</strong></td></tr>
<tr><td>delete one</td><td>7.1k/s</td><td><strong>14.5k/s</strong></td><td>3.4k/s</td><td><strong>4.4k/s</strong></td></tr>
<tr><td>delete many (1000)</td><td>66/s</td><td><strong>80/s</strong></td><td>64/s</td><td><strong>76/s</strong></td></tr>
<tr><td>aggregate</td><td>305/s</td><td><strong>489/s</strong></td><td>291/s</td><td><strong>455/s</strong></td></tr>
<tr><td>join</td><td>8.9k/s</td><td><strong>65.0k/s</strong></td><td>8.8k/s</td><td><strong>65.1k/s</strong></td></tr>
<tr><td>read a DateTime</td><td>17.4k/s</td><td><strong>18.1k/s</strong></td><td>-</td><td>-</td></tr>
<tr><td>read JSON</td><td>132.6k/s</td><td><strong>202.5k/s</strong></td><td>-</td><td>-</td></tr>
<tr><td>fetch users without reading JSON</td><td>252.5k/s</td><td><strong>303.7k/s</strong></td><td>-</td><td>-</td></tr>
<tr><td>fetch documents without reading JSON</td><td><strong>77.7k/s</strong></td><td>76.9k/s</td><td>65.3k/s</td><td><strong>65.3k/s</strong></td></tr>
<tr><td>fetch documents and read JSON</td><td>9.7k/s</td><td><strong>10.9k/s</strong></td><td>9.6k/s</td><td><strong>10.8k/s</strong></td></tr>
<tr><td>count</td><td>2.7k/s</td><td><strong>29.2k/s</strong></td><td>1.9k/s</td><td><strong>5.3k/s</strong></td></tr>
<tr><td>rebuild in process (not like for like)</td><td><strong>752/s</strong></td><td>646/s</td><td>-</td><td>-</td></tr>
<tr><td>reconnect in process</td><td>995/s</td><td><strong>1.3k/s</strong></td><td><strong>453/s</strong></td><td>405/s</td></tr>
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
<tr><td>insert one, autocommit, off</td><td>3.8k/s</td><td><strong>9.1k/s</strong></td><td>2.2k/s</td><td><strong>3.7k/s</strong></td></tr>
<tr><td>insert one, autocommit, txn</td><td>955/s</td><td><strong>4.5k/s</strong></td><td>537/s</td><td><strong>1.2k/s</strong></td></tr>
<tr><td>update one, autocommit, off</td><td>4.9k/s</td><td><strong>8.6k/s</strong></td><td>2.7k/s</td><td><strong>3.6k/s</strong></td></tr>
<tr><td>update one, autocommit, txn</td><td>991/s</td><td><strong>4.3k/s</strong></td><td>563/s</td><td><strong>1.2k/s</strong></td></tr>
<tr><td>insert one, in txn, off</td><td>4.9k/s</td><td><strong>10.2k/s</strong></td><td>2.7k/s</td><td><strong>3.9k/s</strong></td></tr>
<tr><td>insert one, in txn, txn</td><td>1.2k/s</td><td><strong>6.3k/s</strong></td><td>846/s</td><td><strong>2.1k/s</strong></td></tr>
<tr><td>update one, in txn, off</td><td>6.9k/s</td><td><strong>10.4k/s</strong></td><td>3.2k/s</td><td><strong>3.9k/s</strong></td></tr>
<tr><td>update one, in txn, txn</td><td>1.3k/s</td><td><strong>6.2k/s</strong></td><td>908/s</td><td><strong>2.1k/s</strong></td></tr>
<tr><td>insert one, own txn, off</td><td>2.8k/s</td><td><strong>5.0k/s</strong></td><td>1.0k/s</td><td><strong>1.5k/s</strong></td></tr>
<tr><td>insert one, own txn, txn</td><td>957/s</td><td><strong>3.8k/s</strong></td><td>538/s</td><td><strong>1.1k/s</strong></td></tr>
<tr><td>insert one, own savepoint, off</td><td>3.2k/s</td><td><strong>5.5k/s</strong></td><td>1.3k/s</td><td><strong>1.5k/s</strong></td></tr>
<tr><td>insert one, own savepoint, txn</td><td>991/s</td><td><strong>4.1k/s</strong></td><td>606/s</td><td><strong>1.2k/s</strong></td></tr>
<tr><td>find one by key</td><td>2.2k/s</td><td><strong>17.5k/s</strong></td><td>1.6k/s</td><td><strong>4.7k/s</strong></td></tr>
<tr><td>fetch all</td><td>237.6k/s</td><td><strong>290.1k/s</strong></td><td>225.3k/s</td><td><strong>273.4k/s</strong></td></tr>
<tr><td>iterate</td><td>94.7k/s</td><td><strong>227.4k/s</strong></td><td>93.5k/s</td><td><strong>218.2k/s</strong></td></tr>
<tr><td>read a short list</td><td>2.0k/s</td><td><strong>5.6k/s</strong></td><td>1.5k/s</td><td><strong>3.0k/s</strong></td></tr>
<tr><td>follow a key to one row</td><td>1.7k/s</td><td><strong>12.5k/s</strong></td><td>1.3k/s</td><td><strong>4.2k/s</strong></td></tr>
<tr><td>follow a key to one cached row</td><td>1.7k/s</td><td><strong>40.4k/s</strong></td><td>1.4k/s</td><td><strong>40.0k/s</strong></td></tr>
<tr><td>follow a key back to many rows</td><td>1.6k/s</td><td><strong>6.6k/s</strong></td><td>1.3k/s</td><td><strong>3.2k/s</strong></td></tr>
<tr><td>insert many (1000)</td><td>23.0k/s</td><td><strong>79.6k/s</strong></td><td>5.0k/s</td><td><strong>74.7k/s</strong></td></tr>
<tr><td>update many (1000)</td><td>169/s</td><td><strong>176/s</strong></td><td>166/s</td><td><strong>170/s</strong></td></tr>
<tr><td>delete one</td><td>6.1k/s</td><td><strong>10.7k/s</strong></td><td>3.0k/s</td><td><strong>4.0k/s</strong></td></tr>
<tr><td>delete many (1000)</td><td><strong>187/s</strong></td><td>153/s</td><td><strong>161/s</strong></td><td>121/s</td></tr>
<tr><td>aggregate</td><td>72/s</td><td><strong>79/s</strong></td><td>71/s</td><td><strong>78/s</strong></td></tr>
<tr><td>join</td><td>8.8k/s</td><td><strong>61.2k/s</strong></td><td>8.8k/s</td><td><strong>59.4k/s</strong></td></tr>
<tr><td>read a DateTime</td><td>17.4k/s</td><td><strong>17.5k/s</strong></td><td>-</td><td>-</td></tr>
<tr><td>read JSON</td><td>119.5k/s</td><td><strong>163.5k/s</strong></td><td>-</td><td>-</td></tr>
<tr><td>fetch users without reading JSON</td><td>213.8k/s</td><td><strong>221.9k/s</strong></td><td>-</td><td>-</td></tr>
<tr><td>fetch documents without reading JSON</td><td><strong>17.4k/s</strong></td><td>17.1k/s</td><td><strong>16.2k/s</strong></td><td>15.9k/s</td></tr>
<tr><td>fetch documents and read JSON</td><td>6.8k/s</td><td><strong>7.3k/s</strong></td><td>6.4k/s</td><td><strong>6.8k/s</strong></td></tr>
<tr><td>count</td><td>779/s</td><td><strong>1.1k/s</strong></td><td>689/s</td><td><strong>922/s</strong></td></tr>
<tr><td>rebuild in process (not like for like)</td><td><strong>715/s</strong></td><td>609/s</td><td>-</td><td>-</td></tr>
<tr><td>reconnect in process</td><td>943/s</td><td><strong>1.1k/s</strong></td><td><strong>436/s</strong></td><td>388/s</td></tr>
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
<tr><td>insert one, autocommit, off</td><td>3.8k/s</td><td><strong>10.8k/s</strong></td><td>2.3k/s</td><td><strong>4.0k/s</strong></td></tr>
<tr><td>insert one, autocommit, returning</td><td>4.0k/s</td><td><strong>10.4k/s</strong></td><td>2.3k/s</td><td><strong>4.0k/s</strong></td></tr>
<tr><td>insert one, autocommit, txn</td><td>1.0k/s</td><td><strong>5.6k/s</strong></td><td>620/s</td><td><strong>1.3k/s</strong></td></tr>
<tr><td>update one, autocommit, off</td><td>6.3k/s</td><td><strong>11.2k/s</strong></td><td>3.2k/s</td><td><strong>4.1k/s</strong></td></tr>
<tr><td>update one, autocommit, returning</td><td>-</td><td><strong>9.7k/s</strong></td><td>-</td><td><strong>3.8k/s</strong></td></tr>
<tr><td>update one, autocommit, txn</td><td>1.1k/s</td><td><strong>5.6k/s</strong></td><td>674/s</td><td><strong>1.3k/s</strong></td></tr>
<tr><td>insert one, in txn, off</td><td>4.4k/s</td><td><strong>10.3k/s</strong></td><td>2.6k/s</td><td><strong>3.9k/s</strong></td></tr>
<tr><td>insert one, in txn, returning</td><td>4.7k/s</td><td><strong>9.9k/s</strong></td><td>2.7k/s</td><td><strong>3.8k/s</strong></td></tr>
<tr><td>insert one, in txn, txn</td><td>1.2k/s</td><td><strong>7.1k/s</strong></td><td>847/s</td><td><strong>2.2k/s</strong></td></tr>
<tr><td>update one, in txn, off</td><td>8.4k/s</td><td><strong>11.8k/s</strong></td><td>3.6k/s</td><td><strong>4.1k/s</strong></td></tr>
<tr><td>update one, in txn, returning</td><td>-</td><td><strong>10.1k/s</strong></td><td>-</td><td><strong>3.9k/s</strong></td></tr>
<tr><td>update one, in txn, txn</td><td>1.4k/s</td><td><strong>7.5k/s</strong></td><td>976/s</td><td><strong>2.2k/s</strong></td></tr>
<tr><td>insert one, own txn, off</td><td>3.1k/s</td><td><strong>5.6k/s</strong></td><td>1.3k/s</td><td><strong>1.5k/s</strong></td></tr>
<tr><td>insert one, own txn, returning</td><td>3.2k/s</td><td><strong>5.5k/s</strong></td><td>1.3k/s</td><td><strong>1.5k/s</strong></td></tr>
<tr><td>insert one, own txn, txn</td><td>997/s</td><td><strong>4.5k/s</strong></td><td>628/s</td><td><strong>1.2k/s</strong></td></tr>
<tr><td>insert one, own savepoint, off</td><td>3.0k/s</td><td><strong>5.6k/s</strong></td><td>1.2k/s</td><td><strong>1.5k/s</strong></td></tr>
<tr><td>insert one, own savepoint, returning</td><td>3.1k/s</td><td><strong>5.5k/s</strong></td><td>1.3k/s</td><td><strong>1.5k/s</strong></td></tr>
<tr><td>insert one, own savepoint, txn</td><td>1.0k/s</td><td><strong>4.5k/s</strong></td><td>604/s</td><td><strong>1.2k/s</strong></td></tr>
<tr><td>find one by key</td><td>2.3k/s</td><td><strong>22.4k/s</strong></td><td>1.7k/s</td><td><strong>5.0k/s</strong></td></tr>
<tr><td>fetch all</td><td>236.3k/s</td><td><strong>284.9k/s</strong></td><td>225.4k/s</td><td><strong>273.7k/s</strong></td></tr>
<tr><td>iterate</td><td>96.3k/s</td><td><strong>227.4k/s</strong></td><td>94.9k/s</td><td><strong>221.0k/s</strong></td></tr>
<tr><td>read a short list</td><td>2.2k/s</td><td><strong>5.5k/s</strong></td><td>1.6k/s</td><td><strong>2.9k/s</strong></td></tr>
<tr><td>follow a key to one row</td><td>1.8k/s</td><td><strong>15.5k/s</strong></td><td>1.4k/s</td><td><strong>4.5k/s</strong></td></tr>
<tr><td>follow a key to one cached row</td><td>1.8k/s</td><td><strong>39.8k/s</strong></td><td>1.4k/s</td><td><strong>39.4k/s</strong></td></tr>
<tr><td>follow a key back to many rows</td><td>1.7k/s</td><td><strong>8.2k/s</strong></td><td>1.3k/s</td><td><strong>3.6k/s</strong></td></tr>
<tr><td>insert many (1000)</td><td>27.0k/s</td><td><strong>64.7k/s</strong></td><td>5.2k/s</td><td><strong>63.9k/s</strong></td></tr>
<tr><td>update many (1000)</td><td><strong>188/s</strong></td><td>90/s</td><td><strong>183/s</strong></td><td>89/s</td></tr>
<tr><td>delete one</td><td>8.8k/s</td><td><strong>17.4k/s</strong></td><td>3.7k/s</td><td><strong>4.7k/s</strong></td></tr>
<tr><td>delete many (1000)</td><td>1.1k/s</td><td><strong>1.3k/s</strong></td><td>903/s</td><td><strong>1.1k/s</strong></td></tr>
<tr><td>aggregate</td><td>215/s</td><td><strong>299/s</strong></td><td>208/s</td><td><strong>283/s</strong></td></tr>
<tr><td>join</td><td>8.8k/s</td><td><strong>58.9k/s</strong></td><td>8.8k/s</td><td><strong>58.6k/s</strong></td></tr>
<tr><td>read a DateTime</td><td>16.7k/s</td><td><strong>17.1k/s</strong></td><td>-</td><td>-</td></tr>
<tr><td>read JSON</td><td>128.7k/s</td><td><strong>191.3k/s</strong></td><td>-</td><td>-</td></tr>
<tr><td>fetch users without reading JSON</td><td>238.5k/s</td><td><strong>276.5k/s</strong></td><td>-</td><td>-</td></tr>
<tr><td>fetch documents without reading JSON</td><td>88.9k/s</td><td><strong>95.5k/s</strong></td><td>73.4k/s</td><td><strong>76.6k/s</strong></td></tr>
<tr><td>fetch documents and read JSON</td><td>10.2k/s</td><td><strong>11.4k/s</strong></td><td>9.9k/s</td><td><strong>11.0k/s</strong></td></tr>
<tr><td>count</td><td>1.3k/s</td><td><strong>2.2k/s</strong></td><td>1.0k/s</td><td><strong>1.6k/s</strong></td></tr>
<tr><td>rebuild in process (not like for like)</td><td><strong>283/s</strong></td><td>246/s</td><td>-</td><td>-</td></tr>
<tr><td>reconnect in process</td><td>307/s</td><td><strong>315/s</strong></td><td><strong>259/s</strong></td><td>243/s</td></tr>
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
<tr><td>insert one, autocommit, off</td><td>4.0k/s</td><td>3.7k/s</td><td><strong>4.0k/s</strong></td></tr>
<tr><td>insert one, autocommit, returning</td><td>3.9k/s</td><td>-</td><td><strong>4.0k/s</strong></td></tr>
<tr><td>insert one, autocommit, txn</td><td>1.2k/s</td><td>1.2k/s</td><td><strong>1.3k/s</strong></td></tr>
<tr><td>update one, autocommit, off</td><td>4.0k/s</td><td>3.6k/s</td><td><strong>4.1k/s</strong></td></tr>
<tr><td>update one, autocommit, returning</td><td>-</td><td>-</td><td><strong>3.8k/s</strong></td></tr>
<tr><td>update one, autocommit, txn</td><td>1.2k/s</td><td>1.2k/s</td><td><strong>1.3k/s</strong></td></tr>
<tr><td>insert one, in txn, off</td><td>3.9k/s</td><td>3.9k/s</td><td><strong>3.9k/s</strong></td></tr>
<tr><td>insert one, in txn, returning</td><td>3.8k/s</td><td>-</td><td><strong>3.8k/s</strong></td></tr>
<tr><td>insert one, in txn, txn</td><td>2.1k/s</td><td>2.1k/s</td><td><strong>2.2k/s</strong></td></tr>
<tr><td>update one, in txn, off</td><td>4.0k/s</td><td>3.9k/s</td><td><strong>4.1k/s</strong></td></tr>
<tr><td>update one, in txn, returning</td><td>-</td><td>-</td><td><strong>3.9k/s</strong></td></tr>
<tr><td>update one, in txn, txn</td><td>2.1k/s</td><td>2.1k/s</td><td><strong>2.2k/s</strong></td></tr>
<tr><td>insert one, own txn, off</td><td>1.5k/s</td><td>1.5k/s</td><td><strong>1.5k/s</strong></td></tr>
<tr><td>insert one, own txn, returning</td><td>1.5k/s</td><td>-</td><td><strong>1.5k/s</strong></td></tr>
<tr><td>insert one, own txn, txn</td><td>1.2k/s</td><td>1.1k/s</td><td><strong>1.2k/s</strong></td></tr>
<tr><td>insert one, own savepoint, off</td><td><strong>1.5k/s</strong></td><td>1.5k/s</td><td>1.5k/s</td></tr>
<tr><td>insert one, own savepoint, returning</td><td>1.5k/s</td><td>-</td><td><strong>1.5k/s</strong></td></tr>
<tr><td>insert one, own savepoint, txn</td><td>1.2k/s</td><td>1.2k/s</td><td><strong>1.2k/s</strong></td></tr>
<tr><td>find one by key</td><td><strong>5.2k/s</strong></td><td>4.7k/s</td><td>5.0k/s</td></tr>
<tr><td>fetch all</td><td><strong>296.0k/s</strong></td><td>273.4k/s</td><td>273.7k/s</td></tr>
<tr><td>iterate</td><td><strong>242.7k/s</strong></td><td>218.2k/s</td><td>221.0k/s</td></tr>
<tr><td>read a short list</td><td><strong>3.3k/s</strong></td><td>3.0k/s</td><td>2.9k/s</td></tr>
<tr><td>follow a key to one row</td><td><strong>4.7k/s</strong></td><td>4.2k/s</td><td>4.5k/s</td></tr>
<tr><td>follow a key to one cached row</td><td>39.5k/s</td><td><strong>40.0k/s</strong></td><td>39.4k/s</td></tr>
<tr><td>follow a key back to many rows</td><td><strong>3.7k/s</strong></td><td>3.2k/s</td><td>3.6k/s</td></tr>
<tr><td>insert many (1000)</td><td><strong>94.1k/s</strong></td><td>74.7k/s</td><td>63.9k/s</td></tr>
<tr><td>update many (1000)</td><td><strong>287/s</strong></td><td>170/s</td><td>89/s</td></tr>
<tr><td>delete one</td><td>4.4k/s</td><td>4.0k/s</td><td><strong>4.7k/s</strong></td></tr>
<tr><td>delete many (1000)</td><td>76/s</td><td>121/s</td><td><strong>1.1k/s</strong></td></tr>
<tr><td>aggregate</td><td><strong>455/s</strong></td><td>78/s</td><td>283/s</td></tr>
<tr><td>join</td><td><strong>65.1k/s</strong></td><td>59.4k/s</td><td>58.6k/s</td></tr>
<tr><td>fetch documents without reading JSON</td><td>65.3k/s</td><td>15.9k/s</td><td><strong>76.6k/s</strong></td></tr>
<tr><td>fetch documents and read JSON</td><td>10.8k/s</td><td>6.8k/s</td><td><strong>11.0k/s</strong></td></tr>
<tr><td>count</td><td><strong>5.3k/s</strong></td><td>922/s</td><td>1.6k/s</td></tr>
<tr><td>reconnect in process</td><td><strong>405/s</strong></td><td>388/s</td><td>243/s</td></tr>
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
<tr><td>insert one, off</td><td>2.4k/s</td><td>1.2k/s</td><td>3.4k/s</td><td>3.2k/s</td><td>2.4k/s</td><td><strong>4.2k/s</strong></td><td>4.0k/s</td><td>4.1k/s</td><td>4.1k/s</td></tr>
<tr><td>insert one, returning</td><td>-</td><td>1.2k/s</td><td>-</td><td>3.0k/s</td><td>-</td><td>-</td><td>3.9k/s</td><td>4.0k/s</td><td><strong>4.0k/s</strong></td></tr>
<tr><td>insert one, txn</td><td>545/s</td><td>390/s</td><td>924/s</td><td>667/s</td><td>638/s</td><td>948/s</td><td>1.2k/s</td><td>1.2k/s</td><td><strong>1.2k/s</strong></td></tr>
<tr><td>update one, off</td><td>2.9k/s</td><td>1.4k/s</td><td><strong>4.6k/s</strong></td><td>3.4k/s</td><td>2.5k/s</td><td>4.2k/s</td><td>4.0k/s</td><td>4.2k/s</td><td>4.2k/s</td></tr>
<tr><td>update one, txn</td><td>573/s</td><td>409/s</td><td>1.0k/s</td><td>694/s</td><td>639/s</td><td>950/s</td><td>1.2k/s</td><td>1.2k/s</td><td><strong>1.2k/s</strong></td></tr>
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
<tr><td>insert one, off</td><td>2.8k/s</td><td>1.3k/s</td><td>3.4k/s</td><td>3.2k/s</td><td>2.4k/s</td><td><strong>4.2k/s</strong></td><td>3.9k/s</td><td>4.0k/s</td><td>4.0k/s</td></tr>
<tr><td>insert one, returning</td><td>-</td><td>1.3k/s</td><td>-</td><td>3.0k/s</td><td>-</td><td>-</td><td>3.8k/s</td><td>3.9k/s</td><td><strong>3.9k/s</strong></td></tr>
<tr><td>insert one, txn</td><td>830/s</td><td>520/s</td><td>1.8k/s</td><td>1.1k/s</td><td>1.2k/s</td><td>1.9k/s</td><td>2.1k/s</td><td>2.2k/s</td><td><strong>2.2k/s</strong></td></tr>
<tr><td>update one, off</td><td>3.3k/s</td><td>1.6k/s</td><td><strong>4.6k/s</strong></td><td>3.4k/s</td><td>2.4k/s</td><td>4.2k/s</td><td>4.0k/s</td><td>4.1k/s</td><td>4.2k/s</td></tr>
<tr><td>update one, txn</td><td>891/s</td><td>562/s</td><td><strong>2.2k/s</strong></td><td>1.2k/s</td><td>1.2k/s</td><td>2.0k/s</td><td>2.1k/s</td><td>2.2k/s</td><td>2.2k/s</td></tr>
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
<tr><td>insert one, off</td><td>1.1k/s</td><td>716/s</td><td>1.2k/s</td><td>1.2k/s</td><td>903/s</td><td>1.3k/s</td><td>1.5k/s</td><td>1.6k/s</td><td><strong>1.6k/s</strong></td></tr>
<tr><td>insert one, returning</td><td>-</td><td>720/s</td><td>-</td><td>1.1k/s</td><td>-</td><td>-</td><td>1.5k/s</td><td>1.6k/s</td><td><strong>1.6k/s</strong></td></tr>
<tr><td>insert one, txn</td><td>547/s</td><td>392/s</td><td>928/s</td><td>666/s</td><td>637/s</td><td>947/s</td><td>1.2k/s</td><td>1.2k/s</td><td><strong>1.2k/s</strong></td></tr>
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
<tr><td>insert one, off</td><td>1.3k/s</td><td>809/s</td><td>-</td><td>-</td><td>-</td><td>-</td><td>1.5k/s</td><td>1.6k/s</td><td><strong>1.6k/s</strong></td></tr>
<tr><td>insert one, returning</td><td>-</td><td>823/s</td><td>-</td><td>-</td><td>-</td><td>-</td><td>1.5k/s</td><td>1.6k/s</td><td><strong>1.6k/s</strong></td></tr>
<tr><td>insert one, txn</td><td>600/s</td><td>417/s</td><td>-</td><td>-</td><td>-</td><td>-</td><td>1.2k/s</td><td>1.2k/s</td><td><strong>1.2k/s</strong></td></tr>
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
<tr><td>find one by key</td><td>1.7k/s</td><td>1.1k/s</td><td>4.9k/s</td><td>2.2k/s</td><td>2.4k/s</td><td>4.2k/s</td><td>5.2k/s</td><td>5.3k/s</td><td><strong>5.3k/s</strong></td></tr>
<tr><td>fetch all</td><td>243.2k/s</td><td>31.7k/s</td><td>131.8k/s</td><td>27.0k/s</td><td>136.6k/s</td><td>139.6k/s</td><td>296.0k/s</td><td>327.9k/s</td><td><strong>347.3k/s</strong></td></tr>
<tr><td>iterate</td><td>96.1k/s</td><td>25.4k/s</td><td>113.9k/s</td><td>25.3k/s</td><td>108.4k/s</td><td>109.0k/s</td><td>242.7k/s</td><td>254.8k/s</td><td><strong>268.0k/s</strong></td></tr>
<tr><td>read a short list</td><td>1.6k/s</td><td>898/s</td><td>2.5k/s</td><td>1.3k/s</td><td>2.1k/s</td><td><strong>3.4k/s</strong></td><td>3.3k/s</td><td>3.4k/s</td><td>3.4k/s</td></tr>
<tr><td>follow a key to one row</td><td>1.4k/s</td><td>898/s</td><td>4.8k/s</td><td>2.2k/s</td><td>-</td><td>-</td><td>4.7k/s</td><td>4.8k/s</td><td><strong>4.8k/s</strong></td></tr>
<tr><td>follow a key to one cached row</td><td>1.4k/s</td><td>901/s</td><td>4.8k/s</td><td>2.2k/s</td><td>-</td><td>-</td><td><strong>39.5k/s</strong></td><td>4.8k/s</td><td>4.8k/s</td></tr>
<tr><td>follow a key back to many rows</td><td>1.4k/s</td><td>711/s</td><td>2.3k/s</td><td>1.1k/s</td><td>-</td><td>-</td><td>3.7k/s</td><td>3.9k/s</td><td><strong>3.9k/s</strong></td></tr>
<tr><td>insert many (1000)</td><td>5.2k/s</td><td>5.1k/s</td><td>-</td><td>3.4k/s</td><td>80.5k/s</td><td>83.3k/s</td><td>94.1k/s</td><td><strong>94.9k/s</strong></td><td>94.6k/s</td></tr>
<tr><td>update many (1000)</td><td>269/s</td><td>250/s</td><td>271/s</td><td>281/s</td><td>277/s</td><td><strong>291/s</strong></td><td>287/s</td><td>289/s</td><td>286/s</td></tr>
<tr><td>delete one</td><td>3.4k/s</td><td>2.2k/s</td><td><strong>5.0k/s</strong></td><td>4.1k/s</td><td>2.6k/s</td><td>4.6k/s</td><td>4.4k/s</td><td>4.7k/s</td><td>4.7k/s</td></tr>
<tr><td>delete many (1000)</td><td>64/s</td><td>79/s</td><td>76/s</td><td>83/s</td><td>68/s</td><td><strong>205/s</strong></td><td>76/s</td><td>77/s</td><td>78/s</td></tr>
<tr><td>aggregate</td><td>291/s</td><td>33/s</td><td>-</td><td>202/s</td><td>189/s</td><td>219/s</td><td>455/s</td><td>458/s</td><td><strong>466/s</strong></td></tr>
<tr><td>join</td><td>8.8k/s</td><td>5.4k/s</td><td>52.0k/s</td><td>25.0k/s</td><td>-</td><td>-</td><td>65.1k/s</td><td>71.3k/s</td><td><strong>73.8k/s</strong></td></tr>
<tr><td>fetch documents without reading JSON</td><td>65.3k/s</td><td>26.6k/s</td><td>53.0k/s</td><td>9.7k/s</td><td>55.3k/s</td><td>55.7k/s</td><td>65.3k/s</td><td>66.5k/s</td><td><strong>67.1k/s</strong></td></tr>
<tr><td>fetch documents and read JSON</td><td>9.6k/s</td><td>8.0k/s</td><td>9.1k/s</td><td>9.2k/s</td><td>9.2k/s</td><td>9.5k/s</td><td><strong>10.8k/s</strong></td><td>10.3k/s</td><td>10.8k/s</td></tr>
<tr><td>count</td><td>1.9k/s</td><td>1.5k/s</td><td>3.4k/s</td><td>3.1k/s</td><td>2.8k/s</td><td>5.1k/s</td><td><strong>5.3k/s</strong></td><td>5.3k/s</td><td>5.3k/s</td></tr>
<tr><td>reconnect in process</td><td><strong>453/s</strong></td><td>362/s</td><td>-</td><td>-</td><td>-</td><td>-</td><td>405/s</td><td>409/s</td><td>410/s</td></tr>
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
<tr><td>insert one, off</td><td>2.2k/s</td><td>1.3k/s</td><td>3.1k/s</td><td>2.9k/s</td><td>2.3k/s</td><td>3.8k/s</td><td>3.7k/s</td><td>3.8k/s</td><td><strong>3.8k/s</strong></td></tr>
<tr><td>insert one, txn</td><td>537/s</td><td>399/s</td><td>899/s</td><td>655/s</td><td>620/s</td><td>914/s</td><td>1.2k/s</td><td>1.2k/s</td><td><strong>1.2k/s</strong></td></tr>
<tr><td>update one, off</td><td>2.7k/s</td><td>1.4k/s</td><td><strong>4.1k/s</strong></td><td>3.1k/s</td><td>2.3k/s</td><td>3.9k/s</td><td>3.6k/s</td><td>3.8k/s</td><td>3.8k/s</td></tr>
<tr><td>update one, txn</td><td>563/s</td><td>406/s</td><td>974/s</td><td>680/s</td><td>621/s</td><td>915/s</td><td>1.2k/s</td><td>1.2k/s</td><td><strong>1.2k/s</strong></td></tr>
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
<tr><td>insert one, off</td><td>2.7k/s</td><td>1.5k/s</td><td>3.3k/s</td><td>3.1k/s</td><td>2.4k/s</td><td><strong>4.1k/s</strong></td><td>3.9k/s</td><td>4.0k/s</td><td>4.0k/s</td></tr>
<tr><td>insert one, txn</td><td>846/s</td><td>552/s</td><td>1.8k/s</td><td>1.1k/s</td><td>1.2k/s</td><td>1.9k/s</td><td>2.1k/s</td><td>2.1k/s</td><td><strong>2.2k/s</strong></td></tr>
<tr><td>update one, off</td><td>3.2k/s</td><td>1.6k/s</td><td><strong>4.5k/s</strong></td><td>3.4k/s</td><td>2.4k/s</td><td>4.1k/s</td><td>3.9k/s</td><td>4.0k/s</td><td>4.1k/s</td></tr>
<tr><td>update one, txn</td><td>908/s</td><td>571/s</td><td><strong>2.2k/s</strong></td><td>1.2k/s</td><td>1.2k/s</td><td>1.9k/s</td><td>2.1k/s</td><td>2.1k/s</td><td>2.2k/s</td></tr>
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
<tr><td>insert one, off</td><td>1.0k/s</td><td>741/s</td><td>1.1k/s</td><td>1.1k/s</td><td>876/s</td><td>1.2k/s</td><td>1.5k/s</td><td><strong>1.5k/s</strong></td><td>1.5k/s</td></tr>
<tr><td>insert one, txn</td><td>538/s</td><td>399/s</td><td>899/s</td><td>655/s</td><td>621/s</td><td>916/s</td><td>1.1k/s</td><td>1.1k/s</td><td><strong>1.1k/s</strong></td></tr>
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
<tr><td>insert one, off</td><td>1.3k/s</td><td>863/s</td><td>-</td><td>-</td><td>-</td><td>-</td><td>1.5k/s</td><td>1.6k/s</td><td><strong>1.6k/s</strong></td></tr>
<tr><td>insert one, txn</td><td>606/s</td><td>434/s</td><td>-</td><td>-</td><td>-</td><td>-</td><td>1.2k/s</td><td>1.2k/s</td><td><strong>1.2k/s</strong></td></tr>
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
<tr><td>find one by key</td><td>1.6k/s</td><td>1.0k/s</td><td>4.6k/s</td><td>2.1k/s</td><td>2.3k/s</td><td>3.9k/s</td><td>4.7k/s</td><td>4.8k/s</td><td><strong>4.8k/s</strong></td></tr>
<tr><td>fetch all</td><td>225.3k/s</td><td>31.6k/s</td><td>126.5k/s</td><td>26.5k/s</td><td>130.8k/s</td><td>134.0k/s</td><td>273.4k/s</td><td>293.2k/s</td><td><strong>310.6k/s</strong></td></tr>
<tr><td>iterate</td><td>93.5k/s</td><td>25.5k/s</td><td>110.1k/s</td><td>25.4k/s</td><td>104.2k/s</td><td>107.9k/s</td><td>218.2k/s</td><td>232.3k/s</td><td><strong>244.4k/s</strong></td></tr>
<tr><td>read a short list</td><td>1.5k/s</td><td>863/s</td><td>2.3k/s</td><td>1.3k/s</td><td>2.0k/s</td><td>3.0k/s</td><td>3.0k/s</td><td>3.0k/s</td><td><strong>3.0k/s</strong></td></tr>
<tr><td>follow a key to one row</td><td>1.3k/s</td><td>878/s</td><td><strong>4.5k/s</strong></td><td>2.0k/s</td><td>-</td><td>-</td><td>4.2k/s</td><td>4.4k/s</td><td>4.4k/s</td></tr>
<tr><td>follow a key to one cached row</td><td>1.4k/s</td><td>877/s</td><td>4.5k/s</td><td>2.0k/s</td><td>-</td><td>-</td><td><strong>40.0k/s</strong></td><td>4.4k/s</td><td>4.4k/s</td></tr>
<tr><td>follow a key back to many rows</td><td>1.3k/s</td><td>690/s</td><td>2.1k/s</td><td>1.1k/s</td><td>-</td><td>-</td><td>3.2k/s</td><td>3.4k/s</td><td><strong>3.4k/s</strong></td></tr>
<tr><td>insert many (1000)</td><td>5.0k/s</td><td>4.9k/s</td><td>-</td><td>3.1k/s</td><td>69.3k/s</td><td>71.7k/s</td><td>74.7k/s</td><td>77.9k/s</td><td><strong>78.9k/s</strong></td></tr>
<tr><td>update many (1000)</td><td>166/s</td><td>158/s</td><td>165/s</td><td>169/s</td><td>168/s</td><td>169/s</td><td>170/s</td><td>170/s</td><td><strong>175/s</strong></td></tr>
<tr><td>delete one</td><td>3.0k/s</td><td>2.0k/s</td><td><strong>4.4k/s</strong></td><td>3.7k/s</td><td>2.4k/s</td><td>4.1k/s</td><td>4.0k/s</td><td>4.2k/s</td><td>4.2k/s</td></tr>
<tr><td>delete many (1000)</td><td>161/s</td><td>178/s</td><td>187/s</td><td>184/s</td><td>121/s</td><td><strong>212/s</strong></td><td>121/s</td><td>168/s</td><td>181/s</td></tr>
<tr><td>aggregate</td><td>71/s</td><td>24/s</td><td>-</td><td>65/s</td><td>64/s</td><td>63/s</td><td><strong>78/s</strong></td><td>73/s</td><td>78/s</td></tr>
<tr><td>join</td><td>8.8k/s</td><td>5.5k/s</td><td>50.2k/s</td><td>24.7k/s</td><td>-</td><td>-</td><td>59.4k/s</td><td><strong>68.7k/s</strong></td><td>67.3k/s</td></tr>
<tr><td>fetch documents without reading JSON</td><td><strong>16.2k/s</strong></td><td>11.9k/s</td><td>15.4k/s</td><td>6.5k/s</td><td>15.3k/s</td><td>15.4k/s</td><td>15.9k/s</td><td>15.9k/s</td><td>16.0k/s</td></tr>
<tr><td>fetch documents and read JSON</td><td>6.4k/s</td><td>5.7k/s</td><td>6.5k/s</td><td>6.5k/s</td><td>6.3k/s</td><td>6.5k/s</td><td>6.8k/s</td><td>6.9k/s</td><td><strong>6.9k/s</strong></td></tr>
<tr><td>count</td><td>689/s</td><td>625/s</td><td>835/s</td><td>814/s</td><td>791/s</td><td>905/s</td><td><strong>922/s</strong></td><td>912/s</td><td>919/s</td></tr>
<tr><td>reconnect in process</td><td><strong>436/s</strong></td><td>346/s</td><td>-</td><td>-</td><td>-</td><td>-</td><td>388/s</td><td>389/s</td><td>389/s</td></tr>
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
<tr><td>insert one, off</td><td>2.3k/s</td><td>1.3k/s</td><td>1.9k/s</td><td>2.9k/s</td><td>1.3k/s</td><td>2.3k/s</td><td>4.0k/s</td><td>4.1k/s</td><td><strong>4.1k/s</strong></td></tr>
<tr><td>insert one, returning</td><td>2.3k/s</td><td>1.3k/s</td><td>-</td><td>2.8k/s</td><td>-</td><td>-</td><td>4.0k/s</td><td>4.1k/s</td><td><strong>4.1k/s</strong></td></tr>
<tr><td>insert one, txn</td><td>620/s</td><td>439/s</td><td>906/s</td><td>716/s</td><td>558/s</td><td>905/s</td><td>1.3k/s</td><td><strong>1.3k/s</strong></td><td>1.3k/s</td></tr>
<tr><td>update one, off</td><td>3.2k/s</td><td>1.6k/s</td><td><strong>4.8k/s</strong></td><td>3.3k/s</td><td>2.3k/s</td><td>4.0k/s</td><td>4.1k/s</td><td>4.3k/s</td><td>4.3k/s</td></tr>
<tr><td>update one, returning</td><td>-</td><td>-</td><td>-</td><td>-</td><td>-</td><td>-</td><td>3.8k/s</td><td>4.0k/s</td><td><strong>4.0k/s</strong></td></tr>
<tr><td>update one, txn</td><td>674/s</td><td>471/s</td><td><strong>1.3k/s</strong></td><td>767/s</td><td>703/s</td><td>1.1k/s</td><td>1.3k/s</td><td>1.3k/s</td><td>1.3k/s</td></tr>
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
<tr><td>insert one, off</td><td>2.6k/s</td><td>1.4k/s</td><td>2.0k/s</td><td>2.9k/s</td><td>1.3k/s</td><td>2.3k/s</td><td>3.9k/s</td><td>4.0k/s</td><td><strong>4.0k/s</strong></td></tr>
<tr><td>insert one, returning</td><td>2.7k/s</td><td>1.4k/s</td><td>-</td><td>2.9k/s</td><td>-</td><td>-</td><td>3.8k/s</td><td>3.9k/s</td><td><strong>4.0k/s</strong></td></tr>
<tr><td>insert one, txn</td><td>847/s</td><td>550/s</td><td>1.4k/s</td><td>1.0k/s</td><td>795/s</td><td>1.4k/s</td><td>2.2k/s</td><td>2.2k/s</td><td><strong>2.3k/s</strong></td></tr>
<tr><td>update one, off</td><td>3.6k/s</td><td>1.8k/s</td><td><strong>4.9k/s</strong></td><td>3.3k/s</td><td>2.4k/s</td><td>4.1k/s</td><td>4.1k/s</td><td>4.2k/s</td><td>4.3k/s</td></tr>
<tr><td>update one, returning</td><td>-</td><td>-</td><td>-</td><td>-</td><td>-</td><td>-</td><td>3.9k/s</td><td>4.0k/s</td><td><strong>4.1k/s</strong></td></tr>
<tr><td>update one, txn</td><td>976/s</td><td>596/s</td><td><strong>2.4k/s</strong></td><td>1.1k/s</td><td>1.1k/s</td><td>1.9k/s</td><td>2.2k/s</td><td>2.3k/s</td><td>2.3k/s</td></tr>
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
<tr><td>insert one, off</td><td>1.3k/s</td><td>858/s</td><td>1.1k/s</td><td>1.4k/s</td><td>764/s</td><td>1.3k/s</td><td>1.5k/s</td><td>1.6k/s</td><td><strong>1.6k/s</strong></td></tr>
<tr><td>insert one, returning</td><td>1.3k/s</td><td>872/s</td><td>-</td><td>1.4k/s</td><td>-</td><td>-</td><td>1.5k/s</td><td>1.6k/s</td><td><strong>1.6k/s</strong></td></tr>
<tr><td>insert one, txn</td><td>628/s</td><td>437/s</td><td>908/s</td><td>718/s</td><td>559/s</td><td>904/s</td><td>1.2k/s</td><td>1.2k/s</td><td><strong>1.2k/s</strong></td></tr>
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
<tr><td>insert one, off</td><td>1.2k/s</td><td>834/s</td><td>-</td><td>-</td><td>-</td><td>-</td><td>1.5k/s</td><td>1.6k/s</td><td><strong>1.6k/s</strong></td></tr>
<tr><td>insert one, returning</td><td>1.3k/s</td><td>850/s</td><td>-</td><td>-</td><td>-</td><td>-</td><td>1.5k/s</td><td>1.6k/s</td><td><strong>1.6k/s</strong></td></tr>
<tr><td>insert one, txn</td><td>604/s</td><td>433/s</td><td>-</td><td>-</td><td>-</td><td>-</td><td>1.2k/s</td><td>1.2k/s</td><td><strong>1.2k/s</strong></td></tr>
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
<tr><td>find one by key</td><td>1.7k/s</td><td>1.1k/s</td><td>4.9k/s</td><td>2.0k/s</td><td>2.3k/s</td><td>3.8k/s</td><td>5.0k/s</td><td>5.1k/s</td><td><strong>5.2k/s</strong></td></tr>
<tr><td>fetch all</td><td>225.4k/s</td><td>31.6k/s</td><td>123.6k/s</td><td>24.0k/s</td><td>131.1k/s</td><td>134.4k/s</td><td>273.7k/s</td><td>294.4k/s</td><td><strong>314.5k/s</strong></td></tr>
<tr><td>iterate</td><td>94.9k/s</td><td>25.4k/s</td><td>109.5k/s</td><td>22.2k/s</td><td>113.7k/s</td><td>115.3k/s</td><td>221.0k/s</td><td>237.0k/s</td><td><strong>249.6k/s</strong></td></tr>
<tr><td>read a short list</td><td>1.6k/s</td><td>903/s</td><td>2.2k/s</td><td>1.2k/s</td><td>2.0k/s</td><td><strong>3.0k/s</strong></td><td>2.9k/s</td><td>3.0k/s</td><td>3.0k/s</td></tr>
<tr><td>follow a key to one row</td><td>1.4k/s</td><td>915/s</td><td><strong>4.8k/s</strong></td><td>1.9k/s</td><td>-</td><td>-</td><td>4.5k/s</td><td>4.7k/s</td><td>4.7k/s</td></tr>
<tr><td>follow a key to one cached row</td><td>1.4k/s</td><td>918/s</td><td>4.8k/s</td><td>1.9k/s</td><td>-</td><td>-</td><td><strong>39.4k/s</strong></td><td>4.7k/s</td><td>4.7k/s</td></tr>
<tr><td>follow a key back to many rows</td><td>1.3k/s</td><td>718/s</td><td>2.1k/s</td><td>1.0k/s</td><td>-</td><td>-</td><td>3.6k/s</td><td>3.8k/s</td><td><strong>3.8k/s</strong></td></tr>
<tr><td>insert many (1000)</td><td>5.2k/s</td><td>5.1k/s</td><td>-</td><td>3.0k/s</td><td>52.6k/s</td><td>54.1k/s</td><td>63.9k/s</td><td>63.8k/s</td><td><strong>64.1k/s</strong></td></tr>
<tr><td>update many (1000)</td><td>183/s</td><td>86/s</td><td>181/s</td><td><strong>184/s</strong></td><td>183/s</td><td>88/s</td><td>89/s</td><td>89/s</td><td>89/s</td></tr>
<tr><td>delete one</td><td>3.7k/s</td><td>2.5k/s</td><td><strong>5.2k/s</strong></td><td>4.0k/s</td><td>2.5k/s</td><td>4.5k/s</td><td>4.7k/s</td><td>5.0k/s</td><td>5.0k/s</td></tr>
<tr><td>delete many (1000)</td><td>903/s</td><td>755/s</td><td>962/s</td><td>1.1k/s</td><td>926/s</td><td><strong>1.2k/s</strong></td><td>1.1k/s</td><td>1.1k/s</td><td>1.1k/s</td></tr>
<tr><td>aggregate</td><td>208/s</td><td>31/s</td><td>-</td><td>170/s</td><td>151/s</td><td>158/s</td><td><strong>283/s</strong></td><td>280/s</td><td>281/s</td></tr>
<tr><td>join</td><td>8.8k/s</td><td>5.5k/s</td><td>47.8k/s</td><td>21.9k/s</td><td>-</td><td>-</td><td>58.6k/s</td><td><strong>68.2k/s</strong></td><td>67.9k/s</td></tr>
<tr><td>fetch documents without reading JSON</td><td>73.4k/s</td><td>28.2k/s</td><td>50.9k/s</td><td>9.9k/s</td><td>58.0k/s</td><td>58.7k/s</td><td>76.6k/s</td><td>78.8k/s</td><td><strong>79.9k/s</strong></td></tr>
<tr><td>fetch documents and read JSON</td><td>9.9k/s</td><td>8.2k/s</td><td>9.6k/s</td><td>9.7k/s</td><td>9.4k/s</td><td>9.8k/s</td><td>11.0k/s</td><td><strong>11.1k/s</strong></td><td>11.0k/s</td></tr>
<tr><td>count</td><td>1.0k/s</td><td>911/s</td><td>1.4k/s</td><td>1.4k/s</td><td>1.3k/s</td><td><strong>1.6k/s</strong></td><td>1.6k/s</td><td>1.6k/s</td><td>1.6k/s</td></tr>
<tr><td>reconnect in process</td><td><strong>259/s</strong></td><td>233/s</td><td>-</td><td>-</td><td>-</td><td>-</td><td>243/s</td><td>241/s</td><td>241/s</td></tr>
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
