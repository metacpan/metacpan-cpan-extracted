# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Manual/DocSchema/Extended.pm. Whenever an
# example there changes, change its copy here to match: t/acceptance/Examples.t fails while any
# example has no copy in an example test. Its PostgreSQL result is $EXTENDED_SCHEMA in DBIx::QuickORM::Test::Examples.
use Test2::V0;

use lib 't/lib';

use DBI;
use DBIx::QuickORM::Test::Examples;

# DIALECT AGNOSTIC SCHEMA: documentation only, it runs nowhere.
my $agnostic = <<'EOT';
CREATE TYPE post_status AS ENUM ('draft', 'published');

CREATE TABLE users (
    id             INTEGER         GENERATED,

    uuid           UUID                                                     UNIQUE,
    name           TEXT                                         NOT NULL,
    email          VARCHAR(255)                                             UNIQUE,
    prefs          JSON,
    created        TIMESTAMP       DEFAULT CURRENT_TIMESTAMP    NOT NULL,
    -- a self-referencing key
    referred_by    INTEGER,

    PRIMARY KEY (id),
    FOREIGN KEY (referred_by) REFERENCES users (id)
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

CREATE TABLE comments (
    id         INTEGER    GENERATED,

    post_id    INTEGER    NOT NULL,
    -- no FOREIGN KEY: this key is not declared in the database
    user_id    INTEGER    NOT NULL,
    body       TEXT       NOT NULL,

    PRIMARY KEY (id),
    FOREIGN KEY (post_id) REFERENCES posts (id)
);

-- a composite primary key
CREATE TABLE post_tags (
    post_id    INTEGER,
    tag        VARCHAR(50),

    PRIMARY KEY (post_id, tag),
    FOREIGN KEY (post_id) REFERENCES posts (id)
);

CREATE TABLE files (
    id      INTEGER    GENERATED,

    name    TEXT       NOT NULL,
    -- a binary column
    data    BINARY,

    PRIMARY KEY (id)
);

-- a UUID primary key
CREATE TABLE sessions (
    id         UUID,

    user_id    INTEGER    NOT NULL,

    PRIMARY KEY (id),
    FOREIGN KEY (user_id) REFERENCES users (id)
);

-- no primary key
CREATE TABLE audit_log (
    logged_at    TIMESTAMP    DEFAULT CURRENT_TIMESTAMP    NOT NULL,
    user_id      INTEGER,
    action       TEXT                                      NOT NULL
);

-- a view, which has no primary key in the database
CREATE VIEW popular_posts AS SELECT id, title, views FROM posts WHERE views >= 100;
EOT

# HOW TO DEFINE THE SCHEMA IN CODE
my $code = <<'EOT';
package My::ORM;
use DBIx::QuickORM::DSL ':orm';

# A table given as SQL, with no primary key.
my $AUDIT_LOG = <<'SQL';
CREATE TABLE audit_log (
    logged_at    timestamp    NOT NULL DEFAULT CURRENT_TIMESTAMP,
    user_id      integer,
    action       text         NOT NULL
)
SQL

orm {
    enum post_status => [qw/draft published/];

    table users => schema {
        column id          => sub { db_type 'integer';      primary_key; identity };
        column uuid        => sub { type 'UUID';            unique };
        column name        => sub { db_type 'text';         not_null };
        column email       => sub { db_type 'varchar(255)'; unique };
        column prefs       => sub { type 'JSON' };
        column created     => sub { type 'DateTime';        not_null;    default \'CURRENT_TIMESTAMP' };
        # a self-referencing key
        column referred_by => sub { db_type 'integer';      references 'users', 'id' };
    };

    table posts => schema {
        column id      => {db_type => 'integer',  primary_key => 1, identity => 1};
        column user_id => {db_type => 'integer',  not_null => 1,    references => ['users', 'id'], indexed => 1};
        column title   => {db_type => 'text',     not_null => 1};
        column status  => {enum => 'post_status', not_null => 1,    default => 'draft'};
        column views   => {db_type => 'integer',  not_null => 1,    default => 0};
    };

    table comments => schema {
        column id      => sub { db_type 'integer'; primary_key; identity };
        column post_id => sub { db_type 'integer'; not_null;    references 'posts', 'id' };
        # no references: this key is not declared in the database
        column user_id => sub { db_type 'integer'; not_null };
        column body    => sub { db_type 'text';    not_null };
    };

    # a composite primary key
    table post_tags => schema {
        column post_id => {db_type => 'integer',     references => ['posts', 'id']};
        column tag     => {db_type => 'varchar(50)'};

        primary_key ['post_id', 'tag'];
    };

    table files => schema {
        column id   => sub { db_type 'integer'; primary_key; identity };
        column name => sub { db_type 'text';    not_null };
        # a binary column
        column data => sub { db_type {postgresql => 'bytea', any => 'blob'} };
    };

    # a UUID primary key
    table sessions => schema {
        column id      => {type => 'UUID',       primary_key => 1};
        column user_id => {db_type => 'integer', not_null => 1, references => ['users', 'id']};
    };

    # no primary key, given as SQL
    table audit_log => sub {
        schema_sql any => $AUDIT_LOG;
    };

    # a view: pk sets its primary key, which the database does not declare
    view popular_posts => sub {
        pk 'id';
        schema { view_sql any => 'SELECT id, title, views FROM posts WHERE views >= 100', depends => ['posts'] };
    };
};

1;
EOT
eval $code or die $@;

my %generated = (
    sqlite => <<'EOT',
CREATE TABLE audit_log (
    logged_at    timestamp    NOT NULL DEFAULT CURRENT_TIMESTAMP,
    user_id      integer,
    action       text         NOT NULL
);

CREATE TABLE "files" (
    "id"      integer    PRIMARY KEY,

    "name"    text       NOT NULL,
    "data"    blob
);

CREATE TABLE "users" (
    "id"             integer         PRIMARY KEY,

    "uuid"           uuid                                                     UNIQUE,
    "name"           text                                         NOT NULL,
    "email"          varchar(255)                                             UNIQUE,
    "prefs"          json,
    "created"        datetime        DEFAULT CURRENT_TIMESTAMP    NOT NULL,
    "referred_by"    integer,

    FOREIGN KEY ("referred_by") REFERENCES "users" ("id")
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

CREATE TABLE "sessions" (
    "id"         uuid,

    "user_id"    integer    NOT NULL,

    PRIMARY KEY ("id"),
    FOREIGN KEY ("user_id") REFERENCES "users" ("id")
);

CREATE TABLE "comments" (
    "id"         integer    PRIMARY KEY,

    "post_id"    integer    NOT NULL,
    "user_id"    integer    NOT NULL,
    "body"       text       NOT NULL,

    FOREIGN KEY ("post_id") REFERENCES "posts" ("id")
);

CREATE TABLE "post_tags" (
    "post_id"    integer,
    "tag"        varchar(50),

    PRIMARY KEY ("post_id", "tag"),
    FOREIGN KEY ("post_id") REFERENCES "posts" ("id")
);

CREATE VIEW "popular_posts" AS SELECT id, title, views FROM posts WHERE views >= 100;
EOT
    postgresql => $EXTENDED_SCHEMA,
    mariadb    => <<'EOT',
CREATE TABLE audit_log (
    logged_at    timestamp    NOT NULL DEFAULT CURRENT_TIMESTAMP,
    user_id      integer,
    action       text         NOT NULL
);

CREATE TABLE `files` (
    `id`      integer    AUTO_INCREMENT,

    `name`    text       NOT NULL,
    `data`    blob,

    PRIMARY KEY (`id`)
);

CREATE TABLE `users` (
    `id`             integer         AUTO_INCREMENT,

    `uuid`           uuid                                                        UNIQUE,
    `name`           text                                            NOT NULL,
    `email`          varchar(255)                                                UNIQUE,
    `prefs`          json,
    `created`        datetime(6)     DEFAULT CURRENT_TIMESTAMP(6)    NOT NULL,
    `referred_by`    integer,

    PRIMARY KEY (`id`),
    FOREIGN KEY (`referred_by`) REFERENCES `users` (`id`)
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

CREATE TABLE `sessions` (
    `id`         uuid,

    `user_id`    integer    NOT NULL,

    PRIMARY KEY (`id`),
    FOREIGN KEY (`user_id`) REFERENCES `users` (`id`)
);

CREATE TABLE `comments` (
    `id`         integer    AUTO_INCREMENT,

    `post_id`    integer    NOT NULL,
    `user_id`    integer    NOT NULL,
    `body`       text       NOT NULL,

    PRIMARY KEY (`id`),
    FOREIGN KEY (`post_id`) REFERENCES `posts` (`id`)
);

CREATE TABLE `post_tags` (
    `post_id`    integer,
    `tag`        varchar(50),

    PRIMARY KEY (`post_id`, `tag`),
    FOREIGN KEY (`post_id`) REFERENCES `posts` (`id`)
);

CREATE VIEW `popular_posts` AS SELECT id, title, views FROM posts WHERE views >= 100;
EOT
    mysql => <<'EOT',
CREATE TABLE audit_log (
    logged_at    timestamp    NOT NULL DEFAULT CURRENT_TIMESTAMP,
    user_id      integer,
    action       text         NOT NULL
);

CREATE TABLE `files` (
    `id`      integer    AUTO_INCREMENT,

    `name`    text       NOT NULL,
    `data`    blob,

    PRIMARY KEY (`id`)
);

CREATE TABLE `users` (
    `id`             integer         AUTO_INCREMENT,

    `uuid`           binary(16)                                                  UNIQUE,
    `name`           text                                            NOT NULL,
    `email`          varchar(255)                                                UNIQUE,
    `prefs`          json,
    `created`        datetime(6)     DEFAULT CURRENT_TIMESTAMP(6)    NOT NULL,
    `referred_by`    integer,

    PRIMARY KEY (`id`),
    FOREIGN KEY (`referred_by`) REFERENCES `users` (`id`)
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

CREATE TABLE `sessions` (
    `id`         binary(16),

    `user_id`    integer       NOT NULL,

    PRIMARY KEY (`id`),
    FOREIGN KEY (`user_id`) REFERENCES `users` (`id`)
);

CREATE TABLE `comments` (
    `id`         integer    AUTO_INCREMENT,

    `post_id`    integer    NOT NULL,
    `user_id`    integer    NOT NULL,
    `body`       text       NOT NULL,

    PRIMARY KEY (`id`),
    FOREIGN KEY (`post_id`) REFERENCES `posts` (`id`)
);

CREATE TABLE `post_tags` (
    `post_id`    integer,
    `tag`        varchar(50),

    PRIMARY KEY (`post_id`, `tag`),
    FOREIGN KEY (`post_id`) REFERENCES `posts` (`id`)
);

CREATE VIEW `popular_posts` AS SELECT id, title, views FROM posts WHERE views >= 100;
EOT
    duckdb => <<'EOT',
CREATE TYPE "post_status" AS ENUM ('draft', 'published');

CREATE TABLE audit_log (
    logged_at    timestamp    NOT NULL DEFAULT CURRENT_TIMESTAMP,
    user_id      integer,
    action       text         NOT NULL
);

CREATE SEQUENCE "files_id_seq_1af7142f";

CREATE TABLE "files" (
    "id"      integer    DEFAULT nextval('files_id_seq_1af7142f'),

    "name"    text       NOT NULL,
    "data"    blob,

    PRIMARY KEY ("id")
);

CREATE SEQUENCE "users_id_seq_7661134f";

CREATE TABLE "users" (
    "id"             integer         DEFAULT nextval('users_id_seq_7661134f'),

    "uuid"           uuid                                                     UNIQUE,
    "name"           text                                         NOT NULL,
    "email"          varchar(255)                                             UNIQUE,
    "prefs"          json,
    "created"        timestamptz     DEFAULT CURRENT_TIMESTAMP    NOT NULL,
    "referred_by"    integer,

    PRIMARY KEY ("id"),
    FOREIGN KEY ("referred_by") REFERENCES "users" ("id")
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

CREATE TABLE "sessions" (
    "id"         uuid,

    "user_id"    integer    NOT NULL,

    PRIMARY KEY ("id"),
    FOREIGN KEY ("user_id") REFERENCES "users" ("id")
);

CREATE SEQUENCE "comments_id_seq_14df0468";

CREATE TABLE "comments" (
    "id"         integer    DEFAULT nextval('comments_id_seq_14df0468'),

    "post_id"    integer    NOT NULL,
    "user_id"    integer    NOT NULL,
    "body"       text       NOT NULL,

    PRIMARY KEY ("id"),
    FOREIGN KEY ("post_id") REFERENCES "posts" ("id")
);

CREATE TABLE "post_tags" (
    "post_id"    integer,
    "tag"        varchar(50),

    PRIMARY KEY ("post_id", "tag"),
    FOREIGN KEY ("post_id") REFERENCES "posts" ("id")
);

CREATE VIEW "popular_posts" AS SELECT id, title, views FROM posts WHERE views >= 100;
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
    my $dbh = $db->connect;
    $dbh->do($EXTENDED_SCHEMA);
    my @tables = sort map { $_->[0] } @{$dbh->selectall_arrayref(q{SELECT table_name FROM information_schema.tables WHERE table_schema = 'public'})};
    is(\@tables, [qw/audit_log comments files popular_posts post_tags posts sessions users/], "The schema creates on PostgreSQL");
};

done_testing;
