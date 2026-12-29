package DBIx::QuickORM::Manual::Transactions;
use strict;
use warnings;

our $VERSION = '0.000041';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Manual::Transactions - Transactions, savepoints, isolation, retries, and row objects across transactions.

=head1 DESCRIPTION

This manual shows how to use transactions: the block and object forms, savepoints, isolation
levels, retries, and how a transaction affects row objects you already fetched.

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=head1 BLOCK FORM

=for highlighter language=perl

    $orm->txn(sub {
        my $ann = $orm->insert(users => {name => 'Ann'});
        $orm->insert(posts => {user_id => $ann->field('id'), title => 'Hello'});
    });    # commits when the block returns

    my $ok = eval {
        $orm->txn(sub {
            $orm->insert(users => {name => 'Bob'});
            die "no\n";    # rolls back, then rethrows
        });
        1;
    };

    my $count = $orm->txn(sub { $orm->handle('users')->count });    # what the block returns

    $orm->txn(sub {
        my $txn = shift;
        $orm->insert(users => {name => 'Cy'});
        $txn->rollback;    # or commit: the rest of the block runs outside the transaction
    });

=head1 OBJECT FORM

    my $txn = $orm->txn;
    $orm->insert(users => {name => 'Di'});
    $txn->commit;

    my $undo = $orm->txn;
    $orm->insert(users => {name => 'Eve'});
    $undo->rollback;

B<NOTES:>

=over 4

=item 1.

If a transaction object goes out of scope unfinished, the transaction rolls back with a warning saying where it was opened.

=back

=head1 SAVEPOINTS

If you open a transaction while a transaction is already open, the new
transaction is a savepoint.

    $orm->txn(sub {
        $orm->insert(users => {name => 'Fay'});
        eval {
            $orm->txn(sub {
                $orm->insert(users => {name => 'Gus'});
                die "undo Gus only\n";
            });
        };
        $orm->insert(users => {name => 'Hal'});
    });    # Fay and Hal are committed, Gus is not

    my $outer = $orm->txn;
    my $inner = $orm->txn;    # a savepoint
    $orm->insert(users => {name => 'Ian'});
    $inner->rollback;         # the innermost open transaction finishes first
    $outer->commit;           # without Ian

B<NOTES:>

=over 4

=item 1.

The ORM croaks if you finish C<$outer> while C<$inner> is still open.

=item 2.

DuckDB has no savepoints, so a nested transaction croaks there (L<DBIx::QuickORM::Manual::Dialects/TRANSACTIONS>).

=back

=head1 A FAILED STATEMENT

    $orm->insert(users => {name => 'Lu', email => 'lu@example.com'});

    $orm->txn(sub {
        my $dup = !eval {
            $orm->txn(sub { $orm->insert(users => {name => 'Lu2', email => 'lu@example.com'}) });
            1;
        };    # the failure rolls back only the savepoint
        $orm->insert(users => {name => 'Mo'});
    });    # Mo is committed

    my $ok = eval {
        $orm->txn(sub {
            $orm->insert(users => {name => 'Ned'});
            eval { $orm->insert(users => {name => 'Ned2', email => 'lu@example.com'}) };    # caught, but the transaction is failed
        });    # croaks: the commit rolls back instead, so Ned is gone too
        1;
    };

B<NOTES:>

=over 4

=item 1.

If a statement fails, its transaction is marked failed, even when your code catches the error.

=item 2.

In a failed transaction, you can only roll back. Any other statement croaks. If you commit, the transaction is rolled back and the commit croaks.

=item 3.

To recover, run the statement that may fail in a nested transaction. If it fails there, only the savepoint is marked failed, and rolling the savepoint back lets the outer transaction go on.

If rolling the savepoint back fails, the outer transaction is marked failed too. This happens on SQL Server after a deadlock or a snapshot update conflict, and on MySQL and MariaDB after a deadlock. These errors end the whole transaction, savepoint included.

=item 4.

C<find_or_insert()> runs its insert in a nested transaction for you.

=item 5.

On DuckDB (no savepoints) a failed transaction can only roll back.

=back

=head1 ISOLATION

    $orm->txn(sub { $orm->insert(users => {name => 'Kim'}) });    # read committed: the default

    my $total = $orm->txn(
        isolation => 'repeatable read',
        sub { $orm->handle('posts')->count },
    );

    my $strict = DBIx::QuickORM->new(
        connect   => sub { DBI->connect($dsn, $user, $pass, {RaiseError => 1}) },
        isolation => 'serializable',    # the default for this ORM
    );

    $orm->txn(
        isolation => 'server',    # a plain BEGIN
        sub { $orm->handle('users')->count },
    );

The levels are C<read uncommitted>, C<read committed>, C<repeatable read>,
C<serializable>, and C<snapshot>, which only SQL Server has. Upper and lower
case are both accepted. C<server> uses the session's level.

=over 4

=item * PostgreSQL - The ORM sends C<BEGIN ISOLATION LEVEL READ COMMITTED>. The server default is C<read committed>, unless C<default_transaction_isolation> changes it, so the ORM sets the session's level on connecting. C<read uncommitted> runs as C<read committed>.

=item * MySQL, MariaDB - The ORM sends C<SET TRANSACTION ISOLATION LEVEL READ COMMITTED>, then C<BEGIN>. The server default is C<repeatable read>, so the ORM sets the session's level on connecting.

=item * SQLite - The ORM sends C<BEGIN>. SQLite has no levels and is always serializable.

=item * DuckDB - The ORM sends C<BEGIN>. DuckDB has no levels and uses snapshot isolation.

=item * SQL Server - The level lasts for the session, which starts at C<read committed>. Before the driver opens the transaction, the ORM sends C<SET TRANSACTION ISOLATION LEVEL> only when the level differs from the session's. After a transaction at another level, it returns the session to the baseline. C<snapshot> needs C<ALLOW_SNAPSHOT_ISOLATION ON> for the database.

=item * Oracle - The driver opens the transaction, then the ORM sends C<SET TRANSACTION ISOLATION LEVEL READ COMMITTED>. Oracle has two levels, C<read committed> and C<serializable>. The server default is C<read committed>.

=item * Firebird - The driver opens the transaction. Firebird has no statement that sets the level, so the ORM sets it through the driver. A new session starts at C<snapshot>, so the ORM sets C<read committed> when it connects. It changes the level only before a transaction at another level, and returns the session to the baseline when the transaction ends. Firebird calls C<repeatable read> C<snapshot>, and C<serializable> C<snapshot table stability>. At C<serializable>, other transactions cannot write the tables that this transaction reads. Firebird has no C<read uncommitted>. Setting the level discards the handle's other transaction parameters, such as a lock timeout. To manage them yourself, use C<'server'> and give no level to C<txn()> (L<DBIx::QuickORM::Dialect::Firebird>).

=item * Exasol - The driver opens the transaction and the ORM sends nothing. Exasol has no levels, and every transaction is serializable.

=back

B<NOTES:>

=over 4

=item 1.

The C<isolation> argument to C<txn()> sets the level. If it is not given, the ORM's C<isolation> option is used (given to C<new()>, or set with C<override> in the DSL). The default is C<read committed>, or C<server> on SQLite, DuckDB, and Exasol, where the ORM cannot set a level.

=item 2.

The level is stated every time, so PostgreSQL and the MySQL family behave the same, whatever the server or session setting.

=item 3.

Only an outermost transaction takes a level. A savepoint runs at its transaction's level.

=item 4.

A retried block begins at the same level each time.

=item 5.

Each dialect knows its own levels (C<isolation_levels()> in L<DBIx::QuickORM::Dialect>). If you name a level the database does not have, the ORM croaks before anything is sent, and the message names the level and the database. For example, C<snapshot> croaks on any database but SQL Server. The ORM's C<isolation> option is checked on connecting.

=item 6.

On SQLite, DuckDB, and Exasol, the ORM croaks if given any named level, C<read committed> included. Leave it out, or give C<server>.

=item 7.

If a MySQL or MariaDB server uses C<binlog_format=STATEMENT>, InnoDB refuses writes at C<read committed> or below, outside transactions too. Use C<ROW> or C<MIXED>, or C<< isolation => 'repeatable read' >>.

=item 8.

On SQL Server, if you set a level through the database handle, such as C<< $dbh->do('SET TRANSACTION ISOLATION LEVEL SERIALIZABLE') >>, the ORM does not see it. A later transaction that asks for the level the ORM last set runs at your level instead, until a transaction at another level sets the level again. The likeliest case is a level set in the C<connect> callback, which transactions at the default level then inherit.

=back

=head2 The session's level

Statements outside a transaction run at the session's level, and the ORM sets
that too. The baseline is the ORM's C<isolation> option, or C<read committed>
when it is not given. On connecting, the ORM sets the session to the baseline
when the session may start at another level, along with the session's other
settings. By default only the MySQL family and PostgreSQL need this, because
their servers choose the level a session starts at (C<transaction_isolation>
and C<default_transaction_isolation>). InnoDB starts sessions at
C<repeatable read>. At that level, a locking write outside a transaction also
locks the ranges between index records (next-key locks). At C<read committed>
it does not.

    my $plain = DBIx::QuickORM->new(
        connect   => sub { DBI->connect($dsn, $user, $pass, {RaiseError => 1}) },
        isolation => 'server',    # the ORM leaves the session's level alone
    );

The ORM-wide C<< isolation => 'server' >> leaves the session at the level it
starts at, and sets nothing on connecting.

=head1 RETRY

    use DBIx::QuickORM::Value qw/sql/;

    my $post_id = $orm->handle('posts')->only->field('id');

    $orm->txn(
        isolation => 'serializable',    # a conflicting write is a serialization failure
        retry     => 3,                 # then the block runs again, up to 3 more times
        sub {
            my $post = $orm->find(posts => $post_id);
            $post->update({views => $post->field('views') + 1});
        },
    );

    # better: the database does the arithmetic, so concurrent increments all count
    my $post = $orm->find(posts => $post_id);
    $post->update({views => sql('views + 1')});

B<NOTES:>

=over 4

=item 1.

Only an outermost transaction can retry. The block must be safe to run again.

=item 2.

The last failure is rethrown. L<DBIx::QuickORM::Manual::Errors> lists which errors retry.

=item 3.

At C<read committed>, a read followed by a write does not fail. The second writer silently overwrites the first.

=item 4.

To avoid lost updates without retrying, use C<sql()> (L<DBIx::QuickORM::Manual::Values>) or C<cas_update()> (L</"WRITING A ROW THAT YOU READ BEFORE THE TRANSACTION STARTED">).

=back

=head1 CANONICAL ROWS ACROSS TRANSACTIONS

C<< $row->is_canon >> returns true when the row object holds the ORM's
canonical copy of its data (L<DBIx::QuickORM::Manual::Glossary/"canonical copy">, L<DBIx::QuickORM::Manual::Caching>).

    my $post = $orm->find(posts => $post_id);    # canonical

    my ($before, $inside);
    $orm->txn(sub {
        $before = $post->is_canon;               # false: read before the transaction
        my $same = $orm->find(posts => $post_id);    # same data, so $post's copy is reused
        $inside = $post->is_canon;                   # true
    });
    my $after = $post->is_canon;    # true: the commit kept it

    my $gone;
    $orm->txn(sub {
        my $txn = shift;
        my $tmp = $orm->insert(users => {name => 'Jo'});
        $txn->rollback;
        $gone = $tmp->is_canon;    # false: the rollback removed the transaction's rows from the cache
    });

    my $stale;
    $orm->txn(sub {
        my $post = $orm->find(posts => $post_id);
        eval {
            $orm->txn(sub { $post->update({views => 99}); die "undo\n" });
        };
        $stale = $post->is_canon;    # false: the savepoint's data was rolled back
        $post->refresh;              # back to the earlier views
    });

B<NOTES:>

=over 4

=item 1.

After a commit, the rows read or written in the transaction stay in the cache. They are dropped once your code no longer holds them, unless C<retain_cache> is on. Rows deleted in the transaction are not cached. After a rollback, every row read or written in the transaction is removed from the cache.

=item 2.

Once the transaction ends, a row object you fetched before it is canonical again if the transaction did not write, delete, clear, or read that row.

=item 3.

After the transaction ends, a row object you fetched before it may no longer be the cached copy, if the transaction wrote, deleted, cleared, or read that row again. Call C<refresh()> on it before you write with it.

=item 4.

After a bulk C<update()> or C<delete()> on a table, row objects you fetched from that table before the transaction are no longer canonical.

=item 5.

A row inserted in a transaction that rolls back keeps the values it holds, and they can be read. Reading any other field will croak, and so will C<insert()> and every write. Build a new row to insert it again.

=item 6.

After a rollback, a row object that was read or written in the transaction cannot be written until you call C<refresh()>. Until then it still shows the values it held when the transaction rolled back.

=item 7.

If C<refresh()> on a row object from a rolled-back transaction croaks because the database no longer has the row, the row object stays unusable. C<insert()>, C<modify()>, every write, and reading a field it does not already have will croak. Build a new row object to insert the row again.

=item 8.

A savepoint rollback restores the cache to its state before the savepoint. Row data that was read from the database or written inside the savepoint cannot be written until you call C<refresh()>. A row that came from the cache inside the savepoint is the copy of the enclosing transaction, and it stays writable. If a row was read again from the database inside the savepoint, its earlier cached copy is lost.

=item 9.

A rollback undoes the transaction's deletes (C<was_deleted()> is false again) and inserts (C<is_in_db()> is false again). A savepoint rollback undoes only the deletes and inserts made inside the savepoint.

=item 10.

When the commit or rollback statement itself fails, the outcome is unknown and the error says so. The ORM treats your row objects as if the transaction rolled back. Call C<refresh()> on them before trusting them.

=item 11.

If a row was inserted in the transaction and then re-read with changed data (not by C<update()> or C<refresh()>), C<is_in_db()> may still return true after the rollback. Writes to that row will still croak. Call C<refresh()> on it to find out whether it is in the database.

=item 12.

With C<< lookup => 'Unchecked' >>, rows read or updated in a transaction that rolls back can still be written. The ORM does not stop you from writing stale values. Writes will still croak for rows inserted by that transaction.

=back

=head1 WRITING A ROW THAT YOU READ BEFORE THE TRANSACTION STARTED

    my $post = $orm->find(posts => $post_id);

    $orm->txn(sub {
        my $ok = eval { $post->update({views => 5}); 1 };    # croaks: $post is not canonical here

        $post->cas_update({views => 5}) or die "Changed elsewhere\n";    # writes only if views still matches the value last fetched into $post
    });

    $orm->txn(sub {
        $post->refresh;                 # canonical again
        $post->update({views => 6});
    });

B<NOTES:>

=over 4

=item 1.

Inside a transaction, C<update()> and C<delete()> require a canonical row, even when the ORM was built with C<< enforce_canon => 0 >>. To skip the check for one call, pass C<< enforce_canon => 0 >> to that call (L<DBIx::QuickORM::Manual::Caching/ENFORCE_CANON>).

=item 2.

C<cas_update()> never makes this check. It compares the fields it changes (or the fields named in C<cas>) with the database instead.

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
