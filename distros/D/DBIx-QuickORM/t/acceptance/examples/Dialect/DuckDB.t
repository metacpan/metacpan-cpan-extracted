# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Dialect/DuckDB.pm. Whenever an
# example there changes, change its copy here to match: t/acceptance/Examples.t fails while any
# example has no copy in an example test.
use Test2::V0;

use lib 't/lib';

use DBIx::QuickORM::Dialect;
use DBIx::QuickORM::Test qw/do_for_all_dbs db_sets/;

my @names = map { $_->{name} } grep { $_->{family} eq 'DuckDB' } db_sets();
skip_all "No DuckDB database set to run the examples on" unless @names;
local $ENV{QORM_TEST_SETS} = join ',' => @names;

do_for_all_dbs {
    my ($db) = @_;
    my $dbh = $db->connect;

    my $dialect = DBIx::QuickORM::Dialect->for_dbh($dbh);    # this class for DBD::DuckDB

    isa_ok($dialect, ['DBIx::QuickORM::Dialect::DuckDB'], "the dialect for DBD::DuckDB");

    {
        my $default = $dialect->identity_sql('drafts', {name => 'id'}, 0);
        # DEFAULT nextval('drafts_id_seq')

        is($default, q{DEFAULT nextval('drafts_id_seq')}, "a default from the table's sequence");
    }

    {
        my $spec = {
            columns => [
                {
                    name     => 'id',
                    db_type  => 'integer',
                    identity => 1,
                },
            ],
            pk => ['id'],
        };

        $dbh->do($_) for $dialect->create_table_sql('drafts', $spec, temp => 1);    # the sequence, then the table

        my @drop = $dialect->drop_sql('drafts', 'table', $spec, temp => 1);
        # ('DROP TABLE "drafts"', 'DROP SEQUENCE "drafts_id_seq"')
        $dbh->do($_) for @drop;

        is(\@drop, ['DROP TABLE "drafts"', 'DROP SEQUENCE "drafts_id_seq"'], "the table, then its sequence");
    }

    {
        local $dbh->{PrintError} = 0;

        $dbh->do('CREATE TEMPORARY TABLE notes (body TEXT NOT NULL)');

        eval { $dbh->do('INSERT INTO notes VALUES (NULL)') };
        my $kind = $dialect->error_kind($dbh->err, $dbh->state, $dbh->errstr);    # 'not_null_violation'

        is($kind, 'not_null_violation', "the kind, from the message");
    }
};

done_testing;
