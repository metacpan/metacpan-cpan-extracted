package DBIx::QuickORM::Manual::Failover;
use strict;
use warnings;

our $VERSION = '0.000042';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Manual::Failover - Moving the main connection to another server when the primary is down, by example.

=head1 DESCRIPTION

The ORM sends every write, and every read that is not on a replica handle, to
its main connection. With C<pool>, you can list more than one server that
the main connection may use. When its server goes down, the ORM opens the
main connection on the first server in the failover order that connects. Your
queries stay the same, but the first query after the loss can fail
(L</WHEN THE ORM SWITCHES>).

To send reads to a replica while the primary is up, see
L<DBIx::QuickORM::Manual::Replicas>.

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=head1 SETTING UP FAILOVER

=for highlighter language=perl

    my $orm = DBIx::QuickORM->new(
        pool => [
            {user => $user, pass => $pass},    # used by every node
            db1     => {dsn => $db1_dsn,     primary  => 1},
            db2     => {dsn => $db2_dsn,     primary  => 2},
            standby => {dsn => $standby_dsn, fallback => 1},
        ],
        ping_after => 30,
    );

    my $node = $orm->connected_to;    # 'db1' while it is up

The main connection uses the primaries in number order, then the fallbacks in
number order. A fallback is a server you only want to use when every primary
is down, such as a replica you can promote.

See C<pool> in L<DBIx::QuickORM> for everything a node can have.

=head1 WHEN THE ORM SWITCHES

The main connection stays on its server while that server works. The ORM
looks for another server only when it opens a new main connection:

=over 4

=item * Before a query, if C<ping_after> is set and a ping fails.

=item * When you call C<reconnect()>, after C<disconnect()>, or when C<ensure_connected()> finds the main connection closed or its ping fails.

=item * In a forked child.

=back

The ORM pings when the connection has been idle for C<ping_after> seconds, and
before the first query after one that failed. What happens to your queries when
the server goes down depends on C<ping_after>:

=over 4

=item * If the connection was idle for that long, no query fails. The ping finds the dead server first.

=item * If your program was busy, one query croaks. The next one runs on the new server.

=item * With C<< ping_after => 0 >>, the ORM pings before every query outside a transaction. A query then croaks only if the server goes down while the query runs, or during a transaction. The ping costs one round trip for each query.

=item * Without C<ping_after>, every query fails until you call C<reconnect()>, because the ORM does not notice that the server went away.

=back

The ORM does not ping while an async query is pending.

To open the main connection, the ORM tries the nodes from the top of the list,
so once the first primary is back, the next new main connection goes to it. An
ORM pinned to a node with C<reconnect($name)> tries only that node. If no node
connects, the call croaks with each node's error, and the next call tries
again.

The ORM skips a node only when it cannot connect to it. If it connects but
cannot set up the session, for example because the server rejects the
C<time_zone>, the call croaks. The ORM does not try the next node, because the
same setting would fail there too.

The ORM never switches inside a transaction. If the server goes away during a
transaction, the transaction fails. With C<ping_after>, the ORM switches
servers at the first query after it.

C<aside()>, C<forked()>, and C<async()> run on the server the main connection
is on.

=head1 AFTER A SWITCH

No row you fetched before is canonical after the main connection is opened
again, whether on the same server or another one. To write such a row, call
C<refresh()> first, or use C<cas_update()>.

    my $ann = $orm->handle('users')->where({name => 'Ann'})->one;

    $orm->reconnect;

    $ann->refresh;    # canonical again
    $ann->update({email => 'ann@example.org'});

The new server may not have every change made on the old one yet, because of
replication lag. For a short time after a switch, reads may return older
data, and your own recent writes may be missing.

Temporary tables and views end with the old connection.

=head1 DUAL MASTERS

A dual-master setup has two servers that both take writes, one in each
datacenter, and each replicates to the other. Jobs in each datacenter write to the local server, and move to the
other one if the local server is down.

    # For jobs in the east datacenter. Jobs in the west swap the two primary numbers.
    my $east = DBIx::QuickORM->new(
        pool => [
            {user => $user, pass => $pass},
            east         => {dsn => $east_dsn,         primary => 1},
            west         => {dsn => $west_dsn,         primary => 2},
            east_reports => {dsn => $east_reports_dsn, replica => 1},
        ],
        ping_after => 30,
    );

Two writes to the same row on different servers can conflict. Some servers
report the conflict as a deadlock (Galera calls it a certification failure).
Run such writes in C<txn()> with C<retry>, so the ORM runs the block again:

    $east->txn(
        retry => 3,
        sub {
            my $post = $east->handle('posts')->where({title => 'Hello'})->one;
            $post->update({views => $post->field('views') + 1});
        },
    );

Use primary keys that cannot collide between the servers, such as UUIDs.

=head1 PROMOTED REPLICAS

When the setup promotes a replica after the primary fails, make sure the old
primary cannot take writes when it comes back. Fence it, keep it read-only,
or list only the current primary in C<pool>. Otherwise, the next time the ORM
opens a new main connection, it goes to the old primary, since that node is
first in the list, and writes go there again.

=head1 CONNECT TIMEOUTS

Set a connect timeout in each node's DSN. PostgreSQL has none by default, so the
ORM waits on a dead server for as long as the connection attempt takes.

    my $dsn = 'dbi:Pg:dbname=app;host=db-east;connect_timeout=5';

With DBD::MariaDB, add C<mariadb_connect_timeout=5> to the DSN. With
DBD::mysql, add C<mysql_connect_timeout=5>.

=head1 SERVER VERSIONS

Every node must use the same DBI driver, and should run the same server
version. The ORM learns what the server supports from its first connection,
and uses that for every node.

=head1 SEE ALSO

=over 4

=item L<DBIx::QuickORM::Manual::Replicas>

Reading from read replicas while the primary is up, and pinning an ORM, or a
clone of one, to a node.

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

1;
