# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/SchemaBuilder/Table/Temp.pm. Whenever an example
# there changes, change its copy here to match: t/acceptance/Examples.t fails while any example has no
# copy in an example test.
use Test2::V0;

use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Test::Examples;

do_for_pg {
    my ($db) = @_;
    $db->connect->do($SCHEMA);
    my $orm = DBIx::QuickORM->new(dbh => $db->connect, row_class => undef);

    # SYNOPSIS, build
    {
        my $builder = $orm->temp_table(name => 'staged');
        $builder->add_column(id => {db_type => 'integer', primary_key => 1});
        my $temp = $builder->build;

        $temp->handle->insert({id => 1});

        is($temp->name,          'staged',    "the named builder built its table");
        is([$temp->handle->all], [{id => 1}], "which takes rows");
    }

    # add_column and add_foreign_key
    {
        my $scores = $orm->temp_table(sub {
            my $t = shift;
            $t->add_column(user_id => {db_type => 'integer', references => ['users', 'id']});
            $t->add_column(score   => {db_type => 'integer'});
        });

        $scores->handle->insert({user_id => 999, score => 1});    # no user 999 is needed

        is([$scores->handle->all],                       [{user_id => 999, score => 1}], "a key no user has is stored");
        is($orm->db_map->table_ref($scores->name)->{fk}, {users => [{user_id => 'id'}]}, "the map links the temp table to users");
    }
};

done_testing;
