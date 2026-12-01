package DBIx::QuickORM::Manual::SchemaBuilding;
use strict;
use warnings;

our $VERSION = '0.000033';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Manual::SchemaBuilding - Write the database's tables in code, and create them or get their SQL, by example.

=head1 DESCRIPTION

Schema building creates a new database's tables from definitions in your
table classes, or gives the SQL that would. It is for setting up databases,
and for anyone who would rather not write schema SQL by hand.

The database stays the source of truth:

=over 4

=item *

After the tables exist, the ORM reads them from the database like any
other, by its usual scan.

=item *

An ORM over a database that already exists never uses the definitions. Only
an offline ORM (see L</OFFLINE>) maps them instead of a database.

=item *

A C<schema> block does not run when its class loads. It runs only when
schema building needs it, once, so startup is no slower for it.

=back

=head1 DEFINING TABLES

A table class imports C<:schema> next to C<:table>, and describes its table
in a C<schema> block, one C<column> at a time:

=for highlighter language=perl

    package My::ORM::Orgs;
    use DBIx::QuickORM::DSL qw/:table :schema/;

    table { name 'orgs' };

    schema {
        column 'id'   => sub { db_type 'integer'; primary_key; identity };
        column 'name' => sub { db_type 'text'; not_null; unique };
    };

    package My::ORM::Users;
    use DBIx::QuickORM::DSL qw/:table :schema/;

    table { name 'users' };

    schema {
        column 'id'     => sub { db_type 'integer'; primary_key; identity };
        column 'org_id' => sub { db_type 'integer'; not_null; references 'orgs', 'id', {on_delete => 'cascade'} };
        column 'email'  => sub { db_type 'text'; check \"email LIKE '%@%'"; indexed };
        column 'level'  => {db_type => 'integer', default => 1};
    };

    package My::ORM;
    use DBIx::QuickORM::DSL qw/:orm/;

    orm { tables [qw/My::ORM::Orgs My::ORM::Users My::ORM::Audit My::ORM::ActiveUsers/] };

Schema building speaks of columns, the ORM of fields: a column defined here
is a field of the table once the ORM scans it.

=head2 Columns

A column takes a block of column keywords, a hashref of the same as keys, or
SQL for everything after its name:

    column 'id'    => sub { db_type 'integer'; primary_key; identity };
    column 'email' => {db_type => 'citext', not_null => 1, unique => 1};
    column 'note'  => \'text COLLATE "C" NOT NULL';

In the hashref, a keyword that takes no arguments takes a true value, and
C<references> takes its arguments as an arrayref:
C<< references => ['orgs', 'id', {on_delete => 'cascade'}] >>.

=over 4

=item C<db_type $type>: the column's type as the database spells it.

=item C<type $type>: the field's type class in the ORM, as C<type> in a C<table> block.

=item C<not_null>, C<primary_key>, C<identity>, C<unique>, C<indexed>.

=item C<default $value>, C<check \$sql>, C<generated \$sql>, C<collate $name>.

=item C<references $table, $column, {on_delete => ..., on_update => ...}>: a foreign key.

=item C<enum $name> or C<enum \@values>: see L</ENUMS>.

=back

The column keywords are the options of
L<DBIx::QuickORM::SchemaBuilder::Table>'s C<add_column>, which describes each.
The block also gets that builder as its argument, for method calls:

    schema {
        my $t = shift;
        $t->add_column('id', {db_type => 'integer', primary_key => 1});
    };

=head2 Constraints

Outside a column, the table's own constraints take what they apply to, then
an optional hashref of options:

    schema {
        column 'user_id' => {db_type => 'integer'};
        column 'org_id'  => {db_type => 'integer'};
        column 'role'    => {db_type => 'text'};

        primary_key ['user_id', 'org_id'];
        unique ['org_id', 'role'] => {name => 'one_role_per_org'};
        check \"role <> ''" => {name => 'role_given'};
        foreign_key ['user_id', 'org_id'] => {table => 'memberships', on_delete => 'cascade'};
    };

C<references> without a column, and C<foreign_key> without C<columns>, point
at the other table's columns of the same names. A foreign key's
C<on_delete> and C<on_update> are each C<cascade>, C<set null>,
C<set default>, C<restrict>, or C<no action>. DuckDB has no foreign key
actions, so it croaks for them.

=head2 Indexes

An index comes from C<indexed> on a column, named for the table and column,
or C<add_index> over one or several columns (see
L<DBIx::QuickORM::SchemaBuilder::Table>). Both take per-dialect variants:
an options hash, undef for no index there, or the whole statement as a
reference to SQL. A dialect without an entry gets the plain index, since an
index is never required for the table to work. C<using> takes an index
type, or a reference to everything after C<USING>, for what options cannot
say:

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

The ORM does not check index SQL: a mistake is the database's to report,
and a failed build names the statement. On MySQL and MariaDB the indexes go
inside C<CREATE TABLE>, except whole statements, which follow it.
Temporary tables take index options and C<using> SQL, not whole
statements: on MySQL a C<CREATE INDEX> would commit the transaction.

=head2 Per-database values

Anything that differs per database is keyed by dialect: C<postgresql>,
C<mysql>, C<mariadb>, C<sqlite>, C<duckdb>, C<any_mysql> (MySQL and
MariaDB), or C<any> (every database). The exact dialect wins, then
C<any_mysql>, then C<any>, so C<any> serves as a fallback and C<mysql> means
MySQL alone. C<db_type> and C<collate> take a hash of them, and
C<schema_sql> and C<view_sql> take C<< dialect => $sql >> pairs.

=head2 Column types per database

C<db_type> may give one type per database. A column with a C<type> may
leave the column type to it:

    column 'body'  => {db_type => {postgresql => 'text', any_mysql => 'longtext', any => 'text'}};
    column 'token' => sub { type 'UUID' };

=head2 Collation

C<collate> sets a column's collation, as one name or one per database, like
C<db_type>. Collation names differ on every database, so a portable
definition gives one for each:

    column 'name' => {db_type => 'text', collate => {postgresql => 'C', any_mysql => 'utf8mb4_bin', sqlite => 'NOCASE', duckdb => 'nocase'}};

=over 4

=item PostgreSQL

The names the server knows: C<C>, C<POSIX>, and the system or ICU locales
(C<en_US.utf8>, C<en-US-x-icu>). C<SELECT collname FROM pg_collation> lists
them. The ORM quotes the name.

=item MySQL and MariaDB

A collation of the column's character set, such as C<utf8mb4_bin> or
C<utf8mb4_unicode_ci>. C<SHOW COLLATION> lists them. Give the character set
in the type when the server's default differs:
C<< db_type => 'varchar(50) CHARACTER SET utf8mb4' >>.

=item SQLite

C<BINARY> (the default), C<NOCASE>, or C<RTRIM>.

=item DuckDB

C<nocase>, C<noaccent>, C<nfc>, and the ICU locales its C<icu> extension
adds.

=back

=head2 Tables as SQL

A table may be its SQL instead, with C<schema_sql>, per dialect. Building on
a dialect it gives nothing for croaks, and an undef entry builds without the
table there. C<depends> names the tables it references, so they are created
first:

    package My::ORM::Audit;
    use DBIx::QuickORM::DSL qw/:table :schema/;

    table { name 'audit'; elective };

    schema_sql postgresql => 'CREATE TABLE audit (id bigserial PRIMARY KEY, user_id integer REFERENCES users (id), at timestamptz DEFAULT now())',
        depends => ['users'];
    schema_sql any_mysql => 'CREATE TABLE audit (id bigint AUTO_INCREMENT PRIMARY KEY, user_id integer, at timestamp DEFAULT CURRENT_TIMESTAMP)';
    schema_sql any => undef;    # no audit table elsewhere

Each call's C<depends> covers its own dialects, so several calls let them
differ. A dialect given in two calls croaks.

An undef entry needs C<elective> in the C<table> block: the table may be
missing from a database, so C<new> leaves it out instead of croaking. Any
table class may say C<elective>, such as one for a table another
application creates. Without it, a table class whose table the database
lacks makes C<new> croak, which catches a misspelled name.

=head1 ENUMS

Enums are defined outside any block, with C<enum>, for the ORM class: the
nearest package in the module's name that is one (loaded first if it is not
yet), or the one given first. A module of them is the usual place:

    package My::ORM::Enums;
    use DBIx::QuickORM::DSL 'enum';

    enum mood   => [qw/happy sad/];
    enum status => [qw/open closed/];    # or enum 'My::ORM', status => [...]

    1;

Without a C<tables> list, modules directly under the ORM class's namespace
load with its table classes, so this one needs nothing more. Otherwise load
it before building. A column names an enum in place of a type, or gives
values for one of its own:

    column 'mood'  => sub { enum 'mood'; not_null; default 'happy' };
    column 'level' => sub { enum [qw/low high/] };

A named enum is a type on PostgreSQL and DuckDB, created before the tables,
only when a column uses it. A column's own enum is a type named for its
table (C<users_enum_1>), created just before the table. On MySQL and
MariaDB either is C<ENUM('happy', 'sad')>, and on SQLite C<text> with a
C<CHECK>. Defining one name again with the same values is fine, with other
values it croaks. Each ORM class has its own enums: another's are reached
by naming it, C<enum 'Other::ORM', 'mood'>.

C<enum_sql> gives the named enums' statements alone:

    my $sql = My::ORM->enum_sql(dialect => 'postgresql');

=head1 VIEWS

A view class imports C<:view> in place of C<:table> and has a C<view> block
in place of a C<table> block: the same keywords, and a promise that the
class names a view (C<new> croaks when the database has a table by that
name). Its C<schema> block gives the query with C<view_sql>, per dialect,
with the rules of C<schema_sql>, and the tables and views it reads in
C<depends>. Views are created after every table, each after the views it
reads.

What a scan cannot tell about a view, such as its key, belongs in its C<view>
block, so it applies to an ORM over an existing database too. Give it a key
there to use C<find> and row methods on it:

    package My::ORM::ActiveUsers;
    use DBIx::QuickORM::DSL qw/:view :schema/;

    view { name 'active_users'; pk 'id' };

    schema {
        view_sql any => 'SELECT id, email FROM users WHERE level > 0', depends => ['users'];
    };

=head2 Views from handles

A view's query may come from a handle: C<view_sql> takes code that gets an
offline ORM of your ORM class over the tables (and the views built before
it) and returns a handle. Its binds are written into the query. A column the
handle selects that is one table's field keeps that field's facts. Give the
column type of any other, such as a computed column, in C<columns>:

    package My::ORM::Seniors;
    use DBIx::QuickORM::DSL qw/:view :schema/;

    view { name 'seniors'; pk 'id' };

    schema {
        view_sql any => sub {
            my $orm = shift;
            $orm->handle('users')->where({level => {'>' => 5}})->fields({id => 'id', email => 'email', rank => \'level * 10'});
        }, depends => ['users'], columns => {rank => 'integer'};
    };

=head1 THE ORM'S SCHEMA BLOCK

A C<schema> block inside the C<orm> block gives what goes around the tables:
session settings, extensions, and SQL of your own:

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

=over 4

=item setting

A session setting on the connection that builds the schema: C<SET> on
PostgreSQL, MySQL, MariaDB, and DuckDB, C<PRAGMA> on SQLite. With
C<< deploy => 1 >> that connection is the ORM's, so the setting stays in
effect.

=item extension

C<CREATE EXTENSION IF NOT EXISTS> on PostgreSQL, C<INSTALL> and C<LOAD> on
DuckDB. The others have no extensions, so they croak. For an ORM that runs
on several databases, give it as C<< schema_sql postgresql => ... >>.

=item schema_sql

SQL run before the tables, or after the tables and views with
C<< after => 1 >>, per dialect. Here a dialect without an entry skips it,
since such SQL is usually for some databases only.

=back

The order is settings, extensions, the named enums the tables use, SQL,
tables, views, then the SQL given C<after>.

=head1 CREATING THE SCHEMA

C<< deploy => 1 >> on C<new> creates the schema, then scans the database as
usual:

    my $orm = My::ORM->new(credentials => {dsn => $dsn, user => $user, pass => $pass}, deploy => 1);

C<build_schema> creates it without making an ORM:

    My::ORM->build_schema(credentials => {dsn => $dsn, user => $user, pass => $pass});

Both assume none of the schema exists. A failing statement croaks, leaving
what was created before it: there is no transaction, since a new database is
easy to drop and build again.

=head1 GETTING THE SQL

C<qorm-generate-sql> prints it, with no database. Give it the ORM class, the
dialect, and the directories to load the classes from. C<--version> names
the server version to write for (the newest without one), C<--table>
limits it to some tables, and C<--pretty> puts each column on a line of its
own, with blank lines between tables:

=for highlighter language=shell

    qorm-generate-sql -I lib --pretty --dialect postgresql My::ORM > schema.sql
    qorm-generate-sql -I lib --dialect mariadb --version 10.11 --table orgs --table users My::ORM

=for highlighter language=perl

C<build_sql> does the same from Perl:

    my $sql = My::ORM->build_sql(dialect => 'postgresql');                         # one string
    my @sql = My::ORM->build_sql(dialect => 'mysql', version => '8.0');            # one statement each
    my $two = My::ORM->build_sql(dialect => 'sqlite', tables => ['orgs', 'users']);
    my $nice = My::ORM->build_sql(dialect => 'postgresql', pretty => 1);

=head1 OFFLINE

C<offline> gives an ORM over the map the definitions describe, with no
database. Handles build their SQL as usual, and anything that would send a
query croaks. Use it to generate SQL, in tests, and to check definitions:

    my $orm = My::ORM->offline(dialect => 'postgresql', version => '17');
    my $map = My::ORM->db_map_from_schema(dialect => 'sqlite');

The map holds the tables C<schema> blocks describe and the views built from
handles, with their keys, unique keys, foreign keys, and which columns the
database fills. Column types are spelled as given, so they may differ from
what a scan of the built database reports. Tables and views given as SQL,
and tables whose class has no C<schema>, are not in it: a handle on one
croaks, saying to define it with a C<schema> block. A column given as SQL
gets the type its SQL starts with, and the ORM knows nothing else of it,
such as whether the database fills it. A query on an offline ORM dies with
a stack trace.

=head1 ORDER

Every table comes after the tables its foreign keys name, and a C<schema_sql>
table after its C<depends>. Views come last, each after the views it
reads. Tables that reference each other are created first, and the keys between them added after with C<ALTER TABLE>. SQLite and
DuckDB cannot add keys to a table, so they croak for such tables.

=head1 A COMPLETE EXAMPLE

A small application's schema: the ORM class defines an enum and gives an
extension and SQL run after the tables, a column has an enum of its own, two table classes describe the
tables, and a view class builds its query from a handle.

F<lib/My/App.pm>:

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

F<lib/My/App/Orgs.pm>:

    package My::App::Orgs;
    use DBIx::QuickORM::DSL qw/:table :schema/;

    table { name 'orgs' };

    schema {
        column 'id'   => sub { db_type 'integer'; primary_key; identity };
        column 'name' => sub { db_type 'text'; not_null; unique };
        column 'plan' => sub { enum [qw/free paid/]; not_null; default 'free' };
    };

    1;

F<lib/My/App/Users.pm>:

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

F<lib/My/App/Admins.pm>:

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

Generating its SQL for PostgreSQL, laid out to read:

=for highlighter language=shell

    qorm-generate-sql -I lib --pretty --dialect postgresql My::App > schema.sql

=for highlighter language=sql

F<schema.sql>:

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

=for highlighter language=perl

Other databases get their own SQL: C<--dialect sqlite> writes the enum
column as C<text> with a C<CHECK>, and croaks for the extension, which only
PostgreSQL and DuckDB have. A portable application gives such things with
C<< schema_sql postgresql => ... >> instead.

=cut

1;

__END__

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
