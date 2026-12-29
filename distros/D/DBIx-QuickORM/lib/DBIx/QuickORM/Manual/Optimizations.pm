package DBIx::QuickORM::Manual::Optimizations;
use strict;
use warnings;

our $VERSION = '0.000041';

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Manual::Optimizations - What is fast, what is slow, and the faster alternatives, with numbers.

=head1 DESCRIPTION

This manual shows what the default forms cost, what is faster, and what the
faster form gives up. Timings for DBIx::Class and raw DBI are given alongside
for scale. L<DBIx::QuickORM::Manual::Comparisons> compares QuickORM with
other ORMs, its lookup tables with each other, and the databases with each
other.

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=head1 IF SOMETHING FEELS SLOW

=over 4

=item * Reading many rows you do not change

Use C<bare()>, which is 2.0x to 2.2x faster than row objects (L</READING MANY ROWS>).

=item * Changing hashrefs you read with C<bare()>

Write them back with C<cas_update()> on the ORM (L</READING MANY ROWS>).

=item * Reading many rows as row objects you will not write

Use C<no_cache()>, which is 1.2x faster.

=item * Reading a JSON or date field you only display or pass on

Use C<raw_field()> (L</READING FIELDS>).

=item * Large fields you rarely read

Leave them out with C<auto_omit> or C<omit>, and ask for them with C<fields()> when you need them (L</LEAVING FIELDS OUT>).

=item * C<first()> for one row of a query that matches many

Use C<one()>, which fetches a single row (L</FINDING ROWS>).

=item * A loop of C<find()> calls

Use one handle with C<-in> (L</FINDING ROWS>).

=item * A loop of C<insert()> calls

Use C<insert_many()>, in void context when you need nothing back (L</WRITING>).

=item * A loop of C<update()> calls making the same change

Use C<update()> on a handle (L</WRITING>).

=item * A loop of small transactions

Put one transaction around the loop, when it should commit or roll back as a whole.

=item * Writes got slower after turning on C<debug>

Turn C<debug> off outside debugging (L</DEBUG>).

=item * Reading many rows, rarely writing them, outside transactions

Try the C<Scoped> lookup table, which builds row objects faster and still refuses to write row data fetched outside the current transaction. C<Unchecked> is a few percent faster again, with no safety net. Both give up C<Identity>'s cache (L</LOOKUP TABLES>).

=item * A slow start with many tables

Use the scan instead of table classes, and turn off C<autotype> when you need no types (L</STARTUP>).

=back

=head1 THE NUMBERS

=over 4

=item * The operation times come from a run on 2026-12-19, with QuickORM at commit a023987a6 and the default lookup table, C<Identity>.

=item * That run used the benchmark scripts, the machine, and the settings described in L<DBIx::QuickORM::Manual::Comparisons/"HOW THE BENCHMARKS WERE RUN">. The machine was a laptop running nothing else, with turbo off. The servers and the ORM ran on cores of their own, with deep CPU idle states off. Times are about 2.5 times longer than the same laptop gives with turbo on. Compare ratios, not times.

=item * The operation times cover four databases: MariaDB 12.3, MySQL 8.4, PostgreSQL 18, and SQLite. The servers were throwaway servers keeping their data on tmpfs, reached over 127.0.0.1. A range spans all four unless it says otherwise.

=item * The startup times come from an earlier run on another machine (16 cores, 32 threads), with turbo on, on 2026-12-02 from commit e2589b8b. They cover six databases: two MariaDB releases, two MySQL releases, PostgreSQL, and SQLite. The startup times of DBIx::Class and raw DBI come from a run earlier that day on the same machine. The lookup table does not change startup much.

=item * DBIx::Class ran with InflateColumn::DateTime and a JSON inflator.

=item * The benchmark has its own C<users> and C<posts> tables, like the documentation schema, plus C<docs> rows holding about 6 KB of JSON each.

=item * Times are in µs (microseconds) unless marked ms or s. 1 ms is 1,000 µs. 15 µs a call is about 67,000 calls a second.

=item * An operation's time is the median of three passes. In each pass, every scenario ran in a fresh process, and its time is the median of nine runs. A startup time is the median of five fresh processes after a warmup. At 10,000 tables it is the median of six fresh processes, and of five to seven for DBIx::Class.

=item * Times for reads of many rows are per row.

=item * The benchmark lives in the repository's F<agent_scripts/bench>, not in the CPAN distribution.

=item * The numbers grow stale as QuickORM changes. Treat them as orders of magnitude, and measure your own code.

=back

=head1 READING MANY ROWS

=for highlighter language=perl

    my @rows  = $orm->handle('posts')->all;                                # row objects, canonical, in the row cache
    my @fresh = $orm->handle('posts')->no_cache->all;                      # row objects, not in the row cache
    my @data  = $orm->handle('posts')->data_only->all;                     # copies of the row cache's hashes
    my @canon = $orm->handle('posts')->data_only(canonical => 1)->all;    # the row cache's own hashes, read-only
    my @bare  = $orm->handle('posts')->bare->all;                          # hashrefs that are never put in the row cache

    my $views = $bare[0]->{views};

Write a hashref from C<bare()> back with C<cas_update()> on the ORM. It
returns the new row data. It returns undef if a compared field changed or the row is gone.

    my ($post) = $orm->handle('posts')->where({id => $post_id})->bare->all;
    my $saved  = $orm->cas_update(posts => $post, {views => $post->{views} + 1});

Fetching 1000 posts and reading one field, per row:

=over 4

=item * Default row objects: 11 to 12 µs

=item * C<no_cache()>: 8.7 to 9.9 µs

=item * C<data_only()>, copies: 8.5 to 10 µs

=item * C<< data_only(canonical => 1) >>, no copies: 6.5 to 7.8 µs

=item * C<bare()>: 4.7 to 5.9 µs

=item * DBIx::Class objects: 11 to 12 µs

=item * DBIx::Class HashRefInflator: 6.9 to 8.2 µs

=item * Raw DBI hashrefs: 3.9 to 5.8 µs

=item * Walking them one at a time with C<next()>: 16 to 18 µs, DBIx::Class 32 to 33 µs

=back

B<NOTES:>

=over 4

=item 1.

Default rows go into the row cache (L<DBIx::QuickORM::Manual::Caching>). Skipping the cache saved 16% to 17% of the read time.

=item 2.

Rows read with C<no_cache()> are not canonical. To write one, use C<cas_update()>, pass C<< enforce_canon => 0 >>, or call C<refresh()> first.

=item 3.

C<data_only()> returns copies. Each hashref is a shallow copy of the row cache's hash, so you may change it.

=item 4.

C<< data_only(canonical => 1) >> returns the row cache's own hashes without copying them, which is 1.3x faster than C<data_only()>. These hashes are read-only. Never change one.

=item 5.

C<bare()> skips the row cache. It returns hashrefs straight from the fetch, with no inflation and no row methods.

=item 6.

The ORM's CRUD operations take a hashref wherever a row is expected (L<DBIx::QuickORM::Manual::RowClasses>).

=item 7.

If a table has no primary key, its rows never use the row cache and cannot be refreshed or updated one by one.

=back

=head1 READING FIELDS

    my $user  = $orm->find(users => $id);
    my $prefs = $user->field('prefs');                        # a Perl hash, decoded on every read
    my $json  = $user->raw_field('prefs');                    # the stored text
    my $year  = substr($user->raw_field('created'), 0, 4);    # no DateTime built

Fetching 1000 users and reading one typed field, per row:

=over 4

=item * JSON with C<field()>: 20 to 23 µs

=item * JSON with C<raw_field()>: 14 to 18 µs

=item * DBIx::Class JSON: 22 to 24 µs

=item * DateTime year with C<field()>: 169 to 173 µs

=item * Date text with C<raw_field()>: 14 to 17 µs

=item * DBIx::Class DateTime year: 167 to 178 µs

=item * A 6 KB JSON document read whole: 259 to 411 µs, DBIx::Class 271 to 426 µs

=back

B<NOTES:>

=over 4

=item 1.

A JSON field is decoded again on every read, which is faster than copying decoded data. Changing the decoded value cannot change the row.

=item 2.

QuickORM's JSON read took 8% to 10% less time than DBIx::Class's, and was about even on MySQL.

=item 3.

A DateTime or UUID field inflates on first read, and the row keeps the result. The DateTime object itself is built only when used.

=item 4.

Building the DateTime is nearly all of the date cost, for both ORMs.

=item 5.

In a row class of your own, test the table object from C<qorm_table()> with
C<ref()>, not for truth. A truth test calls the C<bool> overload, which adds a
Perl sub call on every read (L<DBIx::QuickORM::Map::Table>).

=back

=head1 LEAVING FIELDS OUT

    my $lean = DBIx::QuickORM->new(
        connect   => $connect,
        auto_omit => {types => ['JSON']},    # leave JSON fields out of default selects
    );

    my @names = map { $_->field('name') } $lean->handle('users')->all;    # prefs never fetched

    # asked for up front: no extra query per row
    my @prefs = map { $_->field('prefs') } $lean->handle('users')->fields([qw/name prefs/])->all;

Fetching 1000 rows and reading a plain field, per row:

=over 4

=item * Documents with about 6 KB of JSON, default: 16 to 26 µs, and 175 µs on MySQL

=item * The same with C<auto_omit>: 9.0 to 11 µs

=item * DBIx::Class, every column: 15 to 26 µs, and 173 µs on MySQL

=item * DBIx::Class, listing columns: 9.4 to 12 µs

=item * Users with small JSON, default: 11 to 14 µs

=item * The same with C<auto_omit>: 10 to 11 µs

=back

Reading the left-out field anyway, per row:

=over 4

=item * Small JSON with C<auto_omit> and no C<fields()>: 252 to 348 µs, against 20 to 23 µs by default

=item * Large JSON, the same: 494 to 732 µs, against 259 to 411 µs by default

=item * Large JSON with C<fields()> asking for it: 254 to 413 µs

=back

B<NOTES:>

=over 4

=item 1.

The gain grows with the field's size. It is 18x on MySQL, which is slow to send large JSON (raw DBI took 166 µs a row there too). For small fields it saves 6% to 8%, and 23% on MySQL.

=item 2.

C<auto_omit> leaves fields out by ORM type or database type. It skips tables without a primary key. It also skips tables whose default fields are already set by C<omit>, C<default_fields>, or a C<db_map> you passed.

=item 3.

C<auto_omit> keeps primary, unique, and foreign key fields.

=item 4.

C<< omit => {users => ['prefs']} >> leaves out named fields of one table. Use C<default_fields> to name the fields to keep instead (L<DBIx::QuickORM>).

=item 5.

C<omit> croaks if it names a primary key field. C<default_fields> always includes the primary key fields, even when you leave them out.

=item 6.

MariaDB reports JSON fields as text. Name their type with C<types> (the benchmark did) or match them with C<db_types>.

=item 7.

On a row object, the first read of a left-out field sends a query for that row. A hashref from C<bare()> or C<data_only()> just lacks the key. Name the field in C<fields()> on the handles that read it.

=item 8.

With C<auto_omit> or C<omit>, a row object that has read a left-out field becomes stale when a later query fetches the same row without that field. After that, C<update()> and C<delete()> on the row will croak until you call C<refresh()> on it. C<cas_update()> still works. To avoid this, pass every field already in the row to C<fields()> on that query (L<DBIx::QuickORM::Manual::Caching/FIELDS LEFT OUT OF A SELECT>).

=item 9.

C<canon_status()> on a row returns the reason the row is not canonical. With C<debug> on, it also reports the call that replaced the row.

=back

=head1 FINDING ROWS

    my @users = $orm->handle('users')->where({id => {-in => \@ids}})->all;    # one query

    my $newest = $orm->handle('users')->order_by({-desc => 'id'})->one;    # LIMIT 1

Finding a user by primary key, per find:

=over 4

=item * C<find()>, row not in cache: 118 to 221 µs

=item * C<find()>, the canonical copy already holding every field asked for: 35 µs, with no query

=item * DBIx::Class C<find()>: 851 to 949 µs

=item * Raw DBI: 30 to 120 µs

=back

B<NOTES:>

=over 4

=item 1.

Each C<find()> call that misses the cache sends a query.

=item 2.

C<first()> fetches every row the query matches. C<one()> fetches only the row it returns.

=item 3.

With C<-in>, the database returns the rows in its own order, once each. Rebuild the input's order or duplicates yourself.

=back

=head1 FOLLOWING KEYS AND JOINS

    my @per_user = $orm->handle('posts')->group_by('user_id')->fields({
        user_id => 'user_id',
        n       => [count => '*'],
    })->bare->all;

=over 4

=item * Following a post's key to its author: 207 to 309 µs, DBIx::Class 1.06 to 1.16 ms. QuickORM takes 116 to 119 µs when the author is already in cache.

=item * Following a user's key back to their 10 posts: 457 to 581 µs, DBIx::Class 1.14 to 1.27 ms

=item * Joining posts to authors, per row: 63 to 71 µs, DBIx::Class 280 to 289 µs

=item * A GROUP BY over 10000 posts into 1000 groups: 6.7 to 30 ms, DBIx::Class 9.5 to 33 ms

=back

B<NOTES:>

=over 4

=item 1.

Each handle from C<follow_fk()> sends a query when read, unless C<one()> or C<only()> finds the row in the row cache (L<DBIx::QuickORM::Manual::Caching/"CACHE HITS">). In a loop, use a join to fetch the pairs in one query. C<left_join()> keeps rows with no match (L<DBIx::QuickORM::Manual::Joins>).

=item 2.

A grouped read is 1.2x to 1.4x faster than DBIx::Class, and about even on MySQL.

=item 3.

Aggregate rows are blessed directly, so they are cheap to build. C<field()> inflates only fields that have a type.

=item 4.

C<bare()> on a grouped handle returns hashrefs (not measured).

=back

=head1 WRITING

    # one statement, nothing read back
    $orm->insert_many(posts => [map { {user_id => $id, title => "Post $_"} } 1 .. 100]);

    # one UPDATE changes every matching row
    my $changed = $orm->handle('posts')->where({user_id => $id})->update({views => 0});

    # one transaction around the loop
    $orm->txn(sub { $orm->insert(posts => {user_id => $id, title => "Draft $_"}) for 1 .. 10 });

Per row:

=over 4

=item * C<insert()> with C<< read_back => 'off' >>, nothing read back: 320 to 363 µs, DBIx::Class C<create()> 655 to 722 µs (1.9x to 2.3x faster)

=item * C<insert()> with the default C<read_back>, which reads each row back: 326 to 756 µs. MySQL has no C<RETURNING>, so the default reads the row back with a C<SELECT>, which costs 393 µs. The other databases get the row back with C<RETURNING> in the insert itself, which costs 1.5 to 19 µs.

=item * C<insert_many()> of 1000, void context: 28 to 64 µs, DBIx::Class C<populate()> 29 to 134 µs

=item * C<insert_many()> of 1000, rows back: 44 to 79 µs, DBIx::Class C<populate()> 450 to 614 µs

=item * Raw DBI, one prepared C<INSERT> per row in a transaction: 103 to 111 µs on the servers, 7.7 µs on SQLite

=item * C<update()> of a fetched row with C<< read_back => 'off' >>: 312 to 395 µs, DBIx::Class 445 to 567 µs (1.4x to 1.5x faster)

=item * C<update()> of a fetched row with the default C<read_back>, which reads the row back: 342 to 791 µs. The read-back costs 394 to 395 µs on MySQL and MariaDB, where it uses a C<SELECT>, and 30 to 44 µs on PostgreSQL and SQLite, where it uses C<RETURNING>.

=item * A transaction holding one insert with C<< read_back => 'off' >>: 550 to 762 µs, DBIx::Class 758 to 921 µs (1.2x to 1.4x faster)

=item * A transaction holding one insert that gets its row back, the default: 552 to 961 µs. The read-back costs 199 µs on MySQL, and 2.6 to 18 µs on the other databases.

=item * A nested transaction (savepoint) holding one insert with C<< read_back => 'off' >>: 402 to 609 µs, DBIx::Class 790 to 880 µs (1.4x to 2.0x faster)

=item * A nested transaction holding one insert that gets its row back, the default: 404 to 804 µs. The read-back costs 196 µs on MySQL, and 2.3 to 21 µs on the other databases.

=back

Per statement:

=over 4

=item * C<update()> on a handle, 1000 rows: 1.4 to 15 ms, against about 340 to 790 ms one row at a time

=item * C<count()>: 108 to 129 µs on SQLite and MariaDB, 2.3 to 2.6 ms on PostgreSQL and MySQL (raw DBI 2.2 to 2.6 ms), DBIx::Class 786 µs to 3.3 ms

=back

B<NOTES:>

=over 4

=item 1.

In void context, C<insert_many()> is 2.0x to 3.1x faster than C<populate()> on the servers, and about even on SQLite (28 against 29 µs).

=item 2.

C<update()> on a handle returns a count, and drops the table's rows from the cache. Row objects you already fetched from the table are no longer current, and need C<refresh()> before a write.

=item 3.

With C<RETURNING>, the default fields and the fields written are read back after an C<insert()> that returns its row, and after C<update()> on a row. After C<update()> on a row, the fields already in the row are read back too.

=item 4.

MySQL has no C<RETURNING>, and QuickORM does not use C<UPDATE ... RETURNING> on MariaDB (L<DBIx::QuickORM::Manual::Dialects/RETURNING>). For those writes QuickORM reads the row back with a C<SELECT> in the same transaction. With C<< read_back => 'off' >> the row is not read back, and a field that was not written is fetched the first time you read it (C<read_back> in L<DBIx::QuickORM/CONSTRUCTION>).

=item 5.

On MySQL, C<insert_many()> returns rows only when every row carries its key.

=back

=head1 DEBUG

    my $traced = DBIx::QuickORM->new(connect => $connect, debug => 1);    # records which call made a row stale

Extra cost per operation:

=over 4

=item * C<find()>, row not in cache: 3.6 to 4.6 µs

=item * C<update()> of a fetched row: 20 to 27 µs

=item * C<insert()>, getting the row back: 7.9 to 12 µs

=item * A fetch of many rows: nothing per row, unless it replaces canonical copies, each of which gets a note

=back

B<NOTES:>

=over 4

=item 1.

With C<debug> on, C<canon_status()> and the error for writing a stale row report the call that replaced the row (L<DBIx::QuickORM::Manual::Caching>).

=item 2.

C<debug> is off by default because every call that can write row data then records its caller.

=item 3.

Turn C<debug> on while chasing a stale row, or in development and tests.

=back

=head1 LOOKUP TABLES

    my $scoped = DBIx::QuickORM->new(connect => $connect, lookup => 'Scoped');    # no row cache

The three lookup tables trade safety for speed:

=over 4

=item * C<Identity>, the default, is the safest, at a slightly lower speed. It keeps one canonical copy of each row, so C<find()> sends no query when the row is already in cache (L<DBIx::QuickORM::Manual::Caching/"CACHE HITS">). Before each write, the ORM checks that the row data is canonical and was not rolled back.

=item * C<Scoped> balances transaction safety and speed. It keeps no cache, so every copy is canonical outside a transaction. Inside a transaction, it refuses to write row data fetched outside that transaction, and it refuses rolled-back row data. It is within a few percent of C<Unchecked> on reads (L<DBIx::QuickORM::LookupTable::Scoped>).

=item * C<Unchecked> has no safety net, for code that keeps its own rows current. It keeps no cache and checks nothing, except that a row inserted in a rolled-back transaction cannot be written or inserted again (L<DBIx::QuickORM::LookupTable::Unchecked>).

=back

Even C<Identity> is faster than DBIx::Class at the same work. DBIx::Class's
C<create()> and C<update()> read nothing back, and neither does QuickORM with
C<< read_back => 'off' >>. Set that way, the one-row writes in
L</WRITING> are 1.2x to 2.3x faster than DBIx::Class.

By default QuickORM reads the row back after each write. On MariaDB,
PostgreSQL and SQLite, C<RETURNING> gets the row back in the insert itself,
which adds 1.5 to 21 µs to each insert. MySQL has no C<RETURNING>
(L<DBIx::QuickORM::Manual::Dialects/RETURNING>), so there the default reads
the row back with a C<SELECT>, which adds 196 to 393 µs to each insert. On an
update the read-back adds 30 to 44 µs on PostgreSQL and SQLite, and 394 to
395 µs on MySQL and MariaDB.

C<Identity>'s checks catch writes from stale data, and a repeated C<find()>
sends no query when the row is still in cache.
L<DBIx::QuickORM::Manual::Comparisons/"LOOKUP TABLES"> compares the speed of
the three.

Pick a lookup table for the checks it makes, not for speed. The differences
between lookup tables are smaller than those between the default forms and the
faster forms on this page.

=head1 STARTUP

    my $quick = DBIx::QuickORM->new(connect => $connect, autotype => undef);    # no types loaded, nothing inflated

    # a later new() in the same process reuses the first scan
    my $again = DBIx::QuickORM->new(connect => $connect);

    # after changing tables in a running process
    my $fresh = DBIx::QuickORM->new(connect => $connect, rescan => 1);

Time for a fresh process to load, build, find one row, and read a date and a
JSON value, in ms, at 10, 100, and 1000 tables, from the earlier startup run:

=over 4

=item * Scan, C<< autotype => undef >>: 47 to 59, 53 to 65, 117 to 163

=item * Scan with types: 115 to 130, 125 to 140, 203 to 246

=item * Table classes: 121 to 135, 138 to 151, 325 to 359

=item * DBIx::Class classes, no inflation: 61 to 70, 80 to 88, 390 to 398

=item * DBIx::Class classes, inflating dates and JSON: 115 to 125, 141 to 150, 529 to 540

=item * DBIx::Class::Schema::Loader: 166 to 268, 512 to 5086, and 6.7 to 75 s (left out on MySQL at 1000 tables, where one run takes over 8 minutes)

=back

The same at 10,000 tables, in s, on SQLite, PostgreSQL, and MariaDB 12.3:

=over 4

=item * Scan, C<< autotype => undef >>: 1.3 to 1.6

=item * Scan with types: 1.5 to 1.8

=item * Table classes: 2.7 to 3.0

=item * DBIx::Class classes, no inflation: 21

=back

Rebuilding in a running process and finding one row, in ms, from the same run as the operation times:

=over 4

=item * Reusing the scan: 1.8 on SQLite, 2.7 to 2.9 on MariaDB and MySQL, 7.2 on PostgreSQL

=item * DBIx::Class, cloning its compiled classes: 1.9, 2.2 to 2.3, and 6.3

=item * With C<rescan>: 3.5, 5.8 to 12, and 28

=back

B<NOTES:>

=over 4

=item 1.

In the earlier startup run, at 10 tables, scan with types, the first query and its two field reads took 59 to 61 ms, mostly loading DateTime and its formatters. DBIx::Class's first inflated read took 54 to 56 ms.

=item 2.

If a program touches no date at startup, not even a date primary key, it does not pay that cost.

=item 3.

A scan builds faster than table classes, which are compiled and merged onto the scan.

=item 4.

With C<autotype> off and no C<types>, nothing is inflated, so nothing loads DateTime. Not loading DateTime is most of the difference above.

=item 5.

In the earlier startup run, turning C<autotype> off also saved 4.7 to 6.6 ms of build at 10 tables, and 12 to 17 ms at 1000. Fields come back as stored (L<DBIx::QuickORM::Manual::Types>).

=item 6.

The first scan of a database is kept for the process, so another ORM for the same database and session does not run the scan again.

=item 7.

In-memory SQLite and DuckDB databases, and PostgreSQL sessions with temporary tables, always run the scan.

=item 8.

Pass C<rescan> only when the tables changed.

=back

=head1 SEE ALSO

=over 4

=item * L<DBIx::QuickORM::Manual::Caching> - What the row cache does.

=item * L<DBIx::QuickORM::LookupTable::Scoped> and L<DBIx::QuickORM::LookupTable::Unchecked> - The lookup tables without a cache.

=item * L<DBIx::QuickORM::Manual::RowClasses> - Hashrefs and row classes.

=item * L<DBIx::QuickORM::Manual::BulkInsert> - C<insert_many()>.

=item * L<DBIx::QuickORM::Manual::DBIC> - The same tasks side by side with DBIx::Class.

=item * L<DBIx::QuickORM::Manual::Comparisons> - QuickORM against other ORMs, its lookup tables against each other, and the databases against each other.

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
