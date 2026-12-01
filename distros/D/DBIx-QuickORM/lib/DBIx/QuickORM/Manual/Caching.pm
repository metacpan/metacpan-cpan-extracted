package DBIx::QuickORM::Manual::Caching;
use strict;
use warnings;

our $VERSION = '0.000033';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Manual::Caching - The ORM's one canonical copy of each row, by
example.

=head1 DESCRIPTION

The ORM caches one copy of the data of each row it has read or written, per
table and primary key: the I<canonical> copy (the code calls it I<canon>). A
row is canonical when its data is that copy. That does not mean it matches
the database right now. Two reads of one row can share it, and a write
through a row object needs it. C<< $row->is_canon >> asks whether a row
object is canonical.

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

=head1 ONE COPY PER ROW

=for highlighter language=perl

    my $one = $orm->find(users => $id);
    my $two = $orm->handle('users')->where({id => $id})->only;

    # true: the same hash, so two objects share one copy of the data
    my $shared = $one->row_data == $two->row_data;

    $one->update({name => 'Ann B'});
    my $stale = $two->is_canon;         # false: $one's write replaced the canonical copy
    my $name  = $two->field('name');    # 'Ann': $two still holds the data it read

    # croaks: $two is not canonical
    my $ok = eval { $two->update({email => 'b@example.com'}); 1 };

    $two->refresh;    # reads the database: $two is canonical again
    $two->update({email => 'b@example.com'});

Refusing the write is the point: C<$one> changed the row, so C<$two> is stale
even for a write to another field, and a write decided on stale data is the
bug this catches. C<cas_update> writes a stale row safely by comparing with
the database (L<DBIx::QuickORM::Manual::Transactions>).

=head1 ENFORCE_CANON

    # write by primary key alone, whatever the ORM holds
    $two->update({email => 'c@example.com'}, enforce_canon => 0);

    my $lax = DBIx::QuickORM->new(
        credentials => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
        enforce_canon => 0,    # for every write outside a transaction
    );

Inside a transaction every C<update> and C<delete> checks, whatever the
ORM-wide C<enforce_canon> says, unless the call itself passes
C<< enforce_canon => 0 >>.

=head1 READS FROM THE CANONICAL COPY

    my $ann   = $orm->find(users => $id);
    my $again = $orm->find(users => $id);    # no query: the canonical copy has every field asked for

    my $fresh = $orm->find(
        users => $id,
        cache => 0,    # reads the database (same data, so the canonical copy stays)
    );

When another process has changed the row:

    my $changed = $orm->find(
        users => $id,
        cache => 0,    # new data: this becomes the canonical copy
    );

    my $old = $ann->is_canon;    # false
    $ann->refresh;               # true again

C<find> and C<refresh_row> return the canonical copy when it has every field
asked for. C<where> only builds a handle: its first read runs the query, and
later reads and every C<iter> reuse its rows until C<clear>. A query's rows
keep the canonical copy when the data matches and they hold every field it
holds, and replace it otherwise (L</"FIELDS LEFT OUT OF A SELECT">).

C<< $row->refresh >> always reads the database.

A C<no_cache> handle's queries skip the row cache: their rows are not
canonical, and the row cache does not change. C<cache> undoes it on a handle.
C<bare> is C<no_cache> with hashrefs for rows.

    my $apart = $orm->handle('users')->no_cache;
    my @rows  = $apart->all;    # not canonical, and the row cache does not change

    # find is a CRUD operation and reads the canonical copy first, but cache => 0 forces a read
    my $read = $apart->find($id, cache => 0);

=head1 FIELDS LEFT OUT OF A SELECT

C<omit>, C<default_fields>, C<auto_omit>, and a handle's C<fields> leave
fields out of a select. A row fetches a missing field the first time it reads
it, with one query (so in a loop, select the fields up front). Where the
database has C<RETURNING>, a write reads back the default fields, the fields
written, and for an update the fields the row held. C<refresh> reads the
fields the row holds too.

A read that lacks a field the canonical copy holds cannot vouch for that
field, so its data replaces the canonical copy:

    my $full = $orm->find(users => $id);                                             # every field
    my $slim = $orm->handle('users')->fields(['name'])->where({id => $id})->only;    # the same row, fewer fields

    my $canon = $full->is_canon;    # false: $slim's read replaced the canonical copy

    # true: the write croaks, and $@ says the row data is no longer canonical
    my $refused = !eval { $full->update({name => 'Ann F'}); 1 };

    $full->refresh;    # canonical again, prefs included
    $full->update({name => 'Ann F'});

C<$full> keeps the fields it read, but the row was fetched again elsewhere, so
its data may be stale. C<cas_update> writes it safely without a refresh.

With C<auto_omit>, C<omit>, or C<default_fields> this is common. A row
holding an omitted field, because a write read it back or the row read it,
stops being canonical when a default listing reads the same row again. Insert
a row with its JSON, list the table, then update that row, and the update
croaks. The same happens to a row that read its JSON before the listing.
Refresh the row, write it with C<cas_update>, or give the listing a
C<fields> naming every field the row holds (C<fields> replaces the default
fields). Without omitted fields it takes two reads of one row with different
C<fields>.

C<cas_update> croaks on a field the row does not hold: read an omitted field
first, or select it with C<fields>, to compare it.

=head1 WHY A ROW IS NOT CANONICAL

A row's C<canon_status> (or the ORM's) says why its data is not the canonical
copy, without writing. Build the ORM with C<< debug => 1 >> and it also names
the call that made it so:

    my $orm = DBIx::QuickORM->new(
        credentials => \%credentials,
        debug       => 1,    # record which call makes a row stale
    );

    my $full = $orm->find(users => $id);
    my $slim = $orm->handle('users')->fields(['name'])->where({id => $id})->only;

    my $why = $full->canon_status;
    # {cause => 'replaced', by => ['main', 'app.pl', 7, 'DBIx::QuickORM::Handle::only']}

    eval { $full->update({name => 'Ann F'}) };
    # $@: The row data for 'users' is no longer canonical: the row was fetched or
    # written again elsewhere in the code, leaving this copy stale. Last replaced by
    # DBIx::QuickORM::Handle::only call in app.pl at line 7. Refresh the row ...

It is undef for a canonical row. The causes are C<replaced>,
C<cache_cleared>, C<txn>, C<deleted>, C<not_in_db>, and C<not_cached>
(L<DBIx::QuickORM/"The row cache"> lists what each means). The croak for
writing such a row names the same cause and call, as above.

The call is the outermost public method that made the change: a row's
C<refresh> rather than the C<refresh_row> it calls. It is left out when it is
not known, such as for a row whose missing field was fetched through
C<field>, or a whole table cleared (given then as the last clear).

Without C<debug> no call is recorded. C<canon_status> gives the cause it can
work out when asked (C<< {cause => 'replaced'} >> above, though a copy that was
never canonical looks the same), and the croak says to construct the ORM with
C<< debug => 1 >> to record the call.

=head2 What debug costs

Recording means one more step on every call that may write or replace row
data: noting the caller, and a note on each row that stops being canonical.
Measured on one machine (CPU time per operation, local servers), it adds:

=over 4

=item *

about 1.3 to 5 µs to a single-row update (MariaDB 28.6 to 30 µs, PostgreSQL
32.5 to 35, SQLite 42.6 to 46 or 48), and 0.6 to 3 µs to an insert

=item *

about 1 µs to a C<find>, and to a handle's first read (once per query)

=item *

nothing per row to a fetch of many rows, unless a row it reads replaces a
copy already held

=back

So a loop of single-row writes runs 3% to 12% slower. A web request that
makes 20 queries adds 20 to 80 µs: 0.3% to 1.3% of the queries' time when
each takes 300 µs on the network, and less of a request that also renders a
page or calls other services. Turn it on while chasing a stale row, or
for a whole development or test run. Leave it off for loops of many small
writes where every microsecond counts.

=head1 HOW LONG ROWS ARE HELD

By default a copy is held only while your code holds a row object (or its
data) for it. C<< retain_cache => 1 >> holds every copy until C<clear_cache>.
Inside a transaction every copy is held until the transaction ends.

C<refresh_row> takes the key in any form (L<DBIx::QuickORM::Manual::Keys>).
With C<< db => 0 >> it asks the row cache only, without querying
the database, so it shows whether a copy is held:

    # the row object is gone at once
    my $tmp_id = $orm->insert(users => {name => 'Tmp'})->field('id');
    my $held   = $orm->refresh_row(
        users => {id => $tmp_id},
        db    => 0,    # undef: nothing holds the row any more
    );

    my $keeper = DBIx::QuickORM->new(
        credentials => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
        retain_cache => 1,
    );

    my $kept_id = $keeper->insert(users => {name => 'Kept'})->field('id');
    my $kept    = $keeper->refresh_row(
        users => {id => $kept_id},
        db    => 0,    # the row: held until clear_cache
    );

=head1 CLEAR_CACHE

    # one row: a hashref, arrayref, row, or single value, as find takes it
    $orm->clear_cache(users => $id);
    $orm->clear_cache('users');      # one table
    $orm->clear_cache;               # everything
    my $current = $ann->is_canon;    # false: refresh makes it canonical again

    my $post = $orm->find(posts => $post_id);

    # a bulk update or delete drops the canonical copies of its table's rows
    $orm->handle('posts')->where({views => 0})->update({views => 1});
    my $dropped = $post->is_canon;    # false

    # mark_deleted: the held rows it deleted also say so
    my $temp = $orm->insert(posts => {
        user_id => $ann->field('id'),
        title   => 'Temp',
    });
    $orm->handle('posts')->where({title => 'Temp'})->delete(mark_deleted => 1);
    my $deleted = $temp->was_deleted;    # true

=head1 TRANSACTIONS

A row read before a transaction is not canonical inside it until it is read
again. A commit keeps what the transaction held, and a rollback forgets it.
L<DBIx::QuickORM::Manual::Transactions/"THE ROWS YOU HOLD"> shows each case.

=head1 TYPED KEYS

A typed primary key finds the canonical copy in any form:
L<DBIx::QuickORM::Manual::Keys/"TYPED KEYS">.

=head1 PICKING A LOOKUP TABLE

Everything above is the default lookup table, C<Identity>. You can use the
C<lookup> argument on the ORM to pick another:

    my $plain = DBIx::QuickORM->new(credentials => \%credentials, lookup => 'Scoped');
    my $one   = $plain->find(users => $id);
    my $two   = $plain->find(users => $id);    # new row data: nothing is cached
    my $both  = $one->is_canon && $two->is_canon;    # true outside a transaction

=over 4

=item C<Identity>

One canonical copy per row, cached, as this page describes.

=item C<Scoped>

No cache, and every copy of a row is canonical, as in L<DBIx::Class>. It keeps
one protection: row data from outside a transaction cannot write in it, and
row data from one that rolled back cannot write anywhere. Outside a
transaction nothing is checked, so a stale copy writes freely
(L<DBIx::QuickORM::LookupTable::Scoped/Risks>).

=item C<Unchecked>

No cache and no checks at all: keeping rows current is up to you. Whether a
row is in the database still applies
(L<DBIx::QuickORM::LookupTable::Unchecked>).

=back

Without a cache, C<cache> options always miss and C<retain_cache> croaks.
L<DBIx::QuickORM::Role::LookupTable> says how to write your own.

=head1 WHEN TO CARE

=over 4

=item *

Read a row, use it, drop it: never.

=item *

Keep a row object while other code writes the row, or across a transaction:
C<refresh> before writing it, or write it with C<cas_update>.

=item *

Several processes: each has its own copies. For a write that depends on what
was read, use C<cas_update> with C<< cas => [...] >> naming the fields it
depends on. A transaction alone does not stop another writer at the default
isolation level (L<DBIx::QuickORM::Manual::Transactions/ISOLATION>).

=item *

Reading many rows you do not write: skip the row cache with C<no_cache> or
C<bare> (L<DBIx::QuickORM::Manual::Optimizations/READING MANY ROWS>).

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
