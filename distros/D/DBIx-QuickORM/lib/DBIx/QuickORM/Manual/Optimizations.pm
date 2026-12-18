package DBIx::QuickORM::Manual::Optimizations;
use strict;
use warnings;

our $VERSION = '0.000039';

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Manual::Optimizations - What is fast, what is slow, and the faster alternatives, with numbers.

=head1 DESCRIPTION

This manual shows what the default forms cost, what is faster, and what the
faster form gives up. Timings for DBIx::Class and raw DBI are given alongside
for scale. L</LOOKUP TABLES> puts the two ORMs side by side for each database,
and L<DBIx::QuickORM::Manual::DBIC/"PERFORMANCE COMPARISONS"> sums up the
difference.

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=head1 IF SOMETHING FEELS SLOW

=over 4

=item * Reading many rows you do not change

Use C<bare()>, which is 2.0x to 2.3x faster than row objects (L</READING MANY ROWS>).

=item * Changing hashrefs you read with C<bare()>

Write them back with C<cas_update()> on the ORM (L</READING MANY ROWS>).

=item * Reading many rows as row objects you will not write

Use C<no_cache()>, which is 1.2x to 1.3x faster.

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

=item * The operation times were collected on 2026-12-12 from commit ac0f757b, with the default lookup table, C<Identity>. L</LOOKUP TABLES> has a later run of all three on another machine, described there.

=item * The startup times come from an earlier run, on 2026-12-02 from commit e2589b8b. The startup times of DBIx::Class and raw DBI come from a run earlier that day on the same machine. The lookup table does not change startup much.

=item * They come from one machine (16 cores, 32 threads), with throwaway servers keeping their data on tmpfs.

=item * They cover six databases: two MariaDB releases, two MySQL releases, PostgreSQL, and SQLite. A range spans all six unless it says otherwise.

=item * DBIx::Class ran with InflateColumn::DateTime and a JSON inflator.

=item * The benchmark has its own C<users> and C<posts> tables, like the documentation schema, plus C<docs> rows holding about 6 KB of JSON each.

=item * Times are in µs (microseconds) unless marked ms or s. 1 ms is 1,000 µs. 15 µs a call is about 67,000 calls a second.

=item * An operation's time is the median of five passes, each the median of nine runs. A startup time is the median of five fresh processes after a warmup. At 10,000 tables it is the median of six fresh processes, and of five to seven for DBIx::Class.

=item * Times for reads of many rows are per row.

=item * The machine's load during the operation runs was about 4 to 5, its usual level with the benchmark running.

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

=item * Default row objects: 1.4 to 1.7 µs

=item * C<no_cache()>: 1.2 to 1.3 µs

=item * C<data_only()>, copies: 1.2 to 1.5 µs

=item * C<< data_only(canonical => 1) >>, no copies: 0.85 to 1.06 µs

=item * C<bare()>: 0.63 to 0.81 µs

=item * DBIx::Class objects: 1.7 to 1.9 µs

=item * DBIx::Class HashRefInflator: 0.98 to 1.20 µs

=item * Raw DBI hashrefs: 0.58 to 0.77 µs

=item * Walking them one at a time with C<next()>: 2.3 to 2.5 µs, DBIx::Class 4.3 to 4.5 µs

=back

B<NOTES:>

=over 4

=item 1.

Default rows go into the row cache (L<DBIx::QuickORM::Manual::Caching>). Skipping the cache saved 15% to 25% of the read time.

=item 2.

Rows read with C<no_cache()> are not canonical. To write one, use C<cas_update()>, pass C<< enforce_canon => 0 >>, or call C<refresh()> first.

=item 3.

C<data_only()> returns copies. Each hashref is a shallow copy of the row cache's hash, so you may change it.

=item 4.

C<< data_only(canonical => 1) >> returns the row cache's own hashes without copying them, which is 1.3x to 1.5x faster than C<data_only()>. These hashes are read-only. Never change one.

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

=item * JSON with C<field()>: 3.2 to 3.9 µs

=item * JSON with C<raw_field()>: 2.4 to 3.0 µs

=item * DBIx::Class JSON: 3.7 to 4.2 µs

=item * DateTime year with C<field()>: 23 to 24 µs

=item * Date text with C<raw_field()>: 2.1 to 2.8 µs

=item * DBIx::Class DateTime year: 23 to 24 µs

=item * A 6 KB JSON document read whole: 34 to 58 µs, DBIx::Class 62 to 88 µs

=back

B<NOTES:>

=over 4

=item 1.

A JSON field is decoded again on every read, which is faster than copying decoded data. Changing the decoded value cannot change the row.

=item 2.

QuickORM's JSON read took 6% to 13% less time than DBIx::Class's.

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

=item * Documents with about 6 KB of JSON, default: 2.8 to 5.2 µs, and 26 µs on MySQL

=item * The same with C<auto_omit>: 1.4 to 1.7 µs

=item * DBIx::Class, every column: 2.9 to 6.2 µs, and 26 to 27 µs on MySQL

=item * DBIx::Class, listing columns: 1.7 to 1.9 µs

=item * Users with small JSON, default: 1.8 to 2.5 µs

=item * The same with C<auto_omit>: 1.7 to 1.8 µs

=back

Reading the left-out field anyway, per row:

=over 4

=item * Small JSON with C<auto_omit> and no C<fields()>: 35 to 49 µs, against 3.2 to 3.9 µs by default

=item * Large JSON, the same: 69 to 118 µs, against 34 to 58 µs by default

=item * Large JSON with C<fields()> asking for it: 36 to 59 µs

=back

B<NOTES:>

=over 4

=item 1.

The gain grows with the field's size. It is 17x on MySQL, which is slow to send large JSON (raw DBI took 25 µs a row there too). For small fields it saves 6% to 9%, and 27% to 31% on MySQL.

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

=item * C<find()>, row not held: 14 to 24 µs

=item * C<find()>, the canonical copy already holding every field asked for: 4.6 to 4.9 µs, with no query

=item * DBIx::Class C<find()>: 149 to 169 µs

=item * Raw DBI: 4.0 to 13 µs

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

=item * Following a post's key to its author: 83 to 128 µs, DBIx::Class 434 to 541 µs. QuickORM takes 42 µs when the author is already held. These figures come from the later run in L</LOOKUP TABLES>.

=item * Following a user's key back to their 10 posts: 78 to 117 µs, DBIx::Class 198 to 223 µs

=item * Joining posts to authors, per row: 14 to 15 µs, DBIx::Class 44 to 46 µs

=item * A GROUP BY over 10000 posts into 1000 groups: 1.04 to 6.2 ms, DBIx::Class 1.6 to 6.9 ms

=back

B<NOTES:>

=over 4

=item 1.

Each handle from C<follow_fk()> sends a query when read, unless C<one()> or C<only()> finds the row in the row cache (L<DBIx::QuickORM::Manual::Caching/"CACHE HITS">). In a loop, use a join to fetch the pairs in one query. C<left_join()> keeps rows with no match (L<DBIx::QuickORM::Manual::Joins>).

=item 2.

A grouped read is 1.3x to 1.5x faster than DBIx::Class, and only 1.11x to 1.16x on MySQL.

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

=item * C<insert()>, getting each row back: 37 to 71 µs, DBIx::Class C<create()> 106 to 119 µs

=item * C<insert_many()> of 1000, void context: 3.5 to 7.9 µs, DBIx::Class C<populate()> 3.9 to 16 µs

=item * C<insert_many()> of 1000, rows back: 5.8 to 11 µs, DBIx::Class C<populate()> 68 to 89 µs

=item * Raw DBI, one prepared C<INSERT> per row in a transaction: 9.7 to 13 µs on the servers, 1.05 µs on SQLite

=item * C<update()> of a fetched row: 49 to 80 µs, DBIx::Class 65 to 93 µs

=item * A transaction holding one insert: 76 to 135 µs, DBIx::Class 123 to 143 µs

=item * A nested transaction (savepoint) holding one insert: 55 to 100 µs, DBIx::Class 120 to 141 µs

=back

Per statement:

=over 4

=item * C<update()> on a handle, 1000 rows: 0.19 to 2.6 ms, against about 49 to 80 ms one row at a time

=item * C<count()>: 17 to 18 µs on SQLite and MariaDB, 373 to 438 µs on PostgreSQL and MySQL (raw DBI 358 to 418), DBIx::Class 138 to 576 µs

=back

B<NOTES:>

=over 4

=item 1.

In void context, C<insert_many()> is 1.7x to 2.2x faster than C<populate()> on the servers, and a little faster on SQLite (3.5 against 3.9 µs).

=item 2.

C<update()> on a handle returns a count, and drops the table's rows from the cache. Row objects you already fetched from the table are no longer current, and need C<refresh()> before a write.

=item 3.

With C<RETURNING>, the default fields and the fields written are read back after an C<insert()> that returns its row, and after C<update()> on a row. After C<update()> on a row, the fields already in the row are read back too.

=item 4.

MySQL has no C<RETURNING>, and QuickORM does not use MariaDB's on C<UPDATE> (L<DBIx::QuickORM::Manual::Dialects/RETURNING>). On those databases, when C<multi_statements> is on, a multi-statement batch is used to read back the row in the same request as the write (L<DBIx::QuickORM::Manual::Dialects/The batch>). With C<< read_back => ['as_given'] >> the row is not read back, and a field that was not written is fetched the first time you read it (C<read_back> in L<DBIx::QuickORM/CONSTRUCTION>).

=item 5.

On MySQL, C<insert_many()> returns rows only when every row carries its key.

=back

=head1 DEBUG

    my $traced = DBIx::QuickORM->new(connect => $connect, debug => 1);    # records which call made a row stale

Extra cost per operation, from the later run in L</LOOKUP TABLES> at commit e4a498da9:

=over 4

=item * C<find()>, row not held: up to 2.2 µs, within the noise on some databases

=item * C<update()> of a fetched row: 11 to 25 µs

=item * C<insert()>, getting the row back: up to 7.8 µs, within the noise on some databases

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

=item * C<Identity>, the default, is the safest, at a slightly lower speed. It keeps one canonical copy of each row, so C<find()> sends no query when the row is already held (L<DBIx::QuickORM::Manual::Caching/"CACHE HITS">). Before each write, the ORM checks that the row data is canonical and was not rolled back.

=item * C<Scoped> balances transaction safety and speed. It keeps no cache, so every copy is canonical outside a transaction. Inside a transaction, it refuses to write row data fetched outside that transaction, and it refuses rolled-back row data. It is within a few percent of C<Unchecked> on reads (L<DBIx::QuickORM::LookupTable::Scoped>).

=item * C<Unchecked> has no safety net, for code that keeps its own rows current. It keeps no cache and checks nothing, except that a row inserted in a rolled-back transaction cannot be written or inserted again (L<DBIx::QuickORM::LookupTable::Unchecked>).

=back

Even C<Identity> is faster than DBIx::Class: 5.4x to 7.8x on a C<find()> by key, 5.6x to 6.2x on a join, and 1.1x
to 2.4x on one-row writes with no read-back (L<DBIx::QuickORM::Manual::DBIC/"PERFORMANCE COMPARISONS">). Its checks
catch writes from stale data, and a repeated C<find()> sends no query when the row is still held.

Rates under C<Scoped> and C<Unchecked>, against C<Identity>, across the four databases:

=over 4

=item * A join is 1.11x to 1.21x faster. Fetching all rows is 1.04x to 1.16x faster, iterating 1.04x to 1.10x, and a C<find()> by key 1.09x to 1.14x.

=item * Following a key to a row that is already held is 1.8x to 2.9x slower, because only C<Identity> keeps the row.

=item * Deleting one row is 1.13x to 1.20x faster.

=item * Writes of one row range from 0.94x to 1.31x.

=item * DateTime reads, counts, aggregates, and inserts and updates of many rows are about even (0.92x to 1.02x). So is fetching 6 KB documents without reading their JSON (1.00x to 1.06x).

=back

About the tables:

=over 4

=item * The tables are HTML. They show on MetaCPAN and other HTML views of this page, not in C<perldoc>.

=item * They were measured on a dedicated machine, at commit e4a498da9. Each scenario ran in a fresh process of its own, and each rate is the median of six passes, in operations a second.

=item * They cover MariaDB 12.3, MySQL 8.4, PostgreSQL 18, and SQLite: one long-term release of each MySQL-family server.

=item * Each database has one table per context: autocommit, inside a transaction (In TXN), a write in its own transaction (Own TXN), and a write in its own savepoint. A reads table follows, for the operations that take no C<read_back>.

=item * Each write row is labeled with its C<read_back> entry. The best rate in each row is in bold. A C<-> means DBIx::Class has no form of that entry. Rows that a database does not support are left out.

=item * DBIx::Class's forms: C<as-given> is a plain C<create()> or C<update()>. C<returning> is C<create()> with C<retrieve_on_insert>, which uses C<RETURNING> only on PostgreSQL. C<load> is C<create()> or C<update()>, then C<discard_changes()>. C<load-txn> is that inside C<txn_do()>, with C<< discard_changes({for => 'update'}) >>. C<batch>, and C<returning> on an update, have no form.

=item * Differences under about 10% are noise. MariaDB was the noisiest. Its fastest bulk delete pass was more than twice as fast as its slowest.

=item * C<rebuild in process> is not like for like. QuickORM reuses the process's scan, while DBIx::Class clones compiled classes. Startup is not measured here (see L</STARTUP>).

=back

B<NOTES:>

=over 4

=item 1.

Pick a lookup table for the checks it makes, not for speed. The differences above are smaller than those between the default forms and the faster forms on this page.

=back

=head2 MariaDB 12.3

=head3 Autocommit

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th>Operation</th><th>DBIC</th><th>Identity</th><th>Scoped</th><th>Unchecked</th></tr>
</thead>
<tbody>
<tr><td>insert one, as-given</td><td>3.3k/s</td><td>7.1k/s</td><td><strong>7.5k/s</strong></td><td>7.2k/s</td></tr>
<tr><td>insert one, returning</td><td>-</td><td>7.2k/s</td><td>7.6k/s</td><td><strong>7.9k/s</strong></td></tr>
<tr><td>insert one, batch</td><td>-</td><td>5.5k/s</td><td>5.6k/s</td><td><strong>5.7k/s</strong></td></tr>
<tr><td>insert one, load</td><td>1.1k/s</td><td>3.9k/s</td><td><strong>4.0k/s</strong></td><td>3.9k/s</td></tr>
<tr><td>insert one, load-txn</td><td>1.1k/s</td><td>2.9k/s</td><td>3.0k/s</td><td><strong>3.0k/s</strong></td></tr>
<tr><td>update one, as-given</td><td>3.8k/s</td><td>7.2k/s</td><td>7.8k/s</td><td><strong>7.9k/s</strong></td></tr>
<tr><td>update one, batch</td><td>-</td><td>4.9k/s</td><td>5.2k/s</td><td><strong>5.3k/s</strong></td></tr>
<tr><td>update one, load</td><td>1.2k/s</td><td>4.5k/s</td><td>4.2k/s</td><td><strong>4.8k/s</strong></td></tr>
<tr><td>update one, load-txn</td><td>1.1k/s</td><td>3.4k/s</td><td>3.3k/s</td><td><strong>3.5k/s</strong></td></tr>
</tbody>
</table>

=end html

=head3 In TXN

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th>Operation</th><th>DBIC</th><th>Identity</th><th>Scoped</th><th>Unchecked</th></tr>
</thead>
<tbody>
<tr><td>insert one, as-given</td><td>3.9k/s</td><td>7.2k/s</td><td>7.5k/s</td><td><strong>8.0k/s</strong></td></tr>
<tr><td>insert one, returning</td><td>-</td><td>7.3k/s</td><td>7.6k/s</td><td><strong>7.9k/s</strong></td></tr>
<tr><td>insert one, batch</td><td>-</td><td>5.2k/s</td><td>5.5k/s</td><td><strong>5.8k/s</strong></td></tr>
<tr><td>insert one, load</td><td>1.3k/s</td><td>4.4k/s</td><td>4.6k/s</td><td><strong>4.7k/s</strong></td></tr>
<tr><td>insert one, load-txn</td><td>1.3k/s</td><td>4.5k/s</td><td>4.6k/s</td><td><strong>4.7k/s</strong></td></tr>
<tr><td>update one, as-given</td><td>4.7k/s</td><td>7.4k/s</td><td>8.0k/s</td><td><strong>8.4k/s</strong></td></tr>
<tr><td>update one, batch</td><td>-</td><td>4.4k/s</td><td>5.1k/s</td><td><strong>5.3k/s</strong></td></tr>
<tr><td>update one, load</td><td>1.4k/s</td><td>4.7k/s</td><td>4.9k/s</td><td><strong>5.0k/s</strong></td></tr>
<tr><td>update one, load-txn</td><td>1.4k/s</td><td>4.6k/s</td><td>5.0k/s</td><td><strong>5.1k/s</strong></td></tr>
</tbody>
</table>

=end html

=head3 Own TXN

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th>Operation</th><th>DBIC</th><th>Identity</th><th>Scoped</th><th>Unchecked</th></tr>
</thead>
<tbody>
<tr><td>insert one, as-given</td><td>2.5k/s</td><td>3.7k/s</td><td>3.9k/s</td><td><strong>3.9k/s</strong></td></tr>
<tr><td>insert one, returning</td><td>-</td><td>3.8k/s</td><td>3.9k/s</td><td><strong>4.0k/s</strong></td></tr>
<tr><td>insert one, batch</td><td>-</td><td>3.2k/s</td><td>3.3k/s</td><td><strong>3.3k/s</strong></td></tr>
<tr><td>insert one, load</td><td>1.0k/s</td><td>2.8k/s</td><td>2.9k/s</td><td><strong>2.9k/s</strong></td></tr>
<tr><td>insert one, load-txn</td><td>1.1k/s</td><td>2.8k/s</td><td>2.9k/s</td><td><strong>2.9k/s</strong></td></tr>
</tbody>
</table>

=end html

=head3 Own savepoint

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th>Operation</th><th>DBIC</th><th>Identity</th><th>Scoped</th><th>Unchecked</th></tr>
</thead>
<tbody>
<tr><td>insert one, as-given</td><td>3.1k/s</td><td>3.9k/s</td><td>4.2k/s</td><td><strong>4.2k/s</strong></td></tr>
<tr><td>insert one, returning</td><td>-</td><td>4.0k/s</td><td>4.3k/s</td><td><strong>4.4k/s</strong></td></tr>
<tr><td>insert one, batch</td><td>-</td><td>3.3k/s</td><td>3.6k/s</td><td><strong>3.6k/s</strong></td></tr>
<tr><td>insert one, load</td><td>1.3k/s</td><td>2.9k/s</td><td>3.0k/s</td><td><strong>3.2k/s</strong></td></tr>
<tr><td>insert one, load-txn</td><td>1.2k/s</td><td>2.9k/s</td><td>3.1k/s</td><td><strong>3.1k/s</strong></td></tr>
</tbody>
</table>

=end html

=head3 Reads

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th>Operation</th><th>DBIC</th><th>Identity</th><th>Scoped</th><th>Unchecked</th></tr>
</thead>
<tbody>
<tr><td>find one by key</td><td>2.6k/s</td><td>18.5k/s</td><td>20.8k/s</td><td><strong>20.8k/s</strong></td></tr>
<tr><td>fetch all</td><td>325.1k/s</td><td>357.3k/s</td><td>373.6k/s</td><td><strong>404.3k/s</strong></td></tr>
<tr><td>iterate</td><td>103.5k/s</td><td>229.6k/s</td><td>241.2k/s</td><td><strong>250.6k/s</strong></td></tr>
<tr><td>follow a key to one row</td><td>2.0k/s</td><td>10.8k/s</td><td>11.4k/s</td><td><strong>11.6k/s</strong></td></tr>
<tr><td>follow a key to one held row</td><td>2.0k/s</td><td><strong>23.6k/s</strong></td><td>11.3k/s</td><td>11.5k/s</td></tr>
<tr><td>follow a key back to many rows</td><td>2.0k/s</td><td>4.7k/s</td><td>5.4k/s</td><td><strong>5.9k/s</strong></td></tr>
<tr><td>insert many (1000)</td><td>23.3k/s</td><td>96.4k/s</td><td><strong>96.9k/s</strong></td><td>96.3k/s</td></tr>
<tr><td>bulk update (1000)</td><td>325/s</td><td>332/s</td><td>335/s</td><td><strong>337/s</strong></td></tr>
<tr><td>delete one</td><td>4.6k/s</td><td>9.5k/s</td><td>10.8k/s</td><td><strong>10.9k/s</strong></td></tr>
<tr><td>bulk delete (1000)</td><td>97/s</td><td>99/s</td><td>99/s</td><td><strong>101/s</strong></td></tr>
<tr><td>aggregate</td><td>382/s</td><td><strong>541/s</strong></td><td>521/s</td><td>521/s</td></tr>
<tr><td>join</td><td>8.8k/s</td><td>55.0k/s</td><td>61.4k/s</td><td><strong>63.6k/s</strong></td></tr>
<tr><td>read a DateTime</td><td><strong>16.6k/s</strong></td><td>16.5k/s</td><td>16.4k/s</td><td>16.3k/s</td></tr>
<tr><td>read JSON</td><td>162.1k/s</td><td>170.9k/s</td><td>178.6k/s</td><td><strong>184.6k/s</strong></td></tr>
<tr><td>fetch users without reading JSON</td><td>325.6k/s</td><td>346.1k/s</td><td>380.9k/s</td><td><strong>404.7k/s</strong></td></tr>
<tr><td>fetch documents without reading JSON</td><td>97.8k/s</td><td>99.8k/s</td><td>101.7k/s</td><td><strong>102.4k/s</strong></td></tr>
<tr><td>fetch documents and read JSON</td><td>10.5k/s</td><td><strong>12.3k/s</strong></td><td>12.0k/s</td><td>12.1k/s</td></tr>
<tr><td>count</td><td>2.7k/s</td><td>21.7k/s</td><td><strong>22.0k/s</strong></td><td>21.6k/s</td></tr>
<tr><td>rebuild in process (not like for like)</td><td>976/s</td><td>1.0k/s</td><td>1.0k/s</td><td><strong>1.0k/s</strong></td></tr>
</tbody>
</table>

=end html

=head2 MySQL 8.4

=head3 Autocommit

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th>Operation</th><th>DBIC</th><th>Identity</th><th>Scoped</th><th>Unchecked</th></tr>
</thead>
<tbody>
<tr><td>insert one, as-given</td><td>2.1k/s</td><td>3.8k/s</td><td><strong>4.5k/s</strong></td><td>4.0k/s</td></tr>
<tr><td>insert one, batch</td><td>-</td><td>3.3k/s</td><td>3.3k/s</td><td><strong>3.3k/s</strong></td></tr>
<tr><td>insert one, load</td><td>936/s</td><td>2.8k/s</td><td><strong>2.8k/s</strong></td><td>2.8k/s</td></tr>
<tr><td>insert one, load-txn</td><td>839/s</td><td>2.0k/s</td><td>2.0k/s</td><td><strong>2.1k/s</strong></td></tr>
<tr><td>update one, as-given</td><td>2.4k/s</td><td><strong>3.8k/s</strong></td><td>3.8k/s</td><td>3.6k/s</td></tr>
<tr><td>update one, batch</td><td>-</td><td>2.9k/s</td><td>3.0k/s</td><td><strong>3.2k/s</strong></td></tr>
<tr><td>update one, load</td><td>941/s</td><td>2.7k/s</td><td><strong>3.0k/s</strong></td><td>2.8k/s</td></tr>
<tr><td>update one, load-txn</td><td>861/s</td><td>2.1k/s</td><td><strong>2.2k/s</strong></td><td>2.1k/s</td></tr>
</tbody>
</table>

=end html

=head3 In TXN

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th>Operation</th><th>DBIC</th><th>Identity</th><th>Scoped</th><th>Unchecked</th></tr>
</thead>
<tbody>
<tr><td>insert one, as-given</td><td>3.7k/s</td><td>7.1k/s</td><td>7.5k/s</td><td><strong>7.7k/s</strong></td></tr>
<tr><td>insert one, batch</td><td>-</td><td>4.2k/s</td><td><strong>4.8k/s</strong></td><td>4.8k/s</td></tr>
<tr><td>insert one, load</td><td>1.3k/s</td><td>4.5k/s</td><td>4.7k/s</td><td><strong>4.7k/s</strong></td></tr>
<tr><td>insert one, load-txn</td><td>1.2k/s</td><td>4.5k/s</td><td>4.7k/s</td><td><strong>4.8k/s</strong></td></tr>
<tr><td>update one, as-given</td><td>4.7k/s</td><td>7.1k/s</td><td>7.6k/s</td><td><strong>8.0k/s</strong></td></tr>
<tr><td>update one, batch</td><td>-</td><td>3.8k/s</td><td>4.0k/s</td><td><strong>4.3k/s</strong></td></tr>
<tr><td>update one, load</td><td>1.3k/s</td><td>4.6k/s</td><td>4.8k/s</td><td><strong>4.9k/s</strong></td></tr>
<tr><td>update one, load-txn</td><td>1.3k/s</td><td>4.5k/s</td><td>4.7k/s</td><td><strong>4.9k/s</strong></td></tr>
</tbody>
</table>

=end html

=head3 Own TXN

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th>Operation</th><th>DBIC</th><th>Identity</th><th>Scoped</th><th>Unchecked</th></tr>
</thead>
<tbody>
<tr><td>insert one, as-given</td><td>1.9k/s</td><td>2.2k/s</td><td><strong>2.4k/s</strong></td><td>2.2k/s</td></tr>
<tr><td>insert one, batch</td><td>-</td><td>1.9k/s</td><td><strong>2.1k/s</strong></td><td>2.0k/s</td></tr>
<tr><td>insert one, load</td><td>844/s</td><td>1.7k/s</td><td><strong>1.7k/s</strong></td><td>1.7k/s</td></tr>
<tr><td>insert one, load-txn</td><td>834/s</td><td>1.7k/s</td><td>1.7k/s</td><td><strong>1.7k/s</strong></td></tr>
</tbody>
</table>

=end html

=head3 Own savepoint

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th>Operation</th><th>DBIC</th><th>Identity</th><th>Scoped</th><th>Unchecked</th></tr>
</thead>
<tbody>
<tr><td>insert one, as-given</td><td>2.7k/s</td><td>3.8k/s</td><td>4.0k/s</td><td><strong>4.1k/s</strong></td></tr>
<tr><td>insert one, batch</td><td>-</td><td>3.1k/s</td><td>3.1k/s</td><td><strong>3.2k/s</strong></td></tr>
<tr><td>insert one, load</td><td>1.1k/s</td><td>2.5k/s</td><td>2.8k/s</td><td><strong>2.8k/s</strong></td></tr>
<tr><td>insert one, load-txn</td><td>1.2k/s</td><td>2.5k/s</td><td>2.7k/s</td><td><strong>2.8k/s</strong></td></tr>
</tbody>
</table>

=end html

=head3 Reads

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th>Operation</th><th>DBIC</th><th>Identity</th><th>Scoped</th><th>Unchecked</th></tr>
</thead>
<tbody>
<tr><td>find one by key</td><td>2.2k/s</td><td>12.1k/s</td><td>13.1k/s</td><td><strong>13.2k/s</strong></td></tr>
<tr><td>fetch all</td><td>286.3k/s</td><td>305.4k/s</td><td>335.7k/s</td><td><strong>353.5k/s</strong></td></tr>
<tr><td>iterate</td><td>102.6k/s</td><td>210.6k/s</td><td>222.2k/s</td><td><strong>223.6k/s</strong></td></tr>
<tr><td>follow a key to one row</td><td>1.8k/s</td><td>7.8k/s</td><td>8.3k/s</td><td><strong>8.4k/s</strong></td></tr>
<tr><td>follow a key to one held row</td><td>1.9k/s</td><td><strong>24.1k/s</strong></td><td>8.2k/s</td><td>8.4k/s</td></tr>
<tr><td>follow a key back to many rows</td><td>1.7k/s</td><td>3.8k/s</td><td>3.8k/s</td><td><strong>3.9k/s</strong></td></tr>
<tr><td>insert many (1000)</td><td>20.3k/s</td><td><strong>76.2k/s</strong></td><td>75.1k/s</td><td>74.7k/s</td></tr>
<tr><td>bulk update (1000)</td><td>195/s</td><td><strong>200/s</strong></td><td>200/s</td><td>198/s</td></tr>
<tr><td>delete one</td><td>3.0k/s</td><td>5.0k/s</td><td>5.7k/s</td><td><strong>6.1k/s</strong></td></tr>
<tr><td>bulk delete (1000)</td><td>228/s</td><td>232/s</td><td>233/s</td><td><strong>236/s</strong></td></tr>
<tr><td>aggregate</td><td>85/s</td><td><strong>92/s</strong></td><td>92/s</td><td>91/s</td></tr>
<tr><td>join</td><td>9.0k/s</td><td>52.1k/s</td><td>57.9k/s</td><td><strong>58.1k/s</strong></td></tr>
<tr><td>read a DateTime</td><td><strong>16.5k/s</strong></td><td>16.2k/s</td><td>16.3k/s</td><td>16.3k/s</td></tr>
<tr><td>read JSON</td><td>149.1k/s</td><td>145.3k/s</td><td>150.1k/s</td><td><strong>155.3k/s</strong></td></tr>
<tr><td>fetch users without reading JSON</td><td>260.9k/s</td><td>253.6k/s</td><td>271.1k/s</td><td><strong>285.7k/s</strong></td></tr>
<tr><td>fetch documents without reading JSON</td><td>18.6k/s</td><td>18.5k/s</td><td><strong>18.6k/s</strong></td><td>18.6k/s</td></tr>
<tr><td>fetch documents and read JSON</td><td>7.2k/s</td><td>7.9k/s</td><td><strong>8.0k/s</strong></td><td>7.9k/s</td></tr>
<tr><td>count</td><td>711/s</td><td><strong>945/s</strong></td><td>922/s</td><td>931/s</td></tr>
<tr><td>rebuild in process (not like for like)</td><td>808/s</td><td>868/s</td><td>893/s</td><td><strong>898/s</strong></td></tr>
</tbody>
</table>

=end html

=head2 PostgreSQL 18

=head3 Autocommit

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th>Operation</th><th>DBIC</th><th>Identity</th><th>Scoped</th><th>Unchecked</th></tr>
</thead>
<tbody>
<tr><td>insert one, as-given</td><td>3.0k/s</td><td>7.3k/s</td><td><strong>7.9k/s</strong></td><td>7.9k/s</td></tr>
<tr><td>insert one, returning</td><td>3.1k/s</td><td>8.0k/s</td><td>8.2k/s</td><td><strong>8.5k/s</strong></td></tr>
<tr><td>insert one, load</td><td>1.2k/s</td><td>5.5k/s</td><td>5.5k/s</td><td><strong>5.6k/s</strong></td></tr>
<tr><td>insert one, load-txn</td><td>1.3k/s</td><td><strong>3.6k/s</strong></td><td>3.4k/s</td><td>3.4k/s</td></tr>
<tr><td>update one, as-given</td><td>4.6k/s</td><td>7.9k/s</td><td>8.6k/s</td><td><strong>8.8k/s</strong></td></tr>
<tr><td>update one, returning</td><td>-</td><td>7.0k/s</td><td>7.8k/s</td><td><strong>7.9k/s</strong></td></tr>
<tr><td>update one, load</td><td>1.4k/s</td><td>5.5k/s</td><td>5.9k/s</td><td><strong>6.0k/s</strong></td></tr>
<tr><td>update one, load-txn</td><td>1.4k/s</td><td>3.9k/s</td><td><strong>4.1k/s</strong></td><td>4.1k/s</td></tr>
</tbody>
</table>

=end html

=head3 In TXN

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th>Operation</th><th>DBIC</th><th>Identity</th><th>Scoped</th><th>Unchecked</th></tr>
</thead>
<tbody>
<tr><td>insert one, as-given</td><td>3.6k/s</td><td>7.4k/s</td><td>7.8k/s</td><td><strong>8.3k/s</strong></td></tr>
<tr><td>insert one, returning</td><td>3.1k/s</td><td>7.8k/s</td><td>8.4k/s</td><td><strong>8.7k/s</strong></td></tr>
<tr><td>insert one, load</td><td>1.3k/s</td><td>5.6k/s</td><td>5.8k/s</td><td><strong>5.9k/s</strong></td></tr>
<tr><td>insert one, load-txn</td><td>1.3k/s</td><td>5.5k/s</td><td>5.7k/s</td><td><strong>5.7k/s</strong></td></tr>
<tr><td>update one, as-given</td><td>7.1k/s</td><td>8.7k/s</td><td>9.2k/s</td><td><strong>9.4k/s</strong></td></tr>
<tr><td>update one, returning</td><td>-</td><td>7.7k/s</td><td>8.3k/s</td><td><strong>8.5k/s</strong></td></tr>
<tr><td>update one, load</td><td>1.6k/s</td><td>5.8k/s</td><td>6.2k/s</td><td><strong>6.5k/s</strong></td></tr>
<tr><td>update one, load-txn</td><td>1.5k/s</td><td>5.7k/s</td><td>6.1k/s</td><td><strong>6.4k/s</strong></td></tr>
</tbody>
</table>

=end html

=head3 Own TXN

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th>Operation</th><th>DBIC</th><th>Identity</th><th>Scoped</th><th>Unchecked</th></tr>
</thead>
<tbody>
<tr><td>insert one, as-given</td><td>2.9k/s</td><td>3.9k/s</td><td>4.0k/s</td><td><strong>4.1k/s</strong></td></tr>
<tr><td>insert one, returning</td><td>2.7k/s</td><td>4.0k/s</td><td>4.2k/s</td><td><strong>4.2k/s</strong></td></tr>
<tr><td>insert one, load</td><td>1.3k/s</td><td>3.0k/s</td><td>3.2k/s</td><td><strong>3.3k/s</strong></td></tr>
<tr><td>insert one, load-txn</td><td>1.3k/s</td><td>3.0k/s</td><td><strong>3.2k/s</strong></td><td>3.2k/s</td></tr>
</tbody>
</table>

=end html

=head3 Own savepoint

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th>Operation</th><th>DBIC</th><th>Identity</th><th>Scoped</th><th>Unchecked</th></tr>
</thead>
<tbody>
<tr><td>insert one, as-given</td><td>2.8k/s</td><td>3.9k/s</td><td>4.2k/s</td><td><strong>4.2k/s</strong></td></tr>
<tr><td>insert one, returning</td><td>1.7k/s</td><td>4.1k/s</td><td>4.3k/s</td><td><strong>4.4k/s</strong></td></tr>
<tr><td>insert one, load</td><td>1.3k/s</td><td>3.1k/s</td><td>3.4k/s</td><td><strong>3.4k/s</strong></td></tr>
<tr><td>insert one, load-txn</td><td>1.3k/s</td><td>3.0k/s</td><td>3.3k/s</td><td><strong>3.4k/s</strong></td></tr>
</tbody>
</table>

=end html

=head3 Reads

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th>Operation</th><th>DBIC</th><th>Identity</th><th>Scoped</th><th>Unchecked</th></tr>
</thead>
<tbody>
<tr><td>find one by key</td><td>2.6k/s</td><td>16.1k/s</td><td><strong>17.9k/s</strong></td><td>17.8k/s</td></tr>
<tr><td>fetch all</td><td>302.4k/s</td><td>323.9k/s</td><td>337.9k/s</td><td><strong>373.3k/s</strong></td></tr>
<tr><td>iterate</td><td>106.4k/s</td><td>214.6k/s</td><td>225.4k/s</td><td><strong>235.4k/s</strong></td></tr>
<tr><td>follow a key to one row</td><td>2.0k/s</td><td>9.5k/s</td><td>10.3k/s</td><td><strong>10.3k/s</strong></td></tr>
<tr><td>follow a key to one held row</td><td>2.0k/s</td><td><strong>23.6k/s</strong></td><td>10.3k/s</td><td>10.5k/s</td></tr>
<tr><td>follow a key back to many rows</td><td>1.9k/s</td><td>4.3k/s</td><td><strong>4.7k/s</strong></td><td>4.7k/s</td></tr>
<tr><td>insert many (1000)</td><td>23.2k/s</td><td>62.9k/s</td><td><strong>63.1k/s</strong></td><td>62.8k/s</td></tr>
<tr><td>bulk update (1000)</td><td>191/s</td><td><strong>195/s</strong></td><td>190/s</td><td>179/s</td></tr>
<tr><td>delete one</td><td>7.1k/s</td><td>11.9k/s</td><td>13.8k/s</td><td><strong>14.0k/s</strong></td></tr>
<tr><td>bulk delete (1000)</td><td>1.2k/s</td><td>1.3k/s</td><td><strong>1.3k/s</strong></td><td>1.3k/s</td></tr>
<tr><td>aggregate</td><td>254/s</td><td>310/s</td><td><strong>313/s</strong></td><td>312/s</td></tr>
<tr><td>join</td><td>9.0k/s</td><td>50.3k/s</td><td>55.9k/s</td><td><strong>56.0k/s</strong></td></tr>
<tr><td>read a DateTime</td><td><strong>16.0k/s</strong></td><td>15.8k/s</td><td>15.7k/s</td><td>15.9k/s</td></tr>
<tr><td>read JSON</td><td>156.0k/s</td><td>164.1k/s</td><td>168.4k/s</td><td><strong>171.3k/s</strong></td></tr>
<tr><td>fetch users without reading JSON</td><td>294.4k/s</td><td>311.7k/s</td><td>347.5k/s</td><td><strong>366.6k/s</strong></td></tr>
<tr><td>fetch documents without reading JSON</td><td>129.6k/s</td><td>135.7k/s</td><td>140.6k/s</td><td><strong>143.5k/s</strong></td></tr>
<tr><td>fetch documents and read JSON</td><td>10.6k/s</td><td><strong>12.5k/s</strong></td><td>12.4k/s</td><td>12.1k/s</td></tr>
<tr><td>count</td><td>1.2k/s</td><td>2.0k/s</td><td><strong>2.0k/s</strong></td><td>2.0k/s</td></tr>
<tr><td>rebuild in process (not like for like)</td><td><strong>307/s</strong></td><td>284/s</td><td>285/s</td><td>282/s</td></tr>
</tbody>
</table>

=end html

=head2 SQLite

=head3 Autocommit

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th>Operation</th><th>DBIC</th><th>Identity</th><th>Scoped</th><th>Unchecked</th></tr>
</thead>
<tbody>
<tr><td>insert one, as-given</td><td>3.5k/s</td><td>6.4k/s</td><td><strong>6.6k/s</strong></td><td>6.5k/s</td></tr>
<tr><td>insert one, returning</td><td>-</td><td>6.8k/s</td><td><strong>7.1k/s</strong></td><td>7.0k/s</td></tr>
<tr><td>insert one, load</td><td>1.4k/s</td><td>5.3k/s</td><td><strong>5.4k/s</strong></td><td>5.3k/s</td></tr>
<tr><td>insert one, load-txn</td><td>1.4k/s</td><td>4.5k/s</td><td><strong>4.7k/s</strong></td><td>4.6k/s</td></tr>
<tr><td>update one, as-given</td><td>4.6k/s</td><td>7.0k/s</td><td>7.7k/s</td><td><strong>7.8k/s</strong></td></tr>
<tr><td>update one, returning</td><td>-</td><td>6.2k/s</td><td>6.7k/s</td><td><strong>6.9k/s</strong></td></tr>
<tr><td>update one, load</td><td>1.5k/s</td><td>5.4k/s</td><td>5.8k/s</td><td><strong>5.9k/s</strong></td></tr>
<tr><td>update one, load-txn</td><td>1.5k/s</td><td>4.6k/s</td><td>4.8k/s</td><td><strong>4.9k/s</strong></td></tr>
</tbody>
</table>

=end html

=head3 In TXN

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th>Operation</th><th>DBIC</th><th>Identity</th><th>Scoped</th><th>Unchecked</th></tr>
</thead>
<tbody>
<tr><td>insert one, as-given</td><td>5.5k/s</td><td>10.0k/s</td><td>11.4k/s</td><td><strong>11.5k/s</strong></td></tr>
<tr><td>insert one, returning</td><td>-</td><td>10.4k/s</td><td>12.6k/s</td><td><strong>12.8k/s</strong></td></tr>
<tr><td>insert one, load</td><td>1.7k/s</td><td>7.6k/s</td><td>8.6k/s</td><td><strong>9.2k/s</strong></td></tr>
<tr><td>insert one, load-txn</td><td>1.7k/s</td><td>7.6k/s</td><td>8.0k/s</td><td><strong>8.9k/s</strong></td></tr>
<tr><td>update one, as-given</td><td>9.1k/s</td><td>12.8k/s</td><td>13.9k/s</td><td><strong>15.0k/s</strong></td></tr>
<tr><td>update one, returning</td><td>-</td><td>9.6k/s</td><td>10.3k/s</td><td><strong>12.6k/s</strong></td></tr>
<tr><td>update one, load</td><td>1.9k/s</td><td>9.3k/s</td><td>10.2k/s</td><td><strong>10.9k/s</strong></td></tr>
<tr><td>update one, load-txn</td><td>1.9k/s</td><td>9.4k/s</td><td>10.1k/s</td><td><strong>10.9k/s</strong></td></tr>
</tbody>
</table>

=end html

=head3 Own TXN

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th>Operation</th><th>DBIC</th><th>Identity</th><th>Scoped</th><th>Unchecked</th></tr>
</thead>
<tbody>
<tr><td>insert one, as-given</td><td>3.1k/s</td><td>4.0k/s</td><td><strong>4.2k/s</strong></td><td>4.2k/s</td></tr>
<tr><td>insert one, returning</td><td>-</td><td>4.2k/s</td><td>4.4k/s</td><td><strong>4.4k/s</strong></td></tr>
<tr><td>insert one, load</td><td>1.3k/s</td><td>3.7k/s</td><td>3.8k/s</td><td><strong>3.9k/s</strong></td></tr>
<tr><td>insert one, load-txn</td><td>1.4k/s</td><td>3.7k/s</td><td>3.8k/s</td><td><strong>3.9k/s</strong></td></tr>
</tbody>
</table>

=end html

=head3 Own savepoint

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th>Operation</th><th>DBIC</th><th>Identity</th><th>Scoped</th><th>Unchecked</th></tr>
</thead>
<tbody>
<tr><td>insert one, as-given</td><td>3.0k/s</td><td>5.2k/s</td><td>6.2k/s</td><td><strong>6.2k/s</strong></td></tr>
<tr><td>insert one, returning</td><td>-</td><td>5.5k/s</td><td>6.4k/s</td><td><strong>6.6k/s</strong></td></tr>
<tr><td>insert one, load</td><td>1.3k/s</td><td>4.7k/s</td><td>5.1k/s</td><td><strong>5.2k/s</strong></td></tr>
<tr><td>insert one, load-txn</td><td>1.3k/s</td><td>4.6k/s</td><td><strong>5.1k/s</strong></td><td>5.1k/s</td></tr>
</tbody>
</table>

=end html

=head3 Reads

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th>Operation</th><th>DBIC</th><th>Identity</th><th>Scoped</th><th>Unchecked</th></tr>
</thead>
<tbody>
<tr><td>find one by key</td><td>2.8k/s</td><td>22.1k/s</td><td>25.1k/s</td><td><strong>25.2k/s</strong></td></tr>
<tr><td>fetch all</td><td>326.9k/s</td><td>353.4k/s</td><td>377.2k/s</td><td><strong>409.5k/s</strong></td></tr>
<tr><td>iterate</td><td>105.6k/s</td><td>231.2k/s</td><td>240.3k/s</td><td><strong>247.1k/s</strong></td></tr>
<tr><td>follow a key to one row</td><td>2.3k/s</td><td>12.0k/s</td><td>12.8k/s</td><td><strong>12.9k/s</strong></td></tr>
<tr><td>follow a key to one held row</td><td>2.3k/s</td><td><strong>23.6k/s</strong></td><td>12.7k/s</td><td>12.9k/s</td></tr>
<tr><td>follow a key back to many rows</td><td>2.2k/s</td><td>5.7k/s</td><td>6.0k/s</td><td><strong>6.1k/s</strong></td></tr>
<tr><td>insert many (1000)</td><td>145.1k/s</td><td>150.4k/s</td><td><strong>152.8k/s</strong></td><td>151.6k/s</td></tr>
<tr><td>bulk update (1000)</td><td>1.9k/s</td><td><strong>2.2k/s</strong></td><td>2.1k/s</td><td>2.2k/s</td></tr>
<tr><td>delete one</td><td>5.6k/s</td><td>8.9k/s</td><td>10.2k/s</td><td><strong>10.3k/s</strong></td></tr>
<tr><td>bulk delete (1000)</td><td>1.3k/s</td><td>1.4k/s</td><td>1.4k/s</td><td><strong>1.4k/s</strong></td></tr>
<tr><td>aggregate</td><td>281/s</td><td>356/s</td><td>350/s</td><td><strong>359/s</strong></td></tr>
<tr><td>join</td><td>9.1k/s</td><td>50.3k/s</td><td>57.0k/s</td><td><strong>60.7k/s</strong></td></tr>
<tr><td>read a DateTime</td><td>15.1k/s</td><td>15.8k/s</td><td>15.8k/s</td><td><strong>15.9k/s</strong></td></tr>
<tr><td>read JSON</td><td>161.8k/s</td><td>165.3k/s</td><td>174.3k/s</td><td><strong>177.9k/s</strong></td></tr>
<tr><td>fetch users without reading JSON</td><td>309.4k/s</td><td>328.6k/s</td><td>356.6k/s</td><td><strong>388.7k/s</strong></td></tr>
<tr><td>fetch documents without reading JSON</td><td>183.5k/s</td><td>185.8k/s</td><td>190.5k/s</td><td><strong>197.1k/s</strong></td></tr>
<tr><td>fetch documents and read JSON</td><td>11.0k/s</td><td><strong>13.0k/s</strong></td><td>12.4k/s</td><td>12.4k/s</td></tr>
<tr><td>count</td><td>3.0k/s</td><td><strong>25.0k/s</strong></td><td>24.5k/s</td><td>24.8k/s</td></tr>
<tr><td>rebuild in process (not like for like)</td><td>1.3k/s</td><td>1.5k/s</td><td><strong>1.5k/s</strong></td><td>1.5k/s</td></tr>
</tbody>
</table>

=end html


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

Rebuilding in a running process and finding one row, in ms, from the operation run:

=over 4

=item * Reusing the scan: 0.31 on SQLite, 0.49 to 0.52 on MariaDB and MySQL, 2.5 on PostgreSQL

=item * DBIx::Class, cloning its compiled classes: 0.42, 0.53 to 0.57, and 2.4

=item * With C<rescan>: 0.66, 0.85 to 2.3, and 5.8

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
