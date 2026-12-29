# Test origin: AI
use Test2::V0;
use lib 't/lib';

use DBIx::QuickORM::Test;
use DBIx::QuickORM::Test::ColumnTypes;

do_for_all_dbs {
    my ($db) = @_;
    column_type_checks($db);
    listed_type_checks($db);
};

done_testing;
