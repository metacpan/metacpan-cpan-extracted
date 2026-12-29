# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Manual/Background.pm. Whenever an
# example there changes, change its copy here to match: t/acceptance/Examples.t fails while any
# example has no copy in an example test.
use Test2::V0;

use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Test qw/do_for_all_dbs/;
use DBIx::QuickORM::Test::Examples;

my $polls = 0;
sub do_something_else { $polls++ }

do_for_pg {
    my ($db) = @_;
    $db->connect->do($SCHEMA);
    my $orm = DBIx::QuickORM->new(connect => sub { $db->connect });

    my $ann_id = $orm->insert(users => {name => 'Ann'})->field('id');
    $orm->insert(posts => {user_id => $ann_id, title => "Post $_"}) for 1 .. 3;

    # ASYNC
    {
        my $it = $orm->handle('posts')->order_by('id')->async->iter;    # starts the query, returns at once

        do_something_else() until $it->ready;                           # polls

        my @posts = $it->all;

        my $pending = $orm->handle('posts')->async->iter;

        my $count = eval { $orm->handle('users')->count };              # croaks because the connection is busy

        my @rows = $pending->all;                                       # once the rows are collected, the connection is free again

        is([map { $_->field('title') } @posts], ['Post 1', 'Post 2', 'Post 3'], "an async query returns its rows");
        is($count,                              undef,                          "another query croaks while one is pending");
        is(scalar(@rows),                       3,                              "the pending query is collected");
        is($orm->handle('users')->count,        1,                              "and the connection is free again");
    }

    # ASIDE
    {
        my $aside = $orm->handle('posts')->aside->iter;                 # on a second connection
        my $count = $orm->handle('users')->count;                       # the ORM's connection is free meanwhile
        my @posts = $aside->all;                                        # the second connection closes

        is($count,         1, "the ORM's connection answers while the aside query runs");
        is(scalar(@posts), 3, "and the aside query returns its rows");
    }

    # FORKED
    {
        my $forked = $orm->handle('posts')->forked->iter;               # in a child process, on its own connection
        my $count  = $orm->handle('users')->count;
        my @posts  = $forked->all;                                      # the child sent the rows and exited

        is($count,         1, "the ORM's connection answers while the forked query runs");
        is(scalar(@posts), 3, "and the forked query returns its rows");
    }

    # ONE QUERY PER HANDLE
    {
        my $h = $orm->handle('users')->async;
        do_something_else() until $h->ready;                            # the first read starts the query
        my @users = $h->all;                                            # that query's rows

        my $it = $h->iter;                                              # a new iterator over the same query
        $h->clear;                                                      # the next read starts a new query

        is(scalar(@users),   1, "the handle's ready and all share its query");
        is(scalar($it->all), 1, "and iter reads the same rows");
        is(scalar($h->all),  1, "after clear the handle queries again");
    }

    # TRANSACTIONS
    {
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

        is(scalar(@later), 3, "an aside query started before a transaction is read after it");
        ok(!$ok, "starting one inside a transaction croaks");
        is([sort map { $_->field('name') } @users], [qw/Ann Zoe/], "an aside query on a no_cache() handle runs inside a transaction, without its uncommitted insert");
    }

    # ERRORS
    {
        my $bad = $orm->handle(\'SELECT * FROM no_such_table')->async->iter;

        my $rows = eval { [$bad->all] };    # the database error is thrown here, and on every later read

        is($rows, undef, "a failed query throws on collection");
        like($@,                  qr/no_such_table/, "the database's error");
        like(dies { $bad->next }, qr/no_such_table/, "and again on a later read");
    }

    # FORKING YOUR OWN PROCESS
    {
        my $parent = $orm->connection;

        my $pid = fork // die "Could not fork: $!";
        unless ($pid) {
            my $count = $orm->handle('users')->count;    # the child reconnects by itself
            exit($count ? 0 : 1);
        }
        waitpid($pid, 0);

        is($?, 0, "the child queried through its own connection");
        ref_is($orm->connection, $parent, "and the parent kept its own");
    }

    # LOST CONNECTIONS
    {
        my ($dsn, $user, $pass) = ($db->connect_string, $db->username, $db->password);

        my $orm = DBIx::QuickORM->new(
            connect    => sub { DBI->connect($dsn, $user, $pass, {RaiseError => 1}) },
            ping_after => 300,                                                           # ping a connection idle 5 minutes before its next query
        );

        my $count = $orm->handle('users')->count;                                        # on a new connection if the ping failed

        $orm->reconnect;                                                                 # replaces the connection now
        $orm->disconnect;                                                                # closes it, and the next query connects again

        ok($count, "the query ran");
        is($orm->handle('users')->count, $count, "and runs again after reconnect() and disconnect()");
    }
};

# DATABASES WITHOUT ASYNC SUPPORT, on every database
do_for_all_dbs {
    my ($db, $set) = @_;

    # DuckDB sees only its own connection's writes, so the setup connection is closed before the ORM opens.
    my $setup = $db->connect;
    $setup->do("CREATE TABLE posts (id INTEGER PRIMARY KEY, title VARCHAR(20) NOT NULL)");
    $setup->do("INSERT INTO posts (id, title) VALUES (?, ?)", undef, $_, "Post $_") for 1 .. 3;
    $setup->disconnect;
    my $orm = DBIx::QuickORM->new(connect => sub { $db->connect });

    my $it = $orm->handle('posts')->order_by('id')->maybe_async->iter;    # async if the database supports it, an ordinary query if not

    do_something_else() until $it->ready;                                 # the same API either way
    my @rows = $it->all;

    is([map { $_->field('id') } @rows], [1, 2, 3], "the rows arrive either way");
};

done_testing;
