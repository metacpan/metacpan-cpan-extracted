# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Manual/SchemaBuilding.pm. Whenever an
# example there changes, change its copy here to match: t/acceptance/Examples.t fails while any
# example has no copy in an example test.
use Test2::V0 '!check';    # the DSL's :schema has a check keyword

use File::Path();
use File::Temp();
use lib 't/lib';

use DBIx::QuickORM::Test::Examples;

BEGIN { $INC{"My/ORM$_.pm"} = 1 for '', '/Orgs', '/Users', '/Audit', '/ActiveUsers', '/App', '/Seniors', '/Enums' }

# DEFINING TABLES
{

    package My::ORM::Orgs;
    use DBIx::QuickORM::DSL qw/:table :schema/;

    table { name 'orgs' };

    schema {
        column 'id'   => sub { db_type 'integer'; primary_key; identity };
        column 'name' => sub { db_type 'text';    not_null;    unique };
    };

    package My::ORM::Users;
    use DBIx::QuickORM::DSL qw/:table :schema/;

    table { name 'users' };

    schema {
        column 'id'     => sub { db_type 'integer'; primary_key;               identity };
        column 'org_id' => sub { db_type 'integer'; not_null;                  references 'orgs', 'id', {on_delete => 'cascade'} };
        column 'email'  => sub { db_type 'text';    check \"email LIKE '%@%'"; indexed };
        column 'level'  => {db_type => 'integer', default => 1};
    };

    package My::ORM;
    use DBIx::QuickORM::DSL qw/:orm/;

    orm { tables [qw/My::ORM::Orgs My::ORM::Users My::ORM::Audit My::ORM::ActiveUsers/] };
}

# Tables as SQL
{

    package My::ORM::Audit;
    use DBIx::QuickORM::DSL qw/:table :schema/;

    table { name 'audit'; elective };

    schema_sql postgresql => 'CREATE TABLE audit (id bigserial PRIMARY KEY, user_id integer REFERENCES users (id), at timestamptz DEFAULT now())',
        depends           => ['users'];
    schema_sql any_mysql => 'CREATE TABLE audit (id bigint AUTO_INCREMENT PRIMARY KEY, user_id integer, at timestamp DEFAULT CURRENT_TIMESTAMP)';
    schema_sql any       => undef;                                                                                                                  # no audit table elsewhere
}

# Views
{

    package My::ORM::ActiveUsers;
    use DBIx::QuickORM::DSL qw/:view :schema/;

    view { name 'active_users'; pk 'id' };

    schema {
        view_sql any => 'SELECT id, email FROM users WHERE level > 0', depends => ['users'];
    };
}

# Views from handles
{

    package My::ORM::Seniors;
    use DBIx::QuickORM::DSL qw/:view :schema/;

    view { name 'seniors'; pk 'id' };

    schema {
        view_sql any => sub {
            my $orm = shift;
            $orm->handle('users')->where({level => {'>' => 5}})->fields({id => 'id', email => 'email', rank => \'level * 10'});
        }, depends => ['users'], columns => {rank => 'integer'};
    };

    package My::ORM::WithSeniors;
    use DBIx::QuickORM::DSL qw/:orm/;
    orm { tables [qw/My::ORM::Orgs My::ORM::Users My::ORM::Seniors/] };
}

subtest offline => sub {
    my $orm = My::ORM::WithSeniors->offline(dialect => 'postgresql', version => '17');
    my $map = My::ORM::WithSeniors->db_map_from_schema(dialect => 'sqlite');

    is($orm->db_map->table('users')->{fk}, {orgs => [{org_id => 'id'}]}, "The offline map holds the foreign keys");
    is($map->pk('seniors'),                ['id'],                       "and the view built from a handle, with its key");
    like(scalar(My::ORM::WithSeniors->build_sql(dialect => 'postgresql')), qr/CREATE VIEW "seniors" AS SELECT .* FROM "users" WHERE .*'5'/, "Its binds are written into the query");
    ok(!My::ORM->db_map_from_schema(dialect => 'postgresql')->table('audit'), "A table given as SQL is not in the map");

    # The OFFLINE examples as written, on My::ORM.
    {
        my $orm = My::ORM->offline(dialect => 'postgresql', version => '17');
        my $map = My::ORM->db_map_from_schema(dialect => 'sqlite');
        ok($orm->db_map->table('users') && $map->table('users'), "My::ORM's tables are in both");
        ok(!$map->table('active_users'),                         "The view given as SQL is not in the map");
    }
};

# THE ORM'S SCHEMA BLOCK
{

    package My::ORM::App;
    use DBIx::QuickORM::DSL qw/:orm/;

    orm {
        tables [qw/My::ORM::Orgs My::ORM::Users/];

        schema {
            setting search_path => 'public';
            extension 'pgcrypto';
            schema_sql postgresql => 'CREATE FUNCTION add_one(integer) RETURNS integer AS $$ SELECT $1 + 1 $$ LANGUAGE SQL';
            schema_sql any => 'CREATE INDEX users_org ON users (org_id)', after => 1;
        };
    };
}

subtest orm_schema => sub {
    my @sql = My::ORM::App->build_sql(dialect => 'postgresql');
    is([@sql[0 .. 2]], [q{SET search_path = 'public'}, 'CREATE EXTENSION IF NOT EXISTS "pgcrypto"', 'CREATE FUNCTION add_one(integer) RETURNS integer AS $$ SELECT $1 + 1 $$ LANGUAGE SQL'], "Settings, extensions, and SQL come first");
    is($sql[-1],       'CREATE INDEX users_org ON users (org_id)',                                                                                                                           "the SQL given after last");
};

# Indexes
{

    package Frag::Posts;
    use DBIx::QuickORM::DSL qw/:table :schema/;
    table { name 'posts' };

    schema {
        column 'user_id' => {db_type => 'integer'};
        column 'title'   => {db_type => 'text'};
        column 'created' => sub { db_type 'timestamp'; indexed };
        column 'body'    => sub {
            db_type 'text';
            indexed {
                postgresql => {using => \'gin (to_tsvector(\'english\', body))'},
                any_mysql  => {using => \'BTREE (body(100))'},
                sqlite     => undef,
            };
        };
        add_index ['user_id', 'created'];
        add_index ['user_id', 'title'] => {name => 'posts_user_title', unique => 1};
        add_index 'title' => {name => 'posts_title_lower', dialect => {postgresql => \'CREATE INDEX posts_title_lower ON posts (lower(title))', any => undef}};
    };

    package Frag::PostsORM;
    use DBIx::QuickORM::DSL qw/:orm/;
    orm { tables ['Frag::Posts'] };
}

subtest indexes => sub {
    my $pg = Frag::PostsORM->build_sql(dialect => 'postgresql');
    like($pg,                                                   qr/CREATE INDEX "posts_created_idx" ON "posts" \("created"\);/,                             "indexed names the index for the table and column");
    like($pg,                                                   qr/CREATE INDEX "posts_body_idx" ON "posts" USING gin \(to_tsvector\('english', body\)\);/, "using SQL is everything after USING");
    like($pg,                                                   qr/CREATE INDEX posts_title_lower ON posts \(lower\(title\)\);/,                            "a whole statement as given");
    my $sqlite = Frag::PostsORM->build_sql(dialect => 'sqlite');
    unlike($sqlite, qr/posts_body_idx|posts_title_lower/, "undef skips an index on SQLite");
    like($sqlite, qr/CREATE UNIQUE INDEX "posts_user_title"/, "and the plain ones stay");
};

# The fragments, in table classes of their own, only turned into SQL.
{

    package Frag::Method;
    use DBIx::QuickORM::DSL qw/:table :schema/;
    table { name 'frag_method' };
    schema {
        my $t = shift;
        $t->add_column('id', {db_type => 'integer', primary_key => 1});
    };

    package Frag::Columns;
    use DBIx::QuickORM::DSL qw/:table :schema/;
    table { name 'frag_columns' };
    schema {
        column 'id'    => sub { db_type 'integer'; primary_key; identity };
        column 'email' => {db_type => 'citext', not_null => 1, unique => 1};
        column 'note'  => \'text COLLATE "C" NOT NULL';
    };

    package Frag::Keys;
    use DBIx::QuickORM::DSL qw/:table :schema/;
    table { name 'frag_keys' };
    schema {
        column 'user_id' => {db_type => 'integer'};
        column 'org_id'  => {db_type => 'integer'};
        column 'role'    => {db_type => 'text'};

        primary_key ['user_id', 'org_id'];
        unique ['org_id', 'role'] => {name => 'one_role_per_org'};
        check \"role <> ''" => {name => 'role_given'};
        foreign_key ['user_id', 'org_id'] => {table => 'memberships', on_delete => 'cascade'};
    };

    package Frag::Types;
    use DBIx::QuickORM::DSL qw/:table :schema/;
    table { name 'frag_types' };
    schema {
        column 'body'  => {db_type => {postgresql => 'text', any_mysql => 'longtext', any => 'text'}};
        column 'token' => sub { type 'UUID' };
        column 'name'  => {db_type => 'text', collate => {postgresql => 'C', any_mysql => 'utf8mb4_bin', sqlite => 'NOCASE', duckdb => 'nocase'}};
    };

    package Frag::ORM;
    use DBIx::QuickORM::DSL qw/:orm/;
    orm { tables [qw/Frag::Method Frag::Columns Frag::Keys Frag::Types/] };
}

# Enum columns
{

    package My::ORM::Enums;
    use DBIx::QuickORM::DSL 'enum';

    enum mood   => [qw/happy sad/];
    enum status => [qw/open closed/];    # or enum 'My::ORM', status => [...]

    1;

    package Frag::Enum;
    use DBIx::QuickORM::DSL qw/:table :schema/;
    table { name 'frag_enum' };
    schema {
        column 'mood'  => sub { enum 'mood'; not_null; default 'happy' };
        column 'level' => sub { enum [qw/low high/] };
    };

    package Frag::EnumORM;
    use DBIx::QuickORM::DSL qw/:orm enum/;
    enum mood => [qw/happy sad/];
    orm { tables ['Frag::Enum'] };
}

subtest fragments => sub {
    my @sql = Frag::ORM->build_sql(dialect => 'postgresql');
    like(\@sql,                                              bag { item qr/^CREATE TABLE "frag_method" \("id" integer/; etc },                                                                                                   "The builder as the block's argument");
    like(\@sql,                                              bag { item qr/"email" citext NOT NULL UNIQUE, "note" text COLLATE "C" NOT NULL, PRIMARY KEY/; etc },                                                                "A column as a hashref, and as SQL after its name");
    like(\@sql,                                              bag { item qr/FOREIGN KEY \("user_id", "org_id"\) REFERENCES "memberships" \("user_id", "org_id"\) ON DELETE CASCADE/; etc },                                       "A key over several columns, to the same names");
    like(\@sql,                                              bag { item qr/PRIMARY KEY \("user_id", "org_id"\), CONSTRAINT "one_role_per_org" UNIQUE \("org_id", "role"\), CONSTRAINT "role_given" CHECK \(role <> ''\)/; etc }, "The table's key, unique constraint, and check");
    like(\@sql,                                              bag { item qr/"body" text, "token" uuid, "name" text COLLATE "C"/; etc },                                                                                           "Types and collations per database");
};

subtest enums => sub {
    my $sql = My::ORM->enum_sql(dialect => 'postgresql');
    is($sql,                                                                                          '',                             "My::ORM's tables use no enum, so it has none to create");
    is([DBIx::QuickORM::DSL->enum_values(undef, {namespace => 'My::ORM', name => 'status'}, 'test')], ['status', ['open', 'closed']], "My::ORM::Enums defined My::ORM's enums");

    is(Frag::EnumORM->enum_sql(dialect => 'postgresql'), qq{CREATE TYPE "mood" AS ENUM ('happy', 'sad');\n}, "enum_sql gives the named enums the tables use");
    like(scalar(Frag::EnumORM->build_sql(dialect => 'postgresql')), qr/^CREATE TYPE "mood" AS ENUM \('happy', 'sad'\);\nCREATE TYPE "frag_enum_enum_1" AS ENUM \('low', 'high'\);\nCREATE TABLE "frag_enum"/, "The named enum first, the column's own just before its table");
};

# GETTING THE SQL
subtest build_sql => sub {
    my $sql  = My::ORM->build_sql(dialect => 'postgresql');                                 # one string
    my @sql  = My::ORM->build_sql(dialect => 'mysql',      version => '8.0');               # one statement each
    my $two  = My::ORM->build_sql(dialect => 'sqlite',     tables  => ['orgs', 'users']);
    my $nice = My::ORM->build_sql(dialect => 'postgresql', pretty  => 1);
    like($nice, qr/CREATE TABLE "orgs" \(\n    "id"\s+integer/, "pretty puts each column on a line of its own");

    like($sql, qr/^CREATE TABLE "orgs".*\nCREATE TABLE "users".*\nCREATE TABLE audit/s, "Referenced tables first, the raw SQL after its depends");
    is(scalar(@sql), 4, "Three tables (MySQL writing the index inside its table) and the view");
    like($sql[-1], qr/^CREATE VIEW `active_users` AS SELECT/,   "the view last");
    like($two,     qr/"email" text CHECK \(email LIKE '%@%'\)/, "SQLite, limited to two tables");
    unlike($two, qr/audit|active_users/, "which leaves out the rest");
};

# GETTING THE SQL, with the command (shell examples, kept here as text).
my $GETTING_THE_SQL = <<'SH';
qorm-generate-sql -I lib --pretty --dialect postgresql My::ORM > schema.sql
qorm-generate-sql -I lib --dialect mariadb --version 10.11 --table orgs --table users My::ORM
SH

# A COMPLETE EXAMPLE: its files, written where the command loads them, and the SQL the command prints.
#     qorm-generate-sql -I lib --pretty --dialect postgresql My::App > schema.sql
my %APP = (
    'lib/My/App.pm' => <<'PERL',
package My::App;
use DBIx::QuickORM::DSL qw/:orm enum/;

enum role => [qw/member admin/];

orm {
    schema {
        extension 'citext';
        schema_sql postgresql => q{COMMENT ON TABLE users IS 'People who sign in'}, after => 1;
    };
};

1;
PERL
    'lib/My/App/Orgs.pm' => <<'PERL',
package My::App::Orgs;
use DBIx::QuickORM::DSL qw/:table :schema/;

table { name 'orgs' };

schema {
    column 'id'   => sub { db_type 'integer'; primary_key; identity };
    column 'name' => sub { db_type 'text'; not_null; unique };
    column 'plan' => sub { enum [qw/free paid/]; not_null; default 'free' };
};

1;
PERL
    'lib/My/App/Users.pm' => <<'PERL',
package My::App::Users;
use DBIx::QuickORM::DSL qw/:table :schema/;

table { name 'users' };

schema {
    column 'id'     => sub { db_type 'integer'; primary_key; identity };
    column 'org_id' => sub { db_type 'integer'; not_null; references 'orgs', 'id', {on_delete => 'cascade'} };
    column 'email'  => sub { db_type 'citext'; not_null; unique };
    column 'role'   => sub { enum 'role'; not_null; default 'member' };
    column 'level'  => sub { db_type 'integer'; not_null; default 1; check \'level > 0'; indexed };
};

1;
PERL
    'lib/My/App/Admins.pm' => <<'PERL',
package My::App::Admins;
use DBIx::QuickORM::DSL qw/:view :schema/;

view { name 'admins'; pk 'id' };

schema {
    view_sql any => sub {
        my $orm = shift;
        $orm->handle('users')->where({role => 'admin'})->fields([qw/id org_id email/]);
    }, depends => ['users'];
};

1;
PERL
);
my $APP_SQL = <<'SQL';
CREATE EXTENSION IF NOT EXISTS "citext";
CREATE TYPE "role" AS ENUM ('member', 'admin');

CREATE TYPE "orgs_enum_1" AS ENUM ('free', 'paid');
CREATE TABLE "orgs" (
    "id"      integer          GENERATED BY DEFAULT AS IDENTITY,

    "name"    text                               NOT NULL    UNIQUE,
    "plan"    "orgs_enum_1"    DEFAULT 'free'    NOT NULL,

    PRIMARY KEY ("id")
);

CREATE TABLE "users" (
    "id"        integer    GENERATED BY DEFAULT AS IDENTITY,

    "org_id"    integer                        NOT NULL,
    "email"     citext                         NOT NULL    UNIQUE,
    "role"      "role"     DEFAULT 'member'    NOT NULL,
    "level"     integer    DEFAULT '1'         NOT NULL    CHECK (level > 0),

    PRIMARY KEY ("id"),
    FOREIGN KEY ("org_id") REFERENCES "orgs" ("id") ON DELETE CASCADE
);
CREATE INDEX "users_level_idx" ON "users" ("level");

CREATE VIEW "admins" AS SELECT "id", "org_id", "email" FROM "users" WHERE ( "role" = 'admin' );

COMMENT ON TABLE users IS 'People who sign in';
SQL

my $app_dir = File::Temp::tempdir(CLEANUP => 1);
for my $file (sort keys %APP) {
    File::Path::make_path("$app_dir/" . ($file =~ s{/[^/]+$}{}r));
    open(my $fh, '>', "$app_dir/$file") or die "Could not write $file: $!";
    print $fh $APP{$file};
    close($fh);
}

subtest complete_example => sub {
    my $out = `$^X -Ilib scripts/qorm-generate-sql -I $app_dir/lib --pretty --dialect postgresql My::App 2>&1`;
    is($?,   0,        "qorm-generate-sql succeeds");
    is($out, $APP_SQL, "and prints exactly the SQL the manual shows");

    my $sqlite = `$^X -Ilib scripts/qorm-generate-sql -I $app_dir/lib --dialect sqlite My::App 2>&1`;
    like($sqlite, qr/The SQLite dialect has no extensions/, "SQLite croaks for the extension");
};

do_for_pg {
    my ($db) = @_;
    my ($dsn, $user, $pass) = ($db->connect_string, $db->username, $db->password);

    # Identity columns need PostgreSQL 10.
    my $old = $db->connect->{pg_server_version} < 100000;
    if ($old) { pass("identity columns need PostgreSQL 10"); return }

    # CREATING THE SCHEMA
    my $orm = My::ORM->new(credentials => {dsn => $dsn, user => $user, pass => $pass}, deploy => 1);

    my $org = $orm->insert(orgs => {name => 'Acme'});
    $orm->insert(users => {org_id => $org->field('id'), email => 'a@example.com'});
    is($orm->handle('users')->count,                          1,               "The built tables work");
    is($orm->handle('active_users')->find(1)->field('email'), 'a@example.com', "and the view, by its key");
};

# build_schema, on a database of its own.
do_for_pg {
    my ($db) = @_;
    my ($dsn, $user, $pass) = ($db->connect_string, $db->username, $db->password);
    if ($db->connect->{pg_server_version} < 100000) { pass("identity columns need PostgreSQL 10"); return }

    My::ORM->build_schema(credentials => {dsn => $dsn, user => $user, pass => $pass});

    my $orm = My::ORM->new(credentials => {dsn => $dsn, user => $user, pass => $pass});
    ok($orm->db_map->table('users') && $orm->db_map->table('active_users'), "build_schema built the tables and the view");
};

# The complete example's SQL runs on PostgreSQL, and its ORM reads what it built.
do_for_pg {
    my ($db) = @_;
    my $dbh = $db->connect;
    if ($dbh->{pg_server_version} < 100000 || !DBIx::QuickORM::Test::pg_extension_works($dbh, 'citext')) {
        pass("the example needs PostgreSQL 10 and the citext extension");
        return;
    }

    $dbh->do($_) for grep { m/\S/ } split m/;\n\n?/, $APP_SQL;

    local @INC = ("$app_dir/lib", @INC);
    require My::App;
    my $app = My::App->new(dbh => $dbh);
    my $org = $app->insert(orgs => {name => 'Acme'});
    $app->insert(users => {org_id => $org->field('id'), email => 'Boss@Example.com', role => 'admin'});
    $app->insert(users => {org_id => $org->field('id'), email => 'pat@example.com'});
    is([map { $_->field('email') } $app->handle('admins')->all], ['Boss@Example.com'], "The schema it prints builds, and the view reads the admins");
    is($app->db_map->pk('admins'),                               ['id'],               "with the key the view block declares");
};

done_testing;
