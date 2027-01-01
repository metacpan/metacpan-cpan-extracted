# Test origin: AI
use Test2::V0;

use File::Spec();
use File::Temp qw/tempdir/;
use IPC::Open3 qw/open3/;

use DBIx::QuickORM::Command::GenerateSQL;
use DBIx::QuickORM::Registry::Dialect;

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
    like($out, qr/^Usage: qorm-generate-sql --dialect DIALECT \[options\] ORM::Class/, "and prints the usage");
    like($out, qr/^Prints the SQL that creates the schema of an ORM class\./m,         "what the command does");
    like($out, qr/^\s+--version ARG$/m,                                                "and the options");
    like($out, qr/\b$_\b/,                                                             "--help lists the dialect $_") for DBIx::QuickORM::Registry::Dialect->_names;

    ($exit, $out, $err) = run_cmd('GenSQL');
    is($exit, 2, "A missing dialect is bad usage");
    like($err, qr/\A--dialect is required\nUsage: .*\nRun qorm-generate-sql --help to see the options\n\z/, "and says so in three lines");

    ($exit, $out, $err) = run_cmd('--dialect', 'sqlite');
    like($err, qr/^Give one ORM class/, "A missing class is bad usage too");
    ($exit, $out, $err) = run_cmd('--dialect', 'sqlite', 'A', 'B');
    is($exit, 2, "as are two");
    ($exit, $out, $err) = run_cmd('--dialect', 'sqlite', 'not a class');
    like($err, qr/is not a package name\. Name the class, such as My::App, not its file/, "and a non-name");
    ($exit, $out, $err) = run_cmd('--bogus');
    is($exit, 2, "An unknown option is bad usage");
};

# The script sets the encoding of its output, so this runs the script and not run().
subtest encoding => sub {
    my $dir = tempdir(CLEANUP => 1);
    open(my $class_file, '>:encoding(UTF-8)', File::Spec->catfile($dir, 'GenSQLText.pm')) or die "Could not write the class: $!";
    print $class_file <<"    EOT";
package GenSQLText;
use utf8;
use DBIx::QuickORM::DSL ':orm';
orm {
    table places     => schema { column name => sub { db_type 'text'; default 'Caf\x{e9}' } };
    table caf\x{e9}s => schema { column name => {db_type => 'text'} };
};
1;
    EOT
    close($class_file) or die "Could not write the class: $!";

    my $script  = File::Spec->rel2abs('scripts/qorm-generate-sql');
    my $printed = sub {
        my ($table) = @_;
        utf8::encode($table);    # a shell passes bytes
                                 # Without a handle for standard error, open3() sends it to the same place as standard output.
        my $pid = open3(my $in, my $out, undef, $^X, (map { "-I$_" } grep { !ref } @INC), $script, '-I', $dir, '--dialect', 'sqlite', '--table', $table, 'GenSQLText');
        binmode($out, ':crlf:encoding(UTF-8)');    # Windows ends a line with CR and LF
        my $text = do { local $/; <$out> };
        waitpid($pid, 0);
        return $text;
    };
    is($printed->('places'),     qq{CREATE TABLE `places` (`name` text DEFAULT 'Caf\x{e9}');\n}, "The command prints a character beyond ASCII as UTF-8");
    is($printed->("caf\x{e9}s"), qq{CREATE TABLE `caf\x{e9}s` (`name` text);\n},                 "and --table takes a name with one");
    like($printed->("caf\x{e9}"), qr/caf\x{e9}\b(?!s)/, "An error prints such a name as UTF-8 too");
};

subtest errors => sub {
    my ($exit, $out, $err) = run_cmd('--dialect', 'no_such_db', 'GenSQL');
    is($exit, 1, "An unknown dialect is an error");
    like($err, qr/Unknown dialect 'no_such_db'/, "printed to standard error");
    is($out, '', "with nothing on standard output");

    ($exit, $out, $err) = run_cmd('--dialect', 'sqlite', 'No::Such::ORMClass');
    is($exit, 1, "A class that cannot be loaded is an error");
    like($err, qr{Can't locate No/Such/ORMClass\.pm in .*\nName the directory that holds No/Such/ORMClass\.pm with -I, such as -I lib\n\z}, "saying why, and what to do");

    local @INC = (sub { $_[1] eq 'GenSQLBroken.pm' ? \"package GenSQLBroken; require No::Such::Dependency; 1;" : () }, @INC);
    ($exit, $out, $err) = run_cmd('--dialect', 'sqlite', 'GenSQLBroken');
    like($err, qr{Can't locate No/Such/Dependency\.pm}, "A class that needs a missing module fails too");
    unlike($err, qr/Name the directory/, "without the hint about -I");

    ($exit, $out, $err) = run_cmd('--dialect', 'sqlite', 'DBIx::QuickORM::Value');
    like($err, qr/DBIx::QuickORM::Value is not a DBIx::QuickORM ORM class/, "A class that is not an ORM class is an error");
};

done_testing;
