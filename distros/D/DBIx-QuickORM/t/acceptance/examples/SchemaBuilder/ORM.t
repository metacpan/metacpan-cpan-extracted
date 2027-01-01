# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/SchemaBuilder/ORM.pm. Whenever an example
# there changes, change its copy here to match: t/acceptance/Examples.t fails while any example has no
# copy in an example test.
use Test2::V0;

use DBIx::QuickORM::SchemaBuilder::ORM;

## no critic
{

    # SYNOPSIS
    package My::Synopsis;
    use DBIx::QuickORM::DSL qw/:orm/;

    orm {
        schema {
            my $builder = shift;
            $builder->setting(client_min_messages => 'warning');
            $builder->extension('pg_trgm');
            $builder->schema_footer(postgresql => 'CREATE INDEX users_name_trgm ON users USING gin (name gin_trgm_ops)');
        };

        table users => schema {
            column id => sub { db_type 'integer'; primary_key; identity };
            column name => sub { db_type 'text'; not_null };
        };
    };

    # setting, extension, schema_header, schema_footer
    package My::Methods;
    use DBIx::QuickORM::DSL qw/:orm/;

    orm {
        schema {
            my $builder = shift;

            $builder->setting(client_min_messages => 'warning');    # SET client_min_messages = 'warning'

            $builder->extension('citext');                          # CREATE EXTENSION IF NOT EXISTS "citext"
        };

        table users => schema {
            column id => sub { db_type 'integer'; primary_key };
        };
    };

    package My::Around;
    use DBIx::QuickORM::DSL qw/:orm/;

    orm {
        schema {
            my $builder = shift;
            $builder->schema_header(postgresql => 'CREATE SCHEMA IF NOT EXISTS archive');
            $builder->schema_footer(
                postgresql => 'CREATE INDEX users_name_lower ON users (lower(name))',
                any_mysql  => 'CREATE INDEX users_name_prefix ON users (name(20))',
            );    # no index on the other databases
        };

        table users => schema {
            column id   => sub { db_type 'integer'; primary_key };
            column name => sub { db_type 'text' };
        };
    };
}
## use critic

# SYNOPSIS: the SQL around the tables
{
    my $sql = My::Synopsis->build_sql(dialect => 'postgresql', pretty => 1);
    $sql =~ s/^CREATE TABLE .*?^\);\n/-- the tables\n/ms or fail("the tables are in the SQL");

    is($sql, <<'SQL', "the setting and the extension before the tables, the footer after");
SET client_min_messages = 'warning';
CREATE EXTENSION IF NOT EXISTS "pg_trgm";

-- the tables

CREATE INDEX users_name_trgm ON users USING gin (name gin_trgm_ops);
SQL
}

# The methods
{
    my @pg = My::Methods->build_sql(dialect => 'postgresql');
    is($pg[0], q{SET client_min_messages = 'warning'},     "setting");
    is($pg[1], q{CREATE EXTENSION IF NOT EXISTS "citext"}, "extension");

    @pg = My::Around->build_sql(dialect => 'postgresql');
    is($pg[0],  'CREATE SCHEMA IF NOT EXISTS archive',                  "schema_header, before the tables");
    is($pg[-1], 'CREATE INDEX users_name_lower ON users (lower(name))', "schema_footer, after them");

    my @maria = My::Around->build_sql(dialect => 'mariadb');
    is($maria[-1], 'CREATE INDEX users_name_prefix ON users (name(20))', "MariaDB gets the any_mysql entry");

    my @sqlite = My::Around->build_sql(dialect => 'sqlite');
    is(scalar(@sqlite), 1, "SQLite gets only the table");
}

# spec
{
    my $builder = DBIx::QuickORM::SchemaBuilder::ORM->new;
    $builder->extension('citext');

    my $spec = $builder->spec;    # {settings => [], extensions => ['citext'], header => [], footer => []}

    is($spec, {settings => [], extensions => ['citext'], header => [], footer => []}, "the description as data");
}

done_testing;
