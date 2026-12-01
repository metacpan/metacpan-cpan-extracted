# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/SchemaBuilder/View.pm. Whenever an example
# there changes, change its copy here to match: t/acceptance/Examples.t fails while any example has no
# copy in an example test.
use Test2::V0;

use DBIx::QuickORM::DSL();

## no critic
{

    package My::App::Users;
    use DBIx::QuickORM::DSL qw/:table :schema/;
    table { name 'users' };

    schema {
        my $t = shift;
        $t->add_column('id',    {db_type => 'integer', primary_key => 1});
        $t->add_column('name',  {db_type => 'text'});
        $t->add_column('email', {db_type => 'text'});
    };

    # SYNOPSIS
    package My::App::ExampleUsers;
    use DBIx::QuickORM::DSL qw/:view :schema/;

    view { name 'example_users'; elective };    # may be missing: none on SQLite

    schema {
        view_sql(
            postgresql => q{SELECT id, name FROM users WHERE email ILIKE '%@example.com'},
            any_mysql  => q{SELECT id, name FROM users WHERE email LIKE '%@example.com'},
            any        => undef,
            depends    => ['users'],
        );
    };

    # add_sql
    package My::App::Shouted;
    use DBIx::QuickORM::DSL qw/:view :schema/;

    view { name 'shouted' };

    schema {
        view_sql(
            any => sub {
                my $orm = shift;    # offline: builds SQL, has no database connection
                return $orm->handle('users')
                    ->where({name => {'!=' => 'admin'}})
                    ->fields({
                        id    => 'id',
                        shout => \'upper(name)',
                    });
            },
            depends => ['users'],
            columns => {shout => 'text'},    # a computed column's type
        );
    };

    package My::App;
    use DBIx::QuickORM::DSL qw/:orm/;
    orm { tables ['My::App::Users', 'My::App::ExampleUsers', 'My::App::Shouted'] };
}
## use critic

# SYNOPSIS: PostgreSQL gets the view, SQLite none
{
    my @pg = My::App->build_sql(dialect => 'postgresql', tables => ['example_users']);
    like($pg[-1], qr/^CREATE VIEW "example_users" AS SELECT id, name FROM users WHERE email ILIKE/, "PostgreSQL gets the view");

    my @mysql = My::App->build_sql(dialect => 'mysql', tables => ['example_users']);
    like($mysql[-1], qr/WHERE email LIKE/, "MySQL gets its own query");

    my @sqlite = My::App->build_sql(dialect => 'sqlite');
    ok(!(grep { m/example_users/ } @sqlite), "SQLite gets no view");

    is(
        DBIx::QuickORM::DSL->table_schema('My::App::ExampleUsers')->{view}->{entries}->[0]->{sql},
        {
            postgresql => q{SELECT id, name FROM users WHERE email ILIKE '%@example.com'},
            any_mysql  => q{SELECT id, name FROM users WHERE email LIKE '%@example.com'},
            any        => undef,
        },
        "view_sql passes its arguments to add_sql",
    );
}

# add_sql: the view's SQL on PostgreSQL, its bind written in
{
    my @sql = My::App->build_sql(dialect => 'postgresql', pretty => 1);
    is("$sql[-1];\n", <<'SQL', "the view from a handle");
CREATE VIEW "shouted" AS SELECT "id" AS "id", upper(name) AS "shout" FROM "users" WHERE ( "name" != 'admin' );
SQL

    my $entry = DBIx::QuickORM::DSL->table_schema('My::App::Shouted')->{view}->{entries}->[0];
    is($entry->{depends}, ['users'],         "add_sql keeps what the view reads");
    is($entry->{columns}, {shout => 'text'}, "and the computed column's type");
}

done_testing;
