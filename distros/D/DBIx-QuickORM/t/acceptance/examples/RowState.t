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

    my $state = DBIx::QuickORM::RowState->state($row_data);    # 'deleted', 'vivified', or undef

    my $rs = DBIx::QuickORM::RowState->new;
    $rs->push_level;                                           # a transaction or savepoint begins
    $rs->mark_inserted($row_data);
    $rs->rollback_level;                                       # $row_data is now vivified

    is($state,                                     undef,      "no mark");
    is(DBIx::QuickORM::RowState->state($row_data), 'vivified', "a rolled back insert");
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

    $rs->rollback_level;    # both are now vivified

    is(DBIx::QuickORM::RowState->state($old), 'vivified', "the inserted hash");
    is(DBIx::QuickORM::RowState->state($new), 'vivified', "and the one carried");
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
    $rs->commit_level;      # the savepoint hands its record to the transaction
    $rs->rollback_level;    # so the transaction's rollback marks $data vivified

    is(DBIx::QuickORM::RowState->state($data), 'vivified', "carried to the transaction");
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
    $rs->clear_levels;      # the outcome is unknown
    $rs->rollback_level;    # marks nothing, because $data has no state

    is(DBIx::QuickORM::RowState->state($data), undef, "the records were forgotten");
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
    is(DBIx::QuickORM::RowState->state($new), 'vivified', "mark_inserted");
}

done_testing;
