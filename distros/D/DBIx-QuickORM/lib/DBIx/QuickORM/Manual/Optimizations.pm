package DBIx::QuickORM::Manual::Optimizations;
use strict;
use warnings;

our $VERSION = '0.000042';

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

L</THE NUMBERS> describes the runs that all the figures come from. Times are in
µs (microseconds) unless marked ms or s, and a range spans MariaDB, MySQL,
PostgreSQL, and SQLite unless it says otherwise. Compare ratios, not times.

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=head1 IF SOMETHING FEELS SLOW

=for highlighter language=perl

=over 4

=item * A loop of C<find()> or C<follow_fk()> calls

Use C<find_many()>, which reads all the rows in as few queries as possible (L</FINDING ROWS>).

    my $authors = $orm->handle('users')->find_many([map { $_->field('user_id') } @posts]);

=item * A loop of C<insert()> calls

Use C<insert_many()>, in void context when you need nothing back (L</WRITING>).

    $orm->insert_many(users => [{name => 'Cy'}, {name => 'Di'}]);

=item * A loop of C<update()> calls making the same change

Use C<update()> on a handle, which sends one statement (L</WRITING>).

    $orm->handle('posts')->where({user_id => $id})->update({views => 0});

=item * A loop of C<upsert()> calls

Use C<upsert_many()>, in void context when you need nothing back (L</WRITING>).

    $orm->upsert_many(users => \@people, by => ['email']);

=item * A loop of small transactions

Put one transaction around the loop, when it should commit or roll back as a whole.

    $orm->txn(sub { $orm->insert(posts => $_) for @drafts });

=item * Reading many rows that you do not change

Use C<bare()>, which is 1.9x to 2.1x faster than row objects (L</READING MANY ROWS>).

    my @rows = $orm->handle('posts')->bare->all;

=item * A join that you only display

Name the fields that you need in C<fields()>, and use C<bare()> (L</FOLLOWING KEYS AND JOINS>).

    my @list = $orm->handle('posts')->join('users')->fields({title => 'posts.title', author => 'users.name'})->bare->all;

=item * Reading a row only to update or delete it

Write through a handle, which sends one statement instead of two (L</WRITING>).

    $orm->handle('posts')->where({id => $post_id})->update({views => 1});

=item * C<first()> for one row of a query that matches many

Use C<one()>, which fetches a single row (L</FINDING ROWS>).

    my $newest = $orm->handle('posts')->order_by({-desc => 'id'})->one;

=item * Updating rows one at a time, when you do not need the values that the database stored

Turn off the read-back. On MySQL and MariaDB this halves the time of an update (L</WRITING>).

    $user->update({name => 'Ann B'}, read_back => 'off');

=item * Reading a JSON or date field that you only display or pass on

Use C<raw_field()>, which returns the stored text (L</READING FIELDS>).

    my $created = $user->raw_field('created');

=item * Large fields that you rarely read

Leave them out by default, and name them in C<fields()> when you need them (L</LEAVING FIELDS OUT>).

    my $lean = DBIx::QuickORM->new(connect => $connect, auto_omit => {types => ['JSON']});

=item * Building an ORM for each job or request

Keep one ORM for the whole process. When a job needs a new connection, call C<reconnect()> (L</STARTUP>).

    $orm->reconnect;

=item * A slow start with many tables

Use the scan instead of table classes, and turn off C<autotype> when you need no types (L</STARTUP>).

    my $quick = DBIx::QuickORM->new(connect => $connect, autotype => undef);

=item * Reading many fields from row objects

Install L<Class::XSAccessor>. QuickORM uses it when it is there, and each C<field()> call is then faster.

=for highlighter language=shell

    cpanm Class::XSAccessor

=for highlighter language=perl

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

=item * Default row objects: 3.2 to 3.6 µs

=item * C<no_cache()>: 2.8 to 3.1 µs

=item * C<data_only()>, copies: 2.8 to 3.2 µs

=item * C<< data_only(canonical => 1) >>, no copies: 2.0 to 2.3 µs

=item * C<bare()>: 1.5 to 1.8 µs

=item * DBIx::Class objects: 3.9 to 4.3 µs

=item * DBIx::Class HashRefInflator: 2.5 to 2.8 µs

=item * Raw DBI hashrefs: 1.4 to 1.9 µs

=item * Walking them one at a time with C<next()>: 4.1 to 4.4 µs, DBIx::Class 10 to 11 µs

=back

B<NOTES:>

=over 4

=item 1.

Default rows go into the row cache (L<DBIx::QuickORM::Manual::Caching>). Skipping the cache saved 14% to 15% of the read time.

=item 2.

Rows read with C<no_cache()> are not canonical. To write one, use C<cas_update()>, pass C<< enforce_canon => 0 >>, or call C<refresh()> first.

=item 3.

C<data_only()> returns copies. Each hashref is a shallow copy of the row cache's hash, so you may change it.

=item 4.

C<< data_only(canonical => 1) >> returns the row cache's own hashes without copying them, which is 1.4x to 1.5x faster than C<data_only()>. These hashes are read-only. Never change one.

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

=item * JSON with C<field()>: 5.0 to 6.2 µs

=item * JSON with C<raw_field()>: 3.7 to 4.9 µs

=item * DBIx::Class JSON: 7.6 to 8.3 µs

=item * DateTime year with C<field()>: 55 to 59 µs

=item * Date text with C<raw_field()>: 3.6 to 4.9 µs

=item * DBIx::Class DateTime year: 57 to 62 µs

=item * A 6 KB JSON document read whole: 86 to 136 µs, DBIx::Class 96 to 147 µs

=back

B<NOTES:>

=over 4

=item 1.

A JSON field is decoded again on every read, which is faster than copying decoded data. Changing the decoded value cannot change the row.

=item 2.

QuickORM's JSON read took 25% to 34% less time than DBIx::Class's.

=item 3.

A DateTime or UUID field inflates on first read, and the row keeps the result. The DateTime object itself is built only when used.

=item 4.

Building the DateTime is nearly all of the date cost, for both ORMs.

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

=item * Documents with about 6 KB of JSON, default: 5.5 to 12 µs, and 57 µs on MySQL

=item * The same with C<auto_omit>: 2.6 to 3.6 µs

=item * DBIx::Class, every column: 5.8 to 13 µs, and 57 µs on MySQL

=item * DBIx::Class, listing columns: 3.3 to 4.3 µs

=item * Users with small JSON, default: 3.3 to 4.5 µs

=item * The same with C<auto_omit>: 3.0 to 3.4 µs

=back

Reading the left-out field anyway, per row:

=over 4

=item * Small JSON with C<auto_omit> and no C<fields()>: 70 to 100 µs, against 5.0 to 6.2 µs by default

=item * Large JSON with C<auto_omit> and no C<fields()>: 146 to 227 µs, against 86 to 136 µs by default

=item * Large JSON with C<fields()> asking for it: 87 to 139 µs

=back

B<NOTES:>

=over 4

=item 1.

The gain grows with the field's size. It is 20x on MySQL, which is slow to send large JSON (raw DBI took 57 µs a row there too). For small fields it saves 8% to 10%, and 26% on MySQL.

=item 2.

C<auto_omit> leaves fields out by ORM type or database type. It skips tables without a primary key. It also skips tables whose default fields are already set by C<omit>, C<default_fields>, or a C<db_map> you passed.

=item 3.

C<auto_omit> keeps primary, unique, and foreign key fields.

=item 4.

C<< omit => {users => ['prefs']} >> leaves out named fields of one table. Use C<default_fields> to name the fields to keep instead (L<DBIx::QuickORM>).

=item 5.

C<omit> croaks if it names a primary key field. C<default_fields> always includes the primary key fields, even when you leave them out.

=item 6.

On a row object, the first read of a left-out field sends a query for that row. A hashref from C<bare()> or C<data_only()> just lacks the key. Name the field in C<fields()> on the handles that read it.

=item 7.

With C<auto_omit> or C<omit>, a row object that has read a left-out field becomes stale when a later query fetches the same row without that field. C<update()> and C<delete()> on the row then croak until you call C<refresh()> on it. L<DBIx::QuickORM::Manual::Caching/FIELDS LEFT OUT OF A SELECT> says how to avoid this.

=back

=head1 FINDING ROWS

    my $user = $orm->find(users => $id);    # no query when the row is in the row cache

    # many rows, in as few queries as possible
    my $users = $orm->handle('users')->find_many(\@ids);
    my $name  = $users->[0]->field('name');    # the row for $ids[0]

    my $newest = $orm->handle('users')->order_by({-desc => 'id'})->one;    # LIMIT 1

Finding a user by primary key, per find:

=over 4

=item * C<find()>, row not in cache: 28 to 57 µs

=item * C<find()>, the canonical copy already holding every field asked for: 9 µs, with no query

=item * DBIx::Class C<find()>: 402 to 447 µs

=item * Raw DBI: 8.9 to 35 µs

=back

B<NOTES:>

=over 4

=item 1.

Each C<find()> call that misses the cache sends a query.

=item 2.

C<find_many()> returns an arrayref with one entry for each key, in the order of the keys. An entry is undef if no row has its key. C<find_many()> croaks if a key is undef, so leave those keys out.

=item 3.

If you know the primary key, use C<find()>. C<< where({id => $id})->one >> is slower, and it sends a query even when the row is in the row cache.

=item 4.

To find rows by another field, or with more conditions, use C<where()> with C<-in>. The database then returns each row once, in its own order.

=item 5.

C<first()> fetches every row the query matches. C<one()> fetches only the row it returns.

=back

=head1 FOLLOWING KEYS AND JOINS

    # the author of each post, with one query for all of them
    my @posts   = $orm->handle('posts')->order_by({-desc => 'id'})->limit(50)->all;
    my $authors = $orm->handle('users')->find_many([map { $_->field('user_id') } @posts]);
    my $name    = $authors->[0]->field('name');    # the author of $posts[0]

    # a join to display: hashrefs with the fields that you name
    my @list = $orm->handle('posts')->join('users')->fields({
        title  => 'posts.title',
        author => 'users.name',
    })->bare->all;

    # one row for each group
    my @per_user = $orm->handle('posts')->group_by('user_id')->fields({
        user_id => 'user_id',
        n       => [count => '*'],
    })->bare->all;

=over 4

=item * Following a post's key to its author: 47 to 81 µs, DBIx::Class 527 to 591 µs. QuickORM takes 25 µs when the author is already in cache.

=item * Following a user's key back to their 10 posts: 104 to 152 µs, DBIx::Class 549 to 622 µs

=item * Joining posts to authors, per row: 16 to 17 µs, DBIx::Class 112 to 115 µs

=item * A GROUP BY over 10000 posts into 1000 groups: 2.0 to 13 ms, DBIx::Class 3.3 to 14 ms

=back

B<NOTES:>

=over 4

=item 1.

Each handle from C<follow_fk()> sends a query when read, unless the key is NULL, or C<one()> or C<only()> finds the row in the row cache (L<DBIx::QuickORM::Manual::Caching/"CACHE HITS">). In a loop, read the other rows first with C<find_many()>, or use a join to fetch the pairs in one query. C<left_join()> keeps rows with no match (L<DBIx::QuickORM::Manual::Joins>).

=item 2.

With a hashref, C<fields()> on a join reads only the fields that you name. C<bare()> returns them as plain hashrefs. This is much faster than building a row object for each side of each pair.

=item 3.

A grouped read is 1.4x to 1.6x faster than DBIx::Class, and about even on MySQL.

=item 4.

Aggregate rows are blessed directly, so they are cheap to build. C<field()> inflates only fields that have a type.

=item 5.

C<bare()> on a grouped handle returns hashrefs (not measured).

=back

=head1 WRITING

    # one statement, nothing read back
    $orm->insert_many(posts => [map { {user_id => $id, title => "Post $_"} } 1 .. 100]);

    # one UPDATE changes every matching row
    my $changed = $orm->handle('posts')->where({user_id => $id})->update({views => 0});

    # one statement for a row whose key you know
    $orm->handle('posts')->where({id => $post_id})->update({views => 1});

    # nothing read back after the update
    $user->update({name => 'Ann B'}, read_back => 'off');

    # many upserts at once, by a unique key
    $orm->upsert_many(
        users => [
            {email => 'cy@example.com', name => 'Cy'},
            {email => 'di@example.com', name => 'Di'},
        ],
        by => ['email'],
    );

    # one transaction around the loop
    $orm->txn(sub { $orm->insert(posts => {user_id => $id, title => "Draft $_"}) for 1 .. 10 });

Per row:

=over 4

=item * C<insert()> with C<< read_back => 'off' >>, nothing read back: 92 to 111 µs, DBIx::Class C<create()> 239 to 267 µs (2.3x to 2.9x faster)

=item * C<insert()> with the default C<read_back>, which reads each row back: 94 to 225 µs. MySQL has no C<RETURNING>, so the default reads the row back with a C<SELECT>, which costs 114 µs. The other databases get the row back with C<RETURNING> in the insert itself, which costs 2.7 to 7.1 µs.

=item * C<insert_many()> of 1000, void context: 5.4 to 16 µs, DBIx::Class C<populate()> 8.5 to 44 µs

=item * C<insert_many()> of 1000, rows back: 11 to 32 µs, DBIx::Class C<populate()> 173 to 224 µs

=item * Raw DBI, one prepared C<INSERT> per row in a transaction: 31 to 37 µs on the servers, 2.3 µs on SQLite

=item * C<update()> of a fetched row with C<< read_back => 'off' >>: 84 to 117 µs, DBIx::Class 159 to 203 µs (1.7x to 2.0x faster)

=item * C<update()> of a fetched row with the default C<read_back>, which reads the row back: 101 to 236 µs. The read-back costs 111 to 118 µs on MySQL and MariaDB, where it uses a C<SELECT>, and 15 to 17 µs on PostgreSQL and SQLite, where it uses C<RETURNING>.

=item * A transaction holding one insert with C<< read_back => 'off' >>: 146 to 200 µs, DBIx::Class 291 to 355 µs (1.8x to 2.0x faster)

=item * A transaction holding one insert that gets its row back, the default: 149 to 266 µs. The read-back costs 66 µs on MySQL, and 3.2 to 6.7 µs on the other databases.

=item * A nested transaction (savepoint) holding one insert with C<< read_back => 'off' >>: 116 to 182 µs, DBIx::Class 301 to 329 µs (1.7x to 2.6x faster)

=item * A nested transaction holding one insert that gets its row back, the default: 119 to 247 µs. The read-back costs 65 µs on MySQL, and 2.5 to 7.4 µs on the other databases.

=back

Per statement:

=over 4

=item * C<update()> on a handle, 1000 rows: 0.4 to 5.8 ms, against about 100 to 240 ms one row at a time

=item * C<count()>: 24 to 34 µs on SQLite and MariaDB, 452 to 929 µs on PostgreSQL and MySQL (raw DBI 433 to 907 µs), DBIx::Class 333 µs to 1.3 ms

=back

B<NOTES:>

=over 4

=item 1.

In void context, C<insert_many()> is 2.4x to 3.5x faster than C<populate()> on the servers, and 1.6x faster on SQLite.

=item 2.

C<update()> on a handle returns a count, and drops the table's rows from the cache. Row objects you already fetched from the table are no longer current, and need C<refresh()> before a write.

=item 3.

With C<RETURNING>, the default fields and the fields written are read back after an C<insert()> that returns its row, and after C<update()> on a row. After C<update()> on a row, the fields already in the row are read back too.

=item 4.

MySQL has no C<RETURNING>, and QuickORM does not use C<UPDATE ... RETURNING> on MariaDB (L<DBIx::QuickORM::Manual::Dialects/RETURNING>). For those writes QuickORM reads the row back with a C<SELECT> in the same transaction. With C<< read_back => 'off' >> the row is not read back, and a field that was not written is fetched the first time you read it (C<read_back> in L<DBIx::QuickORM/CONSTRUCTION>).

=item 5.

In void context, C<insert()> reads nothing back, whatever the C<read_back> mode. C<upsert()> reads the row back there too, except on MySQL and MariaDB when you upsert by an integer primary key. By any other key, those two databases send four statements. If no other unique key could match a stored row, C<upsert_many()> with a list of one row sends one statement outside a transaction.

=item 6.

On MySQL, C<insert_many()> returns rows only when every row carries its key.

=item 7.

On MySQL and MariaDB, C<upsert_many()> sends one statement only if no unique key other than the C<by> key could match a stored row. Otherwise it writes the rows one at a time, with five to seven statements for each row (L<DBIx::QuickORM::Manual::Upsert/HOW EACH DATABASE RUNS AN UPSERT>).

=item 8.

Inside a transaction, C<insert_many()> and C<upsert_many()> each take a savepoint, which adds up to two statements. If you roll back the whole transaction when a call fails, pass C<< savepoint => 0 >> (L<DBIx::QuickORM::Manual::BulkInsert/INSERTING WITHOUT A SAVEPOINT>).

=back

=head1 DEBUG

    my $traced = DBIx::QuickORM->new(connect => $connect, debug => 1);    # records which call made a row stale

Extra cost per operation:

=over 4

=item * C<update()> of a fetched row, or a read that replaces the canonical copy of a row: about 12 µs per row

=item * C<clear_cache()>: a few µs

=item * Any other read or write: close to nothing

=back

C<debug> is off by default because each copy that is replaced then costs a walk
up the call stack to find the call. Turn it on while chasing a stale row, or in
development and tests. L<DBIx::QuickORM::Manual::Caching/WHY A ROW IS NOT CANONICAL>
shows what it reports.

=head1 LOOKUP TABLES

    my $scoped = DBIx::QuickORM->new(connect => $connect, lookup => 'Scoped');    # no row cache

The three lookup tables trade safety for speed:

=over 4

=item * C<Identity>, the default, is the safest, at a slightly lower speed. It keeps one canonical copy of each row, so C<find()> sends no query when the row is already in cache (L<DBIx::QuickORM::Manual::Caching/"CACHE HITS">). Before each write, the ORM checks that the row data is canonical and was not rolled back.

=item * C<Scoped> balances transaction safety and speed. It keeps no cache, so every copy is canonical outside a transaction. Inside a transaction, it refuses to write row data fetched outside that transaction, and it refuses rolled-back row data. It is within 10% of C<Unchecked> on reads (L<DBIx::QuickORM::LookupTable::Scoped>).

=item * C<Unchecked> has no safety net, for code that keeps its own rows current. It keeps no cache and does not check whether row data is current. The ORM still refuses to update or delete a row object that was deleted or never inserted, or whose insert was rolled back (L<DBIx::QuickORM::LookupTable::Unchecked>).

=back

Even C<Identity> is faster than DBIx::Class at the same work. DBIx::Class's
C<create()> and C<update()> read nothing back, and neither does QuickORM with
C<< read_back => 'off' >>. Set that way, the one-row writes in
L</WRITING> are 1.7x to 2.9x faster than DBIx::Class.

By default QuickORM reads the row back after each write. L</WRITING> says what
that costs on each database.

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

    # a new connection for an ORM that you have, with nothing built again
    $orm->reconnect;

Time for a fresh process to load, build, find one row, and read a date and a
JSON value, in ms, at 10, 100, and 1000 tables:

=over 4

=item * Scan, C<< autotype => undef >>: 136 to 157, 146 to 168, 259 to 339

=item * Scan with types: 291 to 314, 304 to 326, 421 to 500

=item * Table classes: 302 to 324, 339 to 360, 707 to 783

=item * DBIx::Class classes, no inflation: 142 to 149, 188 to 194, 896 to 901

=item * DBIx::Class classes, inflating dates and JSON: 271 to 280, 337 to 347, 1251 to 1260

=back

DBIx::Class::Schema::Loader was last measured in an earlier run on a faster
machine. There it took 166 to 268 ms, 512 to 5086 ms, and 6.7 to 75 s. DBIx::Class
classes with no inflation took 61 to 70, 80 to 88, and 390 to 398 ms there. MySQL
is left out at 1000 tables, where one run of Schema::Loader takes over 8 minutes.

The time at 10,000 tables, in s, on SQLite, PostgreSQL, and MariaDB 12.3:

=over 4

=item * Scan, C<< autotype => undef >>: 1.7 to 2.4

=item * Scan with types: 1.9 to 2.6

=item * Table classes: 4.8 to 5.4

=item * DBIx::Class classes, no inflation: 48 to 49

=back

Rebuilding in a running process and finding one row, in ms:

=over 4

=item * Reusing the scan: 1.1 on SQLite, 1.5 to 1.6 on MariaDB and MySQL, 4.1 on PostgreSQL

=item * DBIx::Class, cloning its compiled classes: 1.1, 1.3 to 1.4, and 3.6

=item * With C<rescan>: 2.1, 3.1 to 6.1, and 14

=item * C<reconnect()> on the ORM that you have, with no rebuild: 0.6, 0.8 to 0.9, and 3.2

=item * DBIx::Class, reconnecting its storage: 0.9, 1.0 to 1.1, and 3.2

=back

B<NOTES:>

=over 4

=item 1.

At 10 tables, scan with types, the first query and its two field reads took 138 to 140 ms, mostly loading DateTime and its formatters. DBIx::Class's first inflated read took 131 to 135 ms.

=item 2.

If a program touches no date at startup, not even a date primary key, it does not pay that cost.

=item 3.

A scan builds faster than table classes, which are compiled and merged onto the scan.

=item 4.

With C<autotype> off and no C<types>, nothing is inflated, so nothing loads DateTime. Not loading DateTime is most of the difference above.

=item 5.

Turning C<autotype> off also saved 11 to 12 ms of build at 10 tables, and 15 to 17 ms at 1000. Fields come back as stored (L<DBIx::QuickORM::Manual::Types>).

=item 6.

The first scan of a database is kept for the process, so another ORM for the same database and session does not run the scan again.

=item 7.

In-memory SQLite and DuckDB databases, and PostgreSQL sessions with temporary tables, always run the scan.

=item 8.

Pass C<rescan> only when the tables changed.

=item 9.

If a process builds an ORM for each job, build one ORM and call C<reconnect()> on it instead. C<reconnect()> is faster than a new ORM, even one that reuses the scan. The rows that you fetched before are then no longer canonical, so call C<refresh()> on a row before you write it.

=back

=head1 THE NUMBERS

=over 4

=item * The times come from a run on 2026-12-29, with QuickORM at commit 25e2c1998 and the default lookup table, C<Identity>.

=item * That run used the benchmark scripts, the machine, and the settings of the localhost run described in L<DBIx::QuickORM::Manual::Comparisons/"HOW THE BENCHMARKS WERE RUN">. The machine was a laptop running nothing else, with turbo off. The servers and the ORM ran on cores of their own, with deep CPU idle states off. Times are longer than the same laptop gives with turbo on.

=item * The times cover four databases: MariaDB 12.3, MySQL 8.4, PostgreSQL 18, and SQLite. The servers were throwaway servers keeping their data on tmpfs. The operations reached them over 127.0.0.1, and the startup processes over a socket.

=item * The figures for Schema::Loader, and the DBIx::Class figures next to them, come from a run on 2026-12-02 on another machine (16 cores, 32 threads), with turbo on. It covered six databases: two MariaDB releases, two MySQL releases, PostgreSQL, and SQLite.

=item * DBIx::Class ran with InflateColumn::DateTime and a JSON inflator.

=item * The benchmark has its own C<users> and C<posts> tables, like the documentation schema, plus C<docs> rows holding about 6 KB of JSON each.

=item * 1 ms is 1,000 µs, and 15 µs a call is about 67,000 calls a second.

=item * An operation's time is the median of three passes. In each pass, every scenario ran in a fresh process, and its time is the median of nine runs. A startup time is the median of five fresh processes after a warmup.

=item * Times for reads of many rows are per row.

=item * The benchmark lives in the repository's F<agent_scripts/bench>, not in the CPAN distribution.

=item * The numbers grow stale as QuickORM changes. Treat them as orders of magnitude, and measure your own code.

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
