# Test origin: AI
use Test2::V0;

use lib 't/lib';

use DBIx::QuickORM::LookupTable::Scoped;
use DBIx::QuickORM::Map;
use DBIx::QuickORM::RowState;
use DBIx::QuickORM::Test::LookupConformance;

lookup_conformance('DBIx::QuickORM::LookupTable::Scoped');

{

    package My::Stub::Connection;
    sub new          { bless {rs => DBIx::QuickORM::RowState->new}, shift }
    sub db_map       { DBIx::QuickORM::Map->new(tables => {users => {pk => ['id']}}) }
    sub retain_cache { 0 }
    sub debug        { undef }
    sub row_states   { $_[0]->{rs} }
}

my $CONN = My::Stub::Connection->new;
sub lookup { DBIx::QuickORM::LookupTable::Scoped->new(connection => $CONN) }

sub cause { my $st = $_[0]->canon_status(users => $_[1]); $st ? $st->{cause} : 'canon' }

subtest no_cache => sub {
    my $lt   = lookup();
    my $data = {id => 1};
    ref_is($lt->ingest(users => $data), $data, "ingest returns the row data given");
    is($lt->lookup(users => {id => 1}), undef, "and nothing is cached");
    ok(!$lt->caches, "caches is false");
    my $other = {id => 1};
    ok($lt->is_canon(users => $data) && $lt->is_canon(users => $other), "Outside a transaction every copy is canon");
};

subtest boundary => sub {
    my $lt     = lookup();
    my $before = $lt->ingest(users => {id => 1});

    $lt->begin_root;
    is(cause($lt, $before), 'txn', "Row data from before a transaction is not canon in it");
    my $inside = $lt->store(users => {id => 2});
    is(cause($lt, $inside), 'canon', "Row data written in it is");

    $lt->push_level;
    is(cause($lt, $inside), 'canon', "and stays canon in a savepoint");
    my $sp = $lt->ingest(users => {id => 3});
    is(cause($lt, $sp), 'canon', "Row data read in the savepoint is canon");
    $lt->rollback_level;
    is(cause($lt, $sp),     'rolled_back', "until the savepoint rolls back");
    is(cause($lt, $inside), 'canon',       "which leaves the enclosing level's rows");

    $lt->push_level;
    my $kept = $lt->ingest(users => {id => 4});
    $lt->commit_level;
    is(cause($lt, $kept), 'canon', "A savepoint commit hands its rows to the enclosing level");
    $lt->commit_level;

    is([map { cause($lt, $_) } $before, $inside, $kept], ['canon', 'canon', 'canon'], "After a root commit, rows from before and inside it are canon");

    $lt->begin_root;
    is([map { cause($lt, $_) } $inside, $kept], ['txn', 'txn'], "Rows a committed transaction tagged are outside rows to the next one");
    my $lost = $lt->update_entry(users => {id => 2}, $inside, {id => 2, n => 1});
    $lt->push_level;
    my $deeper = $lt->store(users => {id => 5});
    $lt->commit_level;
    $lt->rollback_level;
    is([map { cause($lt, $_) } $lost, $deeper], ['rolled_back', 'rolled_back'], "A root rollback ends its rows, and those its savepoints handed it");
    like($lt->canon_reason({cause => 'rolled_back'}), qr/^it was read or written in a transaction that rolled back\./, "canon_reason explains rolled_back");
    like($lt->canon_reason({cause => 'txn'}),         qr/^it was read before the open transaction began/,              "and falls back to the role's for the rest");
};

subtest clear_txn_levels => sub {
    my $lt = lookup();
    $lt->begin_root;
    my $one = $lt->store(users => {id => 1});
    $lt->push_level;
    my $two = $lt->store(users => {id => 2});
    $lt->clear_txn_levels;
    is([map { cause($lt, $_) } $one, $two], ['rolled_back', 'rolled_back'], "An unknown outcome ends every transaction row");
    my $three = $lt->store(users => {id => 3});
    is(cause($lt, $three), 'canon', "while the levels stay open for rows after it");
    $lt->rollback_level;
    $lt->rollback_level;
};

subtest row_state => sub {
    my $lt   = lookup();
    my $data = $lt->ingest(users => {id => 1});
    $CONN->row_states->mark_deleted($data);
    is(cause($lt, $data), 'deleted', "Deleted row data is not canon");
    my $new = {id => 2};
    DBIx::QuickORM::RowState->mark_vivified($new);
    is(cause($lt, $new), 'not_in_db', "nor is vivified row data");
};

done_testing;
