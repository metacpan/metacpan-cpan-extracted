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
    is($rs->state($two),       'rolled_back', "A savepoint rollback marks what it inserted rolled_back");
    is($rs->rolled_back($two), 'inserted',    "as inserted");
    is($rs->state($one),       undef,         "but not what its parent inserted");

    $rs->push_level;
    $rs->mark_inserted($three);
    $rs->commit_level;
    is($rs->state($three), undef, "A savepoint commit marks nothing");
    $rs->rollback_level;
    is([map { $rs->state($_) } $one, $three], ['rolled_back', 'rolled_back'], "and carries its inserts to the parent, whose rollback marks them");

    my $gone = {id => 4};
    $rs->push_level;
    $rs->mark_inserted($gone);
    $rs->mark_deleted($gone);
    my $copy = {%$gone};
    $RS->copy($gone, $copy);
    $rs->rollback_level;
    is([map { $rs->state($_) } $gone, $copy], ['rolled_back', 'rolled_back'], "A hash inserted then deleted ends up rolled_back, and so does its copy");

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
    is([map { $rs->state($_) } $old, $new, $newer], ['rolled_back', 'rolled_back', 'rolled_back'], "which marks it and what it was carried to when it rolls back");
    is($rs->state($other),                          undef,                                         "A hash not inserted carries nothing");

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

subtest mark_key_lost => sub {
    my $rs    = $RS->new;
    my $frame = ['main', 'app.pl', 7, 'DBIx::QuickORM::update_row'];
    my ($new, $old, $kept, $before) = map { {id => $_} } 1 .. 4;

    $rs->mark_key_lost($frame, $before);
    $rs->push_level;
    $rs->push_level;
    $rs->mark_key_lost($frame, $new, $old);
    is([map { $rs->state($_) } $new, $old], ['key_lost', 'key_lost'], "mark_key_lost marks the new and the old row data");
    ref_is($rs->key_lost_by($old), $frame, "and records the frame");
    $rs->commit_level;
    $rs->rollback_level;
    is($rs->state($old),    undef,      "A rollback unmarks the old row data, carried up by a savepoint commit");
    is($rs->state($new),    'key_lost', "but not the new row data, which has no key");
    is($rs->state($before), 'key_lost', "nor a hash marked outside a transaction");

    $rs->push_level;
    $rs->mark_key_lost($frame, $new, $kept);
    $rs->commit_level;
    is($rs->state($kept), 'key_lost', "A root commit keeps the mark");

    my $plain = {id => 5};
    $rs->mark_key_lost(undef, $plain);
    is($rs->state($plain),       'key_lost', "Without a frame the hash is still marked");
    is($rs->key_lost_by($plain), 1,          "and key_lost_by() returns 1");
};

subtest clear_levels => sub {
    my $rs = $RS->new;
    my ($del, $ins) = map { {id => $_} } 1, 2;
    $rs->push_level;
    $rs->mark_deleted($del);
    $rs->mark_inserted($ins);
    $rs->clear_levels;
    $rs->rollback_level;
    is([map { $rs->state($_) } $del, $ins], ['deleted', 'rolled_back'], "A transaction whose outcome is unknown marks its inserts rolled_back, keeps its deletes, and forgets its records");
};

subtest rolled_back => sub {
    my $rs = $RS->new;
    my ($read, $ins, $both, $held, $out, $kept, $sp) = map { {id => $_} } 1 .. 7;

    $rs->push_level;
    $rs->mark_inserted($ins, $both);
    $rs->mark_stored($read, $both);
    $rs->rollback_level;
    is([map { $RS->rolled_back($_) } $read, $ins, $both], ['stored', 'inserted', 'inserted'], "A rollback makes stored row data 'stored' and inserted row data 'inserted'");
    is($RS->state($read),                                 'rolled_back',                      "which state() reports");
    ok($RS->blocked($read), "and blocked() reports");
    ok(!$RS->blocked($out), "Unmarked row data is not blocked");
    ref_is($RS->insert_refused($out, $ins, $read), $ins, "insert_refused() finds the first rolled-back hash, inserted");
    ref_is($RS->insert_refused($out, $read), $read, "or only read");
    is($RS->insert_refused($out), undef, "and not unmarked row data");

    $rs->push_level;
    $rs->push_level;
    $rs->mark_stored($sp);
    $rs->commit_level;
    $rs->mark_stored($kept);
    is($RS->rolled_back($sp), undef, "A savepoint commit leaves its row data live");
    $rs->commit_level;
    is([map { $RS->rolled_back($_) } $sp, $kept], [undef, undef], "and so does a root commit");

    $rs->push_level;
    $rs->push_level;
    $rs->mark_stored($held);
    $rs->commit_level;
    $rs->clear_levels;
    is($RS->rolled_back($held), 'stored', "clear_levels() makes every open level's row data rolled_back, savepoints committed into them too");
    $rs->rollback_level;
    $rs->rollback_level;
    $rs->mark_stored($out);
    is($RS->rolled_back($out), undef, "Outside a transaction nothing is stored");

    my $copy = {%$read};
    $RS->copy($read, $copy);
    is($RS->rolled_back($copy), 'stored', "A copy keeps the mark");

    my $lost = {id => 8};
    $rs->push_level;
    $rs->mark_inserted($lost);
    $rs->mark_key_lost(undef, $lost);
    $rs->rollback_level;
    is($RS->state($lost), 'rolled_back', "rolled_back outranks key_lost");
};

subtest token_replacement => sub {
    my $rs = $RS->new;
    my ($a, $b, $c, $d) = map { {id => $_} } 1 .. 4;

    $rs->push_level;
    $rs->mark_stored($a);
    $rs->push_level;
    $rs->mark_stored($a);
    $rs->rollback_level;
    is($RS->rolled_back($a), 'stored', "A root store, then a savepoint store that rolls back, blocks the hash");
    $rs->rollback_level;

    $rs->push_level;
    $rs->push_level;
    $rs->mark_stored($b);
    $rs->commit_level;
    $rs->mark_stored($b);
    $rs->commit_level;
    is($RS->rolled_back($b), undef, "A savepoint commit, then a store in the parent, leaves it live");

    $rs->push_level;
    $rs->push_level;
    $rs->mark_stored($c);
    $rs->commit_level;
    $rs->rollback_level;
    is($RS->rolled_back($c), 'stored', "An inner commit, then an outer rollback, blocks it");

    $rs->push_level;
    $rs->mark_stored($d);
    $rs->rollback_level;
    $rs->push_level;
    $rs->mark_stored($d);
    $rs->mark_inserted($d);
    $rs->commit_level;
    is($RS->rolled_back($d), 'stored', "A dead token sticks: storing the hash again and committing does not unblock it");

    my $e = {id => 5};
    $rs->push_level;
    $rs->mark_stored($e);
    $rs->commit_level;
    is($RS->_stored_token($e), {outside => 1}, "A root commit leaves the outside token in place");
    is($RS->state($e),         undef,          "A token a root commit made outside reads as no state");
    is($RS->_stored_token($e), undef,          "and reading the state drops it");

    my ($old, $new) = ({id => 6}, {id => 6});
    $rs->push_level;
    $rs->mark_inserted($new);
    $rs->rollback_level;
    $rs->push_level;
    $rs->mark_inserted($old);
    $rs->carry_inserted($old, $new);
    $rs->commit_level;
    is($RS->rolled_back($new), 'inserted', "carry_inserted() keeps a dead token too");

    # A committed insert left G an outside token. Carrying it onto C, which a later level inserted, must not
    # replace C's live token, or the rollback of that level would leave C writable.
    my ($g, $c2) = ({id => 7}, {id => 7});
    $rs->push_level;
    $rs->mark_inserted($g);
    $rs->commit_level;
    $rs->push_level;
    $rs->mark_inserted($c2);
    $rs->carry_inserted($g, $c2);
    $rs->rollback_level;
    is($RS->rolled_back($c2), 'inserted', "carry_inserted() does not carry an insert a root commit made outside");
};

subtest deferred_stored => sub {
    my $rs = $RS->new;
    my ($data, $sp, $held) = map { {id => $_} } 1 .. 3;

    $rs->push_level;
    $rs->_defer_stored($data);
    is($RS->state($data), undef, "A deferred hash holds no mark before a rollback");
    $rs->rollback_level;
    is($RS->state($data), 'rolled_back', "The rollback marks the deferred hash");

    $rs->push_level;
    $rs->push_level;
    $rs->_defer_stored($sp);
    $rs->commit_level;
    $rs->push_level;
    $rs->_defer_stored($held);
    $rs->clear_levels;
    is([map { $RS->rolled_back($_) } $sp, $held], ['stored', 'stored'], "clear_levels() marks what every open level deferred, savepoints committed into them too");
};

subtest copy_chain => sub {
    my $rs   = $RS->new;
    my $data = {id => 1};
    $rs->push_level;
    $rs->_defer_stored($data);
    my $last = $data;
    for (1 .. 300) {
        my $copy = {%$last};
        $RS->copy($last, $copy);
        $last = $copy;
    }
    $rs->rollback_level;
    my $state;
    is(warns { $state = $RS->state($last) }, 0,             "The copy of a copy of a deferred hash follows it with no deep recursion");
    is($state,                               'rolled_back', "and is rolled_back with it");

    my $viv = {id => 2};
    $RS->mark_vivified($viv);
    my $copy = {%$viv};
    $RS->copy($viv, $copy);
    is($RS->state($copy), 'vivified', "A copy of a vivified hash is vivified and follows nothing");
};

subtest stored_set => sub {
    my $rs   = $RS->new;
    my $set  = sub { $rs->{levels}->[-1]->{stored} };
    my $data = {id => 1};

    $rs->push_level;
    $rs->_defer_stored($data) for 1 .. 1000;
    is(scalar(keys %{$set->()}), 1, "Many stores of one hash leave one entry");

    $rs->_defer_stored({id => $_}) for 2 .. 501;
    ok(keys(%{$set->()}) < 64, "Freed hashes are compacted away");

    for (1 .. 50) {
        $rs->push_level;
        my @rows = map { {id => $_} } 1 .. 10;
        $rs->_defer_stored($_) for @rows;
        $rs->commit_level;
    }
    ok(keys(%{$set->()}) < 64, "also those that came from savepoints");

    # A freed hash leaves its address with an undef value. Perl rarely hands that address to a new hash at once, so
    # the slot is made by hand.
    my $reused = {id => 'new'};
    $set->()->{Scalar::Util::refaddr($reused)} = undef;
    $rs->_defer_stored($reused);

    my ($in_parent, $in_child) = ({id => 'p'}, {id => 'c'});
    $rs->_defer_stored($in_parent);
    $rs->push_level;
    $rs->_defer_stored($in_parent);
    $rs->_defer_stored($in_child);
    $rs->commit_level;
    ok($set->()->{Scalar::Util::refaddr($in_child)}, "A savepoint commit merges its set into the parent's");

    $rs->rollback_level;
    is([map { $RS->rolled_back($_) } $data, $in_parent, $in_child], ['stored', 'stored', 'stored'], "and the rollback marks every hash the set holds");
    is($RS->rolled_back($reused),                                   'stored',                       "A new hash at a freed hash's address is marked too");
};

subtest stored_merge_onto_freed_slot => sub {
    my $rs   = $RS->new;
    my $data = {id => 1};
    $rs->push_level;
    $rs->_defer_stored({id => 0});
    $rs->{levels}->[-1]->{stored}->{Scalar::Util::refaddr($data)} = undef;    # a freed hash once had this address
    $rs->push_level;
    $rs->_defer_stored($data);
    $rs->commit_level;
    $rs->rollback_level;
    is($RS->rolled_back($data), 'stored', "A savepoint commit fills a parent's slot that a freed hash left");
};

done_testing;
