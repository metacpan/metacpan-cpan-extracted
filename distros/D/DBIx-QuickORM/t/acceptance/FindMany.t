# Test origin: AI
use Test2::V0;
use lib 't/lib';

use DBIx::QuickORM::Test;
use DBIx::QuickORM::Test::FindMany;

do_for_all_dbs {
    my ($db) = @_;
    find_many_checks($db);
};

done_testing;
