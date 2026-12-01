# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Dialect/SQLite.pm. Whenever an
# example there changes, change its copy here to match: t/acceptance/Examples.t fails while any
# example has no copy in an example test.
use Test2::V0;

use lib 't/lib';

use DBIx::QuickORM::Dialect;
use DBIx::QuickORM::Test qw/do_for_all_dbs db_sets/;

my @names = map { $_->{name} } grep { $_->{family} eq 'SQLite' } db_sets();
skip_all "No SQLite database set to run the examples on" unless @names;
local $ENV{QORM_TEST_SETS} = join ',' => @names;

do_for_all_dbs {
    my ($db) = @_;
    my $dbh = $db->connect;

    my $dialect = DBIx::QuickORM::Dialect->for_dbh($dbh);    # this class for DBD::SQLite

    isa_ok($dialect, ['DBIx::QuickORM::Dialect::SQLite'], "the dialect for DBD::SQLite");

    {
        my $spec = {
            pk      => ['id'],
            columns => [
                {
                    name    => 'id',
                    db_type => 'integer',
                },
            ],
        };

        my $rowid = $dialect->rowid_alias($spec);    # 'id'

        is($rowid, 'id', "the integer primary key is the row id");
    }

    {
        my $field = {
            name     => 'id',
            db_type  => 'integer',
            identity => 1,
        };

        my $none = $dialect->identity_sql('drafts', $field, 1);    # undef: "id" integer PRIMARY KEY is enough

        is($none, undef, "no clause for the inline integer key");
    }

    {
        my @none = $dialect->create_enum_sql(post_status => ['draft', 'live']);    # ()

        my ($type, $check) = $dialect->enum_column('status', 'post_status', ['draft', 'live']);
        # 'text' and q{"status" IN ('draft', 'live')}

        is(\@none, [], "no enum type is created");
        is($type,  'text', "the column is text");
        is($check, q{"status" IN ('draft', 'live')}, "with a check, temporary or not");
    }
};

# The extended result codes, checked entry by entry.
{
    my $table = <<'    TABLE';
    SQLITE_BUSY (5) and its extended codes    lock_timeout
    SQLITE_LOCKED (6) and its extended codes  lock_timeout
    SQLITE_CONSTRAINT_UNIQUE (2067)           unique_violation
    SQLITE_CONSTRAINT_PRIMARYKEY (1555)       unique_violation
    SQLITE_CONSTRAINT_FOREIGNKEY (787)        foreign_key_violation
    SQLITE_CONSTRAINT_NOTNULL (1299)          not_null_violation
    SQLITE_CONSTRAINT_CHECK (275)             check_violation
    TABLE

    my $sqlite = DBIx::QuickORM::Dialect->for_name('sqlite');
    my $kinds  = $sqlite->native_error_kinds;
    my @lines  = grep { m/\S/ } split m/\n/, $table;
    is(scalar(@lines), 7, "every row");
    for my $line (@lines) {
        my ($code, $kind) = $line =~ m/\((\d+)\).*\s(\w+)\s*$/ or die "bad line '$line'";
        is($kinds->{$code}, $kind, "code $code is $kind");
    }
    is($kinds->{$_}, 'lock_timeout', "the extended busy or locked code $_ too") for 261, 517, 773, 262, 518;
}

# SQLite's affinity rules, checked rule by rule.
{
    my $table = <<'    TABLE';
    INT                 numeric
    CHAR, CLOB, TEXT    string
    BLOB, or no type    binary
    REAL, FLOA, DOUB    numeric
    TABLE

    my $sqlite = DBIx::QuickORM::Dialect->for_name('sqlite');
    for my $line (grep { m/\S/ } split m/\n/, $table) {
        my ($names, $affinity) = $line =~ m/^\s*(.+?)\s{2,}(\w+)\s*$/ or die "bad line '$line'";
        for my $name (split m/,\s*/, $names) {
            my $type = $name eq 'or no type' ? '' : $name;
            is($sqlite->affinity($type), $affinity, "'$type' is $affinity");
        }
    }
}

done_testing;
