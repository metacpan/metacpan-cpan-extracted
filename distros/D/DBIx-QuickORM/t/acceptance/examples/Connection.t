# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Connection.pm. Whenever an example
# there changes, change its copy here to match: t/acceptance/Examples.t fails while any example has
# no copy in an example test.
use Test2::V0;

use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Exception::DB;
use DBIx::QuickORM::Test qw/do_for_all_dbs db_sets/;
use DBIx::QuickORM::Test::Examples;

do_for_pg {
    my ($db) = @_;
    my ($dsn, $user, $pass) = ($db->connect_string, $db->username, $db->password);
    $db->connect->do($SCHEMA);
    my $orm   = DBIx::QuickORM->new(connect => sub { $db->connect });
    my $reset = sub {
        $db->connect->do('TRUNCATE posts, users RESTART IDENTITY');
        $orm->connection->lookup->clear;
    };
    my $named = sub { $orm->handle('users')->where({name => $_[0]})->count };

    # SYNOPSIS
    {
        my $conn = $orm->connection;    # the ORM's current Connection (a forked child gets a new one)

        my $dialect = $conn->dialect;
        my $schema  = $conn->namespace;
        my $lookup  = $conn->lookup;

        # CRUD on plain row data: hashrefs in, hashrefs out
        my $ann   = $conn->insert(users => {name => 'Ann'});
        my $new   = $conn->update_row(users => $ann, {email => 'ann@example.com'});
        my $found = $conn->refresh_row(users => $new->{id});    # the canon entry update_row stored: $new
        my $count = $conn->delete_row(users => $found);         # 1

        isa_ok($conn,    ['DBIx::QuickORM::Connection'],  "the ORM's connection");
        isa_ok($dialect, ['DBIx::QuickORM::Dialect'],     "a dialect");
        isa_ok($lookup,  ['DBIx::QuickORM::LookupTable'], "a lookup table");
        is($schema, 'public', "the namespace");
        is(ref($ann), 'HASH', "insert returns a hashref");
        is($ann->{name}, 'Ann', "of the row");
        ok($ann->{id},      "with its generated id");
        ok($ann->{created}, "and its defaults");
        is($new->{email}, 'ann@example.com', "update_row returns the new row data");
        ref_is($found, $new, "refresh_row returns the canon hashref");
        is($count, 1, "delete_row returns the count");
        is($orm->handle('users')->count, 0, "the row is gone");
    }

    {
        use DBI;
        use DBIx::QuickORM::Connection;

        my $dbh = DBI->connect(
            $dsn, $user, $pass,
            {
                RaiseError => 1,
                AutoCommit => 1,
            },
        );
        my $solo = DBIx::QuickORM::Connection->new(dbh => $dbh);
        my $row  = $solo->insert(
            users => {
                name  => 'Solo',
                prefs => '{"theme":"dark"}',
            },
        );

        is($row->{name}, 'Solo', "a Connection works without an ORM");
        ok($row->{id}, "and returns row data");
        is($row->{prefs}, '{"theme":"dark"}', "prefs as JSON text");
    }
    $reset->();

    # PUBLIC METHODS setup
    my $conn = $orm->connection;

    # is_canon
    {
        my $ann  = $conn->insert(users => {name => 'Ann'});
        my $copy = {%$ann};

        $conn->is_canon(users => $ann);     # 1: the lookup table's entry
        $conn->is_canon(users => $copy);    # 0: the same row, but another hash

        is($conn->is_canon(users => $ann),  1, "the entry is canon");
        is($conn->is_canon(users => $copy), 0, "a copy is not");
    }

    # canon_status
    {
        my $ann = $conn->insert(users => {name => 'Ann'});
        $conn->canon_status(users => $ann);    # undef: canonical

        my $anne = $conn->update_row(users => $ann, {name => 'Anne'});
        $conn->canon_status(users => $ann);    # {cause => 'replaced'}

        is($conn->canon_status(users => $anne), undef, "the new row data is canonical");
        is($conn->canon_status(users => $ann), {cause => 'replaced'}, "the old is replaced by the update");
    }
    $reset->();

    # insert
    {
        # the row as the database holds it, its generated id included
        my $ann = $conn->insert(users => {name => 'Ann'});

        # values already in database form
        my $bo = $conn->insert(
            users => {
                name  => 'Bo',
                prefs => '{"theme":"dark"}',
            },
            raw => 1,
        );

        # the values given plus the key the database generated: {id => $new_id, name => 'Cy'}
        my $cy = $conn->insert(
            users    => {name => 'Cy'},
            as_given => 1,
        );

        # nothing read back or returned
        $conn->insert(
            users => {name => 'Di'},
            void  => 1,
        );

        is($ann->{id}, 1, "the generated id");
        is(
            [sort keys %$ann],
            [qw/created email id name prefs referred_by/],
            "every field of the row",
        );
        is($bo->{prefs}, '{"theme":"dark"}', "raw values sent as given");
        is($cy, {id => 3, name => 'Cy'}, "as_given: the values and the key");
        is(
            [$conn->insert(users => {name => 'Ed'}, void => 1)],
            [],
            "void returns nothing",
        );
        is($named->('Di'), 1, "but inserts");
    }
    $reset->();

    # insert_many
    {
        # an arrayref of the new rows' row data
        my $rows = $conn->insert_many(users => [{name => 'Ed'}, {name => 'Flo'}]);

        # how many went in: 2
        my $count = $conn->insert_many(
            users => [{name => 'Gus'}, {name => 'Hal'}],
            count => 1,
        );

        $conn->insert_many(
            users => [{name => 'Ida'}],
            void  => 1,
        );

        is([map { $_->{name} } @$rows], ['Ed', 'Flo'], "the rows' row data");
        is($count,                       2, "count");
        is($orm->handle('users')->count, 5, "every row went in");
    }
    $reset->();

    # update_row
    {
        my $ann = $conn->insert(users => {name => 'Ann'});

        # the new row data, now the lookup table's entry: $ann is stale
        my $new = $conn->update_row(users => $ann, {email => 'ann@example.com'});

        # compare-and-swap: writes only while the database still holds the name
        # $new read, else returns undef
        my $renamed = $conn->update_row(
            users => $new,
            {name => 'Anne'},
            cas => ['name'],
        );
        die "Ann was renamed elsewhere" unless $renamed;

        # auto_cas: compare every changed field the row data holds
        my $again = $conn->update_row(
            users => $renamed,
            {name => 'Annie'},
            auto_cas => 1,
        );

        # stale row data croaks unless the check is off. Its name is not the
        # database's any more, so this compare-and-swap misses: undef
        my $missed = $conn->update_row(
            users => $ann,
            {name => 'Bob'},
            cas           => ['name'],
            enforce_canon => 0,
        );

        is($new->{email}, 'ann@example.com', "the new row data");
        is($conn->is_canon(users => $again), 1, "each update's row data becomes the entry");
        is($conn->canon_status(users => $new), {cause => 'replaced'}, "replacing the one before");
        is($conn->canon_status(users => $ann), {cause => 'replaced'}, "and the first");
        is($renamed->{name}, 'Anne',  "the compare-and-swap wrote");
        is($again->{name},   'Annie', "so did auto_cas");
        is($missed, undef, "the stale compare-and-swap missed");
        is($named->('Annie'), 1, "and wrote nothing");
        like(
            dies { $conn->update_row(users => $ann, {name => 'X'}) },
            qr/no longer canonical/,
            "a stale row croaks with the check on",
        );
    }
    $reset->();

    # delete_row
    {
        my $ann   = $conn->insert(users => {name => 'Ann'});
        my $count = $conn->delete_row(users => $ann);    # 1

        # by the key alone: a hashref that is not the canon row data
        my $bo   = $conn->insert(users => {name => 'Bo'});
        my $gone = $conn->delete_row(
            users         => {id => $bo->{id}},
            enforce_canon => 0,
        );

        is($count, 1, "deleted");
        is($gone,  1, "deleted by the key");
        is($orm->handle('users')->count, 0, "both are gone");
    }
    $reset->();

    # refresh_row
    {
        my $ann = $conn->insert(users => {name => 'Ann'});
        my $id  = $ann->{id};

        # by key: the canon hashref the lookup table holds, $ann itself
        my $found = $conn->refresh_row(users => $id);

        # the key as a hashref, or row data: only id finds the row. Other values
        # are ignored, but their field names join the fields read from the database
        my $same = $conn->refresh_row(
            users => {
                id   => $id,
                name => 'whatever',
            },
        );

        # read from the database even when the lookup table holds the row
        my $fresh = $conn->refresh_row(
            users => $id,
            cache => 0,
        );

        # the lookup table only: undef when it holds no such row
        my $cached = $conn->refresh_row(
            users => 9999,
            db    => 0,
        );

        # only these fields and the primary key: {id => $id, name => 'Ann'}. Read
        # from the database, it is now the canon entry, and $ann is replaced
        my $named = $conn->refresh_row(
            users  => $id,
            cache  => 0,
            fields => ['name'],
        );

        ref_is($found, $ann, "the cached entry");
        ref_is($same,  $ann, "by a hashref key");
        is($fresh->{name}, 'Ann', "cache => 0");
        is($cached, undef, "db => 0 reads only the lookup table");
        is($named, {id => $id, name => 'Ann'}, "the field asked for and the key");
        is($conn->is_canon(users => $named), 1, "now the canon entry");
        is($conn->canon_status(users => $ann), {cause => 'replaced'}, "replacing \$ann");
    }
    $reset->();

    # select
    {
        my $ann    = $conn->insert(users => {name => 'Ann'});
        my $source = $orm->handle('users')->source;

        # binds are [field, value] pairs. The rows come back as fetched, and are
        # not added to the lookup table: [{id => $ann->{id}, name => 'Ann'}]
        my $rows = $conn->select(
            $source,
            'SELECT id, name FROM users WHERE id = ?',
            [[id => $ann->{id}]],
        );

        my $pending = $conn->select(
            $source,
            'SELECT 1 AS one',
            [],
            async => 1,
        );
        my $later = $pending->{collect}->();    # waits, then [{one => 1}]

        my $slow = $conn->select(
            $source,
            'SELECT 1 FROM pg_sleep(30)',
            [],
            async => 1,
        );
        my $ready = $slow->{ready}->();    # false while the query runs
        $slow->{cancel}->();

        is($rows, [{id => $ann->{id}, name => 'Ann'}], "the rows");
        is($conn->is_canon(users => $rows->[0]), 0, "not added to the lookup table");
        ref_is($conn->refresh_row(users => $ann->{id}, db => 0), $ann, "which still holds the inserted row data");
        is($later, [{one => 1}], "collect waits for the rows");
        ok(!$ready, "a 30 second query is not ready at once");
    }
    $reset->();

    # bulk_write
    {
        my $ann  = $conn->insert(users => {name => 'Ann'});
        my $post = $conn->insert(
            posts => {
                user_id => $ann->{id},
                title   => 'Hello',
            },
        );

        my $source = $orm->handle('posts')->source;
        my $binds  = [[user_id => $ann->{id}]];

        my $bumped = $conn->bulk_write(
            $source,
            'UPDATE posts SET views = views + 1 WHERE user_id = ?',
            $binds,
        );

        # the update cleared posts from the lookup table: hold the row again
        $post = $conn->refresh_row(posts => $post->{id});

        # a row held for a deleted key is marked deleted
        my $deleted = $conn->bulk_write(
            $source,
            'DELETE FROM posts WHERE user_id = ?',
            $binds,
            mark_deleted => 1,
            keys         => ['SELECT id FROM posts WHERE user_id = ?', $binds],    # needed on MySQL only
        );
        my $status = $conn->canon_status(posts => $post);    # {cause => 'deleted'}

        is($bumped,  1, "the rows updated");
        is($post->{views}, 1, "the refreshed row holds the update");
        is($deleted, 1, "the rows deleted");
        is($status, {cause => 'deleted'}, "a held row is marked deleted");
    }
    $reset->();

    # txn
    {
        my (@begins, $inserts);
        my $guard = on_execute {
            my ($sql) = @_;
            push @begins => $sql if $sql =~ m/^(?:BEGIN|SAVEPOINT|ROLLBACK TO)/;
            # the third insert (Lu's first try) fails as a serialization failure would
            die DBIx::QuickORM::Exception::DB->new(kind => 'serialization_failure', errstr => 'could not serialize')
                if $sql =~ m/^INSERT/ && ++$inserts == 3;
        };

        # object form: commit or roll back yourself
        # sends BEGIN ISOLATION LEVEL REPEATABLE READ
        my $txn = $conn->txn(isolation => 'repeatable read');
        $conn->insert(users => {name => 'Jo'});
        $txn->commit;

        # block form: commits when the block returns, rolls back on an exception
        my $kim = $conn->txn(sub {
            my $txn = shift;
            return $conn->insert(users => {name => 'Kim'});
        });

        # runs the block again, up to 3 more times, on a retriable error
        my $id = $conn->txn(
            sub { $conn->insert(users => {name => 'Lu'})->{id} },
            retry     => 3,
            isolation => 'serializable',
        );

        # inside another transaction: a savepoint
        $conn->txn(sub {
            $conn->insert(users => {name => 'Max'});
            my $inner = $conn->txn;
            $conn->insert(users => {name => 'Ned'});
            $inner->rollback;    # undoes Ned only
        });

        # a wrapper names its own caller, for warnings and errors
        sub in_txn {
            my ($conn, $code) = @_;
            return $conn->txn($code, caller => [caller]);
        }

        undef $guard;
        is($begins[0], 'BEGIN ISOLATION LEVEL REPEATABLE READ', "isolation sends its BEGIN");
        is(scalar(grep { m/^BEGIN/ } @begins[2, 3]), 2, "retry ran the block again, in a new transaction");
        like($begins[5], qr/^SAVEPOINT /, "a nested txn is a savepoint");

        is($named->($_), 1, "$_ committed") for qw/Jo Kim Lu Max/;
        is($named->('Ned'), 0, "the savepoint rolled back");
        is($kim->{name}, 'Kim', "the block's return");
        is($conn->refresh_row(users => $id)->{name}, 'Lu', "the retried block's return");

        like(
            dies { $conn->txn(sub { $conn->insert(users => {name => 'Oops'}); die "boom\n" }) },
            qr/^boom$/,
            "an exception in the block is rethrown",
        );
        is($named->('Oops'), 0, "after rolling back");

        my $line = __LINE__ + 1;
        my $at   = in_txn($conn, sub { $_[0]->opened_at });
        like($at, qr/Connection\.t line $line$/, "the wrapper's caller is where the transaction opened");
    }
    $reset->();

    # create_temp, drop_temp
    {
        my $record = $conn->create_temp(
            'popular',
            'view',
            ['CREATE TEMPORARY VIEW popular AS SELECT id, title FROM posts WHERE views > 100'],
            ['DROP VIEW popular'],
            sub {
                my ($record) = @_;
                $record->{pk} = ['id'];    # a view has no primary key of its own
            },
        );

        # a statement with binds, as [$source, $sql, \@binds]. Values are sent as
        # given, in database form: wrap one in inflated() to deflate it by its field
        my $source = $orm->handle('users')->source;
        $conn->create_temp(
            'recent',
            'table',
            [[$source, 'CREATE TEMPORARY TABLE recent AS SELECT * FROM users WHERE id > ?', [[id => 100]]]],
            ['DROP TABLE recent'],
            sub { },
        );

        my @names = $conn->temp_names;           # ('popular', 'recent')
        my $kind  = $conn->temp_kind('recent');  # 'table'

        is($record->{pk}, ['id'], "setup adjusted the record");
        ok($conn->db_map->table('popular'), "the view is in the map");
        is(\@names, ['popular', 'recent'], "temp_names");
        is($kind,   'table',               "temp_kind");
        is($conn->temp_kind('popular'), 'view', "of a view");

        $conn->drop_temp('popular');
        my $why = $conn->temp_gone('popular');    # 'dropped'

        # in a transaction the drop is pending: a rollback brings it back
        my $txn = $conn->txn;
        $conn->drop_temp('recent');
        my $hidden = $conn->temp_kind('recent');    # undef
        $txn->rollback;
        my $back = $conn->temp_kind('recent');      # 'table'

        is($why,    'dropped', "temp_gone");
        is($hidden, undef,     "a drop in a transaction hides it");
        is($back,   'table',   "a rollback brings it back");
        is([$conn->temp_names], ['recent'], "only it is left");
        $conn->drop_temp('recent');
    }

    # inline_binds
    {
        my $source = $orm->handle('users')->source;

        # SELECT id, name FROM users WHERE name = 'O''Neil' AND id > '10'
        my $sql = $conn->inline_binds(
            $source,
            'SELECT id, name FROM users WHERE name = ? AND id > ?',
            [[name => "O'Neil"], [id => 10]],
        );

        # [undef, $value] names no field, undef is written as NULL, and binary()
        # bytes as a bytea literal: SELECT 'x', NULL, '\x00ff'::bytea
        use DBIx::QuickORM::Value qw/binary/;
        my $more = $conn->inline_binds(
            $source,
            'SELECT ?, ?, ?',
            [[undef, 'x'], [email => undef], [undef, binary("\x00\xff")]],
        );

        is($sql,  q{SELECT id, name FROM users WHERE name = 'O''Neil' AND id > '10'}, "the binds written in");
        is($more, q{SELECT 'x', NULL, '\x00ff'::bytea},                                "unnamed, NULL, and binary binds");
    }

    # deflate
    {
        use DBIx::QuickORM::Value qw/inflated/;

        # {prefs => '{"theme":"dark"}'}: through the JSON type
        my $db_form = $conn->deflate(users => {prefs => {theme => 'dark'}});

        # raw: not deflated, the same hashref back
        my $values = {prefs => '{"theme":"dark"}'};
        my $as_is  = $conn->deflate(
            users => $values,
            raw   => 1,
        );

        # raw, but inflated() still deflates its value through the type:
        # {name => 'Ann', prefs => '{"theme":"dark"}'}
        my $mixed = $conn->deflate(
            users => {
                name  => 'Ann',
                prefs => inflated({theme => 'dark'}),
            },
            raw => 1,
        );

        is($db_form, {prefs => '{"theme":"dark"}'}, "deflated");
        ref_is($as_is, $values, "raw gives back the hashref");
        is($mixed, {name => 'Ann', prefs => '{"theme":"dark"}'}, "the marked value deflated under raw");
    }

    # release_inherited
    {
        my $pid = fork // die "Could not fork: $!";
        unless ($pid) {
            $conn->release_inherited;    # the parent's session stays open
            exit 0;
        }
        waitpid($pid, 0);

        is($?, 0, "the child exited");
        ok($conn->dbh->ping, "the parent's session still works");
        is($conn->select($orm->handle('users')->source, 'SELECT 1 AS one', []), [{one => 1}], "and runs queries");
    }
};

# The bulk_write example's keys, needed on MySQL, which has no RETURNING on DELETE. MariaDB has it,
# and ignores keys.
my %family = map { $_->{name} => $_->{family} } grep { $_->{family} eq 'MySQL' || $_->{family} eq 'MariaDB' } db_sets();
local $ENV{QORM_TEST_SETS} = join ',' => sort keys %family;

# Run it only where such a set is available: an empty QORM_TEST_SETS means every set.
%family and do_for_all_dbs {
    my ($db, $set) = @_;
    my $setup = $db->connect;
    $setup->do('CREATE TABLE users (id INTEGER AUTO_INCREMENT PRIMARY KEY, name VARCHAR(40) NOT NULL)');
    $setup->do('CREATE TABLE posts (id INTEGER AUTO_INCREMENT PRIMARY KEY, user_id INTEGER NOT NULL, title VARCHAR(40) NOT NULL, views INTEGER NOT NULL DEFAULT 0)');

    my $orm  = DBIx::QuickORM->new(connect => sub { $db->connect });
    my $conn = $orm->connection;
    is(!!$conn->dialect->supports_returning_delete, $set->{family} eq 'MariaDB', "$set->{name}: RETURNING on DELETE only on MariaDB, so keys is needed on MySQL only");

    my $ann  = $conn->insert(users => {name => 'Ann'});
    my $post = $conn->insert(
        posts => {
            user_id => $ann->{id},
            title   => 'Hello',
        },
    );

    my $source = $orm->handle('posts')->source;
    my $binds  = [[user_id => $ann->{id}]];

    my $bumped = $conn->bulk_write(
        $source,
        'UPDATE posts SET views = views + 1 WHERE user_id = ?',
        $binds,
    );

    # the update cleared posts from the lookup table: hold the row again
    $post = $conn->refresh_row(posts => $post->{id});

    # a row held for a deleted key is marked deleted
    my $deleted = $conn->bulk_write(
        $source,
        'DELETE FROM posts WHERE user_id = ?',
        $binds,
        mark_deleted => 1,
        keys         => ['SELECT id FROM posts WHERE user_id = ?', $binds],    # needed on MySQL only
    );
    my $status = $conn->canon_status(posts => $post);    # {cause => 'deleted'}

    is($bumped,        1,                    "$set->{name}: the rows updated");
    is($post->{views}, 1,                    "$set->{name}: the refreshed row holds the update");
    is($deleted,       1,                    "$set->{name}: the rows deleted");
    is($status,        {cause => 'deleted'}, "$set->{name}: a held row is marked deleted");
};

done_testing;
