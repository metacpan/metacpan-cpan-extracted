# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Dialect/MariaDB.pm. Whenever an
# example there changes, change its copy here to match: t/acceptance/Examples.t fails while any
# example has no copy in an example test.
use Test2::V0;

use lib 't/lib';

use DBIx::QuickORM::Dialect;
use DBIx::QuickORM::Test qw/do_for_all_dbs db_sets/;

# The examples that need no database.
{
    my $mariadb = DBIx::QuickORM::Dialect->for_name('mariadb');

    # upsert_value_sql
    {
        my $name = $mariadb->upsert_value_sql('name');    # VALUES(`name`)

        is($name, 'VALUES(`name`)', "no row alias");
    }

    # supports_returning_insert, supports_returning_delete
    {
        my $insert = $mariadb->supports_returning_insert;    # 1
        my $update = $mariadb->supports_returning_update;    # 0

        is($insert, 1, "INSERT ... RETURNING");
        is($update, 0, "no UPDATE ... RETURNING");
    }

    # unsupported
    {
        my $old = DBIx::QuickORM::Dialect->for_name('mariadb', '10.4');
        my $why = $old->unsupported;                                      # 'QuickORM needs MariaDB 10.5 or later for RETURNING, found 10.4.0'

        is($why, 'QuickORM needs MariaDB 10.5 or later for RETURNING, found 10.4.0', "too old");
    }

    # db_type_keys
    {
        my @keys = $mariadb->db_type_keys;                                # ('mariadb', 'any_mysql', 'any')

        is(\@keys, ['mariadb', 'any_mysql', 'any'], "MariaDB's keys");
    }

    # native_error_kinds
    {
        my $kind = $mariadb->error_kind(4025, 'HY000');                   # 'check_violation'
        my $lost = $mariadb->error_kind(1020, 'HY000');                   # 'serialization_failure'

        is($kind, 'check_violation',       "MariaDB's CHECK code");
        is($lost, 'serialization_failure', "a row changed since the snapshot");
    }

    # The changed codes, checked entry by entry.
    {
        my $table = <<'        TABLE';
        4025    check_violation        (failed CHECK, in place of MySQL's 3819)
        1020    serialization_failure  (record has changed since last read)
        TABLE

        for my $line (grep { m/\S/ } split m/\n/, $table) {
            my ($code, $kind) = $line =~ m/^\s*(\d+)\s+(\w+)/ or die "bad line '$line'";
            is($mariadb->native_error_kinds->{$code}, $kind, "$code is $kind");
        }
        is($mariadb->native_error_kinds->{3819}, undef, "MySQL's CHECK code is not MariaDB's");
    }
}

my @names = map { $_->{name} } grep { $_->{family} eq 'MariaDB' } db_sets();
local $ENV{QORM_TEST_SETS} = join ',' => @names;

@names and do_for_all_dbs {
    my ($db) = @_;
    my $dbh = $db->connect;

    # SYNOPSIS
    my $dialect = DBIx::QuickORM::Dialect->for_dbh($dbh);    # this class for a MariaDB server

    my $mariadb = DBIx::QuickORM::Dialect->for_name('mariadb');

    isa_ok($dialect, ['DBIx::QuickORM::Dialect::MariaDB'], "the dialect for a MariaDB server");

    # scan_cache_key
    {
        my $key = $dialect->scan_cache_key($dbh, $dialect->namespace($dbh));

        ok(defined($key), "a key");
    }

    # scan
    {
        $dbh->do('CREATE TABLE users (id INTEGER NOT NULL PRIMARY KEY, prefs JSON)');

        my $tables = $dialect->scan($dbh);
        my $type   = $tables->{users}->{fields}->{prefs}->{type};    # 'json'

        is($type, 'json', "a JSON field is json");
    }
};

done_testing;
