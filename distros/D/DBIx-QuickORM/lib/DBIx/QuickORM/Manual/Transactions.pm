package DBIx::QuickORM::Manual::Transactions;
use strict;
use warnings;

our $VERSION = '0.000042';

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

DuckDB and Exasol have no savepoints, so nesting a transaction croaks there (L<DBIx::QuickORM::Manual::Dialects/TRANSACTIONS>).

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

DuckDB and Exasol have no savepoints, so a transaction cannot recover from a failed statement there. Roll it back and start again.

=back

=head1 ISOLATION

On PostgreSQL, MySQL, MariaDB, Oracle, SQL Server, and Firebird, every
transaction runs at C<read committed> unless you choose another level. So does
every statement outside a transaction. On SQLite, DuckDB, and Exasol, and with
the Generic dialect, you cannot choose a level. SQLite and Exasol transactions
are serializable, and DuckDB uses snapshot isolation.

    $orm->txn(sub { $orm->insert(users => {name => 'Kim'}) });    # read committed: the default

    my $total = $orm->txn(
        isolation => 'repeatable read',
        sub { $orm->handle('posts')->count },
    );

    my $strict = DBIx::QuickORM->new(
        connect   => sub { DBI->connect($dsn, $user, $pass, {RaiseError => 1}) },
        isolation => 'serializable',    # the default for this ORM
    );

The levels are C<read uncommitted>, C<read committed>, C<repeatable read>,
C<serializable>, and C<snapshot>. Upper and lower case are both accepted. The
ORM uses the first of these that is set:

=over 4

=item 1.

The C<isolation> argument of C<txn()>.

=item 2.

The ORM's C<isolation> option, given to C<new()>, or set with C<override> in the DSL.

=item 3.

C<read committed>, or C<server> on SQLite, DuckDB, and Exasol, and with the Generic dialect.

=back

C<server> is not a level. In C<txn()> it starts the transaction at the
session's level. In C<new()> it tells the ORM not to set the session's level.
Every database accepts C<server>, so code for several databases can use it.

    $orm->txn(
        isolation => 'server',    # a plain BEGIN
        sub { $orm->handle('users')->count },
    );

    my $plain = DBIx::QuickORM->new(
        connect   => sub { DBI->connect($dsn, $user, $pass, {RaiseError => 1}) },
        isolation => 'server',    # the ORM leaves the session's level alone
    );

These databases differ from the others:

=over 4

=item * PostgreSQL - C<read uncommitted> runs as C<read committed>.

=item * MySQL, MariaDB - The server starts a session at C<repeatable read>, unless it is configured otherwise. The ORM sets it to C<read committed>. If the server uses C<binlog_format=STATEMENT>, InnoDB refuses writes at C<read committed> or below, outside transactions too. Use C<ROW> or C<MIXED> on the server, or C<< isolation => 'repeatable read' >>.

=item * SQL Server - It is the only database with C<snapshot>. The database needs C<ALLOW_SNAPSHOT_ISOLATION ON> for it.

=item * Oracle - It has only C<read committed> and C<serializable>.

=item * Firebird - It has no C<read uncommitted>. At C<serializable>, other transactions cannot write the tables that this transaction reads. Setting a level discards the handle's other transaction parameters, such as a lock timeout. L<DBIx::QuickORM::Dialect::Firebird/"LOCK TIMEOUT AND OTHER TRANSACTION PARAMETERS"> shows how to keep them.

=back

L<DBIx::QuickORM::Manual::Dialects/Isolation level> lists the statements that
the ORM sends to set the level.

B<NOTES:>

=over 4

=item 1.

Only an outermost transaction takes a level. A savepoint runs at its transaction's level.

=item 2.

A retried block begins at the same level each time.

=item 3.

If you name a level that the database does not have, the ORM croaks before it sends anything. On SQLite, DuckDB, and Exasol, and with the Generic dialect, that is every level, C<read committed> included. The ORM's C<isolation> option is checked on connecting. C<isolation_levels()> in L<DBIx::QuickORM::Dialect> returns the levels of a dialect.

=item 4.

The default level of the server does not matter, because the ORM sets the session's level when it connects, unless its C<isolation> is C<server>. For example, C<default_transaction_isolation> on PostgreSQL does not change the level of your transactions.

=item 5.

Do not change the session's level yourself. On MySQL, MariaDB, SQL Server, and Firebird the ORM does not see the change, so later transactions can run at your level instead of the ORM's. On SQL Server this also happens with a level that your C<connect> sub sets. On MySQL and MariaDB it lasts until the ORM connects again, and a level named in the C<txn()> call still applies.

=item 6.

On MySQL and MariaDB, a write outside a transaction at C<repeatable read> also locks the ranges between index records (next-key locks). At C<read committed> it does not.

=back

=head1 RETRY

    use DBIx::QuickORM::Value qw/sql/;

    my $post_id = $orm->handle('posts')->one->field('id');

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

If the last try fails too, C<txn()> throws its error. L<DBIx::QuickORM::Manual::Errors> lists the errors that make the block run again. On SQL Server, they are recognized only if the login's language is English (L<DBIx::QuickORM::Manual::Dialects>).

=item 3.

At C<read committed>, a read followed by a write does not fail. The second writer silently overwrites the first.

=item 4.

To avoid lost updates without retrying, use C<sql()> (L<DBIx::QuickORM::Manual::Values>) or C<cas_update()> (L</"WRITING A ROW THAT YOU READ BEFORE THE TRANSACTION STARTED">).

=back

=head1 WRITING A ROW THAT YOU READ BEFORE THE TRANSACTION STARTED

A row object that you read before a transaction cannot be written inside it,
because the row may have changed in the meantime. Call C<refresh()> on it first,
or use C<cas_update()>.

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

After a commit, you can write your row objects, including those from before the
transaction. Call C<refresh()> on a row object first if one of these happened
during the transaction:

=over 4

=item * The row was written, but not through this row object.

=item * A query read newer data for the row, or fewer fields than this row object has.

=item * A bulk write ran on the table, such as C<update()> or C<delete()> on a handle, or an C<upsert_many()> that returns no rows.

=item * C<clear_cache()> removed the row from the cache.

=back

After a rollback:

=over 4

=item * You can write a row object from before the transaction if the transaction did not touch its row.

=item * Call C<refresh()> first on a row object whose row the transaction read, updated, or deleted. The same applies to the four cases above. Until then, the row object shows the values it held when the transaction rolled back.

=item * You cannot write a row object that the transaction inserted. You can still read the values that it holds, but reading any other field croaks. Build a new row to insert it again.

=back

If you are not sure, call C<refresh()>. It croaks if the row is not in the
database.

B<NOTES:>

=over 4

=item 1.

After a commit, the rows read or written in the transaction stay in the cache. They are dropped once your code no longer holds them, unless C<retain_cache> is on. Rows deleted in the transaction are not cached. After a rollback, every row read or written in the transaction is removed from the cache.

=item 2.

If C<refresh()> on a row object from a rolled-back transaction croaks because the database no longer has the row, the row object stays unusable. C<insert()>, C<modify()>, every write, and reading a field it does not already have will croak. Build a new row object to insert the row again.

=item 3.

A savepoint rollback restores the cache to its state before the savepoint. Row data that was read from the database or written inside the savepoint cannot be written until you call C<refresh()>. A row that came from the cache inside the savepoint is the copy of the enclosing transaction, and it stays writable. If a row was read again from the database inside the savepoint, its earlier cached copy is lost.

=item 4.

A rollback undoes the transaction's deletes (C<was_deleted()> is false again) and inserts (C<is_in_db()> is false again). A savepoint rollback undoes only the deletes and inserts made inside the savepoint.

=item 5.

When the commit or rollback statement itself fails, the outcome is unknown and the error says so. The ORM treats your row objects as if the transaction rolled back. Call C<refresh()> on them before trusting them.

=item 6.

If a row was inserted in the transaction and then re-read with changed data (not by C<update()> or C<refresh()>), C<is_in_db()> may still return true after the rollback. Writes to that row will still croak. Call C<refresh()> on it to find out whether it is in the database.

=item 7.

With C<< lookup => 'Unchecked' >>, rows read or updated in a transaction that rolls back can still be written. The ORM does not stop you from writing stale values. Writes will still croak for rows inserted by that transaction.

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
