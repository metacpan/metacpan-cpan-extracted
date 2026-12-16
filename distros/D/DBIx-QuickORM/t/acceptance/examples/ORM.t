# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/ORM.pm. Whenever an example
# there changes, change its copy here to match: t/acceptance/Examples.t fails while any example has
# no copy in an example test.
use Test2::V0 '!check';    # the DSL's schema keywords have a check keyword

use lib 't/lib';

use DBIx::QuickORM::Test::Examples;

# The ORM class of DBIx::QuickORM::Manual::DocSchema.
## no critic
{

    package My::ORM;
    use DBIx::QuickORM::DSL ':orm';

    orm {
        enum post_status => [qw/draft published/];

        table users => schema {
            column id      => sub { db_type 'integer';      primary_key; identity };
            column uuid    => sub { type 'UUID';            unique };
            column name    => sub { db_type 'text';         not_null };
            column email   => sub { db_type 'varchar(255)'; unique };
            column prefs   => sub { type 'JSON' };
            column created => sub { type 'DateTime'; not_null; default \'CURRENT_TIMESTAMP' };
        };

        table posts => schema {
            column id      => {db_type => 'integer',     primary_key => 1, identity   => 1};
            column user_id => {db_type => 'integer',     not_null    => 1, references => ['users', 'id'], indexed => 1};
            column title   => {db_type => 'text',        not_null    => 1};
            column status  => {enum    => 'post_status', not_null    => 1, default => 'draft'};
            column views   => {db_type => 'integer',     not_null    => 1, default => 0};
        };
    };
}
## use critic

# build_sql
{
    my $sql = My::ORM->build_sql(dialect => 'postgresql', pretty => 1);

    my @sql = My::ORM->build_sql(dialect => 'mariadb', version => '10.6');    # one statement each

    my $posts = My::ORM->build_sql(dialect => 'postgresql', tables => ['posts']);    # and the post_status enum

    is($sql,         $SCHEMA, "the schema, pretty");
    is(scalar(@sql), 2,       "MariaDB: a statement per table");
    like($posts, qr/^CREATE TYPE "post_status".*;\nCREATE TABLE "posts" /s, "only posts, and its enum");
    unlike($posts, qr/CREATE TABLE "users"/, "not users");
}

# enum_sql
{
    my $sql  = My::ORM->enum_sql(dialect => 'postgresql');                           # CREATE TYPE "post_status" AS ENUM ('draft', 'published');
    my @none = My::ORM->enum_sql(dialect => 'sqlite');                               # (), since SQLite writes a CHECK into the column

    is($sql,   qq{CREATE TYPE "post_status" AS ENUM ('draft', 'published');\n}, "the named enum");
    is(\@none, [],                                                              "none on SQLite");
}

# offline
{
    my $orm = My::ORM->offline(dialect => 'postgresql');

    my $pk = $orm->db_map->pk('users');                                              # ['id']

    is($pk, ['id'], "the map the schema describes");
    ok(!eval { $orm->handle('users')->count; 1 }, "a query croaks");
}

# db_map_from_schema
{
    my $map   = My::ORM->db_map_from_schema(dialect => 'postgresql');
    my $field = $map->field(users => 'email');                                       # {type => 'varchar', ...}

    is($field, hash { field type => 'varchar'; etc }, "the field from the schema");
}

do_for_pg {
    my ($db) = @_;
    my ($dsn, $user, $pass) = ($db->connect_string, $db->username, $db->password);

    # new: build_schema
    {
        my $orm = My::ORM->new(
            credentials => {
                dsn  => $dsn,
                user => $user,
                pass => $pass,
            },
            build_schema => 1,
        );

        ok($orm->db_map->table_ref('posts'), "build_schema creates the schema, then scans it");
    }

    # SYNOPSIS
    {
        my $orm = My::ORM->new(
            credentials => {
                dsn  => $dsn,
                user => $user,
                pass => $pass,
            },
        );

        my $sql = My::ORM->build_sql(dialect => 'postgresql', pretty => 1);

        isa_ok($orm, ['My::ORM', 'DBIx::QuickORM::ORM'], "an ORM of the class");
        like($sql, qr/^CREATE TYPE "post_status"/, "the schema's SQL");
    }

    # new
    {
        my $dbh = $db->connect;
        my $orm = My::ORM->new(
            dbh   => $dbh,
            types => {users => {prefs => undef}},    # prefs stays JSON text
        );

        my $row = $orm->insert(users => {name => 'Ann', prefs => '{"a":1}'});
        is($row->field('prefs'), '{"a": 1}', "prefs has no type");
    }
};

do_for_pg {
    my ($db) = @_;
    my ($dsn, $user, $pass) = ($db->connect_string, $db->username, $db->password);

    # build_schema
    My::ORM->build_schema(
        credentials => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
    );

    my $orm = My::ORM->new(
        credentials => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
    );
    ok($orm->db_map->table_ref('users'), "build_schema creates the schema");
};

done_testing;
