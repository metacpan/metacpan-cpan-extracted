package DBIx::QuickORM::Manual::Transactions;
use strict;
use warnings;

our $VERSION = '0.000035';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Manual::Transactions - Transactions, savepoints, isolation, retries, and the rows you hold.

=head1 DESCRIPTION

This manual shows how to use transactions: the block and object forms, savepoints, isolation
levels, retries, and what happens to the rows you hold.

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

A transaction opened inside another is a savepoint.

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

In a failed transaction, every statement except the rollback croaks. A commit rolls back and then croaks.

=item 3.

To recover, run what may fail in a nested transaction. If it fails there, only the savepoint is marked failed, and rolling the savepoint back lets the outer transaction go on.

=item 4.

C<find_or_insert()> does this for you.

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
and C<serializable> (in any case), or C<server> for the database's own
default.

=over 4

=item * PostgreSQL - The ORM sends C<BEGIN ISOLATION LEVEL READ COMMITTED>. The server default is C<read committed>. C<read uncommitted> runs as C<read committed>.

=item * MySQL, MariaDB - The ORM sends C<SET TRANSACTION ISOLATION LEVEL READ COMMITTED>, then C<BEGIN>. The server default is C<repeatable read>.

=item * SQLite - The ORM sends C<BEGIN>. SQLite has no levels and is always serializable.

=item * DuckDB - The ORM sends C<BEGIN>. DuckDB has no levels and uses snapshot isolation.

=back

B<NOTES:>

=over 4

=item 1.

The level comes from the C<txn()> call. If that call gives none, it comes from the C<isolation> option of the ORM (given to C<new()>, or with C<override> in the DSL). If neither gives one, the level is C<read committed>.

=item 2.

The level is stated every time, so PostgreSQL and the MySQL family behave the same, whatever the server or session setting.

=item 3.

Only an outermost transaction takes a level. A savepoint runs at its transaction's level.

=item 4.

A retried block begins at the same level each time.

=item 5.

The ORM croaks if given any other level.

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

C<< $row->is_canon >> says whether a row holds the ORM's canonical copy of
its data (L<DBIx::QuickORM::Manual::Caching>).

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
        $gone = $tmp->is_canon;    # false: a rollback forgets what the transaction held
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

A commit keeps what the transaction read, wrote, and deleted in the cache, held weakly unless C<retain_cache> is on. A rollback forgets it.

=item 2.

Rows from before that the transaction did not touch are canonical again once it ends.

=item 3.

If the transaction wrote, deleted, or cleared a row, or re-read it with changed data, the row's copy from before is lost, even after a rollback.

=item 4.

A bulk C<update()> or C<delete()> drops every copy of its table's rows from before the transaction.

=item 5.

After a rollback, call C<refresh()> on each row the transaction updated, and insert again each row it inserted.

=item 6.

Where C<UPDATE> returns rows (PostgreSQL, SQLite), a rolled-back update leaves the written values in the row until you call C<refresh()>.

=item 7.

On MySQL and MariaDB the row keeps only its key, and reading a field fetches the current value.

=item 8.

A savepoint rollback restores the cache from before the savepoint. A row object that took the savepoint's data is not canonical. Call C<refresh()> on it.

=item 9.

A rollback undoes the transaction's deletes (C<was_deleted()> is false again) and inserts (C<is_in_db()> is false again). A savepoint rollback undoes only its own.

=item 10.

When the commit or rollback statement itself fails, the outcome is unknown and the error says so. The ORM sets row state as if the transaction rolled back. Re-read the rows before trusting them.

=item 11.

If a row was inserted in the transaction and then re-read with changed data (not by C<update()> or C<refresh()>), C<is_in_db()> may still return true after the rollback. Call C<refresh()> on it to check.

=back

=head1 WRITING A ROW THAT YOU READ BEFORE THE TRANSACTION STARTED

    my $post = $orm->find(posts => $post_id);

    $orm->txn(sub {
        my $ok = eval { $post->update({views => 5}); 1 };    # croaks: $post is not canonical here

        $post->cas_update({views => 5}) or die "Changed elsewhere\n";    # only if views is still what $post read
    });

    $orm->txn(sub {
        $post->refresh;                 # canonical again
        $post->update({views => 6});
    });

B<NOTES:>

=over 4

=item 1.

Inside a transaction, C<update()> and C<delete()> require a canonical row, whatever the C<enforce_canon> setting is. Pass C<< enforce_canon => 0 >> to skip the check (L<DBIx::QuickORM::Manual::Caching/ENFORCE_CANON>).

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
