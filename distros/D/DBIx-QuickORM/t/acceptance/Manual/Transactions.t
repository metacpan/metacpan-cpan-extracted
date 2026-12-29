# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Manual/Transactions.pm. Whenever an
# example there changes, change its copy here to match: t/acceptance/Examples.t fails while any
# example has no copy in an example test.
use Test2::V0;

use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Test::Examples;

do_for_pg {
    my ($db) = @_;
    $db->connect->do($SCHEMA);
    my $orm = DBIx::QuickORM->new(connect => sub { $db->connect });
    my $dbh = $orm->connection->dbh;

    my $names = sub { [map { $_->field('name') } $orm->handle('users')->order_by('id')->all] };

    # BLOCK FORM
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

    is($names->(),                   ['Ann'], "a block commits on return; an exception and an early rollback roll back");
    is($orm->handle('posts')->count, 1,       "with every write in it");
    ok(!$ok, "the exception is rethrown");
    is($count,                            1, "txn returns what the block returns");
    is(scalar(@{$orm->connection->txns}), 0, "and no transaction is left open");

    # OBJECT FORM
    my $txn = $orm->txn;
    $orm->insert(users => {name => 'Di'});
    $txn->commit;

    my $undo = $orm->txn;
    $orm->insert(users => {name => 'Eve'});
    $undo->rollback;

    is($names->(), ['Ann', 'Di'], "commit keeps the write, rollback drops it");

    # SAVEPOINTS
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

    is($names->(), ['Ann', 'Di', 'Fay', 'Hal'], "a savepoint rolls back alone; the rest of the transaction commits");

    # A FAILED STATEMENT
    {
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

        is($names->(), ['Ann', 'Di', 'Fay', 'Hal', 'Lu', 'Mo'], "a failure in a savepoint rolls back only it; a caught failure without one fails the transaction");
        ok(!$ok, "the commit croaks");
        like($@, qr/^The transaction opened at .* was rolled back instead of committed, since a statement in it failed/, "saying why");
        is(scalar(@{$orm->connection->txns}), 0, "and the transaction is closed");
        $orm->handle('users')->where({name => [qw/Lu Mo/]})->delete;
    }

    # ISOLATION
    {
        my ($dsn, $user, $pass) = ($db->connect_string, $db->username, $db->password);
        my @begins;
        $dbh->{Callbacks} = {
            prepare => sub { push @begins => $_[1] if $_[1] =~ m/^BEGIN/; return },
        };

        $orm->txn(sub { $orm->insert(users => {name => 'Kim'}) });    # read committed: the default

        my $total = $orm->txn(
            isolation => 'repeatable read',
            sub { $orm->handle('posts')->count },
        );

        my $strict = DBIx::QuickORM->new(
            connect   => sub { DBI->connect($dsn, $user, $pass, {RaiseError => 1}) },
            isolation => 'serializable',                                                # the default for this ORM
        );

        $orm->txn(
            isolation => 'server',                                                      # a plain BEGIN
            sub { $orm->handle('users')->count },
        );

        delete $dbh->{Callbacks};
        is(\@begins, ['BEGIN ISOLATION LEVEL READ COMMITTED', 'BEGIN ISOLATION LEVEL REPEATABLE READ', 'BEGIN'], "each transaction states its level; 'server' sends a plain BEGIN");
        is($total,   1,                                                                                          "the block's value comes back");
        my $level = sub { scalar $_[0]->connection->dbh->selectrow_array('SHOW transaction_isolation') };
        is($strict->txn(sub { $level->($strict) }), 'serializable', "the ORM's default level applies");

        # The session's level
        my $plain = DBIx::QuickORM->new(
            connect   => sub { DBI->connect($dsn, $user, $pass, {RaiseError => 1}) },
            isolation => 'server',                                                      # the ORM leaves the session's level alone
        );

        is($level->($strict), 'serializable',   "outside a transaction the session is at the ORM's level");
        is($level->($plain),  'read committed', "'server' leaves the level the session started at");
    }

    # RETRY
    my $other   = $db->connect;
    my $updates = 0;
    my @begins;
    # The first run reads the row, then another session changes it before the update: under SERIALIZABLE a serialization failure.
    my $watch = on_execute { $other->do("UPDATE posts SET views = 100 WHERE title = 'Hello'") if $_[0] =~ m/^UPDATE/ && !$updates++ };
    $dbh->{Callbacks} = {
        prepare => sub { push @begins => $_[1] if $_[1] =~ m/^BEGIN/; return },
    };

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

    undef $watch;
    delete $dbh->{Callbacks};
    is($updates,                                                  3,                                                                            "the failed attempt, the retry, and the sql() increment");
    is(\@begins,                                                  ['BEGIN ISOLATION LEVEL SERIALIZABLE', 'BEGIN ISOLATION LEVEL SERIALIZABLE'], "every attempt began at the level asked for");
    is($post->field('views'),                                     102,                                                                          "the retry committed 101; sql() then added one");
    is($orm->find(posts => $post_id, cache => 0)->field('views'), 102,                                                                          "in the database too");

    # CANONICAL ROWS ACROSS TRANSACTIONS
    {
        my $post = $orm->find(posts => $post_id);    # canonical

        my ($before, $inside);
        $orm->txn(sub {
            $before = $post->is_canon;                   # false: read before the transaction
            my $same = $orm->find(posts => $post_id);    # same data, so $post's copy is reused
            $inside = $post->is_canon;                   # true
        });
        my $after = $post->is_canon;                     # true: the commit kept it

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

        ok(!$before, "a row read before a transaction is not canonical inside it");
        ok($inside,  "until it is read again with the same data");
        ok($after,   "and is canonical after the commit");
        ok(!$gone,   "a row written in a rolled back transaction is not canonical");
        ok(!$stale,  "nor one updated in a rolled back savepoint");
        is($names->()->[-1],                                          'Kim', "Jo's write is gone");
        is($orm->find(posts => $post_id, cache => 0)->field('views'), 102,   "and so is the savepoint's update");
    }

    # WRITING A ROW THAT YOU READ BEFORE THE TRANSACTION STARTED
    {
        my $post = $orm->find(posts => $post_id);

        $orm->txn(sub {
            my $ok = eval { $post->update({views => 5}); 1 };                # croaks: $post is not canonical here
            $post->cas_update({views => 5}) or die "Changed elsewhere\n";    # writes only if views still matches the value last fetched into $post
        });

        $orm->txn(sub {
            $post->refresh;                                                  # canonical again
            $post->update({views => 6});
        });

        is($orm->find(posts => $post_id, cache => 0)->field('views'), 6, "cas_update wrote, and so did update after a refresh");
    }
};

done_testing;
