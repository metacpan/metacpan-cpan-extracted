package DBIx::QuickORM::Manual::Background;
use strict;
use warnings;

our $VERSION = '0.000042';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Manual::Background - Background queries (async, aside, and forked), lost connections, and processes that fork.

=head1 DESCRIPTION

C<async()>, C<aside()>, and C<forked()> make a handle's query run in the
background, while your code goes on.

This page also shows how to connect again after the connection to the database
is lost (L</LOST CONNECTIONS>), and how to use the ORM in a process that forks
(L</FORKING YOUR OWN PROCESS>).

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=head1 CHOOSING A MODE

=over 4

=item * C<async()> - Use it when your code has other work to do that needs no database. The query runs on the ORM's own connection, which cannot run another query at the same time. Inside a transaction, the query sees the transaction's writes.

=item * C<aside()> - Use it when your code sends other queries in the meantime. The query runs on a second connection, which the ORM opens for it. It sees only committed rows.

=item * C<forked()> - Use it in place of C<aside()> on a database that has no async queries, such as SQLite. The query runs in a child process, on a connection of its own. It sees only committed rows.

=back

C<async()> and C<aside()> currently work on PostgreSQL, MySQL, and MariaDB.
Other dialects may add support later. C<forked()> works on every database
except DuckDB and in-memory SQLite, which allow no second connection.

C<aside()> and C<forked()> need that second connection, so they croak in these
cases too:

=over 4

=item * The handle reads a temporary table or view, which exists only on the connection that made it.

=item * The ORM was given a C<dbh>, so it cannot open a second connection.

=item * A transaction is open, unless the handle has C<no_cache()>, C<bare()>, or C<replica()> (L</TRANSACTIONS>).

=back

=head1 ASYNC

=for highlighter language=perl

    my $it = $orm->handle('posts')->order_by('id')->async->iter;    # starts the query, returns at once

    do_something_else() until $it->ready;    # polls

    my @posts = $it->all;

    my $pending = $orm->handle('posts')->async->iter;

    my $count = eval { $orm->handle('users')->count };    # croaks because the connection is busy

    my @rows = $pending->all;    # once the rows are collected, the connection is free again

B<NOTES:>

=over 4

=item 1.

In all three modes the first read starts the query, and reading the rows waits for them.

=item 2.

An C<async()> query runs on the ORM's own connection. Any other query on that connection croaks until C<ready()> returns true or you read a row.

=item 3.

While the query is pending, C<find()> still works if the row is in the row cache (L<DBIx::QuickORM::Manual::Caching>).

=item 4.

If you drop the handle and its iterators before collecting the rows, the ORM gives the query up. PostgreSQL cancels it, and MySQL and MariaDB wait for it and discard the rows. On PostgreSQL, giving the query up aborts an open transaction.

=back

=head1 ASIDE

C<aside()> is an async query run on a second connection, which the ORM opens
for it. The ORM's own connection stays free for other queries meanwhile, and
the second connection closes once the rows are read.

    my $aside = $orm->handle('posts')->aside->iter;    # on a second connection
    my $count = $orm->handle('users')->count;          # the ORM's connection is free meanwhile
    my @posts = $aside->all;                           # the second connection closes

=head1 FORKED

C<forked()> runs the query in a child process, on the child's own connection.
The parent keeps working, and reading the rows waits for the child to send
them. It needs no async support from the driver, so it works on more
databases than C<async()> and C<aside()>.

    my $forked = $orm->handle('posts')->forked->iter;    # in a child process, on its own connection
    my $count  = $orm->handle('users')->count;
    my @posts  = $forked->all;                           # the child sent the rows and exited

If the child fails, reading the rows throws its error as
C<The forked query failed: ...>.

We recommend that you install L<Atomic::Pipe::XS>. The child sends its rows
through L<Atomic::Pipe>, which then uses the faster XS code by itself. Expect
a small gain at most, because the query, the fork, and copying the rows take
most of the time.

=head1 ONE QUERY PER HANDLE

    my $h = $orm->handle('users')->async;
    do_something_else() until $h->ready;    # the first read starts the query
    my @users = $h->all;                    # that query's rows

    my $it = $h->iter;    # a new iterator over the same query
    $h->clear;            # the next read starts a new query

B<NOTES:>

=over 4

=item 1.

A handle sends its query once. Its reads and iterators share the result, each iterator with its own position. If you call C<one()> or C<only()> before any other read, it sends its own query, limited to the rows it needs. The handle then sends the full query on its next read.

=item 2.

If you start a second query on an C<async()> handle while its first query is pending, the call croaks.

=back

=head1 TRANSACTIONS

    # start aside and forked queries before the transaction, and read them after it
    my $posts = $orm->handle('posts')->aside->iter;

    $orm->txn(sub {
        $orm->insert(users => {name => 'Zoe'});

        # async runs on the transaction's connection, and sees its writes
        my @mine = $orm->handle('posts')->async->iter->all;
    });

    my @later = $posts->all;

    # aside croaks inside a transaction
    my $ok = eval {
        $orm->txn(sub { $orm->handle('posts')->aside->iter });
        1;
    };

    # unless the handle has no_cache()
    my @users;
    $orm->txn(sub {
        $orm->insert(users => {name => 'Yan'});

        @users = $orm->handle('users')->no_cache->aside->all;    # without Yan, who is not committed yet
    });

B<NOTES:>

=over 4

=item 1.

An aside or forked query started before the transaction may return rows as they were before the transaction changed them.

=item 2.

With C<no_cache()>, C<bare()>, or C<replica()>, an aside or forked query can start and be read inside a transaction. Its rows are not added to the row cache, and they do not include the transaction's uncommitted writes.

=item 3.

Calling C<rollback()> croaks while an async query is pending. If the transaction rolls back any other way, such as when its block dies or its transaction object goes out of scope, the ORM gives up the query, and reading it later croaks.

=back

=head1 ERRORS

    my $bad = $orm->handle(\'SELECT * FROM no_such_table')->async->iter;

    my $rows = eval { [$bad->all] };    # the database error is thrown here, and on every later read

L<DBIx::QuickORM::Manual::Errors> covers database errors.

=head1 FORKING YOUR OWN PROCESS

    my $pid = fork // die "Could not fork: $!";
    unless ($pid) {
        my $count = $orm->handle('users')->count;    # the child reconnects by itself
        exit($count ? 0 : 1);
    }
    waitpid($pid, 0);

B<NOTES:>

=over 4

=item 1.

Rows the child inherited from the parent are not canonical in the child (L<DBIx::QuickORM::Manual::Glossary/"canonical copy">). Call C<refresh()> on a row before writing it.

=item 2.

A pending iterator from the parent cannot be read in the child.

=item 3.

The child cannot reconnect, and croaks, if the ORM was given a C<dbh>, or if the database is DuckDB or an in-memory SQLite database.

=item 4.

On Firebird, a child that ends with C<exit()> breaks the parent's connection, because L<DBD::Firebird> then frees the statements that the child inherited. End the child with C<POSIX::_exit()>, or call C<disconnect()> on the ORM before the fork.

=back

=head1 LOST CONNECTIONS

A program that runs for a long time can lose its database connection, for
example when the server restarts or a firewall drops an idle connection. With
C<ping_after>, the ORM notices that and connects again.

    my $orm = DBIx::QuickORM->new(
        connect    => sub { DBI->connect($dsn, $user, $pass, {RaiseError => 1}) },
        ping_after => 300,    # ping a connection idle 5 minutes before its next query
    );

    my $count = $orm->handle('users')->count;    # on a new connection if the ping failed

    $orm->reconnect;     # replaces the connection now
    $orm->disconnect;    # closes it, and the next query connects again

B<NOTES:>

=over 4

=item 1.

Without C<ping_after>, the ORM does not notice that the connection is lost. Every query then croaks until you call C<reconnect()>.

=item 2.

If a query fails, the ORM pings before the next query outside a transaction, without waiting for C<ping_after> seconds of idle time. A lost connection therefore costs a busy process one failed query. With C<< ping_after => 0 >>, the ORM pings before every query outside a transaction. Such a query then fails only if the connection is lost while the query runs.

=item 3.

The ORM never pings inside a transaction, or while an async query is pending.

=item 4.

If the connection is lost inside a transaction, the next query there fails. The transaction ends when its block dies, or when you roll it back, and the first query after it pings.

=item 5.

C<disconnect()> and C<reconnect()> also work inside a transaction. The transaction is rolled back, committing it croaks, and rolling it back does nothing. If the transaction of a C<txn()> block ended this way, the block croaks when it returns.

=item 6.

Rows read before are not canonical on the new connection. Call C<refresh()> on a row before writing it.

=item 7.

Closing the old connection drops its temporary tables and views, and cancels any pending async query.

=item 8.

C<disconnect()> and C<reconnect()> croak if the ORM was given a C<dbh>, or on DuckDB or an in-memory SQLite database. C<new()> croaks if given both C<dbh> and C<ping_after>.

=item 9.

On DuckDB or an in-memory SQLite database, C<new()> takes C<ping_after>, but if a ping fails the query croaks, since the database cannot be opened again.

=item 10.

To move to another server when the first one is down, see L<DBIx::QuickORM::Manual::Failover>.

=back

=head1 DATABASES WITHOUT ASYNC SUPPORT

    my $it = $orm->handle('posts')->order_by('id')->maybe_async->iter;    # async if the database supports it, an ordinary query if not

    do_something_else() until $it->ready;    # the same API either way
    my @rows = $it->all;

B<NOTES:>

=over 4

=item 1.

C<maybe_async()>, C<maybe_aside()>, and C<maybe_forked()> leave the handle as it was if the database cannot run that mode.

=item 2.

C<can_async()>, C<can_aside()>, and C<can_forked()> tell you first whether the mode can run.

=item 3.

L<DBIx::QuickORM::Manual::Dialects> lists what each database supports.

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
