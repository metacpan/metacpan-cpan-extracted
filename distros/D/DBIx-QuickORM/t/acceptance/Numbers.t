# Test origin: AI
use Test2::V0;
use lib 't/lib';

use DBIx::QuickORM::Test;
use DBIx::QuickORM::Test::Numbers;

do_for_all_dbs {
    my ($db) = @_;
    number_checks($db);
    money_checks($db);
};

done_testing;
