package DBIx::QuickORM::Manual::Replicas;
use strict;
use warnings;

our $VERSION = '0.000042';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Manual::Replicas - Reading from read replicas, by example.

=head1 DESCRIPTION

A read replica is a server that holds a copy of the primary's data, such as a
PostgreSQL streaming replica or a MySQL replica. Sending reads there takes load
off the primary.

The ORM reads a replica only where you ask for it, with C<replica()> on a
handle. Everything else, including every write, runs on the ORM's main
connection, which goes to the primary.

To move the main connection to another server when the primary is down, see
L<DBIx::QuickORM::Manual::Failover>.

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=head1 SETTING UP REPLICAS

=for highlighter language=perl

    my $orm = DBIx::QuickORM->new(
        pool => [
            {user => $user, pass => $pass},    # used by every node
            main => {dsn => $primary_dsn, primary => 1},
            east => {dsn => $east_dsn,    replica => 1},
            west => {dsn => $west_dsn,    replica => 1},
        ],
        replica_assignment => 'rr',    # take turns, the default is 'first'
    );

See C<pool> in L<DBIx::QuickORM> for everything a node can have, and
C<replica_assignment> for how C<replica()> chooses a replica.

=head1 READING FROM A REPLICA

    my $users = $orm->handle('users');

    my @all   = $users->replica->all;            # a replica chosen by replica_assignment
    my $count = $users->replica('east')->count;  # east, or croak
    my @some  = $users->replica(first => 'west', 'east')->all;    # west, then east if west is down

    my $found = $users->replica->no_replica->find($id);    # back on the main connection

B<NOTES:>

=over 4

=item 1.

A replica is chosen for each query, not once for the handle.

=item 2.

Methods that write croak on a replica handle. Call C<no_replica()> on it first.

=item 3.

C<find()> looks in the row cache first, and returns a copy that is not canonical. It reads the replica if the row is not in the row cache, or if the cached row lacks one of the table's default fields.

=item 4.

C<aside()> and C<forked()> on a replica handle open their own connection to the replica.

=back

=head1 REPLICAS LAG

A replica applies the primary's changes after the primary commits them, so a
read from one may return older data. Use a replica only where that is
acceptable, such as reports, search pages, and background jobs. The ORM does
not check how far behind a replica is.

So rows read from a replica are not canonical, and they are not added to the
row cache. The only protection against lag is to call C<refresh()> on a row,
or to use C<cas_update()>, before you write it.

    my ($ann) = $users->replica->where({name => 'Ann'})->all;

    $ann->refresh;                                # reads the primary, so the row is canonical
    $ann->update({email => 'ann@example.org'});

    my ($bob) = $users->replica->where({name => 'Bob'})->all;
    $bob->cas_update({email => 'bob@example.org'})    # compares against the primary
        or warn "Bob changed since the replica read him";

B<NOTES:>

=over 4

=item 1.

Under the default C<enforce_canon> and the default C<Identity> lookup table, C<update()> and C<delete()> on a replica row croak until you call C<refresh()>. See L</LOOKUP TABLES> for the others.

=item 2.

If you call C<cache()> after C<replica()>, the rows are added to the row cache and become canonical. Use it only when you know the replica is current. Inside a transaction, a read from such a handle croaks.

=item 3.

A C<cache()> or C<no_cache()> call made before C<replica()> has no effect on the replica handle. C<no_cache()> applies again after C<no_replica()>.

=item 4.

Inside a transaction, a replica read does not see the transaction's uncommitted writes, with two exceptions:

=over 4

=item * The row is in the row cache. C<find()> then returns a copy of it, which may hold an uncommitted change.

=item * The ORM has no replica nodes, or every replica is down. The read then runs on the main connection, inside the transaction, so it sees the writes. An C<aside()> or C<forked()> query still opens its own connection, so it does not see them.

=back

=back

=head1 WHEN A REPLICA IS DOWN

If a replica fails to connect, a strategy (C<first>, C<any>, or C<rr>) warns
once and skips that replica for 30 seconds. When every replica in the
strategy's list is down, the query runs on the main connection. The same is
true when the ORM has no replica nodes. Rows read that way are still not
canonical.

If you name a single replica and it is down, the query croaks instead. A
replica that connects but fails the ORM's session setup is not skipped. The
query croaks.

Set a connect timeout in each replica's DSN. PostgreSQL has none by default, so
a query that tries a dead replica hangs until the connection attempt fails.

    my $timed = DBIx::QuickORM->new(
        pool => [
            {user => $user, pass => $pass},
            main     => {dsn => $primary_dsn, primary => 1},
            replica1 => {dsn => 'dbi:Pg:dbname=app;host=replica1;connect_timeout=5', replica => 1},
        ],
    );

To find dead replicas before a query does, call C<ensure_connected()> when a
worker starts, or from your application's own timer.

    for my $down ($orm->ensure_connected) {
        warn "The replica $down->{replica} is down: $down->{error}";
    }

=head1 LOOKUP TABLES

Under the default C<enforce_canon>, what happens when you write a replica row
depends on the lookup table:

=over 4

=item * C<Identity>, the default - The write croaks.

=item * C<Scoped> - Outside a transaction, the replica row counts as canonical, so the write can save older data without an error. Inside a transaction, the write croaks.

=item * C<Unchecked> - The replica row always counts as canonical, so the write can save older data without an error.

=back

With C<Scoped> or C<Unchecked>, call C<refresh()> or use C<cas_update()>
yourself before you write a replica row.

See L<DBIx::QuickORM::Manual::Caching> for the lookup tables.

=head1 PINNING AN ORM TO A REPLICA

Some work must never touch the primary, such as a report that runs for an
hour. Give it a clone of the ORM, connected to a replica node:

    my $reports = $orm->clone;
    $reports->connect('east');    # the primary is never connected

    my @rows = $reports->handle('users')->all;

The clone's main connection is pinned to that node, so it never moves to
another node. Rows fetched through the clone belong to the clone. They are
canonical there and not in the original ORM. Their C<update()> and
C<refresh()> run on the replica, which refuses writes if it is read-only.

To move an ORM's own main connection to a node, call C<reconnect($name)>:

    $orm->reconnect('east');    # every query now runs on east
    $orm->reconnect;            # back to the primary

While pinned, the main connection stays on that node. If the node goes down,
queries croak, and the main connection does not move. See C<clone()>,
C<connect()>, C<reconnect()>, and C<connect_to> in L<DBIx::QuickORM>.

=head1 SEE ALSO

=over 4

=item L<DBIx::QuickORM::Manual::Failover>

Moving the main connection to another server when the primary is down.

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
