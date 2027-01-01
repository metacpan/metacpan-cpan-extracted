# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Dialect/Generic.pm. Whenever an
# example there changes, change its copy here to match: t/acceptance/Examples.t fails while any
# example has no copy in an example test.
use Test2::V0;

use lib 't/lib';
use DBIx::QuickORM::Test qw/do_for_all_dbs/;

{
    require DBIx::QuickORM::Dialect::Generic;

    my $db2 = DBIx::QuickORM::Dialect::Generic->new(
        limit     => 'fetch',
        returning => {
            insert => sub {
                my ($sql, $fields) = @_;
                return "SELECT $fields FROM FINAL TABLE ($sql)";
            },
        },
    );

    my $sql = $db2->returning_write_sql('insert', 'INSERT INTO "tags" ("name")', ' VALUES (?)', ['id']);
    # 'SELECT "id" FROM FINAL TABLE (INSERT INTO "tags" ("name") VALUES (?))'

    is($sql, 'SELECT "id" FROM FINAL TABLE (INSERT INTO "tags" ("name") VALUES (?))', "the statement from the sub");

    my $fetch     = $db2->limit;              # 'fetch'
    my $datetime  = $db2->datetime;           # undef
    my $nested    = $db2->savepoints;         # undef
    my $schema    = $db2->schema;             # undef
    my @returning = keys %{$db2->returning};  # ('insert')

    is([$fetch, $datetime, $nested, $schema, @returning], ['fetch', undef, undef, undef, 'insert'], "the options");

    my $page = $db2->limit_sql(10, 20, 1);    # 'OFFSET 20 ROWS FETCH NEXT 10 ROWS ONLY'
    is($page, 'OFFSET 20 ROWS FETCH NEXT 10 ROWS ONLY', "limit_sql");

    my $user_dates = DBIx::QuickORM::Dialect::Generic->new(datetime => 'DateTime::Format::Pg');
    my ($parser, $formatter) = $user_dates->datetime_format;    # ('DateTime::Format::Pg', 'DateTime::Format::Pg')
    is([$parser, $formatter], ['DateTime::Format::Pg', 'DateTime::Format::Pg'], "datetime_format");

    my $limits = $db2->supports_limit;                          # 1
    is($limits, 1, "supports_limit");

    {
        my $nested = $db2->supports_savepoints;                 # 0
        is($nested, 0, "supports_savepoints");
    }

    {
        my @sql = $db2->release_savepoint_sql('one');           # ()
        is(\@sql, [], "release_savepoint_sql");
    }

    my $insert = $db2->supports_returning_insert;               # 1
    my $update = $db2->supports_returning_update;               # 0
    is([$insert, $update], [1, 0], "supports_returning_insert and supports_returning_update");

    {
        my $plain = DBIx::QuickORM::Dialect::Generic->new(returning => 1);
        my $sql   = $plain->returning_write_sql('insert', 'INSERT INTO "tags" ("name")', ' VALUES (?)', ['id']);
        # 'INSERT INTO "tags" ("name") VALUES (?) RETURNING "id"'

        is($sql, 'INSERT INTO "tags" ("name") VALUES (?) RETURNING "id"', "returning_write_sql without a sub");
    }

    my $ok = eval { $db2->create_table_sql(users => {}); 1 };    # croaks with the reason
    like([$ok, $@], [undef, qr/cannot create tables or views/], "create_table_sql croaks");
}

do_for_all_dbs {
    my ($db, $set) = @_;
    skip_all "The examples run on PostgreSQL" unless $set->{family} eq 'PostgreSQL';

    my $setup = $db->connect;
    $setup->do('CREATE TABLE users (id SERIAL PRIMARY KEY, name VARCHAR(100) NOT NULL, email VARCHAR(200))');
    my $connect = sub { $db->connect };

    use DBIx::QuickORM;
    use DBIx::QuickORM::Dialect::Generic;

    my $orm = DBIx::QuickORM->new(
        connect => $connect,
        dialect => DBIx::QuickORM::Dialect::Generic->new(
            limit      => 'fetch',
            datetime   => 'DateTime::Format::Pg',
            savepoints => 1,
            returning  => 1,
        ),
    );

    my $user = $orm->insert(users => {name => 'Ann', email => 'ann@example.com'});
    is($user->field('id'), 1, "the row is written and read back");

    my $dialect = $orm->connection->dialect;
    my $dbh     = $orm->connection->dbh;

    my $tables = $dialect->scan($dbh);
    my $pk     = $tables->{users}->{pk};    # ['id']
    is($pk, ['id'], "scan");

    my $schema = $dialect->namespace($dbh);    # 'public' on PostgreSQL
    is($schema, 'public', "namespace");

    my $key = $dialect->scan_cache_key($dbh, $dialect->namespace($dbh));
    like($key, qr/^\QDBIx::QuickORM::Dialect::Generic\E\0.*\0public\z/s, "scan_cache_key");

    $orm->insert(users => {name => 'Bob'});
    my $sth = $dbh->prepare(q{UPDATE users SET name = 'Cid'});
    $sth->execute;
    my $count = $dialect->write_count($sth);    # 2, if the table has two users
    is($count, 2, "write_count");

    my $id = $dialect->last_insert_id($dbh, 'users', 'id');    # the key of the row inserted last
    is($id, 2, "last_insert_id");
};

done_testing;
