# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Dialect/MySQL.pm. Whenever an
# example there changes, change its copy here to match: t/acceptance/Examples.t fails while any
# example has no copy in an example test.
use Test2::V0;

use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Dialect;
use DBIx::QuickORM::Test qw/do_for_all_dbs db_sets/;

# MySQL's native error codes, checked entry by entry.
{
    my $table = <<'    TABLE';
    1205                    lock_timeout           (lock wait timeout)
    1213                    deadlock
    1062, 1169, 1586        unique_violation       (duplicate key)
    1216, 1217, 1451, 1452  foreign_key_violation  (missing or still-referenced parent row)
    1048, 1364              not_null_violation     (NULL, or no value and no default)
    3819                    check_violation        (failed CHECK)
    TABLE

    my $mysql = DBIx::QuickORM::Dialect->for_name('mysql');
    my %want;
    for my $line (grep { m/\S/ } split m/\n/, $table) {
        my ($codes, $kind) = $line =~ m/^\s*([\d, ]+?)\s{2,}(\w+)/ or die "bad line '$line'";
        $want{$_} = $kind for split m/,\s*/, $codes;
    }
    is($mysql->native_error_kinds, \%want, "the table lists every native code MySQL maps");
}

# Both families connect through DBD::MariaDB, and the server picks the dialect.
my %family = map { $_->{name} => $_->{family} } grep { $_->{family} eq 'MySQL' || $_->{family} eq 'MariaDB' } db_sets();
local $ENV{QORM_TEST_SETS} = join ',' => sort keys %family;

# Run them only where such a set is available: an empty QORM_TEST_SETS means every set.
%family and do_for_all_dbs {
    my ($db, $set) = @_;
    my $want = "DBIx::QuickORM::Dialect::$set->{family}";

    {
        my $dbh = $db->connect;

        # this class or MariaDB for DBD::MariaDB
        my $dialect = DBIx::QuickORM::Dialect->for_dbh($dbh);

        isa_ok($dialect, [$want], "the dialect for the server");
    }

    my $orm     = DBIx::QuickORM->new(connect => sub { $db->connect });
    my $dialect = $orm->connection->dialect;
    my $dbh     = $orm->connection->dbh;

    {
        my $text = $dialect->quote_literal("it's C:\\temp");    # 'it\'s C:\\temp'

        is($text, q{'it\'s C:\\\\temp'}, "the quote and the backslash escaped");
    }

    {
        my $literal = $dialect->quote_binary($dbh, "\xDE\xAD");    # X'dead'

        is($literal, q{X'dead'}, "a hex literal");
    }

    {
        my @none = $dialect->create_enum_sql(post_status => ['draft', 'live']);    # ()

        my ($type, $check) = $dialect->enum_column('status', 'post_status', ['draft', 'live']);
        # "ENUM('draft', 'live')" and undef

        is(\@none, [], "no enum type is created");
        is($type,  q{ENUM('draft', 'live')}, "the column is an inline ENUM");
        is($check, undef, "with no check");
    }

    {
        my $using = $dialect->index_using_sql('hash');    # USING HASH

        is($using, 'USING HASH', "the type in upper case");
    }

    {
        my $class = DBIx::QuickORM::Dialect::MySQL->dialect_for_dbh($dbh);
        # DBIx::QuickORM::Dialect::MariaDB on a MariaDB server

        is($class, $want, "the class for the server");
    }

    {
        my $count = $dialect->field_facts('int(11) unsigned');    # no size
        my $title = $dialect->field_facts('varchar(255)');        # size 255

        is($count, {db_type => 'int(11) unsigned', type => 'int', affinity => 'numeric'}, "a display width is not a size");
        is($title->{size}, 255, "a length is");
    }
};

done_testing;
