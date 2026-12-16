# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/RowState.pm. Whenever an example
# there changes, change its copy here to match: t/acceptance/Examples.t fails while any example has
# no copy in an example test.
use Test2::V0;

use DBIx::QuickORM::RowState;

# SYNOPSIS
{
    my $row_data = {
        id   => 1,
        name => 'Ann',
    };

    my $state = DBIx::QuickORM::RowState->state($row_data);    # 'deleted', 'rolled_back', 'key_lost', 'vivified', or undef

    my $rs = DBIx::QuickORM::RowState->new;
    $rs->push_level;                                           # a transaction or savepoint begins
    $rs->mark_inserted($row_data);
    $rs->rollback_level;                                       # $row_data is now rolled_back

    is($state,                                     undef,         "no mark");
    is(DBIx::QuickORM::RowState->state($row_data), 'rolled_back', "a rolled back insert");
}

# copy
{
    my $rs   = DBIx::QuickORM::RowState->new;
    my $data = {
        id   => 1,
        name => 'Ann',
    };

    $rs->push_level;
    $rs->mark_deleted($data);

    my $copy = {%$data};
    DBIx::QuickORM::RowState->copy($data, $copy);
    my $origin = DBIx::QuickORM::RowState->deleted_origin($copy);    # $data
    my $gone   = DBIx::QuickORM::RowState->state($copy);             # 'deleted'

    $rs->rollback_level;
    my $state = DBIx::QuickORM::RowState->state($copy);              # undef, unmarked along with $data

    ref_is($origin, $data, "a copy follows the hash first marked");
    is($gone,                                  'deleted', "the copy reads as deleted");
    is($state,                                 undef,     "the rollback unmarked both");
    is(DBIx::QuickORM::RowState->state($data), undef,     "the original too");
}

# mark_key_lost / key_lost_by
{
    my $data = {name => 'Ann'};

    my $rs = DBIx::QuickORM::RowState->new;
    $rs->mark_key_lost(['main', 'app.pl', 7, 'DBIx::QuickORM::update_row'], $data);
    my $state = DBIx::QuickORM::RowState->state($data);    # 'key_lost'

    my $by = DBIx::QuickORM::RowState->key_lost_by($data); # ['main', 'app.pl', 7, 'DBIx::QuickORM::update_row']

    is($state, 'key_lost',                                          "mark_key_lost");
    is($by,    ['main', 'app.pl', 7, 'DBIx::QuickORM::update_row'], "key_lost_by");
}

# carry_inserted
{
    my $rs  = DBIx::QuickORM::RowState->new;
    my $old = {
        id   => 1,
        name => 'Ann',
    };

    $rs->push_level;
    $rs->mark_inserted($old);

    # an update gave the row new row data
    my $new = {
        id   => 1,
        name => 'Annie',
    };
    $rs->carry_inserted($old, $new);

    $rs->rollback_level;    # both are now rolled_back

    is(DBIx::QuickORM::RowState->state($old), 'rolled_back', "the inserted hash");
    is(DBIx::QuickORM::RowState->state($new), 'rolled_back', "and the one carried");
}

# commit_level
{
    my $rs   = DBIx::QuickORM::RowState->new;
    my $data = {
        id   => 1,
        name => 'Ann',
    };

    $rs->push_level;        # a transaction
    $rs->push_level;        # a savepoint
    $rs->mark_inserted($data);
    $rs->commit_level;      # the savepoint's record moves to the transaction
    $rs->rollback_level;    # so the transaction's rollback makes $data rolled_back

    is(DBIx::QuickORM::RowState->state($data), 'rolled_back', "carried to the transaction");
}

# clear_levels
{
    my $rs   = DBIx::QuickORM::RowState->new;
    my $data = {
        id   => 1,
        name => 'Ann',
    };

    $rs->push_level;
    $rs->mark_inserted($data);
    $rs->clear_levels;      # the outcome is unknown, so $data is rolled_back
    $rs->rollback_level;    # marks nothing more

    is(DBIx::QuickORM::RowState->state($data), 'rolled_back', "the records were marked, then forgotten");
}

# state / mark_vivified / mark_deleted / deleted_origin / push_level / rollback_level / mark_inserted
{
    my $rs       = DBIx::QuickORM::RowState->new;
    my $row_data = {id => 1, name => 'Ann'};
    my $data     = {id => 2, name => 'Bob'};

    DBIx::QuickORM::RowState->mark_vivified($row_data);

    my $state = DBIx::QuickORM::RowState->state($row_data);
    is($state, 'vivified', "mark_vivified");

    $rs->push_level;
    $rs->mark_deleted($data);
    my $copy = {%$data};
    DBIx::QuickORM::RowState->copy($data, $copy);

    my $origin = DBIx::QuickORM::RowState->deleted_origin($copy);
    ref_is($origin, $data, "deleted_origin");

    $rs->rollback_level;
    is(DBIx::QuickORM::RowState->state($data), undef, "rollback_level unmarks");

    my $new = {id => 3, name => 'Cy'};
    $rs->push_level;
    $rs->mark_inserted($new);
    $rs->rollback_level;
    is(DBIx::QuickORM::RowState->state($new), 'rolled_back', "mark_inserted");
}

# mark_stored / rolled_back / blocked / insert_refused
{
    my $rs       = DBIx::QuickORM::RowState->new;
    my $row_data = {id => 4, name => 'Di'};
    my @rows     = ({id => 5, name => 'Ed'});

    $rs->push_level;
    $rs->mark_stored($row_data);
    $rs->mark_inserted(@rows);
    $rs->rollback_level;

    my $kind = DBIx::QuickORM::RowState->rolled_back($row_data);
    is($kind, 'stored', "rolled_back");

    my $dead = DBIx::QuickORM::RowState->insert_refused(@rows);
    ref_is($dead, $rows[0], "insert_refused");

    my $blocked = DBIx::QuickORM::RowState->blocked($row_data);
    ok($blocked, "blocked");
}

done_testing;
