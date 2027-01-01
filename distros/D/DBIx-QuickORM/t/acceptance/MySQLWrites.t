# Test origin: AI
use Test2::V0;
use lib 't/lib';

use DBI;
use DBIx::QuickORM;
use DBIx::QuickORM::Test qw/do_for_all_dbs on_execute/;
use DBIx::QuickORM::Value qw/sql/;

# Writes on the MySQL family: the keys used to read inserted rows back, compare-and-swap, the session's sql_mode, and errors.

do_for_all_dbs {
    my ($db, $set) = @_;
    my $family = $set->{family};
    return pass("Only for the MySQL family") unless $family eq 'MySQL' || $family eq 'MariaDB';

    my $dbh = $db->connect;
    $dbh->do("CREATE TABLE items (id INTEGER AUTO_INCREMENT PRIMARY KEY, name VARCHAR(40) NOT NULL UNIQUE, qty INTEGER DEFAULT 7)");

    # Runs the code, and returns the SQL of each statement it sent.
    my $sent = sub {
        my ($code) = @_;
        my @sql;
        my $guard = on_execute { push @sql => $_[0] };
        $code->();
        return \@sql;
    };

    $dbh->do("CREATE TABLE uids (id CHAR(36) NOT NULL PRIMARY KEY, val VARCHAR(20), extra VARCHAR(20) DEFAULT 'x')");
    $dbh->do("CREATE TABLE pairs (a INTEGER NOT NULL, b INTEGER NOT NULL, val VARCHAR(20), extra VARCHAR(20) DEFAULT 'y', PRIMARY KEY (a, b))");
    $dbh->do("CREATE TABLE ticks (id INTEGER NOT NULL PRIMARY KEY, n INTEGER NOT NULL)");
    my $orm              = DBIx::QuickORM->new(dbh => $dbh, rescan => 1);
    my $returning_insert = $family eq 'MariaDB';

    # A second session, which gives up on a lock after a second.
    my $other = $db->connect;
    $other->do('SET SESSION innodb_lock_wait_timeout = 1');

    subtest keys => sub {
        $orm->insert(items => {name => 'jan'});    # so LAST_INSERT_ID() holds another key
        my $sql = $sent->(sub { is($orm->insert(items => {id => 1000, name => 'jo'})->row_data, {id => 1000, name => 'jo', qty => 7}, "A key given for an AUTO_INCREMENT column reads back that row") });
        unlike(join(' ' => @$sql), qr/LAST_INSERT_ID/, "by the key given, never LAST_INSERT_ID()");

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

    # The server returns these keys in another form than the one given, and the row cache knows them by that form.
    subtest void_upsert_by_a_reformatted_key => sub {
        my %keys = (zero => ['INT(5) ZEROFILL', 1], price => ['DECIMAL(10,2)', 1], year => ['YEAR', 26], plain => ['BIGINT UNSIGNED', 1]);
        $dbh->do("CREATE TABLE key_$_ (id $keys{$_}->[0] NOT NULL PRIMARY KEY, n INTEGER)") for sort keys %keys;
        my $keyed = DBIx::QuickORM->new(dbh => $dbh, rescan => 1);
        for my $name (sort keys %keys) {
            my ($type, $key) = @{$keys{$name}};
            $keyed->insert("key_$name" => {id => $key, n => 100});
            my $held = $keyed->handle("key_$name")->one;
            my $sql  = $sent->(sub { $keyed->upsert("key_$name" => {id => $key, n => 500}); return });
            ok(!$held->is_canon, "A row held by a $type key is stale after a void upsert");
            is(scalar(grep { m/^\s*SELECT/i } @$sql), 0, "and an integer key needs no read") if $name eq 'plain';
        }
    };

    subtest cas => sub {
        my $row = $orm->insert(items => {name => 'kim'});
        my $id  = $row->field('id');
        $orm->insert(items => {id => 6000, name => 'other'});
        $dbh->do("UPDATE items SET name = 'elsewhere' WHERE id = ?", undef, $id);

        my $got;
        my $sql = $sent->(sub { $got = $orm->update_row(items => $row, {id => 6000, name => 'lou'}, cas => ['name']) });
        ok(!(grep { m/^SELECT/ } @$sql), "A cas miss reads nothing");
        is($got, undef, "and returns undef, though a row has the new key");

        $row->refresh;
        $got = $orm->update_row(items => $row, {id => 7000, name => 'max'}, cas => ['name']);
        is($got->row_data, {id => 7000, name => 'max', qty => 7}, "A cas hit that changes the key reads the row back by the new key");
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
        like((grep { m/^DELETE/ } @$sql)[0], qr/^DELETE FROM `pairs` WHERE \(`a` = \? AND `b` = \?\) OR \(`a` = \? AND `b` = \?\)$/, "A compound key deletes by its pairs");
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
        # A session that may write qty, and may insert into the secret column but not read it. The UPDATE runs, then the
        # SELECT that reads every field back fails on the server.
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
        $write->(1, 1, 6, read_back => 'off');
        is($qty->(1), 6, "No transaction is left open: the next autocommit write is committed");

        my $outer = $orm->txn;
        $write->(2, 1, 7, read_back => 'off');
        my $inner = $orm->txn;
        like(dies { $write->(2, 7, 8) }, $denied, "Inside a savepoint the error is rethrown");
        ok($inner->failed,  "and the savepoint is marked failed");
        ok(!$outer->failed, "but the outer transaction is not");
        $inner->rollback;
        $write->(2, 7, 9, read_back => 'off');
        $outer->commit;
        is($qty->(2), 9, "Once the savepoint rolls back, the outer transaction writes and commits");
    };
};

done_testing;
