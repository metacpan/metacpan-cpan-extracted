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
    my $orm = DBIx::QuickORM->new(dbh => $db->connect, row_class => undef);

    # SYNOPSIS
    my $t = $orm->temp_table(sub {
        my $t = shift;
        $t->add_column('id', {
            db_type     => 'integer',
            primary_key => 1,
        });
    });

    $t->handle->insert({id => 1});
    my @rows = $orm->handle($t)->all;

    $t->drop;

    is(\@rows, [{id => 1}], "the temporary table held its row");
    ok(!$t->is_live, "until dropped");

    # drop
    {
        my $t = $orm->temp_table(sub { $_[0]->add_column('id', {db_type => 'integer'}) });

        my $txn = $orm->txn;
        $t->drop;
        $txn->rollback;
        my $back = $t->is_live;    # true: the rollback undid the drop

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
        is($new->name, $name, "they share the name");
    }
};

done_testing;
