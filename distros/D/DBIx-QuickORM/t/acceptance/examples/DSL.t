# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/DSL.pm. Whenever an example
# there changes, change its copy here to match: t/acceptance/Examples.t fails while any example has
# no copy in an example test.
use Test2::V0;

use lib 't/lib';

use File::Path qw/make_path/;
use File::Temp qw/tempdir/;

# The modules the examples name as files, written where Perl finds them, since an ORM class finds its
# table classes on disk.
my $LIB;

BEGIN {
    $LIB = tempdir(CLEANUP => 1);
    my %modules = (
        # SYNOPSIS
        'My/ORM.pm' => <<'PERL',
package My::ORM;
use DBIx::QuickORM::DSL ':orm';

orm {
    retain_cache 1;

    table users => sub {
        omit 'prefs';
    };
};

1;
PERL
        # SYNOPSIS
        'My/ORM/Posts.pm' => <<'PERL',
package My::ORM::Posts;
use DBIx::QuickORM::DSL qw/:table :row/;

table posts => sub {
    default_fields qw/title status/;
};

row { parent };

sub is_draft { $_[0]->field('status') eq 'draft' }

1;
PERL
        # row
        'My/ORM/Row.pm' => <<'PERL',
package My::ORM::Row;
use DBIx::QuickORM::DSL ':row';

row { parent };

sub label { my $row = shift; $row->table . ' #' . $row->field('id') }

1;
PERL
        # enum
        'My/ORM/Enums.pm' => <<'PERL',
package My::ORM::Enums;
use DBIx::QuickORM::DSL 'enum';

enum mood => [qw/happy sad/];                    # for My::ORM
enum 'My::Shop', size => [qw/small large/];      # for My::Shop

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

use DBIx::QuickORM::Test::Examples;
use DBIx::QuickORM::DSL();

use My::ORM;
use My::ORM::Row;
use My::ORM::Enums;

my $DSL = 'DBIx::QuickORM::DSL';

# The fields a fetched row holds.
sub loaded { [sort keys %{$_[0]->row_data}] }

# A type for append_autotype.
package My::Type::Email {
    use Role::Tiny::With qw/with/;
    with 'DBIx::QuickORM::Role::Type';

    sub db_type_map                     { {patterns => [qr/^email\z/]} }
    sub inflate                         { $_[1] }
    sub deflate                         { lc $_[1] }
    sub canonical_key_value             { lc $_[1] }
    sub is_inflated                     { 1 }
    sub inflated_is_immutable_for_cache { 1 }
}

package My::Role::Audit {
    use Role::Tiny;
    sub audited { 1 }
}

## no critic
{

    # EXPORTS: renaming
    package My::Ex::Rename;
    use DBIx::QuickORM::DSL qw/:table :row/, type => {-as => 'col_type'};

    table users => sub { col_type prefs => undef };

    # EXPORTS: no DBIx::QuickORM::DSL
    package My::ORM::Users;
    use DBIx::QuickORM::DSL qw/:table :row/;

    table 'users';
    row { parent };

    no DBIx::QuickORM::DSL;

    sub type { $_[0]->field('name') }    # a row method named like a keyword

    1;

    package My::Ex::NoKw;
    use DBIx::QuickORM::DSL ':orm';
    orm { tables ['My::ORM::Users'] };

    # orm
    package My::Ex::Orm;
    use DBIx::QuickORM::DSL ':orm';

    orm {
        retain_cache 1;
        table 'users';
    };

    # row_class
    package My::Ex::RowClass;
    use DBIx::QuickORM::DSL ':orm';

    orm {
        row_class 'My::ORM::Row';                  # every table
        table posts => sub { row_class undef };    # posts as hashrefs
    };

    # autotype
    package My::Ex::Autotype;
    use DBIx::QuickORM::DSL ':orm';

    orm { autotype 'JSON' };    # users.created stays a string

    package My::Ex::NoAutotype;
    use DBIx::QuickORM::DSL ':orm';

    orm { autotype };           # no automatic types

    # append_autotype
    package My::Ex::Append;
    use DBIx::QuickORM::DSL ':orm';

    orm { append_autotype '+My::Type::Email' };    # the default types, then this one

    # auto_omit
    package My::Ex::AutoOmit;
    use DBIx::QuickORM::DSL ':orm';

    orm {
        auto_omit types => ['DateTime'],    # users.created
            db_types    => ['jsonb'];       # users.prefs
    };

    # retain_cache
    package My::Ex::Retain;
    use DBIx::QuickORM::DSL ':orm';

    orm { retain_cache 1 };

    # read_back
    package My::Ex::Writes;
    use DBIx::QuickORM::DSL ':orm';

    orm {
        read_back 'full';    # every table

        table posts => sub { read_back 'txn' };    # posts only
    };

    # column_types
    package My::Ex::ColumnTypes;
    use DBIx::QuickORM::DSL ':orm';

    orm {
        column_types indexed_text => {any_mysql => 'varchar(191)'},    # MySQL and MariaDB only
            decimal               => 'numeric(20,6)';                  # every database
    };

    # tables
    package My::Ex::Tables;
    use DBIx::QuickORM::DSL ':orm';

    orm { tables 'My::ORM' };    # the table classes of another ORM class

    package My::Ex::TableList;
    use DBIx::QuickORM::DSL ':orm';

    orm { tables ['My::ORM::Posts'] };    # only this class

    # override
    package My::Ex::Override;
    use DBIx::QuickORM::DSL ':orm';

    orm {
        override(
            time_zone  => 'America/New_York',
            ping_after => 300,
        );
    };

    # Not an example of the POD: note 1 of override.
    package My::Ex::OverrideWins;
    use DBIx::QuickORM::DSL ':orm';

    orm {
        override(retain_cache => 0, types => {users => {prefs => undef}});
        retain_cache 1;
    };

    # table, default_fields
    package My::Ex::Table;
    use DBIx::QuickORM::DSL ':orm';

    orm {
        table 'users';
        table posts => sub { default_fields qw/title status/ };
    };

    # omit
    package My::Ex::Omit;
    use DBIx::QuickORM::DSL ':orm';

    orm {
        table users => sub { omit 'prefs' };
    };

    package My::Ex::OmitNone;
    use DBIx::QuickORM::DSL ':orm';

    orm {
        auto_omit types => ['DateTime'];
        table users => sub { omit };    # every field
    };

    # type
    package My::Ex::Type;
    use DBIx::QuickORM::DSL ':orm';

    orm {
        table users => sub {
            type created => undef;    # a string, not a DateTime
            type prefs   => 'JSON';
        };
    };

    package My::Ex::TypeColumn;
    use DBIx::QuickORM::DSL ':orm';

    orm {
        table things => schema {
            column prefs => sub { type 'JSON' };    # jsonb on PostgreSQL
        };
    };

    # fk
    package My::Ex::Fk;
    use DBIx::QuickORM::DSL ':orm';

    orm {
        table comments => sub { fk users => {user_id => 'id'} };
    };

    # pk
    package My::Ex::Pk;
    use DBIx::QuickORM::DSL ':orm';

    orm {
        view popular_posts => sub { pk 'id' };
    };

    # elective
    package My::Ex::Elective;
    use DBIx::QuickORM::DSL ':orm';

    orm {
        table audit_log => sub { elective };
    };

    # view
    package My::ORM::PopularPosts;
    use DBIx::QuickORM::DSL ':view';

    view popular_posts => sub { pk 'id' };

    1;

    package My::Ex::View;
    use DBIx::QuickORM::DSL ':orm';
    orm { tables ['My::ORM::PopularPosts'] };

    # with_role
    package My::RawRow;
    use Object::HashBase qw{<orm <table row_data <qorm_table};
    use DBIx::QuickORM::DSL ':row';

    row {
        with_role;                      # DBIx::QuickORM::Role::Row
        with_role 'My::Role::Audit';    # a Role::Tiny role of your own
    };

    1;

    # accessors
    package My::Row::Posts;
    use DBIx::QuickORM::DSL ':row';

    row { parent; accessors };

    sub qorm_single_table { 'posts' }

    1;

    # field_accessors, fk_accessors
    package My::Row::Post;
    use DBIx::QuickORM::DSL ':row';

    row {
        parent;
        field_accessors 'title', {user_id => 'author_key'};
        fk_accessors             {user_id => 'author'};
    };

    sub qorm_single_table { 'posts' }

    1;

    # parent
    package My::Ex::Parent;
    use DBIx::QuickORM::DSL ':row';

    row { parent 'My::ORM::Row' };

    # schema
    package My::Ex::Schema;
    use DBIx::QuickORM::DSL ':orm';

    orm {
        table users => sub {
            omit 'prefs';
            schema {
                my $t = shift;    # a DBIx::QuickORM::SchemaBuilder::Table
                column id    => sub { db_type 'integer'; primary_key; identity };
                column prefs => sub { type 'JSON' };
                $t->add_column(name => {db_type => 'text', not_null => 1});
            };
        };
    };

    # schema_sql
    package My::Ex::SchemaSQL;
    use DBIx::QuickORM::DSL ':orm';

    orm {
        table users => schema {
            column id => sub { db_type 'integer'; primary_key }
        };

        table audit_log => sub {
            elective;
            schema_sql postgresql => q{
                    CREATE TABLE audit_log (
                        logged_at timestamptz NOT NULL,
                        user_id   integer     REFERENCES users (id),
                        action    text        NOT NULL
                    )
                },
                depends => ['users'];
            schema_sql any => undef;    # no audit_log elsewhere
        };
    };

    # setting, extension, schema_header, schema_footer
    package My::Ex::Around;
    use DBIx::QuickORM::DSL ':orm';

    orm {
        schema {
            setting client_min_messages => 'warning';
            extension 'citext';
            schema_header postgresql => 'CREATE SCHEMA IF NOT EXISTS archive';
            schema_footer postgresql => q{COMMENT ON TABLE users IS 'People who sign in'};
        };
    };

    # view_sql
    package My::Ex::ViewSQL;
    use DBIx::QuickORM::DSL ':orm';

    orm {
        table posts => schema {
            column id    => sub { db_type 'integer'; primary_key };
            column title => sub { db_type 'text' };
            column views => sub { db_type 'integer' };
        };
        table users => schema {
            column id   => sub { db_type 'integer'; primary_key };
            column name => sub { db_type 'text' };
        };

        view popular_posts => sub {
            pk 'id';
            schema {
                view_sql
                    any     => 'SELECT id, title, views FROM posts WHERE views >= 100',
                    depends => ['posts'];
            };
        };

        view shouted => schema {
            view_sql any => sub {
                my $orm = shift;
                $orm->handle('users')->fields({id => 'id', shout => \'upper(name)'});
                },
                depends => ['users'],
                columns => {shout => 'text'};    # a computed column's type
        };
    };

    # identity, its own ORM since the example names its tables users and jobs
    package My::Ex::Identity;
    use DBIx::QuickORM::DSL ':orm';

    orm {
        table users => schema {
            column id => sub { db_type 'integer'; primary_key; identity };
        };

        # a number beside a UUID key, and the hash form, choosing per database
        table jobs => schema {
            column id   => sub { type 'UUID';      primary_key };
            column run  => sub { db_type 'bigint'; unique; identity };
            column step => sub { db_type 'bigint'; unique; identity {duckdb => 0, any => 1} };
        };
    };

    # The column and constraint keywords, a table each.
    package My::Ex::Columns;
    use DBIx::QuickORM::DSL ':orm';

    orm {
        # column
        table t_column => schema {
            column id    => sub { db_type 'integer'; primary_key; identity };
            column email => {db_type => 'varchar(255)', unique => 1};
            column note  => \'text COLLATE "C" NOT NULL';
        };

        # db_type, not_null, default, generated, collate
        table t_types => schema {
            column title => sub { db_type {any_mysql => 'varchar(200)', any => 'text'} };
            column name  => sub { db_type 'text'; not_null };

            column views   => sub { db_type 'integer'; default 0 };
            column created => sub { type 'DateTime';   default \'CURRENT_TIMESTAMP' };

            column slug => sub { db_type 'text'; generated \'lower(title)' };
            column code => sub { db_type 'text'; collate 'C' };
        };

        # identity, references
        table t_refs => schema {
            column id => sub { db_type 'integer'; primary_key; identity };
            column user_id => sub { db_type 'integer'; references 'users', 'id', {on_delete => 'cascade'} };
        };

        # indexed
        table t_indexed => schema {
            column title => sub { db_type 'text'; indexed };
            column code  => sub { db_type 'text'; indexed {postgresql => {using => 'hash'}, sqlite => undef} };
        };

        # primary_key, in a column
        table users => schema {
            column id => sub { db_type 'integer'; primary_key };
        };

        # primary_key, the table's
        table post_tags => schema {
            column post_id => {db_type => 'integer', references => ['posts', 'id']};
            column tag     => {db_type => 'varchar(50)'};

            primary_key ['post_id', 'tag'];
        };

        # unique, check, add_index
        table posts => schema {
            column id      => sub { db_type 'integer'; primary_key };
            column user_id => sub { db_type 'integer' };
            column title   => sub { db_type 'text' };

            column email => sub { db_type 'varchar(255)'; unique };
            unique ['user_id', 'title'] => {name => 'one_title_per_user'};

            column views => sub { db_type 'integer'; check \'views >= 0' };
            check \"title <> ''" => {name => 'title_given'};

            add_index ['user_id', 'title'] => {name => 'posts_user_title', unique => 1};
        };

        # foreign_key
        table tag_votes => schema {
            column post_id => sub { db_type 'integer' };
            column tag     => sub { db_type 'varchar(50)' };

            foreign_key ['post_id', 'tag'] => {table => 'post_tags', on_delete => 'cascade'};
        };
    };

    # table_options
    package My::Ex::Options;
    use DBIx::QuickORM::DSL ':orm';

    orm {
        table posts => schema {
            column id    => sub { db_type 'integer'; primary_key };
            column title => sub { db_type 'text';    not_null };
            table_options any_mysql => 'ROW_FORMAT=COMPRESSED';    # nothing elsewhere
        };
    };

    # enum
    package My::Ex::Enum;
    use DBIx::QuickORM::DSL ':orm';

    orm {
        enum post_status => [qw/draft published/];

        table posts => schema {
            column status   => sub { enum 'post_status'; not_null; default 'draft' };
            column priority => sub { enum [qw/low high/] };                             # this column's own
        };
    };

    package My::Ex::EnumNS;
    use DBIx::QuickORM::DSL ':orm';

    orm {
        table sizes => schema {
            column size => sub { enum 'My::Shop', 'size' };
        };
    };

    # :temp
    package My::Ex::Temp;

    sub titles {
        my ($orm) = @_;

        use DBIx::QuickORM::DSL ':temp';

        my $titles = $orm->temp_table(sub {
            column id    => sub { db_type 'integer'; primary_key };
            column title => {db_type => 'text', not_null => 1};
            $orm->handle('posts')->fields(['id', 'title']);    # fills the table
        });

        no DBIx::QuickORM::DSL;

        return $titles;
    }

    # fill
    sub popular {
        my ($orm) = @_;
        use DBIx::QuickORM::DSL ':temp';

        my $popular = $orm->temp_table(sub {
            column post_id => {db_type => 'integer'};
            column title   => {db_type => 'text'};
            fill \['SELECT id, title FROM posts WHERE views > ?', 100];
        });

        no DBIx::QuickORM::DSL;
        return $popular;
    }

    # ATTRIBUTES AND METHODS
    package My::Blog;
    use DBIx::QuickORM::DSL ':orm';

    orm {
        retain_cache 1;
        enum post_status => [qw/draft published/];
        schema { extension 'citext' };

        table users => sub { omit 'prefs' };
        table posts => schema {
            column id     => sub { db_type 'integer'; primary_key };
            column status => sub { enum 'post_status' };
        };
    };
}
## use critic

# EXPORTS: the use lines, each in a package of its own
{
    my $uses = <<'EOT';
use DBIx::QuickORM::DSL ':orm';              # an ORM class
use DBIx::QuickORM::DSL qw/:table :row/;     # a table class that is its own row class
use DBIx::QuickORM::DSL ':view';             # a view class
use DBIx::QuickORM::DSL ':row';              # a row class
use DBIx::QuickORM::DSL 'enum';              # one keyword
EOT
    my $n = 0;
    for my $line (split /\n/, $uses) {
        $n++;
        ok(eval "package My::Ex::Use$n;\n$line\n1", "$line") or diag($@);
    }
    ok(My::Ex::Use1->can('orm'),                                 ":orm imports orm");
    ok(My::Ex::Use2->can('table') && My::Ex::Use2->can('row'),   ":table and :row");
    ok(My::Ex::Use3->can('view'),                                ":view imports view");
    ok(My::Ex::Use5->can('enum') && !My::Ex::Use5->can('table'), "a keyword alone");
}

is($DSL->table_spec('My::Ex::Rename')->{types}, {prefs => undef}, "a renamed keyword works under its new name");
ok(!My::Ex::Rename->can('type'), "and only under it");

# enum: outside any block
is([$DSL->enum_values('My::ORM', 'mood',                                    'mood')], ['mood', ['happy', 'sad']],   "the enum belongs to My::ORM");
is([$DSL->enum_values(undef,     {namespace => 'My::Shop', name => 'size'}, 'size')], ['size', ['small', 'large']], "the one given its namespace to My::Shop");

# ATTRIBUTES AND METHODS: the introspection class methods
{
    my $spec = DBIx::QuickORM::DSL->orm_spec('My::Blog');    # {retain_cache => 1}
    is($spec, {retain_cache => 1}, "orm_spec");
}
{
    my $spec = DBIx::QuickORM::DSL->table_spec('My::Blog/users');    # {kind => 'table', name => 'users', omit => ['prefs']}
    is($spec, {kind => 'table', name => 'users', omit => ['prefs']}, "table_spec");
}
{
    my @ids = DBIx::QuickORM::DSL->orm_tables('My::Blog');           # ('My::Blog/users', 'My::Blog/posts')
    is(\@ids, ['My::Blog/users', 'My::Blog/posts'], "orm_tables");
}
{
    my $spec = DBIx::QuickORM::DSL->orm_schema('My::Blog');
    # {settings => [], extensions => ['citext'], header => [], footer => []}
    is($spec, {settings => [], extensions => ['citext'], header => [], footer => []}, "orm_schema");
}
{
    my $schema = DBIx::QuickORM::DSL->table_schema('My::Blog/posts');
    # {name => 'posts', spec => {columns => [{name => 'id', db_type => 'integer', primary_key => 1}, ...], pk => ['id'], ...}}

    my $none = DBIx::QuickORM::DSL->table_schema('My::Blog/users');    # undef

    is($schema->{name},                 'posts',                                                "table_schema");
    is($schema->{spec}->{columns}->[0], {name => 'id', db_type => 'integer', primary_key => 1}, "its first column");
    is($schema->{spec}->{pk},           ['id'],                                                 "its primary key");
    is($none,                           undef,                                                  "a table with no schema");
}
{
    my ($name, $values) = DBIx::QuickORM::DSL->enum_values('My::Blog', 'post_status', "The column 'status'");
    # ('post_status', ['draft', 'published'])
    is([$name, $values], ['post_status', ['draft', 'published']], "enum_values");

    my ($none, $own) = DBIx::QuickORM::DSL->enum_values(undef, [qw/low high/], "The column 'priority'");
    # (undef, ['low', 'high'])
    is([$none, $own], [undef, ['low', 'high']], "a one-off enum");
}

ok(My::RawRow->does('DBIx::QuickORM::Role::Row'), "with_role applies the row role");
ok(My::RawRow->can('audited'),                    "and the role given");
ok(My::Ex::Parent->isa('My::ORM::Row'),           "parent adds the class to \@ISA");

# The schema building examples, offline.
{
    my $sql = My::Ex::TypeColumn->build_sql(dialect => 'postgresql');
    like($sql, qr/"prefs" jsonb/, "a column's type gives jsonb on PostgreSQL");

    $sql = My::Ex::Schema->build_sql(dialect => 'postgresql');
    like($sql, qr/"id" integer GENERATED BY DEFAULT AS IDENTITY/, "the schema keywords");
    like($sql, qr/"name" text NOT NULL/,                          "and the builder's methods mix");

    $sql = My::Ex::SchemaSQL->build_sql(dialect => 'postgresql');
    like($sql, qr/CREATE TABLE audit_log/, "schema_sql builds the table on PostgreSQL");
    $sql = My::Ex::SchemaSQL->build_sql(dialect => 'sqlite');
    unlike($sql, qr/audit_log/, "and not elsewhere");

    my @sql = My::Ex::Around->build_sql(dialect => 'postgresql');
    is(
        \@sql,
        [
            q{SET client_min_messages = 'warning'},
            q{CREATE EXTENSION IF NOT EXISTS "citext"},
            q{CREATE SCHEMA IF NOT EXISTS archive},
            q{COMMENT ON TABLE users IS 'People who sign in'},
        ],
        "the orm block's schema: settings, extensions, header, footer",
    );

    @sql = My::Ex::ViewSQL->build_sql(dialect => 'postgresql');
    like($sql[-2], qr/^CREATE VIEW "popular_posts" AS SELECT id, title, views FROM posts WHERE views >= 100/, "a view from SQL");
    like($sql[-1], qr/^CREATE VIEW "shouted" AS SELECT "id" AS "id", upper\(name\) AS "shout" FROM "users"/,  "a view from a handle");

    $sql = My::Ex::Columns->build_sql(dialect => 'postgresql');
    like($sql, qr/"email" varchar\(255\) UNIQUE/,                                                                  "column options as a hashref");
    like($sql, qr/"note" text COLLATE "C" NOT NULL/,                                                               "column as SQL");
    like($sql, qr/"views" integer DEFAULT '0'/,                                                                    "a plain default is quoted");
    like($sql, qr/"created" timestamptz DEFAULT CURRENT_TIMESTAMP/,                                                "a reference is SQL");
    like($sql, qr/"slug" text GENERATED ALWAYS AS \(lower\(title\)\) STORED/,                                      "generated");
    like($sql, qr/"code" text COLLATE "C"/,                                                                        "collate");
    like($sql, qr/FOREIGN KEY \("user_id"\) REFERENCES "users" \("id"\) ON DELETE CASCADE/,                        "references");
    like($sql, qr/CREATE INDEX "t_indexed_code_idx" ON "t_indexed" USING hash/,                                    "indexed per dialect");
    like($sql, qr/PRIMARY KEY \("post_id", "tag"\)/,                                                               "the table's primary key");
    like($sql, qr/CONSTRAINT "one_title_per_user" UNIQUE \("user_id", "title"\)/,                                  "a unique constraint");
    like($sql, qr/CONSTRAINT "title_given" CHECK \(title <> ''\)/,                                                 "a table check");
    like($sql, qr/CREATE UNIQUE INDEX "posts_user_title" ON "posts" \("user_id", "title"\)/,                       "an index");
    like($sql, qr/FOREIGN KEY \("post_id", "tag"\) REFERENCES "post_tags" \("post_id", "tag"\) ON DELETE CASCADE/, "a foreign key");

    $sql = My::Ex::Columns->build_sql(dialect => 'mysql');
    like($sql, qr/`title` varchar\(200\)/, "db_type per dialect");

    like(scalar(My::Ex::Identity->build_sql(dialect => 'postgresql')), qr/"step" bigint GENERATED BY DEFAULT AS IDENTITY UNIQUE/, "identity per dialect");
    unlike(scalar(My::Ex::Identity->build_sql(dialect => 'duckdb')), qr/"step"[^,]*nextval/, "none on DuckDB");
    like(scalar(My::Ex::Identity->build_sql(dialect => 'sqlite')), qr/CREATE TRIGGER `jobs_run_identity_5010ba2d`/, "SQLite numbers the non-key column with a trigger");

    like(scalar(My::Ex::Options->build_sql(dialect => 'mariadb')),    qr/PRIMARY KEY \(`id`\)\) ROW_FORMAT=COMPRESSED;/, "table_options on its dialect");
    like(scalar(My::Ex::Options->build_sql(dialect => 'postgresql')), qr/PRIMARY KEY \("id"\)\);/,                       "and nothing elsewhere");

    like(My::Ex::EnumNS->build_sql(dialect => 'postgresql'), qr/"size" +"size"/, "another ORM class's enum");

    $sql = My::Ex::Enum->build_sql(dialect => 'postgresql');
    like($sql, qr/CREATE TYPE "post_status" AS ENUM \('draft', 'published'\)/, "a named enum");
    like($sql, qr/"status" +"post_status" +DEFAULT 'draft' +NOT NULL/,         "used by a column");
}

do_for_pg {
    my ($db) = @_;
    $db->connect->do($SCHEMA);
    my ($dsn, $user, $pass) = ($db->connect_string, $db->username, $db->password);

    # SYNOPSIS
    {
        my $orm = My::ORM->new(
            credentials => {
                dsn  => $dsn,
                user => $user,
                pass => $pass,
            },
        );

        my $user = $orm->insert(users => {name    => 'Bob'});
        my $post = $orm->insert(posts => {user_id => $user->field('id'), title => 'Hi'});

        my $draft = $post->is_draft;    # true

        ok($draft,             "a method of the table's row class");
        ok($orm->retain_cache, "the orm block's keywords apply");
        is(loaded($orm->handle('users')->first), [sort qw/id uuid name email created/], "and the inline table's omit");
    }

    # accessors
    {
        my %credentials = (dsn => $dsn, user => $user, pass => $pass);
        my $setup       = DBIx::QuickORM->new(dbh => $db->connect);
        $setup->insert(posts => {user_id => $setup->insert(users => {name => 'Al'})->field('id'), title => 'Acc'});

        my $orm = DBIx::QuickORM->new(
            credentials => \%credentials,
            row_classes => {posts => 'My::Row::Posts'},
        );

        my $title = $orm->handle('posts')->one->title;    # field('title')

        ok(defined($title), "accessors gives the row class a method per field");

        my $listed = DBIx::QuickORM->new(dbh => $db->connect, row_classes => {posts => 'My::Row::Post'})->handle('posts')->one;
        is([map { My::Row::Post->can($_) ? 1 : 0 } qw/title author_key user author user_id/], [1, 1, 0, 1, 0], "field_accessors and fk_accessors");
        ok(defined($listed->author), "a listed foreign key accessor");
    }

    my $dbh = $db->connect;

    my $named = My::Ex::NoKw->new(dbh => $dbh)->insert(users => {name => 'Kim'});
    is($named->type, 'Kim', "a row method named like a keyword");

    ok(My::Ex::Orm->new(dbh => $dbh)->retain_cache, "orm");

    {
        my $orm = My::Ex::RowClass->new(dbh => $dbh);
        isa_ok($orm->insert(users => {name => 'Row'}), ['My::ORM::Row'], "row_class for every table");
        is(ref($orm->handle('posts')->insert({user_id => $named->field('id'), title => 'X'})), 'HASH', "and undef for one");
    }

    ok(!ref(My::Ex::Autotype->new(dbh => $dbh)->handle('users')->first->field('created')),   "autotype: created stays a string");
    ok(!ref(My::Ex::NoAutotype->new(dbh => $dbh)->handle('users')->first->field('created')), "no autotype");
    is(My::Ex::Append->new(dbh => $dbh)->append_autotype,                  ['+My::Type::Email'],                           "append_autotype");
    is(My::Ex::AutoOmit->new(dbh => $dbh)->auto_omit,                      {types => ['DateTime'], db_types => ['jsonb']}, "auto_omit");
    is(loaded(My::Ex::AutoOmit->new(dbh => $dbh)->handle('users')->first), [sort qw/id uuid name email/],                  "auto_omit leaves out created and prefs");
    ok(My::Ex::Retain->new(dbh => $dbh)->retain_cache, "retain_cache");
    my $writes = My::Ex::Writes->new(dbh => $dbh);
    is([$writes->read_back, $writes->db_map->table_ref('posts')->{read_back}], ['full', 'txn'],                                                             "read_back");
    is(My::Ex::ColumnTypes->new(dbh => $dbh)->column_types,                    {indexed_text => {any_mysql => 'varchar(191)'}, decimal => 'numeric(20,6)'}, "column_types");

    isa_ok(My::Ex::Tables->new(dbh => $dbh)->handle('posts')->first,    ['My::ORM::Posts'], "tables: a namespace");
    isa_ok(My::Ex::TableList->new(dbh => $dbh)->handle('posts')->first, ['My::ORM::Posts'], "tables: a list");

    {
        my $orm = My::Ex::Override->new(connect => sub { $db->connect });
        is([$orm->time_zone, $orm->ping_after], ['America/New_York', 300], "override gives other arguments");
    }

    {
        my $orm = My::Ex::OverrideWins->new(dbh => $dbh);
        ok(!$orm->retain_cache,                                      "override beats the keyword, even when the keyword comes later");
        ok(!ref($orm->handle('users')->first->field('prefs') // ''), "override takes the types");
    }

    is(loaded(My::Ex::Table->new(dbh => $dbh)->handle('posts')->first),    [sort qw/id title status/],                  "table: default_fields");
    is(loaded(My::Ex::Omit->new(dbh => $dbh)->handle('users')->first),     [sort qw/id uuid name email created/],       "omit");
    is(loaded(My::Ex::OmitNone->new(dbh => $dbh)->handle('users')->first), [sort qw/id uuid name email prefs created/], "a bare omit selects every field");

    ok(!ref(My::Ex::Type->new(dbh => $dbh)->handle('users')->first->field('created')), "type: created is a string");

    ok(My::Ex::Elective->new(dbh => $dbh), "elective: new works without the table");
};

do_for_pg {
    my ($db) = @_;
    $db->connect->do($EXTENDED_SCHEMA);
    my $dbh = $db->connect;

    is(My::Ex::Fk->new(dbh => $dbh)->db_map->table_ref('comments')->{fk}->{users}, [{user_id => 'id'}], "fk adds a key");
    is(My::Ex::Pk->new(dbh => $dbh)->db_map->pk('popular_posts'),                  ['id'],              "pk gives a view's key");
    is(My::Ex::View->new(dbh => $dbh)->db_map->pk('popular_posts'), ['id'], "a view class");
};

do_for_pg {
    my ($db) = @_;
    $db->connect->do($SCHEMA);
    my $orm  = DBIx::QuickORM->new(dbh => $db->connect, row_class => undef);
    my $user = $orm->insert(users => {name => 'Ann'});
    $orm->insert(posts => {user_id => $user->{id}, title => 'Big', views => 500});
    $orm->insert(posts => {user_id => $user->{id}, title => 'Small'});

    my $titles = My::Ex::Temp::titles($orm);
    is([sort map { $_->{title} } $titles->handle->all], ['Big', 'Small'], ":temp: the callback's handle fills the table");

    my $popular = My::Ex::Temp::popular($orm);
    is([map { $_->{title} } $popular->handle->all], ['Big'], "fill from a SELECT");
};

done_testing;
