# Test origin: AI
use Test2::V0;
use lib 't/lib';

use POSIX();
use Time::HiRes qw/sleep time/;

use DBIx::QuickORM;
use DBIx::QuickORM::Exception::DB;
use DBIx::QuickORM::Test qw/do_for_all_dbs on_execute/;

my $FILE = __FILE__;

do_for_all_dbs {
    my ($db, $set) = @_;

    my $dbh = $db->connect;
    $dbh->do("CREATE TABLE t (id INTEGER NOT NULL PRIMARY KEY, name VARCHAR(20))");

    my $orm        = DBIx::QuickORM->new(dbh => $dbh, row_class => undef);
    my $conn       = $orm->connection;
    my $savepoints = $conn->dialect->supports_savepoints;

    # Reads on the ORM's own session, so inside a transaction they see its uncommitted work.
    my $name_of = sub { scalar $dbh->selectrow_array("SELECT name FROM t WHERE id = ?", undef, $_[0]) };
    my $depth   = sub { scalar @{$conn->txns} };
    my $canon   = sub { $orm->is_canon(t => $_[0]) };

    subtest object_form => sub {
        my $txn = $orm->txn;
        isa_ok($txn, ['DBIx::QuickORM::Txn'], "txn returns a transaction");
        is($depth->(), 1, "which is open");
        $orm->insert(t => {id => 1, name => 'kept'});
        is($txn->commit,  1,      "commit");
        is($depth->(),    0,      "closes it");
        is($name_of->(1), 'kept', "and the write is committed");
        like(dies { $txn->commit }, qr/^Cannot commit the transaction opened at \Q$FILE\E line \d+: it is already finished/, "A finished transaction cannot be committed again");

        $txn = $orm->txn;
        $orm->insert(t => {id => 2, name => 'dropped'});
        is($txn->rollback, 1,     "rollback");
        is($depth->(),     0,     "closes it");
        is($name_of->(2),  undef, "and the write is gone");
        like(dies { $txn->rollback }, qr/^Cannot roll back the transaction opened at \Q$FILE\E line \d+: it is already finished/, "nor rolled back again");
    };

    subtest block_form => sub {
        my $got;
        my @out = $orm->txn(sub { $got = shift; $orm->insert(t => {id => 3, name => 'block'}); return (1, 2) });
        isa_ok($got, ['DBIx::QuickORM::Txn'], "The block gets the transaction");
        is(\@out,                            [1, 2],  "txn returns what the block returns");
        is($depth->(),                       0,       "A normal return closes the transaction");
        is($name_of->(3),                    'block', "and commits");
        is(scalar($orm->txn(sub { 'one' })), 'one',   "The block runs in the caller's context");

        is(
            dies {
                $orm->txn(sub { $orm->insert(t => {id => 4, name => 'x'}); die "boom\n" })
            },
            "boom\n",
            "An exception propagates"
        );
        is($depth->(),    0,     "after closing the transaction");
        is($name_of->(4), undef, "by rolling back");

        ok(
            lives {
                $orm->txn(sub { $orm->insert(t => {id => 5, name => 'x'}); $_[0]->rollback })
            },
            "A block may finish its transaction itself"
        );
        is($name_of->(5), undef, "which is not committed again");
    };

    subtest nested => sub {
        skip_all "the backend has no savepoints" unless $savepoints;

        my $outer = $orm->txn;
        $orm->insert(t => {id => 10, name => 'outer'});
        my $sp = $orm->txn;
        is($depth->(), 2, "A nested transaction is a savepoint");
        isnt($sp->name, $outer->name, "with a name of its own");
        $orm->insert(t => {id => 11, name => 'inner'});
        $sp->rollback;
        is($name_of->(11), undef,   "Rolling back the savepoint drops its write");
        is($name_of->(10), 'outer', "and keeps the outer one");

        $orm->txn(sub { $orm->insert(t => {id => 12, name => 'inner'}) });
        is($depth->(), 1, "A nested block closes its savepoint");
        $outer->commit;
        is([map { $name_of->($_) } 10, 11, 12], ['outer', undef, 'inner'], "The outer commit keeps what the savepoints committed");
    };

    subtest savepoint_lookup => sub {
        skip_all "the backend has no savepoints" unless $savepoints;

        my $outer = $orm->txn;
        my $gone  = $orm->insert(t => {id => 20, name => 'gone'});
        my $old   = $orm->insert(t => {id => 21, name => 'old'});

        my $sp = $orm->txn;
        ok($canon->($gone) && $canon->($old), "The parent's canon rows are canon in a savepoint");
        $orm->delete_row('t', $gone);
        my $new = $orm->update_row('t', $old, {name => 'new'});
        ok(!$canon->($gone),                  "A deleted row is not canon");
        ok(!$canon->($old) && $canon->($new), "An updated row has new canon data");

        $sp->rollback;
        ok($canon->($gone), "Rolling back the savepoint makes the deleted row canon again");
        ok($canon->($old),  "and the updated row's parent data");
        ok(!$canon->($new), "not the savepoint's");
        is([$name_of->(20), $name_of->(21)], ['gone', 'old'], "as the database agrees");

        $sp = $orm->txn;
        my $kept = $orm->update_row('t', $old, {name => 'kept'});
        $sp->commit;
        ok($canon->($kept) && !$canon->($old), "Committing a savepoint keeps its canon data");
        $outer->commit;
        ok($canon->($kept), "and so does the root commit");
    };

    subtest read_in_an_inner_savepoint => sub {
        skip_all "the backend has no savepoints" unless $savepoints;

        my $outer = $orm->txn;
        my $old   = $orm->insert(t => {id => 22, name => 'old'});

        my $sp  = $orm->txn;
        my $new = $orm->update_row('t', $old, {name => 'new'});

        my $inner = $orm->txn;
        ref_is($orm->handle('t')->where({id => 22})->only, $new, "An inner savepoint reads the row its parent updated");
        $inner->rollback;
        ok(!$canon->($old), "Rolling the inner savepoint back does not make the data from before the update canon");
        is($orm->find(t => 22), {id => 22, name => 'new'}, "and find gives the row as the database has it");

        $sp->rollback;
        ok($canon->($old), "Rolling the update back does");
        $outer->rollback;
    };

    subtest no_savepoints => sub {
        skip_all "the backend has savepoints" if $savepoints;

        my $txn = $orm->txn;
        like(dies { $orm->txn }, qr/^The DuckDB dialect has no savepoints, so transactions cannot be nested/, "Nesting croaks");
        is($depth->(), 1, "leaving the outer transaction open");
        $txn->rollback;

        like(
            dies {
                $orm->txn(sub {
                    $orm->txn(sub { 1 });
                })
            },
            qr/^The DuckDB dialect has no savepoints/,
            "in the block form too"
        );
        is($depth->(), 0, "which rolls the outer block back");
    };

    subtest innermost_only => sub {
        skip_all "the backend has no savepoints" unless $savepoints;

        my $outer = $orm->txn;
        my $inner = $orm->txn;
        like(dies { $outer->commit },   qr/^Cannot commit the transaction opened at \Q$FILE\E line \d+: a transaction opened inside it is still open/,    "The outer transaction cannot commit while a savepoint is open");
        like(dies { $outer->rollback }, qr/^Cannot roll back the transaction opened at \Q$FILE\E line \d+: a transaction opened inside it is still open/, "nor roll back");
        is($depth->(), 2, "Both stay open");
        $inner->rollback;
        $outer->rollback;

        my $held;
        like(
            dies {
                $orm->txn(sub { $orm->insert(t => {id => 30, name => 'x'}); $held = $orm->txn });
            },
            qr/^Cannot commit the transaction opened at .*: a transaction opened inside it is still open/,
            "A block returning with a savepoint still open throws",
        );
        is($depth->(),               0,     "after rolling back both");
        is($name_of->(30),           undef, "and the block's write");
        is(warnings { undef $held }, [],    "The savepoint is finished and goes quietly");
    };

    subtest out_of_scope => sub {
        my $line;
        my $warnings = warnings {
            $line = __LINE__ + 1;
            my $txn = $orm->txn;
            $orm->insert(t => {id => 40, name => 'x'});
        };
        is($warnings,      [match qr/^The transaction opened at \Q$FILE\E line $line went out of scope without commit\(\) or rollback\(\), so it was rolled back$/], "An unfinished transaction going out of scope warns, naming where it was opened");
        is($depth->(),     0,                                                                                                                                        "and is closed");
        is($name_of->(40), undef,                                                                                                                                    "by rolling back");

        return unless $savepoints;

        my $outer = $orm->txn;
        my $inner = $orm->txn;
        $orm->insert(t => {id => 41, name => 'x'});
        is(scalar(@{warnings(sub { undef $outer })}), 1,     "Dropping a transaction with a savepoint open inside warns once");
        is($depth->(),                                0,     "and closes both");
        is($name_of->(41),                            undef, "rolling back");
        like(dies { $inner->commit }, qr/already finished/, "The savepoint is finished");
        is(warnings { undef $inner }, [], "and goes quietly");

        $outer = $orm->txn;
        is(scalar(@{warnings(sub { my $sp = $orm->txn; $orm->insert(t => {id => 42, name => "x"}) })}), 1, "A dropped savepoint warns");
        is($depth->(),                                                                                  1, "and only it is closed");
        $outer->commit;
        is($name_of->(42), undef, "its write rolled back");
    };

    subtest forked_child => sub {
        my $txn = $orm->txn;
        $orm->insert(t => {id => 50, name => 'parent'});

        my $pid = fork // die "Could not fork: $!";
        unless ($pid) {
            my $sql = 0;
            my @warnings;
            local $SIG{__WARN__} = sub { push @warnings => @_ };
            my $mock = mock 'DBI::db';
            $mock->before($_ => sub { $sql++ }) for qw/do prepare prepare_cached/;    # before() takes one method per call
            my $commit = (dies { $txn->commit }) // '';
            undef $txn;

            my $ok = $commit =~ m/^Cannot commit the transaction opened at .* from process $$, because process \d+ opened it/;
            POSIX::_exit($ok && !$sql && !@warnings ? 0 : 1);
        }
        waitpid($pid, 0);

        is($?,             0,        "In a forked child the transaction croaks on commit and goes quietly, issuing no SQL");
        is($depth->(),     1,        "The parent's transaction is still open");
        is($name_of->(50), 'parent', "with its write");
        $txn->commit;
        is($name_of->(50), 'parent', "and commits");
    };

    subtest forked_child_leaves_a_block => sub {
        my $parent = $$;
        my $id     = 51;
        for my $how ('dies', 'returns', 'dies with a retriable error') {
            my ($sql, $runs, $mock, @warnings) = (0, 0);
            my $status;
            my $ok = eval {
                my $block = sub {
                    $runs++;
                    $orm->insert(t => {id => $id, name => 'parent'});
                    my $pid = fork // die "Could not fork: $!";
                    if ($pid) {
                        waitpid($pid, 0);
                        return $status = $?;
                    }
                    $SIG{__WARN__} = sub { push @warnings => @_ };
                    $mock = mock 'DBI::db';
                    $mock->before($_ => sub { $sql++ }) for qw/do prepare prepare_cached/;
                    die "the child failed\n"                                                                    if $how eq 'dies';
                    die DBIx::QuickORM::Exception::DB->new(kind => 'deadlock', message => "the child failed\n") if $how ne 'returns';
                };
                $orm->txn(retry => 1, $block);
                1;
            };
            my $err = $@;
            unless ($$ == $parent) {
                my $want = $how eq 'returns' ? qr/^Cannot commit the transaction opened at .* from process $$, because process $parent opened it/ : qr/^the child failed$/;
                POSIX::_exit(!$ok && $err =~ $want && !$sql && $runs == 1 && !@warnings ? 0 : 1);
            }
            is($status,         0,        "A forked child that $how in a txn() block gets the error, sends no SQL, and does not run the block again");
            is($name_of->($id), 'parent', "so the parent's transaction commits");
            is($ok,             1,        "without an error");
            $id++;
        }
    };

    subtest canon_boundary => sub {
        my $before = $orm->insert(t => {id => 60, name => 'before'});
        my $other  = $orm->insert(t => {id => 61, name => 'other'});
        ok($canon->($before), "A row is canon outside a transaction");

        my $txn = $orm->txn;
        ok(!$canon->($before), "but not inside one begun after it");
        like(dies { $orm->update_row('t', $before, {name => 'x'}) }, qr/is no longer canonical/, "so writing it croaks");
        ref_is($orm->refresh_row('t', {id => 60}), $before, "Read again with the same data, the row held from before is reused");
        ok($canon->($before), "and canon inside the transaction");
        $txn->commit;
        ok($canon->($before), "and after the root commit");
        ok($canon->($other),  "A row the transaction did not touch is canon again after the root commit");

        $txn = $orm->txn;
        ref_is($orm->refresh_row('t', {id => 60}), $before, "Read again in another transaction");
        $txn->rollback;
        ok(!$canon->($before), "A row held from before and read in a transaction that rolls back is not canon after it");
        like(dies { $orm->update_row('t', $before, {name => 'x'}, enforce_canon => 0) }, qr/read or written in a transaction that rolled back/, "and writing it croaks, even with enforce_canon => 0");
        ok($canon->($other), "A row the transaction did not touch is canon after the root rollback");

        $txn = $orm->txn;
        my $updated = $orm->update_row('t', {id => 61}, {name => 'changed'}, enforce_canon => 0);
        $txn->commit;
        ok(!$canon->($other) && $canon->($updated), "A row updated in a transaction leaves the old row data non-canon after commit");

        $txn = $orm->txn;
        $dbh->do("UPDATE t SET name = 'behind' WHERE id = 60");
        my $changed = $orm->refresh_row('t', {id => 60});
        ok($changed != $before && $canon->($changed), "Read again with different data, the row gets new row data");
        $txn->rollback;
        ok(!$canon->($before), "and the row held from before stays non-canon after the transaction");

        my $kept = $orm->refresh_row('t', {id => 60});
        $txn = $orm->txn;
        $orm->handle('t')->where({id => 999})->update({name => 'none'});
        $txn->rollback;
        ok(!$canon->($kept), "A bulk update in a transaction drops its table's rows held from before");

        $kept = $orm->refresh_row('t', {id => 60});
        $orm->txn(sub { $orm->refresh_row('t', {id => 60}); $orm->clear_cache(t => 60) });
        ok(!$canon->($kept), "A row cleared in a committed transaction is not current after it");

        $kept = $orm->refresh_row('t', {id => 60});
        $orm->txn(sub { $orm->clear_cache('t'); $_[0]->rollback });
        ok(!$canon->($kept), "nor after a rolled back one");
    };

    subtest root_rollback_of_an_update => sub {
        # Row objects, so the held row itself is refreshed and read.
        my $rows = DBIx::QuickORM->new(dbh => $dbh);
        my $held = $rows->insert(t => {id => 300, name => 'kept'});
        $held->refresh;
        $rows->txn(sub {
            my $txn = shift;
            $rows->find(t => 300)->update({name => 'dropped'});
            $txn->rollback;
        });
        ok(!$held->is_canon, "$set->{family}: after a root rollback the row held from before a row update is not canonical");
        $held->refresh;
        ok($held->is_canon, "until refreshed");
        is($held->field('name'), 'kept', "and then it holds the data the database kept");

        # Without RETURNING on UPDATE an updated row holds only its key, and reading a field fetches it.
        if ($savepoints && $conn->dialect->supports_returning_update) {
            $rows->txn(sub {
                my $row = $rows->find(t => 300);
                is(
                    dies {
                        $rows->txn(sub { $row->update({name => 'savepoint'}); die "undo\n" })
                    },
                    "undo\n",
                    "A savepoint updating the row rolls back"
                );
                ok(!$row->is_canon, "$set->{family}: a row updated in a rolled back savepoint is not canonical");
                is($row->field('name'), 'savepoint', "and still holds the savepoint's value");
                $row->refresh;
                ok($row->is_canon, "until refreshed");
                is($row->field('name'), 'kept', "which reads the value the database kept");
            });
        }

        $dbh->do("DELETE FROM t WHERE id = 300");
    };

    subtest enforce_canon => sub {
        my $lax = DBIx::QuickORM->new(dbh => $dbh, row_class => undef, enforce_canon => 0);
        $lax->insert(t => {id => 70, name => 'a'});

        ok(lives { $lax->update_row('t', {id => 70}, {name => 'b'}) }, "Outside a transaction the ORM's enforce_canon (off here) applies");
        my $txn = $lax->txn;
        like(dies { $lax->update_row('t', {id => 70}, {name => 'c'}) }, qr/is no longer canonical/, "Inside one canon is enforced by default");
        ok(lives { $lax->update_row('t', {id => 70}, {name => 'c'}, enforce_canon => 0) }, "unless the call turns it off");
        $txn->rollback;
    };

    subtest enforce_canon_delete => sub {
        skip_all "PostgreSQL only" unless $set->{family} eq 'PostgreSQL';

        my $lax = DBIx::QuickORM->new(dbh => $dbh, row_class => undef, enforce_canon => 0);
        my $row = $lax->insert(t => {id => 301, name => 'a'});

        my $txn = $lax->txn;
        like(dies { $lax->delete_row('t', $row) }, qr/is no longer canonical/, "Inside a transaction delete checks canon, though the ORM turned it off");
        is($lax->delete_row('t', $row, enforce_canon => 0), 1, "unless the call turns it off");
        $txn->rollback;
        $dbh->do("DELETE FROM t WHERE id = 301");
    };

    subtest weak_and_retained => sub {
        for my $retain (0, 1) {
            my $id     = 80 + $retain;
            my $o      = DBIx::QuickORM->new(dbh => $dbh, row_class => undef, retain_cache => $retain);
            my $lookup = $o->connection->lookup;

            my $txn    = $o->txn;
            my $unused = $o->insert(t => {id => $id, name => 'x'});
            undef $unused;
            ok($lookup->lookup(t => {id => $id}), "retain_cache $retain: inside a transaction an unused row stays held");
            $txn->commit;

            if   ($retain) { ok($lookup->lookup(t  => {id => $id}), "retain_cache 1: and after the root commit") }
            else           { ok(!$lookup->lookup(t => {id => $id}), "retain_cache 0: the root commit weakens it, so it is freed") }
        }
    };

    subtest isolation => sub {
        my $family = $set->{family};
        my $levels = $family ne 'SQLite' && $family ne 'DuckDB';

        # The dialect knows its levels. One it does not have croaks, naming the level and the database.
        my $unknown = sub { $levels ? qr/^The $family dialect has no '$_[0]' isolation level\. Use 'read uncommitted', 'read committed', 'repeatable read', 'serializable', or 'server'/ : qr/^The $family dialect cannot set a transaction isolation level/ };
        like(
            dies {
                $orm->txn(sub { 1 }, isolation => [])
            },
            qr/^'isolation' must be a level name, such as 'read committed', or 'server'/,
            "A level that is not a name croaks"
        );
        my @sent;
        {
            local $dbh->{Callbacks} = {prepare => sub { push @sent => $_[1]; return }};
            like(
                dies {
                    $orm->txn(sub { 1 }, isolation => 'chaos')
                },
                $unknown->('chaos'),
                "An unknown level croaks"
            );
        }
        is(\@sent,     [], "before anything is sent");
        is($depth->(), 0,  "and opens no transaction");
        like(
            dies { DBIx::QuickORM->new(dbh => $db->connect, isolation => 'chaos') },
            $unknown->('chaos'),
            "So does an unknown ORM default, on connecting"
        );
        like(
            dies {
                $orm->txn(sub { 1 }, isolation => 'snapshot')
            },
            $unknown->('snapshot'),
            "Only SQL Server has the snapshot level"
        );

        my $outer = $orm->txn;
        like(
            dies { $orm->txn(isolation => 'serializable') },
            qr/^'isolation' is only for a root transaction, and a transaction is already open/,
            "A nested transaction cannot set a level"
        );
        is($depth->(), 1, "leaving the outer one open");
        $outer->rollback;

        # The statements each root transaction opens with.
        my $begins = sub {
            my ($o, @args) = @_;
            my @sql;
            my $h = $o->connection->dbh;
            local $h->{Callbacks} = {prepare_cached => sub { push @sql => $_[1]; return }};
            $o->txn(sub { 1 }, @args);
            pop @sql;    # COMMIT
            return \@sql;
        };

        is($orm->isolation,                        undef,     "The ORM default is undef unless given");
        is($begins->($orm, isolation => 'server'), ['BEGIN'], "'server' sends a plain BEGIN");

        unless ($levels) {
            is($begins->($orm), ['BEGIN'], "$family: the default sends nothing extra");
            like(
                dies {
                    $orm->txn(sub { 1 }, isolation => 'serializable')
                },
                qr/^The $family dialect cannot set a transaction isolation level/,
                "$family has no level to set"
            );
            is($depth->(), 0, "and opens no transaction");

            like(
                dies { DBIx::QuickORM->new(dbh => $db->connect, isolation => 'Serializable') },
                qr/^The $family dialect cannot set a transaction isolation level/,
                "$family: an ORM default level croaks on connecting"
            );
            my $fixed = DBIx::QuickORM->new(dbh => $db->connect, isolation => 'Server');
            is($fixed->isolation, 'server',  "An ORM default is kept in lower case");
            is($begins->($fixed), ['BEGIN'], "and 'server' sends a plain BEGIN");
            return;
        }

        my @rc  = $family eq 'PostgreSQL' ? ('BEGIN ISOLATION LEVEL READ COMMITTED') : ('SET TRANSACTION ISOLATION LEVEL READ COMMITTED', 'BEGIN');
        my @ser = $family eq 'PostgreSQL' ? ('BEGIN ISOLATION LEVEL SERIALIZABLE')   : ('SET TRANSACTION ISOLATION LEVEL SERIALIZABLE',   'BEGIN');
        # The MySQL family's sessions get the ORM's level on connecting, so only a level named in the call is stated.
        my $default = sub { $family eq 'PostgreSQL' ? [@_] : ['BEGIN'] };
        if ($family ne 'PostgreSQL') {
            my $single = DBIx::QuickORM->new(dbh => $db->connect);
            is($begins->($single),                                ['BEGIN'], "The MySQL family sends BEGIN alone at the session's level");
            is($begins->($single, isolation => 'read committed'), [@rc],     "and sends a level that the call names in a statement of its own, the ORM's level too");
            my $mock = mock ref($conn->dialect) => (override => [begin_sql => sub { ('SET TRANSACTION ISOLATION LEVEL BOGUS', 'BEGIN') }]);
            ok(
                dies {
                    $orm->txn(sub { 1 })
                },
                "A level the server refuses croaks"
            );
            is($depth->(), 0, "and opens no transaction");
            undef $mock;
            ok(
                lives {
                    $orm->txn(sub { $orm->insert(t => {id => 84, name => 'sync'}) })
                },
                "and the next transaction runs"
            );

            # The SET works, then the second statement fails: the call still croaks and leaves nothing behind.
            $mock = mock ref($conn->dialect) => (override => [begin_sql => sub { ('SET TRANSACTION ISOLATION LEVEL READ COMMITTED', 'SELECT nosuch()') }]);
            my ($err, $warned);
            $warned = warnings {
                $err = dies {
                    $orm->txn(sub { 1 })
                }
            };
            ok($err, "A failure after the SET croaks");
            unlike("$err", qr/out of sync/i, "and is the statement's own error");
            is($warned,    [], "with no warning");
            is($depth->(), 0,  "and opens no transaction");
            undef $mock;
            is(scalar $dbh->selectrow_array('SELECT 42'), 42, "The next statement is in sync");
        }
        is($begins->($orm),                              $default->(@rc), "A root transaction runs at read committed by default");
        is($begins->($orm, isolation => 'Serializable'), \@ser, "A level given in any case is stated instead");

        my $strict = DBIx::QuickORM->new(dbh => $db->connect, isolation => 'serializable');
        is($begins->($strict), $default->(@ser), "An ORM default is used for every root transaction");
        is($begins->($strict, isolation => 'read committed'), \@rc,      "unless the call names a level");
        is($begins->($strict, isolation => 'server'),         ['BEGIN'], "or 'server'");

        if ($family eq 'PostgreSQL') {
            my $level = sub { scalar $_[0]->connection->dbh->selectrow_array('SHOW transaction_isolation') };
            $dbh->do('SET SESSION CHARACTERISTICS AS TRANSACTION ISOLATION LEVEL REPEATABLE READ');
            is($orm->txn(sub { $level->($orm) }),                        'read committed',  "The default is in effect even when the session's default changed");
            is($orm->txn(sub { $level->($orm) }, isolation => 'server'), 'repeatable read', "'server' leaves the session's default");
            $dbh->do('SET SESSION CHARACTERISTICS AS TRANSACTION ISOLATION LEVEL READ COMMITTED');

            is($orm->txn(sub { $level->($orm) }, isolation => 'Serializable'), 'serializable', "A block runs at the level given");
            my $txn = $orm->txn(isolation => 'REPEATABLE READ');
            is($level->($orm), 'repeatable read', "So does the object form");
            $txn->rollback;
            is($strict->txn(sub { $level->($strict) }), 'serializable', "And at the ORM default");
        }

        # The level decides whether the transaction sees another session's commit. The MySQL family has no
        # way to read the open transaction's level (@@transaction_isolation is the session's), so behavior
        # is the check on every family.
        my $other = $db->connect;
        $orm->insert(t => {id => 85, name => 'before'});
        my $second_read = sub {
            $other->do("UPDATE t SET name = 'before' WHERE id = 85");
            return $orm->txn(
                sub {
                    $name_of->(85);
                    $other->do("UPDATE t SET name = 'after' WHERE id = 85");
                    return $name_of->(85);
                },
                @_,
            );
        };
        is($second_read->(isolation => 'REPEATABLE READ'), 'before', "Under repeatable read the second read sees the snapshot");
        is($second_read->(isolation => 'read committed'),  'after',  "Under read committed it sees the other session's commit");
        is($second_read->(),                               'after',  "The next transaction is back at the default, read committed");
        is($second_read->(isolation => 'server'),          'after',  "'server' runs at the session's level, which the ORM set to read committed");

        # Outside a transaction a statement runs at the session's level, which the ORM sets.
        my $session_sql = $family eq 'PostgreSQL' ? 'SHOW transaction_isolation' : 'SELECT @@session.' . $orm->connection->dialect->_isolation_variable;
        my $session     = sub { lc(scalar $_[0]->connection->dbh->selectrow_array($session_sql)) =~ tr/-/ /r };
        is($session->($orm),    'read committed', "Outside a transaction the session is at read committed by default");
        is($session->($strict), 'serializable',   "or at the ORM-wide level");
        my $server = DBIx::QuickORM->new(dbh => $db->connect, isolation => 'server');
        is($session->($server), $family eq 'PostgreSQL' ? 'read committed' : 'repeatable read', "'server' leaves the level the session started at");

        if ($family eq 'PostgreSQL') {
            # The database may start sessions at another level, so the ORM always sets it.
            my ($dbname) = $dbh->selectrow_array('SELECT current_database()');
            my $quoted = $dbh->quote_identifier($dbname);
            $dbh->do("ALTER DATABASE $quoted SET default_transaction_isolation = 'serializable'");
            my $default = DBIx::QuickORM->new(dbh => $db->connect);
            my $kept    = DBIx::QuickORM->new(dbh => $db->connect, isolation => 'server');
            is($session->($default), 'read committed', "A database that starts sessions at serializable still gets read committed");
            is($session->($kept),    'serializable',   "and 'server' leaves the database's level");
            $dbh->do("ALTER DATABASE $quoted RESET default_transaction_isolation");
        }

        # The ORM sets the level in the statement that sets up the session, so connecting sends no extra statement.
        my @done;
        my $watched = $db->connect;
        $watched->{Callbacks} = {do => sub { push @done => $_[1]; return }};
        DBIx::QuickORM->new(dbh => $watched, isolation => 'repeatable read')->connection;
        delete $watched->{Callbacks};
        my $setup = $family eq 'PostgreSQL' ? qr/^SELECT set_config.*; SET SESSION CHARACTERISTICS AS TRANSACTION ISOLATION LEVEL REPEATABLE READ$/ : qr/^SET NAMES .*, (?:transaction|tx)_isolation = 'REPEATABLE-READ'$/;
        is(\@done, [match $setup], "Connecting sets the level in the one request that sets up the session");
    };

    subtest retry => sub {
        my $fail = sub { die DBIx::QuickORM::Exception::DB->new(kind => $_[0], message => "injected $_[0]\n") };

        my $tries = 0;
        my @out   = $orm->txn(
            sub {
                $tries++;
                $orm->insert(t => {id => 100 + $tries, name => "try $tries"});
                $fail->('deadlock') if $tries < 3;
                return 'done';
            },
            retry => 2,
        );
        is(\@out,                               ['done'],                "A retried block returns what its last run returned");
        is($tries,                              3,                       "A retriable database error runs the block again, up to the retry count");
        is([map { $name_of->($_) } 101 .. 103], [undef, undef, 'try 3'], "each failed run rolled back");

        $tries = 0;
        is(
            dies {
                $orm->txn(sub { $tries++; $fail->('serialization_failure') }, retry => 2)
            },
            "injected serialization_failure\n",
            "Past the count the error is rethrown"
        );
        is($tries, 3, "after the last retry");

        {
            my $begun = 0;
            my $mock  = mock 'DBIx::QuickORM::Dialect' => (around => [begin_root => sub { my $orig = shift; $fail->('deadlock') unless $begun++; $orig->(@_) }]);
            $tries = 0;
            is($orm->txn(sub { ++$tries }, retry => 1), 1, "A retriable error opening the transaction is retried too");
            is($begun,                                  2, "with a new BEGIN");
        }

        for my $case (['unique_violation', "a database error that is not retriable"], [undef, "one of unknown kind"]) {
            my ($kind, $name) = @$case;
            $tries = 0;
            ok(
                dies {
                    $orm->txn(sub { $tries++; die DBIx::QuickORM::Exception::DB->new(kind => $kind, message => "x\n") }, retry => 2)
                },
                "$name dies"
            );
            is($tries, 1, "$name is not retried");
        }

        $tries = 0;
        ok(
            dies {
                $orm->txn(sub { $tries++; die "plain\n" }, retry => 2)
            },
            "Nor is a plain exception"
        );
        is($tries, 1, "which runs once");

        $tries = 0;
        ok(
            dies {
                $orm->txn(retry => 2, sub { $tries++; die "plain\n" })
            },
            "The block may come last"
        );
        is($tries,                                                 1,           "after the named arguments");
        is($orm->txn(retry => 1, sub { 'last' }),                  'last',      "and its result comes back");
        is($orm->connection->txn(retry => 1, sub { 'conn last' }), 'conn last', "on a Connection too");

        like(dies { $orm->txn(retry => 1) }, qr/^'retry' needs a block/, "retry needs a block");
        like(
            dies {
                $orm->txn(sub { 1 }, retry => 1, sub { 2 })
            },
            qr/^txn\(\) takes one block, first or last/,
            "Two blocks croak"
        );
        like(dies { $orm->txn('retry') }, qr/^txn\(\) takes one block, first or last/, "and so does a name with no value");
        like(
            dies {
                $orm->connection->txn(sub { 1 }, retry => 1, sub { 2 })
            },
            qr/^txn\(\) takes one block, first or last/,
            "on a Connection too"
        );
        is($orm->connection->txn(isolation => 'server', sub { 'iso last' }), 'iso last', "A Connection takes isolation before the block");
        like(
            dies {
                $orm->txn(sub { 1 }, retry => 'x')
            },
            qr/^'retry' must be a count of retries/,
            "and a count"
        );
        like(
            dies {
                $orm->txn(sub { 1 }, retry => "\x{663}")
            },
            qr/^'retry' must be a count of retries/,
            "and only ASCII digits"
        );

        my $outer = $orm->txn;
        like(
            dies {
                $orm->txn(sub { 1 }, retry => 1)
            },
            qr/^'retry' is only for a root transaction, and a transaction is already open/,
            "retry croaks inside another transaction"
        );
        is($depth->(), 1, "leaving the outer one open");
        $outer->rollback;
    };

    subtest retry_isolation => sub {
        skip_all "PostgreSQL only" unless $set->{family} eq 'PostgreSQL';

        my (@begins, $tries);
        my $watch = on_execute { push @begins => $_[0] if $_[0] =~ m/^BEGIN/ };
        my @out   = $orm->txn(
            sub {
                die DBIx::QuickORM::Exception::DB->new(kind => 'serialization_failure', message => "injected\n") if ++$tries < 3;
                return 'done';
            },
            retry     => 2,
            isolation => 'serializable',
        );
        undef $watch;

        is(\@out,      ['done'],                                     "The block succeeded on its third run");
        is(\@begins,   [('BEGIN ISOLATION LEVEL SERIALIZABLE') x 3], "and each run began at the level given");
        is($depth->(), 0,                                            "leaving no transaction open");
    };

    subtest read_then_write_overwrites => sub {
        # SQLite locks the file against the other writer while the transaction reads, and DuckDB has no second connection.
        skip_all "PostgreSQL, MySQL, and MariaDB only" unless $set->{family} =~ m/^(?:PostgreSQL|MySQL|MariaDB)$/;

        my $rows  = DBIx::QuickORM->new(dbh => $dbh);
        my $other = $db->connect;
        $rows->insert(t => {id => 310, name => '1'});

        # Another session commits '500' just as the transaction's UPDATE runs, after its read.
        my $updates = 0;
        my $watch   = on_execute { $other->do("UPDATE t SET name = '500' WHERE id = 310") if $_[0] =~ m/^\s*UPDATE/i && !$updates++ };
        ok(
            lives {
                $rows->txn(sub {
                    my $row = $rows->find(t => 310);
                    $row->update({name => $row->field('name') + 1});
                });
            },
            "The transaction commits"
        );
        undef $watch;

        is($other->selectrow_array("SELECT name FROM t WHERE id = 310"), '2', "$set->{family}: at the default isolation level the read-then-write overwrites the other session's value without an error");
        $dbh->do("DELETE FROM t WHERE id = 310");
    };

    subtest failed_statement => sub {
        my $FAILED = qr/^A statement in the transaction opened at \Q$FILE\E line \d+ failed, so the transaction can only be rolled back/;
        my $ROLLED = qr/^The transaction opened at \Q$FILE\E line \d+ was rolled back instead of committed, since a statement in it failed/;
        my $dup    = sub { $orm->insert(t => {id => 200, name => 'dup'}) };
        $orm->insert(t => {id => 200, name => 'taken'});

        my ($row, $after);
        my $err = dies {
            $orm->txn(sub {
                $row = $orm->insert(t => {id => 201, name => 'kept?'});
                ok(dies { $dup->() }, "A duplicate key fails");
                $after = dies { $orm->insert(t => {id => 202, name => 'x'}) };
                return 1;
            });
        };
        like($after, $FAILED, "Once a statement failed, the next one croaks naming the transaction");
        like($err,   $ROLLED, "A block that caught the error and returned: the commit croaks");
        is($depth->(),      0,     "the transaction is closed");
        is($name_of->(201), undef, "by rolling back");
        ok(!$canon->($row), "so its rows are not canon");

        my $txn = $orm->txn;
        ok(dies { $dup->() }, "Object form: a duplicate key fails");
        like($txn->failed,                                 qr/./,   "and marks the transaction failed with the error");
        like(dies { $orm->handle('t')->all },              $FAILED, "a read croaks");
        like(dies { $orm->refresh_row('t', {id => 200}) }, $FAILED, "so does a refresh");
        like(dies { $txn->commit },                        $ROLLED, "commit rolls back and croaks");
        is($depth->(), 0, "and closes it");

        $txn = $orm->txn;
        ok(dies { $dup->() }, "Another failure");
        is($txn->rollback,                                                       1,      "and a rollback is allowed");
        is($orm->txn(sub { $orm->insert(t => {id => 203, name => 'next'}); 1 }), 1,      "The next transaction runs as usual");
        is($name_of->(203),                                                      'next', "and commits");

        return unless $savepoints;

        $orm->txn(sub {
            $orm->insert(t => {id => 204, name => 'outer'});
            ok(
                dies {
                    $orm->txn(sub { $dup->() })
                },
                "A failure inside a nested transaction"
            );
            $orm->insert(t => {id => 205, name => 'after'});
        });
        is([map { $name_of->($_) } 204, 205], ['outer', 'after'], "rolls back only the savepoint; the outer transaction goes on and commits");

        # A deadlock or serialization error inside a savepoint takes the same path as this statement error.
        my $outer = $orm->txn;
        my $sp    = $orm->txn;
        ok(dies { $dup->() },        "A failure inside a savepoint");
        ok(!defined($outer->failed), "marks only the innermost transaction");
        like(dies { $orm->insert(t => {id => 206, name => 'x'}) }, $FAILED, "and blocks every other statement");
        like(dies { $orm->txn },                                   $FAILED, "a new savepoint included");
        $sp->rollback;
        $orm->insert(t => {id => 206, name => 'recovered'});
        $outer->commit;
        is($name_of->(206), 'recovered', "Rolling the savepoint back clears the mark");

        $orm->txn(sub {
            is($orm->find_or_insert(t => {id => 200, name => 'dup'})->{id}, 200, "find_or_insert finds inside a transaction");
            is($orm->find_or_insert(t => {id => 207, name => 'new'})->{id}, 207, "and inserts");
        });
        is($name_of->(207), 'new', "and the transaction commits");

        return if $set->{family} eq 'SQLite';    # a second session cannot write while the transaction reads

        # Another session inserts the row between find_or_insert's find and its insert.
        my $other = $db->connect;
        my $race  = on_execute { $other->do("INSERT INTO t (id, name) VALUES (208, 'theirs')") if $_[0] =~ m/^INSERT/ && !$other->selectrow_array('SELECT 1 FROM t WHERE id = 208') };
        $orm->txn(sub {
            is($orm->find_or_insert(t => {id => 208, name => 'mine'})->{name}, 'theirs', "find_or_insert whose insert fails inside a transaction finds the other session's row");
            $orm->insert(t => {id => 209, name => 'goes on'});
        });
        undef $race;
        is($name_of->(209), 'goes on', "and the transaction goes on and commits");
    };

    subtest two_orms_on_one_handle => sub {
        my %orm = (first => $orm, second => DBIx::QuickORM->new(dbh => $dbh, row_class => undef));
        for my $which (qw/first second first/) {
            my $err = dies {
                $orm{$which}->txn(sub {
                    eval { $orm{$which}->insert(t => {id => 200, name => 'dup'}) };
                    1;
                });
            };
            like($err, qr/^The transaction opened at \Q$FILE\E line \d+ was rolled back instead of committed/, "The $which ORM notices a failed statement");
        }
    };

    subtest retry_real_conflict => sub {
        my $family = $set->{family};
        skip_all "DuckDB lets one connection at a time open the database file, so no second session can conflict" if $family eq 'DuckDB';

        my $other = $db->connect;
        $orm->insert(t => {id => 90, name => 'start'});

        # Each family makes the ORM's first run of the block fail with a real retriable error from a second session.
        my ($kind, $prepare, $release, $block, @iso);
        if ($family eq 'PostgreSQL') {
            $kind    = 'serialization_failure';
            @iso     = (isolation => 'serializable');
            $prepare = $release = sub { };
            $block   = sub {
                my ($try) = @_;
                my $row = $orm->refresh_row('t', {id => 90}, cache => 0);
                $other->do("UPDATE t SET name = 'other' WHERE id = 90") if $try == 1;
                $orm->update_row('t', $row, {name => "mine $try"});
            };
        }
        else {
            $kind = 'lock_timeout';
            if ($family eq 'SQLite') {
                $dbh->sqlite_busy_timeout(50);
                $prepare = sub { $other->do('BEGIN IMMEDIATE') };
            }
            else {
                $dbh->do('SET SESSION innodb_lock_wait_timeout = 1');
                $prepare = sub { $other->do('BEGIN'); $other->do("UPDATE t SET name = 'locked' WHERE id = 90") };
            }
            $release = sub { $other->do('ROLLBACK') };
            $block   = sub {
                my ($try) = @_;
                $release->() if $try == 2;
                $orm->update_row('t', {id => 90}, {name => "mine $try"}, enforce_canon => 0);
            };
        }

        $prepare->();
        my $err = dies {
            $orm->txn(sub { $block->(1) }, @iso)
        };
        $release->();
        isa_ok($err, ['DBIx::QuickORM::Exception::DB'], "The conflict raises a database error");
        is($err->kind,      $kind, "of kind $kind");
        is($err->retriable, 1,     "which is retriable");

        $prepare->();
        my $tries = 0;
        $orm->txn(sub { $block->(++$tries) }, retry => 3, @iso);
        is($tries,         2,        "With retry, the block runs again after the conflict");
        is($name_of->(90), 'mine 2', "and its second run commits");
    };

    subtest deadlock_in_a_savepoint => sub {
        # InnoDB rolls back the whole transaction on a deadlock, savepoints included, on MySQL, MariaDB, and Percona.
        skip_all "MySQL and MariaDB only" unless $set->{family} =~ m/^(?:MySQL|MariaDB)$/;

        my $own = $db->connect;
        $own->do("CREATE TABLE dl (id INTEGER NOT NULL PRIMARY KEY, name VARCHAR(20))");
        my $rows = DBIx::QuickORM->new(dbh => $own, row_class => undef, rescan => 1);
        $rows->insert(dl => {id => $_, name => 'start'}) for 700 .. 720;

        pipe(my $from_child,  my $to_parent) or die "Could not pipe: $!";
        pipe(my $from_parent, my $to_child)  or die "Could not pipe: $!";
        my ($caught, $next, @warnings);
        local $SIG{__WARN__} = sub { push @warnings => @_ };
        my $err = dies {
            $rows->txn(sub {
                $rows->insert(dl => {id => 730, name => 'before'});
                $rows->handle('dl')->where({id => 701})->update({name => 'mine'});

                # The other session locks more rows, so InnoDB picks this transaction as the victim.
                my $pid = fork // die "Could not fork: $!";
                unless ($pid) {
                    close($from_child);
                    close($to_child);
                    my $ok = eval {
                        my $other = $db->connect;
                        $other->{AutoCommit} = 0;
                        $other->do("UPDATE dl SET name = 'other' WHERE id = ?", undef, $_) for 702 .. 720;    # one key each, so no scan locks row 701
                        print $to_parent "locked\n";
                        close($to_parent);
                        <$from_parent>;
                        my $until = time + 30;
                        sleep 0.05 until time > $until || $other->selectrow_array("SELECT COUNT(*) FROM information_schema.innodb_trx WHERE trx_state = 'LOCK WAIT'");
                        $other->do("UPDATE dl SET name = 'other' WHERE id = 701");
                        $other->commit;
                        1;
                    };
                    print STDERR "The other session failed: $@" unless $ok;
                    POSIX::_exit($ok ? 0 : 1);
                }
                close($to_parent);
                close($from_parent);
                <$from_child>;
                print $to_child "go\n";
                close($to_child);
                $caught = dies {
                    $rows->txn(sub { $rows->handle('dl')->where({id => 702})->update({name => 'mine'}) })
                };
                waitpid($pid, 0);
                $next = dies { $rows->insert(dl => {id => 731, name => 'after'}) };
            });
        };

        is($?,                            0,          "The other session commits");
        is(ref($caught) && $caught->kind, 'deadlock', "The nested transaction dies with the deadlock");
        is(\@warnings,                    [],         "with no warning");
        like($next, qr/^A statement in the transaction opened at \Q$FILE\E line \d+ failed, so the transaction can only be rolled back\./, "The outer transaction refuses the next statement");
        like($err,  qr/was rolled back instead of committed/,                                                                              "and its commit croaks");
        is($own->selectcol_arrayref('SELECT id FROM dl WHERE id >= 730 ORDER BY id'), [],      "Nothing the transaction wrote was stored");
        is(scalar($own->selectrow_array('SELECT name FROM dl WHERE id = 701')),       'other', "and the other session's write is kept");
    };
};

done_testing;
