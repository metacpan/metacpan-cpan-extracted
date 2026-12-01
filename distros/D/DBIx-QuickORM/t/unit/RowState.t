# Test origin: AI
use Test2::V0;

use DBIx::QuickORM::Debug;
use DBIx::QuickORM::RowState;

my $RS = 'DBIx::QuickORM::RowState';

subtest vivified => sub {
    my $viv = {id => 1};
    is($RS->state($viv), undef, "A hash starts with no state");
    $RS->mark_vivified($viv);
    is($RS->state($viv), 'vivified', "mark_vivified marks it");
    is($viv,             {id => 1},  "without touching the hash");
};

subtest mark_deleted => sub {
    my $rs = $RS->new;
    my ($one, $two, $three) = map { {id => $_} } 1 .. 3;

    $rs->mark_deleted($one);
    is($rs->state($one), 'deleted', "mark_deleted outside a transaction");

    $rs->push_level;
    $rs->mark_deleted($two);
    $rs->push_level;
    $rs->mark_deleted($three, $one);
    $rs->rollback_level;
    is($rs->state($three), undef,     "A savepoint rollback unmarks what it marked");
    is($rs->state($one),   'deleted', "but not a hash marked before it");
    is($rs->state($two),   'deleted', "nor one its parent marked");

    $rs->push_level;
    $rs->mark_deleted($three);
    $rs->commit_level;
    is($rs->state($three), 'deleted', "A savepoint commit keeps its marks");
    $rs->rollback_level;
    is($rs->state($three), undef, "carried into its parent, whose rollback unmarks them");
    is($rs->state($two),   undef, "with the parent's own");

    $rs->push_level;
    $rs->mark_deleted($two);
    $rs->commit_level;
    is($rs->state($two), 'deleted', "A root commit keeps them");

    my $by    = ['main', 'del.pl', 1, 'DBIx::QuickORM::delete_row'];
    my $debug = DBIx::QuickORM::Debug->new;
    my $noted = $RS->new(debug => $debug);
    my $four  = {id => 4};
    { local $debug->{caller} = $by; $noted->mark_deleted($four) }
    is($debug->deleted_by($four), $by, "With a Debug object, the marking call is noted");
};

subtest mark_inserted => sub {
    my $rs = $RS->new;

    my $out = {id => 1};
    $rs->mark_inserted($out);
    $rs->push_level;
    $rs->rollback_level;
    is($rs->state($out), undef, "Nothing is recorded outside a transaction");

    my ($one, $two, $three) = map { {id => $_} } 1 .. 3;
    $rs->push_level;
    $rs->mark_inserted($one);
    $rs->push_level;
    $rs->mark_inserted($two);
    $rs->rollback_level;
    is($rs->state($two), 'vivified', "A savepoint rollback marks what it inserted vivified");
    is($rs->state($one), undef,      "but not what its parent inserted");

    $rs->push_level;
    $rs->mark_inserted($three);
    $rs->commit_level;
    is($rs->state($three), undef, "A savepoint commit marks nothing");
    $rs->rollback_level;
    is([map { $rs->state($_) } $one, $three], ['vivified', 'vivified'], "and carries its inserts to the parent, whose rollback marks them");

    my $gone = {id => 4};
    $rs->push_level;
    $rs->mark_inserted($gone);
    $rs->mark_deleted($gone);
    my $copy = {%$gone};
    $RS->copy($gone, $copy);
    $rs->rollback_level;
    is([map { $rs->state($_) } $gone, $copy], ['vivified', 'vivified'], "A hash inserted then deleted ends up vivified, and so does its copy");

    my $kept = {id => 5};
    $rs->push_level;
    $rs->mark_inserted($kept);
    $rs->commit_level;
    is($rs->state($kept), undef, "A root commit drops the inserts");
};

subtest carry_inserted => sub {
    my $rs = $RS->new;

    my ($old, $new, $newer, $other) = map { {id => $_} } 1 .. 4;
    $rs->carry_inserted($old, $new);
    $rs->push_level;
    $rs->mark_inserted($old);
    $rs->push_level;
    $rs->carry_inserted($old,   $new);
    $rs->carry_inserted($other, $newer);
    $rs->rollback_level;
    is($rs->state($new), undef, "A savepoint rollback leaves a hash carried to its parent's insert");
    $rs->carry_inserted($new, $newer);
    $rs->rollback_level;
    is([map { $rs->state($_) } $old, $new, $newer], ['vivified', 'vivified', 'vivified'], "which marks it and what it was carried to when it rolls back");
    is($rs->state($other),                          undef,                                "A hash not inserted carries nothing");

    my ($kept, $then) = map { {id => $_} } 5, 6;
    $rs->push_level;
    $rs->mark_inserted($kept);
    $rs->carry_inserted($kept, $then);
    $rs->commit_level;
    is($rs->state($then), undef, "A root commit drops it");
};

subtest copy => sub {
    my $rs = $RS->new;

    my $viv = {id => 9};
    $RS->mark_vivified($viv);
    my $vcopy = {%$viv};
    $RS->copy($viv, $vcopy);
    is($RS->state($vcopy), 'vivified', "A vivified hash's copy is vivified");
    my $plain = {id => 8};
    $RS->copy({id => 8}, $plain);
    is($RS->state($plain), undef, "A hash with no state gives none");

    my $old = {id => 1};
    $rs->push_level;
    $rs->mark_deleted($old);
    my $copy  = {%$old};
    my $copy2 = {%$old};
    $RS->copy($old,  $copy);
    $RS->copy($copy, $copy2);
    is([map { $RS->state($_) } $copy, $copy2], ['deleted', 'deleted'], "Copies of a deleted hash, and copies of those, are deleted");
    ref_is($RS->deleted_origin($copy2), $old, "and lead back to the hash first marked");
    ref_is($RS->deleted_origin($old),   $old, "which is its own origin");
    $rs->rollback_level;
    is([map { $RS->state($_) } $old, $copy, $copy2], [undef, undef, undef], "and unmarked when the delete rolls back");

    $rs->push_level;
    $rs->mark_deleted($copy);
    is($RS->state($copy), 'deleted', "A copy still following an unmarked hash can be marked deleted again");
    $rs->rollback_level;
    is($RS->state($copy), undef, "and that mark rolls back too");
};

subtest clear_levels => sub {
    my $rs = $RS->new;
    my ($del, $ins) = map { {id => $_} } 1, 2;
    $rs->push_level;
    $rs->mark_deleted($del);
    $rs->mark_inserted($ins);
    $rs->clear_levels;
    $rs->rollback_level;
    is([map { $rs->state($_) } $del, $ins], ['deleted', undef], "A transaction whose outcome is unknown forgets its records, so nothing is undone");
};

done_testing;
