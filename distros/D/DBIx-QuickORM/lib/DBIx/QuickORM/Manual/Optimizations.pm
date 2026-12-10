package DBIx::QuickORM::Manual::Optimizations;
use strict;
use warnings;

our $VERSION = '0.000035';

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Manual::Optimizations - What is fast, what is slow, and the faster alternatives, with numbers.

=head1 DESCRIPTION

This manual shows what the default forms cost, what is faster, and what the
faster form gives up. Timings for DBIx::Class and raw DBI are given alongside
for scale. L<DBIx::QuickORM::Manual::DBIC/"PERFORMANCE COMPARISONS"> puts the
two ORMs side by side for each database.

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=head1 IF SOMETHING FEELS SLOW

=over 4

=item * Reading many rows you do not change

Use C<bare()>, which is 1.9x to 2.3x faster than row objects (L</READING MANY ROWS>).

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

=item * A slow start with many tables

Use the scan instead of table classes, and turn off C<autotype> when you need no types (L</STARTUP>).

=back

=head1 THE NUMBERS

=over 4

=item * The numbers were collected on 2026-12-02 from commit e2589b8b.

=item * The startup times of DBIx::Class and raw DBI come from an earlier run that day on the same machine. Nothing they load changed between the runs.

=item * They come from one machine (16 cores, 32 threads), with throwaway servers keeping their data on tmpfs.

=item * They cover six databases: two MariaDB releases, two MySQL releases, PostgreSQL, and SQLite. A range spans all six unless it says otherwise.

=item * DBIx::Class ran with InflateColumn::DateTime and a JSON inflator.

=item * The benchmark has its own C<users> and C<posts> tables, like the documentation schema, plus C<docs> rows holding about 6 KB of JSON each.

=item * Times are in µs (microseconds) unless marked ms or s. 1 ms is 1,000 µs. 15 µs a call is about 67,000 calls a second.

=item * An operation's time is the median of five passes, each the median of nine runs. A startup time is the median of five fresh processes after a warmup. At 10,000 tables it is the median of six fresh processes, and of five to seven for DBIx::Class.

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
    my @bare  = $orm->handle('posts')->bare->all;                          # hashrefs the row cache never sees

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

=item * C<< data_only(canonical => 1) >>, no copies: 0.90 to 1.01 µs

=item * C<bare()>: 0.63 to 0.87 µs

=item * DBIx::Class objects: 1.7 to 1.9 µs

=item * DBIx::Class HashRefInflator: 1.00 to 1.20 µs

=item * Raw DBI hashrefs: 0.56 to 0.81 µs

=item * Walking them one at a time with C<next()>: 2.3 to 2.5 µs, DBIx::Class 4.3 to 4.5 µs

=back

B<NOTES:>

=over 4

=item 1.

Default rows go into the row cache (L<DBIx::QuickORM::Manual::Caching>). Skipping the cache saved 17% to 25% of the read time.

=item 2.

Rows read with C<no_cache()> are not canonical. To write one, use C<cas_update()>, pass C<< enforce_canon => 0 >>, or call C<refresh()> first.

=item 3.

C<data_only()> hands out copies. Each hashref is a shallow copy of the row cache's hash, so you may change it.

=item 4.

C<< data_only(canonical => 1) >> skips the copy and hands out the row cache's own hashes, 1.4x to 1.5x faster than C<data_only()>. These hashes are read-only. Never change one.

=item 5.

C<bare()> skips the row cache. It gives hashrefs straight from the fetch, with no inflation and no row methods.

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

=item * JSON with C<field()>: 3.1 to 3.8 µs

=item * JSON with C<raw_field()>: 2.4 to 3.0 µs

=item * DBIx::Class JSON: 3.6 to 4.2 µs

=item * DateTime year with C<field()>: 23 to 24 µs

=item * Date text with C<raw_field()>: 2.2 to 2.9 µs

=item * DBIx::Class DateTime year: 23 to 25 µs

=item * A 6 KB JSON document read whole: 35 to 61 µs, DBIx::Class 68 to 93 µs

=back

B<NOTES:>

=over 4

=item 1.

A JSON field is decoded again on every read, which is faster than copying decoded data. Changing the decoded value cannot change the row.

=item 2.

QuickORM's JSON read took 8% to 14% less time than DBIx::Class's.

=item 3.

A DateTime or UUID field inflates on first read, and the row keeps the result. The DateTime object itself is built only when used.

=item 4.

Building the DateTime is nearly all of the date cost, for both ORMs.

=item 5.

In a row class of your own, test the table object from C<qorm_table()> with
C<ref()>, not for truth. A truth test calls its C<bool> overload, a Perl sub
call on every read (L<DBIx::QuickORM::Map::Table>).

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

=item * Documents with about 6 KB of JSON, default: 3.0 to 5.4 µs, and 27 to 28 µs on MySQL

=item * The same with C<auto_omit>: 1.4 to 1.7 µs

=item * DBIx::Class, every column: 3.1 to 6.6 µs, and 27 to 28 µs on MySQL

=item * DBIx::Class, listing columns: 1.6 to 1.9 µs

=item * Users with small JSON, default: 1.8 to 2.5 µs

=item * The same with C<auto_omit>: 1.7 to 1.8 µs

=back

Reading the left-out field anyway, per row:

=over 4

=item * Small JSON with C<auto_omit> and no C<fields()>: 36 to 51 µs, against 3.1 to 3.8 µs by default

=item * Large JSON, the same: 72 to 115 µs, against 35 to 61 µs by default

=item * Large JSON with C<fields()> asking for it: 37 to 63 µs

=back

B<NOTES:>

=over 4

=item 1.

The gain grows with the field's size. It is 17x to 18x on MySQL, which is slow to send large JSON (raw DBI took 25 to 27 µs a row there too). For small fields it saves 5% to 7%, and 23% to 25% on MySQL.

=item 2.

C<auto_omit> leaves fields out by ORM type or database type. It skips tables without a primary key, and tables whose default fields C<omit>, C<default_fields>, or a given C<db_map> set.

=item 3.

C<auto_omit> keeps primary, unique, and foreign key fields.

=item 4.

C<< omit => {users => ['prefs']} >> leaves out named fields of one table. C<default_fields> lists what to keep instead (L<DBIx::QuickORM>).

=item 5.

C<omit> refuses primary key fields, and C<default_fields> adds them.

=item 6.

MariaDB reports JSON fields as text. Name their type with C<types> (the benchmark did) or match them with C<db_types>.

=item 7.

On a row object, the first read of a left-out field sends a query for that row. A hashref from C<bare()> or C<data_only()> just lacks the key. Name the field in C<fields()> on the handles that read it.

=item 8.

If a read lacks a field that the canonical copy holds, the read replaces that copy. So with C<auto_omit> or C<omit>, listing a table replaces the canonical copy of every row object that holds a left-out field.

=item 9.

For example, insert a row with its JSON, list the table, then update the row. The update croaks, saying the row data is no longer canonical.

=item 10.

To fix this, call C<refresh()> before the write, use C<cas_update()>, or name every field the row holds in the C<fields()> call of the listing (L<DBIx::QuickORM::Manual::Caching>).

=item 11.

C<canon_status()> on a row says why the row is not canonical, and with C<debug> on, which call replaced it.

=back

=head1 FINDING ROWS

    my @users = $orm->handle('users')->where({id => {-in => \@ids}})->all;    # one query

    my $newest = $orm->handle('users')->order_by({-desc => 'id'})->one;    # LIMIT 1

Finding a user by primary key, per find:

=over 4

=item * C<find()>, row not held: 14 to 24 µs

=item * C<find()>, the canonical copy already holding every field asked for: 4.5 to 4.7 µs, with no query

=item * DBIx::Class C<find()>: 152 to 169 µs

=item * Raw DBI: 3.6 to 12 µs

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

=item * Following a post's key to its author: 60 to 72 µs, DBIx::Class 194 to 214 µs

=item * Following a user's key back to their 10 posts: 76 to 94 µs, DBIx::Class 204 to 233 µs

=item * Joining posts to authors, per row: 14 to 15 µs, DBIx::Class 45 to 48 µs

=item * A GROUP BY over 10000 posts into 1000 groups: 1.06 to 6.1 ms, DBIx::Class 1.62 to 6.8 ms

=back

B<NOTES:>

=over 4

=item 1.

Each handle from C<follow_fk()> sends a query when read. In a loop, use a join to fetch the pairs in one query. C<left_join()> keeps rows with no match (L<DBIx::QuickORM::Manual::Joins>).

=item 2.

A grouped read is 1.3x to 1.6x faster than DBIx::Class, and only 1.11x to 1.12x on MySQL.

=item 3.

Aggregate rows are blessed directly, and C<field()> skips inflation unless the field has a type.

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

=item * C<insert()>, getting each row back: 36 to 46 µs, DBIx::Class C<create()> 103 to 119 µs

=item * C<insert_many()> of 1000, void context: 3.5 to 7.8 µs, DBIx::Class C<populate()> 4.0 to 17 µs

=item * C<insert_many()> of 1000, rows back: 6.0 to 10 µs, DBIx::Class C<populate()> 69 to 93 µs

=item * Raw DBI, one prepared C<INSERT> per row in a transaction: 9.7 to 13 µs on the servers, 1.1 µs on SQLite

=item * C<update()> of a fetched row: 43 to 57 µs, DBIx::Class 76 to 92 µs

=item * A transaction holding one insert: 67 to 91 µs, DBIx::Class 121 to 156 µs

=item * A nested transaction (savepoint) holding one insert: 52 to 79 µs, DBIx::Class 122 to 136 µs

=back

Per statement:

=over 4

=item * C<update()> on a handle, 1000 rows: 0.18 to 2.8 ms, against about 43 to 57 ms one row at a time

=item * C<count()>: 16 to 18 µs on SQLite and MariaDB, 381 to 446 µs on PostgreSQL and MySQL (raw DBI 362 to 429), DBIx::Class 137 to 590 µs

=back

B<NOTES:>

=over 4

=item 1.

In void context, C<insert_many()> is 1.7x to 2.5x faster than C<populate()> on the servers, and a little faster on SQLite (3.5 against 4.0 µs).

=item 2.

C<update()> on a handle returns a count, and drops every canonical copy of the table's rows.

=item 3.

With C<RETURNING>, an C<insert()> that returns its row (without C<as_given>), or C<update()> on a row, reads back the default fields and the fields written. C<update()> on a row also reads back the fields the row held.

=item 4.

MySQL has no C<RETURNING>, and QuickORM does not use MariaDB's on C<UPDATE> (L<DBIx::QuickORM::Manual::Dialects/RETURNING>). On those databases, a written row holds only its key, and other fields load when read.

=item 5.

On MySQL, C<insert_many()> returns rows only when every row carries its key.

=back

=head1 DEBUG

    my $traced = DBIx::QuickORM->new(connect => $connect, debug => 1);    # records which call made a row stale

Extra cost per operation:

=over 4

=item * C<find()>, row not held: up to 0.86 µs, within the noise on some databases

=item * C<update()> of a fetched row: up to 5.2 µs, within the noise on some databases

=item * C<insert()>, getting the row back: up to 9.9 µs, within the noise on some databases

=item * A fetch of many rows: nothing per row, unless it replaces canonical copies, each of which gets a note

=back

B<NOTES:>

=over 4

=item 1.

With C<debug> on, C<canon_status()> and the error for writing a stale row name the call that replaced the row (L<DBIx::QuickORM::Manual::Caching>).

=item 2.

C<debug> is off by default because every call that can write row data then records its caller.

=item 3.

Turn C<debug> on while chasing a stale row, or in development and tests.

=back

=head1 STARTUP

    my $quick = DBIx::QuickORM->new(connect => $connect, autotype => undef);    # no types loaded, nothing inflated

    # a later new() in the same process reuses the first scan
    my $again = DBIx::QuickORM->new(connect => $connect);

    # after changing tables in a running process
    my $fresh = DBIx::QuickORM->new(connect => $connect, rescan => 1);

Time for a fresh process to load, build, find one row, and read a date and a
JSON value, in ms, at 10, 100, and 1000 tables:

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

Rebuilding in a running process and finding one row, in ms:

=over 4

=item * Reusing the scan: 0.30 on SQLite, 0.43 to 0.49 on MariaDB and MySQL, 2.4 on PostgreSQL

=item * DBIx::Class, cloning its compiled classes: 0.43, 0.56 to 0.60, and 2.4

=item * With C<rescan>: 0.53, 0.85 to 2.3, and 6.5

=back

B<NOTES:>

=over 4

=item 1.

At 10 tables, scan with types, the first query and its two field reads took 59 to 61 ms, mostly loading DateTime and its formatters. DBIx::Class's first inflated read took 54 to 56 ms.

=item 2.

If a program touches no date at startup, not even a date primary key, it does not pay that cost.

=item 3.

A scan builds faster than table classes, which are compiled and merged onto the scan.

=item 4.

With C<autotype> off and no C<types>, nothing is inflated, so nothing loads DateTime. Not loading DateTime is most of the difference above.

=item 5.

Turning C<autotype> off also saved 4.7 to 6.6 ms of build at 10 tables, and 12 to 17 ms at 1000. Fields come back as stored (L<DBIx::QuickORM::Manual::Types>).

=item 6.

The first scan of a database is kept for the process, so another ORM for the same database and session does not scan again.

=item 7.

In-memory SQLite and DuckDB databases, and PostgreSQL sessions with temporary tables, always scan.

=item 8.

Pass C<rescan> only when the tables changed.

=back

=head1 SEE ALSO

=over 4

=item * L<DBIx::QuickORM::Manual::Caching> - What the row cache does.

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
