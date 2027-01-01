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
    my $orm   = DBIx::QuickORM->new(connect => sub { $db->connect }, read_back => 'full');
    my $named = sub { $orm->handle('users')->where({name => $_[0]})->count };

    # SYNOPSIS
    {
        my $conn = $orm->connection;

        my $ann   = $conn->insert(users => {name => 'Ann'});
        my $new   = $conn->update_row(users => $ann, {email => 'ann@example.com'});
        my $found = $conn->refresh_row(users => $new->{id});                          # returns $new, the canonical copy
        my $count = $conn->delete_row(users => $found);                               # 1

        isa_ok($conn, ['DBIx::QuickORM::Connection'], "the ORM's connection");
        ref_is($found, $new, "refresh_row returns the canonical copy");
        is($count, 1, "delete_row returns the count");
    }

    # new
    {
        use DBI;
        use DBIx::QuickORM::Connection;

        my $dbh  = DBI->connect($dsn, $user, $pass, {RaiseError => 1, AutoCommit => 1});
        my $solo = DBIx::QuickORM::Connection->new(dbh => $dbh);
        my $row  = $solo->insert(
            users => {
                name  => 'Solo',
                prefs => '{"theme":"dark"}',
            },
        );

        is($row->{name}, 'Solo', "a connection works without an ORM");
        like($row->{prefs}, qr/"theme": ?"dark"/, "prefs as JSON text");
    }

    my $conn = $orm->connection;

    # is_canon
    {
        my $ann  = $conn->insert(users => {name => 'Ann'});
        my $copy = {%$ann};

        $conn->is_canon(users => $ann);     # 1: the canonical copy
        $conn->is_canon(users => $copy);    # 0: the same row, but another hash

        is($conn->is_canon(users => $ann),  1, "the hash returned by the insert is canonical");
        is($conn->is_canon(users => $copy), 0, "a copy of it is not");
    }

    # canon_status
    {
        my $ann = $conn->insert(users => {name => 'Ann'});
        $conn->canon_status(users => $ann);    # undef: canonical

        my $anne = $conn->update_row(users => $ann, {name => 'Anne'});
        $conn->canon_status(users => $ann);    # {cause => 'replaced'}

        is($conn->canon_status(users => $anne), undef,                 "the new row data is canonical");
        is($conn->canon_status(users => $ann),  {cause => 'replaced'}, "the old is replaced");
    }

    # insert
    {
        my $ann = $conn->insert(users => {name => 'Ann'});    # every field, the generated id included

        my $bo = $conn->insert(
            users => {
                name  => 'Bo',
                prefs => '{"theme":"dark"}',
            },
            raw => 1,
        );

        my $cy = $conn->insert(users => {name => 'Cy'}, read_back => 'off');    # {id => $new_id, name => 'Cy'}

        $conn->insert(users => {name => 'Di'}, void => 1);

        is([sort keys %$ann], [qw/created email id name prefs uuid/], "every field of the row");
        ok($ann->{id}, "with the generated id");
        like($bo->{prefs}, qr/"theme": ?"dark"/, "raw values sent as given");
        is($cy,            {id => T(), name => 'Cy'}, "off: the values and the key");
        is($named->('Di'), 1,                         "void inserts");
    }

    # insert_many
    {
        # these two work on every database
        $conn->insert_many(users => [{name => 'Ed'}, {name => 'Flo'}], void => 1);
        my $count = $conn->insert_many(users => [{name => 'Gus'}, {name => 'Hal'}], count => 1);    # 2

        # getting rows back without giving their keys needs a database with RETURNING
        my $rows = $conn->insert_many(users => [{name => 'Ira'}, {name => 'Jay'}], read_back => 'full');

        is($named->($_),                1,              "void inserts $_") for qw/Ed Flo/;
        is($count,                      2,              "count");
        is([map { $_->{name} } @$rows], ['Ira', 'Jay'], "the rows' row data");
    }

    # upsert
    {
        my $ann = $conn->upsert(users => {email => 'ann@example.com', name => 'Ann'}, by => ['email']);

        # the same email, so this updates the name of the row above
        my $new = $conn->upsert(users => {email => 'ann@example.com', name => 'Ann B'}, by => ['email']);

        is([$new->{id}, $new->{name}], [$ann->{id}, 'Ann B'], "the same row, with the new name");

        $conn->delete_row(users => $new);
    }

    # upsert_many
    {
        my $users = $conn->upsert_many(
            users => [
                {email => 'ann@example.com', name => 'Ann'},
                {email => 'bo@example.com',  name => 'Bo'},
            ],
            by => ['email'],
        );

        is([map { $_->{name} } @$users], ['Ann', 'Bo'], "the rows, in input order");

        $conn->delete_row(users => $_) for @$users;
    }

    # update_row
    {
        my $ann = $conn->insert(users => {name => 'Ann'});
        my $new = $conn->update_row(users => $ann, {email => 'ann@example.com'});    # $ann is stale now

        my $renamed = $conn->update_row(
            users => $new,
            {name => 'Anne'},
            cas => ['name'],
        );
        die "Ann was renamed elsewhere" unless $renamed;

        is($new->{email},                                                                        'ann@example.com',     "the new row data");
        is($conn->canon_status(users => $ann),                                                   {cause => 'replaced'}, "the old row data is stale");
        is($renamed->{name},                                                                     'Anne',                "the compare-and-swap wrote");
        is($conn->update_row(users => $new, {name => 'X'}, cas => ['name'], enforce_canon => 0), undef,                 "a miss returns undef");
    }

    # delete_row
    {
        my $id = $conn->insert(users => {name => 'Bo'})->{id};

        my $ann   = $conn->insert(users => {name => 'Ann'});
        my $count = $conn->delete_row(users => $ann);          # 1

        # delete by the key alone, which is not the canonical copy, so turn the check off
        my $gone = $conn->delete_row(users => {id => $id}, enforce_canon => 0);

        is($count, 1, "deleted");
        is($gone,  1, "deleted by the key");
    }

    # refresh_row
    {
        my $ann = $conn->insert(users => {name => 'Ann'});
        my $id  = $ann->{id};

        my $found = $conn->refresh_row(users => $id);                # the canonical copy
        my $fresh = $conn->refresh_row(users => $id, cache => 0);    # read from the database

        my $named = $conn->refresh_row(
            users  => $id,
            cache  => 0,
            fields => ['name'],
        );                                                           # {id => $id, name => 'Ann'}

        ref_is($found, $ann, "the cached entry");
        is($fresh->{name},                   'Ann',                      "cache => 0");
        is($named,                           {id => $id, name => 'Ann'}, "the field asked for and the key");
        is($conn->is_canon(users => $named), 1,                          "now the canonical copy");
    }

    # select
    {
        my $id = $conn->insert(users => {name => 'Sel'})->{id};

        my $source = $orm->handle('users')->source;
        my $rows   = $conn->select($source, 'SELECT id, name FROM users WHERE id = ?', [[id => $id]]);

        my $pending = $conn->select($source, 'SELECT 1 AS one', [], async => 1);
        my $ready   = $pending->{ready}->();                                       # true once the result is in
        my $later   = $pending->{collect}->();                                     # waits, then [{one => 1}]

        is($rows,                                [{id => $id, name => 'Sel'}], "the rows");
        is($conn->is_canon(users => $rows->[0]), 0,                            "not added to the lookup table");
        is($later,                               [{one => 1}],                 "collect waits for the rows");
    }

    # bulk_write
    {
        my $id = $conn->insert(users => {name => 'Bulk'})->{id};
        $conn->insert(posts => {user_id => $id, title => 'Hello'});

        my $source = $orm->handle('posts')->source;
        my $bumped = $conn->bulk_write($source, 'UPDATE posts SET views = views + 1 WHERE user_id = ?', [[user_id => $id]]);

        my $deleted = $conn->bulk_write(
            $source,
            'DELETE FROM posts WHERE user_id = ?',
            [[user_id => $id]],
            mark_deleted => 1,
            keys         => ['SELECT id FROM posts WHERE user_id = ?', [[user_id => $id]]],    # where DELETE has no RETURNING
        );

        is($bumped,  1, "the rows updated");
        is($deleted, 1, "the rows deleted");
    }

    # do
    {
        my $id = $conn->insert(users => {name => 'Do'})->{id};
        $conn->insert(posts => {user_id => $id, title => 'Hello'});

        my $rows = $conn->do('UPDATE posts SET views = 0 WHERE user_id = ?', [$id]);

        is($rows, 1, "the rows updated");
    }

    # txn
    {
        my (@begins, $inserts);
        my $guard = on_execute {
            my ($sql) = @_;
            push @begins => $sql if $sql =~ m/^BEGIN/;
            # Lu's first try fails as a serialization failure would
            die DBIx::QuickORM::Exception::DB->new(kind => 'serialization_failure', errstr => 'could not serialize')
                if $sql =~ m/^INSERT/ && ++$inserts == 3;
        };

        my $txn = $conn->txn(isolation => 'repeatable read');
        $conn->insert(users => {name => 'Jo'});
        $txn->commit;

        my $kim = $conn->txn(sub { $conn->insert(users => {name => 'Kim'}) });

        my $id = $conn->txn(
            retry => 3,
            sub { $conn->insert(users => {name => 'Lu'})->{id} },
        );

        sub in_txn {
            my ($conn, $code) = @_;
            return $conn->txn(caller => [caller], $code);
        }

        undef $guard;
        is($begins[0],      'BEGIN ISOLATION LEVEL REPEATABLE READ', "isolation sends its BEGIN");
        is(scalar(@begins), 4,                                       "retry ran the block again, in a new transaction");
        is($named->($_),    1,                                       "$_ committed") for qw/Jo Kim Lu/;
        is($kim->{name},    'Kim',                                   "the block's return");
        ok($id, "the retried block's return");

        my $line = __LINE__ + 1;
        my $at   = in_txn($conn, sub { $_[0]->opened_at });
        like($at, qr/Connection\.t line $line$/, "the wrapper's caller is where the transaction opened");
    }

    # commit_txn
    {
        my $txn = $conn->txn;
        $conn->insert(users => {name => 'Mo'});
        $conn->commit_txn($txn);    # commits the transaction

        is($named->('Mo'), 1, "committed");
    }

    # create_temp, temp_names, drop_temp
    {
        my $record = $conn->create_temp(
            'popular', 'view',
            ['CREATE TEMPORARY VIEW popular AS SELECT id, title FROM posts WHERE views > 100'],
            ['DROP VIEW popular'],
            sub { my ($record) = @_; $record->{pk} = ['id'] },    # a view has no primary key of its own
        );

        is($record->{pk}, ['id'], "setup adjusted the record");
        ok($conn->db_map->table_ref('popular'), "the view is in the map");

        my @names = $conn->temp_names;              # ('popular')
        my $kind  = $conn->temp_kind('popular');    # 'view', or undef
        my $why   = $conn->temp_gone('popular');    # undef, or 'dropped', 'rolled back', 'outcome unknown'

        is(\@names, ['popular'], "temp_names");
        is($kind,   'view',      "temp_kind");
        is($why,    undef,       "temp_gone");

        $conn->drop_temp('popular');

        is($conn->temp_gone('popular'), 'dropped', "dropped");
        is([$conn->temp_names],         [],        "none left");
    }

    # inline_binds
    {
        # SELECT id, name FROM users WHERE name = 'O''Neil' AND id > '10'
        my $sql = $conn->inline_binds(
            $orm->handle('users')->source,
            'SELECT id, name FROM users WHERE name = ? AND id > ?',
            [[name => "O'Neil"], [id => 10]],
        );

        is($sql, q{SELECT id, name FROM users WHERE name = 'O''Neil' AND id > '10'}, "the binds written in");
    }

    # deflate
    {
        my $db_form = $conn->deflate(users => {prefs => {theme => 'dark'}});    # {prefs => '{"theme":"dark"}'}

        use DBIx::QuickORM::Value qw/inflated/;

        # {name => 'Ann', prefs => '{"theme":"dark"}'}
        my $mixed = $conn->deflate(
            users => {
                name  => 'Ann',
                prefs => inflated({theme => 'dark'}),
            },
            raw => 1,
        );

        is($db_form, {prefs => '{"theme":"dark"}'},                 "deflated");
        is($mixed,   {name  => 'Ann', prefs => '{"theme":"dark"}'}, "the marked value deflated under raw");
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
    }

    # guard_statement
    {
        $conn->dbh->begin_work;
        $conn->guard_statement('COMMIT');
        $conn->dbh->commit;

        ok($conn->dbh->{AutoCommit}, "the driver commit ended the transaction");
    }

    # lose_session
    {
        my $broken = mock {} => (add => [rollback => sub { die "rollback failed\n" }]);
        my $lost   = 0;
        my $conn   = mock {} => (add => [dbh => sub { $broken }, lose_session => sub { $lost++ }]);

        my $err = dies {
            unless (eval { $conn->dbh->rollback; 1 }) {
                my $err = $@;
                $conn->lose_session;
                die $err;
            }
        };

        is($err,  "rollback failed\n", "the rollback's error is rethrown");
        is($lost, 1,                   "after the session is lost");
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

    my $orm  = DBIx::QuickORM->new(connect => sub { $db->connect }, read_back => 'full');
    my $conn = $orm->connection;
    is(!!$conn->dialect->supports_returning_delete, $set->{family} eq 'MariaDB', "$set->{name}: RETURNING on DELETE only on MariaDB, so keys is needed on MySQL only");

    my $id   = $conn->insert(users => {name    => 'Ann'})->{id};
    my $post = $conn->insert(posts => {user_id => $id, title => 'Hello'});

    my $source = $orm->handle('posts')->source;

    my $deleted = $conn->bulk_write(
        $source,
        'DELETE FROM posts WHERE user_id = ?',
        [[user_id => $id]],
        mark_deleted => 1,
        keys         => ['SELECT id FROM posts WHERE user_id = ?', [[user_id => $id]]],    # where DELETE has no RETURNING
    );

    is($deleted,                            1,                    "$set->{name}: the rows deleted");
    is($conn->canon_status(posts => $post), {cause => 'deleted'}, "$set->{name}: a held row is marked deleted");

    # execute
    {
        my $t  = $orm->connection->db_map->table_ref('users');
        my $id = $conn->insert(users => {name => 'Run'})->{id};

        my $sth = $conn->execute($t->{fields}, 'SELECT id, name FROM users WHERE id = ?', [[id => $id]]);

        is($sth->fetchrow_arrayref, [$id, 'Run'], "execute() returns the executed handle");
    }
};

done_testing;
