# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Type/Boolean/Strict.pm. Whenever an
# example there changes, change its copy here to match: t/acceptance/Examples.t fails while any example
# has no copy in an example test.
use Test2::V0;

use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Dialect;
use DBIx::QuickORM::Type::Boolean::Strict;
use DBIx::QuickORM::Test::Examples;

do_for_pg {
    my ($db) = @_;
    $db->connect->do($SCHEMA);
    my %credentials = (dsn => $db->connect_string, user => $db->username, pass => $db->password);

    # SYNOPSIS
    my $orm = DBIx::QuickORM->new(
        credentials => \%credentials,
        autotype    => ['UUID', 'JSON', 'DateTime', 'Boolean::Strict'],
    );

    is($orm->db_map->field(users => 'uuid')->{orm_type}, 'DBIx::QuickORM::Type::UUID', "the other types still apply");
};

# matches
{
    my $mysql = DBIx::QuickORM::Dialect->for_name('mysql');
    my $flag  = DBIx::QuickORM::Type::Boolean::Strict->matches('active', {db_type => 'tinyint(1)'}, $mysql);    # 0
    is($flag, 0, "tinyint(1) is not claimed");
}

done_testing;
