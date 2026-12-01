package DBIx::QuickORM::Manual::Optimizations;
use strict;
use warnings;

our $VERSION = '0.000033';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Manual::Optimizations - What is fast, what is slow, and the faster alternatives, with numbers.

=head1 DESCRIPTION

When something feels slow, find it here. Each section says what the default
costs, what is faster, and what the faster form gives up, with timings next
to DBIx::Class and raw DBI for scale.

Start with L</IF SOMETHING FEELS SLOW>.

=head1 THE NUMBERS

Collected on 2026-11-28 from commit 1ba80cb5, except the GROUP BY figures,
re-measured on 2026-11-29 from commit 8f4dfb70, and the C<insert_many>
figures, re-measured on 2026-11-29 from commit ef46fcc1. One machine (16 cores, 32
threads), throwaway servers with their data on tmpfs: two MariaDB releases, two
MySQL releases, PostgreSQL, and SQLite (the benchmark records which). DBIx::Class
ran with InflateColumn::DateTime and a JSON inflator.

Times are in microseconds (µs, millionths of a second) unless marked ms
(milliseconds, thousandths of a second) or s (seconds). 1 ms is 1,000 µs, and
1 s is 1,000 ms. To read a time as a rate, divide one second by it: 15 µs a
call is about 67,000 calls a second, and 2 µs a row is 500,000 rows a second.

An operation's time is the median of five passes, each pass the median of
nine runs. A startup time is the median of five fresh processes after a
warmup. A range spans the six databases unless it says otherwise. Reads of
many rows are per row. The benchmark lives in the repository's
F<agent_scripts/bench> (not in the CPAN distribution).

These numbers will grow stale as QuickORM changes. This page may be updated
from time to time. Treat them as orders of magnitude, and measure your own
code before and after a change.

=head1 SCHEMA

The examples use PostgreSQL and this schema:

=for highlighter language=sql

    CREATE TABLE users (
        id          SERIAL PRIMARY KEY,
        name        TEXT NOT NULL,
        email       TEXT UNIQUE,
        prefs       JSON,
        referred_by INTEGER REFERENCES users (id),
        created     TIMESTAMP NOT NULL DEFAULT now()
    );

    CREATE TABLE posts (
        id      SERIAL PRIMARY KEY,
        user_id INTEGER NOT NULL REFERENCES users (id),
        title   TEXT NOT NULL,
        views   INTEGER NOT NULL DEFAULT 0
    );

=head1 IF SOMETHING FEELS SLOW

=over 4

=item * Reading many rows you do not change

Use C<bare> for plain hashrefs, about 2.1x to 2.5x faster than row objects.
See L</READING MANY ROWS>.

=item * Changing rows you read as C<bare> hashrefs

Use the ORM's C<cas_update>, which writes them safely without a canonical
copy. See L</READING MANY ROWS>.

=item * Reading many rows as row objects you will not write

Use C<no_cache> to skip the row cache, about 1.2x faster.

=item * Reading a JSON or date field you only display or pass on

Use C<raw_field> to skip inflation. See L</READING FIELDS>.

=item * Large fields you rarely read

Leave them out with C<auto_omit> or C<omit>, and ask for them with C<fields>
when you do. See L</LEAVING FIELDS OUT>.

=item * A loop of C<find> calls

Fetch the rows with one handle and C<-in>. See L</FINDING ROWS>.

=item * A loop of C<insert> calls

Use C<insert_many>, in void context when you need nothing back. See
L</WRITING>.

=item * A loop of C<update> calls making the same change

Use a handle's C<update>: one UPDATE changes every matching row.

=item * A loop of small transactions

When the whole loop should commit or roll back together, wrap it in one
transaction.

=item * Writes got slower after turning on C<debug>

Turn it off outside debugging. See L</DEBUG>.

=item * A slow start with many tables

Scan instead of loading table classes, and turn off C<autotype> when you do
not need types. See L</STARTUP>.

=back

=head1 READING MANY ROWS

=for highlighter language=perl

    my @rows  = $orm->handle('posts')->all;               # row objects, canonical, in the row cache
    my @fresh = $orm->handle('posts')->no_cache->all;     # row objects, not in the row cache
    my @data  = $orm->handle('posts')->data_only->all;    # hashrefs, still in the row cache
    my @bare  = $orm->handle('posts')->bare->all;         # hashrefs the row cache never sees

    my $views = $bare[0]->{views};

Fetching 1000 posts and reading one field, per row:

=over 4

=item * Default row objects: 1.8 to 2.0 µs

=item * C<no_cache>: 1.5 to 1.6 µs

=item * C<data_only>: 1.0 to 1.3 µs

=item * C<bare>: 0.73 to 0.96 µs

=item * DBIx::Class objects: 1.7 to 1.9 µs

=item * DBIx::Class HashRefInflator: 0.98 to 1.19 µs

=item * Raw DBI hashrefs: 0.55 to 0.83 µs

=back

A handle fetches its rows together. Walking those 1000 one at a time with
C<next> costs 2.7 to 2.9 µs a row, against 4.3 to 4.5 µs for DBIx::Class.

What each gives up, on a table with a primary key (a table without one never
goes through the row cache, and its rows cannot be refreshed or updated one by
one):

=over 4

=item * Default rows

Each row goes into the row cache, so objects for that row share the current
canonical copy until a write or a changed or narrower read replaces it
(L<DBIx::QuickORM::Manual::Caching>). Skipping the cache saved
16% to 21% of the default read time.

=item * C<no_cache>

Rows are full row objects, but not canonical. Writing one needs
C<cas_update> or C<< enforce_canon => 0 >>, or a C<refresh> first.

=item * C<data_only>

Hashrefs, but still in the row cache. It saves building row objects. Each hashref is
the cache's own copy, so never change it.

=item * C<bare>

Hashrefs straight from the fetch: no inflation, no row methods, no cache.
The ORM's CRUD operations take a hashref wherever a row is expected
(L<DBIx::QuickORM::Manual::RowClasses/HASHREFS>). A C<bare> hashref is not
canonical, so write it with the ORM's C<cas_update>, which compares the fields
it changes with what the hashref holds and writes only while the database
still holds them. It returns the new row data, or undef when a compared field
changed since it was read or the row is gone:

    my ($post) = $orm->handle('posts')->where({id => $post_id})->bare->all;
    my $saved  = $orm->cas_update(posts => $post, {views => $post->{views} + 1});

=back

=head1 READING FIELDS

    my $user  = $orm->find(users => $id);
    my $prefs = $user->field('prefs');                    # a Perl hash, decoded on every read
    my $json  = $user->raw_field('prefs');                # the stored text
    my $year  = substr($user->raw_field('created'), 0, 4);    # no DateTime built

A DateTime or UUID field inflates on first read, and the row keeps the
inflated value. JSON is decoded again on every read, which is faster than
copying decoded data, so changing it cannot change the row. A DateTime is
built only when used.

Fetching 1000 users and reading one typed field, per row:

=over 4

=item * JSON with C<field>: 3.4 to 3.9 µs

=item * JSON with C<raw_field>: 2.6 to 3.1 µs

=item * DBIx::Class JSON: 3.7 to 4.1 µs

=item * DateTime year with C<field>: 23 to 24 µs

=item * Date text with C<raw_field>: 2.3 to 2.9 µs

=item * DBIx::Class DateTime year: 23 to 24 µs

=back

QuickORM's JSON read took 4% to 8% less time than DBIx::Class's on every
database, each reading the field once per row. For a 6 KB document read whole,
QuickORM took 33 to 58 µs a row against 62 to 87 µs.

Building the DateTime is nearly all of the date cost, for both ORMs. When the
stored text is enough, C<raw_field> skips it.

=head1 LEAVING FIELDS OUT

    my $lean = DBIx::QuickORM->new(
        connect   => $connect,
        auto_omit => {types => ['JSON']},    # leave JSON fields out of default selects
    );

    my @names = map { $_->field('name') } $lean->handle('users')->all;    # prefs never fetched

    # asked for up front: no extra query per row
    my @prefs = map { $_->field('prefs') } $lean->handle('users')->fields([qw/name prefs/])->all;

C<auto_omit> leaves fields out by ORM type or database type, on every table
with a primary key whose default fields no C<omit>, C<default_fields>, or
given C<db_map> sets. It keeps primary, unique, and foreign key fields.
C<< omit => {users => ['prefs']} >> leaves out named fields of one table, and
C<default_fields> lists what to keep instead. C<omit> refuses primary key
fields, and C<default_fields> adds them (L<DBIx::QuickORM/Constructor>).

MariaDB reports JSON columns as text, so name their type with C<types> (the
benchmark did) or match them with C<db_types>.

Fetching 1000 rows and reading a plain field, per row:

=over 4

=item * Documents with about 6 KB of JSON, default: 3.2 to 5.6 µs, and 25 to 26 µs on MySQL

=item * The same with C<auto_omit>: 1.7 to 2.2 µs

=item * DBIx::Class, every column: 2.9 to 6.1 µs, and 26 to 27 µs on MySQL

=item * DBIx::Class, listing columns: 1.6 to 1.9 µs

=item * Users with small JSON, default: 2.1 to 2.6 µs

=item * The same with C<auto_omit>: 2.0 to 2.2 µs

=back

The gain grows with the size of the field left out. MySQL is slow to send
large JSON (raw DBI took 25 to 26 µs a row there too), so leaving it out gains
most there, about 13x. For small fields it saves 6% to 20% of the time.

The cost comes when code reads a field that was left out. On a row object,
the first read of it sends a query for that row. A C<bare> or C<data_only>
hashref just lacks the key. Either way, name it in C<fields> when you need it.
Without that, each row fetches it with its own query:

=over 4

=item * Small JSON read with C<auto_omit> and no C<fields>: 33 to 46 µs, against 3.4 to 3.9 µs by default

=item * Large JSON, the same: 65 to 111 µs, against 33 to 58 µs by default

=item * Large JSON with C<fields> asking for it: 35 to 59 µs

=back

So leave out what is rarely read, and name it in C<fields> on the handles
that read it.

Leaving fields out also changes what stays canonical. A read that lacks a
field the canonical copy holds replaces that copy. So with C<auto_omit> or
C<omit>, listing a table replaces the canonical copy of every row object that
holds a field the listing left out. For example, insert a row with its JSON,
list the table, then update the row: the update croaks, saying the row data is
no longer canonical. Fix it with C<refresh> before the write, with
C<cas_update>, or by listing every field the row holds in the listing's
C<fields>, since C<fields> replaces the default fields
(L<DBIx::QuickORM::Manual::Caching/FIELDS LEFT OUT OF A SELECT>). A row's
C<canon_status> says why, and with C<debug> which call replaced it
(L<DBIx::QuickORM::Manual::Caching/WHY A ROW IS NOT CANONICAL>).

=head1 FINDING ROWS

    my @users = $orm->handle('users')->where({id => {-in => \@ids}})->all;    # one query

Finding a user by primary key, per find:

=over 4

=item * C<find>, row not held: 13 to 22 µs

=item * C<find>, the canonical copy already holding every field asked for: 4.3 to 4.6 µs, with no query

=item * DBIx::Class C<find>: 149 to 167 µs

=item * Raw DBI: 3.6 to 12 µs

=back

Each find that misses the cache sends a query, so a loop of them costs a
query per key. One handle with C<-in> fetches every matching row in one
query. The rows come back in the database's order, once each, so rebuild the
input's order or duplicates yourself if you need them.

=head1 FOLLOWING KEYS AND JOINS

=over 4

=item * Following a post's key to its author: 54 to 91 µs, DBIx::Class 188 to 207 µs

=item * Following a user's key back to their 10 posts: 73 to 114 µs, DBIx::Class 201 to 224 µs

=item * Joining posts to authors, per row: 14 to 15 µs, DBIx::Class 44 to 46 µs

=item * A GROUP BY over 10000 posts into 1000 groups: 0.92 to 6.4 ms, DBIx::Class 1.35 to 7.1 ms

=back

Reading each C<follow_fk> handle sends a query. In a loop over many rows, a
join fetches the matching pairs in one query, and C<left_join> keeps rows with
no match (L<DBIx::QuickORM::Manual::Joins>).

A grouped read is 1.1x to 1.6x faster than DBIx::Class, closest on MySQL. A
handle blesses its aggregate rows directly, and C<field> reads their columns
without the inflation methods unless a column has a type. C<bare> on a grouped
handle returns hashrefs instead (not measured here):

    my @per_user = $orm->handle('posts')->group_by('user_id')->fields({user_id => 'user_id', n => [count => '*']})->bare->all;

=head1 WRITING

    # one statement, nothing read back
    $orm->insert_many(posts => [map { {user_id => $id, title => "Post $_"} } 1 .. 100]);

    # one UPDATE changes every matching row
    my $changed = $orm->handle('posts')->where({user_id => $id})->update({views => 0});

    # one transaction around the loop
    $orm->txn(sub { $orm->insert(posts => {user_id => $id, title => "Draft $_"}) for 1 .. 10 });

Per row:

=over 4

=item * C<insert>, getting each row back: 31 to 44 µs, DBIx::Class C<create> 99 to 125 µs

=item * C<insert_many> of 1000, void context: 3.1 to 7.9 µs, DBIx::Class C<populate> 3.8 to 15 µs

=item * C<insert_many> of 1000, rows back: 5.6 to 9.8 µs, DBIx::Class C<populate> 68 to 89 µs

=item * C<update> of a fetched row: 39 to 51 µs, DBIx::Class 66 to 99 µs

=item * A transaction holding one insert: 59 to 84 µs, DBIx::Class 121 to 146 µs

=item * A nested transaction (savepoint) holding one insert: 42 to 63 µs, DBIx::Class 120 to 130 µs

=back

In void context, C<insert_many> is 1.7x to 2.6x faster than C<populate> on
the servers, and a little faster on SQLite (3.1 against 3.8 µs). On the
servers it also beats raw DBI executing one prepared C<INSERT> per row in a
transaction (9.5 to 13 µs). On SQLite that loop takes 1.0 µs.

A handle's C<update> of 1000 rows took 0.18 to 2.5 ms in one statement. At
39 to 51 µs a row, updating them one at a time would take about 39 to 51 ms.
It returns a count, and drops every canonical copy of the table's rows, since
it cannot tell which changed.

Where the statement supports C<RETURNING>, an C<insert> that returns a row
(without C<as_given>) or a row C<update> reads back the default fields and the
fields written, and a row C<update> also the fields the row held. MySQL has no
C<RETURNING>, and QuickORM does not use MariaDB's on C<UPDATE>
(L<DBIx::QuickORM::Manual::Dialects/RETURNING>), so there a written row holds
only its key and other fields load when read. On MySQL, C<insert_many>
returns rows only when every row carries its key.

A C<count> is one query: 15 to 16 µs on SQLite and MariaDB, 367 to 432 µs on
PostgreSQL and MySQL (where raw DBI takes 359 to 424), against 136 to 585 µs
for DBIx::Class.

=head1 DEBUG

    my $traced = DBIx::QuickORM->new(connect => $connect, debug => 1);    # records which call made a row stale

C<< debug => 1 >> makes C<canon_status>, and the croak for writing a row that
is no longer canonical, name the call that replaced the row. It is off by
default because every public call that can write row data then records its
caller. Per operation:

=over 4

=item * C<find>, row not held: 0.2 to 0.8 µs more

=item * C<update> of a fetched row: 0.1 to 4.8 µs more

=item * C<insert>, getting the row back: up to 9.8 µs more, within the noise on some databases

=back

A fetch of many rows costs nothing more per row, unless it replaces canonical
copies, each of which gets a note. Turn it on while chasing a
stale row, or in development and tests
(L<DBIx::QuickORM::Manual::Caching/WHY A ROW IS NOT CANONICAL>).

=head1 STARTUP

    my $quick = DBIx::QuickORM->new(connect => $connect, autotype => undef);    # no types loaded, nothing inflated

    # a later new() in the same process reuses the first scan
    my $again = DBIx::QuickORM->new(connect => $connect);

    # after changing tables in a running process
    my $fresh = DBIx::QuickORM->new(connect => $connect, rescan => 1);

Time for a fresh process to load, build, find one row, and read a date and a
JSON value, in ms, at 10, 100, and 1000 tables:

=over 4

=item * Scan, C<< autotype => undef >>: 40 to 52, 45 to 59, 104 to 144

=item * Scan with types: 104 to 121, 112 to 125, 181 to 221

=item * Table classes: 107 to 124, 123 to 142, 296 to 333

=item * DBIx::Class classes, no inflation: 60 to 69, 78 to 85, 381 to 396

=item * DBIx::Class classes, inflating dates and JSON: 113 to 125, 142 to 151, 520 to 535

=item * DBIx::Class::Schema::Loader: 164 to 264, 508 to 4921, and 6.7 to 74 s (on MySQL one run at 1000 tables did not finish within 8 minutes)

=back

At 10 tables, in "scan with types", the first query and its two field reads
took 58 to 60 ms. That first use also loads DateTime and its formatters. A program that
touches no date at startup, not even a date primary key, does not pay it.
DBIx::Class's first inflated read took 54 to 58 ms.

A scan builds faster than table classes, which are compiled and merged onto
the scan. With C<autotype> off, and no C<types> given, nothing is inflated, so
nothing loads DateTime. That is most of the difference above, since the measurement
reads a date. It also saved 2.3 to 4.3 ms of build at 10 tables, and 8.8 to
14 ms at 1000. The cost is that fields
come back as stored (L<DBIx::QuickORM::Manual::Types>).

The first scan of a database is kept for the rest of the process, so building
another ORM for the same database and session (after a lost connection, say)
does not scan again. In-memory SQLite and DuckDB databases, and PostgreSQL
sessions with temporary tables, always scan. A
rebuild and one find took 0.25 ms on SQLite, 0.41 to 0.45 ms on MariaDB and
MySQL, and 2.0 ms on PostgreSQL. DBIx::Class, cloning its compiled classes,
took 0.43, 0.54 to 0.56, and 2.2 ms. With C<rescan> the scan runs again: 0.47
ms, 0.82 to 2.2 ms, and 5.6 ms. Pass C<rescan> only when tables changed.

=head1 SEE ALSO

L<DBIx::QuickORM::Manual::Caching> for what the row cache does,
L<DBIx::QuickORM::Manual::RowClasses> for hashrefs and row classes,
L<DBIx::QuickORM::Manual::BulkInsert> for C<insert_many>, and
L<DBIx::QuickORM::Manual::DBIC> for the same tasks side by side with
DBIx::Class.

=cut

1;

__END__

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
