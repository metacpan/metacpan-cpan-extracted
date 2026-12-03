# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/LookupTable.pm. Whenever an example
# there changes, change its copy here to match: t/acceptance/Examples.t fails while any example has
# no copy in an example test.
use Test2::V0;
use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Test::Examples;

package My::LookupTable;
use parent 'DBIx::QuickORM::LookupTable::Unchecked';

package main;

do_for_pg {
    my ($db) = @_;
    $db->connect->do($SCHEMA);
    my %credentials = (dsn => $db->connect_string, user => $db->username, pass => $db->password);

    # SYNOPSIS
    # a lookup table that ships, by its short name
    my $orm    = DBIx::QuickORM->new(credentials => \%credentials, lookup => 'Scoped');
    my $lookup = $orm->connection->lookup;                                                # a DBIx::QuickORM::LookupTable::Scoped

    # a lookup table of your own, by its full class name
    my $mine = DBIx::QuickORM->new(credentials => \%credentials, lookup => '+My::LookupTable');

    isa_ok($lookup,                   ['DBIx::QuickORM::LookupTable::Scoped'], "a short name");
    isa_ok($mine->connection->lookup, ['My::LookupTable'],                     "a full name");
};

done_testing;
