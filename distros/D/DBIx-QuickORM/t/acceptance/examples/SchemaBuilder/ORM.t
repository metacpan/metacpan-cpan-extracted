# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/SchemaBuilder/ORM.pm. Whenever an example
# there changes, change its copy here to match: t/acceptance/Examples.t fails while any example has no
# copy in an example test.
use Test2::V0;

use DBIx::QuickORM::SchemaBuilder::ORM;

## no critic
{

    package My::App::Users;
    use DBIx::QuickORM::DSL qw/:table :schema/;
    table { name 'users' };

    schema {
        my $t = shift;
        $t->add_column('id',   {db_type => 'integer', primary_key => 1});
        $t->add_column('name', {db_type => 'text'});
    };

    # SYNOPSIS
    package My::App;
    use DBIx::QuickORM::DSL qw/:orm/;

    orm {
        tables ['My::App::Users'];

        schema {
            my $builder = shift;
            $builder->setting(search_path => 'public');
            $builder->extension('pg_trgm');
            $builder->schema_sql(
                postgresql => 'CREATE INDEX users_name_trgm ON users USING gin (name gin_trgm_ops)',
                after      => 1,
            );
        };
    };

    # schema_sql
    package My::App2;
    use DBIx::QuickORM::DSL qw/:orm/;

    orm {
        tables ['My::App::Users'];

        schema {
            my $builder = shift;
            $builder->schema_sql(
                postgresql => 'CREATE INDEX users_name_lower ON users (lower(name))',
                any_mysql  => 'CREATE INDEX users_name_prefix ON users (name(20))',
                after      => 1,
            );    # none on SQLite and DuckDB
        };
    };
}
## use critic

# SYNOPSIS: the SQL around the tables
{
    my $sql = My::App->build_sql(dialect => 'postgresql', pretty => 1);
    $sql =~ s/^CREATE TABLE .*?^\);\n/-- the tables and views\n/ms or fail("the tables are in the SQL");

    is($sql, <<'SQL', "the setting and the extension before the tables, the SQL after");
SET search_path = 'public';
CREATE EXTENSION IF NOT EXISTS "pg_trgm";

-- the tables and views

CREATE INDEX users_name_trgm ON users USING gin (name gin_trgm_ops);
SQL
}

# schema_sql
{
    my @pg     = My::App2->build_sql(dialect => 'postgresql');
    my @mysql  = My::App2->build_sql(dialect => 'mysql');
    my @maria  = My::App2->build_sql(dialect => 'mariadb');
    my @sqlite = My::App2->build_sql(dialect => 'sqlite');
    my @duck   = My::App2->build_sql(dialect => 'duckdb');

    is($pg[-1],    'CREATE INDEX users_name_lower ON users (lower(name))', "PostgreSQL gets its own");
    is($mysql[-1], 'CREATE INDEX users_name_prefix ON users (name(20))',   "MySQL gets the any_mysql entry");
    is($maria[-1], 'CREATE INDEX users_name_prefix ON users (name(20))',   "and so does MariaDB");
    is(scalar(@sqlite), 1, "SQLite gets only the table");
    is(scalar(@duck),   1, "and so does DuckDB");
}

done_testing;
