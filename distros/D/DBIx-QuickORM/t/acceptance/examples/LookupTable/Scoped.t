# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/LookupTable/Scoped.pm. Whenever an
# example there changes, change its copy here to match: t/acceptance/Examples.t fails while any example
# has no copy in an example test.
use Test2::V0;
use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Test::Examples;

do_for_pg {
    my ($db) = @_;
    $db->connect->do($SCHEMA);
    my %credentials = (dsn => $db->connect_string, user => $db->username, pass => $db->password);

    # SYNOPSIS
    my $orm = DBIx::QuickORM->new(credentials => \%credentials, lookup => 'Scoped');

    my $ann = $orm->insert(users => {name => 'Ann'});
    my $id  = $ann->field('id');

    my $one = $orm->find(users => $id);
    my $two = $orm->find(users => $id);    # new row data: both are canonical

    isa_ok($orm->connection->lookup, ['DBIx::QuickORM::LookupTable::Scoped'], "the lookup table");
    ref_is_not($one->row_data, $two->row_data, "every read gives new row data");
    ok($one->is_canon && $two->is_canon, "both are canonical");

    # canon_status
    {
        my $txn    = $orm->txn;
        my $before = $orm->canon_status(users => $ann);    # {cause => 'txn'}

        my $read = $orm->find(users => $id);
        my $in   = $orm->canon_status(users => $read);     # undef
        $txn->rollback;

        my $after = $orm->canon_status(users => $ann);     # undef: outside again
        my $dead  = $orm->canon_status(users => $read);    # {cause => 'rolled_back'}

        is($before, {cause => 'txn'},         "from before the transaction");
        is($in,     undef,                    "read in it");
        is($after,  undef,                    "outside again");
        is($dead,   {cause => 'rolled_back'}, "from a transaction that rolled back");
    }

    # canon_reason
    {
        my $text = $orm->connection->lookup->canon_reason({cause => 'rolled_back'});
        # 'it was read or written in a transaction that rolled back.'

        is($text, 'it was read or written in a transaction that rolled back.', "the reason");
    }
};

done_testing;
