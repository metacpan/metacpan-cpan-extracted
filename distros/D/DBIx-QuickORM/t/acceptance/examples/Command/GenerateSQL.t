# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Command/GenerateSQL.pm. Whenever an example
# there changes, change its copy here to match: t/acceptance/Examples.t fails while any example has no
# copy in an example test.
use Test2::V0;

use DBIx::QuickORM::Command::GenerateSQL;

## no critic
{

    package My::App::Users;
    use DBIx::QuickORM::DSL qw/:table :schema/;
    table { name 'users' };
    schema {
        column 'id'   => {db_type => 'integer', primary_key => 1};
        column 'name' => {db_type => 'text',    not_null    => 1};
        column 'prefs' => sub { type 'JSON' };    # jsonb from PostgreSQL 9.4, json before
    };

    package My::App::Posts;
    use DBIx::QuickORM::DSL qw/:table :schema/;
    table { name 'posts' };
    schema { column 'id' => {db_type => 'integer', primary_key => 1} };

    package My::App;
    use DBIx::QuickORM::DSL qw/:orm/;
    orm { tables ['My::App::Users', 'My::App::Posts'] };
}
## use critic

# The shell form, as text:
my $SHELL = <<'SH';
qorm-generate-sql -I lib --pretty --dialect postgresql My::App > schema.sql
SH

sub capture {
    my ($code) = @_;
    my $out = '';
    local *STDOUT;
    open(STDOUT, '>', \$out) or die;
    my $exit = $code->();
    return ($exit, $out);
}

# SYNOPSIS, from Perl
{
    my ($exit, $out) = capture(sub {
        my $exit = DBIx::QuickORM::Command::GenerateSQL->run('--pretty', '--dialect', 'postgresql', 'My::App');
        return $exit;
    });

    is($exit, 0,                                                                    "run() returns the exit status");
    is($out,  scalar(My::App->build_sql(dialect => 'postgresql', pretty => 1)), "and prints the pretty SQL");
    like($out, qr/CREATE TABLE "posts"/, "for every table");
}

# run
{
    my ($exit, $out) = capture(sub {
        # the users table (and what goes around the tables), for PostgreSQL 13
        my $exit = DBIx::QuickORM::Command::GenerateSQL->run(
            '--pretty',
            '--dialect', 'postgresql',
            '--version', '13',
            '--table',   'users',
            'My::App',
        );
        return $exit;
    });

    is($exit, 0, "run() succeeds");
    is($out, scalar(My::App->build_sql(dialect => 'postgresql', version => '13', pretty => 1, tables => ['users'])), "with the version and table given");
    is($out, <<'SQL', "and prints only the users table");
CREATE TABLE "users" (
    "id"       integer,

    "name"     text       NOT NULL,
    "prefs"    jsonb,

    PRIMARY KEY ("id")
);
SQL
}

done_testing;
