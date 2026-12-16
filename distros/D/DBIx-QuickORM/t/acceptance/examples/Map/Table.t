# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Map/Table.pm. Whenever an example
# there changes, change its copy here to match: t/acceptance/Examples.t fails while any example has
# no copy in an example test.
use Test2::V0;

use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Map::Table;
use DBIx::QuickORM::Test::Examples;

do_for_pg {
    my ($db) = @_;
    $db->connect->do($SCHEMA);
    my $orm = DBIx::QuickORM->new(connect => sub { $db->connect });

    # SYNOPSIS
    {
        my $users = $orm->db_map->table('users');

        my $name   = $users->name;    # 'users'
        my $pk     = $users->pk;      # ['id']
        my $record = $users->();      # the record hashref, also returned by table_data()
        my $label  = "$users";        # 'DBIx::QuickORM::Map::Table(users)'

        my $have = ref($users) ? 1 : 0;    # a fast check: ref(), not a truth test

        is($have, 1, "ref() finds the table object");

        is($name, 'users', "name");
        is($pk,   ['id'],  "pk");
        ref_is($record, $users->table_data, "calling it gives the record");
        is($label, 'DBIx::QuickORM::Map::Table(users)', "it names its table as a string");
    }

    # new
    {
        my $table = DBIx::QuickORM::Map::Table->new({
            name   => 'notes',
            fields => {},
            pk     => undef,
            unique => [],
            fk     => {},
        });
        is($table->name, 'notes', "new wraps a record");
    }

    # table_data
    {
        my $fields = $orm->db_map->table('users')->table_data->{fields};
        ok($fields->{email}, "table_data gives the record");
    }
};

done_testing;
