# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Manual/Replicas.pm. Whenever an
# example there changes, change its copy here to match: t/acceptance/Examples.t fails while any
# example has no copy in an example test.
use Test2::V0;

use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Test::Examples;

# Each replica is a second connection to the test database, so the examples run without real replication.
do_for_pg {
    my ($db) = @_;
    $db->connect->do($SCHEMA);

    my ($primary_dsn, $user, $pass) = ($db->connect_string, $db->username, $db->password);
    my ($east_dsn, $west_dsn) = ($primary_dsn, $primary_dsn);

    # SETTING UP REPLICAS
    my $orm = DBIx::QuickORM->new(
        pool => [
            {user => $user, pass => $pass},    # used by every node
            main => {dsn => $primary_dsn, primary => 1},
            east => {dsn => $east_dsn,    replica => 1},
            west => {dsn => $west_dsn,    replica => 1},
        ],
        replica_assignment => 'rr',            # take turns, the default is 'first'
    );

    my $id = $orm->insert(users => {name => 'Ann', email => 'ann@example.com'})->field('id');
    $orm->insert(users => {name => 'Bob', email => 'bob@example.com'});

    # READING FROM A REPLICA
    my $users = $orm->handle('users');

    my @all   = $users->replica->all;                             # a replica chosen by replica_assignment
    my $count = $users->replica('east')->count;                   # east, or croak
    my @some  = $users->replica(first => 'west', 'east')->all;    # west, then east if west is down

    my $found = $users->replica->no_replica->find($id);           # back on the main connection

    is([scalar(@all), $count, scalar(@some)], [2, 2, 2], "replica() reads every row");
    ok(!$orm->is_canon(users => $all[0]), "replica rows are not canonical");
    ok($orm->is_canon(users  => $found),  "no_replica() reads canonical rows");

    # REPLICAS LAG
    my ($ann) = $users->replica->where({name => 'Ann'})->all;

    $ann->refresh;                                                # reads the primary, so the row is canonical
    $ann->update({email => 'ann@example.org'});

    my ($bob) = $users->replica->where({name => 'Bob'})->all;
    $bob->cas_update({email => 'bob@example.org'})                # compares against the primary
        or warn "Bob changed since the replica read him";

    is($orm->handle('users')->where({name => 'Ann'})->data_only->one->{email}, 'ann@example.org', "refresh() then update() writes");
    is($orm->handle('users')->where({name => 'Bob'})->data_only->one->{email}, 'bob@example.org', "cas_update() writes");

    # WHEN A REPLICA IS DOWN
    my $timed = DBIx::QuickORM->new(
        pool => [
            {user => $user, pass => $pass},
            main     => {dsn => $primary_dsn,                                        primary => 1},
            replica1 => {dsn => 'dbi:Pg:dbname=app;host=replica1;connect_timeout=5', replica => 1},
        ],
    );

    ok($timed, "new() checks the shape only, so it does not connect the replica");

    my $w = warnings {
        for my $down ($orm->ensure_connected) {
            warn "The replica $down->{replica} is down: $down->{error}";
        }
    };

    is($w, [], "ensure_connected() finds no replica down");

    # PINNING AN ORM TO A REPLICA
    my $reports = $orm->clone;
    $reports->connect('east');    # the primary is never connected

    my @rows = $reports->handle('users')->all;

    is([$reports->connected_to, scalar(@rows)], ['east', 2], "a clone reads only the replica");

    $orm->reconnect('east');      # every query now runs on east
    $orm->reconnect;              # back to the primary

    is($orm->connected_to, 'main', "reconnect(\$name), then reconnect() goes back to the primary");
};

done_testing;
