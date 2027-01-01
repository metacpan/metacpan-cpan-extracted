package DBIx::QuickORM;
use strict;
use warnings;

our $VERSION = '0.000042';

use Carp qw/carp croak confess/;
use List::Util qw/first shuffle/;
use Scalar::Util qw/blessed weaken/;
use DBI();

use DBIx::QuickORM::Connection();
use DBIx::QuickORM::Handle();
use DBIx::QuickORM::RowState();
use DBIx::QuickORM::Map();
use DBIx::QuickORM::Process::TypeMapper();
use DBIx::QuickORM::SchemaBuilder::Table::Temp();
use DBIx::QuickORM::Source::Table::Temp();
use DBIx::QuickORM::Row();
use DBIx::QuickORM::Source::Query();
use DBIx::QuickORM::Source::Table();
use DBIx::QuickORM::SQLBuilder::SQLAbstract();
use DBIx::QuickORM::WhereBuilder::RawSQL();
use DBIx::QuickORM::WhereBuilder::Simple();
use DBIx::QuickORM::WhereBuilder::SQLAbstract();
use DBIx::QuickORM::Value qw/raw sql/;
use DBIx::QuickORM::Util qw/croak_at rethrow_at user_call is_sql load_class/;

# Our own new() wraps init(). Declaring it first keeps Object::HashBase from generating a new().
sub new;

use Object::HashBase qw{
    <row_class
    <row_classes
    <row_namespace
    <row_class_name
    <omit
    <default_fields
    <auto_omit
    <debug
    <types
    <autotype
    <append_autotype
    <fks
    <sql_builder
    <connector
    +connection
    <_can_connect
    <like_aggregates
    <type_options
    +table_sources
    +follow_plans
    <where_builders
    +default_builders
    +fast_bless
    +finished_map
    <pks
    <elective
    <ping_after
    +last_used
    <arrays_as
    <read_back
    +read_back_tables
    +replicas
    +nodes
    +main_order
    +main_node
    +replica_assignment
    +replica_turn
    +driver
    +pinned
    +pending
    +args
    +scan_key
    <generate_row_classes
    <column_types
    +type_mapper
};

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM - An ORM that quickly gives you what you need with minimal boilerplate, and easily extends to more complex use cases.

=head1 DESCRIPTION

DBIx::QuickORM scans your database and builds an ORM from its tables, keys, and
field types. You can read and write rows, join tables, and run transactions
without writing a class for each table. Where the scan is not enough, set types,
foreign keys, or row classes in C<new()>, or define them in an ORM class.

=head1 SUPPORTED DATABASES

=over 4

=item * PostgreSQL, with L<DBD::Pg>.

=item * MariaDB 10.5 or later, and MySQL, with L<DBD::MariaDB> (recommended) or L<DBD::mysql>. On every page of this documentation, MySQL includes Percona Server.

=item * SQLite 3.35 or later, with L<DBD::SQLite>, which is installed with this distribution.

=item * DuckDB, with L<DBD::DuckDB>.

=item * Oracle 23ai or later, with L<DBD::Oracle>.

=item * Firebird 5.0 or later, with L<DBD::Firebird>.

=item * SQL Server and Exasol, with L<DBD::ODBC>.

=item * Any other database with a L<DBI> driver, with the generic dialect and a few options. See L<DBIx::QuickORM::Dialect::Generic>.

=back

Install the driver for your database yourself, unless it is SQLite. See
L<DBIx::QuickORM::Manual::Dialects> for driver versions, and for what differs
between the databases.

=head1 EXPERIMENTAL STATUS

This distribution is still considered experimental and may change
significantly without warning.

Once we release version 1.x, we will have a settled final shape and will be
careful about breaking public APIs. Until then there is no guarantee of
compatibility between releases.

=head1 QUICKSTART

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=head2 CONNECTING

C<new()> connects to the database and scans it for tables, keys, and field
types.

=head3 CREDENTIALS

=for highlighter language=perl

    use DBIx::QuickORM;

    my $orm = DBIx::QuickORM->new(
        credentials => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
    );

B<NOTES:>

=over 4

=item 1.

A process scans each database once. After you change its tables, pass C<< rescan => 1 >> to C<new()>.

=item 2.

An in-memory SQLite or DuckDB database is scanned again by each C<new()>.

=back

=head3 CONNECT SUB

    my $orm = DBIx::QuickORM->new(
        connect => sub {
            DBI->connect($dsn, $user, $pass, {RaiseError => 1, AutoCommit => 1});
        },
    );

B<NOTES:>

=over 4

=item 1.

The sub must return a new handle each time it is called.

=back

=head3 EXISTING DBH

    my $dbh = DBI->connect($dsn, $user, $pass, {RaiseError => 1, AutoCommit => 1});

    my $orm = DBIx::QuickORM->new(dbh => $dbh);

B<NOTES:>

=over 4

=item 1.

Nothing that needs a second connection, such as forking or reconnecting, will work.

=item 2.

The ORM cannot open a connection of its own here, so it cannot switch to another server when this one is down. To let it switch, use C<pool> with C<connect> subs or credentials (L</CONSTRUCTION>).

=item 3.

The ORM assumes control of the handle and may change its properties at will. Do not keep using the handle outside the ORM.

=back

For more details see L<new|/CONSTRUCTION>.

=head2 BASIC ROW OPERATIONS

=head3 INSERTING

    my $alice = $orm->insert(users => {name => 'Alice', email => 'alice@example.com'});
    my $id    = $alice->field('id');    # generated by the database

    my $post   = $orm->insert(posts => {user_id => $id, title => 'Hello'});
    my $status = $post->field('status');    # 'draft', the column default

=head3 INSERTING MANY ROWS

    my $count = $orm->insert_many(
        users => [
            {name => 'Hal'},
            {name => 'Ida'},
        ],
        count => 1,
    );    # 2

For more details see L<DBIx::QuickORM::Manual::BulkInsert>.

=head3 FETCHING

    my $user = $orm->find(users => $id);    # by primary key, returns undef when no row has that key
    my $name = $user->field('name');

    my $bob = $orm->handle('users')->where({email => 'bob@example.com'})->only;    # undef, because there is no Bob

=head3 UPDATING

    $alice->update({name => 'Alice Smith'});

    $alice->refresh;    # read it again from the database

B<NOTES:>

=over 4

=item 1.

Use C<update()> to change a row. By default a row has no method for each field. To get them, see L</ROW ACCESSORS>.

=item 2.

Never edit a row's data hash directly. The ORM would not know about it.

=back

=head3 ROW ACCESSORS

With C<< accessors => 1 >>, each row gets methods named after its fields and foreign
keys.

    my $app = DBIx::QuickORM->new(
        credentials => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
        generate_row_classes => {namespace => 'My::Rows', accessors => 1},
    );

    my $ali  = $app->find(users => $id);
    my $name = $ali->name;                   # $ali->field('name')
    $ali->name(set => 'Ali');                # $ali->update({name => 'Ali'})

    my @posts = $ali->posts_via_user->all;   # the posts whose user_id is this user

For more details see L</GENERATED ROW CLASSES> and
L<DBIx::QuickORM::Manual::RowClasses/"GENERATED CLASSES AND ACCESSORS">.

=head3 COMPARE AND SWAP

    # Writes only if the fields being changed still match what we last fetched
    until ($post->cas_update({views => $post->field('views') + 1})) {
        $post->refresh;
    }

B<NOTES:>

=over 4

=item 1.

To compare fields other than the ones being changed, pass C<< cas => \@fields >>.

=item 2.

The comparison uses C<=>, so it does not suit floats or JSON. For those, compare a version number that every write raises.

=back

For more details see L<DBIx::QuickORM::Manual::Caching>.

=head3 DELETING

    my $draft = $orm->insert(posts => {user_id => $id, title => 'Draft'});
    $draft->delete;

    my $gone = $draft->was_deleted;    # true

=head3 FOLLOWING FOREIGN KEYS

    my $author = $post->follow_fk('users')->one;      # the user that posts.user_id points at
    my @posts  = $author->follow_fk('posts')->all;    # the posts that point at this user

    my $next = $author->insert_fk('posts', {title => 'Another'});    # user_id is filled in

For more details see L<DBIx::QuickORM::Manual::ForeignKeys>.

=head3 INSERTING OR UPDATING

    # inserts the user, or updates the user that has this email
    my $ann = $orm->upsert(
        users => {
            email => 'ann@example.com',
            name  => 'Ann',
        },
        by => ['email'],
    );

    # finds the user that has this email, or inserts the user
    my $same = $orm->find_or_insert(
        users => {
            email => 'ann@example.com',
            name  => 'Someone',
        },
        by => ['email'],
    );

For more details see L<DBIx::QuickORM::Manual::Upsert>.

=head3 INFLATION

    # JSON
    my $carol = $orm->insert(users => {name => 'Carol', prefs => {theme => 'dark'}});
    my $theme = $carol->field('prefs')->{theme};    # 'dark'
    my $json  = $carol->raw_field('prefs');         # the JSON text, as stored

    # DateTime
    use DateTime;

    my $dan = $orm->insert(
        users => {
            name    => 'Dan',
            created => DateTime->new(year => 2024, month => 2, day => 3),
        },
    );
    my $created = $dan->field('created');                  # a lazy DateTime
    my $year    = $created->datetime_ref->year;            # 2024
    my $later   = $created->datetime->add(days => 1);      # a copy, safe to change

    # UUID
    my $erin = $orm->insert(users => {name => 'Erin', uuid => '0190a6e8-1d2c-7c3b-9f00-123456789abc'});
    my $uuid = $erin->field('uuid');    # the 36-character string

B<NOTES:>

=over 4

=item 1.

The ORM assigns types to JSON, UUID, boolean, and date and time fields when it scans the database. On Oracle, Firebird, Exasol, and SQL Server before 2025, C<prefs> is a plain text column, so it gets no type, and a hashref for it croaks. Pass C<< types => {users => {prefs => 'JSON'}} >> to C<new()> (L<DBIx::QuickORM::Manual::Dialects/JSON>).

=item 2.

C<field()> returns the inflated value. C<raw_field()> returns the value as stored.

=item 3.

A lazy DateTime builds the L<DateTime> on first use. Treat the object returned by C<datetime_ref()> as read only.

=item 4.

If a UUID is stored as 16 bytes (MySQL's C<binary(16)>), it still comes back as the string.

=item 5.

C<raw()> from L<DBIx::QuickORM::Value> sends a value as given, without deflating it.

=item 6.

If you give C<where()> a UUID string, a DateTime, or a boolean such as C<'true'>, the ORM converts it to the form stored in the database before sending it.

=back

For more details see L<DBIx::QuickORM::Manual::Values>.

=head2 OVERRIDING SCAN

=head3 SPECIFY TYPES

    my $orm = DBIx::QuickORM->new(
        credentials => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
        types => {
            users => {prefs => undef},                   # no type, so JSON text goes in and out
            posts => {title => '+My::Type::Trimmed'},    # a type class of your own
        },
    );

=head3 AUTOTYPE

    # JSON only, so created comes back as the database's text, not a DateTime
    my $json_only = DBIx::QuickORM->new(
        credentials => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
        autotype => ['JSON'],
    );

    # the default types, then your own
    my $more = DBIx::QuickORM->new(
        credentials => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
        append_autotype => ['+My::Type::Trimmed'],
    );

B<NOTES:>

=over 4

=item 1.

The default list is C<UUID>, C<JSON>, C<DateTime>, then C<Boolean>. When several types claim a field, the first one is used.

=item 2.

With C<< autotype => undef >>, no field gets a type.

=back

=head3 TIME ZONES

    my $orm = DBIx::QuickORM->new(
        credentials => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
        time_zone => 'America/New_York',
    );

    my $nell   = $orm->insert(users => {name => 'Nell'});
    my $offset = $nell->field('created')->datetime_ref->offset;    # New York's, not UTC's

B<NOTES:>

=over 4

=item 1.

The default is C<UTC>, not the server's zone or your machine's.

=item 2.

C<time_zone> sets the session time zone. SQLite and SQL Server have no session time zone.

=item 3.

If you write a floating DateTime to a timestamp with time zone, it is taken to be in this zone.

=item 4.

On MySQL and MariaDB, C<TIMESTAMP> values are read and written in this zone.

=item 5.

On DuckDB, a timestamp with time zone comes back in the time zone of the computer that runs your program, not in this zone. It is still the right instant.

=item 6.

C<tz> is an alias for C<time_zone>.

=back

For the zone in which each database returns a value, see
L<DBIx::QuickORM::Type::DateTime/"TIME ZONES">. For the time zone of an ORM
class, see L<DBIx::QuickORM::Manual::ScanOverrides/"TIME ZONES">.

=head2 TRANSACTIONS

    $orm->txn(sub {
        my $fay = $orm->insert(users => {name => 'Fay'});
        $orm->insert(posts => {user_id => $fay->field('id'), title => 'First'});
    });

    $orm->txn(sub {
        my $txn = shift;
        $orm->insert(users => {name => 'Gus'});
        $txn->rollback;    # Gus is never written
    });

B<NOTES:>

=over 4

=item 1.

The block commits when it returns.

=item 2.

If the block throws an exception, the transaction rolls back and the exception is rethrown.

=item 3.

The block may end the transaction early with C<< $txn->commit >> or C<< $txn->rollback >>.

=item 4.

A transaction started inside another is a savepoint. DuckDB and Exasol have no savepoints, so nesting a transaction croaks there.

=item 5.

If you fetched a row object before the transaction began, C<update()> and C<delete()> on it croak inside the transaction. Call C<refresh()> on the row first.

=back

=head3 RETRY

    my $views = $orm->txn(
        retry => 3,
        sub {
            my ($post) = $orm->handle('posts')->where({title => 'Hello'})->all;
            $post->update({views => $post->field('views') + 1});
            return $post->field('views');
        },
    );

B<NOTES:>

=over 4

=item 1.

C<txn()> runs the block up to 3 more times after a deadlock, a serialization failure, or a lock timeout.

=item 2.

Other errors are rethrown at once.

=item 3.

The block must be safe to run again.

=item 4.

Only an outermost transaction with a block can retry. Croaks if given C<retry> anywhere else.

=back

For more details see L<DBIx::QuickORM::Manual::Transactions>.

=head2 HANDLES (QUERIES)

A handle is a query. Each method that changes the query, such as C<where()> or
C<limit()>, returns a new handle and leaves the original unchanged.

=head3 A SIMPLE FETCH AND ITERATE

    my $posts = $orm->handle('posts')->where({user_id => $id})->order_by('id');

    for my $post ($posts->all) {
        my $title = $post->field('title');
    }

    while (my $post = $posts->next) {
        my $views = $post->field('views');
    }

B<NOTES:>

=over 4

=item 1.

The first read sends the query, and the handle keeps the rows. In this example, C<next()> returns the rows that C<all()> fetched. Call C<clear()> to send the query again.

=item 2.

The handle also keeps the position of C<next()>. For a separate position, call C<iter()>.

=item 3.

If you call C<one()> or C<only()> first, the query fetches at most one or two rows. If you then read every row, the handle sends the full query.

=back

=head3 CONDITIONS

    my $posts = $orm->handle('posts');
    my $users = $orm->handle('users');

    my @some   = $posts->where({views => {'>=' => 10, '<' => 100}})->all;    # both conditions
    my @perl   = $posts->where({title => {-like => 'Perl%'}})->all;
    my @listed = $posts->where({id => [1, 2, 3]})->all;                      # IN (...)
    my @mailed = $users->where({email => {'!=' => undef}})->all;             # IS NOT NULL
    my @either = $posts->where([{status => 'draft'}, {views => 0}])->all;    # an arrayref is OR

For more details see C<where()> in L<DBIx::QuickORM::Handle>.

=head3 BULK UPDATE

    my $count = $orm->handle('posts')
        ->where({status => 'draft'})
        ->update({status => 'published'});    # how many rows changed

=head3 JOINS

    my @pairs = $orm->handle('posts')
        ->join('users')
        ->where({'users.name' => 'Alice Smith'})
        ->all;

    for my $pair (@pairs) {
        my $title  = $pair->row('posts')->field('title');
        my $author = $pair->row('users')->field('name');
    }

For more details see L<DBIx::QuickORM::Manual::Joins>.

=head3 AGGREGATES

    my @stats = $orm->handle('posts')
        ->group_by('user_id')
        ->fields({
            user_id => 'user_id',
            posts   => [count => '*'],
            views   => [sum   => 'views'],
        })
        ->order_by('user_id')
        ->all;

    my $count = $stats[0]->field('posts');

For more details see L<DBIx::QuickORM::Manual::Aggregates>, and
L<DBIx::QuickORM::Handle> for every handle method.

=head2 TEMPORARY TABLES AND BACKGROUND QUERIES

C<temp_table()> and C<temp_view()> make a temporary table or view, from field
definitions or from the result of a query. See
L<DBIx::QuickORM::Manual::TempTables>.

C<async()>, C<aside()>, and C<forked()> on a handle run its query while your
program does other work. See L<DBIx::QuickORM::Manual::Background>.

=head1 MANUALS

See L<DBIx::QuickORM::Manual> for the manual's index, and
L<DBIx::QuickORM::Manual::Glossary> for the terms the documentation uses.

=head1 CONSTRUCTION

=over 4

=item $orm = DBIx::QuickORM->new(credentials => \%credentials, %OPTS)

=item $orm = DBIx::QuickORM->new(connect => sub { ... }, %OPTS)

=item $orm = DBIx::QuickORM->new(dbh => $dbh, %OPTS)

=item $orm = DBIx::QuickORM->new(pool => \@nodes, %OPTS)

=back

Connects, scans the database, applies your options to the scanned schema, and
returns the ORM.

    my $orm = DBIx::QuickORM->new(
        credentials  => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
        omit         => {users => ['prefs']},    # selected only when asked for
        row_classes  => {posts => undef},        # posts come back as hashrefs
        retain_cache => 1,
    );

This example uses most of the options. The C<My::...> classes are your own:

    my $orm = DBIx::QuickORM->new(
        credentials      => {
            dsn   => $dsn,
            user  => $user,
            pass  => $pass,
            attrs => {pg_enable_utf8 => 1},
        },
        rescan           => 1,                                                        # scan again, even if this process did
        dialect          => 'DBIx::QuickORM::Dialect::PostgreSQL',                    # or a subclass of your own
        autotype         => ['JSON', 'UUID', 'DateTime', 'Boolean'],                  # the types tried on each field
        append_autotype  => ['+My::Type::Trimmed'],                                   # tried after those
        types            => {users => {prefs => undef}},                              # prefs stays JSON text
        type_options     => {DateTime => {format => sub { $_[0] =~ s/\.\d+//r }}},    # no fractional seconds
        time_zone        => 'America/New_York',
        datetime_parsers => ['My::DateParser'],                                       # any class with parse_datetime
        elective         => ['audit_log'],                                            # the database may lack it
        omit             => {users => ['prefs']},                                     # selected only when asked for
        default_fields   => {posts => ['title', 'status']},                           # plus the primary key
        auto_omit        => {types => ['JSON']},                                      # every JSON field omitted
        row_class        => 'My::Row',                                                # the default row class
        row_classes      => {posts => undef},                                         # posts come back as hashrefs
        row_namespace    => 'My::App::Row',                                           # My::App::Row::Users, if it exists
        lookup           => 'Identity',                                               # the default, needed by retain_cache
        retain_cache     => 1,
        enforce_canon    => 1,
        read_back        => {posts => 'txn'},                                         # posts are always read back with a SELECT
        debug            => 1,
        isolation        => 'repeatable read',
        ping_after       => 300,                                                      # ping a connection idle 5 minutes
        sql_builder      => 'DBIx::QuickORM::SQLBuilder::SQLAbstract',
        where_builders   => ['DBIx::QuickORM::WhereBuilder::Simple', 'DBIx::QuickORM::WhereBuilder::SQLAbstract'],
        arrays_as        => 'in',                                                     # {id => \@ids} is id IN (...)
        like_aggregates  => ['any_value'],
    );

B<NOTES:>

=over 4

=item 1.

Croaks if given an unknown argument, or a table or field that is not in the database.

=item 2.

The first scan of a database is reused by later C<new()> calls in the process. Pass C<rescan> after you change its tables.

=item 3.

Every DBI handle needs C<AutoCommit> on and no open transaction.

=back

For more details see L<DBIx::QuickORM::Manual::ScanOverrides>.

=head2 credentials => {dsn => $dsn, user => $user, pass => $pass, attrs => \%attrs}

Required, unless C<connect>, C<dbh>, or C<pool> is given. Arguments for
C<< DBI->connect >>. See L</CREDENTIALS>.

=head2 connect => sub { ... }

Required, unless C<credentials>, C<dbh>, or C<pool> is given. A code reference that
returns a new DBI handle each time it is called. See L</CONNECT SUB>.

=head2 dbh => $dbh

Required, unless C<credentials>, C<connect>, or C<pool> is given. A DBI handle the ORM
takes over. See L</EXISTING DBH>.

=head2 db_map => $map

Optional. A L<DBIx::QuickORM::Map>, or the hashref returned by C<dump()> on a
map, to use instead of scanning the database. If you write the hashref
yourself, see L<DBIx::QuickORM::Map/TABLE RECORDS> for its keys.

Each field keeps the type it has in the map, unless you change it with
C<types>, or with C<type> in the C<table> sub of an ORM class. A field with no
type in the map gets the type that its column has in the C<schema> block of
that class.

If you also pass C<autotype> or C<append_autotype>, the ORM ignores the types in
the map, and sets the types as it does after a scan.

=head2 rescan => $bool

Optional. Scan again even when this process scanned the database before.

=head2 autotype => \@types

Optional. The types tried on each field, in order. The default is C<UUID>,
C<JSON>, C<DateTime>, then C<Boolean>. Pass undef to try no types.

=head2 append_autotype => \@types

Optional. More types, tried after C<autotype>.

=head2 types => {$table => {$field => $type}}

Optional. Set a field's type, or remove it with undef.

=head2 type_options => {$type => \%hints}

Optional. Hints for every field of a type. The hint C<format> is a sub that
changes the text sent to the database
(L<DBIx::QuickORM::Manual::ScanOverrides/type_options>). The hint C<generate>
controls when the type generates a primary key
(L<DBIx::QuickORM::Manual::Keys/GENERATED KEYS>). No other hint is accepted.

=head2 column_types => {$name => $db_type}

Optional. Changes the column types that this ORM writes, by common name,
such as C<json> or C<indexed_text>. It applies to a column with a
C<type> and no C<db_type>, in temporary tables and schema building. See
L<DBIx::QuickORM::Manual::Dialects/"Common names"> for the names.

    my $orm = DBIx::QuickORM->new(
        credentials  => \%credentials,
        column_types => {
            decimal      => 'numeric(20,6)',
            indexed_text => {any_mysql => 'varchar(191)'},
            uuid         => undef,
        },
    );

Each value is one of these:

=over 4

=item * A column type, used on every database.

=item * A hash of dialect keys to column types (L<DBIx::QuickORM::Manual::Dialects/DIALECT KEYS>). A database with no entry keeps its own column type.

=item * undef, to skip the name. The ORM then uses the next column type that suits the type, so a UUID column above is C<varchar(36)> on PostgreSQL. It is still C<binary(16)> on databases such as MySQL. To store UUIDs as text on every database, use C<< uuid => 'char(36)' >>.

=back

B<NOTES:>

=over 4

=item 1.

For an ORM class, a name given to C<new()> replaces that name from the C<orm> block. The other names of the block stay.

=item 2.

C<new()> croaks on a key that is not a dialect key. To use the key of a dialect of your own, load its module, or name it in C<dialect>, first.

=item 3.

C<column_types> does not change which types C<autotype> gives to the fields of a database. If you change the column type of C<boolean> or C<uuid>, declare the type of each such field in its table class's C<schema> block or in C<types>. A view that selects such a field needs its own entry in C<types>.

=item 4.

Write common names in lower case.

=back

=head2 time_zone => $zone

Optional. The session time zone, C<UTC> by default. Alias: C<tz>.

=head2 datetime_parsers => \@parsers

Optional. More parsers for date and time text. The C<DateTime> type tries them
when its own parsers cannot read the text. Each is a class or object with a
C<parse_datetime()> method, or a code reference.

=head2 fks => {$table => {$other_table => [\%link, ...]}}

Optional. Foreign keys the database does not declare.

    my $orm = DBIx::QuickORM->new(
        credentials => \%credentials,
        fks         => {posts => {users => [{user_id => 'id'}]}},    # only needed where the database lacks this foreign key
    );

=head2 pks => {$table => \@fields}

Optional. Primary keys for views, and for tables that have no primary key.

=head2 elective => \@tables

Optional. Tables that may be missing from the database.

=head2 omit => {$table => \@fields}

Optional. Fields left out of default selects.

=head2 default_fields => {$table => \@fields}

Optional. The only fields selected by default, plus the primary key.

=head2 auto_omit => {types => \@types, db_types => \@db_types}

Optional. Leave fields of these types out of default selects.

=head2 row_class => $class

Optional. The row class for tables that have no row class set. The default is
L<DBIx::QuickORM::Row>. Pass undef to get hashrefs.

These hashrefs are the row cache's own, so never change them. If you change a
value, later reads such as C<find()> can return the changed value. For hashrefs
that you may change, call C<data_only()> on the handle, or pass
C<< data => 1 >> to a method such as C<find()>.

=head2 row_classes => {$table => $class}

Optional. Row classes for single tables. Pass undef to get hashrefs for a
table. They are the row cache's own, so never change them.

=head2 row_namespace => $namespace

Optional. If a class named after the table exists under this namespace, rows
of that table use it.

=head2 row_class_name => sub { my ($table) = @_; ... }

Optional. A sub that returns the class name for a table under
C<row_namespace> or C<generate_row_classes>. See
L<DBIx::QuickORM::Manual::RowClasses>.

    my $orm = DBIx::QuickORM->new(
        credentials    => \%credentials,
        row_namespace  => 'My::App::Row',
        row_class_name => sub {
            my ($table) = @_;
            return ucfirst($table =~ s/s\z//r);    # rows of users are My::App::Row::User
        },
    );

=head2 generate_row_classes => $namespace | {namespace => $namespace, accessors => $bool}

Optional. Gives each table a row class of its own, and creates the classes
that do not exist. See L</GENERATED ROW CLASSES>.

=over 4

=item * C<< namespace => $namespace >> - Required. The classes are named under this package.

=item * C<< accessors => $bool >> - Optional. When true, the classes the ORM creates get accessors.

=back

=head2 lookup => $class

Optional. The L<lookup table|DBIx::QuickORM::Manual::Glossary/"lookup table">
class, which decides how rows are cached and which copy of a row is current.
The default is C<Identity>, the safest. See L<DBIx::QuickORM::LookupTable>.

=head2 retain_cache => $bool

Optional. When true, every cached row is kept in memory until you call C<clear_cache()>, so repeated C<find()> calls for the same row send no query. A row is also removed when it is deleted, when a bulk write changes its table, or when a transaction that read or wrote it rolls back. The default is false, which keeps a row cached only while your code holds it. Croaks with a C<lookup> class that has no cache, such as C<Scoped> or C<Unchecked>. See L<DBIx::QuickORM::Manual::Caching/HOW LONG ROWS STAY IN CACHE>.

=head2 enforce_canon => $bool

Optional. Refuse writes of rows that are not canonical (L<DBIx::QuickORM::Manual::Glossary/"canonical copy">). Default 1.

=head2 read_back => $mode | {'-default' => $mode, $table => $mode}

Optional. Controls how a row gets updated data after a write. The default is
C<'compat'>. L<DBIx::QuickORM::Manual::ReadBack> describes each mode:

=over 4

=item * C<'compat'> - Reads the row back with C<RETURNING> where the database
has it, and with a C<SELECT> elsewhere. Warns about a write that only works
with C<RETURNING>.

=item * C<'full'> - Reads the row back with C<RETURNING> where the database
has it, and with a C<SELECT> elsewhere. Does not warn.

=item * C<'strict'> - Reads the row back with C<RETURNING> where the database
has it, and with a C<SELECT> elsewhere. Croaks on every database for a write
that only works with C<RETURNING>.

=item * C<'txn'> - Always reads the row back with a C<SELECT>. Croaks on every
database for a write that only works with C<RETURNING>. Use it for a table
that an C<AFTER> trigger changes.

=item * C<'off'>, or any false value - Reads back only a key the database
generated. The row holds the values you gave.

=back

    my $orm = DBIx::QuickORM->new(
        credentials => \%credentials,
        read_back   => {
            '-default' => 'full',
            posts      => 'txn',    # an AFTER trigger changes posts as they are written
        },
    );

=head2 debug => $bool

Optional. Record which call made a row stop being canonical.

=head2 isolation => $level

Optional. The isolation level of outermost transactions, and of the session
for statements outside them. The default is C<'read committed'>, or
C<'server'> on SQLite, DuckDB, Exasol, and the Generic dialect. C<'server'>
leaves the session's level alone. See
L<DBIx::QuickORM::Manual::Transactions/ISOLATION>.

=head2 ping_after => $seconds

Optional, and off by default. Lets a long-running process recover from a lost
connection. If the connection has been idle for this many whole seconds, the
ORM pings it before the next query, and connects again if the ping fails. With
0 it pings before every query. After a query fails, the next query pings too.
The ORM never pings inside a transaction, or while an async query is pending.
See L<DBIx::QuickORM::Manual::Background/LOST CONNECTIONS>.

Croaks if given together with C<dbh>, since the ORM cannot connect again. On
DuckDB or an in-memory SQLite database, C<connection()> croaks if the ping
fails, since the database cannot be opened again.

=head2 dialect => $class_or_object

Optional. A L<DBIx::QuickORM::Dialect> class (loaded when missing) or object
to use in place of the driver's, such as a subclass with your changes.

=head2 sql_builder => $builder

Optional. A L<DBIx::QuickORM::Role::SQLBuilder> class or object.

=head2 where_builders => \@builders

Optional. L<DBIx::QuickORM::Role::WhereBuilder> classes or objects, tried in
order. The default is L<DBIx::QuickORM::WhereBuilder::RawSQL>,
L<DBIx::QuickORM::WhereBuilder::Simple>, then
L<DBIx::QuickORM::WhereBuilder::SQLAbstract>.

=head2 arrays_as => 'in' | 'or'

Optional. Controls how C<where()> writes an arrayref of values under a field.
With C<'in'> it is written as C<IN (...)>. With C<'or'> it is written as
equalities joined by C<OR>. The default is C<'in'>. See C<arrays_as_in()> in
L<DBIx::QuickORM::Handle>.

=head2 like_aggregates => \@names

Optional. Aggregate functions whose result keeps the field's type, like
C<min> and C<max>.

=head2 pool => [\%shared, $name => \%node, ...]

Optional, in place of C<credentials>, C<connect>, or C<dbh>. Lists every
database server (node) the ORM may connect to, and what each one is for.
The ORM's main connection, which runs every write and every read that is not
on a replica handle, goes to a primary or fallback node.

    my $orm = DBIx::QuickORM->new(
        pool => [
            {user => $user, pass => $pass},                         # shared by every node, optional
            east    => {dsn => $east_dsn,    primary  => 1},
            west    => {dsn => $west_dsn,    primary  => 2},
            standby => {dsn => $standby_dsn, fallback => 1, replica => 1},
            reports => {dsn => $reports_dsn, replica  => 1},
            batch   => {connect => \&connect_batch, replica => 1},
        ],
        ping_after => 30,
    );

A node can have these roles:

=over 4

=item * C<< primary => $n >> - The main connection goes to the node with C<< primary => 1 >>. If it is down, the main connection goes to the next primary in number order, then to the fallbacks. At least one node needs C<primary>.

=item * C<< fallback => $n >> - Used for the main connection only when every primary is down. Fallbacks are tried in number order.

=item * C<< replica => 1 >> - C<replica()> on a handle may read from it. See L<DBIx::QuickORM::Manual::Replicas>.

=back

0 or undef means the node does not have the role. See
L<DBIx::QuickORM::Manual::Failover> for when the main connection moves to
another node.

Give each node C<dsn>, C<user>, C<pass>, and C<attrs> (the keys of
C<credentials>), or a C<connect> sub. The optional first hashref holds
C<dsn>, C<user>, C<pass>, and C<attrs> for every node. A node's own keys
replace the shared ones, and C<attrs> are merged key by key.

B<NOTES:>

=over 4

=item 1.

C<credentials>, C<connect>, and C<dbh> make a pool of one node, named C<primary>.

=item 2.

A node with C<connect> uses none of the shared keys. C<new()> croaks if such a node also has C<dsn>, C<user>, C<pass>, or C<attrs>.

=item 3.

C<new()> croaks in these cases:

=over 4

=item * A node has no role, or has both C<primary> and C<fallback>.

=item * Two nodes have the same name, the same C<primary> number, or the same C<fallback> number.

=item * A node has no name, or its name is C<first>, C<any>, or C<rr>.

=item * A node or the shared hashref has an unknown key.

=back

=item 4.

C<new()> opens the main connection, and croaks if no primary or fallback node connects. See C<connect_to> to choose the node, or to connect later. A replica connects when it is first used.

=item 5.

A node is skipped only if its connection fails, or if its C<connect> sub returns nothing. If a node connects but the ORM cannot set up the session there, such as when the server rejects the time zone, the ORM croaks. It does not try the next node, since the same setting would fail there too. For replicas, see L<DBIx::QuickORM::Manual::Replicas/WHEN A REPLICA IS DOWN>.

=item 6.

Every node must use the same driver, and should run the same server version. The ORM learns what the server supports from its first connection.

=item 7.

Set a connect timeout in each node's DSN, such as C<connect_timeout=5> on PostgreSQL, which waits without limit by default. Otherwise the ORM waits on a dead node until the connection attempt fails.

=back

=head2 replica_assignment => 'first' | 'any' | 'rr'

Optional. Chooses the replica node used by C<replica()> with no arguments.
C<'first'> is the default.

=over 4

=item * C<'first'> - The first replica in C<pool> order that is up.

=item * C<'any'> - A random replica that is up.

=item * C<'rr'> - Round robin. Each query moves to the next replica in the list, skipping those that are down.

=back

=head2 connect_to => $name | undef

Optional. Chooses where C<new()> opens the main connection.

    my $orm  = DBIx::QuickORM->new(pool => \@nodes, connect_to => 'reports');    # pinned to reports
    my $idle = DBIx::QuickORM->new(pool => \@nodes, connect_to => undef);        # connects nothing yet

=over 4

=item * Not given (the default) - C<new()> connects to the first primary or fallback node that connects.

=item * C<$name> - C<new()> connects to that node, whatever its roles, and pins the main connection to it. See C<reconnect($name)>.

=item * C<undef> - C<new()> connects nothing. Every call that needs the database croaks until you call C<connect()> or C<reconnect()>.

=back

Croaks if no node has the name.

=head1 GENERATED ROW CLASSES

With C<generate_row_classes>, each table gets a row class of its own, named
after the table under a namespace. The ORM creates the classes that do not
exist, as subclasses of the table's row class. With C<< accessors => 1 >>,
the classes it creates get a method for each field and foreign key.

    my $orm = DBIx::QuickORM->new(
        credentials          => \%credentials,
        generate_row_classes => {namespace => 'My::App::Rows', accessors => 1},
    );

    my $post  = $orm->handle('posts')->one;    # a My::App::Rows::Posts, which isa DBIx::QuickORM::Row
    my $title = $post->title;                  # $post->field('title')

=head2 WHICH CLASS DOES A TABLE GET

Each table uses the first of these that applies:

=over 4

=item 1.

The row class it was given by C<row_classes>, a table class, or the DSL, if
no other table uses that class and that class is not C<row_class>.

=item 2.

The class named after the table under C<row_namespace>, if that class exists.

=item 3.

The class named after the table under the C<generate_row_classes> namespace.

=back

The class name is the namespace plus the table name, with each
C<_>-separated part capitalized. C<user_posts> rows are
C<My::App::Rows::UserPosts>. Use C<row_class_name> to choose other class
names.

=head2 CREATED CLASSES

If the class from step 3 does not exist, the ORM creates it as a subclass of
the table's row class. A table that was given no row class uses
C<row_class> as the parent. If the parent is undef, the table gets no
generated class.

A class that exists and that no ORM created is used as it is.

Created classes are shared by every ORM in the process.

=head2 ACCESSORS ON CREATED CLASSES

L<DBIx::QuickORM::Manual::RowClasses/"GENERATED CLASSES AND ACCESSORS">
describes the accessors.

Pass C<< accessors => 1 >> in C<generate_row_classes> to give every created
class accessors. A created class also gets them, even with
C<< accessors => 0 >>, if its parent class turns them on. A parent does that with
the C<accessors> keyword of L<DBIx::QuickORM::DSL>, or with a
C<qorm_accessors()> method that returns true.

=head2 ORMS THAT SHARE A NAMESPACE

ORMs that name the same namespace share its classes. If two schemas both have
a C<users> table, they share one class, and it gets the accessors for both
versions of the table. To avoid that, give each schema a namespace of its own.
For example, to copy data from an old schema to a new one:

    my $old = My::App->new(credentials => \%old, generate_row_classes => {namespace => 'My::Old::Row', accessors => 1});
    my $new = My::App->new(credentials => \%new, generate_row_classes => {namespace => 'My::New::Row', accessors => 1});

Each created class keeps the parent and the C<accessors> value it was created
with. C<new()> croaks if a later ORM uses the same namespace with another parent
or another C<accessors> value. With C<< connect_to => undef >>, the first
C<connect()> croaks instead. C<offline()> on an ORM class croaks too
(L<DBIx::QuickORM::Manual::SchemaBuilding/OFFLINE ORMS>).

The parent differs if the later ORM sets another C<row_class>, or another row
class for a table whose class is generated. Give that ORM a namespace of its
own.

=cut

my %ARGS;
my @DEFAULT_WHERE_BUILDERS = map { "DBIx::QuickORM::WhereBuilder::$_" } qw/RawSQL Simple SQLAbstract/;

sub new {
    my $class = shift;
    my $self  = bless($class->_new_args(@_), $class);
    my $frame = delete($self->{caller}) // [caller];

    eval { $self->init; 1 } or rethrow_at($frame, "$class->new()", $@);

    return $self;
}

# Returns the arguments of new() in a new hashref.
sub _new_args {
    my $class = shift;
    return {%{$_[0]}} if @_ == 1 && ref($_[0]) eq 'HASH';

    croak "new() takes name => value pairs or one hashref, such as new(dbh => \$dbh)" if @_ % 2;
    return {@_};
}

sub init {
    my $self = shift;

    my @unknown = sort grep { !$ARGS{$_} } keys %$self;
    croak "Unknown argument(s) to new(): " . join(', ' => @unknown) if @unknown;

    # Keep the arguments, so that clone() can build another ORM from them. With a 'dbh' they are not kept, since they
    # would hold the handle open. The scan key tells a clone which cached scan to reuse. clone() passes it on each call,
    # so it is removed before the arguments are kept.
    my $scan_key = delete $self->{_scan_key};
    $self->{+ARGS}     = {%$self} unless exists $self->{dbh};
    $self->{+SCAN_KEY} = $scan_key;
    my $wait = exists($self->{connect_to}) && !defined($self->{connect_to});
    my $to   = delete $self->{connect_to};

    $self->_check_args;
    $self->{+REPLICA_ASSIGNMENT} //= 'first';

    my $offline  = delete $self->{_offline};
    my $internal = delete $self->{_internal};    # an ORM that Process::BuildSchema builds to compile a view
    if ($offline) {
        $self->{+CONNECTOR} = sub { croak "An offline ORM cannot connect to a database" }
    }
    else { $self->_setup_pool }
    $self->_pin($to) if defined $to;
    $self->{+SQL_BUILDER} = $self->_build_sql_builder;
    croak "'ping_after' connects again when a ping fails, which an ORM given a 'dbh' cannot do. Build the ORM with 'connect' or 'credentials' instead" if defined($self->{+PING_AFTER}) && !$offline && !$self->{+_CAN_CONNECT};

    $self->{+WHERE_BUILDERS} = $self->_where_builders("'where_builders'", $self->{+WHERE_BUILDERS} // [@DEFAULT_WHERE_BUILDERS]);

    $self->{+ROW_CLASS} = 'DBIx::QuickORM::Row' unless exists $self->{+ROW_CLASS};
    $self->{+ARRAYS_AS} //= 'in';

    # The '-default' mode of read_back stays on the ORM, which passes it to each new connection. The modes of single
    # tables go into the database map.
    my $read_back = exists($self->{+READ_BACK}) ? $self->{+READ_BACK} : 'compat';
    my %tables    = ('-default' => 'compat', ref($read_back) eq 'HASH' ? %$read_back : ('-default' => $read_back));
    for my $value (values %tables) {
        ($value, my $bad) = DBIx::QuickORM::Connection->_read_back_mode($value);
        croak $bad if $bad;
    }
    $self->{+READ_BACK}        = delete $tables{'-default'};
    $self->{+READ_BACK_TABLES} = \%tables;

    my %settings = map { exists($self->{$_}) ? ($_ => delete $self->{$_}) : () } qw/retain_cache enforce_canon isolation time_zone datetime_parsers dialect/;
    $settings{lookup_class} = $self->_lookup_class(delete $self->{lookup}) if exists $self->{lookup};
    my $given = delete $self->{db_map};
    # The ORM keeps the debug object too, so that its methods can check it without going through the Connection.
    require DBIx::QuickORM::Debug if $self->{+DEBUG};
    $self->{+DEBUG} = $self->{+DEBUG} ? DBIx::QuickORM::Debug->new : undef;
    my $rescan = delete $self->{rescan};
    if ($offline) {
        require DBIx::QuickORM::Connection::Offline;
        # An offline ORM has nothing to ping.
        delete $self->{+PING_AFTER};
        # _setup_map() below changes the map, so set up a copy and leave the given map unchanged for clone().
        my $conn = $self->{+CONNECTION} = DBIx::QuickORM::Connection::Offline->new(%settings, %$offline, db_map => $offline->{db_map}->clone, debug => $self->{+DEBUG}, elective => $self->{+ELECTIVE});
        $self->_setup_map($conn->db_map, 0, $internal);
        $self->{+FINISHED_MAP} = $conn->db_map->shallow_copy;
        delete($self->{_check_map})->($conn->db_map) if $self->{_check_map};
        return;
    }
    $self->{+PENDING} = {settings => \%settings, given => $given, rescan => $rescan, build => delete $self->{_build_schema}, check => delete $self->{_check_map}};
    $self->_first_connect unless $wait;
}

# The part of new() that needs the database. With connect_to => undef, it waits for connect() or reconnect().
sub _first_connect {
    my $self    = shift;
    my $pending = $self->{+PENDING};
    my $given   = $pending->{given};
    my $rescan  = $pending->{rescan};

    my $dbh = $self->_main_dbh;
    # If a later step of the first connect fails, the next attempt must not build the schema again. So a build that
    # succeeds is deleted from $pending, and the next attempt only scans.
    if (my $build = $pending->{build}) {
        $build->($dbh, $self, $pending->{settings});
        delete $pending->{build};
        $rescan = $pending->{rescan} = 1;    # the scan cache may hold a scan made before the schema was built
    }
    # A clone looks up its original's scan in the scan cache (scan_from), so it does not scan while that scan is
    # cached.
    my $map  = defined($given) ? $self->_copy_map($given) : undef;
    my $conn = $self->{+CONNECTION} = $self->_connect($self, $self->{+MAIN_NODE}, %{$pending->{settings}}, debug => $self->{+DEBUG}, db_map => $map, rescan => $rescan, scan_from => $self->{+SCAN_KEY}, dbh => $dbh);

    # If the map setup fails, the ORM is left not connected, so a later connect() runs all of this again.
    my $ok = eval {
        $self->_setup_map($conn->db_map, defined $given);
        $self->{+FINISHED_MAP} = $conn->db_map->shallow_copy;
        $self->{+DRIVER}       = $conn->dbh->{Driver}->{Name};
        $pending->{check}->($conn->db_map) if $pending->{check};
        1;
    };
    unless ($ok) {
        my $err = $@;
        delete @{$self}{+CONNECTION, +TYPE_MAPPER};
        # Leave a handle passed in as dbh open, since the caller owns it.
        $conn->_close('the ORM could not set up its map') if $self->{+_CAN_CONNECT};
        die $err;
    }
    $self->{+SCAN_KEY}  = $conn->_scan_key unless $map;
    $self->{+LAST_USED} = time;
    delete $self->{+PENDING};
    return $conn;
}

=pod

=head1 ATTRIBUTES AND METHODS

The methods are in these groups:

=over 4

=item * L</The connection> - C<connection()>, C<disconnect()>, C<reconnect()>, C<connect()>, C<clone()>, C<ensure_connected()>, C<ping_after()>, C<connected_to()>, C<node_roles()>

=item * L</Settings> - C<db_map()>, C<supports_returning()>, C<set_enforce_canon()>, C<set_datetime_parsers()>, and accessors such as C<enforce_canon()> and C<time_zone()>

=item * L</The row cache> - C<is_canon()>, C<clear_cache()>, C<canon_status()>

=item * L</CRUD operations> - C<insert()>, C<insert_many()>, C<upsert()>, C<upsert_many()>, C<update_row()>, C<cas_update()>, C<delete_row()>, C<refresh_row()>, C<find()>, C<find_or_insert()>, C<vivify()>

=item * L</Following foreign keys> - C<follow_fk()>, C<insert_fk()>, C<insert_many_fk()>

=item * L</Handles and SQL> - C<handle()>, C<do()>

=item * L</Opening a transaction> - C<txn()>

=item * L</Making temporary tables and views> - C<temp_table()>, C<temp_view()>, C<temp_tables()>, C<temp()>

=item * L</Loading types and row classes> - C<require_type()>, C<load_row_class()>

=item * L</Arguments given to new()> - accessors such as C<types()>, C<fks()>, and C<row_class()>

=back

=head2 The connection

=over 4

=item $conn = $orm->connection

Returns the current L<DBIx::QuickORM::Connection>, making a new connection if there is no current one for this process.

B<NOTES:>

=over 4

=item 1.

In a forked child it croaks if the ORM was given a C<dbh>, or on DuckDB or an in-memory SQLite database.

=item 2.

If you passed C<ping_after> to C<new()>, C<connection()> may ping the connection first, and connects again if the ping fails. See C<ping_after> under L</CONSTRUCTION> for when it pings.

=back

=back

=cut

sub connection {
    my $self = shift;

    my $conn = $self->{+CONNECTION};
    # without ping_after, return here, so a query pays one extra test and no clock read
    return $conn if $conn && $conn->pid == $$ && !defined $self->{+PING_AFTER};
    return $self->_slot_connection($self);
}

# A slot is a hash with the keys 'connection' (the Connection) and 'last_used' (its last use). The ORM itself is the
# slot of its main connection, and each replica node is the slot of its replica connection. Returns the slot's
# Connection, and first opens a new one after a fork, a failed ping, or a close. A new main connection goes to a node
# chosen by _main_dbh(). For a replica that cannot connect, this returns (undef, $error).
sub _slot_connection {
    my $self = shift;
    my ($slot) = @_;

    my $main = $slot == $self;
    my $conn = $slot->{+CONNECTION};
    my $pid  = $conn ? $conn->pid : 0;
    if ($pid == $$) {
        my $after = $self->{+PING_AFTER};
        return $conn unless defined $after;
        my ($now, $last) = (time, $slot->{+LAST_USED});
        $slot->{+LAST_USED} = $now;
        # Skip the ping while a transaction is open or an async query is pending. A new connection would run the rest
        # of the transaction outside it, and would lose the pending query.
        return $conn if $now - $last < $after || $conn->_in_use || $conn->_ping;
        if ($main) { $self->_close_connection("'ping_after'", 'the ping before a query failed') }
        else       { $conn->_close('the ping before a query failed') }
    }
    elsif ($pid) {
        my $shared = $conn->dialect->supports_second_connection($conn->dbh);
        $conn->release_inherited;
        croak "This ORM's database cannot be opened by a second connection (an in-memory SQLite database, or DuckDB), so a forked child cannot reconnect" unless $shared;
    }

    croak "This ORM has not connected yet (it was built with connect_to => undef, or by clone()). Call connect() or connect(\$name) first" if $self->{+PENDING};

    $self->{+DEBUG}->note_clear if $main && $self->{+DEBUG};    # the new lookup table holds nothing
    my ($dbh, $err) = $main ? $self->_main_dbh : $self->_node_dbh($slot);
    return (undef, $err) unless defined $dbh;
    my $new = $self->_connect_like($self->{+CONNECTION}, dbh => $dbh, $main ? () : (node => $slot));
    @{$slot}{+CONNECTION, +LAST_USED} = ($new, time);
    return $new;
}

=pod

=over 4

=item $orm->disconnect

Closes the ORM's connection. The ORM stays usable: its next query connects again.

    $orm->disconnect;    # before forking workers, or going idle for a long time

    my $count = $orm->handle('users')->count;    # connects again

B<NOTES:>

=over 4

=item 1.

Open transactions are rolled back and end, even if the database refuses the rollback. Committing one of them croaks, and rolling one back does nothing. If this ends the transaction of a C<txn()> block, the block croaks when it returns, because the rest of the block ran outside any transaction.

=item 2.

If you fetched a row object before the disconnect, C<update()> and C<delete()> on it croak while C<enforce_canon> is on, which it is by default. Call C<refresh()> on the row first.

=item 3.

Temporary tables and views end with the connection. A pending async query is canceled.

=item 4.

Croaks if the ORM was given a C<dbh>, is offline, or uses DuckDB or an in-memory SQLite database, since it could not connect again.

=item 5.

C<disconnect()> also closes every replica's connection. A replica skipped after a failed connect is tried again the next time it is used.

=item 6.

With C<pool>, the next main connection may go to another node. See L<DBIx::QuickORM::Manual::Failover/WHEN THE ORM SWITCHES>.

=back

=item $conn = $orm->reconnect

=item $conn = $orm->reconnect($name)

Replaces the ORM's connection with a new one now, and returns the new L<DBIx::QuickORM::Connection>.

    $orm->reconnect;              # after the database restarted
    $orm->reconnect('reports');   # move the main connection to the node named reports

Open transactions, temporary tables and views, and a pending async query end
with the old connection. See C<disconnect()> for the details. Replicas are
closed too, and each one connects again when it is next used.

No row you fetched before is canonical after a reconnect. Call C<refresh()> on
the row, or use C<cas_update()>, before you write it.

With C<pool> and no name, the new connection goes to the first primary or
fallback node that connects, even when the old connection was on another node.

With a name, the new connection goes to that node, whatever its roles, and the
main connection is pinned there. Whenever the ORM connects again, such as
after a dropped connection or in a forked child, it goes back to that node
only. If the node is down, queries croak instead of moving to another node.
Call C<reconnect()> with no name to end the pin.

Croaks if no node has the name. On an ORM that has not connected yet (see
C<connect_to>), it opens the first connection.

=item $conn = $orm->connect

=item $conn = $orm->connect($name)

Opens the main connection on an ORM that is not connected, such as one built
with C<< connect_to => undef >> or by C<clone()>, and returns the new
L<DBIx::QuickORM::Connection>. With a name, it connects to that node and pins
the main connection there, so the ORM never moves it to another node. With no
name, it connects to the first primary or fallback node that connects.

    my $orm = DBIx::QuickORM->new(pool => \@nodes, connect_to => undef);
    $orm->connect('reports');

Croaks if the main connection is already open. Call C<reconnect($name)> to
move it, or C<disconnect()> and then C<connect($name)>.

=item $copy = $orm->clone

=item $copy = $orm->clone(connect_to => $node, rescan => $bool)

Returns a new ORM with the arguments that C<new()> got for the original, and
no connection. The copy has its own row cache and its own replica connections,
and nothing it does touches the original. Use it to work with another node of
the pool, such as a replica, without connecting to the primary.

    my $reports = $orm->clone;
    $reports->connect('reports');    # never connects the primary

    my $same = $orm->clone(connect_to => 'reports');    # the same in one step

B<Arguments:>

=over 4

=item * connect_to => $node - Optional: The pool node that the copy connects to at once. By default the copy does not connect until you call C<connect()> or C<reconnect()>.

=item * rescan => $bool - Optional: When true, the database is scanned again. By default the copy reuses the original's scan.

=back

To change any other setting, build the ORM with C<new()>.

B<NOTES:>

=over 4

=item 1.

If the original was given C<db_map>, the copy gets that map too.

=item 2.

Settings changed after C<new()>, such as by C<set_enforce_canon()> or C<set_datetime_parsers()>, are not copied.

=item 3.

Rows belong to the ORM that fetched them. Calling C<update()>, C<refresh()>, or C<delete()> on a row from the copy runs through the copy. A row from the original is not canonical in the copy.

=item 4.

The copy never builds the schema. When the original was given C<build_schema> and has not connected yet, connect the original first to build it.

=item 5.

Croaks if the ORM was given a C<dbh>, since the copy would share the handle. Also croaks if the main connection is open to a database that allows no second connection, such as DuckDB or an in-memory SQLite database.

=item 6.

A copy of an offline ORM is offline too.

=back

=item @down = $orm->ensure_connected

Opens and checks every connection ahead of time, so queries do not wait to
connect. Call it when a worker starts, or from your application's own timer,
since the ORM has no timer of its own. It opens the main connection and each
replica connection that is not open, pings the open connections, and replaces any
connection that fails the ping.

    for my $down ($orm->ensure_connected) {
        warn "The replica $down->{replica} is down: $down->{error}";
    }

Returns one hashref per replica that is still down, in C<pool> order. The
C<replica> key holds the replica's name, and the C<error> key holds the error.
Returns an empty list when every replica is up, or when the ORM has no replica nodes.

B<NOTES:>

=over 4

=item 1.

Croaks if no primary or fallback node connects. If the main connection's ping fails, the new main connection goes to the first primary or fallback node that connects, unless the ORM is pinned to a node (see C<reconnect($name)>).

=item 2.

Croaks if a node connects but the ORM cannot set up the session there, such as when the server rejects the time zone. The main connection is checked first, then the replicas in C<pool> order. If the setup fails on a node, the nodes after it are not checked.

=item 3.

C<ensure_connected()> does not ping a connection that has an open transaction or a pending async query.

=item 4.

C<ensure_connected()> also tries the replicas being skipped after a failed connect. If one connects, queries use it again. If it still fails, it stays skipped for another 30 seconds, and no warning is given.

=back

=item $seconds = $orm->ping_after

Returns the C<ping_after> given to C<new()>, or undef if it was not given.

=back

=cut

sub disconnect {
    my $self = shift;
    $self->_close_connection('disconnect()');
    $self->_close_replicas('disconnect()');
    return;
}

sub reconnect {
    my $self = shift;
    croak "reconnect() takes one node name at most" if @_ > 1;
    $self->_pin(@_);
    $self->_close_connection('reconnect()');
    $self->_close_replicas('reconnect()');
    return $self->_open_main;
}

sub connect {
    my $self = shift;
    croak "connect() takes one node name at most" if @_ > 1;
    my $conn = $self->{+CONNECTION};
    croak "An offline ORM has no database connection, so connect() cannot be used" if $conn && $conn->isa('DBIx::QuickORM::Connection::Offline');
    if (defined(my $node = $self->connected_to)) {
        croak "The main connection is already open to the node '$node'. Call reconnect(\$name) to move it, or disconnect() and then connect(\$name)";
    }
    $self->_pin(@_);
    return $self->_open_main;
}

my %CLONE_ARGS = (connect_to => 1, rescan => 1);

sub clone {
    my $self = shift;
    croak "clone() takes key => value pairs" if @_ % 2;
    my %over = @_;
    if (my @bad = sort grep { !$CLONE_ARGS{$_} } keys %over) {
        croak "clone() takes only 'connect_to' and 'rescan', not " . join(', ' => map { "'$_'" } @bad) . ". Build an ORM with other settings with new()";
    }
    my $args    = $self->{+ARGS} or croak "An ORM given a 'dbh' cannot be cloned, since the clone would share the handle. Build the ORM with 'connect' or 'credentials' instead";
    my $conn    = $self->{+CONNECTION};
    my $offline = $conn && $conn->isa('DBIx::QuickORM::Connection::Offline');
    croak "This ORM's database cannot be opened by a second connection (an in-memory SQLite database, or DuckDB), so clone() cannot be used"
        if $conn && !$offline && $conn->pid && !$conn->dialect->supports_second_connection($conn->dbh);

    # The arguments of an ORM class are already merged with its spec, so this calls the base new() for every ORM.
    my %args = %$args;
    delete @args{qw/_build_schema rescan/};
    return ref($self)->DBIx::QuickORM::new(%args, connect_to => undef, %over, _scan_key => $self->{+SCAN_KEY}, caller => [caller]);
}

# Pins the main connection to the named node. With no name, ends the pin.
sub _pin {
    my $self = shift;
    return delete $self->{+PINNED} unless @_;
    my ($name) = @_;
    croak "A node name is required, got undef"            unless defined $name;
    croak "No node is named '$name'" . $self->_node_names unless ($self->{+NODES} // {})->{$name};
    $self->{+PINNED} = $name;
}

# Opens the main connection. The first time, this runs the part of new() that needs the database.
sub _open_main {
    my $self = shift;
    return $self->_first_connect if $self->{+PENDING};
    return $self->connection;
}

sub ensure_connected {
    my $self = shift;
    croak "ensure_connected() takes no arguments" if @_;

    # connection() opens the main connection again when it is closed or was inherited from a parent process.
    my $conn = $self->connection;
    unless ($conn->_in_use || $conn->_ping) {
        $self->_close_connection('ensure_connected()', 'the ping in ensure_connected() failed');
        $self->connection;
    }

    my @down;
    for my $replica (@{$self->{+REPLICAS} // []}) {
        my $open = $replica->{+CONNECTION};
        if ($open && $open->pid == $$) {
            next if $open->_in_use || $open->_ping;
            $open->_close('the ping in ensure_connected() failed');
        }
        my ($new, $err) = $self->_use_replica($replica);
        push @down => {replica => $replica->{name}, error => $err} unless $new;
    }
    return @down;
}

=pod

=over 4

=item $name = $orm->connected_to

Returns the name of the node the main connection is open to, or undef when
it is not open in this process.

    my $node = $orm->connected_to;    # 'east', or 'west' after a failover

An ORM given C<dbh>, C<connect>, or C<credentials> has one node, named
C<primary>.

=item $roles = $orm->node_roles($name)

Returns the roles of a node in C<pool> as a hashref. Roles the node does not
have are left out.

    my $roles = $orm->node_roles('standby');    # {fallback => 1, replica => 1}

Croaks if no node has the name.

=back

=cut

sub connected_to {
    my $self = shift;
    croak "connected_to() takes no arguments" if @_;
    my $conn = $self->{+CONNECTION};
    return undef unless $conn && $conn->pid == $$;
    return $self->{+MAIN_NODE};
}

sub node_roles {
    my $self   = shift;
    my ($name) = @_;
    my $node   = defined($name) ? ($self->{+NODES} // {})->{$name} : undef;
    croak "No node is named '" . ($name // 'undef') . "'" . $self->_node_names unless $node;
    return {map { $node->{$_} ? ($_ => $node->{$_}) : () } qw/primary fallback replica/};
}

# Returns the names of the nodes, as text for an error about an unknown name.
sub _node_names {
    my $self  = shift;
    my @names = sort keys %{$self->{+NODES} // {}};
    return @names ? ". The nodes: " . join(', ' => @names) : '';
}

=pod

=head2 Settings

=over 4

=item $map = $orm->db_map

Returns the L<DBIx::QuickORM::Map> of the current connection, including its temporary tables and views.

=item \%types = $orm->column_types

Returns the C<column_types> hashref given to C<new()>, or undef if it was not given.

=item $class = $orm->lookup_class

Returns the full name of the lookup table class as a string, L<DBIx::QuickORM::LookupTable::Identity> by default.

=item $bool = $orm->retain_cache

Returns true if cached rows are kept even when your code no longer holds them.

=item $bool = $orm->enforce_canon

Returns true if writes outside a transaction croak for row data that is not canonical. Inside a transaction they always croak for it, unless you pass C<< enforce_canon => 0 >> to the write.

=item $orm->set_enforce_canon($bool)

Sets whether writes outside a transaction croak for row data that is not canonical.

=item $debug = $orm->debug

Returns the L<DBIx::QuickORM::Debug> object if you passed C<< debug => 1 >> to C<new()>, or undef if you did not.

=item $mode = $orm->read_back

Returns the C<read_back> mode used for tables that do not set their own. The default is C<'compat'>. The modes set for single tables are in the database map. See L<DBIx::QuickORM::Manual::ReadBack>.

=item $bool = $orm->supports_returning($op => $table)

Tells you whether the ORM can use C<RETURNING> for a kind of write on a table.
Returns 1 if it can, and 0 if it cannot. Use it when your code must work
differently on databases without C<RETURNING>.

    if ($orm->supports_returning(insert => 'logs')) {
        $orm->insert(logs => \%log, read_back => 'full');
    }
    else {
        $orm->insert(logs => \%log, read_back => 'off');    # logs has no primary key to read the row by
    }

B<Arguments:>

=over 4

=item 1.

$op - Required: The kind of write: C<insert>, C<update>, C<upsert> or C<delete>. Use C<insert> for C<insert_many()>, C<update> for C<update_row()>, and C<upsert> for C<upsert_many()>.

=item 2.

$table - Required: The table's name.

=back

=item $level = $orm->isolation

Returns the isolation level of outermost transactions and of the session, as a lowercase string, or undef if it was not set.

=item $zone = $orm->time_zone

Returns the session time zone name as a string, C<UTC> by default.

=item \@parsers = $orm->datetime_parsers

Returns an arrayref of the extra parsers tried by the DateTime type. It is empty by default.

=item $orm->set_datetime_parsers(\@parsers)

Replaces the extra parsers tried by the DateTime type with a copy of C<\@parsers>. It loads each class, and croaks if a class is not a usable parser.

B<NOTES:>

=over 4

=item 1.

A value read before the call keeps the parsers it was read with.

=back

=back

=cut

sub db_map            { $_[0]->connection->db_map }
sub lookup_class      { $_[0]->connection->lookup_class }
sub retain_cache      { $_[0]->connection->retain_cache }
sub enforce_canon     { $_[0]->connection->enforce_canon }
sub set_enforce_canon { $_[0]->connection->set_enforce_canon($_[1]) }
sub isolation         { $_[0]->connection->isolation }

# Code written for v0.000039 may read this setting. Multi-statements are never on.
sub multi_statements { 0 }

sub supports_returning {
    my $self = shift;
    my ($op, $table) = @_;
    croak "supports_returning() takes 'insert', 'update', 'upsert' or 'delete', then a table name" unless @_ == 2 && defined($op) && $op =~ m/^(?:insert|update|upsert|delete)\z/ && defined($table);
    my $conn = $self->connection;
    my $t    = $conn->db_map->table_ref($table) or croak "The table '$table' is not in the database map" . $self->_absent_note($table);
    return $conn->_supports_returning($op => $t);
}

sub time_zone        { $_[0]->connection->time_zone }
sub datetime_parsers { $_[0]->connection->datetime_parsers }

sub set_datetime_parsers {
    my $self  = shift;
    eval { $self->connection->set_datetime_parsers(@_); 1 } or rethrow_at([caller], 'set_datetime_parsers()', $@);
}

=pod

=head2 The row cache

=over 4

=item $bool = $orm->is_canon($table, $row_or_data)

Returns true when the row data is the ORM's canonical copy of that row.

B<Arguments:>

=over 4

=item 1.

$table - Required: Table name.

=item 2.

$row_or_data - Required: A row object, or row data (a hashref).

=back

    my $found = $orm->find(users => $id);
    my $yes   = $orm->is_canon(users => $found);    # true

B<NOTES:>

=over 4

=item 1.

The lookup table decides which copy is canonical (see L<DBIx::QuickORM::LookupTable>).

=back

=item $orm->clear_cache

=item $orm->clear_cache($table)

=item $orm->clear_cache($table => $pk)

Forgets the cached rows: all of them, one table's, or one row's.

B<Arguments:>

=over 4

=item 1.

$table - Optional: Table name.

=item 2.

$pk - Optional: A primary key, in any form C<find()> takes.

=back

    $orm->clear_cache(users => $id);

    my $held = $orm->is_canon(users => $found);    # false
    $found->refresh;                                # canonical again

B<NOTES:>

=over 4

=item 1.

C<clear_cache()> does not change the rows kept by a handle that already ran its query. Call C<clear()> on the handle to run the query again.

=item 2.

Croaks if the table is not in the database map.

=back

=back

=head3 canon_status

=over 4

=item $status = $orm->canon_status($table, $row_or_data)

Returns undef while the row data is canonical. Otherwise it returns a hashref
with the reason in its C<cause> key.

B<Arguments:>

=over 4

=item 1.

$table - Required: Table name.

=item 2.

$row_or_data - Required: A row object, or row data (a hashref).

=back

    my $one = $orm->find(users => $id);
    my $two = $orm->handle('users')->fields(['name'])->where({id => $id})->only;

    my $why = $orm->canon_status(users => $one);    # {cause => 'replaced', ...}

The C<cause> key holds one of these values:

=over 4

=item * C<replaced> - Another copy of the row became canonical, through a write, a key change, or a read that found other values or fetched fewer fields. Without C<debug>, this is also the cause for a row that was read without the row cache while another copy is canonical.

=item * C<not_cached> - The row was read without the row cache or before a reconnect or a fork, or the row cache was cleared. C<update()> and C<delete()> on a handle also clear the rows of their table. Without C<debug>, this is also the cause when another copy became canonical and is gone now. Your code no longer holds that copy, or its transaction rolled back.

=item * C<cache_cleared> - You cleared this row with C<< clear_cache($table => $pk) >>, or a delete of this row was rolled back. Without C<debug>, the cause is C<not_cached>.

=item * C<txn> - The row data was read before the open transaction began.

=item * C<deleted> - The row was deleted, or a read found that it no longer exists.

=item * C<key_lost> - The primary key is unknown. You set the key with C<sql()> and the database could not return it, an insert stored the key as C<NULL>, or an insert reported no row. After an insert that reported no row, the row may or may not be in the database.

=item * C<not_in_db> - The row data came from C<vivify()>, or its insert was rolled back.

=item * C<rolled_back> - The row data was read or written in a transaction or savepoint that rolled back, or whose outcome is unknown.

=back

B<NOTES:>

=over 4

=item 1.

With debug enabled, the hashref also reports the problematic call when it is known. The C<by> key holds it for C<deleted>, C<key_lost>, C<replaced> and C<cache_cleared>, and the C<last_clear> key holds it for C<not_cached>.

=back

For more details see L<DBIx::QuickORM::Manual::Caching>.

=back

=cut

sub is_canon     { my $self = shift; $self->connection->is_canon(@_) }
sub canon_status { my $self = shift; $self->connection->canon_status(@_) }

sub clear_cache {
    my $self = shift;
    my ($table, @pk) = @_;
    my $conn = $self->connection;
    croak "The table '$table' is not in the database map" . $self->_absent_note($table) if defined($table) && !$conn->db_map->table_ref($table);
    my $lookup = $conn->lookup;
    return $lookup->forget(@_) unless @pk;
    return $lookup->forget($table, $conn->_plain($conn->_pk_values($table, $pk[0])));
}

=pod

=head2 CRUD operations

    my $row  = $orm->insert(users => {name => 'Hal'});                 # a row object
    my $data = $orm->insert(users => {name => 'Ida'}, data => 1);      # row data, a hashref
    my $hash = $orm->find(users => $id, row_class => undef);           # row data too
    my $own  = $orm->find(users => $id, data => 1, canonical => 1);    # the row cache's own hash

    $orm->insert(users => {name => 'Jan'});    # in void context nothing is read back

    use DBIx::QuickORM::Value qw/raw/;

    $orm->insert(users => {name => 'Kay', prefs => {theme => 'dark'}});                # deflated to JSON text
    $orm->insert(users => {name => 'Lee', prefs => raw('{"theme":"dark"}')});          # sent as given
    $orm->insert(users => {name => 'Mo',  prefs => '{"theme":"dark"}'}, raw => 1);    # sent as given

These methods take the options below: C<insert()>, C<insert_many()>,
C<upsert()>, C<upsert_many()>, C<update_row()>, C<refresh_row()>, C<find()>,
C<find_or_insert()>, C<insert_fk()>, and C<insert_many_fk()>.

=over 4

=item * row_class => $class - Optional: Build the row with this class. Pass undef for row data.

=item * data => $bool - Optional: Return row data, a plain hashref, instead of a row. The call then ignores C<row_class>.

=item * canonical => $bool - Optional: With row data, return the row cache's own hash instead of a copy. The write methods accept that hash. Never change it. Croaks if you pass it without C<< data => 1 >> or C<< row_class => undef >>.

=item * raw => $bool - Optional: Send the values as given, without deflating them.

=back

B<NOTES:>

=over 4

=item 1.

Row data from C<< data => 1 >> or C<< row_class => undef >> is a shallow copy of the row cache's hash, so you may change it. The copy is not canonical, so the write methods croak on it under C<enforce_canon>.

=item 2.

Without C<data> or C<row_class>, the rows use the table's row class. If the table has no row class, they use the default from C<row_class()> on the ORM. If that class is undef, the call returns the row cache's own hashes. Never change them.

=item 3.

The values sent are deflated by their field's type. Croaks if given a reference for a field without a type. To override C<raw> for one value, wrap the value in a marker, such as C<raw()> or C<inflated()> (L<DBIx::QuickORM::Value>). Objects with C<qorm_deflate()> deflate themselves, even with C<< raw => 1 >>.

=item 4.

In void context these methods do their work and return nothing. After an insert, nothing is read back. After C<update_row()> or a single-row C<upsert()>, the row is still read back, so the row object that you passed to C<update_row()> stays current. L<DBIx::QuickORM::Manual::ReadBack/VOID INSERTS> lists two exceptions for C<upsert()>.

=item 5.

If given a row object, C<update_row()> and C<refresh_row()> return that same object, holding the new data.

=back

For more details see L<DBIx::QuickORM::Manual::RowData>, and
L<DBIx::QuickORM::Manual::ReadBack> for how a row gets updated data after a
write, and for what stays committed when an error comes after the write.

=over 4

=item $row = $orm->insert($table => \%fields)

=item \%data = $orm->insert($table => \%fields, data => 1)

=item $row = $orm->insert($table => \%fields, %OPTS)

Inserts one row and returns it.

B<Arguments:>

=over 4

=item 1.

$table - Required: Table name.

=item 2.

\%fields - Required: The values, at least one.

=back

=over 4

=item * raw => $bool - Optional: Send the values as given, without deflating them.

=item * data => $bool - Optional: Return a copy of the row data (a hashref), not a row.

=item * canonical => $bool - Optional: With row data, return the row cache's own hash instead of a copy.

=item * row_class => $class - Optional: Build the row with this class. Pass undef for the row data.

=item * read_back => $mode - Optional: Controls how the row gets updated data after the write, for this call only. See L<DBIx::QuickORM::Manual::ReadBack>.

=item * void => $bool - Optional: Return nothing. Void context does the same.

=back

    my $ann = $orm->insert(users => {name => 'Ann', prefs => {theme => 'dark'}});

    $orm->insert(users => {name => 'Cy'});    # in void context nothing is read back

B<NOTES:>

=over 4

=item 1.

If you leave out the primary key, the key field's type may generate it. A UUID key gets a version 7 UUID.

=back

For more details see L<DBIx::QuickORM::Manual::Values>.

=back

=cut

sub insert {
    my $self = shift;
    $self->_primitive(insert => @_);
}

=pod

=over 4

=item \@rows = $orm->insert_many($table => \@rows)

=item $count = $orm->insert_many($table => \@rows, count => 1)

=item \@rows = $orm->insert_many($table => \@rows, %OPTS)

Inserts many rows and returns an arrayref of the new rows.

B<Arguments:>

=over 4

=item 1.

$table - Required: Table name.

=item 2.

\@rows - Required: Hashrefs of values, every one with the same fields.

=back

=over 4

=item * count => $bool - Optional: Return how many rows went in. Nothing is read back.

=item * raw => $bool - Optional: Send the values as given, without deflating them.

=item * data => $bool - Optional: Return copies of the row data (hashrefs), not rows.

=item * canonical => $bool - Optional: With row data, return the row cache's own hashes instead of copies.

=item * row_class => $class - Optional: Build the rows with this class. Pass undef for the row data.

=item * savepoint => $bool - Optional: Inside a transaction, pass 0 to skip the savepoint around the insert. Default 1.

=item * read_back => $mode - Optional: Controls how the rows get updated data after the write, for this call only. See L<DBIx::QuickORM::Manual::ReadBack>.

=item * void => $bool - Optional: The same as C<count>.

=back

    # these two work on every database
    $orm->insert_many(users => [{name => 'Ola'}, {name => 'Pia'}]);
    my $count = $orm->insert_many(users => [{name => 'Rae'}, {name => 'Sol'}], count => 1);    # 2

    # getting rows back without giving their keys needs a database with RETURNING
    my $rows = $orm->insert_many(users => [{name => 'Tam'}, {name => 'Uma'}], read_back => 'full');

B<NOTES:>

=over 4

=item 1.

When the insert takes more than one statement, either every row goes in or none does.

=item 2.

To get the rows back, give every row its whole primary key, or use a database with C<RETURNING>. A key that the ORM generates, such as a UUID, counts as given. The ORM cannot use C<RETURNING> on MySQL, Oracle, and Exasol, or for SQL Server tables with triggers. There the call croaks before it writes if a row lacks its key.

=item 3.

If you leave out the keys on a database with C<RETURNING>, the call works but warns, because it would croak on the other databases. Pass C<< read_back => 'full' >> to turn the warning off.

=item 4.

With C<< read_back => 'off' >> you can leave out the keys on every database. Without C<RETURNING>, the returned rows then have no primary key.

=item 5.

C<< savepoint => 0 >> is safe only if you roll back the whole transaction when the insert fails. Without the savepoint a failure can leave some rows in, and PostgreSQL aborts the transaction.

=back

For more details see L<DBIx::QuickORM::Manual::BulkInsert>.

=back

=cut

sub insert_many {
    my $self = shift;
    $self->_primitive(insert_many => @_);
}

=pod

=over 4

=item $row = $orm->upsert($table => \%fields)

=item $row = $orm->upsert($table => \%fields, by => \@fields)

=item $row = $orm->upsert($table => \%fields, %OPTS)

Writes a row by a unique key. If no row has the C<by> values, it inserts the
row. Otherwise it updates the stored row. Returns the stored row.

B<Arguments:>

=over 4

=item 1.

$table - Required: Table name.

=item 2.

\%fields - Required: The values to insert, including every C<by> field.

=back

=over 4

=item * by => \@fields - Optional: The fields of the primary key or of one unique key, in any order. The default is the primary key.

=item * update => \@fields - Optional: If a stored row has the same C<by> values (a conflict), change only these fields, to their values in C<\%fields>. The default is every field in C<\%fields> except the C<by> fields and the primary key.

=item * update => \%values - Optional: On a conflict, set these fields to these values. In C<sql()>, write a field as C<table.field> to read the stored value.

=item * update => [] - Optional: On a conflict, leave the stored row as it is.

=item * raw => $bool - Optional: Send the values in C<\%fields>, and in a hashref C<update>, as given, without deflating them.

=item * void => $bool - Optional: Return nothing. Void context does the same.

=item * data => $bool - Optional: Return a copy of the row data, not a row.

=item * canonical => $bool - Optional: With row data, return the row cache's own hash instead of a copy.

=item * row_class => $class - Optional: Build the row with this class. Pass undef for the row data.

=item * read_back => $mode - Optional: Controls how the row gets updated data after the write, for this call only. See L<DBIx::QuickORM::Manual::ReadBack>.

=item * retry => $count - Optional: Sends the C<INSERT> again, up to C<$count> more times, when a conflict changes nothing and the row is then not found when read back. Another session may have deleted it, or a trigger may have skipped the insert. The default is 0. See L<DBIx::QuickORM::Manual::Upsert/WHEN THE STORED ROW DISAPPEARS>.

=back

    my $ann = $orm->upsert(users => {email => 'ann@example.com', name => 'Ann'}, by => ['email']);

    # the same email, so the stored row gets the new name
    $ann = $orm->upsert(users => {email => 'ann@example.com', name => 'Ann B'}, by => ['email']);

These calls use the three forms of C<update>:

    use DBIx::QuickORM::Value qw/sql/;

    my $post = $orm->insert(posts => {user_id => $ann->field('id'), title => 'Hello'});
    my $id   = $post->field('id');

    my %post = (id => $id, user_id => $ann->field('id'), title => 'Hi');

    $orm->upsert(posts => \%post, update => ['title']);
    $orm->upsert(posts => \%post, update => {views => sql('posts.views + 1')});
    $orm->upsert(posts => \%post, update => []);

B<NOTES:>

=over 4

=item 1.

Croaks before writing in these cases:

=over 4

=item * No fields are given.

=item * The C<by> fields are not the primary key or a unique key.

=item * A C<by> value is missing, undef, or C<sql()>.

=item * The C<update> option includes a C<by> field, or is an empty hashref.

=item * An arrayref C<update> includes a field that is not in C<\%fields>.

=item * The C<update> option sets a primary key field with C<sql()>, without C<< void => 1 >> and outside void context.

=item * The C<retry> option is not a whole number of 0 or more.

=back

=item 2.

Nothing reports whether the row was inserted or updated.

=item 3.

On some databases, and for some tables, C<upsert()> reads the row first, which takes extra queries. The result is the same. See L<DBIx::QuickORM::Manual::Upsert/HOW EACH DATABASE RUNS AN UPSERT>.

=item 4.

In void context, or with C<< void => 1 >>, the C<update> option may set a primary key field with C<sql()>. The row is then not read back, and row objects you already fetched from the table are no longer canonical.

    $orm->upsert(
        users  => {email => 'ann@example.com', name => 'Ann'},
        by     => ['email'],
        update => {id => sql('users.id + 1000')},
    );

=item 5.

If another session deletes the stored row while C<upsert()> runs, or a trigger skips the insert, the call can croak. See L<DBIx::QuickORM::Manual::Upsert/WHEN THE STORED ROW DISAPPEARS>.

=item 6.

If the row was written but is not found when read back, C<upsert()> returns it with C<was_deleted()> true instead of croaking. This happens when a trigger changes a C<by> field, or another session deletes the row first. The row holds the values you gave. C<upsert_many()> does the same for each such row.

=back

For more details see L<DBIx::QuickORM::Manual::Upsert>.

=back

=cut

sub upsert {
    my $self = shift;
    $self->_primitive(upsert => @_);
}

=pod

=over 4

=item $rows = $orm->upsert_many($table => \@rows)

=item $rows = $orm->upsert_many($table => \@rows, %OPTS)

=item $count = $orm->upsert_many($table => \@rows, count => 1)

Writes many rows by a unique key. For each row, it inserts the row if no
stored row has the same C<by> values. Otherwise it updates the stored row.
Returns an arrayref of the stored rows, in input order.

B<Arguments:>

=over 4

=item 1.

$table - Required: Table name.

=item 2.

\@rows - Required: The rows to write. Every row gives the same fields, including every C<by> field.

=back

=over 4

=item * by => \@fields - Optional: The fields of the primary key or of one unique key, in any order. The default is the primary key.

=item * update => \@fields - Optional: If a stored row has the same C<by> values (a conflict), change only these fields, to each row's own values. The default is every given field except the C<by> fields and the primary key.

=item * update => \%values - Optional: On a conflict, set these fields to these values, the same for every row.

=item * update => [] - Optional: On a conflict, leave the stored row as it is.

=item * raw => $bool - Optional: Send the values in C<\@rows>, and in a hashref C<update>, as given, without deflating them.

=item * count => $bool - Optional: Return the number of rows given instead of the rows.

=item * void => $bool - Optional: Return nothing. Void context does the same.

=item * savepoint => $bool - Optional: Inside an open transaction, write the rows in a savepoint. The default is 1.

=item * read_back => $mode - Optional: Controls how the rows get updated data after the write, for this call only. See L<DBIx::QuickORM::Manual::ReadBack>.

=item * data => $bool - Optional: Return copies of the row data, not rows.

=item * canonical => $bool - Optional: With row data, return the row cache's own hashes instead of copies.

=item * row_class => $class - Optional: Build the rows with this class. Pass undef for the row data.

=back

    my $rows = $orm->upsert_many(
        users => [
            {email => 'ann@example.com', name => 'Ann C'},
            {email => 'cy@example.com',  name => 'Cy'},
        ],
        by => ['email'],
    );

B<NOTES:>

=over 4

=item 1.

Croaks before writing in these cases:

=over 4

=item * The rows give different fields.

=item * Two rows have the same C<by> values.

=item * The C<by> fields are not the primary key or a unique key.

=item * A C<by> value is missing, undef, or C<sql()>.

=item * The C<update> option includes a C<by> field, or is an empty hashref.

=item * An arrayref C<update> includes a field that is not in the rows.

=item * The C<update> option sets a primary key field with C<sql()>, without C<count> or C<< void => 1 >> and outside void context.

=back

=item 2.

With C<count>, C<void>, or in void context, row objects you already fetched from the table are no longer canonical, since any of them may have been updated.

=item 3.

When the call returns rows, or sends more than one statement, it runs in one transaction.

=item 4.

When C<upsert()> would read the row first instead of sending one C<INSERT>, C<upsert_many()> writes the rows one at a time, which takes more queries.

=item 5.

C<< savepoint => 0 >> is safe only if you roll back the whole transaction when the write fails. Without the savepoint a failure can leave some rows written, and PostgreSQL aborts the transaction.

=item 6.

A row that is not found when read back comes back with C<was_deleted()> true. This includes a row that the statement did not change, if another session deleted it before the read. That row is still read back, because the statement wrote other rows.

=back

For more details see L<DBIx::QuickORM::Manual::Upsert>.

=back

=cut

sub upsert_many {
    my $self = shift;
    $self->_primitive(upsert_many => @_);
}

=pod

=over 4

=item $row = $orm->update_row($table, $row_or_data, \%changes)

=item $row = $orm->update_row($table, $row_or_data, \%changes, %OPTS)

Updates the row with that primary key and returns it. Returns undef when no
row matched.

B<Arguments:>

=over 4

=item 1.

$table - Required: Table name.

=item 2.

$row_or_data - Required: A row object (which takes the new data), or row data.

=item 3.

\%changes - Required: The new values, at least one.

=back

=over 4

=item * cas => \@fields - Optional: Write only if these fields still hold the row data's values. Otherwise return undef.

=item * auto_cas => $bool - Optional: Use C<cas> on every changed field that is present in the row data.

=item * enforce_canon => $bool - Optional: Pass 0 to write row data that is not canonical.

=item * raw => $bool - Optional: Send the values as given, without deflating them.

=item * data => $bool - Optional: Return a copy of the row data, not a row.

=item * canonical => $bool - Optional: With row data, return the row cache's own hash instead of a copy.

=item * row_class => $class - Optional: Build the row with this class.

=item * read_back => $mode - Optional: Controls how the row gets updated data after the write, for this call only. See L<DBIx::QuickORM::Manual::ReadBack>.

=back

    $orm->update_row(users => $ann, {name => 'Anne'});

    # writes only if email still holds what $ann read
    my $done = $orm->update_row(users => $ann, {email => 'anne@example.com'}, auto_cas => 1);

Some databases, such as MySQL, cannot return a primary key that you set with
C<sql()>. On those, C<update_row()> croaks before it writes. With
C<< read_back => 'off' >>, it writes, and the row loses its key. After that,
reading a primary key field croaks, and so does any attempt to fetch, update, or
delete the row. C<pk()> on the row returns undef for each key field. With debug
enabled, the error reports the call that lost the key.

    use DBIx::QuickORM::Value qw/sql/;

    # on MySQL, $moved has no id
    my $moved = $orm->update_row(users => $ann, {id => sql('id + 1000')}, read_back => 'off');

B<NOTES:>

=over 4

=item 1.

C<update()> on a row does the same write.

=item 2.

Inside a transaction, C<enforce_canon> defaults to true. Outside a transaction, it defaults to C<enforce_canon()> on the ORM.

=back

=back

=cut

sub update_row {
    my $self = shift;
    $self->_primitive(update_row => @_);
}

=pod

=over 4

=item \%data = $orm->cas_update($table, \%data, \%changes)

=item $row = $orm->cas_update($table, $row, \%changes, cas => \@fields)

Writes the changes only if the changed fields in the database still have the
values in the row data. With C<cas>, it compares the fields that you list
instead. If a value differs, or the row is gone, it writes nothing and returns
undef.

B<Arguments:>

=over 4

=item 1.

$table - Required: Table name.

=item 2.

$row_or_data - Required: A row object, or any hashref holding the primary key and the compared fields.

=item 3.

\%changes - Required: The new values.

=back

=over 4

=item * cas => \@fields - Optional: The fields to compare, instead of the changed ones.

=item * raw => $bool - Optional: Send the changes as given, without deflating them.

=item * row_class => $class - Optional: Build the row with this class.

=item * canonical => $bool - Optional: Given a hashref, return the row cache's own hash instead of a copy.

=item * read_back => $mode - Optional: Controls how the row gets updated data after the write, for this call only. See L<DBIx::QuickORM::Manual::ReadBack>. Nothing is read on a conflict.

=back

    my ($cy) = $orm->handle('users')->where({name => 'Cy'})->bare->all;

    my $renamed = $orm->cas_update(users => $cy, {name => 'Cyrus'}, canonical => 1);    # undef if the name changed

B<NOTES:>

=over 4

=item 1.

The row data need not be canonical.

=item 2.

The row data's values are compared as the database returned them, without deflating them.

=back

=back

=cut

my %CAS_UPDATE_ARGS = map { $_ => 1 } qw/cas canonical raw row_class read_back/;

my $FAIL = sub { my ($frame, $msg) = @_; $frame //= user_call(); $frame ? croak_at($frame, $msg)                          : croak($msg) };
my $WARN = sub { my ($frame, $msg) = @_; $frame //= user_call(); $frame ? warn("$msg at $frame->[1] line $frame->[2].\n") : carp($msg) };

sub cas_update {
    my $self = shift;
    return $self->_cas_update(undef, @_);
}

# cas_update() on a row object passes its caller's frame, so every error here, including a refused read_back mode,
# reports that caller's line.
sub _cas_update {
    my $self = shift;
    my ($frame, $table, $row, $changes, @args) = @_;
    $FAIL->($frame, "cas_update() needs a hashref of at least one change") unless ref($changes) eq 'HASH' && %$changes;
    $FAIL->($frame, "Odd number of options to cas_update()") if @args % 2;
    my %params  = @args;
    my @unknown = sort grep { !$CAS_UPDATE_ARGS{$_} } keys %params;
    $FAIL->($frame, "Unknown argument(s) to cas_update(): " . join(', ' => @unknown) . ". It takes: " . join(', ' => sort keys %CAS_UPDATE_ARGS)) if @unknown;

    $FAIL->($frame, "cas_update() needs a field to compare (an empty list would write unconditionally)") if ref($params{cas}) eq 'ARRAY' && !@{$params{cas}};

    my $data = blessed($row) && $row->can('row_data') ? $row->row_data : $row;
    if (ref($data) eq 'HASH' && DBIx::QuickORM::RowState->state($data)) {
        my $reason = DBIx::QuickORM::RowState->blocked($data) && $self->connection->_blocked_reason($data);
        $FAIL->($frame, $reason ? "Cannot call cas_update() on the row: $reason" : "Cannot call cas_update() on a row that is not in the database. Insert it first");
    }

    # The row data is compared as fetched, so only the changes are deflated.
    $changes = $self->connection->deflate($table, $changes) unless delete $params{raw};

    my $cas  = $params{cas} // [keys %$changes];
    my @back = blessed($row) || exists $params{row_class} ? () : (data => 1);
    return $self->_primitive($frame ? [$frame, 'cas_update'] : (), update_row => $table, $row, $changes, %params, @back, cas => $cas, enforce_canon => 0, raw => 1);
}

=pod

=over 4

=item $count = $orm->delete_row($table, $row_or_data)

=item $count = $orm->delete_row($table, $row_or_data, enforce_canon => $bool, raw => $bool)

Deletes the row with that primary key and returns how many rows it deleted (0 or 1).

B<Arguments:>

=over 4

=item 1.

$table - Required: Table name.

=item 2.

$row_or_data - Required: A row object, or row data.

=back

=over 4

=item * enforce_canon => $bool - Optional: Pass 0 to delete a row whose data is not canonical. Inside a transaction the default is 1. Outside a transaction it is C<enforce_canon()> on the ORM.

=item * raw => $bool - Optional: Use the key as given, without deflating it.

=back

    my $gone = $orm->delete_row(users => $renamed);    # 1

B<NOTES:>

=over 4

=item 1.

C<was_deleted()> returns true for row objects holding this row data, even when no row matched.

=back

=back

=cut

sub delete_row { my $self = shift; $self->_delete_row([caller], @_) }

# delete_row() on a handle also calls this, with its caller's frame, so option errors report the user's line.
sub _delete_row {
    my $self = shift;
    my ($frame, $table, $row, @opts) = @_;
    croak_at($frame, "Odd number of options to delete_row()") if @opts % 2;
    if (my $unknown = $self->connection->_unknown_params(delete_row => {@opts})) { croak_at($frame, "Unknown argument(s) to delete_row(): $unknown") }
    return $self->connection->delete_row($table, $row, @opts);
}

=pod

=over 4

=item $row = $orm->refresh_row($table, $row_or_pk)

=item $row = $orm->refresh_row($table, $row_or_pk, %OPTS)

Returns the row with that primary key, or undef if no row has that key. If the
row is in the row cache and has every field asked for, no query is sent. Pass
C<< cache => 0 >> to read the database.

B<Arguments:>

=over 4

=item 1.

$table - Required: Table name.

=item 2.

$row_or_pk - Required: A row object (which takes the new data), row data, or a primary key.

=back

=over 4

=item * cache => $bool - Optional: Pass 0 to always read the database.

=item * db => $bool - Optional: Pass 0 to never read the database.

=item * fields => \@fields - Optional: The fields to read, besides the primary key. If the row in the row cache has all of them, you get that whole row, with any other fields it has. Pass C<< cache => 0 >> to read only these fields from the database.

=item * raw => $bool - Optional: Use the key as given, without deflating it.

=item * data => $bool - Optional: Return a copy of the row data, not a row.

=item * canonical => $bool - Optional: With row data, return the row cache's own hash instead of a copy.

=item * row_class => $class - Optional: Build the row with this class.

=back

    my $fresh  = $orm->refresh_row(users => $id, cache => 0);    # always a query
    my $cached = $orm->refresh_row(users => $id, db    => 0);    # never a query

B<NOTES:>

=over 4

=item 1.

You may pass a row of another table or another ORM. Only its key values are used, and its values are never changed. The call then returns a different row object.

=back

=back

=cut

sub refresh_row {
    my $self = shift;
    my ($table, $key, @args) = @_;
    $self->_primitive(refresh_row => $table, $self->_key_source($table, $key), @args);
}

=pod

=over 4

=item $row = $orm->find($table, $pk)

=item \%data = $orm->find($table, $pk, data => 1)

=item $row = $orm->find($table, $pk, %OPTS)

Returns the row with that primary key, or undef if no row has that key. If the
row is in the row cache and has every field asked for, no query is sent. You
then get the row as this ORM last read or wrote it, even if another session has
changed it since. Pass C<< cache => 0 >> to read the database.

B<Arguments:>

=over 4

=item 1.

$table - Required: Table name.

=item 2.

$pk - Required: A primary key in any form (see L<DBIx::QuickORM::Manual::Keys>).

=item 3.

%OPTS - Optional: The options of C<refresh_row()>.

=back

    my $user = $orm->find(users => $id);
    my $none = $orm->find(users => -1);    # undef

B<NOTES:>

=over 4

=item 1.

You may pass a row of another table or another ORM. Only its key values are used, and its values are never changed.

=back

=back

=cut

sub find {
    my $self = shift;
    my ($table, $pk, @args) = @_;
    $pk = $self->_key_source($table, $pk) if ref $pk;
    if (blessed($pk) && $pk->can('row_data')) {
        $pk = $pk->row_data;
        push @args => (raw => 1);    # a row object holds its key in database form
    }
    return $self->_primitive([undef, 'find'], refresh_row => $table, $pk, @args) if (ref($pk) && ref($pk) ne 'ARRAY') || (@args && !(@args == 2 && $args[0] eq 'row_class'));

    # Fast path for the values of a key with no option but row_class. It skips the argument handling in _primitive().
    my @build = @args ? $self->_row_class_opt({@args}) : ();
    my $out   = $self->connection->refresh_row($table, $pk);
    return unless defined wantarray;
    return $self->_row($table, $out, @build);
}

# Returns the key to look up for a key passed to find(), find_many(), or refresh_row(). The state of a row object or row
# data may change only when it belongs to this ORM and table: a row object of this ORM and table, or row data that is
# canonical here. Any other row only supplies key values, so it is replaced by an arrayref of them, or by the only one.
sub _key_source {
    my $self = shift;
    my ($table, $key) = @_;
    return $key unless ref $key;

    my $row = blessed($key) && $key->can('row_data') ? $key      : undef;
    my $orm = $row          && $row->can('orm')      ? $row->orm : undef;
    return $key if $orm && $orm == $self && ($row->table // '') eq ($table // '');
    my $data = $row ? $row->row_data : $key;
    return $key unless ref($data) eq 'HASH';

    # Return the key unchanged when the key normalizer will croak on it, which happens for a table with no primary key or
    # row data missing a key value. Rolled-back and key-lost row data also stays unchanged, so the later fetch croaks.
    my $t  = defined($table) ? $self->db_map->table_ref($table) : undef;
    my $pk = $t && $t->{pk};
    return $key unless $pk && @$pk;
    return $key if grep { !defined $data->{$_} } @$pk;
    return $key if DBIx::QuickORM::RowState->blocked($data);
    # is_canon() croaks on a key value it cannot build a lookup key from, such as a marker. Then the key is replaced by
    # its key fields, and the key normalizer handles the marker. A hash of nothing but the key is not checked when the
    # lookup table holds rows, since the key would find that same hash there.
    my $conn     = $self->connection;
    my $only_key = keys(%$data) == @$pk && $conn->lookup->caches;
    local $@;
    return $key if !$only_key && !$row && eval { $conn->is_canon($table, $key) };
    my @values = @$data{@$pk};
    return @values == 1 && !ref($values[0]) ? $values[0] : \@values;
}

=pod

=over 4

=item $row = $orm->find_or_insert($table => \%fields)

=item $row = $orm->find_or_insert($table => \%fields, by => \@fields)

=item $row = $orm->find_or_insert($table => \%fields, %OPTS)

Create the row if it does not exist, otherwise fetch it. The row is looked up
by its C<by> fields.

B<Arguments:>

=over 4

=item 1.

$table - Required: Table name.

=item 2.

\%fields - Required: The values to insert. They hold every C<by> field.

=back

=over 4

=item * by => \@fields - Optional: The fields to find by. Default: the primary key.

=item * raw => $bool - Optional: Send the values as given, C<by> values included, without deflating them.

=item * data => $bool - Optional: Return a copy of the row data, not a row.

=item * canonical => $bool - Optional: With row data, return the row cache's own hash instead of a copy.

=item * row_class => $class - Optional: Build the row with this class.

=item * read_back => $mode - Optional: Controls how a row it inserts gets updated data after the write, for this call only. See L<DBIx::QuickORM::Manual::ReadBack>.

=back

    # Gil keeps the name Gil the second time, because only the by fields are compared
    my $gil = $orm->find_or_insert(
        users => {name => 'Gil', email => 'gil@example.com'},
        by    => ['email'],
    );
    my $same = $orm->find_or_insert(
        users => {name => 'Someone', email => 'gil@example.com'},
        by    => ['email'],
    );

B<NOTES:>

=over 4

=item 1.

If another process inserts the row first, C<find_or_insert()> finds that row. For that to work, the C<by> fields need a unique key.

=item 2.

Croaks if more than one row matches, or if a C<by> value is undef.

=item 3.

Inside a transaction at C<repeatable read>, C<find_or_insert()> does not see a row that another session inserted after the transaction's snapshot was taken. The insert then fails on the unique key, and C<find_or_insert()> dies with that error (L<DBIx::QuickORM::Manual::Dialects/TRANSACTIONS>).

=back

=back

=cut

sub find_or_insert { my $self = shift; $self->_find_or_insert([caller], @_) }

=pod

=over 4

=item $row = $orm->vivify($table => \%fields)

=item $row = $orm->vivify($table => \%fields, row_class => $class)

Returns a new row that is not in the database yet. Call C<insert()> on the row to write it.

B<Arguments:>

=over 4

=item 1.

$table - Required: Table name.

=item 2.

\%fields - Required: The values. May be empty.

=back

=over 4

=item * row_class => $class - Optional: Build the row with this class. Pass undef for the row data.

=back

    my $ivy = $orm->vivify(users => {name => 'Ivy'});
    $ivy->modify({email => 'ivy@example.com'});    # still nothing written
    $ivy->insert;                                  # now in the database

=back

=cut

sub vivify {
    my $self = shift;
    my ($table, $fields, @args) = @_;
    croak "vivify() needs a table and a hashref of fields" unless defined($table) && ref($fields) eq 'HASH';
    croak "Odd number of options to vivify()" if @args % 2;
    my %opts  = @args;
    my @build = $self->_row_class_opt(\%opts);
    croak "Unknown argument(s) to vivify(): " . join(', ' => sort keys %opts) . ". It takes: row_class" if %opts;

    my $data = $self->connection->deflate($table, $fields);
    DBIx::QuickORM::RowState->mark_vivified($data);
    # the vivified hash is the caller's own, so it is not copied
    return $self->_row($table, $data, @build, canonical => 1);
}

=pod

=head2 Following foreign keys

=over 4

=item $h = $orm->follow_fk($table, $row_or_data, $other_table)

=item $h = $orm->follow_fk($table, $row_or_data, $other_table, link => \%link)

=item $h = $orm->follow_fk($table, $row_or_data, $other_table, via => \%via)

Returns a handle on C<$other_table> for the rows linked to this row by a
foreign key, in either direction.

B<Arguments:>

=over 4

=item 1.

$table - Required: The row's table.

=item 2.

$row_or_data - Required: A row object, or row data.

=item 3.

$other_table - Required: The table to follow to.

=back

=over 4

=item * link => {$our_field => $their_field} - Optional: The foreign key to follow, needed when more than one foreign key links the two tables.

=item * via => {$our_field => $their_field} - Optional: Fields to follow that are not linked by a declared foreign key.

=back

    my $author = $orm->follow_fk(posts => $post, 'users')->only;
    my @posts  = $orm->follow_fk(users => $author, 'posts')->all;

B<NOTES:>

=over 4

=item 1.

Narrow the handle with C<and()>. C<where()> would replace the link.

=item 2.

C<one()> and C<only()> can return a row from the row cache without a query, and that row can be out of date. To read the database, call C<ignore_cache()> on the handle. See L<DBIx::QuickORM::Manual::Caching/READS>.

=back

For more details see L<DBIx::QuickORM::Manual::ForeignKeys>.

=back

=cut

sub follow_fk { my $self = shift; $self->_follow_fk([caller], @_) }

=pod

=over 4

=item $row = $orm->insert_fk($table, $row_or_data, $other_table, \%fields)

=item \@rows = $orm->insert_many_fk($table, $row_or_data, $other_table, @fields)

=item $row = $orm->insert_fk($table, $row_or_data, $other_table, %OPTS, \%fields)

Inserts rows into C<$other_table> that point at this row, filling in their
foreign key fields. C<insert_fk()> inserts one row and returns it.
C<insert_many_fk()> inserts several rows and returns an arrayref of them, or
their count with C<< count => 1 >>.

B<Arguments:>

=over 4

=item 1.

$table - Required: The row's table.

=item 2.

$row_or_data - Required: A row object, or row data.

=item 3.

$other_table - Required: The table to insert into.

=item 4.

\%fields - Required: The new row's values, without the linked fields.

=item 5.

%OPTS - Optional: The C<link> and C<via> options of C<follow_fk()>, and any option of C<insert()> or C<insert_many()>. The C<read_back> option controls how the rows get updated data after the write, for this call only. See L<DBIx::QuickORM::Manual::ReadBack>.

=back

    my $one   = $orm->insert_fk(users => $author, 'posts', {title => 'One'});
    my $count = $orm->insert_many_fk(users => $author, 'posts', count => 1, {title => 'A'}, {title => 'B'});    # 2

=back

=cut

sub insert_fk      { my $self = shift; $self->_insert_fk([caller], insert      => @_) }
sub insert_many_fk { my $self = shift; $self->_insert_fk([caller], insert_many => @_) }

=pod

=head2 Handles and SQL

=over 4

=item $h = $orm->handle($table)

=item $h = $orm->handle(\[$sql, @binds])

=item $h = $orm->handle($source)

Returns a L<DBIx::QuickORM::Handle> over a table, an SQL query, or a source
object.

B<Arguments:>

=over 4

=item 1.

$what - Required: One of these:

=over 4

=item * C<$table> - A table name.

=item * C<\$sql> or C<\[$sql, @binds]> - An SQL query.

=item * C<$source> - A L<DBIx::QuickORM::Role::Source> object, such as a temporary table.

=back

=back

    my @drafts = $orm->handle('posts')->where({status => 'draft'})->all;
    my @named  = $orm->handle(\['SELECT id, name FROM users WHERE id > ?', 0])->all;

B<NOTES:>

=over 4

=item 1.

The binds of an SQL query are not deflated, and its rows can never be written through the ORM.

=item 2.

Do not end an SQL query with a semicolon. Methods such as C<one()>, C<count()>, and C<where()> put the query in a subquery, where a semicolon is a syntax error.

=back

=back

=cut

sub handle {
    my $self = shift;
    croak "handle() takes one argument: a table name, \\\$sql, \\[\$sql, \@binds], or a source. Put a condition in where(), such as handle('users')->where({id => 1})" if @_ > 1;
    my ($what) = @_;

    my $type = ref($what);
    my $source =
          blessed($what) && $what->DOES('DBIx::QuickORM::Role::Source') ? $what
        : $type eq 'SCALAR'                        ? DBIx::QuickORM::Source::Query->new(sql => $$what)
        : $type eq 'REF' && ref($$what) eq 'ARRAY' ? DBIx::QuickORM::Source::Query->new(sql => $$what->[0], binds => [@{$$what}[1 .. $#$$what]])
        : $type || !defined($what)                 ? croak "handle() takes a table name, \\\$sql, \\[\$sql, \@binds], or a source"
        : $self->db_map->table_ref($what)          ? $self->_table_source($what)
        :                                            croak "The table '$what' is not in the database map" . $self->_absent_note($what);

    return bless({orm => $self, source => $source}, 'DBIx::QuickORM::Handle');
}

=pod

=over 4

=item $rows = $orm->do($sql)

=item $rows = $orm->do($sql, \@binds, %options)

Sends SQL that returns no rows, such as a C<SET> or an C<UPDATE>, and returns
the number of rows affected. It returns C<'0E0'> if no row was affected, and
-1 if the database does not report a count, the same values that C<do()> in
L<DBI> returns.

B<Arguments:>

=over 4

=item 1.

$sql - Required: The SQL to send.

=item 2.

\@binds - Optional: The values to bind. Pass undef or C<[]> for none.

=back

B<Options:>

=over 4

=item * caller => \@frame - Optional: The place that a string error reports, as a frame from C<caller()>. The default is the line that called C<do()>.

=item * attrs => \%attrs - Optional: Attributes for C<prepare()> on the database handle.

=back

    $orm->do("SET statement_timeout = '30s'");
    my $rows = $orm->do('UPDATE posts SET views = 0 WHERE user_id = ?', [$id]);

B<NOTES:>

=over 4

=item 1.

If the ORM has no open connection, it connects first. If you passed C<ping_after> to C<new()>, it may ping the database first, and connects again if the ping fails (see C<ping_after> under L</CONSTRUCTION>).

=item 2.

Binds are sent as given, without deflation, since they belong to no field. Mark bytes with C<binary()> (L<DBIx::QuickORM::Manual::Values/THE binary() MARKER>). Croaks if given any other marker.

=item 3.

Croaks if given an unknown option, an option list of odd length, or binds that are not an arrayref. Croaks while an async query is pending on the connection, or after a statement in the open transaction failed.

=item 4.

The ORM does not track changes made by the SQL, such as changed rows, session settings, or a transaction opened with C<BEGIN>. For example, after C<SET TIME ZONE> the ORM keeps using its own time zone, and after C<BEGIN> it does not know a transaction is open. You may send such SQL, but if the ORM then misbehaves, that is your responsibility. Open transactions with C<txn()>.

=item 5.

After SQL that changes rows, row objects you already fetched keep their old values, and C<find()> may return them without a query. Call C<clear_cache()> so that C<find()> reads the row from the database, and call C<refresh()> on row objects you still hold.

=item 6.

Pass values as binds, not as text in C<$sql>. Interpolated text can add more statements on PostgreSQL and SQL Server, and on MySQL and MariaDB if your connection turns multi-statements on. Bound values cannot. On SQLite only the first statement runs (L<DBIx::QuickORM::Manual::Dialects/SQL WITH SEVERAL STATEMENTS>).

=item 7.

For SQL that returns rows, use C<handle(\[$sql, @binds])>. To prepare a statement handle of your own, call C<prepare()> on C<< $orm->connection->dbh >>.

=item 8.

A string error reports the line that called C<do()>, or the C<caller> frame if you pass one. Database errors stay L<DBIx::QuickORM::Exception::DB> objects.

=back

=back

=cut

sub do {
    my $self = shift;
    croak "do() takes its binds as an arrayref and its options as name => value pairs" if @_ > 2 && @_ % 2;
    my ($sql, $binds, %opts) = @_;
    my $frame = delete($opts{caller}) // [caller];
    my $rows;
    eval { $rows = $self->connection->do($sql, $binds, %opts); 1 } or rethrow_at($frame, 'do()', $@);
    return $rows;
}

=pod

=head2 Opening a transaction

=over 4

=item @result = $orm->txn(sub { my $txn = shift; ... })

=item $txn = $orm->txn

=item @result = $orm->txn(retry => $n, isolation => $level, sub { ... })

Opens a transaction as a L<DBIx::QuickORM::Txn>, or a savepoint if a
transaction is already open. If you pass a block, it runs the block and
returns the block's result.

B<Arguments:>

=over 4

=item 1.

sub { ... } - Optional: The block. The transaction commits when it returns and rolls back on an exception. Pass it first or last.

=back

=over 4

=item * retry => $n - Optional: Run the block up to C<$n> more times after a retriable error.

=item * isolation => $level - Optional: C<'read committed'>, C<'repeatable read'>, C<'serializable'>, C<'read uncommitted'>, C<'snapshot'> (SQL Server only), or C<'server'>. The default is the C<isolation> given to C<new()>. If that was not given, the default is C<'read committed'>, or C<'server'> on SQLite, DuckDB, Exasol, and the Generic dialect.

=item * caller => \@frame - Optional: The line that warnings and errors report as the start of the transaction, as a frame from C<caller()>. The default is the line that called C<txn()>.

=back

    my $txn = $orm->txn;
    $orm->insert(users => {name => 'Kim'});
    $txn->commit;

    my $count = $orm->txn(
        isolation => 'serializable',
        sub { $orm->handle('users')->count },
    );

B<NOTES:>

=over 4

=item 1.

Croaks if given C<retry> or C<isolation> for a nested transaction.

=item 2.

SQLite, DuckDB, Exasol, and the Generic dialect cannot set an isolation level, so C<isolation> croaks there unless it is C<'server'>.

=item 3.

DuckDB and Exasol have no savepoints, so C<txn()> croaks there when a transaction is already open. With the Generic dialect it croaks too, unless you set the dialect's C<savepoints> option.

=back

For more details see L<DBIx::QuickORM::Manual::Transactions>.

=back

=cut

sub txn {
    my $self = shift;
    my $code = ref($_[0]) eq 'CODE' ? shift : (@_ % 2 && ref($_[-1]) eq 'CODE') ? pop : undef;
    croak "txn() takes one block, first or last, and name => value pairs" if @_ % 2;
    my %opts = @_;
    return $self->connection->txn($code ? $code : (), %opts, caller => $opts{caller} // [caller]);
}

=pod

=head2 Making temporary tables and views

=over 4

=item $temp = $orm->temp_table(%OPTS, sub { ... })

=item $temp = $orm->temp_table(%OPTS, \%columns)

=item $temp = $orm->temp_table(%OPTS, $what)

Creates a temporary table and returns its
L<DBIx::QuickORM::Source::Table::Temp>.

B<Arguments:>

=over 4

=item 1.

$what - Optional, first or last: One of these:

=over 4

=item * C<sub { ... }> - A block that describes the table.

=item * C<\%columns> - Column names, each with the arguments accepted by C<add_column()> in L<DBIx::QuickORM::SchemaBuilder::Table>. This form needs no DSL.

=item * C<$handle> or C<\[$select, @binds]> - A query to fill the table from.

=item * C<\$create_sql> - The statement that creates the table.

=back

Without C<$what>, it returns a L<DBIx::QuickORM::SchemaBuilder::Table::Temp> and creates nothing yet. Describe the table on that object, then call C<build()> on it.

=back

=over 4

=item * name => $name - Optional: The table name. The default is a generated name. Required with C<\$create_sql>.

=item * pk => \@fields - Optional: The primary key. With C<\%columns> the table is created with it. With a handle or a SELECT only the ORM uses it. Croaks if given with a block or C<\$create_sql>.

=back

    my $pairs = $orm->temp_table(
        pk => ['user_id', 'post_id'],
        {
            user_id => {db_type => 'integer', not_null => 1},
            post_id => {db_type => 'integer', not_null => 1},
        },
    );

    my $mine = $orm->temp_table(
        name => 'mine',
        pk   => ['id'],
        \['SELECT id, title FROM posts WHERE user_id = ?', $id],
    );

    my $scratch = $orm->temp_table(
        name => 'scratch',
        \'CREATE TEMPORARY TABLE scratch (k TEXT PRIMARY KEY, v TEXT)',
    );

B<NOTES:>

=over 4

=item 1.

When the table is filled from a query, the database picks the column types and copies no key.

=item 2.

With C<\%columns>, the columns are created in name order. Use a block for another order.

=item 3.

With C<\%columns>, give the key with C<pk> or with C<primary_key> on its columns, not both.

=item 4.

Give one statement in C<\$create_sql>. What happens to several statements depends on the database (L<DBIx::QuickORM::Manual::Dialects/SQL WITH SEVERAL STATEMENTS>).

=item 5.

C<temp_table()> currently works on PostgreSQL, MySQL, MariaDB, SQLite, and DuckDB. Other dialects may add support later.

=item 6.

Open a transaction with C<txn()>. The ORM does not know about a C<BEGIN> that you send yourself, and C<temp_table()> may commit it.

=back

=item $temp = $orm->temp_view(%OPTS, $handle)

=item $temp = $orm->temp_view(%OPTS, \[$select, @binds])

Creates a temporary view and returns its L<DBIx::QuickORM::Source::Table::Temp>.

B<Arguments:>

=over 4

=item 1.

$handle or \$select or \[$select, @binds] - Required, first or last: The view's query.

=back

=over 4

=item * name => $name - Optional: The view name. The default is a generated name.

=item * pk => \@fields - Optional: The fields that identify a row.

=back

    my $popular = $orm->temp_view(
        name => 'popular',
        pk   => ['id'],
        \['SELECT id, title FROM posts WHERE views > ?', 100],
    );

B<NOTES:>

=over 4

=item 1.

The binds are written into the view as literals.

=item 2.

C<temp_view()> currently works on PostgreSQL, SQLite, and DuckDB. MySQL and MariaDB have no temporary views. Other dialects may add support later.

=back

=item @names = $orm->temp_tables

=item $count = $orm->temp_tables

Returns the names of the current connection's temporary tables and views, sorted. In scalar context, returns how many there are.

    my @names = $orm->temp_tables;
    my $count = $orm->temp_tables;

=item $temp = $orm->temp($name)

Returns the L<DBIx::QuickORM::Source::Table::Temp> of a temporary table or
view. Croaks for any other name.

B<Arguments:>

=over 4

=item 1.

$name - Required: The table or view name.

=back

    $orm->temp('popular')->drop;

For more details see L<DBIx::QuickORM::Manual::TempTables>.

=back

=cut

my $TEMP_COUNT = 0;

sub temp_table {
    my $self  = shift;
    my $temp;
    eval { $temp = $self->_temp_table(0, $self->_temp_args(temp_table => @_)); 1 } or rethrow_at([caller], 'temp_table()', $@);
    return $temp;
}

sub temp_view {
    my $self  = shift;
    my $temp;
    eval { $temp = $self->_temp_view(0, $self->_temp_args(temp_view => @_)); 1 } or rethrow_at([caller], 'temp_view()', $@);
    return $temp;
}

# The definition (a block, \%columns, a handle, or a SQL reference) comes first or last, and the rest are options.
sub _temp_args {
    my $self = shift;
    my ($method, @args) = @_;
    croak "$method() takes a SELECT as \\[\$sql, \@binds], not a plain arrayref" if @args % 2 && ref($args[0]) eq 'ARRAY';

    # The definition is a reference or undef. It is never an arrayref, which is the value of 'pk'.
    my $what = @args % 2 ? (ref($args[0]) || !defined($args[0]) ? shift(@args) : pop(@args)) : undef;
    return ($what, @args) unless ref($args[0]) || (defined($what) && (!ref($what) || ref($what) eq 'ARRAY'));

    my $kinds = $method eq 'temp_view' ? "a handle, \\\$select, or \\[\$select, \@binds]" : "a block, \\%columns, a handle, \\[\$select, \@binds], or \\\$create_sql";
    croak "$method() takes its definition first or last, and name => value options. A definition is $kinds";
}

sub temp_tables { $_[0]->connection->temp_names }

sub temp {
    my $self   = shift;
    my ($name) = @_;
    my $conn   = $self->connection;
    my $kind   = $conn->temp_kind($name) or croak "'$name' is not a temporary table or view of the current connection" . $conn->_gone_note($name);
    return DBIx::QuickORM::Source::Table::Temp->new(orm => $self, table => $name, db_map => $conn->db_map, kind => $kind, connection => $conn);
}

=pod

=head2 Loading types and row classes

=over 4

=item $class = $orm->require_type($type)

=item $class = $orm->require_type($type, $context)

Returns the class for a type name, loading it when needed.

B<Arguments:>

=over 4

=item 1.

$type - Required: A type name: C<JSON>, or C<+My::Type> for a full class name.

=item 2.

$context - Optional: Where the type was given: an option, such as C<types>, or a field, such as C<field 'tags' of the table 'users'>. The error message includes it if the class cannot be loaded.

=back

    my $class = $orm->require_type('JSON');    # 'DBIx::QuickORM::Type::JSON'

=back

=cut

sub require_type {
    my $self = shift;
    my ($type, $context) = @_;

    my $class = $type  =~ m/^\+(.+)$/ ? $1 : "DBIx::QuickORM::Type::$type";
    my $valid = $class =~ m/^\w+(?:::\w+)*$/;
    return $class if $valid && $class->can('deflate');

    my ($of) = ($context // '') =~ m/^(column|field|computed field) /;
    my $what = $of ? "The $context has the type '$type', which" : defined($context) ? "'$context' names the type '$type', which" : "The type '$type'";
    return $class if $valid && load_class($what, $class, 1);

    # The class does not exist. Likely mistakes are a type of the database in 'type', and a full class name without '+'.
    my $hint = ($of // '') eq 'column' ? "'type' takes a class that converts values, and 'db_type' takes a type of the database. " : '';
    croak "$hint$what is not a valid type name" unless $valid;
    $hint .= "The type name '$type' stands for $class. Write '+$type' for the class $type itself. " if $type =~ m/^\w.*::/;
    load_class("$hint$what", $class);
    return $class;
}

=pod

=over 4

=item $orm->load_row_class($class)

Loads a row class unless it already has C<new()>. Croaks if it cannot be loaded.

B<Arguments:>

=over 4

=item 1.

$class - Required: Class name.

=back

    $orm->load_row_class('DBIx::QuickORM::Row');

=back

=cut

sub load_row_class {
    my $self = shift;
    my ($class) = @_;

    croak "The row class '$class' is not a valid package name" unless $class =~ m/^\w+(?:::\w+)*\z/;
    load_class("The row class '$class'", $class)               unless $class->can('new');
}

=pod

=head2 Arguments given to new()

=over 4

=item $class = $orm->row_class

Returns the default row class name as a string. The default is L<DBIx::QuickORM::Row>. Returns undef when rows are hashrefs by default.

=item \%classes = $orm->row_classes

Returns the C<row_classes> hashref given to C<new()>, mapping table names to row classes, or undef if it was not given.

=item $namespace = $orm->row_namespace

Returns the C<row_namespace> package name given to C<new()> as a string, or undef if it was not given.

=item $code = $orm->row_class_name

Returns the C<row_class_name> code reference given to C<new()>, or undef if it was not given.

=item \%generate = $orm->generate_row_classes

Returns the C<generate_row_classes> argument given to C<new()> as a hashref, C<< {namespace => $namespace, accessors => 1 or 0} >>, or undef if it was not given.

=item \%omit = $orm->omit

Returns the C<omit> hashref given to C<new()>, mapping table names to the fields left out of default selects, or undef if it was not given.

=item \%fields = $orm->default_fields

Returns the C<default_fields> hashref given to C<new()>, mapping table names to the fields selected by default, or undef if it was not given.

=item \%auto_omit = $orm->auto_omit

Returns the C<auto_omit> hashref given to C<new()>, holding the C<types> and C<db_types> lists, or undef if it was not given.

=item \%types = $orm->types

Returns the C<types> hashref given to C<new()>, mapping table names to field types, or undef if it was not given.

=item \%options = $orm->type_options

Returns the C<type_options> hashref given to C<new()>, mapping type names to field hints, or undef if it was not given.

=item \@types = $orm->autotype

Returns the C<autotype> arrayref of type names given to C<new()>, or undef if it was not given, even though a default list applies.

=item \@types = $orm->append_autotype

Returns the C<append_autotype> arrayref of type names given to C<new()>, or undef if it was not given.

=item \%fks = $orm->fks

Returns the C<fks> hashref of extra foreign keys given to C<new()>, or undef if it was not given.

=item \%pks = $orm->pks

Returns the C<pks> hashref of extra primary keys given to C<new()>, or undef if it was not given.

=item \@tables = $orm->elective

Returns the C<elective> arrayref of table names given to C<new()>, or undef if it was not given.

=item $builder = $orm->sql_builder

Returns the L<DBIx::QuickORM::Role::SQLBuilder> object, built from the C<sql_builder> given to C<new()> or from L<DBIx::QuickORM::SQLBuilder::SQLAbstract> by default.

=item \@builders = $orm->where_builders

Returns an arrayref of the L<DBIx::QuickORM::Role::WhereBuilder> classes or objects, in the order they are tried.

=item $as = $orm->arrays_as

Returns the C<arrays_as> setting, C<'in'> or C<'or'>. The default is C<'in'>.

=item $code = $orm->connector

Returns the code reference that returns a new DBI handle each time it is called, built from C<credentials> or C<connect>. With C<dbh>, it returns that handle once and croaks after.

=item \@names = $orm->like_aggregates

Returns the C<like_aggregates> arrayref of function names given to C<new()>, or undef if it was not given.

=back

=cut

# The methods that add rows. The other two, update_row() and refresh_row(), take a row.
my %ADDS_ROWS  = map { $_ => 1 } qw/insert insert_many upsert upsert_many/;
my $BUILD_ARGS = [qw/canonical data row_class/];                              # the options that _row_class_opt() takes out

# An optional first argument, [$frame, $name, $how], comes from a caller with its own method name (find(), _insert_fk(),
# find_or_insert(), a row's writes). Errors then name that method, and croak at $frame if the caller holds the user's.
# $how is what _read_back_how() already returned for the write, so it does not warn twice.
sub _primitive {
    my $self = shift;
    my ($frame, $name, $how) = ref($_[0]) eq 'ARRAY' ? @{shift()} : ();
    my ($method, $table, $arg, @args) = @_;
    $name //= $method;

    my @changes = $method eq 'update_row' ? (shift @args) : ();
    $FAIL->($frame, "Odd number of options to $name()") if @args % 2;
    my %opts = @args;
    $FAIL->($frame, "$name() takes 'count' or 'data', not both") if $opts{count} && exists $opts{data} && $method =~ m/_many\z/;
    my $data  = delete $opts{data};
    my @build = $self->_row_class_opt(\%opts, $data);
    my $void  = !defined wantarray;
    my $adds  = $ADDS_ROWS{$method};
    $opts{void} = 1 if $void && $adds;
    # options are checked here, so the error names the caller's line
    my $conn = $self->connection;
    if (my $unknown = $conn->_unknown_params($method, \%opts, $BUILD_ARGS)) { $FAIL->($frame, "Unknown argument(s) to $name(): $unknown") }
    # checked here too, because the Connection would name refresh_row() in an error of find()
    $FAIL->($frame, "$name() needs 'cache' or 'db' to be true") if !($opts{db} // 1) && !($opts{cache} // 1);

    # How the rows come back is decided here, so a refusal or a warning names the caller's line.
    if ($method ne 'refresh_row') {
        my $rows = !$adds ? \@changes : ref($arg) eq 'ARRAY' ? $arg : [$arg];
        $opts{_read_back_how} = $how // $self->_read_back_how($conn, $frame, $name, $method, $table, \%opts, $rows);

        # Row data from a rolled-back transaction is not inserted, from the row or from its hash.
        my $dead = $adds && DBIx::QuickORM::RowState->insert_refused(@$rows);
        $FAIL->($frame, "$name() cannot write " . (ref($arg) eq 'ARRAY' ? 'one of the rows' : 'the row') . ": " . $conn->_blocked_reason($dead)) if $dead;
    }

    my $row = !$adds && blessed($arg) && $arg->can('row_data') ? $arg : undef;
    $FAIL->($frame, "A row object passed to $name() must take new data with set_row_data(). Pass \$row->row_data instead")
        if $row && (!$row->can('set_row_data') || $row->isa('DBIx::QuickORM::AggregateRow'));

    my $out = $conn->$method($table, $arg, @changes, %opts);
    $row->set_row_data($out) if $row && $out;

    return if $void;
    return $out unless ref $out;

    if (ref($out) eq 'ARRAY') {
        my $build = $self->_row_builder($table, @build) or return $out;
        return [map { defined($_) ? $build->($_) : undef } @$out];
    }

    return $row if $row && !$data;
    return $self->_row($table, $out, @build);
}

sub _read_back_how {
    my $self = shift;
    my ($conn, $frame,   @args)    = @_;
    my ($how,  $refused, $warning) = $conn->_read_back(@args);
    $FAIL->($frame, $refused) if $refused;
    if ($warning) { $frame ? warn("$warning at $frame->[1] line $frame->[2].\n") : carp($warning) }
    return $how;
}

my %FIND_OR_INSERT_ARGS = map { $_ => 1 } qw/by data canonical raw row_class read_back/;

sub _find_or_insert {
    my $self = shift;
    my ($frame, $table, $fields, @args) = @_;
    croak_at($frame, "Odd number of options to find_or_insert()") if @args % 2;
    my %opts = @args;

    my @unknown = sort grep { !$FIND_OR_INSERT_ARGS{$_} } keys %opts;
    croak_at($frame, "Unknown argument(s) to find_or_insert(): " . join(', ' => @unknown) . ". It takes: " . join(', ' => sort keys %FIND_OR_INSERT_ARGS)) if @unknown;
    croak_at($frame, "find_or_insert() needs the fields as a hashref") unless ref($fields) eq 'HASH';
    my $conn = $self->connection;
    croak_at($frame, "find_or_insert() needs a table name") unless defined($table) && !ref($table);
    my $t     = $conn->db_map->table_ref($table) || croak_at($frame, "The table '$table' is not in the database map" . $self->_absent_note($table));
    my @build = $self->_row_class_opt(\%opts, $opts{data});

    my $by = $opts{by} // $t->{pk} // croak_at($frame, "find_or_insert() needs 'by': the table '$table' has no primary key");
    croak_at($frame, "'by' must be a non-empty arrayref of field names") unless ref($by) eq 'ARRAY' && @$by;
    my @missing = grep { !exists $fields->{$_} } @$by;
    croak_at($frame, "find_or_insert() looks for the row by its primary key, unless 'by' names other fields, and the given fields have no " . join(', ' => map { "'$_'" } @missing) . ". Add the value, or name other fields with 'by'") if @missing;

    $conn->_check_fields($table, $t, sort keys %$fields);
    my $where = $conn->_deflate($table, $t, {map { $_ => $fields->{$_} } @$by}, $opts{raw});
    my @bad   = grep { !defined($where->{$_}) || is_sql($where->{$_}) } @$by;
    croak_at($frame, "find_or_insert() needs a defined value that is not sql() for each 'by' field: (" . join(', ' => @bad) . ")") if @bad;

    # This runs before the find, so a refusal or a warning does not depend on whether the find returns a row.
    my $how = $self->_read_back_how($conn, $frame, 'find_or_insert', insert => $table, {%opts, void => !defined wantarray}, [$fields]);

    my $find = sub {
        # A program's own builders may narrow every query, so they write this one. The connection is asked for each
        # time, since the ORM may reconnect after a failed insert.
        my $found = $self->_default_builders ? $self->connection->_find_by($table, $where) : [$self->handle($table)->data_only(canonical => 1)->where($where)->all];
        croak_at($frame, "find_or_insert() found more than one row in '$table' by (" . join(', ' => @$by) . ")") if @$found > 1;
        return $found->[0];
    };

    my $data = $find->();
    unless ($data) {
        my $insert = sub { $self->_primitive([$frame, 'find_or_insert', $how], insert => $table, $fields, data => 1, canonical => 1, raw => $opts{raw}) };
        my $bare   = @{$conn->txns} && !$conn->dialect->supports_savepoints;
        unless (eval { $data = $bare ? $insert->() : $self->txn($insert); 1 }) {
            my $err = $@;
            $data = eval { $find->() } or die $err;
        }
    }

    return unless defined wantarray;
    return $self->_row($table, $data, @build);
}

sub _row {
    my $self = shift;
    my ($table, $data, %opts) = @_;
    return undef unless $data;

    # The common case, without the closure that _row_builder() makes for a list of rows.
    if (!%opts) {
        my $record = defined($table) ? $self->db_map->table($table) : undef;
        my $class  = $self->_row_class($table, $record) // return $data;
        return bless({orm => $self, table => $table, row_data => $data, qorm_table => $record}, $class) if $self->{+FAST_BLESS}->{$class};
    }

    my $build = $self->_row_builder($table, %opts) or return $data;
    return $build->($data);
}

sub _row_builder {
    my $self = shift;
    my ($table, %opts) = @_;

    # With row_class => undef in the call, the caller gets row data, copied by _data_copier() when it may be the row
    # cache's own hash. When the table or ORM has an undef row class, the caller gets the hashes without a copy.
    return $self->_data_copier($table, $opts{canonical}) if exists($opts{row_class}) && !defined($opts{row_class});

    # Each row keeps its table's map object, so a dropped or reused temporary table does not change what it reads.
    my $record = defined($table) ? $self->db_map->table($table) : undef;
    my $class  = $opts{row_class} // $self->_row_class($table, $record) // return undef;
    my $fast   = $self->{+FAST_BLESS}->{$class} //= $class->can('fast_bless') && $class->fast_bless ? 1 : 0;
    return sub { bless({orm => $self, table => $table, row_data => $_[0], qorm_table => $record}, $class) }
        if $fast;
    return sub { $class->new(row_data => $_[0], orm => $self, table => $table, qorm_table => $record) };
}

# When the connection's lookup table caches rows, row data for a keyed table may be the row cache's own hash. The
# caller gets a shallow copy, so changing it cannot corrupt the cache. With canonical => 1, the caller gets the
# cache's hash itself.
sub _data_copier {
    my $self = shift;
    my ($table, $canonical) = @_;
    return undef if $canonical || !defined $table;

    my $pk = $self->db_map->pk($table);
    return undef unless $pk && @$pk && $self->connection->lookup->caches;
    return sub { +{%{$_[0]}} };
}

# Takes row_class and canonical out of the options, and returns what _row_builder() needs. With data, row_class is
# ignored.
sub _row_class_opt {
    my $self = shift;
    my ($opts, $data) = @_;
    my $canonical = delete $opts->{canonical};
    my $given     = exists $opts->{row_class};
    my $class     = delete $opts->{row_class};
    croak "'row_class' must be a class name or undef"               if ref($class) && !$data;
    return (row_class => undef, $canonical ? (canonical => 1) : ()) if $data || ($given && !defined $class);

    croak "'canonical' applies only to row data, so it needs 'data => 1'" . ($given ? ', not a row class' : '') if $canonical;
    return () unless $given;
    $self->load_row_class($class);
    return (row_class => $class);
}

sub _row_class {
    my $self = shift;
    my ($table, $record) = @_;    # $record is the table's map object, from a caller that has it
    $record //= $self->db_map->table($table) if defined $table;
    my $t = ref($record) ? $record->() : {};
    return exists($t->{row_class}) ? $t->{row_class} : $self->{+ROW_CLASS};
}

my $STR      = sub { defined($_[0]) && !ref($_[0]) && length($_[0]) };
my $OPT_STR  = sub { !defined($_[0]) || $STR->($_[0]) };
my $STR_LIST = sub {
    ref($_[0]) eq 'ARRAY' && !grep { !$STR->($_) } @{$_[0]};
};
my $HASH_OF = sub {
    my ($check) = @_;
    return sub {
        ref($_[0]) eq 'HASH' && !grep { !$check->($_) } values %{$_[0]};
    };
};
my $HASH  = sub { ref($_[0]) eq 'HASH' };
my $LINK  = $HASH_OF->($STR);
my $LINKS = sub {
    ref($_[0]) eq 'ARRAY' && !grep { !$LINK->($_) || !%$_ } @{$_[0]};
};

my $PACKAGE  = sub { $STR->($_[0]) && $_[0] =~ m/^[^\W\d]\w*(?:::\w+)*\z/ };
my $GENERATE = sub {
    my ($gen) = @_;
    return $PACKAGE->($gen) unless ref($gen) eq 'HASH';
    return 0 if defined($gen->{namespace}) && !$PACKAGE->($gen->{namespace});
    return !ref($gen->{accessors});
};
# What each argument of new() must be, and its check. The arguments that name tables, fields, and types are checked
# against the map later (see _setup_map).
my %SHAPES = (

    row_class            => ['a class name or undef',     $OPT_STR],
    row_namespace        => ['a package name',            $PACKAGE],
    generate_row_classes => ['a package name or hashref', $GENERATE],
    row_class_name       => ['a code reference',          sub { ref($_[0]) eq 'CODE' }],
    retain_cache         => ['a boolean',                 sub { !ref($_[0]) }],
    enforce_canon        => ['a boolean',                 sub { !ref($_[0]) }],
    debug                => ['a boolean',                 sub { !ref($_[0]) }],
    lookup               => ['a lookup table class name', sub { $STR->($_[0]) && $_[0] =~ m/^\+?\w+(?:::\w+)*\z/ }],
    time_zone            => ['a time zone name',          $STR],
    ping_after           => ['a whole number of seconds', sub { !defined($_[0]) || (!ref($_[0]) && $_[0] =~ m/^[0-9]+\z/) }],
    arrays_as            => ["'in' or 'or'",              sub { defined($_[0]) && !ref($_[0]) && $_[0] =~ m/^(?:in|or)\z/ }],
    pool                 => ['an arrayref of nodes',      sub { ref($_[0]) eq 'ARRAY' }],
    connect_to           => ['a node name or undef',      $OPT_STR],

    replica_assignment => ["'first', 'any', or 'rr'", sub { defined($_[0]) && !ref($_[0]) && $_[0] =~ m/^(?:first|any|rr)\z/ }],

    types => ['a hashref of table => {field => type, undef, or {class => type, format => code, generate => mode}}', $HASH_OF->($HASH_OF->(sub { $OPT_STR->($_[0]) || $HASH->($_[0]) }))],

    type_options    => ['a hashref of type => {format => code, generate => mode}', sub { !defined($_[0]) || $HASH_OF->($HASH)->($_[0]) }],
    autotype        => ['undef or an arrayref of type names',                      sub { !defined($_[0]) || $STR_LIST->($_[0]) }],
    append_autotype => ['an arrayref of type names',                               $STR_LIST],
    fks             => ['a hashref of table => {table => [{field => field}]}',     $HASH_OF->($HASH_OF->($LINKS))],
    pks             => ['a hashref of table or view => [fields]',                  $HASH_OF->($STR_LIST)],
    omit            => ['a hashref of table => [fields]',                          $HASH_OF->($STR_LIST)],
    default_fields  => ['a hashref of table => [fields]',                          $HASH_OF->($STR_LIST)],
    row_classes     => ['a hashref of table => class name or undef',               $HASH_OF->($OPT_STR)],

    auto_omit => [
        'undef, or a hashref of types => [type names] and db_types => [type names]',
        sub {
            !defined($_[0]) || (ref($_[0]) eq 'HASH' && !grep { !m/^(?:types|db_types)\z/ } keys %{$_[0]}) && !grep { !$STR_LIST->($_) } values %{$_[0]};
        }
    ],

    like_aggregates => [
        'an arrayref of function names',
        sub {
            ref($_[0]) eq 'ARRAY' && !grep { !$STR->($_) || !m/^\w+\z/ } @{$_[0]};
        }
    ],

    elective => ['an arrayref of table names', $STR_LIST],

    where_builders => [
        'a non-empty arrayref of where builders: classes or objects',
        sub {
            ref($_[0]) eq 'ARRAY' && @{$_[0]} && !grep { !blessed($_) && !($STR->($_) && m/^\w+(?:::\w+)*\z/) } @{$_[0]};
        }
    ],
);

%ARGS = map { $_ => 1 } keys(%SHAPES), qw/dialect column_types datetime_parsers isolation tz dbh connect credentials db_map rescan _scan_key read_back multi_statements sql_builder _build_schema _check_map _declared_types _offline _internal/;

sub _check_args {
    my $self = shift;

    if (exists $self->{tz}) {
        croak "Give 'time_zone' or its alias 'tz', not both" if exists $self->{time_zone};
        $self->{time_zone} = delete $self->{tz};
    }

    for my $arg (sort keys %SHAPES) {
        next unless exists $self->{$arg};
        my ($want, $check) = @{$SHAPES{$arg}};
        croak "'$arg' must be $want" unless $check->($self->{$arg});
    }
    # Code written for v0.000039 may turn this off, which needs no action. Turning it on croaks, so nobody relies on it.
    croak "'multi_statements' cannot be turned on: QuickORM no longer reads rows back in a multi-statement batch. Remove it, or pass 0" if delete $self->{multi_statements};

    # Load a dialect given by class name first, so the dialect keys it registers count as known in column_types.
    DBIx::QuickORM::Dialect->_given_class($self->{dialect})             if defined $self->{dialect};
    DBIx::QuickORM::Dialect->_check_column_types($self->{column_types}) if exists $self->{column_types};

    if (defined(my $gen = $self->{+GENERATE_ROW_CLASSES})) {
        my @bad = ref($gen) ? sort grep { !m/^(?:namespace|accessors)\z/ } keys %$gen : ();
        croak "'generate_row_classes' has the unknown key(s) " . join(', ' => @bad) . ". Only 'namespace' and 'accessors' are supported" if @bad;
        my ($ns, $acc) = ref($gen) ? @$gen{qw/namespace accessors/} : $gen;
        croak "'generate_row_classes' needs a 'namespace' to name the classes under, such as {namespace => 'My::App::Row', accessors => 1}" unless defined $ns;
        # Store a new hashref, so that the argument stored in the ORM class does not change.
        $self->{+GENERATE_ROW_CLASSES} = {namespace => $ns, accessors => $acc ? 1 : 0};
    }
}

my %FOLLOW_ARGS = (link => 1, via => 1);

sub _follow_fk {
    my $self = shift;
    my ($frame, $table, $data, $other, @args) = @_;

    croak_at($frame, "Odd number of options to follow_fk()") if @args % 2;
    my %params  = @args;
    my @unknown = sort grep { !$FOLLOW_ARGS{$_} } keys %params;
    croak_at($frame, "Unknown argument(s) to follow_fk(): " . join(', ' => @unknown) . ". It takes: " . join(', ' => sort keys %FOLLOW_ARGS)) if @unknown;

    my $conn = $self->connection;
    my $map  = $conn->db_map;
    croak_at($frame, "The table '$table' is not in the database map" . $self->_absent_note($table)) unless defined($table) && $map->table_ref($table);
    croak_at($frame, "follow_fk() needs the table to follow to")                                    unless defined($other) && length($other);

    my $plan   = $self->_follow_plan($frame, $map, $table, $other, \%params);
    my $link   = $plan->{link};
    my $is_row = blessed($data) && $data->can('row_data');
    $data = $data->row_data if $is_row;
    croak_at($frame, "follow_fk() needs row data (a hashref) or a row object") unless ref($data) eq 'HASH';
    my @missing = grep { !exists $data->{$_} } sort keys %$link;
    # A row built by vivify() is not in the database, so a field it lacks has no value.
    if (@missing && (DBIx::QuickORM::RowState->state($data) // '') ne 'vivified') {
        $data   = $conn->refresh_row($table, $data, fields => $self->_with_held($table, $data, @missing)) or croak_at($frame, "Cannot follow the foreign key: the row is no longer in the table '$table'");
        $is_row = 1;
    }

    return $self->_fk_handle($other, {map { ($link->{$_} => $data->{$_}) } keys %$link}, $is_row, $plan);
}

my %INSERT_FK_ARGS = (
    insert      => {map { $_ => 1 } qw/link via raw data canonical read_back row_class/},
    insert_many => {map { $_ => 1 } qw/link via raw data canonical count read_back row_class savepoint/},
);

sub _insert_fk {
    my $self = shift;
    my ($frame, $method, $table, $data, $other, @args) = @_;
    my $name = "${method}_fk";

    my (%opts, @rows);
    while (@args) {
        my $arg = shift @args;
        if (ref($arg) eq 'HASH') { push @rows => $arg; next }
        croak_at($frame, "$name() takes each row as its own hashref, not an arrayref of rows")                   if ref($arg) eq 'ARRAY';
        croak_at($frame, "$name() takes option => value pairs and hashrefs of fields, not " . ($arg // 'undef')) if ref($arg) || !defined($arg);
        croak_at($frame, "Unknown argument to $name(): $arg. It takes: " . join(', ' => sort keys %{$INSERT_FK_ARGS{$method}})) unless $INSERT_FK_ARGS{$method}->{$arg};

        croak_at($frame, "The option '$arg' to $name() has no value") unless @args;
        $opts{$arg} = shift @args;
    }
    croak_at($frame, "insert_fk() needs the row to insert, as a hashref of fields") if $method eq 'insert' && !@rows;
    croak_at($frame, "insert_fk() inserts one row. Use insert_many_fk() for more")  if $method eq 'insert' && @rows > 1;

    my $conn = $self->connection;
    my $map  = $conn->db_map;
    croak_at($frame, "The table '$table' is not in the database map" . $self->_absent_note($table)) unless defined($table) && $map->table_ref($table);
    croak_at($frame, "$name() needs the table to insert into")                                      unless defined($other) && length($other);
    my $link = $self->_link_for($frame, $map, $table, $other, {map { ($_ => delete $opts{$_}) } grep { exists $opts{$_} } qw/link via/}, $name);

    $data = $data->row_data if blessed($data) && $data->can('row_data');
    croak_at($frame, "$name() needs row data (a hashref) or a row object") unless ref($data) eq 'HASH';
    if (DBIx::QuickORM::RowState->state($data)) {
        my $reason = $conn->_blocked_reason($data);
        croak_at($frame, "Cannot insert rows linked to a '$table' row" . (defined($reason) ? ": $reason" : ' that is not in the database'));
    }
    if (my @missing = grep { !exists $data->{$_} } sort keys %$link) {
        $data = $conn->refresh_row($table, $data, fields => $self->_with_held($table, $data, @missing)) or croak_at($frame, "Cannot insert linked rows: the row is no longer in the table '$table'");
    }
    my %values = map { ($link->{$_} => $data->{$_}) } keys %$link;
    if (my @null = sort grep { !defined $values{$_} } keys %values) {
        croak_at($frame, "Cannot insert rows linked to a '$table' row whose linked value is NULL (" . join(', ' => @null) . ")");
    }
    for my $row (@rows) {
        my @set = sort grep { exists $row->{$_} } keys %values;
        croak_at($frame, "$name() sets the link field(s) itself. Remove " . join(', ' => @set) . " from the row") if @set;
    }

    my %link_values = map { ($_ => raw($values{$_})) } keys %values;    # row data is in database form already
    my @filled      = map { +{%$_, %link_values} } @rows;
    return $self->_primitive([$frame, $name], $method, $other, $method eq 'insert' ? $filled[0] : \@filled, %opts);
}

sub _link_for {
    my $self = shift;
    my ($frame, $map, $table, $other, $opts, $insert_method) = @_;
    croak_at($frame, "Give 'link' or 'via', not both")                  if defined($opts->{link}) && defined($opts->{via});
    return $self->_via_link($frame, $map, $table, $other, $opts->{via}) if defined $opts->{via};
    return $self->_fk_link($frame, $map, $table, $other, $opts->{link}, $insert_method, $opts->{join});
}

sub _via_link {
    my $self = shift;
    my ($frame, $map, $table, $other, $via) = @_;

    croak_at($frame, "'via' must be a hashref of field => field") unless ref($via) eq 'HASH' && %$via;
    for my $t ($table, $other) {
        croak_at($frame, "The table '$t' is not in the database map" . $self->_absent_note($t)) unless $map->table_ref($t);
    }
    for my $ours (sort keys %$via) {
        my $theirs = $via->{$ours};
        croak_at($frame, "'via' names '$ours', which is not a field of '$table'")                        unless $map->field($table, $ours);
        croak_at($frame, "'via' names '" . ($theirs // 'undef') . "', which is not a field of '$other'") unless defined($theirs) && $map->field($other, $theirs);
    }

    return {%$via};
}

sub _fk_link {
    my $self = shift;
    my ($frame, $map, $table, $other, $given, $insert_method, $join) = @_;

    my $forward = ($map->table_ref($table)->{fk} // {})->{$other} // [];
    croak_at($frame, "'$table' has a foreign key to '$other', which is not in the database map" . $self->_absent_note($other)) if @$forward && !$map->table_ref($other);
    croak_at($frame, "The table '$other' is not in the database map" . $self->_absent_note($other)) unless $map->table_ref($other);
    my @back  = map { +{reverse %$_} } @{($map->table_ref($other)->{fk} // {})->{$table} // []};
    my @links = $insert_method ? @back : (@$forward, @back);
    return $links[0] if @links == 1 && !defined $given;

    my $key = sub {
        my ($l) = @_;
        join "\0" => map { "$_\0$l->{$_}" } sort keys %$l;
    };
    my %found;
    $found{$key->($_)} //= $_ for @links;

    if (defined $given) {
        croak_at($frame, "'link' must be a hashref of field => field") unless ref($given) eq 'HASH' && %$given;
        if ($insert_method && !$found{$key->($given)} && first { $key->($_) eq $key->($given) } @$forward) {
            croak_at($frame, "$insert_method() inserts rows that point at the '$table' row, but the link (" . join(', ' => map { "$_ => $given->{$_}" } sort keys %$given) . ") points from it");
        }
        return $found{$key->($given)} // croak_at($frame, "The link (" . join(', ' => map { "$_ => $given->{$_}" } sort keys %$given) . ") matches no foreign key between '$table' and '$other'" . (%found ? ". Use " . $self->_link_choices(@found{sort keys %found}) : ''));
    }

    my @keys = sort keys %found;
    croak_at($frame, "$insert_method() inserts rows that point at the '$table' row, and '$other' has no foreign key to '$table'") if $insert_method && !@keys;
    unless (@keys) {
        my $from = $join ? $join->_from_choices($map, $other) : '';
        croak_at($frame, "There is no foreign key between '$table' and '$other'. " . ($from ? "Start the link at another table of the join with $from, or name" : 'Name') . " the linked fields with via => {a field of '$table' => a field of '$other'}");
    }
    croak_at($frame, "There is more than one foreign key between '$table' and '$other'. Choose one with 'link': " . $self->_link_choices(@found{@keys})) if @keys > 1;
    return $found{$keys[0]};
}

# Returns a hashref with the link that follow_fk() uses, and with how its handle reads, from _fk_plan(). It is made once
# for each pair of tables and each 'link' that was given, and kept on the ORM. Nothing empties it, because the map does
# not change for permanent tables. It is not kept for a 'via', or for a temporary table, whose name can come back with
# other keys.
sub _follow_plan {
    my $self = shift;
    my ($frame, $map, $table, $other, $params) = @_;

    # _link_for() refuses every other form of link.
    my ($given, $via) = @{$params}{qw/link via/};
    my $keep = !defined($via) && (!defined($given) || (ref($given) eq 'HASH' && %$given));
    my $key  = $keep ? "$table\0" . $self->_plan_id($other, $given) : '';
    return $self->{+FOLLOW_PLANS}->{$key} if $keep && $self->{+FOLLOW_PLANS}->{$key};

    my $link = $self->_link_for($frame, $map, $table, $other, $params);
    my $plan = {link => $link, %{$self->_fk_plan($other, values %$link)}};
    $self->{+FOLLOW_PLANS}->{$key} = $plan if $keep && !grep { $map->table_ref($_)->{temp} } $table, $other;
    return $plan;
}

# The key of a kept plan, without the table that the link starts from.
sub _plan_id {
    my $self = shift;
    my ($other, $link) = @_;
    return join "\0" => $other, map { ($_, $link->{$_} // '') } sort keys %{$link // {}};
}

# Returns the links as text for an error, such as "link => {editor_id => 'id'} or link => {user_id => 'id'}".
sub _link_choices {
    my $self = shift;
    return join ' or ' => map {
        my $link = $_;
        'link => {' . join(', ' => map { "$_ => '$link->{$_}'" } sort keys %$link) . '}'
    } @_;
}

# Returns the primary key that a row's link points at, as {field => value} in database form, with undef for a NULL. $id
# is the link's _plan_id(). Returns undef for whatever needs follow_fk(): a link that has no kept plan yet, a link to
# other fields than the whole primary key, a row that lacks a link field, and a row with no table.
sub _link_key {
    my $self = shift;
    my ($row, $id) = @_;

    my $plan = $self->{+FOLLOW_PLANS}->{($row->table // '') . "\0$id"};
    return undef unless $plan && $plan->{by_pk};

    my ($link, $data) = ($plan->{link}, $row->row_data);
    return undef if grep { !exists($data->{$_}) || ref($data->{$_}) } keys %$link;
    return {map { ($link->{$_} => $data->{$_}) } keys %$link};
}

sub _temp_table {
    my $self = shift;
    my ($from_handle, $what, @opts) = @_;
    my %opts = $self->_temp_opts(temp_table => @opts);
    my $name = $opts{name} // $self->_temp_name;

    # A hashref maps column names to the options of add_column(). A hash has no order, so the columns are added in name
    # order.
    if (ref($what) eq 'HASH') {
        croak "temp_table(\\%columns) needs at least one column" unless %$what;
        my $builder = DBIx::QuickORM::SchemaBuilder::Table::Temp->new(orm => $self, name => $name);
        for my $column (sort keys %$what) {
            my $spec = $what->{$column};
            next if ref($spec) eq 'HASH' || ref($spec) eq 'SCALAR' || is_sql($spec);
            croak "temp_table(\\%columns): the column '$column' needs a hashref of its options, \\\$sql, or an sql() marker";
        }
        croak "temp_table(\\%columns) takes the key from 'pk' or from 'primary_key' on columns, not both" if $opts{pk} && grep { ref($_) eq 'HASH' && $_->{primary_key} } values %$what;
        $builder->add_column($_, $what->{$_}) for sort keys %$what;
        $builder->primary_key($opts{pk}) if $opts{pk};
        return $builder->build;
    }

    if (!defined($what) || ref($what) eq 'CODE') {
        croak "temp_table() takes 'pk' only with \\%columns, a handle, or a SELECT. A block declares its own key" if exists $opts{pk};
        my $builder = DBIx::QuickORM::SchemaBuilder::Table::Temp->new(orm => $self, name => $name);
        return $builder unless $what;
        require DBIx::QuickORM::DSL;
        my $got = DBIx::QuickORM::DSL->_temp_building($builder, $what);
        if ((blessed($got) && $got->isa('DBIx::QuickORM::Handle')) || (ref($got) eq 'REF' && ref($$got) eq 'ARRAY')) {
            my $fill = $builder->_fill;
            croak "The temp_table() callback called fill() and returned something else to fill from. Use only one of them" if $fill && $fill != $got;
            $builder->fill($got) unless $fill;
        }
        return $builder->build;
    }

    my $dialect = $self->connection->dialect;
    if (ref($what) eq 'SCALAR') {
        croak "temp_table(\\\$create_sql) needs the 'name' the statement creates" unless exists $opts{name};
        croak "temp_table(\\\$create_sql) takes no 'pk', since the database reports the table's key" if exists $opts{pk};
        return $self->_create_temp($name, table => [$$what], [$dialect->drop_sql($name, 'table', undef, temp => 1)], {});
    }

    my ($source, $sql, $binds, %spec) = $self->_temp_select(temp_table => $what, 1);
    my @create = ([$source, $dialect->create_table_as_sql($name, $sql, temp => 1), $binds]);
    return $self->_create_temp($name, table => \@create, [$dialect->drop_sql($name, 'table', undef, temp => 1)], {%spec, declare_pk => $opts{pk}}, $from_handle);
}

sub _temp_view {
    my $self = shift;
    my ($from_handle, $what, @opts) = @_;
    croak "temp_view() needs a handle or \\[\$select, \@binds], first or last" unless ref($what);
    my %opts = $self->_temp_opts(temp_view => @opts);
    my $name = $opts{name} // $self->_temp_name;

    my $conn    = $self->connection;
    my $dialect = $conn->dialect;
    croak "The " . $dialect->name . " dialect has no temporary views" unless $dialect->supports_temp_views;

    my ($source, $sql, $binds, %spec) = $self->_temp_select(temp_view => $what, 0);
    my $select = $conn->inline_binds($source, $sql, $binds);
    return $self->_create_temp($name, view => [$dialect->create_view_sql($name, $select, temp => 1)], [$dialect->drop_sql($name, 'view', undef, temp => 1)], {%spec, declare_pk => $opts{pk}}, $from_handle);
}

my %TEMP_OPTS = map { $_ => 1 } qw/name pk/;

sub _temp_opts {
    my $self = shift;
    my ($method, %opts) = @_;
    my @bad = sort grep { !$TEMP_OPTS{$_} } keys %opts;
    croak "$method() got unknown option(s): " . join(', ' => @bad) . ". It takes: " . join(', ' => sort keys %TEMP_OPTS) if @bad;
    croak "$method(): 'name' must be a non-empty string"       if exists($opts{name}) && !(defined($opts{name}) && !ref($opts{name}) && length($opts{name}));
    croak "$method(): 'pk' must be an arrayref of field names" if exists($opts{pk})   && !(ref($opts{pk}) eq 'ARRAY' && @{$opts{pk}});
    return %opts;
}

sub _temp_select {
    my $self = shift;
    my ($method, $what, $create) = @_;
    my $dialect = $self->connection->dialect;

    if (blessed($what) && $what->isa('DBIx::QuickORM::Handle')) {
        $what->_croak_on_replica($method);
        if (my $mode = $what->mode) {
            croak "$method() cannot use a handle with the $mode mode. Call sync() on it to get one without that mode";
        }
        my $source = $what->source;
        my ($sql, $binds) = $self->sql_builder->select($source, $dialect, $what->_select_request);
        return ($source, $sql, $binds, $what->_row_class_arg);
    }

    my $type  = ref($what);
    my $bound = $type eq 'REF' && ref($$what) eq 'ARRAY';
    my $forms = $create ? "a handle or \\[\$select_sql, \@binds]" : "\\\$sql, \\[\$sql, \@binds], or a handle";
    croak "$method() takes $forms" unless $bound || (!$create && $type eq 'SCALAR');
    my $source = $bound ? DBIx::QuickORM::Source::Query->new(sql => $$what->[0], binds => [@{$$what}[1 .. $#$$what]]) : DBIx::QuickORM::Source::Query->new(sql => $$what);
    return ($source, $source->query_sql);
}

sub _build_temp_table {
    my $self      = shift;
    my ($builder) = @_;
    my $name      = $builder->name;
    my $spec      = $builder->spec;
    my $conn      = $self->connection;
    my $dialect   = $conn->dialect;

    for my $column (grep { !exists $_->{sql} } @{$spec->{columns}}) {
        if (exists $column->{enum}) {
            require DBIx::QuickORM::DSL;
            my $what = "The column '$column->{name}' of the temporary table '$name'";
            my ($enum, $values)   = DBIx::QuickORM::DSL->enum_values($self->isa('DBIx::QuickORM::ORM') ? ref($self) : undef, delete($column->{enum}), $what);
            my ($db_type, $check) = $dialect->enum_column($column->{name}, $enum // "${name}_enum", $values, temp => 1);
            $column->{db_type} = $db_type;
            push @{$spec->{checks}} => {sql => \$check} if defined $check;
        }
        $column->{type} = $self->require_type($column->{type}, "column '$column->{name}' of the temporary table '$name'") if defined $column->{type};
        $dialect->_resolve_column($column, "The column '$column->{name}' of the temporary table '$name'", $self->_type_mapper);
    }

    my @create = $dialect->create_table_sql($name, $spec, temp => 1);
    my @drop   = $dialect->drop_sql($name, 'table', $spec, temp => 1);
    if (my $fill = $builder->_fill) {
        my ($source, $sql, $binds) = $self->_temp_select(fill => $fill, 1);
        my $columns = blessed($fill) && $fill->isa('DBIx::QuickORM::Handle') ? $self->_fill_columns($fill, $spec) : undef;
        push @create => [$source, $dialect->insert_select_sql($name, $sql, $columns), $binds];
    }
    return $self->_create_temp($name, table => \@create, \@drop, $spec);
}

sub _fill_columns {
    my $self = shift;
    my ($handle, $spec) = @_;
    my $source = $handle->source;
    croak "fill() cannot name a join's columns. Give it \\[\$select_sql, \@binds] instead" if $source->isa('DBIx::QuickORM::Source::Join');
    my $fields = $source->select_fields($handle->fields);
    croak "fill() cannot tell which fields the handle selects. Call fields() on the handle, or pass \\[\$select_sql, \@binds] to fill()" unless ref($fields);
    my @names = ref($fields) eq 'HASH' ? sort keys %$fields : @$fields;
    my %have  = map { ($_->{name} => 1) } @{$spec->{columns}};
    $have{$_} or croak "fill(): the handle selects '$_', which the temporary table does not have" for @names;
    return \@names;
}

sub _create_temp {
    my $self = shift;
    my ($name, $kind, $create, $drop, $spec, $from_handle) = @_;
    my $conn = $self->connection;
    $conn->create_temp($name, $kind, $create, $drop, sub { $self->_setup_temp($name, $_[0], $spec) });
    return DBIx::QuickORM::Source::Table::Temp->new(orm => $self, table => $name, db_map => $conn->db_map, kind => $kind, connection => $conn, from_handle => $from_handle ? 1 : 0);
}

sub _setup_temp {
    my $self = shift;
    my ($name, $record, $spec) = @_;
    my $one    = DBIx::QuickORM::Map->new(tables => {$name => $record});
    my $fields = $record->{fields};

    my $mapper   = $self->_type_mapper;
    my %declared = map { $_->{type} ? ($_->{name} => $_->{type}) : () } @{$spec->{columns} // []};
    for my $field (keys %$fields) {
        my $class = $declared{$field} // $mapper->orm_type_for($field, $fields->{$field}) // next;
        $fields->{$field}->{orm_type} = $class;
    }

    my @links;
    for my $column (@{$spec->{columns} // []}) {
        $fields->{$column->{name}}       or croak "The database reports no column '$column->{name}' in the temporary table '$name'";
        my $refs = $column->{references} or next;
        push @links => ["The column '$column->{name}'", $refs->{table}, [$column->{name}], [$refs->{column}]];
    }
    push @links => map { ["The foreign key on (" . join(', ' => @{$_->{columns}}) . ")", $_->{table}, $_->{columns}, $_->{their_columns}] } @{$spec->{foreign_keys} // []};
    for my $link (@links) {
        my ($what, $other, $ours, $theirs) = @$link;
        my $target = $other eq $name ? $record : $self->db_map->table_ref($other);
        croak "$what references the table '$other', which is not in the database map" . $self->_absent_note($other) unless $target;
        $target->{fields}->{$_} or croak "$what references the column '$_' of '$other', which it does not have" for @$theirs;
        my %link;
        @link{@$ours} = @$theirs;
        push @{$record->{fk}->{$other}} => \%link;
    }

    if (my $pk = $spec->{declare_pk}) {
        my $what = $record->{view} ? 'view' : 'table';
        $fields->{$_} or croak "'pk' names the field '$_', which the $what '$name' does not have" for @$pk;
        $record->{pk} = [@$pk];
    }

    if (exists $spec->{row_class}) {
        $record->{row_class} = $spec->{row_class};
        $self->load_row_class($spec->{row_class}) if defined $spec->{row_class};
    }

    $self->_apply_key_types($one);
    $self->_finish_fields($one);
}

sub _temp_name { sprintf('qorm_tmp_%d_%08x', ++$TEMP_COUNT, int(rand(2**32))) }

sub _table_source {
    my $self    = shift;
    my ($table) = @_;
    my $sources = $self->{+TABLE_SOURCES} //= {};
    return $sources->{$table} if $sources->{$table};
    my $map = $self->db_map;
    my $t   = $map->table_ref($table);
    return DBIx::QuickORM::Source::Table::Temp->new(orm => $self, table => $table, db_map => $map, kind => $t->{view} ? 'view' : 'table') if $t->{temp};
    return $sources->{$table} = DBIx::QuickORM::Source::Table->new(table => $table, db_map => $map);
}

sub _table_fields {
    my $self    = shift;
    my ($table) = @_;
    my $t       = $self->db_map->table_ref($table) or return undef;
    return $t->{fields};
}

sub _with_held {
    my $self = shift;
    my ($table, $data, @missing) = @_;
    my $fields = $self->_table_fields($table);
    return [(sort grep { $fields->{$_} } keys %$data), @missing];
}

# Returns what a handle on the rows of $other with these fields needs to know: its state, and whether the fields are the
# whole primary key.
sub _fk_plan {
    my $self = shift;
    my ($other, @fields) = @_;
    my $t      = $self->db_map->table_ref($other) or croak "The table '$other' is not in the database map" . $self->_absent_note($other);
    my $theirs = join "\0" => sort @fields;
    my ($by_pk, @unique) = map { $_ && @$_ && join("\0" => sort @$_) eq $theirs ? 1 : 0 } $t->{pk}, @{$t->{unique} // []};
    return {by_pk => $by_pk, typed => $t->{pk_types} ? 1 : 0, state => (grep { $_ } $by_pk, @unique) ? 'single' : 'multi'};
}

sub _fk_handle {
    my $self = shift;
    my ($other, $values, $is_row, $plan) = @_;
    $plan //= $self->_fk_plan($other, keys %$values);

    # With the whole primary key, the handle can read the row by its key, from the row cache or the database. That path
    # takes the key in database form. The data of a row is in that form, but data built by hand may hold a typed key in
    # its Perl form. So for hand-built data with a typed key the query runs, and it deflates the key.
    my $by_pk = $plan->{by_pk} && ($is_row || !$plan->{typed}) && !grep { ref } values %$values;

    # A NULL matches no row, so its handle gets an empty key and reads nothing.
    my $null = grep { !defined } values %$values;
    my $key  = $null ? {} : $by_pk ? {%$values} : undef;

    my %handle = (
        orm    => $self,
        source => $self->_table_source($other),
        where  => {map { ("$other.$_" => $values->{$_} // sql('IS NULL AND 1 = 0')) } keys %$values},
        state  => $plan->{state},
        $key ? (pk_values => $key) : (),
    );
    return bless(\%handle, 'DBIx::QuickORM::Handle');
}

sub _connector_for {
    my $class = shift;
    my ($args) = @_;

    my @forms = grep { exists $args->{$_} } qw/dbh connect credentials/;
    croak "new() needs exactly one of 'dbh', 'connect', or 'credentials'" . (@forms ? ", got: " . join(', ' => @forms) : '') unless @forms == 1;

    my ($form) = @forms;
    my $arg = delete $args->{$form};

    if ($form eq 'connect') {
        croak "'connect' must be a code reference" unless ref($arg) eq 'CODE';
        return $arg;
    }

    if ($form eq 'dbh') {
        croak "'dbh' must be a DBI database handle" unless blessed($arg) && $arg->isa('DBI::db');
        return sub {
            croak "This ORM was given a 'dbh', so it cannot open another database connection. Build the ORM with 'connect' or 'credentials' instead" unless $arg;
            my $dbh = $arg;
            undef $arg;
            return $dbh;
        };
    }

    croak "'credentials' must be a hashref with a 'dsn'" unless ref($arg) eq 'HASH' && $STR->($arg->{dsn});
    my @unknown = sort grep { !m/^(?:dsn|user|pass|attrs)$/ } keys %$arg;
    croak "Unknown key(s) in 'credentials': " . join(', ' => @unknown) . ". The keys are: attrs, dsn, pass, user" if @unknown;
    croak "'attrs' in 'credentials' must be a hashref"                                                            if defined($arg->{attrs}) && ref($arg->{attrs}) ne 'HASH';

    my ($dsn, $user, $pass) = @{$arg}{qw/dsn user pass/};
    croak "Do not turn AutoCommit off in 'credentials' attrs. The ORM manages transactions"
        if $arg->{attrs} && exists($arg->{attrs}->{AutoCommit}) && !$arg->{attrs}->{AutoCommit};

    my $attrs = {%{$arg->{attrs} // {}}, RaiseError => 1, AutoCommit => 1};
    return sub { DBI->connect($dsn, $user, $pass, $attrs) };
}

sub _build_sql_builder {
    my $self = shift;

    my $role    = 'DBIx::QuickORM::Role::SQLBuilder';
    my $builder = $self->{+SQL_BUILDER} // 'DBIx::QuickORM::SQLBuilder::SQLAbstract';

    unless (blessed($builder)) {
        croak "'sql_builder' must be a class name or object"                    unless $STR->($builder) && $builder =~ m/^\w+(?:::\w+)*$/;
        load_class("'sql_builder' names the class '$builder', which", $builder) unless $builder->can('new');
        $builder = $builder->new;
    }

    croak "'sql_builder' must compose $role" unless $builder->DOES($role);
    return $builder;
}

# True when the ORM has the default SQL builder and where builders, whose SQL holds no plain value.
sub _default_builders { $_[0]->{+DEFAULT_BUILDERS} //= ref($_[0]->{+SQL_BUILDER}) eq 'DBIx::QuickORM::SQLBuilder::SQLAbstract' && "@{$_[0]->{+WHERE_BUILDERS}}" eq "@DEFAULT_WHERE_BUILDERS" ? 1 : 0 }

sub _where_builders {
    my $self = shift;
    my ($what, $builders) = @_;

    my ($want, $check) = @{$SHAPES{where_builders}};
    croak "$what must be $want" unless $check->($builders);

    my $role = 'DBIx::QuickORM::Role::WhereBuilder';
    for my $builder (@$builders) {
        load_class("$what names the class '$builder', which", $builder) unless blessed($builder) || $builder->can('build_where');
        croak "$what names '$builder', which does not compose $role"    unless $builder->DOES($role);
    }

    return [@$builders];
}

# Builds the Connection of a slot on the node named $name, and sets up its session. In a pool of more than one node, an
# error gets a line naming the node. An error object passes through as it is.
sub _connect {
    my $self = shift;
    my ($slot, $name, %args) = @_;

    my $conn;
    unless (eval { $conn = DBIx::QuickORM::Connection->new(read_back => $self->{+READ_BACK}, elective => $self->{+ELECTIVE}, %args); 1 }) {
        my $err = $@;
        die $err if ref($err) || keys(%{$self->{+NODES}}) == 1;
        chomp($err);
        die "$err\n    (on the node '$name')\n";
    }
    return $conn unless defined $self->{+PING_AFTER};

    # If a statement fails, the next connection() pings, so a busy process recovers from a lost connection instead
    # of failing until it has been idle for ping_after seconds. connection() never pings while a transaction is open
    # or an async query is pending.
    my $dbh     = $conn->dbh;
    my $handler = $dbh->{HandleError};
    weaken($slot);
    $dbh->{HandleError} = sub {
        $slot->{+LAST_USED} = 0 if $slot;
        return $handler->(@_);
    };
    return $conn;
}

sub _close_connection {
    my $self = shift;
    my ($name, $why) = @_;

    my $conn = $self->{+CONNECTION};
    unless ($self->{+_CAN_CONNECT}) {
        croak "An offline ORM has no database connection, so $name cannot be used" if $conn && $conn->isa('DBIx::QuickORM::Connection::Offline');
        croak "This ORM was given a 'dbh', so it cannot open another database connection, which $name needs. Build the ORM with 'connect' or 'credentials' instead";
    }

    return unless $conn && $conn->pid;    # never opened, or already closed
    croak "This ORM's database cannot be opened by a second connection (an in-memory SQLite database, or DuckDB), so $name cannot connect again"
        unless $conn->dialect->supports_second_connection($conn->dbh);

    $conn->_close($why // "its connection was closed by $name");
    return;
}

use constant REPLICA_DOWN_SECONDS => 30;

my %REPLICA_STRATEGY = (first => 1, any => 1, rr => 1);
my %SHARED_KEYS      = map { $_ => 1 } qw/dsn user pass attrs/;
my %NODE_KEYS        = map { $_ => 1 } qw/dsn user pass attrs connect primary fallback replica/;

# Builds one record per node: its name, its roles, and its connector. A replica node's record is also the slot of its
# replica connection. dbh, connect, and credentials become a pool of one node named 'primary'. Only the shape is
# checked here. The main connection opens in new(), and a replica connects on its first use.
sub _setup_pool {
    my $self = shift;

    my @forms = grep { exists $self->{$_} } qw/dbh connect credentials/;
    $self->{+_CAN_CONNECT} = !exists $self->{dbh};

    my @nodes;
    if (exists $self->{pool}) {
        croak "'pool' cannot be combined with " . join(', ' => map { "'$_'" } @forms) . ". List every node in the pool" if @forms;

        my @list   = @{delete $self->{pool}};
        my $shared = ref($list[0]) eq 'HASH' ? shift(@list) : {};
        my @bad    = sort grep { !$SHARED_KEYS{$_} } keys %$shared;
        croak "Unknown key(s) in the shared options of 'pool': " . join(', ' => @bad) . ". Shared options hold only dsn, user, pass, and attrs" if @bad;
        croak "'pool' must list name => \\%node pairs after the optional hashref of shared options"                                             if @list % 2;

        my %seen;
        while (@list) {
            my ($name, $node) = splice(@list, 0, 2);
            croak "Each node in 'pool' needs a name, a non-empty string" unless defined($name) && !ref($name) && length($name);
            croak "The node '$name' cannot be named first, any, or rr, which replica() reads as strategies" if $REPLICA_STRATEGY{$name};
            croak "Two nodes in 'pool' are named '$name'"                                                   if $seen{$name}++;
            push @nodes => $self->_pool_node($name, $node, $shared);
        }
    }
    else {
        croak "new() needs 'pool', or exactly one of 'dbh', 'connect', or 'credentials'" unless @forms;
        @nodes = ({name => 'primary', primary => 1, connector => $self->_connector_for($self)});
    }

    for my $role (qw/primary fallback/) {
        my %by;
        for my $node (grep { $_->{$role} } @nodes) {
            my $other = $by{$node->{$role}};
            croak "The nodes '$other' and '$node->{name}' both have $role => $node->{$role}. Give each a different number" if defined $other;
            $by{$node->{$role}} = $node->{name};
        }
    }
    croak "'pool' needs at least one node with 'primary'" unless grep { $_->{primary} } @nodes;

    $self->{+NODES}        = {map { ($_->{name} => $_) } @nodes};
    $self->{+MAIN_ORDER}   = [(sort { $a->{primary} <=> $b->{primary} } grep { $_->{primary} } @nodes), (sort { $a->{fallback} <=> $b->{fallback} } grep { $_->{fallback} } @nodes)];
    $self->{+REPLICAS}     = [grep { $_->{replica} } @nodes];
    $self->{+REPLICA_TURN} = 0;
    $self->{+CONNECTOR}    = $self->{+MAIN_ORDER}->[0]->{connector};
    return;
}

# Checks one node of 'pool', merges the shared options into it, and returns its record.
sub _pool_node {
    my $self = shift;
    my ($name, $node, $shared) = @_;

    croak "The node '$name' in 'pool' must be a hashref" unless ref($node) eq 'HASH';
    my @bad = sort grep { !$NODE_KEYS{$_} } keys %$node;
    croak "Unknown key(s) in the node '$name': " . join(', ' => @bad) . ". The keys are: " . join(', ' => sort keys %NODE_KEYS) if @bad;

    my %record = (name => $name);
    for my $role (qw/primary fallback/) {
        my $n = $node->{$role} or next;    # 0, undef, and absent all mean the node does not have the role
        croak "'$role' in the node '$name' must be a positive whole number, got '$n'" unless !ref($n) && $n =~ m/^[1-9][0-9]*\z/;
        $record{$role} = 0 + $n;
    }
    $record{replica} = 1 if $node->{replica};
    croak "The node '$name' has no role. Give it 'primary', 'fallback', or 'replica'" unless $record{primary} || $record{fallback} || $record{replica};
    croak "The node '$name' has both 'primary' and 'fallback'. Give it one of them" if $record{primary} && $record{fallback};

    if (exists $node->{connect}) {
        my @also = grep { exists $node->{$_} } qw/dsn user pass attrs/;
        croak "The node '$name' has 'connect' and " . join(', ' => map { "'$_'" } @also) . ". A connect sub makes its own connection, so give one or the other" if @also;
        croak "'connect' in the node '$name' must be a code reference" unless ref($node->{connect}) eq 'CODE';
        $record{connector} = $node->{connect};
        return \%record;
    }

    for my $where ([$shared, "the shared options of 'pool'"], [$node, "the node '$name'"]) {
        my ($attrs, $label) = ($where->[0]->{attrs}, $where->[1]);
        croak "'attrs' in $label must be a hashref" if defined($attrs) && ref($attrs) ne 'HASH';
        croak "Do not turn AutoCommit off in 'attrs' in $label. The ORM manages transactions" if $attrs && exists($attrs->{AutoCommit}) && !$attrs->{AutoCommit};
    }

    my %creds = map { exists($node->{$_}) ? ($_ => $node->{$_}) : exists($shared->{$_}) ? ($_ => $shared->{$_}) : () } qw/dsn user pass/;
    croak "The node '$name' needs a 'dsn', its own or in the shared options, or a 'connect' sub" unless $STR->($creds{dsn});
    my %attrs = (%{$shared->{attrs} // {}}, %{$node->{attrs} // {}});
    $creds{attrs} = \%attrs if %attrs;

    $record{connector} = $self->_connector_for({credentials => \%creds});
    return \%record;
}

# Returns a new handle for the main connection, from the pinned node if there is a pin (see reconnect($name)), and
# otherwise from the first primary or fallback node that connects, which becomes the main node. Every walk starts from
# the top of the order, so the ORM returns to the first primary once it is back. Only a failure to get a handle moves on
# to the next node. A handle the ORM cannot use and a failed session setup croak later, in the caller.
sub _main_dbh {
    my $self = shift;

    my @errors;
    my $pinned = $self->{+PINNED};
    for my $node ($pinned ? $self->{+NODES}->{$pinned} : @{$self->{+MAIN_ORDER}}) {
        my ($dbh, $err) = $self->_node_dbh($node);
        if (defined $dbh) {
            @{$self}{+MAIN_NODE, +CONNECTOR} = ($node->{name}, $node->{connector});
            return $dbh;
        }
        push @errors => [$node, $err];
    }
    $self->_no_main_node(@errors);
}

# Returns a new handle from the node's connector, or (undef, $error) when it dies or returns nothing.
sub _node_dbh {
    my $self = shift;
    my ($node) = @_;
    my $dbh;
    return (undef, $@)                               unless eval { $dbh = $node->{connector}->(); 1 };
    return (undef, $self->_no_handle($node->{name})) unless defined $dbh;
    return $dbh;
}

# The error for a connect sub that returned nothing, which counts as a node that is down.
sub _no_handle {
    my $self = shift;
    my ($name) = @_;
    return "The connect sub of the node '$name' returned no database handle";
}

# Dies after every primary and fallback node failed to connect. A single error keeps its text, and gets the caller's
# location unless it already ends in a newline. An error object passes through as it is.
sub _no_main_node {
    my $self   = shift;
    my @errors = @_;
    if (@errors == 1) {
        my $err = $errors[0]->[1];
        die $err if ref($err) || $err =~ m/\n\z/;
        croak $err;
    }
    croak "No primary or fallback node could connect:\n" . join('' => map { "  $_->[0]->{name}: " . ($_->[1] =~ s/\s+\z//r) . "\n" } @errors);
}

# Checks the arguments of replica() on a handle, and returns the choice stored on the handle: {one => $node}, or
# {strategy => $strategy, list => \@nodes}, where a node is its record.
sub _replica_choice {
    my $self = shift;
    my @args = @_;

    return {one => $self->_replica_node($args[0])} if @args == 1 && !(defined($args[0]) && !ref($args[0]) && $REPLICA_STRATEGY{$args[0]});

    my $strategy = @args ? shift(@args) : $self->{+REPLICA_ASSIGNMENT};
    croak "replica() takes a strategy (first, any, or rr) before a list of replicas, got '" . ($strategy // 'undef') . "'"
        unless defined($strategy) && !ref($strategy) && $REPLICA_STRATEGY{$strategy};
    return {strategy => $strategy, list => [@args ? map { $self->_replica_node($_) } @args : @{$self->{+REPLICAS} // []}]};
}

sub _replica_node {
    my $self = shift;
    my ($name) = @_;
    croak "replica() takes replica names" unless defined($name) && !ref($name) && length($name);
    my $node = ($self->{+NODES} // {})->{$name};
    unless ($node) {
        my @names = map { $_->{name} } @{$self->{+REPLICAS} // []};
        croak "No replica is named '$name'. " . (@names ? "The replicas: " . join(', ' => @names) : "This ORM has no replica nodes");
    }
    croak "The node '$name' is not a replica. Give it replica => 1 in 'pool' to read from it" unless $node->{replica};
    return $node;
}

# Returns the Connection that the query of a replica handle runs on, and the replica's record. When every replica in the
# strategy's list is down, or the list is empty, it returns the main Connection and no record. It croaks for a replica
# that connects but fails its session setup, or that returns a handle the ORM cannot use.
sub _replica_connection {
    my $self = shift;
    my ($choice) = @_;

    if (my $replica = $choice->{one}) {
        my ($conn, $err) = $self->_use_replica($replica);
        $FAIL->(undef, "The replica '$replica->{name}' could not connect: " . ($err =~ s/\s+\z//r)) unless $conn;
        return ($conn, $replica);
    }

    my @list = @{$choice->{list}};
    if ($choice->{strategy} eq 'any') {
        @list = shuffle(@list);
    }
    elsif ($choice->{strategy} eq 'rr' && @list) {
        my $start = $self->{+REPLICA_TURN}++ % @list;
        @list = (@list[$start .. $#list], @list[0 .. $start - 1]);
    }

    for my $replica (@list) {
        next if ($replica->{down_until} // 0) > time;
        my ($conn, $err) = $self->_use_replica($replica);
        return ($conn, $replica) if $conn;
        $WARN->(undef, "The replica '$replica->{name}' could not connect, so queries skip it for " . REPLICA_DOWN_SECONDS() . " seconds. The error: $err");
    }

    return $self->connection;
}

# Returns the replica's Connection, connecting it when needed, or (undef, $error) after marking it down.
sub _use_replica {
    my $self = shift;
    my ($replica) = @_;
    my ($conn, $err) = $self->_slot_connection($replica);
    if   ($conn) { delete $replica->{down_until} }
    else         { $replica->{down_until} = time + REPLICA_DOWN_SECONDS() }
    return ($conn, $err);
}

sub _close_replicas {
    my $self = shift;
    my ($name) = @_;
    for my $replica (@{$self->{+REPLICAS} // []}) {
        delete $replica->{down_until};
        my $conn = $replica->{+CONNECTION} or next;
        $conn->_close("its connection was closed by $name");
    }
    return;
}

# Opens a new Connection with the settings of $conn, and dies on every error. Options:
#   - node: the record of a replica, to open it there. A failed statement then resets the last use of the replica's
#     slot. The default is the current main node, and the main slot.
#   - dbh: the handle of the node, when it is open already.
sub _connect_like {
    my $self = shift;
    my ($conn, %opts) = @_;
    my $node = $opts{node} // $self->{+NODES}->{$self->{+MAIN_NODE}};
    my $dbh  = $opts{dbh}  // $node->{connector}->() // confess $self->_no_handle($node->{name});

    my $why = DBIx::QuickORM::Connection->_dbh_problem($dbh);
    confess "The connect sub of the node '$node->{name}' returned a handle the ORM cannot use: $why" if $why;
    my $driver = $dbh->{Driver}->{Name};
    confess "The node '$node->{name}' uses the driver '$driver', but the ORM's first connection uses '$self->{+DRIVER}'. Every node must use the same driver" if $driver ne $self->{+DRIVER};

    my @args = (
        dbh     => $dbh,
        db_map  => $self->{+FINISHED_MAP},
        dialect => $conn->_given_dialect,
        map { $_ => $conn->$_ } qw/retain_cache enforce_canon debug isolation time_zone datetime_parsers lookup_class/,
    );
    return $self->_connect($opts{node} // $self, $node->{name}, @args);
}

my @DEFAULT_AUTOTYPE = qw/UUID JSON DateTime Boolean/;

sub _copy_map {
    my $self = shift;
    my ($given) = @_;

    my $data = blessed($given) && $given->isa('DBIx::QuickORM::Map') ? $given->dump : $given;
    croak "'db_map' must be a DBIx::QuickORM::Map or a hashref of map data" unless ref($data) eq 'HASH';

    # The records are copied before wrapping, because the map sets each record's name in place and the caller's
    # hashes must not change.
    my %records = map { my $r = $data->{$_}; ($_ => blessed($r) && $r->isa('DBIx::QuickORM::Map::Table') ? $r->() : $r) } keys %$data;
    return DBIx::QuickORM::Map->new(tables => DBIx::QuickORM::Map->_copy(\%records));
}

# Returns the arguments that name tables, without the elective tables the database lacks.
sub _without_absent {
    my $self   = shift;
    my ($map)  = @_;
    my %absent = map { $map->table_ref($_) ? () : ($_ => 1) } @{$self->{+ELECTIVE} // []} or return;

    my %args;
    for my $arg (TYPES(), OMIT(), DEFAULT_FIELDS(), PKS(), ROW_CLASSES(), READ_BACK_TABLES(), FKS()) {
        my $given = $self->{$arg} or next;
        $args{$arg} = {map { $absent{$_} ? () : ($_ => $given->{$_}) } keys %$given};
    }
    for my $links (values %{$args{+FKS} // {}}) {
        $links = {map { $absent{$_} ? () : ($_ => $links->{$_}) } keys %$links};
    }
    return %args;
}

sub _lacks_elective {
    my $self = shift;
    my ($name) = @_;
    return 0 if $self->db_map->table_ref($name);
    return scalar grep { $_ eq $name } @{$self->{+ELECTIVE} // []};
}

sub _absent_note { $_[0]->connection->_absent_note($_[1]) }

sub _setup_map {
    my $self = shift;
    my ($map, $given, $internal) = @_;

    # Set only while the map is built, so the ORM's own settings keep the absent tables. A later connect may reach a
    # node that has them.
    my %present = $self->_without_absent($map);
    local @{$self}{keys %present} = values %present;

    $self->_apply_types($map, $given);
    $self->_apply_fks($map);
    $self->_apply_pks($map);
    $self->_apply_default_fields($map);
    $self->_apply_row_classes($map, $internal);
    $self->_apply_key_types($map);
    $self->_finish_fields($map);
    $self->_apply_read_back($map, $given);
    $self->_install_accessors($map) unless $internal;
}

# Puts the tables' read_back modes into their map records. Only a map given to new() can hold modes of its own, so only
# then is every record checked.
sub _apply_read_back {
    my $self = shift;
    my ($map, $given) = @_;
    my $tables = $self->{+READ_BACK_TABLES} // {};
    return unless $given || %$tables;

    for my $table (sort keys %$tables) {
        my $record = $map->table_ref($table) or croak "'read_back' names the table '$table', which is not in the database map";
        $record->{read_back} = $tables->{$table};
    }
    return unless $given;

    my $records = $map->dump;
    for my $table (sort keys %$records) {
        my $record = $records->{$table};
        next unless exists $record->{read_back};
        ($record->{read_back}, my $bad) = DBIx::QuickORM::Connection->_read_back_mode($record->{read_back});
        croak "$bad (the read_back of the table '$table')" if $bad;
    }
}

# Returns the autotype and append_autotype classes, in order.
sub _autotype_list {
    my $self = shift;

    return [
        (map { $self->_load_type(autotype => $_) } exists $self->{+AUTOTYPE} ? @{$self->{+AUTOTYPE} // []} : @DEFAULT_AUTOTYPE),
        (map { $self->_load_type(append_autotype => $_) } @{$self->{+APPEND_AUTOTYPE} // []}),
    ];
}

# Made at the first connect, and kept, so every later node and temporary table uses the same column types.
sub _type_mapper {
    my $self = shift;
    return $self->{+TYPE_MAPPER} //= DBIx::QuickORM::Process::TypeMapper->new(dialect => $self->{+CONNECTION}->dialect, types => $self->_autotype_list, column_types => $self->{+COLUMN_TYPES});
}

# Checks the arguments types and type_options, and gives every field its type class and its hints.
sub _apply_types {
    my $self = shift;
    my ($map, $given) = @_;

    my %known = (
        format   => ['a code reference',                     sub { ref($_[0]) eq 'CODE' }],
        generate => ["'none', 'prefer_db', or 'prefer_orm'", sub { defined($_[0]) && $_[0] =~ m/^(?:none|prefer_db|prefer_orm)\z/ }],
    );
    my $check = sub {
        my ($arg, $what, $hints, @keys) = @_;
        my @bad = sort grep { !$known{$_} } keys %$hints;
        croak "Unknown key(s) for $what in '$arg': " . join(', ' => @bad) . '. The keys are: ' . join(', ' => @keys, sort keys %known) if @bad;
        for my $name (sort keys %$hints) {
            croak "\u$what needs $known{$name}->[0] for '$name' in '$arg'" unless $known{$name}->[1]->($hints->{$name});
        }
    };

    my (%classes, %class_hints);
    my $types = $self->_table_arg($map, TYPES());
    for my $table (sort keys %$types) {
        my $fields = $types->{$table};
        $self->_check_fields($map, TYPES(), $table, sort keys %$fields);

        for my $name (keys %$fields) {
            my $field = $map->field($table, $name);
            my %hints = ref($fields->{$name}) ? %{$fields->{$name}} : (class => $fields->{$name});
            $classes{$table}->{$name} = delete $hints{class} if exists $hints{class};
            $check->(TYPES(), "the field '$name' of the table '$table'", \%hints, 'class');
            delete @{$field}{keys %known};
            @{$field}{keys %hints} = values %hints;
        }
    }

    my $options = $self->{+TYPE_OPTIONS} // {};
    for my $type (sort keys %$options) {
        my $hints = $options->{$type};
        $check->(TYPE_OPTIONS(), "the type '$type'", $hints);
        my $class = $self->require_type($type, TYPE_OPTIONS());
        $class_hints{$class}->{$_} = $hints->{$_} for keys %$hints;
    }

    $self->_set_field_types($map, $given, \%classes, \%class_hints);
}

# Sets the type class of every field in the map, and then the hints of the class that the field lacks. The first of these
# that applies sets the type:
#   1. The types argument. An undef there removes the type.
#   2. The type that the field has already, in a map given to new() without autotype or append_autotype.
#   3. The type that the table class declares for the column.
#   4. Autotype, for a scanned map, and for a map given to new() with autotype or append_autotype.
sub _set_field_types {
    my $self = shift;
    my ($map, $given, $classes, $class_hints) = @_;

    my $keep     = $given && !exists $self->{+AUTOTYPE} && !exists $self->{+APPEND_AUTOTYPE};
    my $declared = $self->{_declared_types} ? $self->{_declared_types}->() : {};
    my $mapper   = $keep                    ? undef                        : $self->_type_mapper;

    my @bad;
    my $tables = $map->dump;
    for my $table (keys %$tables) {
        my $fields = $tables->{$table}->{fields};
        my ($set, $mine) = ($classes->{$table} // {}, $declared->{$table} // {});
        for my $name (keys %$fields) {
            my $field = $fields->{$name};
            my $class;

            if (exists $set->{$name}) {
                $class = $set->{$name};
                $class = $self->require_type($class, "field '$name' of the table '$table' in 'types'") if defined $class;
            }
            elsif ($keep && defined $field->{orm_type}) { $class = $self->require_type("+$field->{orm_type}", "field '$name' of the table '$table' in 'db_map'") }
            elsif (defined $mine->{$name})              { $class = $self->require_type($mine->{$name}, "column '$name' of the table '$table'") }
            elsif ($mapper)                             { $class = $mapper->orm_type_for($name, $field) }

            if (defined $class) {
                $field->{orm_type} = $class;
                my $hints = $class_hints->{$class} or next;
                $field->{$_} //= $hints->{$_} for keys %$hints;
            }
            else {
                delete $field->{orm_type};
                my $hint = defined($field->{format}) ? 'format' : defined($field->{generate}) ? 'generate' : next;
                push @bad => "The field '$name' of the table '$table' has '$hint' but no type, and '$hint' applies only to a field with a type. Give the field a type too";
            }
        }
    }
    croak((sort @bad)[0]) if @bad;
}

sub _apply_fks {
    my $self = shift;
    my ($map) = @_;

    my $fks = $self->_table_arg($map, FKS());
    for my $table (sort keys %$fks) {
        for my $other (sort keys %{$fks->{$table}}) {
            croak "'fks' names the table '$other', which is not in the database map" unless $map->table_ref($other);

            for my $link (@{$fks->{$table}->{$other}}) {
                $self->_check_fields($map, FKS(), $table, sort keys %$link);
                $self->_check_fields($map, FKS(), $other, sort values %$link);
                $self->_add_fk($map, $table, $other, $link);
            }
        }
    }
}

sub _apply_pks {
    my $self  = shift;
    my ($map) = @_;
    my $pks   = $self->_table_arg($map, PKS());
    for my $name (sort keys %$pks) {
        my $record = $map->table_ref($name);
        croak "'pks' lists no fields for '$name'" unless @{$pks->{$name}};
        croak "The table '$name' already has a primary key (" . join(', ' => @{$record->{pk}}) . "), so neither 'pks' nor the 'pk' of a table sub can set another"
            if !$record->{view} && $record->{pk} && @{$record->{pk}};
        $self->_check_fields($map, PKS(), $name, @{$pks->{$name}});
        $record->{pk} = [@{$pks->{$name}}];
    }
}

sub _apply_default_fields {
    my $self = shift;
    my ($map) = @_;

    my $omit   = $self->_table_arg($map, OMIT());
    my $fields = $self->_table_arg($map, DEFAULT_FIELDS());

    my @both = sort grep { exists $fields->{$_} } keys %$omit;
    croak "'omit' and 'default_fields' both name the table(s): " . join(', ' => @both) if @both;

    for my $table (sort keys %$omit) {
        $self->_check_fields($map, OMIT(), $table, @{$omit->{$table}});

        my %omit = map  { $_ => 1 } @{$omit->{$table}};
        my @pk   = grep { $omit{$_} } @{$map->pk($table) // []};
        croak "'omit' names primary key field(s) of the table '$table': " . join(', ' => @pk) if @pk;

        $self->_set_default_fields($map, OMIT(), $table, grep { !$omit{$_} } keys %{$map->table_ref($table)->{fields}});
    }

    for my $table (sort keys %$fields) {
        $self->_check_fields($map, DEFAULT_FIELDS(), $table, @{$fields->{$table}});
        $self->_set_default_fields($map, DEFAULT_FIELDS(), $table, @{$fields->{$table}}, @{$map->pk($table) // []});
    }

    my $auto    = $self->{+AUTO_OMIT} or return;
    my @classes = map { $self->require_type($_, 'auto_omit') } @{$auto->{types} // []};
    my $dialect = $self->{+CONNECTION}->dialect;
    my %db      = map { (($dialect->base_type($_))[0] => 1) } @{$auto->{db_types} // []};

    for my $table (sort grep { !exists($omit->{$_}) && !exists($fields->{$_}) } keys %{$map->tables}) {
        my $t = $map->table_ref($table);
        next if $t->{default_fields};     # a given db_map already set this table's default_fields
        next unless @{$t->{pk} // []};    # a field left out could never be fetched for a row without a key

        my %key = map { $_ => 1 } @{$t->{pk}}, map { @$_ } @{$t->{unique} // []};
        for my $links (values %{$t->{fk} // {}}) {
            $key{$_} = 1 for map { keys %$_ } @$links;
        }

        my @keep = grep {
            my $field = $t->{fields}->{$_};
            my $type  = $field->{orm_type};
            $key{$_} || !($db{$field->{type} // ''} || ($type && grep { $type->isa($_) } @classes));
        } keys %{$t->{fields}};
        $self->_set_default_fields($map, AUTO_OMIT(), $table, @keep) if @keep < keys %{$t->{fields}};
    }
}

sub _apply_row_classes {
    my $self = shift;
    my ($map, $internal) = @_;

    my $classes = $self->_table_arg($map, ROW_CLASSES());
    $map->table_ref($_)->{row_class} = $classes->{$_} for keys %$classes;

    if (defined($self->{+GENERATE_ROW_CLASSES}) && !$internal) {
        $self->_generate_row_classes($map);
    }
    elsif (defined $self->{+ROW_NAMESPACE}) {
        for my $name (grep { !exists $map->table_ref($_)->{row_class} } sort keys %{$map->tables}) {
            my $class = $self->_row_namespace_class($name) // next;
            $map->table_ref($name)->{row_class} = $class;
        }
    }

    $self->load_row_class($_) for grep { defined } $self->{+ROW_CLASS}, map { $_->{row_class} } values %{$map->dump};
}

# The class named after the table under row_namespace, or undef if there is none.
sub _row_namespace_class {
    my $self   = shift;
    my ($name) = @_;
    my $ns     = $self->{+ROW_NAMESPACE} // return undef;

    my $class = $self->_namespace_class(ROW_NAMESPACE(), $ns, $name) // return undef;
    my $what  = "'row_namespace' gives the table '$name' the row class '$class', which";
    return undef unless $class->can('new') || load_class($what, $class, 1);
    $class->DOES('DBIx::QuickORM::Role::Row') or croak "$what does not compose DBIx::QuickORM::Role::Row";
    return $class;
}

# A table keeps a row class that it was given and that no other table uses. Any other table gets its class from
# row_namespace, or else from generate_row_classes.
sub _generate_row_classes {
    my $self  = shift;
    my ($map) = @_;
    my $base  = $self->{+ROW_CLASS};

    my %resolved = map { ($_ => $self->_row_class($_, $map->table($_))) } keys %{$map->tables};
    my %users;
    $users{$_}++ for grep { defined } values %resolved;

    for my $name (sort keys %resolved) {
        my $t      = $map->table_ref($name);
        my $parent = $resolved{$name};
        if (defined $parent) {
            next if $users{$parent} == 1 && !(defined($base) && $parent eq $base);
        }
        else {
            next if exists $t->{row_class};    # the table's row class is set to undef, so its rows stay hashrefs
        }

        # With no parent, only row_namespace can give the table a class.
        my $class = $self->_row_namespace_class($name) // (defined($parent) ? $self->_generated_class($name, $parent) : undef) // next;
        $t->{row_class} = $class;
    }
}

# Classes created by generate_row_classes, in any ORM of this process, as {$class => {parent => $class, accessors => 1
# or 0}}.
my %GENERATED;

# The class named after the table under the generate_row_classes namespace. Creates it as a subclass of $parent if it
# does not exist.
sub _generated_class {
    my $self = shift;
    my ($name, $parent) = @_;
    my $gen = $self->{+GENERATE_ROW_CLASSES};

    my $class = $self->_namespace_class(GENERATE_ROW_CLASSES(), $gen->{namespace}, $name) // return undef;
    my $what  = "'generate_row_classes' gives the table '$name' the row class '$class', which";

    if (my $had = $GENERATED{$class}) {
        return $class if $had->{parent} eq $parent && $had->{accessors} == $gen->{accessors};
        croak "$what an earlier ORM created with the parent '$had->{parent}' and accessors $had->{accessors}. This ORM needs the parent '$parent' and accessors $gen->{accessors}. Use another namespace";
    }
    return $class if $class->can('new') || load_class($what, $class, 1);

    $self->load_row_class($parent);
    no strict 'refs';
    @{"${class}::ISA"}               = ($parent);
    *{"${class}::qorm_single_table"} = sub { $name };

    # Only turns accessors on. With a false setting the class inherits its parent's qorm_accessors().
    *{"${class}::qorm_accessors"} = sub { 1 }
        if $gen->{accessors};

    $GENERATED{$class} = {parent => $parent, accessors => $gen->{accessors}};
    return $class;
}

# Installs accessors on the row classes that ask for them. Croaks if such a class is not for the one table that uses
# it.
sub _install_accessors {
    my $self = shift;
    my ($map) = @_;

    my %tables;
    for my $name (sort keys %{$map->tables}) {
        my $class = $self->_row_class($name, $map->table($name)) // next;
        push @{$tables{$class}} => $name;
    }

    my %classes;
    for my $class (sort keys %tables) {
        my $generate = $class->can('qorm_accessors') && $class->qorm_accessors;
        next unless $generate || $class->can('qorm_field_accessors') || $class->can('qorm_fk_accessors');

        my $single = $class->can('qorm_single_table') ? $class->qorm_single_table : undef;
        croak "The row class '$class' of the table '$tables{$class}->[0]' asks for accessors, but its qorm_single_table() returns undef. Only a class for one table gets accessors: define qorm_single_table() in it, or use 'generate_row_classes'"
            unless defined $single;

        my ($other) = grep { $_ ne $single } @{$tables{$class}};
        croak "The row class '$class' is for the table '$single' (from its qorm_single_table()), but the table '$other' uses it. A class with accessors may serve only the table it names"
            if defined $other;

        $classes{$class} = {table => $single, generate => $generate ? 1 : 0};
    }
    return unless %classes;

    # The accessor of an elective table the database lacks croaks when it is called.
    my %absent = map { $_ => 1 } grep { !$map->table_ref($_) } @{$self->{+ELECTIVE} // []};

    require DBIx::QuickORM::Process::InstallAccessors;
    DBIx::QuickORM::Process::InstallAccessors->new(map => $map, classes => \%classes, absent => \%absent)->install;
}

my $DEFAULT_ROW_CLASS_NAME = sub {
    join '' => map { ucfirst } split /_/ => $_[0];
};

sub _namespace_class {
    my $self = shift;
    my ($arg, $ns, $table) = @_;
    my $part = ($self->{+ROW_CLASS_NAME} // $DEFAULT_ROW_CLASS_NAME)->($table);
    return undef unless defined $part;
    return "${ns}::$part" if $part =~ m/^[A-Za-z_]\w*\z/;
    carp "'$arg' skips the table '$table': '$part' is not a valid class name part";
    return undef;
}

sub _apply_key_types {
    my $self = shift;
    my ($map) = @_;

    for my $name (keys %{$map->tables}) {
        my $table = $map->table_ref($name);
        delete $table->{pk_types};
        my @types = map { $table->{fields}->{$_}->{orm_type} } @{$table->{pk} // []};
        next unless grep { defined } @types;

        for my $i (grep { defined $types[$_] } 0 .. $#types) {
            my $field = $table->{pk}->[$i];
            my $rec   = $table->{fields}->{$field};
            croak "The primary key field '$field' of the table '$name' has the type '$types[$i]', which has no canonical_key_value(). Pass types => {'$name' => {'$field' => undef}} to key it by its plain value"
                unless $types[$i]->can('canonical_key_value');
            croak "The primary key field '$field' of the table '$name' has generate => 'prefer_orm', but the database refuses values for it (such as GENERATED ALWAYS AS IDENTITY). Give it generate => 'prefer_db'"
                if ($rec->{generate} // '') eq 'prefer_orm' && $rec->{db_refuses_value} && $types[$i]->can('generate_key_value');
        }
        $table->{pk_types} = \@types;
    }
}

# The last step for the fields, which needs their final types.
sub _finish_fields {
    my $self = shift;
    my ($map) = @_;

    for my $table (values %{$map->dump}) {
        for my $field (values %{$table->{fields}}) {
            my $type = $field->{orm_type};

            # SQLite gives a computed field of a view, such as UPPER(name), no column type. If no type class took the
            # field, its values must go in as text, since a blob never equals a text.
            $field->{affinity} = $type ? 'binary' : 'string' if $table->{view} && defined($field->{db_type}) && !length($field->{db_type});

            delete $field->{passthrough};
            $field->{passthrough} = 1 if $type && $type->can('inflate_is_identity') && $type->inflate_is_identity($field);
        }
    }
}

# Returns an argument that is a hashref of table => value, after checking that the map has its tables.
sub _table_arg {
    my $self = shift;
    my ($map, $arg) = @_;

    my $value = $self->{$arg} // {};
    for my $table (sort keys %$value) {
        croak "'$arg' names the table '$table', which is not in the database map" unless $map->table_ref($table);
    }

    return $value;
}

sub _check_fields {
    my $self = shift;
    my ($map, $arg, $table, @fields) = @_;

    for my $field (@fields) {
        croak "'$arg' names the field '$field' of the table '$table', which is not in the database map" unless $map->field($table, $field);
    }
}

sub _lookup_class {
    my $self = shift;
    my ($name) = @_;

    return $name =~ m/^\+(.+)$/ ? $1 : "DBIx::QuickORM::LookupTable::$name";
}

sub _load_type {
    my $self = shift;
    my ($arg, $type) = @_;

    my $class = $self->require_type($type, $arg);

    croak "'$arg' names the type '$class', which does not compose DBIx::QuickORM::Role::Type" unless $class->can('type_info');
    my $info = $class->type_info;
    croak "'$arg' names the type '$class', whose db_type_map() has neither 'claims' nor 'patterns'" unless @{$info->{claims} // []} || @{$info->{patterns} // []};
    return $class;
}

sub _add_fk {
    my $self = shift;
    my ($map, $table, $other, $link) = @_;

    my $ours  = join "\0" => sort keys %$link;
    my $known = $map->table_ref($table)->{fk}->{$other} //= [];

    for my $have (@$known) {
        next   unless join("\0" => sort keys %$have) eq $ours;
        return unless grep { $have->{$_} ne $link->{$_} } keys %$link;
        croak "'fks' defines a foreign key from '$table' to '$other' on (" . join(', ' => sort keys %$link) . "), but the table already has a different one on the same field(s)";
    }

    push @$known => {%$link};
}

sub _set_default_fields {
    my $self = shift;
    my ($map, $arg, $table, @fields) = @_;

    my %seen;
    @fields = sort grep { !$seen{$_}++ } @fields;
    croak "'$arg' leaves no fields to select from the table '$table'" unless @fields;

    $map->table_ref($table)->{default_fields} = \@fields;
}

no Importer;    # imported functions are not methods

1;

__END__

=head1 SOURCE

The source code repository for DBIx-QuickORM can be found at
L<https://github.com/exodist/DBIx-QuickORM>.

=head1 AI/LLM POLICY AND INFORMATION

This project does allow the use of AI/LLM in contributions. However, it is not a
low-effort "slop" project. The project was originally entirely hand-coded
without AI/LLM, and its intended audience is humans writing code, not bots. It
has since been reworked several times and AI/LLM tools have been used to
shuffle around and restructure much of the code. It was never unreviewed or
low-effort.

I cannot promise some hard to read AI documentation will not slip through, and
I cannot promise the AI/LLM portions of the code are bug free. But I can say
they have been held to the same standard as any human contribution, including
my own. Humans can also write bugs and bad documentation. I do review what
agents produce, and I have caught many cases of terrible documentation wording,
terrible code, and bugs where the agent was a moron. I am sure plenty of others
have slipped through despite my thorough review.

If you want to avoid AI/LLM code completely, use another distribution. If you
want to send me slop or unreviewed and terrible low-effort PRs then use
another distribution. Responsible and vetted AI use is perfectly acceptable.

Discussions, PRs and bug reports should remain civil, and must not become a
place to debate if or when AI/LLM should be used. That said, we absolutely can
call out low-effort slop, and reject it for that reason. But AI/LLM being
involved is not in itself enough to reject submissions, so long as the quality
is good, and the person submitting it understands it, reviews it, and stands by
it.

The full AI/LLM policy is covered in the AI_AND_LLM_POLICY.md file included with
this distribution.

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
