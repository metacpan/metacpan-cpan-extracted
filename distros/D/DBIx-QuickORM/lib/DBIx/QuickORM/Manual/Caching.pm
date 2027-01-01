package DBIx::QuickORM::Manual::Caching;
use strict;
use warnings;

our $VERSION = '0.000042';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Manual::Caching - How the ORM caches rows and tracks which copy is current, by example.

=head1 DESCRIPTION

The ORM caches the data of each row that your code holds, by table and primary
key. The copy that it treats as current is the row's I<canonical> copy. The row
cache does two things for you:

=over 4

=item * It saves queries. C<find()> sends no query for a row that is still in the cache.

=item * It protects your writes. When the ORM has read or written newer data for a row, it refuses to write a row object that still holds the older data.

=back

=head1 WHEN DOES THE CACHE MATTER?

=over 4

=item * You read a row, use it, and drop it

You do not need to think about the cache.

=item * You hold a row while other code writes it, or across a transaction

Call C<refresh()> before you write the row, or use C<cas_update()>.

=item * You look up a row that another process may have changed

C<find()> can return an older copy from the cache. To read the database, call C<ignore_cache()> on the handle (L</READS>).

=item * Several processes write the same rows

Each process has its own cache. Use C<cas_update()> with C<< cas => [...] >> for a write that depends on what you read (L<DBIx::QuickORM::Manual::Transactions/ISOLATION>).

=item * You read many rows and write none of them

Skip the cache with C<no_cache()> or C<bare()> (L<DBIx::QuickORM::Manual::Optimizations/"READING MANY ROWS">).

=back

=head1 ONE COPY PER ROW

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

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

The two row objects share one copy of the data until one of them writes the
row, or until a query finds other data in the database. The new data is then the
canonical copy. A row object that still holds the old data is stale, and by
default it cannot write until you call C<refresh()> on it.

B<NOTES:>

=over 4

=item 1.

A canonical copy can still differ from the database, because another process may have changed the row since the ORM read it.

=item 2.

The ORM refuses the write even if it changes a different field. Your code chose the new value while it looked at old data, so the value may be wrong.

=item 3.

C<cas_update()> can write a stale row. It writes only if the fields that it changes still have the values that the row object holds (L<DBIx::QuickORM::Manual::Transactions>).

=back

=head1 ENFORCE_CANON

While C<enforce_canon> is on, which is the default, C<update()> and C<delete()>
croak if the row is not canonical. The check is about the copy of the row that
your code holds, not about its fields. To compare the fields with the database,
use C<cas_update()>.

To write a row that is not canonical:

    $two->update({email => 'c@example.com'}, enforce_canon => 0);    # by primary key alone

    my $lax = DBIx::QuickORM->new(
        credentials   => \%credentials,
        enforce_canon => 0,    # for every write outside a transaction
    );

B<NOTES:>

=over 4

=item 1.

Without the check, the ORM finds the row by its primary key alone. The write can then replace a change that your code never saw.

=item 2.

Inside a transaction, every C<update()> and C<delete()> checks that the row is canonical, unless the call itself passes C<< enforce_canon => 0 >>.

=item 3.

If your code knows only the primary key of a row, call C<update()> or C<delete()> on a handle. These need no row, so they make no check.

=back

=head1 READS

    my $ann   = $orm->find(users => $id);
    my $again = $orm->find(users => $id);                # no query: the row is in the cache
    my $fresh = $orm->find(users => $id, cache => 0);    # reads the database

    my $users = $orm->handle('users')->ignore_cache;
    my $now   = $users->find($id);                       # so does every find on this handle

After another process changes the row:

    my $changed = $orm->find(users => $id, cache => 0);    # new data: the new canonical copy
    my $old     = $ann->is_canon;                          # false
    $ann->refresh;                                         # true again

To read rows without adding them to the row cache:

    my $apart = $orm->handle('users')->no_cache;
    my @rows  = $apart->all;                        # not canonical, and the cache does not change
    my $row   = $apart->where({id => $id})->one;    # the same for one row

B<NOTES:>

=over 4

=item 1.

C<find()>, C<find_many()>, and C<refresh_row()> send no query for a row whose canonical copy has every field asked for. C<one()> and C<only()> on a handle from C<follow_fk()> can also return a cached row without a query (L</CACHE HITS>).

=item 2.

C<no_cache()> does not change these lookups by primary key. C<find()>, C<find_many()>, and C<refresh_row()> on such a handle still look in the cache first, and they add the row that they read to it. A row object that you already have can then become stale.

=item 3.

If the data from a query matches the canonical copy, the new row objects share that copy. If not, the new data becomes the canonical copy.

=item 4.

C<< $row->refresh >> always reads the database.

=item 5.

C<bare()> also skips the row cache, and returns hashrefs instead of row objects. Calling C<cache()> on the handle turns the cache back on. After C<bare()>, call C<row_class($class)> as well to get row objects again.

=item 6.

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

After a write with C<< read_back => 'off' >>, the row holds the values you gave, which the database may have changed (L<DBIx::QuickORM::Manual::ReadBack/STORED VALUES AND TRIGGERS>). The first time you read a missing field, a canonical row takes all its values from the database. If one of them is different, other row objects for that row cannot write until you call C<refresh()> on them.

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

The call reported is the last one that your code made into the ORM. In the block of C<txn()> that is the write itself, not the C<txn()> call.

=item 4.

C<debug> adds about 12 µs to a call that replaces the canonical copy of a row, such as C<update()> (L<DBIx::QuickORM::Manual::Optimizations/DEBUG>). Use it while chasing a stale row, or in development and tests.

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

=item * MariaDB 12.3: 111k on a hit, 25.3k on a miss, 46.9k with raw DBI

=item * MySQL 8.4: 111k, 17.6k, 28.6k

=item * PostgreSQL 18: 110k, 22.5k, 39.5k

=item * SQLite: 110k, 35.7k, 112k

=back

B<NOTES:>

=over 4

=item 1.

C<find()> sends no query if the row is still in the cache (L</HOW LONG ROWS STAY IN CACHE>) and the canonical copy has every field asked for.

=item 2.

C<one()> and C<only()> on a handle from C<follow_fk()> send no query for a cached row, if the link is the other table's full primary key and you called no modifier on the handle except C<row_class()> or C<data_only()>. With the same modifiers, reading rows through a NULL link sends no query either. Every other read of the handle sends a query. So does a handle that C<follow_fk()> on the ORM made from a hashref with a L<typed key|DBIx::QuickORM::Manual::Glossary/"typed key">.

=item 3.

A hit is 3.1x to 6.3x faster than a miss. On the server databases it is 2.4x to 3.9x faster than a raw DBI query. On SQLite the two are about even.

=item 4.

The rates come from the run that L<DBIx::QuickORM::Manual::Optimizations/"THE NUMBERS"> describes, at commit 25e2c1998 with the default lookup table. The processor ran at its base speed (turbo off), so the rates are lower than on a normal machine. Each rate is the median of three passes, each pass in a fresh process. Compare the ratios, not the rates.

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

=over 4

=item * If you read a row before a transaction, it is not canonical inside the transaction until you read it again.

=item * After a commit, the rows cached during the transaction stay in the cache.

=item * After a rollback, they are dropped from the cache. A row read or updated in the transaction cannot be written until you call C<refresh()> on it. A row inserted in the transaction cannot be written at all, so build a new row instead.

=back

See L<DBIx::QuickORM::Manual::Transactions/"CANONICAL ROWS ACROSS TRANSACTIONS">.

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
rolled-back row data (L<DBIx::QuickORM::LookupTable::Scoped>). It is within 10% of C<Unchecked> on reads.

=item * C<Unchecked>

C<Unchecked> has no safety net. The ORM keeps no cache and does not check whether a row is current, so a write from old
data goes through. Use it only for code that keeps its own rows current (L<DBIx::QuickORM::LookupTable::Unchecked>).

=back

B<NOTES:>

=over 4

=item 1.

C<Scoped> and C<Unchecked> are 1.08x to 1.18x faster on a C<find()> by key and 1.09x to 1.24x on a join. On writes of one row C<Scoped> is up to 1.16x faster and C<Unchecked> up to 1.27x (L<DBIx::QuickORM::Manual::Comparisons/"LOOKUP TABLES">).

=item 2.

Even C<Identity> is faster than DBIx::Class: 8.0x to 14x on a C<find()> by key, 6.7x to 7.3x on a join, and 1.4x to 2.8x on one-row writes with no read-back (L<DBIx::QuickORM::Manual::Comparisons/"LOOKUP TABLES">). Its checks catch writes from stale data, and a repeated C<find()> sends no query when the row is still in cache.

=item 3.

C<Scoped> and C<Unchecked> have no cache. With them, C<find()> always sends a query, whatever its C<cache> option, and C<new()> croaks if C<retain_cache> is true.

=item 4.

L<DBIx::QuickORM::Role::LookupTable> says how to write your own.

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
