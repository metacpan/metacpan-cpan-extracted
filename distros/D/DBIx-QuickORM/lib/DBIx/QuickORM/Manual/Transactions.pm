package DBIx::QuickORM::Manual::Transactions;
use strict;
use warnings;

our $VERSION = '0.000039';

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
and C<serializable>. Upper and lower case are both accepted. C<server> uses
the database's own default.

=over 4

=item * PostgreSQL - The ORM sends C<BEGIN ISOLATION LEVEL READ COMMITTED>. The server default is C<read committed>. C<read uncommitted> runs as C<read committed>.

=item * MySQL, MariaDB - The ORM sends C<SET TRANSACTION ISOLATION LEVEL READ COMMITTED>, then C<BEGIN>, in one call when multi-statements are on. The server default is C<repeatable read>.

=item * SQLite - The ORM sends C<BEGIN>. SQLite has no levels and is always serializable.

=item * DuckDB - The ORM sends C<BEGIN>. DuckDB has no levels and uses snapshot isolation.

=back

B<NOTES:>

=over 4

=item 1.

The C<isolation> argument to C<txn()> sets the level. If it is not given, the ORM's C<isolation> option is used (given to C<new()>, or set with C<override> in the DSL). The default is C<read committed>, or C<server> on SQLite and DuckDB, which have no levels.

=item 2.

The level is stated every time, so PostgreSQL and the MySQL family behave the same, whatever the server or session setting.

=item 3.

Only an outermost transaction takes a level. A savepoint runs at its transaction's level.

=item 4.

A retried block begins at the same level each time.

=item 5.

The ORM croaks if given a level that is not in the list above.

=item 6.

On SQLite and DuckDB, the ORM croaks if given any named level, C<read committed> included. Leave it out, or give C<server>.

=item 7.

If a MySQL or MariaDB server uses C<binlog_format=STATEMENT>, InnoDB refuses writes at C<read committed> or below. Use C<ROW> or C<MIXED>, or C<< isolation => 'repeatable read' >>.

=back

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

If a row was updated under C<< read_back => ['key_only'] >> in a transaction that rolls back, the row keeps only its key, and reading a field fetches the current value from the database.

=item 9.

A savepoint rollback restores the cache to its state before the savepoint. Row data that was read from the database or written inside the savepoint cannot be written until you call C<refresh()>. A row that came from the cache inside the savepoint is the copy of the enclosing transaction, and it stays writable. If a row was read again from the database inside the savepoint, its earlier cached copy is lost.

=item 10.

A rollback undoes the transaction's deletes (C<was_deleted()> is false again) and inserts (C<is_in_db()> is false again). A savepoint rollback undoes only the deletes and inserts made inside the savepoint.

=item 11.

When the commit or rollback statement itself fails, the outcome is unknown and the error says so. The ORM treats your row objects as if the transaction rolled back. Call C<refresh()> on them before trusting them.

=item 12.

If a row was inserted in the transaction and then re-read with changed data (not by C<update()> or C<refresh()>), C<is_in_db()> may still return true after the rollback. Writes to that row will still croak. Call C<refresh()> on it to find out whether it is in the database.

=item 13.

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
