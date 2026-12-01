# Test origin: AI
use Test2::V0;

use lib 't/lib';

use DBIx::QuickORM::LookupTable::Unchecked;
use DBIx::QuickORM::RowState;
use DBIx::QuickORM::Test::LookupConformance;

lookup_conformance('DBIx::QuickORM::LookupTable::Unchecked');

{

    package My::Stub::Connection;
    sub new          { bless {}, shift }
    sub db_map       { undef }
    sub retain_cache { 0 }
    sub debug        { undef }
    sub row_states   { DBIx::QuickORM::RowState->new }
}

subtest everything_canon => sub {
    my $conn = My::Stub::Connection->new;
    my $lt   = DBIx::QuickORM::LookupTable::Unchecked->new(connection => $conn);

    my $data = {id => 1};
    ref_is($lt->ingest(users => $data), $data, "ingest returns the row data given");
    ok(!$lt->caches, "caches is false");
    is($lt->lookup(users => {id => 1}), undef, "and nothing is found");

    $lt->begin_root;
    my $gone = {id => 2};
    DBIx::QuickORM::RowState->mark_vivified($gone);
    ok($lt->is_canon(users => $data) && $lt->is_canon(users => $gone), "Everything is canon, inside a transaction and not in the database alike");
    is($lt->canon_status(users => $gone), undef, "with no status");
    $lt->rollback_level;
    ok($lt->is_canon(users => $data), "and after a rollback");
};

done_testing;
