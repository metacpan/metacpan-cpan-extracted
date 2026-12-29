# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Manual/Failover.pm. Whenever an
# example there changes, change its copy here to match: t/acceptance/Examples.t fails while any
# example has no copy in an example test.
use Test2::V0;

use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Test::Examples;

# Every node is a connection to the test database, so the examples run without real replication or failover.
do_for_pg {
    my ($db) = @_;
    $db->connect->do($SCHEMA);

    my ($db1_dsn, $user, $pass) = ($db->connect_string, $db->username, $db->password);
    my ($db2_dsn, $standby_dsn, $east_dsn, $west_dsn, $east_reports_dsn) = ($db1_dsn) x 5;

    # SETTING UP FAILOVER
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

    is($node, 'db1', "connected_to() names the first primary");

    # AFTER A SWITCH
    $orm->insert(users => {name => 'Ann', email => 'ann@example.com'});

    my $ann = $orm->handle('users')->where({name => 'Ann'})->one;

    $orm->reconnect;

    $ann->refresh;                    # canonical again
    $ann->update({email => 'ann@example.org'});

    ok($orm->is_canon(users => $ann), "refresh() makes the row canonical again");

    # DUAL MASTERS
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

    my $author = $east->insert(users => {name => 'Bob', email => 'bob@example.com'});
    $east->insert(posts => {title => 'Hello', user_id => $author->field('id')});

    $east->txn(
        retry => 3,
        sub {
            my $post = $east->handle('posts')->where({title => 'Hello'})->one;
            $post->update({views => $post->field('views') + 1});
        },
    );

    is($east->handle('posts')->where({title => 'Hello'})->one->field('views'), 1, "the retried block writes");

    # CONNECT TIMEOUTS
    my $dsn = 'dbi:Pg:dbname=app;host=db-east;connect_timeout=5';

    like($dsn, qr/connect_timeout=5/, "a DSN with a connect timeout");
};

done_testing;
