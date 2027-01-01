# Test origin: AI
use Test2::V0;
use lib 't/lib';

use DBI;
use POSIX();
use DBIx::QuickORM;
use DBIx::QuickORM::Test qw/do_for_all_dbs on_execute/;

# Each replica is a second connection to the same test database, so these tests need no real replication. A dead
# replica is a connect sub that dies. t/integration/TCP.t covers a real refused connection.

sub names { [map { ref($_) eq 'HASH' ? $_->{name} : $_->field('name') } @_] }

sub in_child {
    my ($code) = @_;
    my $pid = fork // die "Could not fork: $!";
    unless ($pid) {
        my $status = eval { $code->() } // do { print STDERR "child died: $@"; 255 };
        POSIX::_exit($status);
    }
    waitpid($pid, 0);
    return $? >> 8;
}

do_for_all_dbs {
    my ($db, $set) = @_;

    my $setup = $db->connect;
    $setup->do("CREATE TABLE users (id INTEGER NOT NULL PRIMARY KEY, name VARCHAR(20))");
    $setup->do("CREATE TABLE posts (id INTEGER NOT NULL PRIMARY KEY, user_id INTEGER, title VARCHAR(20), FOREIGN KEY (user_id) REFERENCES users(id))");
    $setup->do("INSERT INTO users (id, name) VALUES (?, ?)", undef, @$_) for [1, 'a'], [2, 'b'], [3, 'c'];
    $setup->do("INSERT INTO posts (id, user_id, title) VALUES (1, 1, 'p1')");

    unless (DBIx::QuickORM->new(dbh => $setup)->connection->dialect->supports_second_connection($setup)) {
        skip_all "$set->{name} cannot open a second connection, so it can have no replica";
    }

    my $dsn   = $db->connect_string;
    my %creds = (dsn => $dsn, user => $db->username, pass => $db->password);
    my $dead  = sub { die "Connection refused (a dead test replica)\n" };
    my $async = $set->{family} =~ m/^(?:PostgreSQL|MySQL|MariaDB)\z/;

    # Builds a pool whose main node is the test database, plus the replica nodes given as name => connect sub or undef. An
    # undef node connects with the shared credentials.
    my $pool = sub {
        my ($replicas, @args) = @_;
        my @nodes = map { my ($n, $c) = @$_; ($n => {replica => 1, $c ? (connect => $c) : ()}) } @$replicas;
        return DBIx::QuickORM->new(pool => [{%creds}, main => {primary => 1}, @nodes], @args);
    };

    my %connects;
    my $orm = DBIx::QuickORM->new(
        pool => [
            {%creds},
            main      => {primary => 1},
            plain     => {replica => 1},
            named     => {replica => 1},
            hash      => {%creds, replica => 1},
            sub_named => {replica => 1, connect => sub { $connects{sub_named}++; $db->connect }},
            unnamed   => {replica => 1, connect => sub { $connects{unnamed}++;   $db->connect }},
        ],
    );
    my $users = $orm->handle('users')->order_by('id');

    subtest reads => sub {
        is(names($users->replica->all),                            [qw/a b c/], "all() reads a replica");
        is(names($users->replica('named')->all),                   [qw/a b c/], "a replica by name");
        is(names($users->replica('unnamed')->all),                 [qw/a b c/], "a replica with a connect sub");
        is(names($users->replica(first => 'hash', 'plain')->all),  [qw/a b c/], "a strategy over a list");
        is($users->replica->first->field('name'),                  'a',         "first()");
        is($users->replica->last->field('name'),                   'c',         "last()");
        is($users->replica->one->field('name'),                    'a',         "one()");
        is($users->replica->where({id => 2})->only->field('name'), 'b',         "only()");
        is($users->replica->count,                                 3,           "count()");
        is(names($users->replica->iter->all),                      [qw/a b c/], "iter()");
        my $h = $users->replica;
        is($h->next->field('name'), 'a', "next()");

        my @joined = $orm->handle('posts')->join('users')->replica->all;
        is(scalar(@joined),                                                                       1,   "a join reads a replica");
        is($orm->handle('users')->replica->fields({n => [count => '*']})->one->field('n'),        3,   "and an aggregate");
        is($orm->handle(\'SELECT name FROM users WHERE id = 1')->replica->data_only->one->{name}, 'a', "and a query source");

        is(\%connects,                          {unnamed => 1},                 "a replica given as a connect sub connects on its first use");
        is($users->replica('sub_named')->count, 3,                              "a named connect sub works too");
        is(\%connects,                          {unnamed => 1, sub_named => 1}, "and connects once");
        ok($orm->{replicas}->[1]->{connection},                               "the named replica has its own connection");
        ok($orm->{replicas}->[1]->{connection}->dbh != $orm->connection->dbh, "which is not the primary's");
    };

    subtest replica_rows_are_not_canon => sub {
        my $row = $users->replica->where({id => 1})->one;
        isa_ok($row, ['DBIx::QuickORM::Row'], "replica reads return row objects");
        ok(!$orm->is_canon(users => $row), "that are not canonical");
        is($orm->handle('users')->replica->data_only->where({id => 1})->one, {id => 1, name => 'a'}, "data_only() is opt-in");

        like(dies { $row->update({name => 'z'}) }, qr/canon/i, "under enforce_canon, update() on a replica row croaks");
        like(dies { $row->delete },                qr/canon/i, "and so does delete()");
        $row->refresh;
        ok($orm->is_canon(users => $row),         "after refresh() the row is canonical");
        ok(lives { $row->update({name => 'a'}) }, "and writes");

        my $other = $users->replica->where({id => 2})->one;
        ok($other->cas_update({name => 'b2'}), "cas_update() on a replica row compares against the primary");
        $other->refresh;
        $other->update({name => 'b'});
    };

    subtest cache_states => sub {
        ok(!$orm->is_canon(users => $users->replica->one),                       "a replica handle skips ingest");
        ok($orm->is_canon(users  => $users->replica->cache->one),                "cache() after replica() ingests");
        ok(!$orm->is_canon(users => $users->cache->replica->one),                "cache() before replica() does not");
        ok($orm->is_canon(users  => $users->replica->no_replica->one),           "no_replica() brings ingest back");
        ok(!$orm->is_canon(users => $users->no_cache->replica->no_replica->one), "unless no_cache() was called");
        is($users->replica->no_replica->count, 3, "no_replica() clears the replica setting");
    };

    subtest transactions => sub {
        my $txn = $orm->txn;
        $orm->handle('users')->where({id => 1})->update({name => 'uncommitted'});
        is($users->replica->where({id => 1})->one->field('name'), 'a', "a replica read in a transaction does not see its uncommitted writes");
        is($users->replica->cache->count,                         3,   "count() never croaks for ingest");
        like(dies { $users->replica->cache->all },         qr/^This replica handle adds its rows to the row cache/, "a replica read that ingests croaks in a transaction");
        like(dies { $users->replica->cache->forked->all }, qr/^This replica handle adds its rows to the row cache/, "in every mode");
        is(names($users->replica->forked->all), [qw/a b c/], "a forked replica read runs in a transaction");
        is(names($users->replica->aside->all),  [qw/a b c/], "and an aside one") if $async;
        $txn->rollback;

        my $it = $users->replica->cache->forked->iter;
        $txn = $orm->txn;
        like(dies { $it->all }, qr/^This forked\(\) query cannot be read while a transaction is open/, "an ingesting replica query started earlier cannot be read in a transaction");
        $txn->rollback;
        ok($orm->is_canon(users => ($it->all)[0]), "it is read after the transaction, and ingested");

        if ($async) {
            my $ait = $users->replica->cache->async->iter;
            $txn = $orm->txn;
            like(dies { $ait->all }, qr/^This async\(\) query cannot be read while a transaction is open/, "and so is an async() one");
            $txn->rollback;
            ok($orm->is_canon(users => ($ait->all)[0]), "which is read after the transaction");
        }
    };

    subtest background => sub {
        my @rows = $users->replica->forked->all;
        is(names(@rows), [qw/a b c/], "forked() runs on a replica");
        ok(!$orm->is_canon(users => $rows[0]), "and its rows are not canonical");
        return unless $async;
        is(names($users->replica->aside->all), [qw/a b c/], "aside() runs on a replica");
        is(names($users->replica->async->all), [qw/a b c/], "async() runs on a replica's own connection");
    };

    subtest writes_croak => sub {
        my $h   = $orm->handle('users')->replica;
        my $row = $orm->find(users => 1);
        my $NO  = qr/cannot run on a replica handle, which only reads\. Call no_replica\(\) on the handle first/;
        like(dies { $h->update({name => 'x'}) },                   qr/^update\(\) $NO/,         "update()");
        like(dies { $h->delete },                                  qr/^delete\(\) $NO/,         "delete()");
        like(dies { $h->insert({id => 9, name => 'x'}) },          qr/^insert\(\) $NO/,         "insert()");
        like(dies { $h->insert_many([{id => 9, name => 'x'}]) },   qr/^insert_many\(\) $NO/,    "insert_many()");
        like(dies { $h->update_row($row, {name => 'x'}) },         qr/^update_row\(\) $NO/,     "update_row()");
        like(dies { $h->delete_row($row) },                        qr/^delete_row\(\) $NO/,     "delete_row()");
        like(dies { $h->refresh_row($row) },                       qr/^refresh_row\(\) $NO/,    "refresh_row()");
        like(dies { $h->find_or_insert({id => 1}, by => ['id']) }, qr/^find_or_insert\(\) $NO/, "find_or_insert()");
        like(dies { $h->upsert({id => 1, name => 'x'}) },          qr/^upsert\(\) $NO/,         "upsert()");
        like(dies { $h->upsert_many([{id => 1, name => 'x'}]) },   qr/^upsert_many\(\) $NO/,    "upsert_many()");
        like(dies { my $t = $h->temp_table },                      qr/^temp_table\(\) $NO/,     "temp_table()");
        like(dies { my $t = $orm->temp_table($h) },                qr/^temp_table\(\) $NO/,     "temp_table() on the ORM");
        like(dies { my $v = $h->temp_view },                       qr/^temp_view\(\) $NO/,      "temp_view()");
        like(dies { my $v = $orm->temp_view($h) },                 qr/^temp_view\(\) $NO/,      "temp_view() on the ORM") if $orm->connection->dialect->supports_temp_views;
        like(
            dies {
                my $t = $orm->temp_table(sub { $_[0]->add_column('id', {db_type => 'integer'})->fill($h->fields(['id'])) });
            },
            qr/^fill\(\) $NO/,
            "fill() given a replica handle",
        );
        is($orm->handle('users')->where({id => 1})->one->field('name'), 'a', "nothing was written");
    };

    subtest temp_tables => sub {
        my $temp = $orm->temp_table({id => {db_type => 'integer'}});
        like(dies { my $h = $orm->handle($temp->name)->replica },                                     qr/^replica\(\) cannot read the temporary table or view/,      "replica() croaks on a temporary table");
        like(dies { my $h = $orm->handle('users')->replica->join($temp->name, via => {id => 'id'}) }, qr/^A replica handle cannot join the temporary table or view/, "join() croaks when it adds one to a replica handle");
        $temp->drop;

        my $closed = $pool->([[r => undef]]);
        $closed->disconnect;
        my $j = $closed->handle('posts')->join('users', via => {user_id => 'id'});
        my $t = $closed->temp_table({id => {db_type => 'integer'}});
        ok(lives { my @rows = $j->join($t->name, via => {id => 'id'})->all }, "a primary join built while the primary was closed can join a temporary table made later");
        $closed->disconnect;
        my $rj = $closed->handle('posts')->replica->join('users', via => {user_id => 'id'});
        my $t2 = $closed->temp_table({id => {db_type => 'integer'}});
        ok(lives { my @rows = $rj->no_replica->join($t2->name, via => {id => 'id'})->all }, "and so can a replica join after no_replica()");
        my $t3 = $closed->temp_table({id => {db_type => 'integer'}});
        my $jt = $closed->handle('users')->join($t3->name, via => {id => 'id'});
        $closed->disconnect;
        like(dies { my $h = $jt->replica }, qr/^replica\(\) cannot read the temporary table or view/, "replica() croaks on a join with a temporary table, even after its connection closed");
    };

    subtest find => sub {
        my $canon = $orm->find(users => 1);
        my $h     = $orm->handle('users')->replica;

        my $n     = 0;
        my $guard = on_execute { $n++ if $_[0] =~ m/^\s*SELECT\b/i };
        my $hit   = $h->find(1);
        is($n, 0, "find() on a replica handle takes a row from the row cache without a query");
        ok($hit->row_data != $canon->row_data, "as a copy");
        is($hit->row_data, $canon->row_data, "with the same data");
        ok(!$orm->is_canon(users => $hit), "so the row is not canonical");

        my $read = $h->find(1, cache => 0);
        is($n,                   1,   "cache => 0 reads the replica");
        is($read->field('name'), 'a', "and finds the row");
        ok(!$orm->is_canon(users => $read), "which is not canonical");
        $h->ignore_cache->find(1);
        is($n, 2, "ignore_cache() reads the replica too");
        undef $guard;

        is($h->find(98, db => 0),  undef,                  "db => 0 returns undef on a miss");
        is($h->find(99),           undef,                  "a missing row is undef");
        is($h->data_only->find(2), {id => 2, name => 'b'}, "data_only() returns a hashref");
        like(dies { $h->find(1, fields => ['name']) },  qr/^find\(\) on a replica handle takes only 'cache' and 'db', got: fields/, "find() refuses other options");
        like(dies { $h->find(1, cache => 0, db => 0) }, qr/^find\(\) needs 'cache' or 'db' to be true/,                             "and both off");
        like(dies { $h->where({id => 1})->find(1) },    qr/^find\(\) works on the whole table/,                                     "and a handle with a where");

        my $gone;
        my $txn = $orm->txn;
        $gone = $orm->insert(users => {id => 50, name => 'gone'});
        $txn->rollback;
        like(dies { $h->find($gone) },             qr/^Cannot fetch the row data for 'users': it was inserted in a transaction that rolled back/, "find() refuses a row from a rolled-back transaction");
        like(dies { $h->find($gone, cache => 0) }, qr/^Cannot fetch the row data for 'users': it was inserted in a transaction that rolled back/, "and so does find() with cache => 0");

        my $part    = $pool->([[r => undef]]);
        my $partial = $part->handle('posts')->fields(['title'])->where({id => 1})->one;    # held, so the row cache keeps it
        $part->ensure_connected;                                                           # so connecting the replica adds no queries below
        $n     = 0;
        $guard = on_execute { $n++ if $_[0] =~ m/^\s*SELECT\b/i };
        my $full = $part->handle('posts')->replica->find(1);
        is($n,                         1, "a cached row that lacks a default field is a miss, so find() reads the replica");
        is($full->row_data->{user_id}, 1, "and returns the row with every default field");
        ok(!$part->is_canon(posts => $full), "which is not canonical");
        my $copy = $part->handle('posts')->replica->find(1, db => 0);
        is($n, 1, "with db => 0 the cached row comes back without a query");
        ok(!exists $copy->row_data->{user_id}, "as the partial copy");
        my $titled = $part->handle('posts')->replica->fields(['title']);
        is($titled->find(1)->row_data,             {id => 1, title => 'p1'}, "With fields() a cached row that has those fields is a hit");
        is($n,                                     1,                        "without a query");
        is($titled->find(1, cache => 0)->row_data, {id => 1, title => 'p1'}, "A read of the replica selects only those fields");
        is($n,                                     2,                        "with one query");
        my $whole = $part->find(posts => 1);                                               # held, so the row cache keeps the full row
        $n = 0;
        $part->handle('posts')->replica->find(1);
        is($n, 0, "a cached row with every default field is a hit");
        undef $guard;

        my $fk = $read->follow_fk('posts');
        ok(!$fk->{replica}, "follow_fk() returns a primary handle");

        my $data = $h->data_only;
        $n     = 0;
        $guard = on_execute { $n++ if $_[0] =~ m/^\s*SELECT\b/i };
        is($data->find($canon), {id => 1, name => 'a'}, "under data_only(), find() given a row returns a hashref");
        is($n,                  0,                      "from the row cache");
        my $c = $h->ignore_cache->find(1, db => 0);
        is($n, 0, "db => 0 overrides ignore_cache() on a replica handle, reading the cache");
        $h->ignore_cache->find(1, cache => undef);
        is($n, 1, "an undef cache on a replica ignore_cache() handle keeps the handle's default");
        $n = 0;
        ok($c->row_data != $canon->row_data, "and returns a copy");
        is($c->row_data, $canon->row_data, "of the cached row");
        undef $guard;
        is($data->find($canon, cache => 0),        {id => 1, name => 'a'}, "and given a row with cache => 0");
        is($data->find({id => 2}),                 {id => 2, name => 'b'}, "and given a hashref");
        is($data->find({id => 2}, cache => 0),     {id => 2, name => 'b'}, "and given a hashref with cache => 0");
        is($data->find($canon->row_data, db => 0), {id => 1, name => 'a'}, "and given row data with db => 0");
        ok($data->find($canon) != $canon->row_data, "as a copy of the cached row");
    };

    subtest subqueries => sub {
        my $txn = $orm->txn;
        $orm->handle('users')->where({id => 1})->update({name => 'uncommitted'});
        my $inner = $orm->handle('users')->replica->fields(['id'])->where({name => 'uncommitted'});
        is([map { $_->field('title') } $orm->handle('posts')->where({user_id => $inner})->all], ['p1'], "a replica handle used as a subquery runs with its outer query on the primary");
        my $plain = $orm->handle('users')->fields(['id'])->where({name => 'uncommitted'});
        is([$orm->handle('posts')->replica->where({user_id => $plain})->all], [], "and a primary handle in a replica query runs on the replica");
        $txn->rollback;
    };

    subtest choosing => sub {
        like(dies { my $h = $users->replica('nope') },              qr/^No replica is named 'nope'/,                                       "an unknown name croaks");
        like(dies { my $h = $users->replica('main') },              qr/^The node 'main' is not a replica/,                                 "a node that is not a replica croaks");
        like(dies { my $h = $users->replica('named', 'plain') },    qr/^replica\(\) takes a strategy \(first, any, or rr\) before a list/, "a list without a strategy croaks");
        like(dies { $users->replica; return },                      qr/^replica\(\) returns a new handle/,                                 "replica() in void context croaks");
        like(dies { my $h = $orm->handle('users')->no_replica(1) }, qr/^no_replica\(\) takes no arguments/,                                "no_replica() takes no arguments");

        my %n;
        my $two = $pool->(
            [
                map {
                    my $k = $_;
                    [$k => sub { $n{$k}++; $db->connect }]
                } qw/x y/
            ],
            replica_assignment => 'rr'
        );
        $two->handle('users')->replica->count for 1 .. 2;
        is(\%n, {x => 1, y => 1}, "rr moves to the next replica on each query");
        my $rr   = $two->handle('users')->replica;
        my $turn = $two->{replica_turn};
        $rr->count for 1 .. 2;
        is($two->{replica_turn}, $turn + 2, "and a handle chooses again for each of its queries");

        my %up;
        my $rr_dead = $pool->(
            [
                [dead => $dead],
                [
                    up => sub {
                        $up{up}++;
                        my $dbh = $db->connect;
                        $dbh->{Callbacks} = {ChildCallbacks => {execute => sub { $up{reads}++ if $_[0]->{Statement} =~ m/\bFROM\s+\W?users\b/i; return }}};
                        $dbh;
                    }
                ],
            ],
            replica_assignment => 'rr',
        );
        my $rw = warnings { is($rr_dead->handle('users')->replica->count, 3, "rr skips a dead replica") for 1 .. 3 };
        is(scalar(@$rw), 1, "with one warning while it is down");
        is($up{up},      1, "and connects the live replica once");
        is($up{reads},   3, "which runs every query");
        %n = ();
        $two->disconnect;
        $two->handle('users')->replica(first => 'y', 'x')->count for 1 .. 2;
        is(\%n,                                               {y => 1}, "first uses the first usable replica in the list's order");
        is($two->handle('users')->replica(any => 'x')->count, 3,        "any uses a usable replica");

        my $empty = DBIx::QuickORM->new(credentials => \%creds);
        my $w     = warnings { is($empty->handle('users')->replica->count, 3, "without replica nodes, reads go to the main connection") };
        is($w, [], "without a warning");
        ok(!$empty->is_canon(users => $empty->handle('users')->replica->one), "and the rows are still not canonical");
    };

    subtest dead_replicas => sub {
        my $two = $pool->([[dead => $dead], [live => undef]]);
        my $h   = $two->handle('users')->order_by('id');

        my $line = __LINE__ + 1;
        my $w    = warnings { is(names($h->replica->all), [qw/a b c/], "a dead replica is skipped") };
        is(scalar(@$w), 1, "with one warning");
        like($w->[0], qr/^The replica 'dead' could not connect, so queries skip it for 30 seconds\. The error: /, "naming the replica");
        like($w->[0], qr/at \Q${\__FILE__}\E line $line\.$/m,                                                     "and the caller's line");

        my $err = dies { $line = __LINE__; $h->replica('dead')->count };
        like($err, qr/at \Q${\__FILE__}\E line $line\.$/m, "the croak for a replica chosen alone names the caller's line");
        $err = dies { $line = __LINE__; my $x = $h->replica('nope') };
        like($err, qr/\(from replica\(\) at \Q${\__FILE__}\E line $line\)/, "and so does replica() with an unknown name");
        $w = warnings { $h->replica->count };
        is($w, [], "while it is down, it is skipped without another warning");

        like(dies { $h->replica('dead')->count }, qr/^The replica 'dead' could not connect: /, "a replica chosen alone croaks, even while marked down");

        $w = warnings { is($h->replica(first => 'dead')->count, 3, "when every replica in the list is down, the query goes to the primary") };
        is($w, [], "without a warning");
        ok(!$two->is_canon(users => $h->replica(first => 'dead')->one), "and its rows are not canonical");

        is([$two->ensure_connected], [{replica => 'dead', error => match qr/./}], "ensure_connected() returns the replicas still down");

        $two->disconnect;
        $w = warnings { $h->replica->count };
        is(scalar(@$w), 1, "disconnect() clears the down marks, so the replica is tried again");

        my $all_dead = $pool->([[only => $dead]]);
        $w = warnings { is($all_dead->handle('users')->replica->count, 3, "with every replica dead, reads go to the primary") };
        is(scalar(@$w), 1, "after one warning for the replica");
    };

    subtest configuration_errors => sub {
        my $bad = $pool->([[bad => sub { 'not a handle' }], [live => undef]]);
        like(dies { $bad->handle('users')->replica->count }, qr/^The connect sub of the node 'bad' returned a handle the ORM cannot use: The connection did not produce a DBI database handle/, "a connect sub that returns a non-handle croaks");
        like(dies { $bad->handle('users')->replica->count }, qr/the node 'bad' returned a handle/,                                                                                              "every time, since it is not marked down");

        my $off = $pool->([[off => sub { DBI->connect($dsn, $db->username, $db->password, {RaiseError => 0, PrintError => 0, AutoCommit => 1}) }]]);
        like(dies { $off->handle('users')->replica->count }, qr/^The connect sub of the node 'off' returned a handle the ORM cannot use: The database handle must have RaiseError on/, "a handle that fails the checks croaks");

        my $other = $pool->([[other => sub { DBI->connect('dbi:Sponge:', '', '', {RaiseError => 1, AutoCommit => 1}) }]]);
        like(dies { $other->handle('users')->replica->count }, qr/^The node 'other' uses the driver 'Sponge', but the ORM's first connection uses '\w+'\. Every node must use the same driver/, "a replica on another driver croaks");
    };

    subtest connections => sub {
        my $two = $pool->([[r => undef]]);
        my $h   = $two->handle('users');
        is([$two->ensure_connected], [], "ensure_connected() returns nothing when every replica is up");
        my $conn = $two->{replicas}->[0]->{connection};
        ok($conn && $conn->pid == $$, "and connects the replicas");

        $two->disconnect;
        is($conn->pid,         0, "disconnect() closes the replicas");
        is($h->replica->count, 3, "which connect again on their next use");

        $conn = $two->{replicas}->[0]->{connection};
        $two->reconnect;
        is($conn->pid, 0, "reconnect() closes them too");
        ok($two->connection->pid == $$, "and reconnects the primary");

        is(in_child(sub { $h->replica->count == 3 ? 0 : 1 }), 0, "a forked child connects the replica again");
        is($h->replica->count,                                3, "and the parent's replica still works");
    };
};

done_testing;
