# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Manual/DocSchema.pm. Whenever an
# example there changes, change its copy here to match: t/acceptance/Examples.t fails while any
# example has no copy in an example test. Its PostgreSQL result is $SCHEMA in DBIx::QuickORM::Test::Examples.
use Test2::V0;

use lib 't/lib';

use DBI;
use DBIx::QuickORM::Test::Examples;

# DIALECT AGNOSTIC SCHEMA: documentation only, it runs nowhere.
my $agnostic = <<'EOT';
CREATE TYPE post_status AS ENUM ('draft', 'published');

CREATE TABLE users (
    id         INTEGER         GENERATED,

    uuid       UUID                                                     UNIQUE,
    name       TEXT                                         NOT NULL,
    email      VARCHAR(255)                                             UNIQUE,
    prefs      JSON,
    created    TIMESTAMP       DEFAULT CURRENT_TIMESTAMP    NOT NULL,

    PRIMARY KEY (id)
);

CREATE TABLE posts (
    id         INTEGER        GENERATED,

    user_id    INTEGER                           NOT NULL,
    title      TEXT                              NOT NULL,
    status     post_status    DEFAULT 'draft'    NOT NULL,
    views      INTEGER        DEFAULT 0          NOT NULL,

    PRIMARY KEY (id),
    FOREIGN KEY (user_id) REFERENCES users (id)
);

CREATE INDEX posts_user_id_idx ON posts (user_id);
EOT

# HOW TO DEFINE THE SCHEMA IN CODE
my $code = <<'EOT';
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
        column created => sub { type 'DateTime';        not_null;    default \'CURRENT_TIMESTAMP' };
    };

    table posts => schema {
        column id      => {db_type => 'integer',  primary_key => 1, identity => 1};
        column user_id => {db_type => 'integer',  not_null => 1,    references => ['users', 'id'], indexed => 1};
        column title   => {db_type => 'text',     not_null => 1};
        column status  => {enum => 'post_status', not_null => 1,    default => 'draft'};
        column views   => {db_type => 'integer',  not_null => 1,    default => 0};
    };
};

1;
EOT
eval $code or die $@;

my %generated = (
    sqlite => <<'EOT',
CREATE TABLE "users" (
    "id"         integer         PRIMARY KEY,

    "uuid"       uuid                                                     UNIQUE,
    "name"       text                                         NOT NULL,
    "email"      varchar(255)                                             UNIQUE,
    "prefs"      json,
    "created"    datetime        DEFAULT CURRENT_TIMESTAMP    NOT NULL
);

CREATE TABLE "posts" (
    "id"         integer    PRIMARY KEY,

    "user_id"    integer                       NOT NULL,
    "title"      text                          NOT NULL,
    "status"     text       DEFAULT 'draft'    NOT NULL,
    "views"      integer    DEFAULT '0'        NOT NULL,

    CHECK ("status" IN ('draft', 'published')),
    FOREIGN KEY ("user_id") REFERENCES "users" ("id")
);
CREATE INDEX "posts_user_id_idx" ON "posts" ("user_id");
EOT
    postgresql => $SCHEMA,
    mariadb    => <<'EOT',
CREATE TABLE `users` (
    `id`         integer         AUTO_INCREMENT,

    `uuid`       uuid                                                        UNIQUE,
    `name`       text                                            NOT NULL,
    `email`      varchar(255)                                                UNIQUE,
    `prefs`      json,
    `created`    datetime(6)     DEFAULT CURRENT_TIMESTAMP(6)    NOT NULL,

    PRIMARY KEY (`id`)
);

CREATE TABLE `posts` (
    `id`         integer                       AUTO_INCREMENT,

    `user_id`    integer                                          NOT NULL,
    `title`      text                                             NOT NULL,
    `status`     ENUM('draft', 'published')    DEFAULT 'draft'    NOT NULL,
    `views`      integer                       DEFAULT '0'        NOT NULL,

    PRIMARY KEY (`id`),
    FOREIGN KEY (`user_id`) REFERENCES `users` (`id`),
    INDEX `posts_user_id_idx` (`user_id`)
);
EOT
    mysql => <<'EOT',
CREATE TABLE `users` (
    `id`         integer         AUTO_INCREMENT,

    `uuid`       binary(16)                                                  UNIQUE,
    `name`       text                                            NOT NULL,
    `email`      varchar(255)                                                UNIQUE,
    `prefs`      json,
    `created`    datetime(6)     DEFAULT CURRENT_TIMESTAMP(6)    NOT NULL,

    PRIMARY KEY (`id`)
);

CREATE TABLE `posts` (
    `id`         integer                       AUTO_INCREMENT,

    `user_id`    integer                                          NOT NULL,
    `title`      text                                             NOT NULL,
    `status`     ENUM('draft', 'published')    DEFAULT 'draft'    NOT NULL,
    `views`      integer                       DEFAULT '0'        NOT NULL,

    PRIMARY KEY (`id`),
    FOREIGN KEY (`user_id`) REFERENCES `users` (`id`),
    INDEX `posts_user_id_idx` (`user_id`)
);
EOT
    duckdb => <<'EOT',
CREATE TYPE "post_status" AS ENUM ('draft', 'published');

CREATE SEQUENCE "users_id_seq_7661134f";

CREATE TABLE "users" (
    "id"         integer         DEFAULT nextval('users_id_seq_7661134f'),

    "uuid"       uuid                                                     UNIQUE,
    "name"       text                                         NOT NULL,
    "email"      varchar(255)                                             UNIQUE,
    "prefs"      json,
    "created"    timestamptz     DEFAULT CURRENT_TIMESTAMP    NOT NULL,

    PRIMARY KEY ("id")
);

CREATE SEQUENCE "posts_id_seq_1736864e";

CREATE TABLE "posts" (
    "id"         integer          DEFAULT nextval('posts_id_seq_1736864e'),

    "user_id"    integer                             NOT NULL,
    "title"      text                                NOT NULL,
    "status"     "post_status"    DEFAULT 'draft'    NOT NULL,
    "views"      integer          DEFAULT '0'        NOT NULL,

    PRIMARY KEY ("id"),
    FOREIGN KEY ("user_id") REFERENCES "users" ("id")
);
CREATE INDEX "posts_user_id_idx" ON "posts" ("user_id");
EOT
);

# The SQL the documentation shows is exactly what build_sql() gives.
for my $dialect (sort keys %generated) {
    is(My::ORM->build_sql(dialect => $dialect, pretty => 1), $generated{$dialect}, "GENERATED RESULT for $dialect");
}

# And it creates the schema on the databases that need no server.
for my $case (['sqlite', 'dbi:SQLite::memory:', 'DBD::SQLite'], ['duckdb', 'dbi:DuckDB:dbname=:memory:', 'DBD::DuckDB']) {
    my ($dialect, $dsn, $driver) = @$case;
    next unless eval "require $driver; 1";
    my $dbh = DBI->connect($dsn, '', '', {RaiseError => 1, PrintError => 0});
    ok(lives { $dbh->do($_) for My::ORM->build_sql(dialect => $dialect) }, "The $dialect SQL creates the schema") or diag($@);
}

do_for_pg {
    my ($db) = @_;
    my ($dsn, $user, $pass) = ($db->connect_string, $db->username, $db->password);

    my $sql = My::ORM->build_sql(dialect => 'postgresql', pretty => 1);
    my $orm = My::ORM->new(
        credentials => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
        build_schema => 1,
    );

    is([sort keys %{$orm->db_map->tables}], [qw/posts users/], "schema building creates the tables");
};

done_testing;
