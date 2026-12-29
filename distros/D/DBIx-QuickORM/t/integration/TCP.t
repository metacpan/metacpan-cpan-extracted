# Test origin: AI
use Test2::Require::AuthorTesting;
use Test2::V0;
use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Test qw/closed_port do_for_tcp_dbs/;

# Every other database test connects through the server's unix socket. These connect with a host and port, so the
# driver's TCP path, and its real error for a refused connection, are exercised too.

do_for_tcp_dbs {
    my ($db, $set) = @_;
    my $tcp   = $set->{tcp};
    my %creds = (dsn => $tcp->{dsn}, user => $tcp->{user}, pass => $tcp->{pass});

    my $setup = $db->connect;
    $setup->do("CREATE TABLE users (id INTEGER NOT NULL PRIMARY KEY, name VARCHAR(20))");
    $setup->do("INSERT INTO users (id, name) VALUES (1, 'a'), (2, 'b')");

    like($tcp->{dsn}, qr/;host=127\.0\.0\.1;port=\d+\z/, "the DSN names a host and port");
    my $orm = DBIx::QuickORM->new(credentials => \%creds);
    # PostgreSQL reports the client's address. A MySQL-family server can report an empty host, so there the check asks
    # the client library how it connected.
    my $dbh   = $orm->connection->dbh;
    my $route = $set->{family} eq 'PostgreSQL' ? ($dbh->selectrow_array('SELECT inet_client_addr()'))[0] : $dbh->{$dbh->{Driver}->{Name} eq 'mysql' ? 'mysql_hostinfo' : 'mariadb_hostinfo'};
    like($route, qr/^127\.0\.0\.1\b/, "the ORM connects over TCP");
    ok($orm->db_map->table_ref('users'), "and scans the database");

    my $users = $orm->handle('users')->order_by('id');
    my $row   = $orm->insert(users => {id => 3, name => 'c'});
    is($row->field('name'),                               'c', "insert()");
    is($orm->find(users => 3, cache => 0)->field('name'), 'c', "find()");
    $row->update({name => 'cc'});
    is($users->where({id => 3})->one->field('name'), 'cc', "update()");
    $row->delete;
    is([map { $_->field('name') } $users->all], [qw/a b/], "delete()");

    my ($dead_port, $guard) = closed_port();
    my $closed  = $tcp->{dsn} =~ s/;port=\d+\z/;port=$dead_port/r;
    my $refused = $set->{family} eq 'PostgreSQL' ? qr/(?=.*Connection refused).*\b$dead_port\b/s : qr/Can't connect to (?:MySQL )?server on '127\.0\.0\.1[^']*' \((?:111|115|61|36|10061)\)/;
    my $two     = DBIx::QuickORM->new(pool => [{%creds}, main => {primary => 1}, dead => {dsn => $closed, replica => 1}, live => {replica => 1}]);
    my $w       = warnings { is($two->handle('users')->replica->count, 2, "a replica set skips a member on a closed port") };
    is(scalar(@$w), 1, "with one warning");
    like($w->[0], qr/^The replica 'dead' could not connect, so queries skip it for 30 seconds\. The error: .*$refused/s, "carrying the driver's error for the refused connection");
    is([$two->ensure_connected], [{replica => 'dead', error => match $refused}], "ensure_connected() reports it down");

    my $failover = DBIx::QuickORM->new(pool => [{%creds}, gone => {dsn => $closed, primary => 1}, live => {primary => 2}]);
    is($failover->connected_to, 'live', "new() moves past a primary on a closed port");
    like(
        dies { DBIx::QuickORM->new(pool => [{%creds}, gone => {dsn => $closed, primary => 1}, also => {dsn => $closed, fallback => 1}]) },
        qr/^No primary or fallback node could connect:\n  gone: .*$refused.*\n  also: .*$refused/s,
        "and croaks with each node's error when no node connects",
    );
};

done_testing;
