# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/DSL.pm. Whenever an example
# there changes, change its copy here to match: t/acceptance/Examples.t fails while any example has
# no copy in an example test.
use Test2::V0 '!check';    # the DSL's :temp has a check keyword

use lib 't/lib';

use File::Path qw/make_path/;
use File::Temp qw/tempdir/;

# The SYNOPSIS modules, written where Perl finds them, since an ORM class finds its table classes on disk.
my $LIB;

BEGIN {
    $LIB = tempdir(CLEANUP => 1);
    my %modules = (
        'My/ORM.pm' => <<'PERL',
package My::ORM;
use DBIx::QuickORM::DSL ':orm';

orm {
    row_class 'My::ORM::Row';
    override(omit => {posts => ['views']});
};

1;
PERL
        'My/ORM/Row.pm' => <<'PERL',
package My::ORM::Row;
use DBIx::QuickORM::DSL ':row';

row {
    parent;
};

sub label { my $self = shift; $self->table . ' ' . $self->field('id') }

1;
PERL
        'My/ORM/Users.pm' => <<'PERL',
package My::ORM::Users;
use DBIx::QuickORM::DSL qw/:table :row/;

table {
    name 'users';
    omit qw/prefs/;
    type created => undef;
};

row {
    parent 'My::ORM::Row';
};

sub display_name { $_[0]->field('name') }

1;
PERL
        'My/ORM/Posts.pm' => <<'PERL',
package My::ORM::Posts;
use DBIx::QuickORM::DSL qw/:table :row/;

table {
    name 'posts';
};

row {
    parent 'My::ORM::Row';
};

no DBIx::QuickORM::DSL;    # every tag, or name them: no DBIx::QuickORM::DSL ':table';

sub name { $_[0]->field('title') }    # a row method named like the keyword

1;
PERL
        'My/ORM/Enums.pm' => <<'PERL',
package My::ORM::Enums;
use DBIx::QuickORM::DSL 'enum';

enum mood   => [qw/happy sad/];
enum status => [qw/open closed/];

1;
PERL
        'My/Shop.pm' => <<'PERL',
package My::Shop;
use DBIx::QuickORM::DSL qw/:orm enum/;

enum status => [qw/open shipped/];

orm { };

1;
PERL
        'My/Shop/Orders.pm' => <<'PERL',
package My::Shop::Orders;
use DBIx::QuickORM::DSL qw/:table :schema/;

table { name 'orders' };

schema {
    column 'id'     => sub { db_type 'integer'; primary_key; identity };
    column 'status' => sub { enum 'status'; not_null; default 'open' };
    column 'total'  => {db_type => 'numeric(10,2)', check => \'total >= 0'};
};

1;
PERL
        'My/App.pm' => <<'PERL',
package My::App;
use DBIx::QuickORM::DSL ':orm';

orm {
    schema {
        my $builder = shift;    # the same as the keywords: $builder->extension('citext')

        setting client_min_messages => 'warning';
        extension 'citext';
        schema_sql
            postgresql => q{COMMENT ON TABLE users IS 'People who sign in'},
            after      => 1;    # after the tables and views: users exists by then
    };
};

1;
PERL
        'My/App/Users.pm' => <<'PERL',
package My::App::Users;
use DBIx::QuickORM::DSL qw/:table :schema/;

table { name 'users' };

schema {
    column 'id'    => sub { db_type 'integer'; primary_key; identity };
    column 'email' => sub { db_type 'citext'; unique };    # the extension's type
};

1;
PERL
        'My/Shop/OrderCents.pm' => <<'PERL',
package My::Shop::OrderCents;    # over the SYNOPSIS's orders table
use DBIx::QuickORM::DSL qw/:view :schema/;

view { name 'order_cents'; pk 'id' };

schema {
    view_sql
        postgresql => 'SELECT id, total * 100 AS cents FROM orders',
        depends    => ['orders'];
    view_sql
        any => sub {
            my $orm = shift;
            $orm->handle('orders')->fields({
                id    => 'id',
                cents => \'total * 100',
            });
        },
        depends => ['orders'],
        columns => {cents => 'numeric'};    # cents is computed: no table field gives its type
};

1;
PERL
        'My/Shop/OpenOrders.pm' => <<'PERL',
package My::Shop::OpenOrders;
use DBIx::QuickORM::DSL qw/:view :schema/;

view { name 'open_orders'; pk 'id' };

schema {
    view_sql any => sub { $_[0]->handle('orders')->where({status => 'open'}) }, depends => ['orders'];
};

1;
PERL
    );

    for my $file (sort keys %modules) {
        make_path("$LIB/" . ($file =~ s{/[^/]+$}{}r));
        open(my $fh, '>', "$LIB/$file") or die "Could not write $file: $!";
        print $fh $modules{$file};
        close($fh);
    }
}

use lib $LIB;

BEGIN { $INC{'My/ORM/Audit.pm'} = 1 }    # defined below, in this file

use DBIx::QuickORM::Test::Examples;

# The keyword examples, each in a package of its own. The ORM classes the tests add list their table
# classes with 'tables', so these need no files.

# The type from DBIx::QuickORM::Role::Type's SYNOPSIS.
package My::Type::Email {
    use Role::Tiny::With qw/with/;
    with 'DBIx::QuickORM::Role::Type';

    sub matches             { my ($class, $name, $field, $dialect) = @_; $name eq 'email' || $name eq 'created' }    # created too: DateTime still wins it
    sub inflate             { my ($class, $raw,   $field, $conn) = @_; $raw }
    sub deflate             { my ($class, $value, $field, $conn) = @_; lc $value }
    sub canonical_key_value { my ($class, $value, $field, $conn) = @_; lc $value }
    sub is_inflated                     { 1 }
    sub inflated_is_immutable_for_cache { 1 }
}

package My::Role::Audit {
    use Role::Tiny;
    sub audited { 1 }
}

# :orm keywords
{

    package My::Typed;
    use DBIx::QuickORM::DSL ':orm';

    orm {
        row_class 'My::ORM::Row';    # every table's rows
        autotype 'JSON';             # only JSON: users.created stays a string
        retain_cache 1;
    };

    package My::Untyped;
    use DBIx::QuickORM::DSL ':orm';

    orm { autotype };    # no automatic types: only those given (a table class's type, or types)

    package My::Appended;
    use DBIx::QuickORM::DSL ':orm';

    orm {
        append_autotype '+My::Type::Email';    # UUID, JSON, DateTime, then this
    };

    package My::Lean;
    use DBIx::QuickORM::DSL ':orm';

    orm {
        auto_omit
            types    => ['DateTime'],    # users.created, by its ORM type
            db_types => ['json'];        # users.prefs, by its database type
    };

    package My::Second;
    use DBIx::QuickORM::DSL ':orm';

    orm { tables 'My::ORM' };    # the classes directly under My::ORM

    package My::Third;
    use DBIx::QuickORM::DSL ':orm';

    orm { tables ['My::ORM::Users'] };    # this class only: posts keeps the defaults

    package My::Override;
    use DBIx::QuickORM::DSL ':orm';

    orm {
        retain_cache 1;
        override(retain_cache => 0);                       # beats the keyword
        override(types => {users => {prefs => undef}});    # another argument: both calls apply
    };
}

# :table and :view keywords
{

    package Ex::FullUsers;
    use DBIx::QuickORM::DSL ':table';

    table {
        name 'users';
        omit;    # every field, prefs too
    };

    package Ex::LeanFull;
    use DBIx::QuickORM::DSL ':orm';

    orm {
        auto_omit types => ['JSON'];
        tables ['Ex::FullUsers'];
    };

    package Ex::FewPosts;
    use DBIx::QuickORM::DSL ':table';

    table {
        name 'posts';
        default_fields qw/title/;    # and the primary key: id, title
    };

    package Ex::HashPosts;
    use DBIx::QuickORM::DSL ':table';

    table {
        name 'posts';
        row_class undef;    # posts come back as hashrefs
    };

    package Ex::Tokens;
    use DBIx::QuickORM::DSL ':table';

    table {
        name 'tokens';    # token CHAR(36): a legacy table of upper case UUIDs
        type token => {
            class  => 'UUID',
            format => sub { uc $_[0] },    # gets the text written, returns what is sent: 0190A6E8-...
        };
    };

    package Ex::PopularPosts;
    use DBIx::QuickORM::DSL ':view';

    # CREATE VIEW popular_posts AS SELECT * FROM posts WHERE views > 100
    view {
        name 'popular_posts';
        pk 'id';
        fk users => {user_id => 'id'};
    };

    package Ex::PostTags;
    use DBIx::QuickORM::DSL ':table';

    table {
        name 'post_tags';     # no primary key in the database
        pk qw/post_id tag/;
    };

    package Ex::Elective;
    use DBIx::QuickORM::DSL ':table';

    table {
        name 'audit';
        elective;    # new works without an audit table
    };

    package Ex::FewORM;
    use DBIx::QuickORM::DSL ':orm';
    orm { tables [qw/Ex::FewPosts Ex::Tokens Ex::PopularPosts Ex::PostTags Ex::Elective/] };

    package Ex::HashORM;
    use DBIx::QuickORM::DSL ':orm';
    orm { tables ['Ex::HashPosts'] };
}

# :row with_role
{

    package My::RawRow;
    use Object::HashBase qw{<orm <table row_data};
    use DBIx::QuickORM::DSL ':row';

    row {
        with_role;                     # DBIx::QuickORM::Role::Row
        with_role 'My::Role::Audit';   # and a Role::Tiny role of your own
    };

    # The role gives field(), but a method of the class itself wins over a
    # role's: this one returns values as the database returned them.
    sub field { my $self = shift; $self->raw_field(@_) }
}

# :schema
{

    package Ex::Mixed;
    use DBIx::QuickORM::DSL qw/:table :schema/;

    table { name 'mixed' };

    schema {
        my $builder = shift;
        $builder->add_column('id', {db_type => 'integer', primary_key => 1});
        column 'name' => {db_type => 'text'};
    };

    package Ex::SchemaUsers;
    use DBIx::QuickORM::DSL qw/:table :schema/;

    table { name 'users' };
    schema {
        column 'id'   => sub { db_type 'integer'; primary_key; identity };
        column 'name' => {db_type => 'text'};
    };

}

{

    package My::ORM::Audit;
    use DBIx::QuickORM::DSL qw/:table :schema/;

    table { name 'audit'; elective };

    schema_sql
        postgresql => 'CREATE TABLE audit (id bigserial PRIMARY KEY, user_id integer REFERENCES users (id))',
        depends    => ['users'];
    schema_sql
        any_mysql => 'CREATE TABLE audit (id bigint AUTO_INCREMENT PRIMARY KEY, user_id integer)';
    schema_sql any => undef;    # no audit table elsewhere
}

# Columns and table constraints, a table class for each example.
{

    package Ex::Col::DbType;
    use DBIx::QuickORM::DSL qw/:table :schema/;
    table { name 'ex_db_type' };
    schema {
        column 'title' => sub {
            db_type {
                any_mysql => 'varchar(200)',    # MySQL and MariaDB
                any       => 'text',            # PostgreSQL and the others
            };
        };
    };

    package Ex::Col::Type;
    use DBIx::QuickORM::DSL qw/:table :schema/;
    table { name 'ex_type' };
    schema {
        column 'prefs' => sub { type 'JSON' };    # jsonb on PostgreSQL 9.4 and later
    };

    package Ex::Col::Flags;
    use DBIx::QuickORM::DSL qw/:table :schema/;
    table { name 'ex_flags' };
    schema {
        column 'id'    => sub { db_type 'integer'; primary_key; identity };
        column 'email' => sub { db_type 'text'; unique };
        column 'name'  => sub { db_type 'text'; not_null; indexed };
        column 'title' => sub {
            db_type 'text';
            indexed {
                postgresql => {using => 'hash'},
                sqlite     => undef,    # no index on SQLite
            };
        };
    };

    package Ex::Col::Values;
    use DBIx::QuickORM::DSL qw/:table :schema/;
    table { name 'ex_values' };
    schema {
        use DBIx::QuickORM::Value 'sql';

        column 'views'   => sub { db_type 'integer'; not_null; default 0; check \'views >= 0' };
        column 'created' => sub { db_type 'timestamp'; default \'now()' };
        column 'slug'    => sub { db_type 'text'; generated sql('lower(title)') };
        column 'title'   => sub {
            db_type 'text';
            collate {
                postgresql => 'C',
                any_mysql  => 'utf8mb4_bin',
            };
        };
    };

    package Ex::Col::Profiles;
    use DBIx::QuickORM::DSL qw/:table :schema/;

    table { name 'profiles' };

    schema {
        # users.id, since the column is named id too
        column 'id'        => sub { db_type 'integer'; primary_key; references 'users', {on_delete => 'cascade'} };
        column 'mentor_id' => sub { db_type 'integer'; references 'users', 'id', {on_delete => 'set null'} };
        column 'pinned'    => sub { db_type 'integer'; references 'posts', 'id' };
    };

    package Ex::Col::Enums;
    use DBIx::QuickORM::DSL qw/:table :schema/;
    table { name 'ex_enums' };
    schema {
        column 'status'   => sub { enum 'status' };             # defined for the ORM class
        column 'mood'     => sub { enum 'My::ORM', 'mood' };    # defined for My::ORM
        column 'priority' => sub { enum [qw/low high/] };       # this column's own
    };

    package Ex::Col::Constraints;
    use DBIx::QuickORM::DSL qw/:table :schema/;

    table { name 'post_roles' };

    schema {
        column 'user_id' => {db_type => 'integer'};
        column 'post_id' => {db_type => 'integer'};
        column 'role'    => {db_type => 'text'};

        primary_key ['user_id', 'post_id'];
        unique ['post_id', 'role'] => {name => 'one_role_per_post'};
        check \"role <> ''" => {name => 'role_given'};
        foreign_key ['user_id', 'post_id'] => {
            table     => 'post_authors',
            columns   => ['author_id', 'post_id'],
            on_delete => 'cascade',
        };
        add_index ['user_id', 'role'] => {
            name    => 'post_roles_user_role',
            dialect => {sqlite => undef},    # no index on SQLite
        };
    };

    package Ex::Col::PostAuthors;
    use DBIx::QuickORM::DSL qw/:table :schema/;
    table { name 'post_authors' };
    schema {
        column 'author_id' => {db_type => 'integer'};
        column 'post_id'   => {db_type => 'integer'};
        primary_key ['author_id', 'post_id'];
    };

    package Ex::Sizes;
    use DBIx::QuickORM::DSL 'enum';

    enum 'My::Shop', size => [qw/small large/];

    package Ex::Cols;
    use DBIx::QuickORM::DSL qw/:orm enum/;

    enum status => [qw/open closed/];

    orm {
        tables [
            qw/Ex::Mixed Ex::SchemaUsers My::ORM::Audit/,
            map { "Ex::Col::$_" } qw/DbType Type Flags Values Profiles Enums PostAuthors Constraints/,
        ];
    };
}

# The schema examples, as SQL. No database needed.
subtest schema_sql => sub {
    require My::ORM::Enums;    # My::ORM's mood
    require My::Shop;          # My::Shop's status
    require My::App;

    my @app = My::App->build_sql(dialect => 'postgresql');
    is(
        \@app,
        [
            q{SET client_min_messages = 'warning'},
            'CREATE EXTENSION IF NOT EXISTS "citext"',
            match(qr/^CREATE TABLE "users" \("id" integer GENERATED BY DEFAULT AS IDENTITY, "email" citext UNIQUE/),
            q{COMMENT ON TABLE users IS 'People who sign in'},
        ],
        "the orm block's schema block: setting, extension, the table, then the SQL given after",
    );

    {
        my $spec = DBIx::QuickORM::DSL->orm_schema('My::App');
        my $exts = $spec->{extensions};    # ['citext']

        is($exts,                  ['citext'], "orm_schema gives the extensions");
        is($spec->{sql}->[0]->{after}, 1,      "and marks the SQL given after the tables");
    }

    {
        require My::ORM::Users;

        my $spec = DBIx::QuickORM::DSL->table_spec('My::ORM::Users');
        my $name = $spec->{name};     # 'users'
        my $omit = $spec->{omit};     # ['prefs']

        is($name, 'users',   "table_spec gives the name");
        is($omit, ['prefs'], "and the omitted fields");
    }

    {
        require My::Shop::Orders;

        my $schema  = DBIx::QuickORM::DSL->table_schema('My::Shop::Orders');
        my $table   = $schema->{name};                                       # 'orders'
        my @columns = map { $_->{name} } @{$schema->{spec}->{columns}};    # id, status, total

        require My::ORM::Audit;
        my $audit = DBIx::QuickORM::DSL->table_schema('My::ORM::Audit');
        my $pg    = $audit->{raw}->[0]->{sql}->{postgresql};                 # 'CREATE TABLE audit ...'

        is($table,   'orders',                  "table_schema gives the table's name");
        is(\@columns, [qw/id status total/],    "and its columns");
        like($pg,    qr/^CREATE TABLE audit \(/, "or the SQL given with schema_sql");
    }

    {
        # ('status', ['open', 'shipped']): My::Shop's own
        my ($name, $values) = DBIx::QuickORM::DSL->enum_values('My::Shop', 'status', "column 'status'");

        # ('mood', ['happy', 'sad']): the namespace given wins
        my ($mood, $moods) = DBIx::QuickORM::DSL->enum_values(
        'My::Shop',
        {
            namespace => 'My::ORM',
            name      => 'mood',
        },
        "column 'mood'",
    );

        # (undef, ['low', 'high']): a one-off
        my (undef, $levels) = DBIx::QuickORM::DSL->enum_values(undef, [qw/low high/], "column 'level'");

        is([$name, $values], ['status', ['open', 'shipped']], "an enum of the namespace");
        is([$mood, $moods],  ['mood',   ['happy', 'sad']],    "an enum of the namespace given");
        is($levels,          ['low', 'high'],                 "a one-off enum");
        is([DBIx::QuickORM::DSL->enum_values(undef, {namespace => 'My::Shop', name => 'size'}, 'x')], ['size', ['small', 'large']], "enum with a namespace defines it for that ORM class");
    }

    my $mixed = Ex::Cols->build_sql(dialect => 'postgresql', tables => ['mixed']);
    like($mixed, qr/CREATE TABLE "mixed" \("id" integer.*"name" text.*PRIMARY KEY \("id"\)\)/, "builder methods and keywords mix");

    my $audit_pg = Ex::Cols->build_sql(dialect => 'postgresql', tables => ['users', 'audit']);
    like($audit_pg, qr/CREATE TABLE "users".*CREATE TABLE audit \(id bigserial/s, "schema_sql: the table after what it depends on");
    like(scalar(Ex::Cols->build_sql(dialect => 'mysql', tables => ['audit'])), qr/CREATE TABLE audit \(id bigint AUTO_INCREMENT/, "each dialect its own SQL");
    unlike(scalar(Ex::Cols->build_sql(dialect => 'sqlite', tables => ['users', 'audit'])), qr/audit/, "and any => undef builds without it");

    my $cents_pg = My::Shop->build_sql(dialect => 'postgresql', tables => ['orders', 'order_cents']);
    like($cents_pg, qr/CREATE VIEW "order_cents" AS SELECT id, total \* 100 AS cents FROM orders/, "view_sql: the PostgreSQL query");
    my $cents_lite = My::Shop->build_sql(dialect => 'sqlite', tables => ['orders', 'order_cents']);
    like($cents_lite, qr/CREATE VIEW "order_cents" AS SELECT .*total \* 100.* FROM "orders"/, "and the handle's on the others");
    is(My::Shop->db_map_from_schema(dialect => 'sqlite')->field(order_cents => 'cents')->{type}, 'numeric', "with the column type given");

    my %sql = map { $_ => scalar(Ex::Cols->build_sql(dialect => 'postgresql', tables => [$_], pretty => 1)) } qw/ex_db_type ex_type ex_flags ex_values profiles ex_enums post_roles/;    # post_authors too, for the PostgreSQL run
    like($sql{ex_db_type},                                                         qr/"title"\s+text/,          "db_type per dialect: PostgreSQL");
    like(scalar(Ex::Cols->build_sql(dialect => 'mysql', tables => ['ex_db_type'])), qr/`title` varchar\(200\)/, "and MySQL");
    like($sql{ex_type},  qr/"prefs"\s+jsonb\b/,                                         "type JSON gives jsonb");
    like($sql{ex_flags}, qr/"id"\s+integer\s+GENERATED BY DEFAULT AS IDENTITY/,        "identity");
    like($sql{ex_flags}, qr/"email"\s+text\s+UNIQUE/,                                   "unique");
    like($sql{ex_flags}, qr/"name"\s+text\s+NOT NULL/,                                  "not_null");
    like($sql{ex_flags}, qr/CREATE INDEX "ex_flags_name_idx" ON "ex_flags" \("name"\)/, "indexed");
    like($sql{ex_flags}, qr/CREATE INDEX "ex_flags_title_idx" ON "ex_flags" USING hash \("title"\)/, "indexed per dialect");
    unlike(scalar(Ex::Cols->build_sql(dialect => 'sqlite', tables => ['ex_flags'])), qr/ex_flags_title_idx/, "and none on SQLite");
    like($sql{ex_values}, qr/"views"\s+integer\s+DEFAULT '0'\s+NOT NULL\s+CHECK \(views >= 0\)/, "default and check");
    like($sql{ex_values}, qr/"created"\s+timestamp\s+DEFAULT now\(\)/,                            "a default as SQL");
    like($sql{ex_values}, qr/"slug"\s+text\s+GENERATED ALWAYS AS \(lower\(title\)\) STORED/,     "generated");
    like($sql{ex_values}, qr/"title"\s+text\s+COLLATE "C"/,                                       "collate");
    like($sql{profiles},  qr/FOREIGN KEY \("id"\) REFERENCES "users" \("id"\) ON DELETE CASCADE/,           "references a column of the same name");
    like($sql{profiles},  qr/FOREIGN KEY \("mentor_id"\) REFERENCES "users" \("id"\) ON DELETE SET NULL/,   "references with a column and actions");
    like($sql{profiles},  qr/FOREIGN KEY \("pinned"\) REFERENCES "posts" \("id"\)(?! ON)/,                  "references with a column");
    like($sql{ex_enums},  qr/CREATE TYPE "status" AS ENUM \('open', 'closed'\);/,                            "enum of the ORM class");
    like($sql{ex_enums},  qr/CREATE TYPE "mood" AS ENUM \('happy', 'sad'\);/,                                "enum of the namespace given");
    like($sql{ex_enums},  qr/"priority"\s+"ex_enums_enum_1"/,                                                "a one-off enum");
    like($sql{post_roles}, qr/PRIMARY KEY \("user_id", "post_id"\)/,                                            "primary_key");
    like($sql{post_roles}, qr/CONSTRAINT "one_role_per_post" UNIQUE \("post_id", "role"\)/,                     "unique");
    like($sql{post_roles}, qr/CONSTRAINT "role_given" CHECK \(role <> ''\)/,                                    "check");
    like($sql{post_roles}, qr/FOREIGN KEY \("user_id", "post_id"\) REFERENCES "post_authors" \("author_id", "post_id"\) ON DELETE CASCADE/, "foreign_key over two columns");
    like($sql{post_roles}, qr/CREATE INDEX "post_roles_user_role" ON "post_roles" \("user_id", "role"\)/,                                    "add_index over two columns");
    unlike(scalar(Ex::Cols->build_sql(dialect => 'sqlite', tables => ['post_authors', 'post_roles'])), qr/post_roles_user_role/, "and none on SQLite");
};


# In a subtest, so do_for_pg's skip without PostgreSQL skips only this part.
subtest postgresql => sub {
do_for_pg {
    my ($db) = @_;
    my ($dsn, $user, $pass) = ($db->connect_string, $db->username, $db->password);
    $db->connect->do($SCHEMA);
    $db->connect->do('CREATE TABLE tokens (token CHAR(36) PRIMARY KEY, note TEXT)');    # for the keyword examples
    $db->connect->do('CREATE VIEW popular_posts AS SELECT * FROM posts WHERE views > 100');
    $db->connect->do('CREATE TABLE post_tags (post_id INTEGER NOT NULL, tag TEXT NOT NULL)');

    use My::ORM;

    my $orm = My::ORM->new(
        credentials => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
    );

    my $bob  = $orm->insert(users => {name => 'Bob'});
    my $name = $bob->display_name;                       # a method from My::ORM::Users

    my $post = $orm->insert(
        posts => {
            user_id => $bob->field('id'),
            title   => 'Hi',
        },
    );

    my $what = $post->label;                             # a method from My::ORM::Row
    my $hi   = $post->name;                              # a method from My::ORM::Posts

    is($name, 'Bob',     "the table class is the row class of its table");
    is($what, 'posts 1', "a row class can inherit from the ORM's row class");
    is($hi,   'Hi',      "and have a method named like a keyword, after no");
    ok(!My::ORM::Posts->can($_), "no leaves no '$_' behind") for qw/row parent with_role omit/;
    is($orm->db_map->table('users')->{default_fields}, [qw/created email id name referred_by/], "the table class omits a field");
    is($orm->db_map->table('posts')->{default_fields}, [qw/id title user_id/],                  "and override omits another");
    ok(!ref($bob->field('created')), "type undef leaves a field untyped");

    # Schema building: the tables do not exist yet, so deploy creates them before the scan.
    # Identity columns need PostgreSQL 10.
    if ($db->connect->{pg_server_version} >= 100000) {
        require My::Shop;

        my $sql = My::Shop->build_sql(dialect => 'postgresql', pretty => 1);                                # or qorm-generate-sql --pretty --dialect postgresql My::Shop
        my $orm = My::Shop->new(credentials => {dsn => $dsn, user => $user, pass => $pass}, deploy => 1);

        like($sql, qr/CREATE TYPE "status" AS ENUM \('open', 'shipped'\);\n\nCREATE TABLE "orders" \(\n    "id"\s+integer.*\n\nCREATE VIEW "open_orders" AS SELECT .* FROM "orders" WHERE .*'open'/s, "build_sql gives the enum, the table, and the view built from a handle");
        $orm->insert(orders => {total => 5});
        is($orm->handle('open_orders')->count, 1, "deploy built them, and the view reads the order");
    }

    # Renaming a keyword
    {

        package My::Renamed;
        use DBIx::QuickORM::DSL ':table', type => {-as => 'col_type'};

        table {
            name 'posts';
            col_type title => 'JSON';
        };

        sub type { 'a method named like a keyword' }

        package main;

        is(DBIx::QuickORM::DSL->table_spec('My::Renamed')->{types}, {title => 'JSON'},               "a renamed keyword works");
        is(My::Renamed->type,                                       'a method named like a keyword', "and frees its name for a method");
    }

    # An enum module under the ORM's namespace defines enums for it.
    is([DBIx::QuickORM::DSL->enum_values(undef, {namespace => 'My::ORM', name => 'mood'}, 'test')], ['mood', ['happy', 'sad']], "My::ORM::Enums defined My::ORM's mood");

    # Columns
    {

        package My::ColumnsExample;
        use DBIx::QuickORM::DSL qw/:table :schema/;

        table { name 'people' };

        schema {
            column 'id'    => sub { db_type 'integer'; primary_key; identity };
            column 'email' => {db_type => 'citext',  not_null   => 1, unique => 1};
            column 'org'   => {db_type => 'integer', references => ['orgs', 'id', {on_delete => 'cascade'}]};
            column 'note'  => \'text COLLATE "C" NOT NULL';
        };

        package main;

        my $columns = DBIx::QuickORM::DSL->table_schema('My::ColumnsExample')->{spec}->{columns};
        is([map { $_->{name} } @$columns], [qw/id email org note/],                                   "the columns, in order");
        is($columns->[2]->{references},    {table => 'orgs', column => 'id', on_delete => 'cascade'}, "the hashref form takes references as an arrayref");
        is($columns->[3]->{sql},           \'text COLLATE "C" NOT NULL',                              "a column given as SQL");
    }

    # :temp
    {
        use DBIx::QuickORM::DSL ':temp';

        my $titles = $orm->temp_table(sub {
            column 'id'    => sub { db_type 'integer'; primary_key; references 'posts', 'id' };
            column 'title' => {db_type => 'text', not_null => 1};
            add_index 'title';
            $orm->handle('posts')->fields(['id', 'title']);
        });

        no DBIx::QuickORM::DSL;

        is([map { $_->field('title') } $titles->handle->all], ['Hi'], "the returned handle filled the temporary table");
        ok(!main->can('column'), "no removed the keywords");

        my $ranked = My::App::Reports->ranked($orm);
        ok($orm->db_map->field($ranked->name, 'rank'), "a :temp keyword after the package's blocks");
        is(DBIx::QuickORM::DSL->table_spec('My::App::Reports')->{name}, 'reports', "and the blocks before it ran");
        ok(!My::App::Reports->can($_), "no leaves no '$_' behind") for qw/column table schema/;
    }

    # The keyword examples, on the database.
    {
        my $dbh  = $db->connect;
        my %conn = (credentials => {dsn => $dsn, user => $user, pass => $pass});

        my $typed = My::Typed->new(%conn);
        is($typed->retain_cache, 1, "orm keywords: retain_cache");
        is($typed->db_map->field(users => 'prefs')->{orm_type},   'DBIx::QuickORM::Type::JSON', "autotype JSON types prefs");
        is($typed->db_map->field(users => 'created')->{orm_type}, undef,                        "and not created");
        isa_ok($typed->insert(users => {name => 'Typed'}), ['My::ORM::Row'], "row_class");

        my $untyped = My::Untyped->new(%conn);
        is($untyped->db_map->field(users => 'prefs')->{orm_type}, undef, "autotype with no types turns it off");

        my $appended = My::Appended->new(%conn);
        is($appended->db_map->field(users => 'email')->{orm_type},   'My::Type::Email',                "append_autotype adds a type");
        is($appended->db_map->field(users => 'created')->{orm_type}, 'DBIx::QuickORM::Type::DateTime', "after the default ones");

        my $lean = My::Lean->new(%conn);
        is($lean->db_map->table('users')->{default_fields}, [qw/email id name referred_by/], "auto_omit leaves out fields by ORM type and by database type");
        $dbh->do(q{INSERT INTO users (name, prefs) VALUES ('Omit', '{"a":1}')});
        my $omitted = $lean->handle('users')->where({name => 'Omit'})->first;
        ok(!exists($omitted->row_data->{prefs}),   "a row read leaves prefs out");
        ok(!exists($omitted->row_data->{created}), "and created");
        is($omitted->field('prefs'), {a => 1}, "and fetches it when read");
        is(Ex::LeanFull->new(%conn)->db_map->table('users')->{default_fields}, [qw/created email id name prefs referred_by/], "and a bare omit selects every field again");

        for my $class (qw/My::Second My::Third/) {
            my $orm = $class->new(%conn);
            isa_ok($orm->insert(users => {name => 'Tab'}), ['My::ORM::Users'], "$class: tables finds My::ORM's table classes");
        }
        my $tab = My::Second->new(%conn)->handle('users')->where({name => 'Tab'})->first;
        isa_ok(My::Second->new(%conn)->insert(posts => {user_id => $tab->field('id'), title => 'T'}), ['My::ORM::Posts'], "a namespace: every table class under it");
        my $third = My::Third->new(%conn)->insert(posts => {user_id => $tab->field('id'), title => 'T'});
        ok(!$third->isa('My::ORM::Posts'), "a list: a class not listed is not used");

        my $over = My::Override->new(%conn);
        is($over->retain_cache,                                0,     "override beats the keyword");
        is($over->db_map->field(users => 'prefs')->{orm_type}, undef, "and its calls add up");

        my $few = Ex::FewORM->new(%conn);
        is($few->db_map->table('posts')->{default_fields}, [qw/id title/], "default_fields, and the primary key");
        $few->insert(tokens => {token => '0190a6e8-1d2c-7c3b-9f00-123456789abc', note => 'legacy'});
        is($dbh->selectrow_array('SELECT token FROM tokens'), '0190A6E8-1D2C-7C3B-9F00-123456789ABC', "a type with a format hint");
        is($few->db_map->table('popular_posts')->{fk}, {users => [{user_id => 'id'}]}, "fk gives a view a foreign key");
        is($few->db_map->pk('popular_posts'),          ['id'],                          "and pk its key");
        is($few->db_map->pk('post_tags'),              ['post_id', 'tag'],              "pk over several fields, on a table without one");
        like(dies { $few->handle('audit')->all }, qr/elective/, "an elective table may be absent: a handle on it croaks");

        my $hashes = Ex::HashORM->new(%conn);
        is(ref($hashes->handle('posts')->first), 'HASH', "row_class undef gives hashrefs");

        my $raw = DBIx::QuickORM->new(%conn, row_class => 'My::RawRow');
        my $ann = $raw->insert(users => {name => 'Ann', prefs => {theme => 'dark'}});
        ok(My::RawRow->DOES('DBIx::QuickORM::Role::Row'), "with_role applies DBIx::QuickORM::Role::Row");
        ok($ann->audited,                                 "and the role named");
        is($ann->field('prefs'),          '{"theme":"dark"}', "a raw value by default");
        is($ann->inflated_field('prefs'), {theme => 'dark'},  "inflated_field still inflates");

        # The orm block's schema block builds, with its table, and comments on it after.
        if ($dbh->{pg_server_version} >= 100000) {
            $dbh->begin_work;
            $dbh->do('CREATE SCHEMA app');    # users exists in public already
            $dbh->do('SET LOCAL search_path = app');
          SKIP: {
                local $dbh->{PrintError} = 0;
                skip "No citext extension on this server", 1 unless eval { $dbh->do('SAVEPOINT ext'); $dbh->do('CREATE EXTENSION IF NOT EXISTS citext'); $dbh->do('ROLLBACK TO SAVEPOINT ext'); 1 } || do { $dbh->do('ROLLBACK TO SAVEPOINT ext'); 0 };
                $dbh->do($_) for My::App->build_sql(dialect => 'postgresql');
                is($dbh->selectrow_array(q{SELECT obj_description('app.users'::regclass)}), 'People who sign in', "My::App builds, the comment after its table");
            }
            $dbh->rollback;
        }

        # The column examples create their tables.
        if ($dbh->{pg_server_version} >= 120000) {
            $dbh->begin_work;
            $dbh->do('CREATE SCHEMA ex');    # My::Shop made a status type already
            $dbh->do('SET LOCAL search_path = ex, public');
            $dbh->do($_) for Ex::Cols->build_sql(dialect => 'postgresql', tables => [qw/ex_db_type ex_type ex_flags ex_values profiles ex_enums post_authors post_roles/]);
            $dbh->do(q{INSERT INTO ex_values (title) VALUES ('Hi')});
            is($dbh->selectrow_array('SELECT slug FROM ex_values'), 'hi', "the column examples build on PostgreSQL");
            $dbh->rollback;
        }

        # :temp fill and row_class
        my $bob = $orm->insert(users => {name => 'Pop'});
        $orm->insert(posts => {user_id => $bob->field('id'), title => 'Hot', views => 500});
        {
            use DBIx::QuickORM::DSL ':temp';

            my $copy = $orm->temp_table(sub {
                column 'title' => {db_type => 'text'};
                column 'id'    => {db_type => 'integer'};
                fill $orm->handle('posts')->fields(['id', 'title']);
            });

            my $popular = $orm->temp_table(sub {
                column 'post_id' => {db_type => 'integer'};    # gets the posts' id
                column 'title'   => {db_type => 'text'};
                fill \['SELECT id, title FROM posts WHERE views > ?', 100];
                row_class undef;    # rows come back as hashrefs
            });

            no DBIx::QuickORM::DSL;

            my %want = map { ($_->field('id') => $_->field('title')) } $orm->handle('posts')->all;
            is({map { ($_->field('id') => $_->field('title')) } $copy->handle->all}, \%want, "fill from a handle matches columns by name");
            my $hot = $dbh->selectall_arrayref('SELECT id AS post_id, title FROM posts WHERE views > 100 ORDER BY id', {Slice => {}});
            is([sort { $a->{post_id} <=> $b->{post_id} } $popular->handle->all], $hot, "fill from a SELECT matches by position, rows as hashrefs");
            ok((grep { $_->{title} eq 'Hot' } @$hot), "the hot post among them");
        }
    }

};
};

# Runs at compile time, so its blocks have run before the tests above use it.
BEGIN {

    package My::App::Reports;
    use DBIx::QuickORM::DSL qw/:table :schema/;

    table { name 'reports' };
    schema {
        column 'id' => sub { db_type 'integer'; primary_key }
    };

    use DBIx::QuickORM::DSL ':temp';

    sub ranked {
        my ($self, $orm) = @_;
        return $orm->temp_table(sub { column 'rank' => {db_type => 'integer'} });
    }

    no DBIx::QuickORM::DSL;
}

done_testing;
