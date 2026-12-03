# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/LookupTable/Unchecked.pm. Whenever an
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
    my $orm = DBIx::QuickORM->new(credentials => \%credentials, lookup => 'Unchecked');

    my $ann = $orm->insert(users => {name => 'Ann'});
    $ann->delete;

    my $status = $orm->canon_status(users => $ann);    # undef: all row data is canonical
    my $stored = $ann->is_in_db;                       # 0: row state still shows the delete

    is($status, undef, "canonical, though deleted");
    is($stored, 0,     "not in the database");
};

done_testing;
