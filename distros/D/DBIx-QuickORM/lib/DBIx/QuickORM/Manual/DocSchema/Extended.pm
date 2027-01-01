package DBIx::QuickORM::Manual::DocSchema::Extended;
use strict;
use warnings;

our $VERSION = '0.000042';

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Manual::DocSchema::Extended - The larger schema used by some documentation examples.

=head1 DESCRIPTION

This page adds to the simple schema (L<DBIx::QuickORM::Manual::DocSchema>),
for the examples that need more:

=over 4

=item * C<users.referred_by> - A foreign key from a table to itself.

=item * C<comments> - A table whose C<user_id> has no foreign key in the database.

=item * C<post_tags> - A primary key of two fields.

=item * C<files> - A binary column.

=item * C<sessions> - A UUID primary key.

=item * C<audit_log> - A table without a primary key, defined with SQL.

=item * C<popular_posts> - A view.

=back

=head1 DIALECT AGNOSTIC SCHEMA

=for highlighter language=sql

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

=head1 HOW TO DEFINE THE SCHEMA IN CODE

=for highlighter language=perl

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

This code creates the tables and the view. Once they exist, the ORM reads them
from the database. From the code it adds what a scan does not find, such as the
C<pk> of the view and the C<type> of each column.

=head1 GENERATED RESULT: SQLite

=for highlighter language=sql

    CREATE TABLE audit_log (
        logged_at    timestamp    NOT NULL DEFAULT CURRENT_TIMESTAMP,
        user_id      integer,
        action       text         NOT NULL
    );

    CREATE TABLE `files` (
        `id`      integer    PRIMARY KEY,

        `name`    text       NOT NULL,
        `data`    blob
    );

    CREATE TABLE `users` (
        `id`             integer         PRIMARY KEY,

        `uuid`           uuid                                                     UNIQUE,
        `name`           text                                         NOT NULL,
        `email`          varchar(255)                                             UNIQUE,
        `prefs`          json,
        `created`        datetime        DEFAULT CURRENT_TIMESTAMP    NOT NULL,
        `referred_by`    integer,

        FOREIGN KEY (`referred_by`) REFERENCES `users` (`id`)
    );

    CREATE TABLE `posts` (
        `id`         integer    PRIMARY KEY,

        `user_id`    integer                       NOT NULL,
        `title`      text                          NOT NULL,
        `status`     text       DEFAULT 'draft'    NOT NULL,
        `views`      integer    DEFAULT '0'        NOT NULL,

        CHECK (`status` IN ('draft', 'published')),
        FOREIGN KEY (`user_id`) REFERENCES `users` (`id`)
    );
    CREATE INDEX `posts_user_id_idx` ON `posts` (`user_id`);

    CREATE TABLE `sessions` (
        `id`         uuid,

        `user_id`    integer    NOT NULL,

        PRIMARY KEY (`id`),
        FOREIGN KEY (`user_id`) REFERENCES `users` (`id`)
    );

    CREATE TABLE `comments` (
        `id`         integer    PRIMARY KEY,

        `post_id`    integer    NOT NULL,
        `user_id`    integer    NOT NULL,
        `body`       text       NOT NULL,

        FOREIGN KEY (`post_id`) REFERENCES `posts` (`id`)
    );

    CREATE TABLE `post_tags` (
        `post_id`    integer,
        `tag`        varchar(50),

        PRIMARY KEY (`post_id`, `tag`),
        FOREIGN KEY (`post_id`) REFERENCES `posts` (`id`)
    );

    CREATE VIEW `popular_posts` AS SELECT id, title, views FROM posts WHERE views >= 100;

=head1 GENERATED RESULT: PostgreSQL

    CREATE TYPE "post_status" AS ENUM ('draft', 'published');

    CREATE TABLE audit_log (
        logged_at    timestamp    NOT NULL DEFAULT CURRENT_TIMESTAMP,
        user_id      integer,
        action       text         NOT NULL
    );

    CREATE TABLE "files" (
        "id"      integer    GENERATED BY DEFAULT AS IDENTITY,

        "name"    text       NOT NULL,
        "data"    bytea,

        PRIMARY KEY ("id")
    );

    CREATE TABLE "users" (
        "id"             integer         GENERATED BY DEFAULT AS IDENTITY,

        "uuid"           uuid                                                     UNIQUE,
        "name"           text                                         NOT NULL,
        "email"          varchar(255)                                             UNIQUE,
        "prefs"          jsonb,
        "created"        timestamptz     DEFAULT CURRENT_TIMESTAMP    NOT NULL,
        "referred_by"    integer,

        PRIMARY KEY ("id"),
        FOREIGN KEY ("referred_by") REFERENCES "users" ("id")
    );

    CREATE TABLE "posts" (
        "id"         integer          GENERATED BY DEFAULT AS IDENTITY,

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

    CREATE TABLE "comments" (
        "id"         integer    GENERATED BY DEFAULT AS IDENTITY,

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

=head1 GENERATED RESULT: MariaDB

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

B<NOTES:>

=over 4

=item 1.

The C<uuid> type needs MariaDB 10.7 or later. On older MariaDB servers, and on MySQL, the column is C<binary(16)>.

=back

=head1 GENERATED RESULT: MySQL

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

=head1 GENERATED RESULT: DuckDB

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

=head1 SOURCE

The source code repository for DBIx-QuickORM can be found at
L<https://github.com/exodist/DBIx-QuickORM>.

=head1 MAINTAINERS

=over 4

=item Chad Granum E<lt>exodist7@gmail.comE<gt>

=back

=head1 AUTHORS

=over 4

=item Chad Granum E<lt>exodist7@gmail.comE<gt>

=back

=head1 COPYRIGHT

Copyright Chad Granum E<lt>exodist7@gmail.comE<gt>.

This program is free software; you can redistribute it and/or
modify it under the same terms as Perl itself.

See L<https://dev.perl.org/licenses/>

=cut
