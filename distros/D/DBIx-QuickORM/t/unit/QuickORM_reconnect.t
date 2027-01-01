# Test origin: AI
use Test2::V0;
use lib 't/lib';

use DBI;
use Time::HiRes();
use DBIx::QuickORM;
use DBIx::QuickORM::Exception::DB;
use DBIx::QuickORM::Test;

my $CLOSED = qr/^Cannot commit the transaction opened at .* line \d+: its connection has been closed/;

# Runs $code in a forked child and returns its exit status.
sub in_child {
    my ($code) = @_;
    my $pid = fork // die "Could not fork: $!";
    unless ($pid) {
        my $status = eval { $code->() } // do { print STDERR "child died: $@"; 255 };
        exit $status;
    }
    waitpid($pid, 0);
    return $? >> 8;
}

sub count { $_[0]->handle('things')->count }

# Ends the ORM's session from a second connection, and waits until the server has dropped it.
sub kill_session {
    my ($db, $family, $orm) = @_;
    my $dbh   = $orm->connection->dbh;
    my $other = $db->connect;

    my ($id, $gone);
    if ($family eq 'PostgreSQL') {
        $id = $dbh->{pg_pid};
        $other->do('SELECT pg_terminate_backend(?)', undef, $id);
        $gone = 'SELECT 1 FROM pg_stat_activity WHERE pid = ?';
    }
    else {
        ($id) = $dbh->selectrow_array('SELECT CONNECTION_ID()');
        $other->do("KILL $id");
        $gone = 'SELECT 1 FROM information_schema.PROCESSLIST WHERE ID = ?';
    }

    for (1 .. 100) {
        return unless $other->selectrow_array($gone, undef, $id);
        Time::HiRes::sleep(0.05);
    }
    die "The server did not drop session $id";
}

do_for_all_dbs {
    my ($db, $set) = @_;
    my $family = $set->{family};

    {
        my $dbh = $db->connect;
        $dbh->do('CREATE TABLE things (id INTEGER PRIMARY KEY, name VARCHAR(50), done BOOLEAN)');
    }

    my $new = sub {
        DBIx::QuickORM->new(connect => sub { $db->connect }, @_);
    };

    subtest arguments => sub {
        my $orm = $new->();
        is($orm->ping_after,                     undef, "ping_after is off by default");
        is($new->(ping_after => 30)->ping_after, 30,    "and holds what was given");
        like(dies { $new->(ping_after => $_) }, qr/^'ping_after' must be a whole number of seconds/, "ping_after => '$_' croaks") for -1, 'soon', 1.5;
        like(dies { $new->(ping_after => "\x{663}") }, qr/^'ping_after' must be a whole number of seconds/, "ping_after with a non-ASCII digit croaks");
    };

    subtest memory_sqlite => sub {
        skip_all "SQLite only" unless $family eq 'SQLite';
        my $orm = DBIx::QuickORM->new(connect => sub { DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1}) });
        like(dies { $orm->reconnect }, qr/^This ORM's database cannot be opened by a second connection .* so reconnect\(\) cannot connect again/, "reconnect() croaks on an in-memory SQLite database");

        $orm = DBIx::QuickORM->new(connect => sub { DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1}) }, ping_after => 0);
        $orm->connection->dbh->disconnect;
        like(dies { $orm->connection }, qr/^This ORM's database cannot be opened by a second connection .* so 'ping_after' cannot connect again/, "new() takes ping_after there, but a failed ping croaks");

        for my $dsn ('dbi:SQLite::memory:', 'dbi:SQLite:uri=file:/m?vfs=memdb') {
            for my $method (qw/reconnect disconnect/) {
                $orm = DBIx::QuickORM->new(connect => sub { DBI->connect($dsn, '', '', {RaiseError => 1}) });
                $orm->connection->dbh->disconnect;
                like(dies { $orm->$method }, qr/^This ORM's database cannot be opened by a second connection .* so $method\(\) cannot connect again/, "$method() croaks on '$dsn' after the raw handle was closed");
            }
        }
    };

    subtest closed_sqlite_file => sub {
        skip_all "SQLite only" unless $family eq 'SQLite';
        for my $method (qw/reconnect disconnect/) {
            my $orm = $new->();
            $orm->connection->dbh->disconnect;
            ok(lives { $orm->$method }, "$method() works after the raw handle of a database file was closed") or note $@;
            is(count($orm), 0, "and the next query connects again");
        }

        my $orm = $new->(ping_after => 0);
        $orm->connection->dbh->disconnect;
        is(count($orm), 0, "under ping_after the next query connects again");

        $orm = $new->();
        $orm->connection->dbh->disconnect;
        is(in_child(sub { count($orm) == 0 ? 0 : 1 }), 0, "a forked child connects again after the parent closed the raw handle");

        $orm = $new->();
        $orm->connection->dbh->disconnect;
        my $clone;
        ok(lives { $clone = $orm->clone }, "clone() works after the raw handle was closed") or note $@;
        $clone->connect;
        is(count($clone), 0, "and the clone connects");
    };

    my $orm  = $new->();
    my $conn = $orm->connection;
    unless ($conn->dialect->supports_second_connection($conn->dbh)) {
        like(dies { $orm->disconnect }, qr/^This ORM's database cannot be opened by a second connection .* so disconnect\(\) cannot connect again/, "disconnect() croaks where no second connection reaches the data");
        like(dies { $orm->reconnect },  qr/^This ORM's database cannot be opened by a second connection .* so reconnect\(\) cannot connect again/,  "and so does reconnect()");
        is(count($orm), 0, "and the connection still works");
        return;
    }

    subtest disconnect => sub {
        my $orm = $new->();
        my $row = $orm->insert(things => {id => 1, name => 'a', done => 1});
        my $old = $orm->connection;
        my $dbh = $old->dbh;

        ok(lives { $orm->disconnect }, "disconnect() lives");
        ok(!$dbh->{Active},            "and closes the handle");
        is($old->pid, 0, "the old connection's pid is 0");
        ok(lives { $orm->disconnect }, "a second disconnect() does nothing");

        ok($row->field('done'), "a row still gives its boolean, which it converts on each read");
        is($orm->connected_to, undef, "without connecting again");

        is(count($orm), 1, "the next query connects again");
        my $now = $orm->connection;
        ok($now != $old, "on a new connection");
        is($now->pid, $$, "opened by this process");

        ok(!$orm->is_canon(things => $row), "a row read before is not canonical on the new connection");
        $row->refresh;
        ok($orm->is_canon(things => $row), "until it is refreshed");
        $row->update({name => 'b'});
        is($orm->find(things => 1)->field('name'), 'b', "and then it can be written");
    };

    subtest reconnect => sub {
        my $orm = $new->();
        my $old = $orm->connection;
        my $got = $orm->reconnect;
        ok($got != $old, "reconnect() opens a new connection now");
        ref_is($orm->connection, $got, "and returns it");
        is($old->pid,   0, "the old connection is closed");
        is(count($orm), 1, "the new one works");
        ok(!$old->dbh->{Active}, "and the old handle is closed");
    };

    subtest dbh_form => sub {
        my $orm = DBIx::QuickORM->new(dbh => $db->connect);
        like(dies { $orm->disconnect }, qr/^This ORM was given a 'dbh', so it cannot open another database connection, which disconnect\(\) needs\. Build the ORM with 'connect' or 'credentials' instead/, "disconnect() croaks with the dbh form");
        like(dies { $orm->reconnect },  qr/^This ORM was given a 'dbh', so it cannot open another database connection, which reconnect\(\) needs\. Build the ORM with 'connect' or 'credentials' instead/,  "and so does reconnect()");
        is(count($orm), 1, "and the connection still works");
        like(dies { DBIx::QuickORM->new(dbh => $db->connect, ping_after => 30) }, qr/'ping_after' connects again when a ping fails, which an ORM given a 'dbh' cannot do\. Build the ORM with/, "ping_after croaks with the dbh form");
    };

    subtest txn_ended_elsewhere => sub {
        my $orm = $new->();
        my $txn = $orm->txn;
        $txn->commit;
        $orm->disconnect;
        like(dies { $txn->rollback }, qr/^Cannot roll back the transaction opened at .* line \d+: it is already finished/, "rolling back a transaction finished before disconnect() croaks");

        my $held   = $orm->txn;
        my $status = in_child(sub {
            my $err = (dies { $held->rollback }) // '';
            return 1 unless $err =~ m/^Cannot roll back the transaction opened at .* from process \d+, because process \d+ opened it/;
            $orm->disconnect;
            $err = (dies { $held->rollback }) // '';
            return $err =~ m/^Cannot roll back the transaction opened at .*: its connection has been closed/ ? 0 : 2;
        });
        is($status, 0, "a forked child rolling back the parent's transaction croaks, before and after its own disconnect()");
        $held->rollback;
    };

    subtest in_child => sub {
        my $orm    = $new->();
        my $parent = $orm->connection;
        my $status = in_child(sub {
            $orm->disconnect;
            return count($orm) == 1 && $orm->connection != $parent ? 0 : 1;
        });
        is($status,                                   0, "a forked child can disconnect() and connect again");
        is($parent->dbh->selectrow_array('SELECT 1'), 1, "without closing the parent's session");
        ref_is($orm->connection, $parent, "and the parent keeps its connection");
    };

    subtest reused_statements => sub {
        my $orm  = $new->();
        my $read = sub { $orm->clear_cache; my $row = $orm->handle('things')->where({id => 1})->one; $row ? $row->field('name') : undef };
        my $name = $read->();
        ok(defined($name), "A handle read by plain equality finds the row");
        is($read->(), $name, "and finds it again through the reused statement");
        $orm->reconnect;
        is($read->(),                                            $name, "After reconnect() the new connection prepares the statement again");
        is(in_child(sub { ($read->() // '') eq $name ? 0 : 1 }), 0,     "A forked child reads it on its own connection");
        is($read->(),                                            $name, "and the parent's reused statement still works");
    };

    subtest live_transactions => sub {
        my $orm = $new->();

        my $txn   = $orm->txn;
        my $inner = $orm->txn;
        $orm->insert(things => {id => 2, name => 'x'});
        is(warnings { $orm->disconnect }, [], "disconnect() inside a transaction does not warn");
        is(count($orm),                   1,  "the transaction was rolled back");
        is($orm->connection->txns,        [], "and no transaction is open");
        like($txn->failed,            qr/^its connection was closed by disconnect\(\)/, "the held transaction is marked failed");
        like($inner->failed,          qr/^its connection was closed by disconnect\(\)/, "and so is the nested one");
        like(dies { $inner->commit }, $CLOSED,                                          "committing a nested one croaks");
        like(dies { $txn->commit },   $CLOSED,                                          "and so does committing the outer one");
        ok(lives { $inner->rollback; $txn->rollback }, "rolling them back does nothing");

        my $ENDED = qr/^The transaction of this txn\(\) block ended before the block returned, since its connection was closed by reconnect\(\)\. What the block did after that ran outside any transaction at \Q${\__FILE__}\E line \d+\.$/;
        my $ran;
        my $err = dies {
            $orm->txn(sub {
                $orm->insert(things => {id => 3, name => 'y'});
                $orm->reconnect;
                $orm->insert(things => {id => 8, name => 'after'});
                $ran = 1;
                return 'done';
            });
        };
        like($err, $ENDED, "a block whose connection was replaced croaks when it returns");
        ok($ran, "after the rest of the block ran");
        is($orm->connection->txns, [], "no transaction is open");
        is($orm->find(things => 3),                undef,   "the work before the reconnect was rolled back");
        is($orm->find(things => 8)->field('name'), 'after', "the work after it ran outside the transaction");
        $orm->handle('things')->where({id => 8})->delete;

        $err = dies {
            $orm->txn(sub {
                $orm->txn(sub { $orm->disconnect; 'inner' });
                return 'outer';
            });
        };
        like($err, qr/^The transaction of this txn\(\) block ended .* since its connection was closed by disconnect\(\)/, "a nested block croaks when its connection was closed, and the outer block passes the error on");
        is($orm->connection->txns, [], "and no transaction is open");

        my $runs = 0;
        $err = dies {
            $orm->txn(
                retry => 2,
                sub { $runs++; $orm->reconnect; 'retried?' },
            );
        };
        like($err, $ENDED, "with retry the block croaks too");
        is($runs, 1, "and is not run again");

        ok(
            lives {
                $orm->txn(sub { $_[0]->rollback; 'rolled back' })
            },
            "a block that rolls its own transaction back still returns normally"
        );

        $orm->txn(sub { $orm->insert(things => {id => 4, name => 'z'}) });
        is(count($orm), 2, "a new transaction works");
        $orm->handle('things')->where({id => 4})->delete;
    };

    # A dialect with the driver's own transactions gives up the session when the driver cannot roll back. Of the drivers
    # tested here, only DBD::SQLite dies in rollback() on a closed handle.
    subtest retry_after_a_lost_session => sub {
        skip_all "SQLite only" unless $family eq 'SQLite';
        my $orm  = $new->(dialect => 'DBIx::QuickORM::Dialect::Generic');
        my $runs = 0;
        my $err;
        my $warnings = warnings {
            $err = dies {
                $orm->txn(
                    retry => 1,
                    sub {
                        $orm->insert(things => {id => 9, name => 'r'});
                        return if $runs++;
                        $orm->connection->dbh->disconnect;
                        die DBIx::QuickORM::Exception::DB->new(kind => 'deadlock', message => "deadlock\n");
                    },
                );
            };
        };
        like($err, qr/^deadlock$/, "A retriable error whose rollback lost the session is thrown");
        is($runs,                   1,     "without running the block again");
        is($orm->find(things => 9), undef, "so nothing is written outside the transaction");
        like($warnings, [qr/^Rolling back the transaction opened at .* after its block threw an exception failed/], "with a warning that the rollback failed");
    };

    return unless $family =~ m/^(?:PostgreSQL|MariaDB|MySQL)$/;

    subtest killed_in_block => sub {
        my $orm = $new->();
        my ($err, $warnings);
        $warnings = warnings {
            $err = dies {
                $orm->txn(sub {
                    $orm->insert(things => {id => 5, name => 'k'});
                    kill_session($db, $family, $orm);
                    $orm->insert(things => {id => 6, name => 'k'});
                });
            };
        };
        ok($err, "the block's error surfaces");
        like($warnings, [qr/^Rolling back the transaction opened at .* after its block threw an exception failed/], "with a warning that the rollback failed");
        is($orm->connection->txns, [], "no transaction is left open");
        ok(lives { $orm->reconnect }, "reconnect() works on the dead connection");
        is(count($orm), 1, "and the new connection works");
    };

    subtest killed_held_txn => sub {
        my $orm = $new->();
        my $txn = $orm->txn;
        $orm->insert(things => {id => 5, name => 'k'});
        kill_session($db, $family, $orm);
        ok(dies { $orm->insert(things => {id => 6, name => 'k'}) }, "a query on the dead session croaks");
        ok(dies { $txn->rollback },                                 "rolling back on the dead session croaks too");
        is($orm->connection->txns, [], "but the transaction is off the stack");

        my $txn2 = $orm->reconnect->txn;
        kill_session($db, $family, $orm);
        is(warnings { $orm->reconnect }, [], "reconnect() with a transaction open on a dead session does not warn");
        like(dies { $txn2->commit }, $CLOSED, "committing the held transaction croaks");
        ok(lives { $txn2->rollback }, "rolling it back does nothing");
        is(count($orm), 1, "the new connection works");
    };

    subtest async_pending => sub {
        for my $method (qw/disconnect reconnect/) {
            for my $in_txn (0, 1) {
                my $orm  = $new->();
                my $txn  = $in_txn ? $orm->txn : undef;
                my $it   = $orm->handle('things')->async->iter;
                my $name = $in_txn ? "$method() inside a transaction" : "$method()";
                is(warnings { $orm->$method }, [], "$name with an async query pending does not warn");
                like(dies { $it->all }, qr/^This async query was canceled when the transaction it ran in was rolled back, or its connection was closed/, "collecting the query croaks");
                ok(lives { $txn->rollback }, "rolling back the held transaction does nothing") if $txn;
                is(count($orm), 1, "the next query works");
            }
        }
    };

    subtest ping_after => sub {
        my $orm  = $new->(ping_after => 0);
        my $conn = $orm->connection;
        is(count($orm), 1, "a query on a live session");
        ref_is($orm->connection, $conn, "keeps the connection");

        kill_session($db, $family, $orm);
        is(count($orm), 1, "the ping finds the dead session, and the query runs on a new connection");
        ok($orm->connection != $conn, "which replaced the old one");

        $conn = $orm->connection;
        kill_session($db, $family, $orm);
        is($orm->do('UPDATE things SET name = name WHERE id = 0'), '0E0', "do() pings too, and runs on a new connection");
        ok($orm->connection != $conn, "which replaced the old one");

        $orm  = $new->(ping_after => 600);
        $conn = $orm->connection;
        kill_session($db, $family, $orm);
        $orm->{last_used} -= 1200;
        is(count($orm), 1, "once the connection was idle ping_after seconds, it pings and connects again");
        ok($orm->connection != $conn, "on a new connection");

        $orm  = $new->(ping_after => 3600);
        $conn = $orm->connection;
        is(count($orm), 1, "a busy process queries") for 1 .. 3;
        kill_session($db, $family, $orm);
        ok(dies { count($orm) }, "the first query after the session is lost fails");
        is(count($orm), 1, "the next query pings and runs on a new connection, without waiting ping_after seconds");
        ok($orm->connection != $conn, "which replaced the old one");
        $conn = $orm->connection;
        is(count($orm), 1, "later queries do not ping again");
        ref_is($orm->connection, $conn, "and keep the new connection");

        my $held = $orm->txn;
        kill_session($db, $family, $orm);
        ok(dies { $orm->insert(things => {id => 7, name => 'p'}) }, "inside a transaction the query on the lost session fails");
        ok(dies { count($orm) },                                    "and so does the next one, since nothing reconnects inside a transaction");
        ref_is($orm->connection, $conn, "the connection is not replaced");
        ok(dies { $held->rollback }, "the rollback fails on the dead session");
        is(count($orm), 1, "the first query after the transaction pings and runs on a new connection");
        ok($orm->connection != $conn, "which replaced the old one");

        $orm = $new->(ping_after => 0);
        my $txn = $orm->txn;
        $conn = $orm->connection;
        kill_session($db, $family, $orm);
        ok(dies { $orm->insert(things => {id => 7, name => 'p'}) }, "inside a transaction there is no ping, so the query fails");
        ref_is($orm->connection, $conn, "and the connection is not replaced");
        ok(dies { $txn->rollback }, "the rollback fails on the dead session");
        is(count($orm), 1, "after the transaction the ping replaces the connection");
    };

    subtest driver_auto_reconnect => sub {
        skip_all "MySQL family only" unless $family =~ m/^(?:MariaDB|MySQL)$/;

        my $attr = ($set->{dbd} // '') eq 'DBD::mysql' ? 'mysql_auto_reconnect' : 'mariadb_auto_reconnect';
        my $orm  = $new->(ping_after => 0, connect => sub { $db->connect(undef, AutoCommit => 1, RaiseError => 1, $attr => 1) });
        my $conn = $orm->connection;
        ok(!$conn->dbh->{$attr}, "the ORM turns the driver's auto-reconnect off");

        kill_session($db, $family, $orm);
        ok(
            lives {
                $orm->txn(sub { $orm->insert(things => {id => 8, name => 'r'}) })
            },
            "a transaction after the session is lost works"
        ) or note $@;
        ok($orm->connection != $conn, "the ORM opened a new connection");
        is(($orm->connection->dbh->selectrow_array('SELECT @@session.time_zone'))[0], '+00:00', "the new connection uses the ORM's time zone");
    };
};

done_testing;
