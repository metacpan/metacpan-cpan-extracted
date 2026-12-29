package DBIx::QuickORM::Manual::Caching;
use strict;
use warnings;

our $VERSION = '0.000041';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Manual::Caching - How the ORM caches rows and tracks which copy is current, by example.

=head1 DESCRIPTION

The ORM caches one copy of each row's data, by table and primary key. That
copy is the I<canonical> copy. Every row object you get for that row shares it.

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=head1 ONE COPY PER ROW

=for highlighter language=perl

    my $one = $orm->find(users => $id);
    my $two = $orm->handle('users')->where({id => $id})->only;

    my $shared = $one->row_data == $two->row_data;    # true: one copy

    $one->update({name => 'Ann B'});
    my $stale = $two->is_canon;         # false: $one's write replaced the canonical copy
    my $name  = $two->field('name');    # 'Ann': the data $two read

    my $ok = eval { $two->update({email => 'b@example.com'}); 1 };    # croaks: $two is stale

    $two->refresh;                                # canonical again
    $two->update({email => 'b@example.com'});

B<NOTES:>

=over 4

=item 1.

By default, a row object can write only while it holds the canonical copy (L</ENFORCE_CANON>).

=item 2.

Canonical means the row holds the cached copy, not that it matches the database.

=item 3.

The ORM refuses the write even if it changes a different field. A write decided on stale data is the bug this check catches.

=item 4.

C<cas_update()> writes a stale row safely, by comparing with the database (L<DBIx::QuickORM::Manual::Transactions>).

=back

=head1 ENFORCE_CANON

    $two->update({email => 'c@example.com'}, enforce_canon => 0);    # by primary key alone

    my $lax = DBIx::QuickORM->new(
        credentials   => \%credentials,
        enforce_canon => 0,    # for every write outside a transaction
    );

B<NOTES:>

=over 4

=item 1.

Inside a transaction, every C<update()> and C<delete()> checks that the row is canonical, unless the call itself passes C<< enforce_canon => 0 >>.

=back

=head1 READS

    my $ann   = $orm->find(users => $id);
    my $again = $orm->find(users => $id);                # no query: the row is in the cache
    my $fresh = $orm->find(users => $id, cache => 0);    # reads the database

After another process changes the row:

    my $changed = $orm->find(users => $id, cache => 0);    # new data: the new canonical copy
    my $old     = $ann->is_canon;                          # false
    $ann->refresh;                                         # true again

Skipping the row cache:

    my $apart = $orm->handle('users')->no_cache;
    my @rows  = $apart->all;    # not canonical, and the cache does not change

    my $read = $apart->find($id, cache => 0);    # find reads the cache first, cache => 0 skips it

B<NOTES:>

=over 4

=item 1.

C<find()> and C<refresh_row()> return the canonical copy without a query when it has every field asked for. C<one()> and C<only()> do the same on a C<follow_fk()> handle, when its link is the other table's full primary key and it has no modifier other than C<row_class()> or C<data_only()>.

=item 2.

If a query reads data that matches the canonical copy, its rows keep that copy. Otherwise the query's data replaces it.

=item 3.

C<< $row->refresh >> always reads the database.

=item 4.

C<bare()> also skips the row cache, and returns hashrefs instead of row objects. Calling C<cache()> on the handle turns the cache back on. After C<bare()>, call C<row_class($class)> as well to get row objects again.

=item 5.

C<data_only()> and C<< data => 1 >> return shallow copies of the canonical copy. Pass C<< canonical => 1 >> for the canonical copy itself (L<DBIx::QuickORM::Manual::RowData>).

=back

=head1 FIELDS LEFT OUT OF A SELECT

    my $full = $orm->find(users => $id);                                             # every field
    my $slim = $orm->handle('users')->fields(['name'])->where({id => $id})->only;    # fewer fields

    my $canon = $full->is_canon;    # false: $slim's read replaced the canonical copy

    my $refused = !eval { $full->update({name => 'Ann F'}); 1 };    # true: the row is stale

    $full->refresh;                     # canonical again, prefs included
    $full->update({name => 'Ann F'});

B<NOTES:>

=over 4

=item 1.

If a query does not fetch a field that the canonical copy has, the ORM cannot tell whether that field is still current. The data from the query then becomes the canonical copy.

=item 2.

Replacing the canonical copy this way is common with C<omit>, C<default_fields>, or C<auto_omit>. If a row object has read an omitted field, it becomes stale the next time a query fetches the same row without that field.

=item 3.

To avoid that, refresh the row, write it with C<cas_update()>, or call C<fields()> on that query's handle with every field already in the row.

=item 4.

The first time you read a field missing from a row, the row fetches that field with one query.

=item 5.

After a write under C<< read_back => 'off' >>, the row object may hold values that differ from the values stored in the database (L<DBIx::QuickORM::Manual::ReadBack/STORED VALUES AND TRIGGERS>). If the row object holds the canonical copy, it takes the database's values the first time you read a missing field. If any value differs from what it held, other row objects for the same row cannot write until you call C<refresh()> on them.

=item 6.

C<cas_update()> croaks if you pass it a field that is missing from the row.

=back

=head1 WHY A ROW IS NOT CANONICAL

    my $orm = DBIx::QuickORM->new(
        credentials => \%credentials,
        debug       => 1,    # record which call makes a row stale
    );

    my $full = $orm->find(users => $id);
    my $slim = $orm->handle('users')->fields(['name'])->where({id => $id})->only;

    my $why = $full->canon_status;
    # {cause => 'replaced', by => ['main', 'app.pl', 7, 'DBIx::QuickORM::Handle::only']}

    eval { $full->update({name => 'Ann F'}) };
    # $@: The row data for 'users' is no longer canonical: ... Last replaced by
    # DBIx::QuickORM::Handle::only call in app.pl at line 7. Refresh the row ...

B<NOTES:>

=over 4

=item 1.

C<canon_status()> returns undef for a canonical row. The causes are listed in L<DBIx::QuickORM/canon_status>.

=item 2.

Without C<debug>, C<canon_status()> returns only the cause, and the croak message tells you to turn C<debug> on.

=item 3.

The call reported is the outermost public method. For example, the report shows C<refresh()> on the row, not the C<refresh_row()> call inside it.

=item 4.

C<debug> costs 20 to 27 µs per C<update()>, 7.9 to 12 µs per C<insert()> that returns the row, and 3.6 to 4.6 µs per C<find()> that misses the cache (L<DBIx::QuickORM::Manual::Optimizations/DEBUG>). Use it while chasing a stale row, or in development and tests.

=back

=head1 HOW LONG ROWS STAY IN CACHE

    my $tmp_id = $orm->insert(users => {name => 'Tmp'})->field('id');    # the row object is gone at once
    my $held   = $orm->refresh_row(users => {id => $tmp_id}, db => 0);    # undef: nothing holds it

    my $keeper = DBIx::QuickORM->new(
        credentials  => \%credentials,
        retain_cache => 1,
    );

    my $kept_id = $keeper->insert(users => {name => 'Kept'})->field('id');
    my $kept    = $keeper->refresh_row(users => {id => $kept_id}, db => 0);    # in cache until you call clear_cache()

B<NOTES:>

=over 4

=item 1.

By default a canonical copy stays in cache only while your code holds a row object or the canonical hash itself. The hashrefs from C<data_only()> and C<< data => 1 >> are copies of it, so they do not keep it in cache.

=item 2.

Inside a transaction, every copy stays in cache until the transaction ends.

=item 3.

With C<< retain_cache => 1 >>, every cached row stays in cache until you call C<clear_cache()>. A row is also removed when it is deleted, when a bulk write changes its table, or when a transaction that read or wrote it rolls back. Memory use grows with every row read.

=item 4.

With C<< db => 0 >>, C<refresh_row()> reads only the cache, and returns undef if the row is not there.

=back

=head1 CACHE HITS

    my $ann  = $orm->find(users => $id);    # a query
    my $same = $orm->find(users => $id);    # a hit: $ann holds the canonical copy

    my $post   = $orm->find(posts => $post_id);
    my $author = $post->follow_fk('users')->only;    # a hit too: the link is the user's primary key

    undef $_ for $ann, $same, $author;
    my $back = $orm->find(users => $id);    # a query: nothing kept the copy in cache

These are the rates for finding 500 users by primary key, in finds per second. Each line gives the rate when the users are in cache (a hit), when they are not (a miss), and with raw DBI:

=over 4

=item * MariaDB 12.3: 28.9k on a hit, 6.6k on a miss, 17.5k with raw DBI

=item * MySQL 8.4: 28.5k, 4.5k, 8.3k

=item * PostgreSQL 18: 28.3k, 5.8k, 12.1k

=item * SQLite: 28.5k, 8.4k, 32.9k

=back

B<NOTES:>

=over 4

=item 1.

C<find()> finds the row in the cache in three cases: while your code holds a row object or the canonical hash, while C<retain_cache> is on, or inside a transaction until it ends (L</HOW LONG ROWS STAY IN CACHE>). The canonical copy must also hold every field asked for.

=item 2.

C<one()> and C<only()> on a handle from C<follow_fk()> also hit, when the link is the other table's full primary key and the handle has no modifier other than C<row_class()> or C<data_only()>. Other reads of the handle send a query. A handle made by C<follow_fk()> on the ORM from a hashref with a typed key also sends a query.

=item 3.

A hit is 3.4x to 6.3x faster than a miss. On the server databases it is 1.7x to 3.4x faster than a raw DBI query. On SQLite a raw DBI query is 1.15x faster than a hit.

=item 4.

The rates come from the run in L<DBIx::QuickORM::Manual::Optimizations/"THE NUMBERS">, at commit a023987a6 with the default lookup table and turbo off. Each rate is the median of three passes, each pass in a fresh process. Compare the ratios, not the rates.

=item 5.

C<Scoped> and C<Unchecked> keep no cache, so every C<find()> misses (L</LOOKUP TABLES>).

=back

=head1 CLEAR_CACHE

    $orm->clear_cache(users => $id);    # one row, with the key in any form find takes
    $orm->clear_cache('users');         # one table
    $orm->clear_cache;                  # everything

    my $current = $ann->is_canon;    # false until refreshed

    my $post = $orm->find(posts => $post_id);
    $orm->handle('posts')->where({views => 0})->update({views => 1});    # a bulk write drops the table's copies
    my $dropped = $post->is_canon;                                       # false

    my $temp = $orm->insert(
        posts => {
            user_id => $ann->field('id'),
            title   => 'Temp',
        },
    );
    $orm->handle('posts')->where({title => 'Temp'})->delete(mark_deleted => 1);
    my $deleted = $temp->was_deleted;    # true: mark_deleted marks the cached rows it deleted

=head1 TRANSACTIONS

If you read a row before a transaction, it is not canonical inside the
transaction until you read it again.
After a commit, the rows cached during the transaction stay in cache. After a rollback
they are dropped from the cache. Row data read or updated in a rolled-back
transaction cannot be written until you call C<refresh()>. A row inserted in a
rolled-back transaction cannot be written at all, so build a new row instead. See
L<DBIx::QuickORM::Manual::Transactions/"CANONICAL ROWS ACROSS TRANSACTIONS">.

=head1 LOOKUP TABLES

    my $plain = DBIx::QuickORM->new(credentials => \%credentials, lookup => 'Scoped');

    my $one  = $plain->find(users => $id);
    my $two  = $plain->find(users => $id);           # new row data: nothing is cached
    my $both = $one->is_canon && $two->is_canon;     # true outside a transaction

=over 4

=item * C<Identity> (the default)

C<Identity> is the safest. It keeps one canonical copy per row, as this page describes. Writes are refused for stale or
rolled-back row data, and C<find()> sends no query when the row is already in cache (L</CACHE HITS>). It is slightly slower than the
other two.

=item * C<Scoped>

C<Scoped> balances transaction safety and speed. The ORM keeps no cache, and every copy is canonical outside a
transaction. Row data from outside a transaction cannot be written inside it, and neither can
rolled-back row data (L<DBIx::QuickORM::LookupTable::Scoped>). It is within a few percent of C<Unchecked> on reads.

=item * C<Unchecked>

C<Unchecked> has no safety net. The ORM keeps no cache and makes no checks, for code that keeps its own rows current
(L<DBIx::QuickORM::LookupTable::Unchecked>).

=back

B<NOTES:>

=over 4

=item 1.

C<Scoped> and C<Unchecked> are 1.07x to 1.13x faster on a C<find()> by key and 1.12x to 1.19x on a join. On writes of one row C<Scoped> is up to 1.09x faster and C<Unchecked> up to 1.14x (L<DBIx::QuickORM::Manual::Comparisons/"LOOKUP TABLES">).

=item 2.

Even C<Identity> is faster than DBIx::Class: 4.2x to 7.1x on a C<find()> by key, 3.9x to 4.5x on a join, and 1.1x to 2.2x on one-row writes with no read-back (L<DBIx::QuickORM::Manual::Comparisons/"LOOKUP TABLES">). Its checks catch writes from stale data, and a repeated C<find()> sends no query when the row is still in cache.

=item 3.

C<Scoped> and C<Unchecked> have no cache. With them, C<find()> always sends a query, whatever its C<cache> option, and C<new()> croaks if C<retain_cache> is true.

=item 4.

L<DBIx::QuickORM::Role::LookupTable> says how to write your own.

=back

=head1 WHEN TO CARE

=over 4

=item * Read a row, use it, drop it

The cache needs no thought.

=item * Hold a row while other code writes it, or across a transaction

Call C<refresh()> before writing the row, or use C<cas_update()>.

=item * Several processes

Each process has its own copies. Use C<cas_update()> with C<< cas => [...] >> for writes that depend on what was read (L<DBIx::QuickORM::Manual::Transactions/ISOLATION>).

=item * Many rows you only read

Skip the cache with C<no_cache()> or C<bare()> (L<DBIx::QuickORM::Manual::Optimizations/"READING MANY ROWS">).

=back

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
