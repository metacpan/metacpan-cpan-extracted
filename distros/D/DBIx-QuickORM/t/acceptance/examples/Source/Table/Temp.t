# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Source/Table/Temp.pm. Whenever an example there
# changes, change its copy here to match: t/acceptance/Examples.t fails while any example has no copy
# in an example test.
use Test2::V0;

use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Test::Examples;

do_for_pg {
    my ($db) = @_;
    my $orm = DBIx::QuickORM->new(connect => sub { $db->connect }, row_class => undef);     # rows as hashrefs

    my $make = sub {
        $orm->temp_table(sub { $_[0]->add_column('id', {db_type => 'integer', primary_key => 1}) });
    };

    # SYNOPSIS
    {
        my $t = $orm->temp_table(sub {
            my $t = shift;
            $t->add_column(
                'id', {
                    db_type     => 'integer',
                    primary_key => 1,
                }
            );
        });

        $t->handle->insert({id => 1});
        my @rows = $orm->handle($t)->all;

        $t->drop;

        is(\@rows, [{id => 1}], "the temporary table held its row");
        ok(!$t->is_live, "until dropped");
    }

    # handle
    {
        my $t = $make->();
        $t->handle->insert({id => $_}) for 1, 2;

        my $count = $t->handle->count;

        is($count, 2, "a handle over it");
    }

    # drop
    {
        my $t = $make->();

        $t->drop;

        ok(!$t->is_live, "dropped");
    }
    {
        my $t = $make->();

        my $txn = $orm->txn;
        $t->drop;
        $txn->rollback;
        my $back = $t->is_live;    # true

        ok($back, "the rollback undid the drop");

        # is_live
        my $name = $t->name;
        $t->drop;

        my $new = $orm->temp_table(
            sub { $_[0]->add_column('id', {db_type => 'integer'}) },
            name => $name,
        );

        my $old_live = $t->is_live;      # false: $t was dropped
        my $new_live = $new->is_live;    # true

        ok(!$old_live, "the dropped table is not live");
        ok($new_live,  "the new one with its name is");
    }

    # pk / select_fields / from_sql
    {
        my $t = $make->();

        my $pk = $t->pk;                 # ['id']

        my $fields = $t->select_fields(['id']);    # ['id']

        my ($from, $binds) = $t->from_sql($orm->connection->dialect);

        is($pk,     ['id'],               "pk");
        is($fields, ['id'],               "select_fields");
        is($from,   '"' . $t->name . '"', "from_sql: the quoted name");
        is($binds,  [],                   "from_sql: no binds");
    }
};

done_testing;
