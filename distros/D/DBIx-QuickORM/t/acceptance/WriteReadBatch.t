# Test origin: AI
use Test2::V0;
use lib 't/lib';

use DBI;
use DBIx::QuickORM;
use DBIx::QuickORM::Test qw/do_for_all_dbs on_execute/;
use DBIx::QuickORM::Value qw/sql/;

# Where a write has no RETURNING, the MySQL family reads its row back with the write and a SELECT ... FOR UPDATE in
# one multi-statement batch. Every database sends one statement per write by default. The rest checks the batch's
# SQL, its locking and errors, the keys it selects by, multi_statements, and the session settings that go with it.

my %AUTO_PK = (
    PostgreSQL => 'SERIAL PRIMARY KEY',
    MySQL      => 'INTEGER AUTO_INCREMENT PRIMARY KEY',
    MariaDB    => 'INTEGER AUTO_INCREMENT PRIMARY KEY',
    SQLite     => 'INTEGER PRIMARY KEY AUTOINCREMENT',
    DuckDB     => "INTEGER PRIMARY KEY DEFAULT nextval('items_seq')",
);

do_for_all_dbs {
    my ($db, $set) = @_;
    my $family = $set->{family};
    my $mysql  = $family eq 'MySQL' || $family eq 'MariaDB';

    my $dbh = $db->connect;
    $dbh->do("CREATE SEQUENCE items_seq") if $family eq 'DuckDB';
    $dbh->do("CREATE TABLE items (id $AUTO_PK{$family}, name VARCHAR(40) NOT NULL UNIQUE, qty INTEGER DEFAULT 7)");

    # Runs the code, and returns the SQL of each statement it sent.
    my $sent = sub {
        my ($code) = @_;
        my @sql;
        my $guard = on_execute { push @sql => $_[0] };
        $code->();
        return \@sql;
    };

    subtest every_dialect => sub {
        my $orm = DBIx::QuickORM->new(dbh => $dbh, multi_statements => 1);
        my $row;
        is(scalar(@{$sent->(sub { $row = $orm->insert(items => {name => 'ann'}) })}), 1,                                    "An insert sends one statement");
        is($row->row_data,                                                            {id => T(), name => 'ann', qty => 7}, "and reads the row back with the database's defaults");
        is(scalar(@{$sent->(sub { $row->update({qty => sql('qty + 1')}) })}),         1,                                    "An update sends one statement");
        is($row->row_data->{qty},                                                     8,                                    "and reads back the value sql() computed");

        my $multi = $orm->connection->dialect->maybe_enable_multi_statements($db->connect);
        is($multi, $mysql ? 1 : 0, "maybe_enable_multi_statements() returns " . ($mysql ? 1 : 0) . " on $family");

        return unless $mysql;
        my $off = DBIx::QuickORM->new(dbh => $dbh, multi_statements => 0, read_back => [qw/returning batch load/]);
        my $ret = $off->connection->dialect->supports_returning_insert;
        is(scalar(@{$sent->(sub { $row = $off->insert(items => {name => 'bo'}) })}), $ret ? 1 : 2, "With multi_statements => 0, an insert without RETURNING reads with a second statement");
        is(scalar(@{$sent->(sub { $row->update({qty => 9}) })}),                     2,            "and so does an update");
    };

    return unless $mysql;

    my $returning_insert = $family eq 'MariaDB';
    $dbh->do("CREATE TABLE uids (id CHAR(36) NOT NULL PRIMARY KEY, val VARCHAR(20), extra VARCHAR(20) DEFAULT 'x')");
    $dbh->do("CREATE TABLE pairs (a INTEGER NOT NULL, b INTEGER NOT NULL, val VARCHAR(20), extra VARCHAR(20) DEFAULT 'y', PRIMARY KEY (a, b))");
    $dbh->do("CREATE TABLE ticks (id INTEGER NOT NULL PRIMARY KEY, n INTEGER NOT NULL)");
    my $orm = DBIx::QuickORM->new(dbh => $dbh, rescan => 1, multi_statements => 1);

    # A second session, which gives up on a lock after a second.
    my $other = $db->connect('quickdb', AutoCommit => 1, RaiseError => 1, PrintError => 0);
    $other->do('SET SESSION innodb_lock_wait_timeout = 1');

    subtest shape => sub {
        my $row;
        my $sql = $sent->(sub { $row = $orm->insert(items => {name => 'cy'}) });
        is(scalar(@$sql), 1, "One execute per insert");
        if ($returning_insert) {
            like($sql->[0], qr/^INSERT INTO `items` .* RETURNING /, "MariaDB keeps INSERT ... RETURNING");
        }
        else {
            like($sql->[0], qr/^BEGIN; INSERT INTO `items` \(`name`\) VALUES \(\?\); SELECT `id`, `name`, `qty` FROM `items` WHERE `id` = LAST_INSERT_ID\(\) FOR UPDATE; COMMIT$/, "In autocommit the insert batch is BEGIN, the INSERT, the SELECT by LAST_INSERT_ID() FOR UPDATE, and COMMIT");
        }

        $sql = $sent->(sub { $row->update({qty => 1}) });
        is(scalar(@$sql), 1, "One execute per update");
        like($sql->[0], qr/^BEGIN; UPDATE `items` SET `qty` = \? WHERE `id` = \?; SELECT `id`, `name`, `qty` FROM `items` WHERE `id` = \? FOR UPDATE; COMMIT$/, "In autocommit the update batch is BEGIN, the UPDATE, the SELECT by key FOR UPDATE, and COMMIT");

        $orm->txn(sub {
            $row->refresh;    # a row read outside the transaction is not canonical in it
            $sql = $sent->(sub { $row->update({qty => 2}) });
            like($sql->[0], qr/^UPDATE `items` SET `qty` = \? WHERE `id` = \?; SELECT `id`, `name`, `qty` FROM `items` WHERE `id` = \? FOR UPDATE$/, "In a transaction the batch is the UPDATE and the SELECT");

            $orm->txn(sub {
                $sql = $sent->(sub { my $di = $orm->insert(items => {name => 'di'}) });
                like($sql->[0], $returning_insert ? qr/RETURNING/ : qr/^INSERT INTO `items` \(`name`\) VALUES \(\?\); SELECT .* FOR UPDATE$/, "and so is a savepoint's insert");
            });
        });
        is($row->row_data->{qty}, 2, "The row holds what the batch read");
    };

    subtest sql_key => sub {
        my $row;
        my $sql = $sent->(sub { $row = $orm->insert(items => {id => sql('50'), name => 'sqlkey'}, read_back => [qw/returning batch load/]) });
        is($row->row_data, {id => 50, name => 'sqlkey', qty => 7}, "An insert that sets an AUTO_INCREMENT key with sql() reads back that row");
        is(scalar(@$sql),  $returning_insert ? 1 : 2,              "with RETURNING, or else, since the batch does not apply, the INSERT and a second query");
        ok(!grep({ m/LAST_INSERT_ID/ } @$sql), "never by LAST_INSERT_ID(), which ignores the key");
    };

    subtest pending_async => sub {
        my $row = $orm->insert(items => {name => 'pen'});
        my $it  = $orm->handle('items')->async->iter;
        my $err;
        is(
            warnings {
                $err = dies { $row->update({qty => 11}) }
            },
            [],
            "A batch while an async query is pending gives no warning"
        );
        like($err, qr/^An async query is still pending on this connection\. Collect its iterator/, "and croaks that the query is pending");
        $it->all;
        is($row->update({qty => 12})->row_data->{qty}, 12, "Once the query is collected, the batch runs");
    };

    subtest failed_read => sub {
        my $row  = $orm->insert(items => {name => 'rex'});
        my $fail = 1;
        my $mock = mock 'DBIx::QuickORM::Connection' => (
            around => [
                _fetch => sub {
                    my $orig = shift;
                    die "fetch failed\n" if $fail-- > 0;
                    return $orig->(@_);
                },
            ],
        );
        my $err;
        is(
            warnings {
                $err = dies { $row->update({qty => 21}) }
            },
            [],
            "A failure after the batch is sent gives no warning"
        );
        like($err, qr/^fetch failed\n/, "and the original error is rethrown");
        ok(!grep({ $_->{Active} } values %{$orm->connection->dbh->{CachedKids} // {}}), "No cached statement is left with results to read");
        undef $mock;
        is($row->update({qty => 22})->row_data->{qty}, 22, "The same cached batch runs again on the connection");
    };

    subtest lock => sub {
        my $row = $orm->insert(items => {name => 'ed'});
        my ($sql, $err);
        $orm->txn(sub {
            $row->refresh;
            $sql = $sent->(sub { $row->update({qty => 3}) });
            $err = dies { $other->do('UPDATE items SET qty = 0 WHERE id = ?', undef, $row->field('id')) };
        });
        unlike($sql->[0], qr/^BEGIN/, "Inside a transaction the batch opens none of its own");
        like($err, qr/Lock wait timeout/, "and another session cannot write the row before the transaction ends");
        is($other->selectrow_array('SELECT qty FROM items WHERE id = ?', undef, $row->field('id')), 3, "The other session reads the committed value");
    };

    subtest errors => sub {
        my $ann   = $orm->insert(items => {name => 'amy'});
        my $count = sub { $other->selectrow_array('SELECT COUNT(*) FROM items') };

        my $err = dies { $orm->update_row(items => $orm->insert(items => {name => 'fay'}), {name => 'amy'}) };
        isa_ok($err, 'DBIx::QuickORM::Exception::DB');
        is($err->kind, 'unique_violation', "classified as before");

        my $before = $count->();
        my $gus    = $orm->insert(items => {name => 'gus'}, read_back => ['as_given']);
        is($count->(), $before + 1, "No transaction is left open: the next autocommit write is committed");

        $err = dies { $orm->insert(items => {id => $ann->field('id'), name => 'hal'}) };
        is($err->kind, 'unique_violation', "A failed insert throws the classified error");
        $before = $count->();
        my $ida = $orm->insert(items => {name => 'ida'}, read_back => ['as_given']);
        is($count->(), $before + 1, "and leaves no transaction open either");
    };

    subtest keys => sub {
        $orm->insert(items => {name => 'jan'});    # so LAST_INSERT_ID() holds another key
        my $sql = $sent->(sub { is($orm->insert(items => {id => 1000, name => 'jo'})->row_data, {id => 1000, name => 'jo', qty => 7}, "A key given for an AUTO_INCREMENT column reads back that row") });
        like($sql->[0], $returning_insert ? qr/RETURNING/ : qr/WHERE `id` = \? FOR UPDATE/, "by the key given, never LAST_INSERT_ID()");

        is($orm->insert(items => {id => 0, name => 'zero'})->row_data,        {id => 0, name => 'zero', qty => 7}, "A given 0 is stored as 0");
        is($dbh->selectrow_array("SELECT id FROM items WHERE name = 'zero'"), 0,                                   "in the database too");

        my $uid = '018f2c4e-6b1a-7c3d-9e8f-0a1b2c3d4e5f';
        my $u   = $orm->insert(uids => {id => $uid, val => 'v'});
        is($u->row_data,                       {id => $uid, val => 'v', extra => 'x'}, "A UUID key reads back its row");
        is($u->update({val => 'w'})->row_data, {id => $uid, val => 'w', extra => 'x'}, "and so does its update");

        my $p = $orm->insert(pairs => {a => 1, b => 2, val => 'p'});
        is($p->row_data,                   {a => 1, b => 2, val => 'p', extra => 'y'}, "A compound key reads back its row");
        is($p->update({b => 3})->row_data, {a => 1, b => 3, val => 'p', extra => 'y'}, "and an update that changes it reads by the new key");
    };

    subtest cas => sub {
        my $row = $orm->insert(items => {name => 'kim'});
        my $id  = $row->field('id');
        $orm->insert(items => {id => 6000, name => 'other'});
        $dbh->do("UPDATE items SET name = 'elsewhere' WHERE id = ?", undef, $id);

        my $got;
        my $sql = $sent->(sub { $got = $orm->update_row(items => $row, {id => 6000, name => 'lou'}, cas => ['name']) });
        is(scalar(@$sql), 1,     "A cas miss sends one batch");
        is($got,          undef, "and returns undef, though the SELECT by the new key found a row");

        $row->refresh;
        $got = $orm->update_row(items => $row, {id => 7000, name => 'max'}, cas => ['name']);
        is($got->row_data, {id => 7000, name => 'max', qty => 7}, "A cas hit that changes the key reads the row back by the new key");
    };

    subtest server_prepare => sub {
        my $sp = DBIx::QuickORM->new(connect => sub { $db->connect('quickdb', AutoCommit => 1, RaiseError => 1, mariadb_server_prepare => 1) }, multi_statements => 1);
        ok($sp->connection->dbh->{mariadb_server_prepare}, "The handle prepares on the server");
        my $row = $sp->insert(items => {name => 'ned'});
        is($row->update({qty => 4})->row_data, {id => T(), name => 'ned', qty => 4}, "and the batch still works on it");
    };

    subtest multi_statements => sub {
        my $setting = sub { $_[0]->connection->dbh->{mariadb_multi_statements} ? 1 : 0 };

        my $sql = $sent->(sub { DBIx::QuickORM->new(dbh => $db->connect, multi_statements => 0) });
        ok(!grep({ m/SELECT 1; SELECT 2/ } @$sql), "0 never checks");
        is($setting->(DBIx::QuickORM->new(dbh => $db->connect, multi_statements => 0)), 0, "and never turns them on");

        my $auto = DBIx::QuickORM->new(connect => sub { $db->connect }, multi_statements => 'auto');
        is($setting->($auto), 1, "'auto' turns them on when the check passes");
        $sql = $sent->(sub { $auto->reconnect });
        is(scalar(grep { m/^SELECT 1; SELECT 2$/ } @$sql), 1, "and every new connection checks again");

        # A real server accepts the check, so it is refused here.
        my $refuse = mock 'DBI::db' => (
            around => [
                prepare => sub {
                    my $orig = shift;
                    die "refused\n" if $_[1] eq 'SELECT 1; SELECT 2';
                    return $orig->(@_);
                },
            ],
        );

        like(dies { DBIx::QuickORM->new(dbh => $db->connect, multi_statements => 1) }, qr/Multi-statements could not be enabled on this connection\. DBD::MariaDB 1\.23.*The error: refused/s, "1 croaks when the check fails");

        my $quiet;
        is(warnings { $quiet = DBIx::QuickORM->new(dbh => $db->connect, multi_statements => 'auto', read_back => [qw/returning batch load/]) }, [], "'auto' is quiet when the check fails");
        is($setting->($quiet),                                                                                                                  0,  "and turns multi-statements off again");

        my $refused = $db->connect;
        is($quiet->connection->dialect->maybe_enable_multi_statements($refused), 0, "maybe_enable_multi_statements() returns 0 when the check fails");
        ok(!$refused->{mariadb_multi_statements}, "and leaves multi-statements off");
        my $row = $quiet->insert(items => {name => 'oli'});
        is(scalar(@{$sent->(sub { $row->update({qty => 5}) })}), 2, "Writes then skip 'batch' for the next read_back entry");

        my $plain;
        is(
            warnings {
                $plain = DBIx::QuickORM->new(connect => sub { $db->connect })
            },
            [],
            "With multi_statements not given, nothing warns"
        );
        is($setting->($plain), 0, "and multi-statements stay off, since the default is 0");
    };

    subtest mark_deleted => sub {
        skip_all "MariaDB deletes with RETURNING" if $family eq 'MariaDB';

        my @rows = map { $orm->insert(items => {name => "del$_", qty => 50}) } 1 .. 5;
        my $mock = mock ref($orm->connection->dialect) => (override => [bind_limit => sub { 2 }]);
        my $sql  = $sent->(sub { is($orm->handle('items')->where({qty => 50})->delete(mark_deleted => 1), 5, "mark_deleted deletes every row selected") });
        my @del  = grep { m/^DELETE/ } @$sql;
        is(scalar(@del), 3, "in statements under the bind limit");
        like($del[0], qr/^DELETE FROM `items` WHERE `id` IN \(\?, \?\)$/, "each by the keys selected, not the original condition");
        ok(!grep({ !$_->was_deleted } @rows), "and marks every row");

        undef $mock;
        $orm->insert(pairs => {a => 9, b => $_, val => 'gone'}) for 1, 2;
        $sql = $sent->(sub { $orm->handle('pairs')->where({val => 'gone'})->delete(mark_deleted => 1) });
        like((grep { m/^DELETE/ } @$sql)[0], qr/^DELETE FROM `pairs` WHERE \(`a`, `b`\) IN \(\(\?, \?\), \(\?, \?\)\)$/, "A compound key deletes by its pairs");
    };

    subtest sql_mode => sub {
        my $modes = sub {
            +{map { $_ => 1 } split m/,/, $_[0]->selectrow_array('SELECT @@session.sql_mode')};
        };
        my $fresh = $db->connect;
        my $was   = $modes->($fresh);
        DBIx::QuickORM->new(dbh => $fresh);
        is($modes->($fresh), {%$was, NO_AUTO_VALUE_ON_ZERO => 1}, "The session keeps its sql_mode and adds NO_AUTO_VALUE_ON_ZERO");

        my $empty = $db->connect;
        $empty->do("SET SESSION sql_mode = ''");
        DBIx::QuickORM->new(dbh => $empty);
        is($empty->selectrow_array('SELECT @@session.sql_mode'), 'NO_AUTO_VALUE_ON_ZERO', "An empty sql_mode becomes NO_AUTO_VALUE_ON_ZERO alone");
    };

    subtest retry_1020 => sub {
        skip_all "Only MariaDB raises 1020" unless $family eq 'MariaDB';
        # Older servers, such as 10.6 before 10.6.18, have no such variable, and reading it is an error there.
        my $snapshot;
        eval {
            local $dbh->{PrintError} = 0;
            ($snapshot) = $dbh->selectrow_array('SELECT @@innodb_snapshot_isolation');
            1;
        } or do {
            die $@ unless $@ =~ /Unknown system variable/;
        };
        skip_all "innodb_snapshot_isolation is off or missing" unless $snapshot;

        $orm->insert(ticks => {id => 1, n => 0});
        my $tries = 0;
        $orm->txn(
            retry     => 1,
            isolation => 'repeatable read',
            sub {
                $tries++;
                my $tick = $orm->find(ticks => 1);    # the snapshot
                $other->do('UPDATE ticks SET n = n + 10 WHERE id = 1') if $tries == 1;
                $tick->update({n => sql('n + 1')});
            },
        );
        is($tries,                                                    2,  "A write that finds the row changed since the snapshot (1020) is retried");
        is($dbh->selectrow_array('SELECT n FROM ticks WHERE id = 1'), 11, "and the retry writes over the other session's change");
    };

    # Keep this subtest last: it turns on the server's grant checks, which later connections as root may fail.
    subtest error_after_write => sub {
        # A session that may write qty, and may insert into the secret column but not read it. The batch's UPDATE runs, then its
        # SELECT of every field fails on the server.
        $dbh->do("CREATE TABLE secrets (id INTEGER NOT NULL PRIMARY KEY, qty INTEGER, secret INTEGER)");
        $dbh->do("INSERT INTO secrets VALUES (1, 1, 1), (2, 1, 1)");
        $dbh->do("FLUSH PRIVILEGES");    # QuickDB starts the server without grant checks, and this turns them on
        $dbh->do("CREATE USER 'qorm_lim'\@'localhost' IDENTIFIED BY 'pw'");
        $dbh->do("GRANT SELECT (id, qty), UPDATE (qty), INSERT (secret) ON secrets TO 'qorm_lim'\@'localhost'");
        my $lim;
        $db->do_in_env(sub { $lim = DBI->connect($db->connect_string, 'qorm_lim', 'pw', {AutoCommit => 1, RaiseError => 1, PrintError => 0}) });

        my $orm    = DBIx::QuickORM->new(dbh => $lim);
        my $qty    = sub { $dbh->selectrow_array('SELECT qty FROM secrets WHERE id = ?', undef, $_[0]) };
        my $denied = qr/SELECT command denied/;
        my $write  = sub { my ($id, $from, $to, @opts) = @_; $orm->update_row(secrets => {id => $id, qty => $from}, {qty => $to}, enforce_canon => 0, @opts) };

        my $err = dies { $write->(1, 1, 5) };
        like($err, $denied, "In autocommit, an error after the write is rethrown");
        is($qty->(1), 1, "and the write is rolled back");
        $write->(1, 1, 6, read_back => ['as_given']);
        is($qty->(1), 6, "No transaction is left open: the next autocommit write is committed");

        my $outer = $orm->txn;
        $write->(2, 1, 7, read_back => ['as_given']);
        my $inner = $orm->txn;
        like(dies { $write->(2, 7, 8) }, $denied, "Inside a savepoint the error is rethrown");
        ok($inner->failed,  "and the savepoint is marked failed");
        ok(!$outer->failed, "but the outer transaction is not");
        $inner->rollback;
        $write->(2, 7, 9, read_back => ['as_given']);
        $outer->commit;
        is($qty->(2), 9, "Once the savepoint rolls back, the outer transaction writes and commits");
    };
};

done_testing;
