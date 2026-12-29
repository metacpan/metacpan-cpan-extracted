# Test origin: AI
use Test2::V0;
use lib 't/lib';

use DBI;
use DBIx::QuickORM;
use DBIx::QuickORM::Test qw/do_for_all_dbs/;

# Both nodes are connections to the same test database, so these tests need no real replication. A node is down while
# its entry in %down is true: its connect sub dies. Each handle records the node that opened it. The failover rules
# themselves are tested on SQLite in t/unit/QuickORM_pool.t. This test covers what differs between databases.

do_for_all_dbs {
    my ($db, $set) = @_;

    my $setup = $db->connect;
    $setup->do("CREATE TABLE users (id INTEGER NOT NULL PRIMARY KEY, name VARCHAR(20))");
    $setup->do("INSERT INTO users (id, name) VALUES (1, 'a')");

    unless (DBIx::QuickORM->new(dbh => $setup)->connection->dialect->supports_second_connection($setup)) {
        skip_all "$set->{name} cannot open a second connection, so it can have no second node";
    }
    my $async = $set->{family} =~ m/^(?:PostgreSQL|MySQL|MariaDB)\z/;

    my %down;
    my $node = sub {
        my ($name, %roles) = @_;
        return (
            $name => {
                %roles,
                connect => sub {
                    die "$name is down\n" if $down{$name};
                    my $dbh = $db->connect;
                    $dbh->{private_qorm_node} = $name;
                    return $dbh;
                },
            },
        );
    };

    my $orm = DBIx::QuickORM->new(pool => [$node->(one => primary => 1), $node->(two => primary => 2)], ping_after => 0);
    is($orm->connected_to, 'one', "the main connection starts on the first primary");

    %down = (one => 1);
    # A closed SQLite handle cannot tell which file it had open, so there the ping fails through a callback.
    if ($set->{family} eq 'SQLite') {
        $orm->connection->dbh->{Callbacks} = {ping => sub { undef $_; return 0 }};
    }
    else { $orm->connection->dbh->disconnect }
    is([$orm->ensure_connected],                   [],    "ensure_connected() replaces a main connection that fails its ping");
    is($orm->connected_to,                         'two', "on the next node");
    is($orm->connection->dbh->{private_qorm_node}, 'two', "the main connection uses a handle from the second node");

    my $row = $orm->insert(users => {id => 2, name => 'b'});
    is($setup->selectrow_array('SELECT name FROM users WHERE id = 2'), 'b', "a write goes through the second node");

    my $users = $orm->handle('users')->order_by('id');
    is([map { $_->field('name') } $users->forked->all], [qw/a b/], "forked() opens its connection to the current main node");
    if ($async) {
        is([map { $_->field('name') } $users->aside->all], [qw/a b/], "aside() opens its connection to the current main node");
        is([map { $_->field('name') } $users->async->all], [qw/a b/], "async() runs on the current main connection");
    }

    %down = ();
    $orm->reconnect;
    is($orm->connected_to, 'one', "reconnect() goes back to the first primary");
    ok(!$orm->is_canon(users => $row), "and rows fetched before are not canonical");
};

done_testing;
