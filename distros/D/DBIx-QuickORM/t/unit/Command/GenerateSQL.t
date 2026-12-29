# Test origin: AI
use Test2::V0;

use DBIx::QuickORM::Command::GenerateSQL;

{

    package GenSQL::Things;
    use DBIx::QuickORM::DSL ':table';
    table things => schema {
        column 'id'     => sub { db_type 'integer'; primary_key };
        column 'flavor' => sub { enum 'flavor' };
    };

    package GenSQL::Other;
    use DBIx::QuickORM::DSL ':table';
    table other => schema { column 'n' => {db_type => {any_mysql => 'int', any => 'integer'}} };

    package GenSQL;
    use DBIx::QuickORM::DSL qw/:orm enum/;
    enum flavor => [qw/sweet sour/];
    orm { tables [qw/GenSQL::Things GenSQL::Other/] };

    package GenSQL::Docs;
    use DBIx::QuickORM::DSL ':table';
    table docs => schema {
        column 'body' => sub { type 'JSON' }
    };

    package GenSQLDocs;
    use DBIx::QuickORM::DSL qw/:orm/;
    orm { tables ['GenSQL::Docs'] };
}

my $class = 'DBIx::QuickORM::Command::GenerateSQL';

# Runs the command, giving its exit status and what it printed.
sub run_cmd {
    my @args = @_;
    my ($out, $err, $exit) = ('', '');
    {
        # Finding the width of the terminal can warn on Windows, and the warning would come first in $err.
        local $ENV{TABLE_TERM_SIZE} = 80;
        local *STDOUT;
        local *STDERR;
        open(STDOUT, '>', \$out) or die;
        open(STDERR, '>', \$err) or die;
        $exit = $class->run(@args);
    }
    return ($exit, $out, $err);
}

subtest generate => sub {
    my ($exit, $out) = run_cmd('--dialect', 'sqlite', 'GenSQL');
    is($exit, 0,                                      "It succeeds");
    is($out,  GenSQL->build_sql(dialect => 'sqlite'), "and prints what build_sql gives");
    like($out, qr/\);\n\z/, "each statement ending in a semicolon");

    ($exit, $out) = run_cmd('--pretty', '--dialect', 'sqlite', 'GenSQL');
    is($out, GenSQL->build_sql(dialect => 'sqlite', pretty => 1), "--pretty lays it out");

    ($exit, $out) = run_cmd('--dialect', 'postgresql', 'GenSQL');
    like($out, qr/\ACREATE TYPE "flavor" AS ENUM \('sweet', 'sour'\);\n/, "The named enums come first");

    ($exit, $out) = run_cmd('-d', 'mysql', '-V', '8.0', '-t', 'other', 'GenSQL');
    is($out, "CREATE TABLE `other` (`n` int);\n", "Short options, a version, and a table limit");

    ($exit, $out) = run_cmd('--dialect', 'postgresql', '--version', '9.3', 'GenSQLDocs');
    is($out, qq{CREATE TABLE "docs" ("body" json);\n}, "--version reaches build_sql: PostgreSQL 9.3 has json, not jsonb");
    ($exit, $out) = run_cmd('--dialect', 'postgresql', '--version', '9.4', 'GenSQLDocs');
    is($out, qq{CREATE TABLE "docs" ("body" jsonb);\n}, "and 9.4 jsonb");

    ($exit, $out) = run_cmd('--dialect', 'DBIx::QuickORM::Dialect::SQLite', 'GenSQL');
    is($out, GenSQL->build_sql(dialect => 'sqlite'), "--dialect takes a dialect class");
};

subtest usage => sub {
    my ($exit, $out, $err) = run_cmd('--help');
    is($exit, 0, "--help exits 0");
    like($out, qr/^Usage: qorm-generate-sql \[options\] ORM::Class/, "and prints the usage");

    ($exit, $out, $err) = run_cmd('GenSQL');
    is($exit, 2, "A missing dialect is bad usage");
    like($err, qr/^--dialect is required/, "and says so");

    ($exit, $out, $err) = run_cmd('--dialect', 'sqlite');
    like($err, qr/^Give one ORM class/, "A missing class is bad usage too");
    ($exit, $out, $err) = run_cmd('--dialect', 'sqlite', 'A', 'B');
    is($exit, 2, "as are two");
    ($exit, $out, $err) = run_cmd('--dialect', 'sqlite', 'not a class');
    like($err, qr/is not a package name/, "and a non-name");
    ($exit, $out, $err) = run_cmd('--bogus');
    is($exit, 2, "An unknown option is bad usage");
};

subtest errors => sub {
    my ($exit, $out, $err) = run_cmd('--dialect', 'no_such_db', 'GenSQL');
    is($exit, 1, "An unknown dialect is an error");
    like($err, qr/Unknown dialect 'no_such_db'/, "printed to standard error");
    is($out, '', "with nothing on standard output");

    ($exit, $out, $err) = run_cmd('--dialect', 'sqlite', 'No::Such::ORMClass');
    is($exit, 1, "A class that cannot be loaded is an error");
    like($err, qr{Can't locate No/Such/ORMClass\.pm}, "saying why");

    ($exit, $out, $err) = run_cmd('--dialect', 'sqlite', 'DBIx::QuickORM::Value');
    like($err, qr/DBIx::QuickORM::Value is not a DBIx::QuickORM ORM class/, "A class that is not an ORM class is an error");
};

done_testing;
