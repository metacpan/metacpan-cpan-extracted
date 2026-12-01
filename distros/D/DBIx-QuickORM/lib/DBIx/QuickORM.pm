package DBIx::QuickORM;
use strict;
use warnings;

our $VERSION = '0.000033';

use Carp qw/carp croak/;
use List::Util qw/first/;
use Scalar::Util qw/blessed/;
use DBI();

use DBIx::QuickORM::Connection();
use DBIx::QuickORM::Handle();
use DBIx::QuickORM::RowState();
use DBIx::QuickORM::Map();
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

# Our own new() wraps init(). Predeclared so Object::HashBase does not add one.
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
    +table_fields
    <where_builders
    +fast_bless
    +finished_map
    <pks
    <elective
};

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM - An ORM that quickly gives you what you need with minimal boilerplate, and easily extends to more complex use cases.

=head1 EXPERIMENTAL STATUS

This distribution is still considered experimental and may change
significantly without warning.

Once we release version 1.x, we will have a settled final shape and will be
careful about breaking public APIs. Until then there is no guarantee of
compatibility between releases.

=head1 WHERE TO START

New to the ORM? Read L<DBIx::QuickORM::Manual::Quickstart>: short examples of
everything most applications need. See L<DBIx::QuickORM::Manual> for
additional resources.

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

=head1 DESCRIPTION

Connect and start working. DBIx::QuickORM scans the live database and uses
what it finds as the schema. There is no schema, table, or column metadata
to declare. Most of it is automatic. Insert, find, update, delete, and query
rows right away.

Rows come back as L<DBIx::QuickORM::Row> objects, but custom row classes can be
defined, or you can request plain hashrefs be returned if you do not want the
overhead of a full row object.

When the scan gets something wrong, or you need custom behavior, it is easy to
adjust: omit fields by default, give a field a data type for inflation, add
foreign keys the database does not declare, and so on. See C<new> (under
L</Constructor>), or the easy to use DSL (L<DBIx::QuickORM::DSL>), for details.

Larger applications can declare the ORM and its row classes in their own
modules. See L<DBIx::QuickORM::ORM>.

Supported databases: PostgreSQL, MySQL, MariaDB, SQLite, and DuckDB.

=head1 SYNOPSIS

    use DBIx::QuickORM;

    my $orm = DBIx::QuickORM->new(
        credentials => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
    );

    my $bob = $orm->insert(users => {name => 'Bob'});
    my $row = $orm->find(users => $bob->field('id'));

    $bob->update({name => 'Robert'});

    my @roberts = $orm->handle('users')
        ->where({name => 'Robert'})
        ->all;

    $orm->txn(sub {
        $orm->insert(users => {name => 'Ann'});
        $orm->insert(users => {name => 'Cy'});
    });

    $bob->delete;

=head1 PUBLIC METHODS

The examples use the C<users> and C<posts> tables shown in the DESCRIPTION
of L<DBIx::QuickORM::Manual::Quickstart>, on PostgreSQL. C<$id> is a
C<users> primary key, and C<%credentials> holds C<dsn>, C<user>, and C<pass>.

=head2 Constructor

=over 4

=item $orm = DBIx::QuickORM->new(%args)

=item $orm = DBIx::QuickORM->new(\%args)

Connects, scans the database into a map of its tables and fields
(L<DBIx::QuickORM::Map>), and returns the ORM. Pass exactly one of C<dbh>,
C<connect>, or C<credentials>. An unknown argument croaks.

    my $orm = DBIx::QuickORM->new(
        credentials => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
        omit         => {users => ['prefs']},    # selected only when asked for
        row_classes  => {posts => undef},        # posts come back as plain hashrefs
        retain_cache => 1,                       # keep rows cached until clear_cache()
    );

The connection argument, one of:

=over 4

=item dbh => $dbh

A connected L<DBI> handle with C<RaiseError> and C<AutoCommit> on.

    my $dbh = DBI->connect(
        $dsn, $user, $pass,
        {
            RaiseError => 1,
            AutoCommit => 1,
        },
    );
    my $orm = DBIx::QuickORM->new(dbh => $dbh);

The ORM takes it over and may change its attributes. Using it elsewhere is
unsupported.

With this form the ORM cannot open a second connection: using the ORM from a
forked child croaks, and so do C<aside> and C<forked> on its handles (see
L<DBIx::QuickORM::Handle/Running elsewhere>).

=item connect => sub { ... }

A code reference that returns a new, uncached handle with C<RaiseError> and
C<AutoCommit> on each time it is called.

    my $orm = DBIx::QuickORM->new(
        connect => sub {
            DBI->connect(
                $dsn, $user, $pass,
                {
                    RaiseError => 1,
                    AutoCommit => 1,
                },
            );
        },
    );

Unlike C<dbh>, the ORM can open another handle, as a forked child does.

=item credentials => {dsn => $dsn, user => $user, pass => $pass, attrs => \%attrs}

Arguments for C<< DBI->connect >>. C<dsn> is required. C<user>, C<pass>, and
C<attrs> are optional.

    my $orm = DBIx::QuickORM->new(
        credentials => {
            dsn   => $dsn,
            user  => $user,
            pass  => $pass,
            attrs => {pg_server_prepare => 0},    # more DBI attributes
        },
    );

Other keys croak. C<RaiseError> and C<AutoCommit> are always turned on, and
C<AutoCommit> given false in C<attrs> croaks.

=back

The ORM manages transactions, so every form needs C<AutoCommit> on. A handle
with C<AutoCommit> off, or with a transaction already open, croaks.

The remaining arguments adjust the map. The database is scanned into a
L<DBIx::QuickORM::Map> unless C<db_map> is given, once per process (see
C<rescan>). These arguments then change it, in this order. Each type or row class they name is loaded during C<new>.

Some examples below use a table or view of their own (C<audit>, C<user_names>,
C<sessions>, C<files>), shown in a comment. Like any table, it must exist
before this process first scans the database, or pass C<rescan>.

Naming a table or field not in the map croaks, as does an argument of the
wrong type.

=over 4

=item db_map => $map

A L<DBIx::QuickORM::Map>, or a hashref of map data, used instead of a scan.

    # no scan: start from another ORM's map. Take it while that ORM has no
    # temporary tables or views, or the copy holds their records too.
    my $copy = DBIx::QuickORM->new(
        credentials => \%credentials,
        db_map      => $orm->db_map,
    );

It is deep-copied, so the original is never changed. The arguments below
adjust the copy.

=item rescan => 1

Scans the database even when this process scanned it before.

    # a migration, through its own database handle
    $migration_dbh->do('CREATE TABLE tags (id SERIAL PRIMARY KEY, name TEXT NOT NULL)');

    # without rescan, the map would come from this process's first scan: no tags
    my $orm = DBIx::QuickORM->new(
        credentials => \%credentials,
        rescan      => 1,
    );
    my $tag = $orm->insert(tags => {name => 'perl'});

The first scan of a database in a process is kept, and every later C<new>
without a C<db_map> starts from a copy of it, so building an ORM again (after
a lost connection, say) does not scan again. Each ORM still applies its own
arguments to its copy. The cache is keyed by which database the connection
reaches and what the session sees of it: the server, database, user, and
schema (or search path, or active roles), or the database file. In-memory
SQLite and DuckDB databases are never cached.

Tables changed after the first scan are not seen. Pass C<rescan> after
changing tables in a running process, as a migration script does, or restart
the process. L<DBIx::QuickORM::Connection/"The scan cache"> has the details.

=item autotype => \@types

=item autotype => undef

=item append_autotype => \@types

The types tried, in order, on each field when the map is built. The first
that matches becomes the field's C<orm_type>. Default: C<UUID>, C<JSON>, then
C<DateTime> (L<DBIx::QuickORM::Type::UUID>, L<DBIx::QuickORM::Type::JSON>,
L<DBIx::QuickORM::Type::DateTime>).

    # JSON only: created comes back as the database's text, not a DateTime
    my $json_only = DBIx::QuickORM->new(
        credentials => \%credentials,
        autotype    => ['JSON'],
    );

    # no types at all: the ORM inflates nothing, so a non-NULL prefs comes
    # back as the JSON text the database gives, not a hashref
    my $untyped = DBIx::QuickORM->new(
        credentials => \%credentials,
        autotype    => undef,
    );

    # the default list, then a type of your own for the fields it claims
    my $more = DBIx::QuickORM->new(
        credentials     => \%credentials,
        append_autotype => ['+My::Type::Trimmed'],
    );

C<< autotype => undef >> or C<[]> turns this off. C<append_autotype> adds to
the C<autotype> list, or to the default. With a C<db_map>, the map keeps its
types unless either is given. Then every field is typed again.

A type matches through its C<base_types> or C<matches> (see
L<DBIx::QuickORM::Role::Type>).

Type names work the same everywhere: a bare name such as C<JSON> means
C<DBIx::QuickORM::Type::JSON>, and a leading C<+> marks a full class name,
such as C<+My::Type>. The map holds the full name.

Array fields are never typed automatically: those whose C<db_type> ends in
C<[]> or C<[N]> (PostgreSQL arrays, DuckDB lists and fixed-size arrays). Use
C<types> to give one a type.

=item types => {table => {field => $type_or_undef}}

=item types => {table => {field => {class => $type_or_undef, format => \&code, generate => $mode}}}

Sets a field's type. Undef removes it.

    # CREATE TABLE sessions (id UUID PRIMARY KEY DEFAULT gen_random_uuid(), note TEXT)
    # -- gen_random_uuid() is built in from PostgreSQL 13, from pgcrypto before
    my $orm = DBIx::QuickORM->new(
        credentials => \%credentials,
        types       => {
            users => {
                # no type: the database's JSON text in and out
                prefs => undef,

                # no class, so it stays DateTime. format gets the text the type
                # deflated to, such as '2024-01-02 03:04:05.5', and returns the
                # text to write: whole seconds
                created => {
                    format => sub {
                        my ($text) = @_;
                        return $text =~ s/\.\d+//r;
                    },
                },
            },

            # a type the scan would not choose
            posts => {title => '+My::Type::Trimmed'},

            # the ORM's version 7 UUIDs, not the database's default
            sessions => {
                id => {
                    class    => 'UUID',
                    generate => 'prefer_orm',
                },
            },
        },
    );

The hashref form also sets field hints: C<format> and C<generate> (see
L<DBIx::QuickORM::Role::Type/Field hints>). Without C<class> it keeps the
field's type.

Either form replaces the field's hints with the ones given (none for the plain
form). C<type_options> then fills in the rest. Other keys croak, and so does a
hint on a field left without a type.

=item type_options => {$type => {format => \&code, generate => $mode}}

Field hints for every field of a type.

    # a DateTime the ORM deflates, on any field, is written without
    # fractional seconds
    my $orm = DBIx::QuickORM->new(
        credentials  => \%credentials,
        type_options => {
            DateTime => {
                format => sub {
                    my ($text) = @_;
                    return $text =~ s/\.\d+//r;
                },
            },
        },
    );

A field's own hints in C<types> win, each hint separately.

=item fks => {table => {other_table => [{field => other_field}, ...]}}

Foreign keys to add to the scanned ones.

    # CREATE TABLE audit (id SERIAL PRIMARY KEY, user_id INTEGER, action TEXT)
    # -- audit.user_id holds a users.id, but declares no key
    my $orm = DBIx::QuickORM->new(
        credentials => \%credentials,
        fks         => {audit => {users => [{user_id => 'id'}]}},
    );

    my $entry = $orm->insert(
        audit => {
            user_id => $id,
            action  => 'login',
        },
    );
    my $who = $orm->follow_fk(audit => $entry, 'users')->only;

A key identical to one the table
already has is ignored. A key over the same fields that maps them differently
croaks.

=item elective => \@tables

Tables the database may lack.

    # only some installs have legacy_log
    my $orm = DBIx::QuickORM->new(
        credentials => \%credentials,
        elective    => ['legacy_log'],
        omit        => {legacy_log => ['payload']},
    );

    my $has_log = $orm->db_map->table('legacy_log') ? 1 : 0;

When one is absent, the per-table arguments
naming it (C<types>, C<omit>, C<default_fields>, C<pks>, C<row_classes>, and
C<fks>, as the table or as a target) are dropped instead of croaking, and a
handle on it croaks, saying it is elective and absent. A table present
behaves like any other.

=item pks => {view => \@fields, table => \@fields}

Declares the primary key of a view, which the database cannot report, or of a
table the database reports none for (a legacy or staging table, or one keyed
by a C<UNIQUE NOT NULL> column).

    # CREATE VIEW user_names AS SELECT id, name FROM users
    my $orm = DBIx::QuickORM->new(
        credentials => \%credentials,
        pks         => {user_names => ['id']},
    );

    my $named = $orm->find(user_names => $id);

Its rows then go through the row cache, and
C<find> and the row writes work on it (for a view, the database decides
whether a write through it succeeds). Naming a table that has a primary key,
or a field the table or view lacks, croaks.

The database need not enforce the declared key: the ORM trusts it. If two
rows share a key, C<update_row> and C<delete_row> change both, and the row
cache takes them for one row.

The row cache clears rows by table name, so a write to a view's base table
does not clear rows read through the view. A view row can stay canonical
after the database changed it, so refresh view rows that must be current.

=item omit => {table => \@fields}

=item default_fields => {table => \@fields}

Set which fields a table's queries select by default (the table's
C<default_fields>).

    my $orm = DBIx::QuickORM->new(
        credentials    => \%credentials,
        omit           => {users => ['prefs']},    # every users field but prefs
        default_fields => {posts => ['title']},    # id and title
    );

C<omit> selects every field but the ones listed. C<default_fields> selects the
ones listed plus the primary key. A table named in neither selects every
field, unless a given C<db_map> sets its default fields.

Croaks when both name the same table, when C<omit> names a primary key field,
or when no field is left.

=item auto_omit => {types => \@types, db_types => \@db_types}

Leaves fields of these types out of default selects, on every table C<omit>
and C<default_fields> do not name. Nothing is left out unless asked.

    # CREATE TABLE files (id SERIAL PRIMARY KEY, name TEXT, payload BYTEA)
    my $orm = DBIx::QuickORM->new(
        credentials => \%credentials,
        auto_omit   => {
            types    => ['JSON'],     # users.prefs
            db_types => ['bytea'],    # files.payload
        },
    );

    my $user = $orm->find(users => $id);    # selects every field but prefs

    # reading a field left out fetches it from the database
    my $prefs = $user->field('prefs');

C<types> names ORM types as C<types> does (C<JSON>, C<+My::Type>), matching a
field whose C<orm_type> is that class or a subclass. Each is loaded, and one
that cannot be croaks. C<db_types> names database types, matched against the
field's base type (C<type> in L<DBIx::QuickORM::Map>): lowercased, without
sizes or array markers, so C<bytea> also matches C<bytea[]>.

Give each name as the map reports it, which is not always the short name.
PostgreSQL reports C<timestamp without time zone>, C<character varying>, and
C<double precision>, so C<timestamp> or C<varchar> matches nothing there.

A field left out is fetched the first time a row reads it (see
L<DBIx::QuickORM::Manual::Caching/"FIELDS LEFT OUT OF A SELECT">).

Primary, unique, and foreign key fields are never left out, and neither is any
field of a table without a primary key, which a row could not fetch later. A
given C<db_map> keeps the default fields it carries, including ones an
earlier C<auto_omit> set. Name a table in C<omit> or C<default_fields> to
change it. In a table class, a bare C<omit;> selects every field again.

=item row_classes => {table => $class_or_undef}

The row class for one table's rows. Undef means hashrefs.

    my $orm = DBIx::QuickORM->new(
        credentials => \%credentials,
        row_classes => {
            users => 'My::App::User',    # loaded from My/App/User.pm
            posts => undef,              # plain hashrefs
        },
    );

Every row class named anywhere is loaded unless it already has a C<new>
method. One that cannot be loaded croaks.

=item row_namespace => $namespace

Gives each table a row class under C<$namespace>, named from the table:
C<user_posts> gets C<${namespace}::UserPosts>.

    # users rows are My::App::Row::Users, where that module exists
    my $orm = DBIx::QuickORM->new(
        credentials   => \%credentials,
        row_namespace => 'My::App::Row',
    );

A table with an entry in C<row_classes> (or in a given C<db_map>) keeps it.

A table whose class is not loaded and has no module keeps the default row
class. A module that
fails to load croaks with its error.

A class found this way must do L<DBIx::QuickORM::Role::Row>. One that does
not croaks, naming the table and the class.

A table name that gives no valid class name (it must start with a letter or
C<_> and hold only word characters) warns and keeps the default row class.

=item row_class_name => sub { my ($table) = @_; return $name }

Replaces how C<row_namespace> names a table's class. It gets the table name
and returns the part after the namespace, such as C<'Person'> for C<people>.

    # users gets My::App::Row::User, posts My::App::Row::Post, where each exists
    my $orm = DBIx::QuickORM->new(
        credentials    => \%credentials,
        row_namespace  => 'My::App::Row',
        row_class_name => sub {
            my ($table) = @_;
            return ucfirst($table =~ s/s\z//r);
        },
    );

Returning undef keeps the default row class for that table, without a
warning. Returning an invalid name (one holding C<::>, say) warns and keeps
the default.

=back

C<row_class>, C<sql_builder>, C<where_builders>, and C<like_aggregates> are
described under L</ATTRIBUTES>. C<lookup>, C<retain_cache>, C<enforce_canon>,
C<debug>, C<isolation>, C<time_zone> (or C<tz>), and C<datetime_parsers> are
described under L</Settings>. A setting of the wrong type croaks.

A subclass constructor can pass C<< caller => [caller] >> so errors from
C<new> name its own caller's line. It is not kept on the object.

=back

=cut

my %ARGS;
my @DEFAULT_WHERE_BUILDERS = map { "DBIx::QuickORM::WhereBuilder::$_" } qw/RawSQL Simple SQLAbstract/;

sub new {
    my $class = shift;
    my $self  = bless(@_ == 1 && ref($_[0]) eq 'HASH' ? {%{$_[0]}} : {@_}, $class);
    my $frame = delete($self->{caller}) // [caller];

    eval { $self->init; 1 } or _rethrow_at($frame, "$class->new()", $@);

    return $self;
}

sub init {
    my $self = shift;

    my @unknown = sort grep { !$ARGS{$_} } keys %$self;
    croak "Unknown argument(s) to new(): " . join(', ' => @unknown) if @unknown;

    $self->_check_args;

    my $offline = delete $self->{_offline};
    $self->{+CONNECTOR}   = $offline ? sub { croak "An offline ORM cannot connect to a database" } : $self->_build_connector;
    $self->{+SQL_BUILDER} = $self->_build_sql_builder;

    $self->{+WHERE_BUILDERS} = $self->_where_builders("'where_builders'", $self->{+WHERE_BUILDERS} // [@DEFAULT_WHERE_BUILDERS]);

    $self->{+ROW_CLASS} = 'DBIx::QuickORM::Row' unless exists $self->{+ROW_CLASS};

    my %settings = map { exists($self->{$_}) ? ($_ => delete $self->{$_}) : () } qw/retain_cache enforce_canon isolation time_zone datetime_parsers/;
    $settings{lookup_class} = $self->_lookup_class(delete $self->{lookup}) if exists $self->{lookup};
    my $given = delete $self->{db_map};
    $self->{+DEBUG} = $self->{+DEBUG} ? $self->_build_debug : undef;    # kept here too, so a call checks it without reaching the Connection
    my $rescan = delete $self->{rescan};
    my @dbh;
    if ($offline) {
        require DBIx::QuickORM::Connection::Offline;
        my $conn = $self->{+CONNECTION} = DBIx::QuickORM::Connection::Offline->new(%settings, %$offline, debug => $self->{+DEBUG});
        $self->_drop_absent_elective($conn->db_map);
        $self->_setup_map($conn->db_map, 0);
        $self->{+FINISHED_MAP} = $conn->db_map->shallow_copy;
        return;
    }
    if (my $build = delete $self->{_build_schema}) {
        my $dbh = $self->{+CONNECTOR}->();
        $build->($dbh);
        @dbh    = (dbh => $dbh);
        $rescan = 1;               # a scan of the database before it was built may be cached
    }
    my $conn = $self->{+CONNECTION} = $self->_connect(%settings, debug => $self->{+DEBUG}, db_map => $self->_copy_map($given), rescan => $rescan, @dbh);
    $self->_drop_absent_elective($conn->db_map);
    $self->_setup_map($conn->db_map, defined $given);
    $self->{+FINISHED_MAP} = $conn->db_map->shallow_copy;
}

=pod

=head2 Settings

=over 4

=item $conn = $orm->connection

The current L<DBIx::QuickORM::Connection>.

In a forked child, the ORM drops the inherited handle without closing the
parent's session. It then opens a new Connection from the connector, keeping
the map and settings.

That croaks when the ORM was given a C<dbh>, and when a second connection
cannot reach the same data (an in-memory SQLite database, or DuckDB).

=back

=cut

sub connection {
    my $self = shift;

    my $conn = $self->{+CONNECTION};
    return $conn if $conn->pid == $$;

    my $shared = $conn->dialect->supports_second_connection($conn->dbh);
    $conn->release_inherited;
    croak "This ORM's database cannot be opened by a second connection (an in-memory SQLite database, or DuckDB), so a forked child cannot reconnect" unless $shared;
    $self->{+DEBUG}->note_clear if $self->{+DEBUG};    # the new lookup table holds nothing
    return $self->{+CONNECTION} = $self->_connect_like($conn);
}

=pod

=over 4

=item $map = $orm->db_map

The current Connection's L<DBIx::QuickORM::Map>: the one built when the ORM
was constructed, plus the Connection's temporary tables and views.

=item $class = $orm->lookup_class

The lookup table class, from the C<lookup> argument to C<new>:
L<DBIx::QuickORM::LookupTable::Identity> unless given. A bare name gets the
C<DBIx::QuickORM::LookupTable::> prefix, and a leading C<+> marks a fully
qualified class. L<DBIx::QuickORM::LookupTable> lists the classes that ship
and what each protects.

    my $orm = DBIx::QuickORM->new(credentials => \%credentials, lookup => 'Identity');

=item $bool = $orm->retain_cache

Whether canonical copies stay in the row cache outside a transaction.
Default 0.

With 0 they are held weakly and freed once nothing else uses them. With 1 they
stay until C<clear_cache>. Croaks at construction when true and the lookup
table does not cache.

=item $bool = $orm->enforce_canon

Whether C<update_row> and C<delete_row> refuse row data that is not
canonical. Default 1.

Outside a transaction, they croak when given row data that is not the
canonical copy. Inside one, the check is on by default whatever this says. Each
call can override it.

=item $orm->set_enforce_canon($bool)

Change C<enforce_canon> on the current Connection, for every write after the
call.

=item $debug = $orm->debug

The L<DBIx::QuickORM::Debug> that records which call made row data stop being
canonical, for C<canon_status> and the non-canonical croak, or undef. Off by
default. Pass C<< debug => 1 >> to C<new> to turn it on.

    my $orm = DBIx::QuickORM->new(credentials => \%credentials, debug => 1);

It adds about 1 to 5 µs to each single-row write and about 1 µs to each
C<find>, and nothing per row to a fetch of many rows unless a row it reads
replaces a copy already held: 3% to 12% on a loop of small writes, and about
1% of a web request's query time.
L<DBIx::QuickORM::Manual::Caching/"WHY A ROW IS NOT CANONICAL"> says what it
records, and gives the numbers.

=item $level = $orm->isolation

The default isolation level for outermost transactions. Undef means
C<'read committed'>. Takes the levels C<txn> takes (see C<txn> under
L</Transactions>).

=item $tz = $orm->time_zone

The session time zone, C<UTC> unless given. MySQL and MariaDB get C<UTC> as
C<+00:00>. SQLite has no session time zone.
C<new> also accepts it as C<tz>. Giving both croaks.

=item \@parsers = $orm->datetime_parsers

Parsers for date and time text that neither the database's own parser nor
L<DateTime::Format::ISO8601> reads, tried in order. Empty unless given.

    use DateTime::Format::Strptime;

    my $orm = DBIx::QuickORM->new(
        credentials => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
        datetime_parsers => [
            DateTime::Format::Strptime->new(pattern => '%d/%m/%Y %H:%M'),
            # epoch seconds
            sub { $_[0] =~ m/^\d+\z/ ? DateTime->from_epoch(epoch => $_[0]) : undef },
        ],
    );

Each is a class or object with C<parse_datetime>, or a code reference taking
the text. C<new> loads each class, and croaks when one cannot be loaded or has
no C<parse_datetime>.

A parser says no by returning undef or dying. The first DateTime returned
wins. Returning anything else croaks.

=item $orm->set_datetime_parsers(\@parsers)

Replace C<datetime_parsers> on the current Connection, checked as C<new>
checks it, for values read after the call.

A DateTime field read before the call keeps the parsers it was read with, even
while still unparsed.

=back

Only C<enforce_canon> and C<datetime_parsers> have setters. The other settings
are fixed when the ORM is built. Build a new ORM to change them. A forked
child's new Connection keeps the changed values.

=cut

sub db_map            { $_[0]->connection->db_map }
sub lookup_class      { $_[0]->connection->lookup_class }
sub retain_cache      { $_[0]->connection->retain_cache }
sub enforce_canon     { $_[0]->connection->enforce_canon }
sub set_enforce_canon { $_[0]->connection->set_enforce_canon($_[1]) }
sub isolation         { $_[0]->connection->isolation }
sub time_zone         { $_[0]->connection->time_zone }
sub datetime_parsers  { $_[0]->connection->datetime_parsers }

sub set_datetime_parsers {
    my $self  = shift;
    my $frame = [caller];
    eval { $self->connection->set_datetime_parsers(@_); 1 } or _rethrow_at($frame, 'set_datetime_parsers()', $@);
}

=pod

=head2 The row cache

With the default lookup table, the ORM caches one canonical copy of each
row's data, by primary key. A row is canonical when its data is that copy.
That does not mean it matches the database right now. Other lookup tables
decide what is canonical differently (see
L<< lookup_class|/"$class = $orm->lookup_class" >>).

=over 4

=item $bool = $orm->is_canon($table, $row_or_data)

True when the row data (or a row object's C<row_data>) is canonical: with
the default lookup table, the copy the row cache holds for its primary key.

    my $user = $orm->find(users => $id);
    my $obj  = $orm->is_canon(users => $user);              # a row object: true
    my $data = $orm->is_canon(users => $user->row_data);    # its row data: true

    # a hashref the row cache never saw: false
    my ($bare) = $orm->handle('users')
        ->where({id => $id})
        ->bare
        ->all;
    my $other = $orm->is_canon(users => $bare);

With the default, false when it is not that copy, when the row cache has no
copy for that key, and for row data that is deleted or not in the database (a
new row from C<vivify>, say), key or no key. Otherwise croaks when the primary
key cannot be determined.

The lookup table decides, so the others behave differently:

=over 4

=item L<DBIx::QuickORM::LookupTable::Identity/is_canon>

The default, described above.

=item L<DBIx::QuickORM::LookupTable::Scoped/canon_status>

No row cache: every copy is canonical, except across a transaction boundary,
or once deleted or not in the database.

=item L<DBIx::QuickORM::LookupTable::Unchecked/DESCRIPTION>

All row data is canonical.

=back

=item $status = $orm->canon_status($table, $row_or_data)

Why the row data (or a row object's C<row_data>) is not canonical: undef
while it is, otherwise a hashref with its C<cause>. A row's own
C<canon_status> calls this.

The lookup table gives the cause:
L<DBIx::QuickORM::LookupTable::Identity/canon_status> (the default),
L<DBIx::QuickORM::LookupTable::Scoped/canon_status>, or
L<DBIx::QuickORM::LookupTable::Unchecked/DESCRIPTION> (always undef). The
causes the shipped lookup tables give:

=over 4

=item C<replaced>

Another copy took its place: a read of changed data or of fewer fields, a
write, or a primary key change.

=item C<cache_cleared>

Its copy was cleared on its own (C<< clear_cache($table => $pk) >>).

=item C<txn>

It was read before the open transaction began.

=item C<deleted>

The row was deleted, or found gone.

=item C<not_in_db>

The row is not in the database: built by C<vivify>, or its insert was rolled
back.

=item C<not_cached>

The row cache holds no copy of it: it was read around the cache (C<no_cache>,
C<bare>), its transaction rolled back, or its table or the whole cache was
cleared.

=item C<rolled_back>

With C<< lookup => 'Scoped' >>: it was read or written in a transaction that
rolled back.

=back

C<by> is the call behind a C<replaced>, C<cache_cleared>, or C<deleted>, and
C<last_clear> the call that last cleared the table or the whole cache for a
C<not_cached>, each when known, as a C<caller> frame: package, file, line, and
the public method called. When a public method calls another, the outer one is
recorded. They are recorded only with C<< debug => 1 >> (see C<debug>).

Without C<debug> the cause is what can be worked out when asked: row data
whose key another hash holds is C<replaced> (a copy that was never canonical
looks the same), and a cleared key is C<not_cached>.

    # with debug => 1
    my $one = $orm->find(users => $id);
    my $two = $orm->handle('users')->fields(['name'])->where({id => $id})->only;

    my $why = $orm->canon_status(users => $one);
    # {cause => 'replaced', by => ['main', 'app.pl', 3, 'DBIx::QuickORM::Handle::only']}

Writing non-canonical row data croaks naming the same cause and call. A row
object that is deleted or not in the database is refused earlier by the row
method, with its own error.

A deleted or C<not_in_db> row needs no primary key here. Any other croaks as
C<is_canon> does when the key cannot be determined.

=item $orm->clear_cache

=item $orm->clear_cache($table)

=item $orm->clear_cache($table => $pk)

Forgets canonical copies: all of them, one table's, or one row's.
They are read from the database again when next looked up.

    my $user = $orm->find(users => $id);
    my $held = $orm->is_canon(users => $user);    # true: $user's data is the canonical copy

    $orm->clear_cache(users => $id);              # or clear_cache('users'), or clear_cache()
    my $still = $orm->is_canon(users => $user);   # false
    $user->refresh;                               # canonical again

C<$pk> takes the forms C<find> takes (see L<DBIx::QuickORM::Handle>), and its
values are deflated (turned into database form) the same way.

A typed key matches in any form: a C<DateTime> or the database's text, a
UUID in upper case or as 16 bytes.

Inside a transaction, it clears the current transaction or savepoint level,
and the cache from before the outermost transaction. A savepoint rollback
restores what the enclosing level held. L</Transactions> says what ending the
outermost transaction does.

A handle that already ran keeps its rows. Call its C<clear> to query again.

=back

=cut

sub is_canon     { my $self = shift; $self->connection->is_canon(@_) }
sub canon_status { my $self = shift; $self->connection->canon_status(@_) }

sub clear_cache {
    my $self = shift;
    my ($table, @pk) = @_;
    my $conn   = $self->connection;
    my $lookup = $conn->lookup;
    my $debug  = $self->{+DEBUG};
    local $debug->{caller} = [(caller(0))[0 .. 3]] if $debug && !$debug->{caller};
    return $lookup->forget(@_) unless @pk;
    return $lookup->forget($table, $conn->_plain($conn->_pk_values($table, $pk[0])));
}

=head2 CRUD operations

    # a row object
    my $ann = $orm->insert(
        users => {
            name  => 'Ann',
            prefs => {theme => 'dark'},
        },
    );

    # row data: a hashref
    my $ben = $orm->insert(
        users => {name => 'Ben'},
        data  => 1,
    );

    $orm->insert(users => {name => 'Cy'});    # void: nothing read back

    # compare-and-swap on any hashref, a bare one included: undef if the name
    # changed since it was read
    my ($cy)    = $orm->handle('users')->where({name => 'Cy'})->bare->all;
    my $renamed = $orm->cas_update(users => $cy, {name => 'Cyrus'});

    # an arrayref of rows, or with count => 1, how many went in
    my $rows = $orm->insert_many(users => [{name => 'Di'}, {name => 'Ed'}]);
    my $n    = $orm->insert_many(
        users => [{name => 'Flo'}],
        count => 1,
    );

    $orm->update_row(users => $ann, {name => 'Anne'});    # updates the row object given

    my $fresh = $orm->update_row(
        users => $ben,
        {email => 'ben@example.com'},
        cas => ['email'],
    );


    my $again = $orm->refresh_row(users => {id => $ben->{id}});    # a row object, from the cache
    my $gone  = $orm->delete_row(users => $fresh);                 # 1

    # rows have the same operations as methods
    $ann->update({email => 'ann@example.com'});    # $orm->update_row(users => $ann, {...})
    $ann->refresh;                                 # $orm->refresh_row(users => $ann, cache => 0)
    $ann->delete;                                  # $orm->delete_row(users => $ann)

The CRUD operations work on row data: plain hashrefs where a missing key means
the field was not fetched and an undef value means NULL. Wherever row data is
expected, a row object works too, and its C<row_data> is used.

A row object given to C<update_row> or C<refresh_row> must also have
C<set_row_data>, which takes the new row data. One without it, or an aggregate
row, croaks before anything is sent.

Each CRUD operation croaks on an argument it does not know.

The CRUD operations that return rows (C<insert>, C<insert_many>,
C<update_row>, and C<refresh_row>) share one rule. C<find>,
C<find_or_insert>, C<insert_fk>, and C<insert_many_fk> follow it too, and
C<vivify> takes C<row_class>:

=over 4

=item *

In void context they do the work and return nothing.

=item *

Given a row object, C<update_row> and C<refresh_row> return that same object,
now holding the new row data (it takes the new data in void context too).

=item *

C<< data => 1 >> returns the row data instead of a row. A given row object
still takes the new data. A handle's C<data_only> does the same for the
rows it returns.

=item *

C<< row_class => $class >> builds the rows with that class for this call,
loading it when needed. C<< row_class => undef >> returns the row data. With
C<< data => 1 >> too, C<data> wins. A given row object still takes the new
data. A handle passes its own C<row_class> this
way.

=item *

Otherwise they return a new row object. The class is the table's
C<row_class> in the map when set (even to undef), else the ORM's
C<row_class>. When that class is undef (as with C<< row_class => undef >>
to C<new>), they return the row data.

=item *

C<insert_many> returns an arrayref of these, never a list.

=item *

When no row matched, C<update_row> and C<refresh_row> return undef. A row
object given keeps its row data, but a C<refresh_row> that finds no row marks
it deleted (see C<was_deleted> in L<DBIx::QuickORM::Role::Row>).

=back

For row class authors: the object is built with
C<< $class->new(row_data => \%data, orm => $orm, table => $table) >>, or
blessed from those directly when the class's C<fast_bless> is true.

Writes replace the canonical copy for that primary key. A read keeps the
canonical copy when every fetched value matches it and it fetched every field
the copy holds, adding any new fields. Otherwise the read replaces it, and
row objects holding the old copy are no longer canonical
(L<DBIx::QuickORM::Manual::Caching/"FIELDS LEFT OUT OF A SELECT">).

A row written through C<RETURNING> comes back with the table's default
fields, the fields written, and for an update the fields the row held.
Without C<RETURNING> (MySQL always, MariaDB for updates) it holds only the
primary key.

Values sent are never copied into the returned row data (except with
C<insert>'s C<as_given>): defaults, triggers, and generated columns can change
them.

Every CRUD operation takes C<raw>. Without it, every value sent (inserted
values, changes, compare-and-swap values, and primary key values) is deflated,
turned from a Perl value into database form, by its field's type:

=over 4

=item *

A reference on a typed field is deflated.

=item *

A reference on a field without a type croaks.

=item *

A plain value on a typed field is deflated when the type's C<is_inflated> says
it is inflated. A plain value can be ambiguous (is C<123> JSON, or already
encoded?). Wrap it in C<raw()> or C<inflated()> to say which.

=item *

Anything else is sent as given.

=back

C<< raw => 1 >> says every value is already in database form and skips
deflation. It is also how to send a reference to a field without a type (a
PostgreSQL array, say).

C<raw> covers only the values you gave. Values the ORM generates, such as a
primary key from its type, are deflated as above whatever C<raw> says.

To mark one value instead of all, wrap it in a marker from
L<DBIx::QuickORM::Value>. A marker overrides both the default and C<raw>:

    use DBIx::QuickORM::Value qw/raw inflated sql/;

    my $dee = $orm->insert(
        users => {
            name    => 'Dee',
            prefs   => raw('{"theme":"dark"}'),    # already JSON text: sent as is
            created => sql('now()'),               # literal SQL
        },
    );

    # raw => 1 for every value, but deflate this one
    my $eli = $orm->insert(
        users => {
            name  => 'Eli',
            prefs => inflated({theme => 'light'}),
        },
        raw => 1,
    );

C<raw()> sends one value as given, and C<inflated()> deflates one even under
C<< raw => 1 >>. C<binary()> binds bytes, and C<sql()> is literal SQL.
L<DBIx::QuickORM::Manual::Values> covers each marker, deflation, and
inflation on read.

The single-row CRUD operations reuse prepared statements (DBI's
C<prepare_cached>). Behind a pooler in transaction mode, such as PgBouncer,
turn off server-side prepares (DBD::Pg's C<pg_server_prepare>).

=over 4

=item $row = $orm->insert($table => \%fields, raw => $bool)

=item \%data = $orm->insert($table => \%fields, data => 1, raw => $bool)

=item $row = $orm->insert($table => \%fields, as_given => 1, raw => $bool)

Inserts one row and returns it. At least one field is required.

The new primary key comes from C<RETURNING>, from the given values, or from
the database's last insert id for a single-field key.

A typed primary key field left out can get its value from its type (a version
7 UUID for a UUID field). The ORM skips this when the database fills the
column and can return it with C<RETURNING>. On MySQL it always generates. The
field's C<generate> hint changes this (see
L<DBIx::QuickORM::Role::Type/Field hints>).

A field passed as undef is sent as NULL and is not generated.

Generated values are sent like your own, and C<as_given> includes them.
C<insert_many> generates them the same way for each row.

In void context it only inserts. It sends no C<RETURNING>, caches no canonical
copy, builds no row, and skips the checks below.

Without C<RETURNING> (MySQL), unless in void context:

=over 4

=item *

A table without a primary key croaks.

=item *

A compound key not given in full croaks before anything is sent.

=item *

A single-field key not given (or given as C<sql()>) is read from the last
insert id after the insert. When the database generated none (a key that is
not auto-increment gives 0), the insert croaks with the row already in the
table.

=back

C<< as_given => 1 >> returns a copy of the fields as sent, in database form,
plus the new primary key, instead of reading the row back. Fields sent as
C<sql()> are left out.

    # the fields as sent, plus the new id: no read back
    my $hal = $orm->insert(
        users    => {name => 'Hal'},
        as_given => 1,
    );
    # created was not sent, so reading it fetches it from the database
    my $created = $hal->field('created');

The copy is not canonical, so C<update> and C<delete> on it croak while
C<enforce_canon> is on. Refresh it first. A row object fetches a field the
copy lacks when it is read.

On a table without a primary key it returns the copy even without
C<RETURNING>, but nothing can be written or fetched through it.

=back

=cut

sub insert {
    my $self  = shift;
    my $debug = $self->{+DEBUG};
    local $debug->{caller} = [(caller(0))[0 .. 3]] if $debug && !$debug->{caller};    # see DBIx::QuickORM::Debug, "The caller slot"
    $self->_primitive(insert => @_);
}

=pod

=over 4

=item \@rows = $orm->insert_many($table => \@rows, raw => $bool)

=item \@data = $orm->insert_many($table => \@rows, data => 1, raw => $bool)

=item $count = $orm->insert_many($table => \@rows, count => 1, raw => $bool)

Inserts many rows and returns an arrayref of the new rows. Every row must
have the same fields, at least one.

    # an arrayref of row objects
    my $rows = $orm->insert_many(
        users => [
            {name => 'Ola'},
            {name => 'Pia'},
        ],
    );

    # an arrayref of row data (hashrefs)
    my $data = $orm->insert_many(
        users => [{name => 'Quin'}],
        data  => 1,
    );

    # how many went in: 2, nothing read back
    my $count = $orm->insert_many(
        users => [
            {name => 'Rae'},
            {name => 'Sol'},
        ],
        count => 1,
    );

    # raw => 1: every value is sent as given, so prefs must be JSON text
    my $raw = $orm->insert_many(
        users => [
            {
                name  => 'Tam',
                prefs => '{"theme":"dark"}',
            },
        ],
        raw => 1,
    );

    # void context: inserts, reads nothing back
    $orm->insert_many(users => [{name => 'Uma'}]);

On a table with a primary key, the new rows become canonical. Copies already
in the row cache stay.

C<< count => 1 >> returns how many rows were inserted instead. It works on
every database, never reads rows back, and cannot be combined with
C<< data => 1 >>.

In void context it only inserts: nothing is read back or made canonical.

An empty C<\@rows> sends nothing and returns an empty arrayref (0 with
C<count>).

The rows go in multi-row C<INSERT> statements, each holding as many rows as
the database's bind limit allows. When it takes more than one statement, they
run in one transaction, so either every row is inserted or none is.

Inside an open transaction it always takes a savepoint, even for one
statement: a failure rolls back only these rows and leaves the open
transaction usable. On DuckDB, which has no savepoints, the open transaction
is used as it is.

The returned rows come in the order the database gives them, with the table's
default fields.

Without C<RETURNING> (MySQL) each row holds only its primary key, so every
row must carry its whole primary key. A row without it, or a table without a
primary key, croaks before anything is sent. Use C<count> or void context.

=back

=cut

sub insert_many {
    my $self  = shift;
    my $debug = $self->{+DEBUG};
    local $debug->{caller} = [(caller(0))[0 .. 3]] if $debug && !$debug->{caller};
    $self->_primitive(insert_many => @_);
}

=pod

=over 4

=item $row = $orm->update_row($table, $row_or_data, \%changes, %opts)

=item \%data = $orm->update_row($table, $row_or_data, \%changes, data => 1, %opts)

Updates the row with the row data's primary key and returns it, or undef when
no row matched. At least one change is required. A row object given follows
the rule in L</"CRUD operations">.

Options:

=over 4

=item enforce_canon => $bool

When true, croaks unless the row data is canonical (see C<is_canon>). Undef or
absent means true inside a transaction, otherwise the ORM's C<enforce_canon>.

0 skips that check, but C<cas> and C<auto_cas> still apply. It also skips the
row state checks: a row not in the database (vivified, or deleted) is still
updated by its key, where the row's own C<update> croaks. Not recommended.

=item cas => \@fields

Compare-and-swap: update only while these fields still hold the row data's
values (undef matches NULL). Otherwise return undef and change nothing. Each
field must be in the row data, or it croaks.

It compares with C<=>, so it does not suit floats, PostgreSQL C<json>, or
MySQL C<JSON>.

=item auto_cas => $bool

Compare-and-swap on every field present in both the row data and the changes.

    my $user = $orm->find(users => $id);    # holds email, a default field

    # writes only while email still holds what $user read, else undef
    my $done = $orm->update_row(
        users => $user,
        {email => 'new@example.com'},
        auto_cas => 1,
    );

=back

=back

=cut

sub update_row {
    my $self  = shift;
    my $debug = $self->{+DEBUG};
    local $debug->{caller} = [(caller(0))[0 .. 3]] if $debug && !$debug->{caller};
    $self->_primitive(update_row => @_);
}

=pod

=over 4

=item \%data = $orm->cas_update($table, \%data, \%changes)

=item $row = $orm->cas_update($table, $row, \%changes, cas => \@fields)

C<update_row> as a compare-and-swap: writes the changes only while the
database still holds the row data's values for the changed fields (or the
C<cas> fields), and returns undef otherwise, changing nothing.

    # a row object: set the email only while the name is still what it read
    my $user = $orm->find(users => $id);
    my $same = $orm->cas_update(
        users => $user,
        {email => 'robert@example.com'},
        cas => ['name'],
    );

The row data need not be canonical, so it takes any hashref holding the
primary key and the compared fields, a C<bare> one included, and returns the
new row data, or a row of C<row_class> when that option is given. Given a row
object it returns that object, holding the new data (L</"CRUD operations">). A
row's own C<cas_update> calls this.

The row data's values, its primary key included, are used as the database
returned them, as a fetch gives them, not deflated as C<update_row> deflates
them. A hand-built hashref must hold stored values, or wrap an inflated one in
C<inflated()> (L<DBIx::QuickORM::Value>). The changes are deflated as for
C<update_row>, unless C<raw> is true.

It croaks on any option but C<cas>, C<raw>, and C<row_class>, on an empty
C<cas> list (an unconditional write), on row data not in the database
(vivified, or deleted), and when the row data lacks a field it compares.

Inside a transaction, the returned row data keeps the row's
inserted-in-this-transaction mark when the given hashref or the row's cached
copy carries it. When neither does (say a hashref fetched again with C<bare>
after C<clear_cache>), it cannot. If a rollback then undoes the insert, it may
still report being in the database. Find the row again before relying on it.

=back

=cut

my %CAS_UPDATE_ARGS = map { $_ => 1 } qw/cas raw row_class/;

sub cas_update {
    my $self = shift;
    my ($table, $row, $changes, @args) = @_;
    croak "cas_update() needs a hashref of changes" unless ref($changes) eq 'HASH';
    croak "Odd number of options to cas_update()" if @args % 2;
    my %params  = @args;
    my @unknown = sort grep { !$CAS_UPDATE_ARGS{$_} } keys %params;
    croak "Unknown argument(s) to cas_update(): " . join(', ' => @unknown)                    if @unknown;
    croak "cas_update() needs a field to compare (an empty list would write unconditionally)" if ref($params{cas}) eq 'ARRAY' && !@{$params{cas}};

    my $debug = $self->{+DEBUG};
    local $debug->{caller} = [(caller(0))[0 .. 3]] if $debug && !$debug->{caller};

    my $data = blessed($row) && $row->can('row_data') ? $row->row_data : $row;
    croak "Cannot cas_update a row that is not in the database; insert it first" if ref($data) eq 'HASH' && DBIx::QuickORM::RowState->state($data);

    # The row data is compared as fetched, so only the changes are deflated.
    $changes = $self->connection->deflate($table, $changes) unless delete $params{raw};

    my $cas  = $params{cas} // [keys %$changes];
    my @back = blessed($row) || exists $params{row_class} ? () : (data => 1);
    return $self->_primitive(update_row => $table, $row, $changes, %params, @back, cas => $cas, enforce_canon => 0, raw => 1);
}

=pod

=over 4

=item $count = $orm->delete_row($table, $row_or_data, enforce_canon => $bool, raw => $bool)

Deletes the row with the row data's primary key and returns how many rows were
deleted (0 or 1). The ORM stops holding it and marks the row data deleted (see
C<was_deleted> in L<DBIx::QuickORM::Role::Row>).

A delete that matches no row also marks it deleted (it is not in the
database) and returns 0.

C<enforce_canon> is as for C<update_row>, including what 0 bypasses.

=back

=cut

sub delete_row {
    my $self  = shift;
    my $debug = $self->{+DEBUG};
    local $debug->{caller} = [(caller(0))[0 .. 3]] if $debug && !$debug->{caller};
    return $self->connection->delete_row(@_);
}

=pod

=over 4

=item $row = $orm->refresh_row($table, $row_or_data, cache => $bool, db => $bool, fields => \@fields, raw => $bool)

=item \%data = $orm->refresh_row($table, $row_or_data, data => 1, %opts)

The canonical row for a primary key, or undef when there is none. It takes row
data, a row, or a primary key in any form (a value, an arrayref, or a
hashref).

    # always a query
    my $fresh = $orm->refresh_row(
        users => $id,
        cache => 0,
    );

    # never a query: the canonical copy, or undef
    my $cached = $orm->refresh_row(
        users => $id,
        db    => 0,
    );

    # a query for the key and name only
    my $named = $orm->refresh_row(
        users  => $id,
        fields => ['name'],
        cache  => 0,
    );

    # a row object takes the new data, and data => 1 returns it as a hashref
    my $data = $orm->refresh_row(
        users => $user,
        data  => 1,
        cache => 0,
    );

A row object given follows the rule in L</"CRUD operations">.

It reads C<fields> plus the primary key, or the table's default fields plus
the fields the given row data holds.

By default it returns the canonical copy when that has every field asked for,
and reads the database otherwise. C<< cache => 0 >> always reads the database.
C<< db => 0 >> only looks in the cache, returning the canonical copy as it is,
or undef. Both 0 croaks.

=back

=cut

sub refresh_row {
    my $self  = shift;
    my $debug = $self->{+DEBUG};
    local $debug->{caller} = [(caller(0))[0 .. 3]] if $debug && !$debug->{caller};
    $self->_primitive(refresh_row => @_);
}

=head2 Finding by primary key

    my $user = $orm->find(users => $id);
    my $data = $orm->find(users => $id, data => 1);    # row data
    my $none = $orm->find(users => -1);                # undef

Reads one row by primary key, like C<refresh_row>. It never writes to the
database.

=over 4

=item $row = $orm->find($table, $pk, %opts)

=item \%data = $orm->find($table, $pk, data => 1, %opts)

The row with primary key C<$pk>, or undef. C<$pk> takes any key form (see
C<find> in L<DBIx::QuickORM::Handle>). The options are C<refresh_row>'s.

A row object passed in gives its key. It may also show the state the read
found, such as new values or that the row is gone.

=back

=cut

sub find {
    my $self  = shift;
    my $debug = $self->{+DEBUG};
    local $debug->{caller} = [(caller(0))[0 .. 3]] if $debug && !$debug->{caller};
    my ($table, $pk, @args) = @_;
    $pk = $pk->row_data if blessed($pk) && $pk->can('row_data');
    return $self->_primitive(refresh_row => $table, $pk, @args) if ref($pk) || (@args && !(@args == 2 && $args[0] eq 'row_class'));

    # A plain key and no options but row_class: what _primitive does, without its argument handling.
    my @build = @args ? $self->_row_class_opt({@args}) : ();
    my $out   = $self->connection->refresh_row($table, $pk);
    return unless defined wantarray;
    return $self->_row($table, $out, @build);
}

=head2 Finding or inserting

    my $gil = $orm->find_or_insert(
        users => {
            name  => 'Gil',
            email => 'gil@example.com',
        },
        by => ['email'],
    );
    my $same = $orm->find_or_insert(
        users => {email => 'gil@example.com'},
        by    => ['email'],
    );

=over 4

=item $row = $orm->find_or_insert($table => \%fields, by => \@fields, raw => $bool)

=item \%data = $orm->find_or_insert($table => \%fields, data => 1, %opts)

Returns the row whose C<by> fields hold the given values, inserting it from
C<\%fields> when there is none. It follows the CRUD operations' return rule.

    # no by: matched by the primary key. The row exists, so it is returned
    # as it is: name is neither compared nor written.
    my $robert = $orm->find_or_insert(
        users => {
            id   => $id,
            name => 'Someone',
        },
    );

    # by email: only email is matched. The other fields are used only when
    # inserting, so Gil keeps the name Gil.
    my $gil = $orm->find_or_insert(
        users => {
            email => 'gil@example.com',
            name  => 'Someone',
        },
        by => ['email'],
    );

    # without raw, values are deflated: prefs goes in as JSON text, and the
    # DateTime is matched and inserted as the database's text
    my $when = DateTime->new(
        year  => 2025,
        month => 3,
        day   => 4,
        hour  => 5,
    );
    my $kit = $orm->find_or_insert(
        users => {
            name    => 'Kit',
            created => $when,
            prefs   => {theme => 'dark'},
        },
        by => ['name', 'created'],
    );

    # raw => 1: every value, by values included, is sent as given, so each
    # must already be database text. This finds Kit.
    my $same = $orm->find_or_insert(
        users => {
            name    => 'Kit',
            created => '2025-03-04 05:00:00',
            prefs   => '{"theme":"dark"}',
        },
        by  => ['name', 'created'],
        raw => 1,
    );

C<by> defaults to the primary key. A table without one needs C<by>. Every
C<by> field must be in C<\%fields>. Croaks when more than one row matches, or
for a field the table does not have, whether or not the row exists.

An undef C<by> value croaks: NULL does not identify a row, since a unique key
allows many.

The insert runs in a savepoint, or in a transaction when none is open, so a
failed insert leaves an open transaction usable. When the insert fails (say
another process inserted the row first), it looks the row up again and returns
it. If it still finds none, it rethrows the insert's error.

This recovery needs a unique key on the C<by> fields. Without one, two
racing calls can both insert.

Recovery works at the default C<'read committed'>. Inside a transaction at
C<'repeatable read'> or C<'serializable'> (when chosen, or the MySQL family's
server default under C<'server'>), the second lookup reads the transaction's
snapshot. A row another session committed after this transaction started
stays invisible, so the insert's error is rethrown.

C<< raw => 1 >> also covers the C<by> values used to look the row up. They
must then be in exact database form, or the lookup misses and the insert fails
on a duplicate key.

On DuckDB, which has no savepoints, an insert inside an open transaction runs
without one, and a failed insert leaves that transaction unusable.

A table handle has it too: C<< $h->find_or_insert(\%fields, %opts) >> (see
L<DBIx::QuickORM::Handle>).

=back

=cut

sub find_or_insert { my $self = shift; $self->_find_or_insert($self->{+DEBUG} ? [(caller(0))[0 .. 3]] : [caller], @_) }

=head2 Rows not in the database

A row can exist in memory before it is inserted. Change it with C<modify>,
then write it with its C<insert>.

=over 4

=item $row = $orm->vivify($table => \%fields)

=item $row = $orm->vivify($table => \%fields, row_class => $class_or_undef)

A new row that is not in the database yet. Nothing is written until you call
its C<insert>. Until then, C<modify> changes it (see
L<DBIx::QuickORM::Role::Row>).

    my $ivy = $orm->vivify(users => {name => 'Ivy'});
    $ivy->modify({email => 'ivy@example.com'});    # still nothing written
    $ivy->insert;                                  # now in the database

    # the row data, not a row object
    my $data = $orm->vivify(
        users     => {name => 'Jo'},
        row_class => undef,
    );

The fields are checked and deflated as C<insert> does, into a new hashref. An
empty hashref is fine. Fill it in with C<modify>. The row is built as the
CRUD operations build rows, so with no row class it is the row data.
C<row_class> picks the class for this row, as for the CRUD operations.

=back

=cut

sub vivify {
    my $self = shift;
    my ($table, $fields, @args) = @_;
    croak "vivify() needs a table and a hashref of fields" unless defined($table) && ref($fields) eq 'HASH';
    croak "Odd number of options to vivify()" if @args % 2;
    my %opts  = @args;
    my @build = $self->_row_class_opt(\%opts);
    croak "Unknown argument(s) to vivify(): " . join(', ' => sort keys %opts) if %opts;

    my $data = $self->connection->deflate($table, $fields);
    DBIx::QuickORM::RowState->mark_vivified($data);
    return $self->_row($table, $data, @build);
}

=head2 Following foreign keys

    my $post = $orm->insert(
        posts => {
            user_id => $id,
            title   => 'Hi',
        },
    );

    my $author = $orm->follow_fk(posts => $post, 'users')->only;
    my @posts  = $orm->follow_fk(users => $author, 'posts')->order_by('id')->all;

    # the same, as a row method: no table needed
    my $writer = $post->follow_fk('users')->only;

=over 4

=item $h = $orm->follow_fk($table, $row_or_data, $other_table, link => \%link)

=item $h = $orm->follow_fk($table, $row_or_data, $other_table, via => \%via)

A table handle (L<DBIx::QuickORM::Handle>) on C<$other_table> for the rows
linked to this row by a foreign key: the row it points to, or the rows that
point to it.

    # users.referred_by points at users.id: link gives the direction

    # the user $ann points to: who referred her
    my $referrer = $orm->follow_fk(
        users => $ann,
        'users',
        link => {referred_by => 'id'},
    )->only;

    # the users pointing to $ann: whom she referred
    my @referred = $orm->follow_fk(
        users => $ann,
        'users',
        link => {id => 'referred_by'},
    )->all;

    # audit.user_id declares no key: via gives the mapping
    my $who = $orm->follow_fk(
        audit => $entry,
        'users',
        via => {user_id => 'id'},
    )->only;

The handle's C<where> holds the linked fields' values from the row, qualified
as C<other_table.field>, so the handle can be joined to other tables. Narrow
the handle with C<and>, since C<where> would replace the link.

C<link> is C<< {our_field => their_field, ...} >>, as foreign keys are written
in the map, and gives the direction. On a self-referencing C<employees> table,
C<< {manager_id => 'id'} >> follows to an employee's manager and
C<< {id => 'manager_id'} >> to their reports. It must match a foreign key of
C<$table> to C<$other_table>, or one of C<$other_table> to C<$table> reversed.
Without it there must be exactly one such key.

C<via> takes the same mapping for a key the map does not know, such as one
the database never declared: C<< via => {editor_id => 'id'} >>. No foreign key
need exist, but both tables must be in the map and every field it names must
exist. To declare the key for every call instead, give C<fks> to C<new>.

Croaks on a link that matches no key, on more than one key without a C<link>,
on a key to a table not in the map, on a C<via> field that does not exist, and
when given both C<link> and C<via>.

The handle expects one row (C<single>, see L<DBIx::QuickORM::Iterator>) when
the fields it looks up are the other table's primary key or a unique key.
Otherwise it expects many (C<multi>), whatever the data.

Linked fields missing from the row data are fetched first, with one
C<refresh_row>. It croaks if the row is gone. A NULL linked value refers to
nothing, so the handle matches no rows.

=back

=cut

sub follow_fk { my $self = shift; $self->_follow_fk($self->{+DEBUG} ? [(caller(0))[0 .. 3]] : [caller], @_) }

=head2 Inserting linked rows

    my $post = $orm->insert_fk(users => $alice, 'posts', {title => 'One'});
    my $posts = $orm->insert_many_fk(users => $alice, 'posts', {title => 'A'}, {title => 'B'});

    # the same, as row methods
    my $draft = $alice->insert_fk('posts', {title => 'Draft'});

Inserts rows into C<$other_table> that point at this row, filling their
foreign key fields from it. Only that direction: a key of C<$table> to
C<$other_table> cannot be followed this way, since the new row would have to
be written back into this one.

=over 4

=item $row = $orm->insert_fk($table, $row_or_data, $other_table, %opts, \%fields)

=item \@rows = $orm->insert_many_fk($table, $row_or_data, $other_table, %opts, @fields)

C<insert_fk> inserts exactly one row and returns it, as C<insert> does.
C<insert_many_fk> inserts any number, as C<insert_many> does: an arrayref of
rows, the count with C<< count => 1 >>, nothing in void context.

After C<$other_table>, a string is an option name taking the next argument as
its value, and every other hashref is a row's fields:

    $alice->insert_fk('posts', link => {id => 'user_id'}, {title => 'Linked'});

C<link> chooses the key when more than one of C<$other_table> points at
C<$table>, written C<< {our_field => their_field} >> as C<follow_fk> takes it.
C<via> gives a mapping with no key behind it, as for C<follow_fk>. The new
rows' right-hand fields are filled from this row's left-hand fields.
The other options are those of C<insert> (C<raw>, C<data>, C<as_given>,
C<row_class>) or C<insert_many> (C<raw>, C<data>, C<count>, C<row_class>).

Croaks, before anything is inserted, when the fields set a link field, when
the row's linked value is NULL, when the row is not in the database, and on a
C<link> that points from C<$table>. A linked field missing from the row data
is fetched first, with one C<refresh_row>. The linked values are sent as they
are in the row data, so a hashref must hold them in database form, as row
data does.

=back

=cut

sub insert_fk      { my $self = shift; $self->_insert_fk($self->{+DEBUG} ? [(caller(0))[0 .. 3]] : [caller], insert      => @_) }
sub insert_many_fk { my $self = shift; $self->_insert_fk($self->{+DEBUG} ? [(caller(0))[0 .. 3]] : [caller], insert_many => @_) }

=head2 Handles

    my @bobs = $orm->handle('users')
        ->where({name => 'Bob'})
        ->order_by('id')
        ->all;
    my @rows = $orm->handle(\['SELECT id, name FROM users WHERE id > ?', 10])->all;

L<DBIx::QuickORM::Handle> covers everything a handle does.

=over 4

=item $h = $orm->handle($table)

=item $h = $orm->handle(\$sql)

=item $h = $orm->handle(\[$sql, @binds])

=item $h = $orm->handle($source)

A L<DBIx::QuickORM::Handle> over a table, an SQL query, or a source object
(L<DBIx::QuickORM::Role::Source>).

    # SQL with no binds
    my @all = $orm->handle(\'SELECT id, name FROM users')->all;

    # a source object, such as a temporary table
    my $temp = $orm->temp_table($orm->handle('posts'));
    my @copy = $orm->handle($temp)->all;

An SQL query runs as written, and its binds are not deflated. Its rows belong
to no table: they are never canonical and cannot be written through the ORM.

=back

=cut

sub handle {
    my $self = shift;
    my ($what) = @_;

    my $type = ref($what);
    my $source =
          blessed($what) && $what->DOES('DBIx::QuickORM::Role::Source') ? $what
        : $type eq 'SCALAR'                        ? DBIx::QuickORM::Source::Query->new(sql => $$what)
        : $type eq 'REF' && ref($$what) eq 'ARRAY' ? DBIx::QuickORM::Source::Query->new(sql => $$what->[0], binds => [@{$$what}[1 .. $#$$what]])
        : $type || !defined($what)                 ? croak "handle() takes a table name, \\\$sql, \\[\$sql, \@binds], or a source"
        : $self->db_map->table($what)              ? $self->_table_source($what)
        :                                            croak "The table '$what' is not in the database map" . $self->_absent_note($what);

    return DBIx::QuickORM::Handle->new(orm => $self, source => $source);
}

=head2 Transactions

L<DBIx::QuickORM::Txn> shows the block and object forms. Nesting gives
savepoints. C<isolation> sets the level and C<retry> replays a block:

    $orm->txn(sub {
        $orm->insert(users => {name => 'Outer'});
        eval {
            $orm->txn(sub {
                $orm->insert(users => {name => 'Inner'});
                die "undo only the inner work\n";
            });
        };
    });    # Outer is committed, Inner was rolled back with its savepoint

    my $count = $orm->txn(
        sub { $orm->handle('users')->count },    # the block's return value
        isolation => 'serializable',
        retry     => 3,
    );

=over 4

=item $txn = $orm->txn

=item $txn = $orm->txn(isolation => $level)

=item @result = $orm->txn(sub { my $txn = shift; ... })

=item @result = $orm->txn(sub { ... }, retry => $n, isolation => $level)

Opens a transaction, or a savepoint inside the open one, as a
L<DBIx::QuickORM::Txn>. Given a block, runs it with the transaction and
returns what the block returns.

    # the object form: finish it yourself
    my $txn = $orm->txn;
    $orm->insert(users => {name => 'Kim'});
    $txn->commit;    # or $txn->rollback

    # an outermost transaction at another level
    my $strict = $orm->txn(isolation => 'serializable');
    my $count  = $orm->handle('users')->count;
    $strict->commit;

Without a block, commit or roll back through the returned object. Only the
innermost open transaction can be committed or rolled back. One that goes out
of scope unfinished is rolled back with a warning.

With a block, a normal return commits, unless the block already committed or
rolled back the transaction. An exception rolls back and is rethrown.

C<< retry => $n >> runs the block of an outermost transaction again, up to
C<$n> more times, while the exception is a database error whose C<retriable>
is true (a deadlock, a serialization failure, or a lock timeout). See
L<DBIx::QuickORM::Exception::DB>. The block must be safe to run again.
C<retry> croaks without a block, and on a nested transaction, which cannot be
replayed alone.

An outermost transaction opens at the ORM's C<isolation>, or C<'read
committed'> by default. It states that level when it opens, so a changed
server or session default cannot alter it.

C<'server'> is the exception: it sends a plain C<BEGIN> and uses the
database's own default.

C<< isolation => $level >> opens an outermost transaction at another level:
C<'read committed'>, C<'repeatable read'>, C<'serializable'>, C<'read
uncommitted'>, or C<'server'>, in any case. Each C<retry> begins at the same
level.

C<isolation> croaks on a nested transaction and for any other value.

The ORM's C<isolation> setting takes the same levels, and C<new> croaks for
any other. It is undef unless given, and is stored in lower case.

SQLite and DuckDB cannot set a level. There the default is C<'server'>, and
any other level croaks when the transaction opens. PostgreSQL runs C<'read
uncommitted'> as C<'read committed'>.
L<DBIx::QuickORM::Manual::Transactions/ISOLATION> has the details.

Savepoints need a database that has them, so nesting croaks on DuckDB.

Inside a transaction, C<update_row> and C<delete_row> check that row data is
canonical by default, whatever C<enforce_canon> says. Canonical copies are
held strongly.

Inside a transaction, rows read before it are not canonical until read again.
A rollback restores the row cache and row state from before. A commit keeps
what the transaction read. After a rollback, refresh a row object you still
hold. See L<DBIx::QuickORM::Manual::Transactions> for the details.

=back

=cut

sub txn {
    my $self  = shift;
    my $debug = $self->{+DEBUG};
    local $debug->{caller} = [(caller(0))[0 .. 3]] if $debug && !$debug->{caller};
    return $self->connection->txn(@_, caller => [caller]);
}

=head2 Temporary tables and views

    my $t = $orm->temp_table(sub {
        my $t = shift;
        $t->add_column(
            id => {
                db_type     => 'integer',
                primary_key => 1,
            },
        );
        $t->add_column(name => {db_type => 'varchar(50)'});
    });
    $t->handle->insert({
        id   => 1,
        name => 'Alice',
    });

    my $v = $orm->temp_view($orm->handle('posts')->where({views => 0}));
    my @names = $orm->temp_tables;
    $orm->temp($v->name)->drop;

Temporary tables and views live in the current connection's map, beside the
scanned tables, until dropped, until the transaction that created them rolls
back, or until the connection ends. L<DBIx::QuickORM::Manual::TempTables> has
the rules on every database.

=over 4

=item $temp = $orm->temp_table(sub { my $builder = shift; ... }, name => $name)

=item $builder = $orm->temp_table(name => $name)

=item $temp = $orm->temp_table($handle, name => $name, pk => \@fields)

=item $temp = $orm->temp_table(\[$select_sql, @binds], name => $name, pk => \@fields)

=item $temp = $orm->temp_table(\$create_sql, name => $name)

Creates a temporary table and returns its L<DBIx::QuickORM::Source::Table::Temp>, or, with no
block, handle, or SQL, returns a L<DBIx::QuickORM::SchemaBuilder::Table::Temp> builder whose
C<build> creates it. Every option is optional except C<name> with
C<\$create_sql>.

    # no block: a builder, built when you say
    my $builder = $orm->temp_table(name => 'staged');
    $builder->add_column(
        id => {
            db_type     => 'integer',
            primary_key => 1,
        },
    );
    my $staged = $builder->build;

    # from a query's rows
    my $busy = $orm->temp_table(
        $orm->handle('posts')->where({views => {'>' => 100}}),
        pk => ['id'],
    );
    my $mine = $orm->temp_table(
        \['SELECT id, title FROM posts WHERE user_id = ?', $id],
        name => 'mine',
        pk   => ['id'],
    );

    # a whole CREATE statement
    my $scratch = $orm->temp_table(
        \'CREATE TEMPORARY TABLE scratch (k TEXT PRIMARY KEY, v TEXT)',
        name => 'scratch',
    );

=over 4

=item *

A block describes it through the builder, or the keywords of
L<DBIx::QuickORM::DSL>'s C<:temp>, and the table is built when the block
returns. A block that returns a handle or C<\[$select_sql, @binds]> fills
the table from it, as the builder's C<fill> does (croaking when C<fill> got
something else).

=item *

A handle, or a C<SELECT> as C<\[$select_sql, @binds]> (even with no binds),
creates the table from the query's rows (C<CREATE TEMPORARY TABLE ... AS
SELECT>). The database picks the column types and copies no key. C<pk> names
the fields that identify a row, for the ORM only. From a handle, a row class
it set (C<row_class>, C<data_only>, or C<bare>) becomes the table's, and a
background mode croaks (see C<sync> in L<DBIx::QuickORM::Handle>).

=item *

C<\$create_sql> is a complete C<CREATE TEMPORARY TABLE> statement, and
C<name> must be the name it creates.

=back

Without a C<name>, one is made up: C<qorm_tmp_> with a counter and random
hex. A given name croaks when it is already in the map, or was dropped in a
transaction still open.

=item $temp = $orm->temp_view(\$select_sql, name => $name, pk => \@fields)

=item $temp = $orm->temp_view(\[$select_sql, @binds], name => $name, pk => \@fields)

=item $temp = $orm->temp_view($handle, name => $name, pk => \@fields)

Creates a temporary view over the SQL or the handle's query and returns its
L<DBIx::QuickORM::Source::Table::Temp>.

    my $popular = $orm->temp_view(
        \['SELECT id, title FROM posts WHERE views > ?', 100],
        name => 'popular',
        pk   => ['id'],
    );

    # no binds
    my $untitled = $orm->temp_view(\"SELECT id FROM posts WHERE title = ''");

C<name> is made up when not given, and a handle's row
class and background mode are treated as by C<temp_table>. A view cannot hold
placeholders, so every bind is written into the view as a literal: the view
keeps the values it was created with. C<pk> is optional, as in C<pks>.

Croaks on MySQL and MariaDB, which have no temporary views.

=item @names = $orm->temp_tables

The current connection's temporary tables and views, sorted.

=item $temp = $orm->temp($name)

A L<DBIx::QuickORM::Source::Table::Temp> for one of them. Croaks for any other name.

=back

=cut

my $TEMP_COUNT = 0;

sub temp_table { my $self = shift; $self->_temp_table(0, @_) }
sub temp_view  { my $self = shift; $self->_temp_view(0, @_) }

sub temp_tables { $_[0]->connection->temp_names }

sub temp {
    my $self   = shift;
    my ($name) = @_;
    my $conn   = $self->connection;
    my $kind   = $conn->temp_kind($name) or croak "'$name' is not a temporary table or view of the current connection" . $conn->_gone_note($name);
    return DBIx::QuickORM::Source::Table::Temp->new(orm => $self, table => $name, db_map => $conn->db_map, kind => $kind, connection => $conn);
}

=head2 Loading classes

=over 4

=item $bool = DBIx::QuickORM->load_class($what, $class)

=item $bool = DBIx::QuickORM->load_class($what, $class, $missing_ok)

Loads a class from its module file and returns true. Croaks "$what could not
be loaded" with the error when it cannot.

    # 1, or croaks "The JSON type could not be loaded: ..."
    my $ok = DBIx::QuickORM->load_class('The JSON type', 'DBIx::QuickORM::Type::JSON');

    # 0 when the module is not installed
    my $have = DBIx::QuickORM->load_class('My plugin', 'My::Optional::Plugin', 1);

With C<$missing_ok>, a missing module file returns false instead. An error
inside the file still croaks.

=back

=cut

sub load_class {
    my $self = shift;
    my ($what, $class, $missing_ok) = @_;

    (my $file = "$class.pm") =~ s{::}{/}g;
    return 1 if eval { require $file; 1 };
    return 0 if $missing_ok && $@ =~ m/^Can't locate \Q$file\E in \@INC/;
    croak "$what could not be loaded: $@";
}

=pod

=over 4

=item $class = $orm->require_type($type)

=item $class = $orm->require_type($type, $context)

Returns the full class name for a type name (C<JSON>, or C<+My::Type> for a
class outside C<DBIx::QuickORM::Type>), loading it unless it already has
C<deflate>.

    my $json  = $orm->require_type('JSON');    # 'DBIx::QuickORM::Type::JSON'

    # 'My::Type::Trimmed', or croaks "'my config' names the type ..."
    my $class = $orm->require_type('+My::Type::Trimmed', 'my config');

Croaks when it cannot be loaded. C<$context>, when given, says in that error
what asked for the type.

=back

=cut

sub require_type {
    my $self = shift;
    my ($type, $context) = @_;

    my $class = $self->_type_class($type);
    return $class if $class->can('deflate');

    $self->load_class(defined($context) ? "'$context' names the type '$type', which" : "The type '$type'", $class);
    return $class;
}

=pod

=over 4

=item $orm->load_row_class($class)

Loads a row class unless it already has a C<new>. Croaks when the name is not
a valid package name or the class cannot be loaded.

=back

=cut

sub load_row_class {
    my $self = shift;
    my ($class) = @_;

    croak "The row class '$class' is not a valid package name" unless $class =~ m/^\w+(?:::\w+)*\z/;
    $self->load_class("The row class '$class'", $class)        unless $class->can('new');
}

=head1 ATTRIBUTES

Read-only accessors. Each returns the constructor argument of the same name,
or its default. C<connector>, C<sql_builder>, and C<where_builders> hold what
C<new> built from it.

=over 4

=item $class = $orm->row_class

The default row class, C<DBIx::QuickORM::Row> unless given. Undef means plain
hashrefs.

=item \%classes = $orm->row_classes

=item $namespace = $orm->row_namespace

=item $code = $orm->row_class_name

=item \%omit = $orm->omit

=item \%fields = $orm->default_fields

=item \%types = $orm->types

=item \%options = $orm->type_options

=item \@types = $orm->autotype

=item \@types = $orm->append_autotype

=item \%auto_omit = $orm->auto_omit

=item \%fks = $orm->fks

The arguments as given to C<new>, or undef. See C<new> for what each does.
C<db_map> holds the result. C<autotype> is undef unless given, even though a
default list applies.

=item $builder = $orm->sql_builder

The SQL builder that handles use. Default:
L<DBIx::QuickORM::SQLBuilder::SQLAbstract>.

C<new> takes an object composing L<DBIx::QuickORM::Role::SQLBuilder>, or the
name of a class that does. A class is loaded unless it has C<new>, then built
with no arguments. Anything else croaks.

    my $orm = DBIx::QuickORM->new(
        credentials => \%credentials,
        sql_builder => 'My::SQLBuilder',    # or My::SQLBuilder->new(...)
    );

=item \@builders = $orm->where_builders

The where builders that render a handle's C<where>. The first that can build
it wins (see L<DBIx::QuickORM::Role::WhereBuilder>).

Default: L<DBIx::QuickORM::WhereBuilder::RawSQL>,
L<DBIx::QuickORM::WhereBuilder::Simple>, then
L<DBIx::QuickORM::WhereBuilder::SQLAbstract>.

C<new> takes a non-empty arrayref of classes or objects composing the role. A
class is loaded unless it has C<build_where>. Anything else croaks. A handle
can use its own list through its C<where_builders>.

    # SQL::Abstract conditions only
    my $orm = DBIx::QuickORM->new(
        credentials    => \%credentials,
        where_builders => ['DBIx::QuickORM::WhereBuilder::SQLAbstract'],
    );

=item $code = $orm->connector

The code reference the ORM calls to open a database handle, built from the
connection argument.

=item \@names = $orm->like_aggregates

Extra aggregate functions whose result keeps the field's type and foreign
keys, like the built-in C<min> and C<max>. Undef unless given.

A computed column C<[$func, $field]> using one of them gets the field's type
and foreign keys (see L<DBIx::QuickORM::Handle/Computed columns>). Names are
matched case-insensitively.

    my $orm = DBIx::QuickORM->new(
        credentials     => \%credentials,
        like_aggregates => ['any_value'],    # PostgreSQL 16 and later
    );

    my ($group) = $orm->handle('users')
        ->group_by('name')
        ->fields({
            name   => 'name',
            joined => [any_value => 'created'],
        })
        ->all;

    # a lazy DateTime (DBIx::QuickORM::Type::DateTime::Lazy), as created gives
    my $year = $group->field('joined')->datetime_ref->year;

=back

=head1 PRIVATE METHODS

=over 4

=item $out = $orm->_primitive($method, $table, $row_or_data, @args)

Runs the Connection's CRUD operation and returns its result by the rule the
CRUD operations share. In void context it returns nothing. Given a row object
for C<update_row> or C<refresh_row>, it returns that row after C<set_row_data>
(which runs in void context too). With C<< data => 1 >> it returns the row
data. Otherwise it returns a new row built by C<_row>, with the C<row_class>
option when given (see C<_row_class_opt>). Handles pass their C<row_class>
that way, before the caller's options.

An undef result is undef, and the row is left alone.

An arrayref result (C<insert_many>) comes back as an arrayref, of rows or of
row data. A plain result (C<insert_many>'s C<count>) comes back as it is.

Croaks before running the CRUD operation when a row object given to
C<update_row> or C<refresh_row> cannot take new data: it has no
C<set_row_data>, or it is an aggregate row.

=back

=cut

my %TAKES_ROW = (update_row => 1, refresh_row => 1);

sub _primitive {
    my $self = shift;
    my ($method, $table, $arg, @args) = @_;

    my @changes = $method eq 'update_row' ? (shift @args) : ();
    croak "Odd number of options to $method()" if @args % 2;
    my %opts = @args;
    my $data = $opts{count} ? undef : delete $opts{data};    # with count, data is left for the Connection to refuse
    delete $opts{row_class} if $data;                        # data wins
    my @build = $self->_row_class_opt(\%opts);
    my $void  = !defined wantarray;
    $opts{void} = 1 if $void && !$TAKES_ROW{$method};

    my $row = $TAKES_ROW{$method} && blessed($arg) && $arg->can('row_data') ? $arg : undef;
    croak "A row object passed to $method() must take new data with set_row_data; pass its row_data instead"
        if $row && (!$row->can('set_row_data') || $row->isa('DBIx::QuickORM::AggregateRow'));

    my $out = $self->connection->$method($table, $arg, @changes, %opts);
    $row->set_row_data($out) if $row && $out;

    return if $void;
    return $out unless ref $out;

    if (ref($out) eq 'ARRAY') {
        return $out if $data;
        my $build = $self->_row_builder($table, @build) or return $out;
        return [map { $build->($_) } @$out];
    }

    return $data ? $out : $row || $self->_row($table, $out, @build);
}

=pod

=over 4

=item $out = $orm->_find_or_insert(\@frame, $table, \%fields, %opts)

C<find_or_insert>, reporting its errors at C<@frame>, the public method's
C<caller(0)> frame, which its reads and insert also run under in the Debug
object's C<caller> slot. Handles pass their C<row_class> as the option of that
name, before the caller's options.

=back

=cut

my %FIND_OR_INSERT_ARGS = map { $_ => 1 } qw/by data raw row_class/;

sub _find_or_insert {
    my $self = shift;
    my ($frame, $table, $fields, @args) = @_;
    _croak_at($frame, "Odd number of options to find_or_insert()") if @args % 2;
    my %opts = @args;

    my @unknown = sort grep { !$FIND_OR_INSERT_ARGS{$_} } keys %opts;
    _croak_at($frame, "Unknown argument(s) to find_or_insert(): " . join(', ' => @unknown)) if @unknown;
    _croak_at($frame, "find_or_insert() needs the fields as a hashref") unless ref($fields) eq 'HASH';
    delete $opts{row_class} if $opts{data};    # data wins
    my @build = $self->_row_class_opt(\%opts);

    my $by = $opts{by} // $self->db_map->pk($table) // _croak_at($frame, "find_or_insert() needs 'by': the table '$table' has no primary key");
    _croak_at($frame, "'by' must be a non-empty arrayref of field names") unless ref($by) eq 'ARRAY' && @$by;
    my @missing = grep { !exists $fields->{$_} } @$by;
    _croak_at($frame, "find_or_insert() finds by (" . join(', ' => @missing) . "), which the fields do not give") if @missing;

    my $conn  = $self->connection;
    my $debug = $self->{+DEBUG};
    local $debug->{caller} = $frame if $debug && !$debug->{caller};    # the reads and the insert below can replace row data
    $conn->_check_fields($table, sort keys %$fields);
    my $where = $conn->deflate($table, {map { $_ => $fields->{$_} } @$by}, raw => $opts{raw});
    my @undef = grep { !defined $where->{$_} } @$by;
    _croak_at($frame, "find_or_insert() cannot find by an undef value: (" . join(', ' => @undef) . ")") if @undef;

    my $h    = $self->handle($table)->data_only->where($where)->limit(2);
    my $find = sub {
        $h->clear;    # a retry after a failed insert must query again
        my @found = $h->all;
        _croak_at($frame, "find_or_insert() found more than one row in '$table' by (" . join(', ' => @$by) . ")") if @found > 1;
        return $found[0];
    };

    my $data = $find->();
    unless ($data) {
        my $insert = sub { $self->insert($table => $fields, data => 1, raw => $opts{raw}) };
        my $bare   = @{$conn->txns} && !$conn->dialect->supports_savepoints;
        unless (eval { $data = $bare ? $insert->() : $self->txn($insert); 1 }) {
            my $err = $@;
            $data = eval { $find->() } or die $err;
        }
    }

    return unless defined wantarray;
    return $opts{data} ? $data : $self->_row($table, $data, @build);
}

=pod

=over 4

=item $row = $orm->_row($table, \%data, %opts)

The row data, or a row object over it when the table has a row class. Undef
for undef. A C<row_class> option, when present (even undef), replaces the
table's class. Handles and the C<row_class> CRUD option pass it this way.
Built by C<_row_builder>.

=back

=cut

sub _row {
    my $self = shift;
    my ($table, $data, %opts) = @_;
    return undef unless $data;

    my $build = $self->_row_builder($table, %opts) or return $data;
    return $build->($data);
}

=pod

=over 4

=item $build = $orm->_row_builder($table, %opts)

What turns row data into rows of the table, resolved once for a whole result
set: a code reference taking the row data and returning the row object, or
undef when rows are hashrefs (no row class). The C<row_class> option is as for
C<_row>.

Every place that builds table rows uses it. When the class's C<fast_bless> is
true the row is blessed directly, otherwise built with C<new>. The ORM asks
each class for C<fast_bless> once and remembers the answer.

=back

=cut

sub _row_builder {
    my $self = shift;
    my ($table, %opts) = @_;

    my $class = exists $opts{row_class} ? $opts{row_class} : $self->_row_class($table);
    return undef unless defined $class;

    my $fast = $self->{+FAST_BLESS}->{$class} //= $class->can('fast_bless') && $class->fast_bless ? 1 : 0;
    return sub { bless({orm => $self, table => $table, row_data => $_[0]}, $class) }
        if $fast;
    return sub { $class->new(row_data => $_[0], orm => $self, table => $table) };
}

=pod

=over 4

=item @args = $orm->_row_class_opt(\%opts)

Takes the C<row_class> option out of a CRUD call's options and returns it as
named arguments for C<_row> and C<_row_builder>: C<< (row_class => $class) >>
when present (undef for row data), or an empty list when absent. Loads a class
that is not loaded yet. Croaks for a reference.

=back

=cut

sub _row_class_opt {
    my $self = shift;
    my ($opts) = @_;
    return () unless exists $opts->{row_class};

    my $class = delete $opts->{row_class};
    croak "'row_class' must be a class name or undef" if ref $class;
    $self->load_row_class($class)                     if defined $class;
    return (row_class => $class);
}

=pod

=over 4

=item $class = $orm->_row_class($table)

The table's row class: its C<row_class> in the map when set (even to undef),
otherwise the ORM's, which is also the class for an undef table.

=back

=cut

sub _row_class {
    my $self    = shift;
    my ($table) = @_;
    my $t       = defined($table) ? $self->db_map->table($table) : undef;
    return $t->{row_class} if $t && exists $t->{row_class};
    return $self->{+ROW_CLASS};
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
my $LINK = sub {
    ref($_[0]) eq 'HASH' && %{$_[0]} && !grep { !$STR->($_) } values %{$_[0]};
};

my %SHAPES = (
    row_class      => ['a class name or undef',     $OPT_STR],
    row_namespace  => ['a package name',            sub { $STR->($_[0]) && $_[0] =~ m/^\w+(?:::\w+)*\z/ }],
    row_class_name => ['a code reference',          sub { ref($_[0]) eq 'CODE' }],
    retain_cache   => ['a boolean',                 sub { !ref($_[0]) }],
    enforce_canon  => ['a boolean',                 sub { !ref($_[0]) }],
    debug          => ['a boolean',                 sub { !ref($_[0]) }],
    lookup         => ['a lookup table class name', sub { $STR->($_[0]) && $_[0] =~ m/^\+?\w+(?:::\w+)*\z/ }],
    time_zone      => ['a time zone name',          $STR],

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

    elective => ['an arrayref of table names', sub { $STR_LIST->($_[0]) }],

    where_builders => [
        'a non-empty arrayref of where builders: classes or objects',
        sub {
            ref($_[0]) eq 'ARRAY' && @{$_[0]} && !grep { !blessed($_) && !($STR->($_) && m/^\w+(?:::\w+)*\z/) } @{$_[0]};
        }
    ],
);

%ARGS = map { $_ => 1 } keys(%SHAPES), qw/datetime_parsers isolation tz dbh connect credentials db_map rescan row_classes omit default_fields types type_options autotype append_autotype fks pks sql_builder _build_schema _offline/;

=pod

=over 4

=item $orm->_check_args

Turns C<tz> into C<time_zone>, then croaks naming the first argument in
C<%SHAPES> whose shape is wrong. The Connection checks C<datetime_parsers>.

=back

=cut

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
}

=pod

=over 4

=item _croak_at(\@frame, $message)

Dies with the message at the frame's file and line, worded as C<croak> words
it. C<@frame> is a C<caller> frame that a public method captured, so an error
found deeper, reached through a handle or a row, reports the user's line.

=item _rethrow_at(\@frame, $what, $error)

Rethrows an error caught at a public entry, with the frame's file and line
appended: C<< (from $what at FILE line N) >>. The error keeps its own location,
so a bug report still shows where it was thrown. Exception objects are
rethrown unchanged, and so is a message that already ends at the frame's line.

Use it where one public call reaches many errors in other modules, such as
C<new>. C<_croak_at> suits a chain with a few known errors.

=back

=cut

sub _croak_at {
    my ($frame, $msg) = @_;
    die "$msg at $frame->[1] line $frame->[2].\n";
}

sub _rethrow_at {
    my ($frame, $what, $err) = @_;

    die $err if ref $err;

    my $at = " at $frame->[1] line $frame->[2].\n";
    die $err if substr($err, -length($at)) eq $at;

    chomp($err);
    die "$err\n    (from $what at $frame->[1] line $frame->[2])\n";
}

=pod

=over 4

=item $h = $orm->_follow_fk(\@frame, $table, $row_or_data, $other_table, %params)

C<follow_fk>, reporting its errors at C<@frame>: the C<caller(0)> frame of the
public C<follow_fk> (the ORM's or a row's). When the row lacks link fields,
the read of them runs under C<@frame> in the Debug object's C<caller> slot.

=back

=cut

my %FOLLOW_ARGS = (link => 1, via => 1);

sub _follow_fk {
    my $self = shift;
    my ($frame, $table, $data, $other, %params) = @_;

    my @unknown = sort grep { !$FOLLOW_ARGS{$_} } keys %params;
    _croak_at($frame, "Unknown argument(s) to follow_fk(): " . join(', ' => @unknown)) if @unknown;

    my $conn = $self->connection;
    my $map  = $conn->db_map;
    _croak_at($frame, "The table '$table' is not in the database map") unless defined($table) && $map->table($table);
    _croak_at($frame, "follow_fk() needs the table to follow to")      unless defined($other) && length($other);

    my $link = $self->_link_for($frame, $map, $table, $other, \%params);
    $data = $data->row_data if blessed($data) && $data->can('row_data');
    _croak_at($frame, "follow_fk() needs row data (a hashref) or a row object") unless ref($data) eq 'HASH';
    if (my @missing = grep { !exists $data->{$_} } sort keys %$link) {
        my $debug = $self->{+DEBUG};
        local $debug->{caller} = $frame if $debug && !$debug->{caller};    # the read can replace the row's canonical copy
        $data = $conn->refresh_row($table, $data, fields => $self->_with_held($table, $data, @missing)) or _croak_at($frame, "Cannot follow the foreign key: the row is no longer in the table '$table'");
    }

    return $self->_fk_handle($other, {map { ($link->{$_} => $data->{$_}) } keys %$link});
}

=pod

=over 4

=item $out = $orm->_insert_fk(\@frame, $method, $table, $row_or_data, $other_table, @args)

C<insert_fk> (C<$method> C<insert>) or C<insert_many_fk> (C<insert_many>),
reporting its errors at C<@frame>: the C<caller(0)> frame of the public method
(the ORM's or a row's), which its reads and inserts also run under in the
Debug object's C<caller> slot.

=back

=cut

my %INSERT_FK_ARGS = (
    insert      => {map { $_ => 1 } qw/link via raw data as_given row_class/},
    insert_many => {map { $_ => 1 } qw/link via raw data count row_class/},
);

sub _insert_fk {
    my $self = shift;
    my ($frame, $method, $table, $data, $other, @args) = @_;
    my $name = "${method}_fk";

    my (%opts, @rows);
    while (@args) {
        my $arg = shift @args;
        if (ref($arg) eq 'HASH') { push @rows => $arg; next }
        _croak_at($frame, "$name() takes option => value pairs and hashrefs of fields, not " . ($arg // 'undef')) if ref($arg) || !defined($arg);
        _croak_at($frame, "Unknown argument to $name(): $arg")         unless $INSERT_FK_ARGS{$method}->{$arg};
        _croak_at($frame, "The option '$arg' to $name() has no value") unless @args;
        $opts{$arg} = shift @args;
    }
    _croak_at($frame, "insert_fk() inserts one row; use insert_many_fk() for more") if $method eq 'insert' && @rows != 1;

    my $conn  = $self->connection;
    my $map   = $conn->db_map;
    my $debug = $self->{+DEBUG};
    local $debug->{caller} = $frame if $debug && !$debug->{caller};    # the reads and the inserts below can replace row data
    _croak_at($frame, "The table '$table' is not in the database map") unless defined($table) && $map->table($table);
    _croak_at($frame, "$name() needs the table to insert into")        unless defined($other) && length($other);
    my $link = $self->_link_for($frame, $map, $table, $other, {map { ($_ => delete $opts{$_}) } grep { exists $opts{$_} } qw/link via/}, $name);

    $data = $data->row_data if blessed($data) && $data->can('row_data');
    _croak_at($frame, "$name() needs row data (a hashref) or a row object") unless ref($data) eq 'HASH';
    _croak_at($frame, "Cannot insert rows linked to a '$table' row that is not in the database") if DBIx::QuickORM::RowState->state($data);
    if (my @missing = grep { !exists $data->{$_} } sort keys %$link) {
        $data = $conn->refresh_row($table, $data, fields => $self->_with_held($table, $data, @missing)) or _croak_at($frame, "Cannot insert linked rows: the row is no longer in the table '$table'");
    }
    my %values = map { ($link->{$_} => $data->{$_}) } keys %$link;
    if (my @null = sort grep { !defined $values{$_} } keys %values) {
        _croak_at($frame, "Cannot insert rows linked to a '$table' row whose linked value is NULL (" . join(', ' => @null) . ")");
    }
    for my $row (@rows) {
        my @set = sort grep { exists $row->{$_} } keys %values;
        _croak_at($frame, "$name() sets the link field(s) itself; remove " . join(', ' => @set) . " from the row") if @set;
    }

    my %link_values = map { ($_ => raw($values{$_})) } keys %values;    # row data is in database form already
    my @filled      = map { +{%$_, %link_values} } @rows;
    return $self->_primitive($method, $other, $method eq 'insert' ? $filled[0] : \@filled, %opts);
}

=pod

=over 4

=item \%link = $orm->_link_for(\@frame, $map, $table, $other, {link => \%link, via => \%via}, $insert_method)

The link a call's C<link> or C<via> option gives: C<_via_link> for C<via>,
otherwise C<_fk_link> with C<link> (undef when absent) and C<$insert_method>.
Croaks when both are given.

=item \%link = $orm->_via_link(\@frame, $map, $table, $other, \%via)

C<%via>, C<< {our_field => their_field} >>, as the link, with no foreign key
behind it. Croaks unless both tables are in the map, C<%via> is a non-empty
hashref, and every field it names is a field of its table.

=back

=cut

sub _link_for {
    my $self = shift;
    my ($frame, $map, $table, $other, $opts, $insert_method) = @_;
    _croak_at($frame, "Give 'link' or 'via', not both")                 if defined($opts->{link}) && defined($opts->{via});
    return $self->_via_link($frame, $map, $table, $other, $opts->{via}) if defined $opts->{via};
    return $self->_fk_link($frame, $map, $table, $other, $opts->{link}, $insert_method);
}

sub _via_link {
    my $self = shift;
    my ($frame, $map, $table, $other, $via) = @_;

    _croak_at($frame, "'via' must be a hashref of field => field") unless ref($via) eq 'HASH' && %$via;
    for my $t ($table, $other) {
        _croak_at($frame, "The table '$t' is not in the database map") unless $map->table($t);
    }
    for my $ours (sort keys %$via) {
        my $theirs = $via->{$ours};
        _croak_at($frame, "'via' names '$ours', which is not a field of '$table'")                        unless $map->field($table, $ours);
        _croak_at($frame, "'via' names '" . ($theirs // 'undef') . "', which is not a field of '$other'") unless defined($theirs) && $map->field($other, $theirs);
    }

    return {%$via};
}

=pod

=over 4

=item \%link = $orm->_fk_link(\@frame, $map, $table, $other, \%given)

=item \%link = $orm->_fk_link(\@frame, $map, $table, $other, \%given, $insert_method)

The link to follow, C<< {our_field => their_field} >>, from the foreign keys of
C<$table> to C<$other> and those of C<$other> to C<$table> turned around: the
one matching C<%given>, or the only one when C<%given> is undef. Croaks
otherwise, and when C<$other> is not in the map, reporting at C<@frame>.

With C<$insert_method> (the calling method's name, for messages), only the
keys of C<$other> to C<$table> count, and a C<%given> matching a key of
C<$table> to C<$other> croaks, naming the direction.

=back

=cut

sub _fk_link {
    my $self = shift;
    my ($frame, $map, $table, $other, $given, $insert_method) = @_;

    my $forward = ($map->table($table)->{fk} // {})->{$other} // [];
    _croak_at($frame, "'$table' has a foreign key to '$other', which is not in the database map") if @$forward && !$map->table($other);
    _croak_at($frame, "The table '$other' is not in the database map") unless $map->table($other);
    my @back  = map { +{reverse %$_} } @{($map->table($other)->{fk} // {})->{$table} // []};
    my @links = $insert_method ? @back : (@$forward, @back);

    my $key = sub {
        my ($l) = @_;
        join "\0" => map { "$_\0$l->{$_}" } sort keys %$l;
    };
    my %found;
    $found{$key->($_)} //= $_ for @links;

    if (defined $given) {
        _croak_at($frame, "'link' must be a hashref of field => field") unless ref($given) eq 'HASH' && %$given;
        if ($insert_method && !$found{$key->($given)} && first { $key->($_) eq $key->($given) } @$forward) {
            _croak_at($frame, "$insert_method() inserts rows that point at the '$table' row; the link (" . join(', ' => map { "$_ => $given->{$_}" } sort keys %$given) . ") points from it");
        }
        return $found{$key->($given)} // _croak_at($frame, "The link (" . join(', ' => map { "$_ => $given->{$_}" } sort keys %$given) . ") matches no foreign key between '$table' and '$other'");
    }

    my @keys = sort keys %found;
    _croak_at($frame, "$insert_method() inserts rows that point at the '$table' row, and '$other' has no foreign key to '$table'") if $insert_method && !@keys;
    _croak_at($frame, "There is no foreign key between '$table' and '$other'") unless @keys;
    _croak_at($frame, "There is more than one foreign key between '$table' and '$other'; choose one with 'link'") if @keys > 1;
    return $found{$keys[0]};
}

=pod

=over 4

=item $temp = $orm->_temp_table($from_handle, ...)

=item $temp = $orm->_temp_view($from_handle, ...)

C<temp_table> and C<temp_view>. A handle's own C<temp_table> and
C<temp_view> call them with C<$from_handle> true, so the L<DBIx::QuickORM::Source::Table::Temp>
says in its errors how to get a new one from that handle.

=back

=cut

sub _temp_table {
    my $self        = shift;
    my $from_handle = shift;
    my $what        = @_ % 2 ? shift : undef;
    croak "temp_table() takes a name as name => \$name" if defined($what) && !ref($what);
    my %opts = $self->_temp_opts(temp_table => @_);
    my $name = $opts{name} // $self->_temp_name;

    if (!defined($what) || ref($what) eq 'CODE') {
        croak "temp_table() takes 'pk' only with a handle or a SELECT; a builder declares its own key" if exists $opts{pk};
        my $builder = DBIx::QuickORM::SchemaBuilder::Table::Temp->new(orm => $self, name => $name);
        return $builder unless $what;
        require DBIx::QuickORM::DSL;
        my $got = DBIx::QuickORM::DSL->_temp_building($builder, $what);
        if ((blessed($got) && $got->isa('DBIx::QuickORM::Handle')) || (ref($got) eq 'REF' && ref($$got) eq 'ARRAY')) {
            my $fill = $builder->_fill;
            croak "The temp_table() callback called fill() and returned something else to fill from; give one" if $fill && $fill != $got;
            $builder->fill($got) unless $fill;
        }
        return $builder->build;
    }

    my $dialect = $self->connection->dialect;
    if (ref($what) eq 'SCALAR') {
        croak "temp_table(\\\$create_sql) needs the 'name' the statement creates" unless exists $opts{name};
        croak "temp_table(\\\$create_sql) takes no 'pk'; the database reports the table's key" if exists $opts{pk};
        return $self->_create_temp($name, table => [$$what], [$dialect->drop_sql($name, 'table', undef, temp => 1)], {});
    }

    my ($source, $sql, $binds, %spec) = $self->_temp_select(temp_table => $what, 1);
    my @create = ([$source, $dialect->create_table_as_sql($name, $sql, temp => 1), $binds]);
    return $self->_create_temp($name, table => \@create, [$dialect->drop_sql($name, 'table', undef, temp => 1)], {%spec, declare_pk => $opts{pk}}, $from_handle);
}

sub _temp_view {
    my $self        = shift;
    my $from_handle = shift;
    my $what        = shift;
    croak "temp_view() takes a name as name => \$name, after the SQL or handle" unless ref($what);
    my %opts = $self->_temp_opts(temp_view => @_);
    my $name = $opts{name} // $self->_temp_name;

    my $conn    = $self->connection;
    my $dialect = $conn->dialect;
    croak "The " . $dialect->name . " dialect has no temporary views" unless $dialect->supports_temp_views;

    my ($source, $sql, $binds, %spec) = $self->_temp_select(temp_view => $what, 0);
    my $select = $conn->inline_binds($source, $sql, $binds);
    return $self->_create_temp($name, view => [$dialect->create_view_sql($name, $select, temp => 1)], [$dialect->drop_sql($name, 'view', undef, temp => 1)], {%spec, declare_pk => $opts{pk}}, $from_handle);
}

=pod

=over 4

=item %opts = $orm->_temp_opts($method, %opts)

C<temp_table>'s and C<temp_view>'s options, checked: C<name> (a non-empty
string when given) and C<pk>.

=item ($source, $sql, \@binds, %spec) = $orm->_temp_select($method, $what, $binds_ok)

The query a temporary table or view is made from: a handle's C<SELECT>, or
C<\[$sql, @binds]> (or C<\$sql> when C<$binds_ok> is false, for a view). From
a handle, C<%spec> holds the C<row_class> it set, if any, and a background
mode croaks.

=back

=cut

my %TEMP_OPTS = map { $_ => 1 } qw/name pk/;

sub _temp_opts {
    my $self = shift;
    my ($method, %opts) = @_;
    my @bad = sort grep { !$TEMP_OPTS{$_} } keys %opts;
    croak "$method() got unknown option(s): " . join(', ' => @bad) if @bad;
    croak "$method(): 'name' must be a non-empty string"           if exists($opts{name}) && !(defined($opts{name}) && !ref($opts{name}) && length($opts{name}));
    croak "$method(): 'pk' must be an arrayref of field names"     if exists($opts{pk})   && !(ref($opts{pk}) eq 'ARRAY' && @{$opts{pk}});
    return %opts;
}

sub _temp_select {
    my $self = shift;
    my ($method, $what, $create) = @_;
    my $dialect = $self->connection->dialect;

    if (blessed($what) && $what->isa('DBIx::QuickORM::Handle')) {
        if (my $mode = $what->mode) {
            croak "$method() cannot use a handle with the $mode mode; call ->sync on it for one without";
        }
        my $source = $what->source;
        my ($sql, $binds) = $self->sql_builder->select($source, $dialect, $what->_select_request);
        return ($source, $sql, $binds, $what->_temp_row_class);
    }

    my $type  = ref($what);
    my $bound = $type eq 'REF' && ref($$what) eq 'ARRAY';
    my $forms = $create ? "a handle or \\[\$select_sql, \@binds]" : "\\\$sql, \\[\$sql, \@binds], or a handle";
    croak "$method() takes $forms" unless $bound || (!$create && $type eq 'SCALAR');
    my $source = $bound ? DBIx::QuickORM::Source::Query->new(sql => $$what->[0], binds => [@{$$what}[1 .. $#$$what]]) : DBIx::QuickORM::Source::Query->new(sql => $$what);
    return ($source, $source->query_sql);
}

=pod

=over 4

=item $temp = $orm->_build_temp_table($builder)

Creates the table a L<DBIx::QuickORM::SchemaBuilder::Table::Temp> describes: resolves each
column's C<db_type> and C<type> (an enum column is C<text> with a check where
the database has enum types, which would outlive the table), has the dialect
write the SQL (with the C<INSERT ... SELECT> of its C<fill>, if any), and
creates it through C<_create_temp>.

=back

=cut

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
        $column->{type}    = $self->require_type($column->{type}, "column '$column->{name}'") if defined $column->{type};
        $column->{db_type} = $dialect->column_type($column);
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

=pod

=over 4

=item \@names = $orm->_fill_columns($handle, \%spec)

The columns a handle's C<fill> inserts into, by name, in the order its
C<SELECT> lists them: its fields as the source selects them (a table adds its
primary key), or its computed fields in sorted order. Croaks for a join, for
a handle whose columns have no names, and for a name the table does not
have.

=back

=cut

sub _fill_columns {
    my $self = shift;
    my ($handle, $spec) = @_;
    my $source = $handle->source;
    croak "fill() cannot name a join's columns; give it \\[\$select_sql, \@binds] instead" if $source->isa('DBIx::QuickORM::Source::Join');
    my $fields = $source->select_fields($handle->fields);
    croak "fill() needs to know the handle's column names; give the handle fields(), or give fill() \\[\$select_sql, \@binds]" unless ref($fields);
    my @names = ref($fields) eq 'HASH' ? sort keys %$fields : @$fields;
    my %have  = map { ($_->{name} => 1) } @{$spec->{columns}};
    $have{$_} or croak "fill(): the handle selects '$_', which the temporary table does not have" for @names;
    return \@names;
}

=pod

=over 4

=item $temp = $orm->_create_temp($name, $kind, \@create, \@drop, \%spec, $from_handle)

Creates a temporary table or view through the Connection's C<create_temp>,
then adjusts the record the database reports, as C<new> would a scanned one,
but with only what concerns this table: autotyping, then the spec's types,
row class, map-only foreign keys (C<references> and C<foreign_keys>), and a declared primary key
(C<declare_pk>, for a view or a table made from a query), then the key types
and passthrough fields. Returns its L<DBIx::QuickORM::Source::Table::Temp>, marked as made
by a handle when C<$from_handle> is true.

=back

=cut

sub _create_temp {
    my $self = shift;
    my ($name, $kind, $create, $drop, $spec, $from_handle) = @_;
    my $conn = $self->connection;
    $conn->create_temp($name, $kind, $create, $drop, sub { $self->_setup_temp($name, $_[0], $spec) });
    return DBIx::QuickORM::Source::Table::Temp->new(orm => $self, table => $name, db_map => $conn->db_map, kind => $kind, connection => $conn, from_handle => $from_handle ? 1 : 0);
}

=pod

=over 4

=item $orm->_setup_temp($name, \%record, \%spec)

The adjustments C<_create_temp> describes, in place.

=back

=cut

sub _setup_temp {
    my $self = shift;
    my ($name, $record, $spec) = @_;
    my $one    = DBIx::QuickORM::Map->new(tables => {$name => $record});
    my $fields = $record->{fields};
    $self->_autotype($one, 0);

    my @links;
    for my $column (@{$spec->{columns} // []}) {
        my $rec = $fields->{$column->{name}} or croak "The database reports no field '$column->{name}' in the temporary table '$name'";
        $rec->{orm_type} = $column->{type} if $column->{type};
        my $refs = $column->{references} or next;
        push @links => ["The column '$column->{name}'", $refs->{table}, [$column->{name}], [$refs->{column}]];
    }
    push @links => map { ["The foreign key on (" . join(', ' => @{$_->{columns}}) . ")", $_->{table}, $_->{columns}, $_->{their_columns}] } @{$spec->{foreign_keys} // []};
    for my $link (@links) {
        my ($what, $other, $ours, $theirs) = @$link;
        my $target = $other eq $name ? $record : $self->db_map->table($other);
        croak "$what references the table '$other', which is not in the database map" unless $target;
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
    $self->_apply_passthrough($one);
}

=pod

=over 4

=item $name = $orm->_temp_name

A new temporary table or view name: C<qorm_tmp_>, a counter that never
repeats in the process, and random hex.

=back

=cut

sub _temp_name { sprintf('qorm_tmp_%d_%08x', ++$TEMP_COUNT, int(rand(2**32))) }

=pod

=over 4

=item $source = $orm->_table_source($table)

The table's L<DBIx::QuickORM::Source::Table>, built on first use and then
kept: sources are immutable, so every handle over the table shares it. Croaks
as the source's C<new> does, keeping nothing. A temporary table or view gets
a new L<DBIx::QuickORM::Source::Table::Temp> each time, never kept, since its
name can later belong to another one.

=back

=cut

sub _table_source {
    my $self    = shift;
    my ($table) = @_;
    my $sources = $self->{+TABLE_SOURCES} //= {};
    return $sources->{$table // ''} if $sources->{$table // ''};
    my $map = $self->db_map;
    my $t   = defined($table) ? $map->table($table) : undef;
    return DBIx::QuickORM::Source::Table::Temp->new(orm => $self, table => $table, db_map => $map, kind => $t->{view} ? 'view' : 'table') if $t && $t->{temp};
    return $sources->{$table} = DBIx::QuickORM::Source::Table->new(table => $table, db_map => $map);
}

=pod

=over 4

=item \%fields = $orm->_table_fields($table)

The table's field records from the map, kept after the first call. Rows read
them on every field read, and this skips the walk through C<connection>. The
map does not change after the ORM is built.

In a forked child it goes through C<connection> first, so the child
reconnects (or croaks) as before, whatever the parent read.

=back

=cut

sub _table_fields {
    my $self = shift;
    my ($table) = @_;

    $self->connection unless $self->{+CONNECTION}->pid == $$;
    my $cached = $self->{+TABLE_FIELDS}->{$table};
    return $cached if $cached;
    my $t = $self->db_map->table($table);
    return $t->{fields} if $t->{temp};    # a temporary name can be reused for another table
    return $self->{+TABLE_FIELDS}->{$table} = $t->{fields};
}

=pod

=over 4

=item \@fields = $orm->_with_held($table, \%data, @missing)

The fields the row data holds, then C<@missing>: what to read so that a read
of missing fields holds everything the row already had, and so cannot
replace its canonical copy with a narrower one.

=back

=cut

sub _with_held {
    my $self = shift;
    my ($table, $data, @missing) = @_;
    my $fields = $self->_table_fields($table);
    return [(sort grep { $fields->{$_} } keys %$data), @missing];
}

=pod

=over 4

=item $h = $orm->_fk_handle($other, {$their_field => $value, ...})

A handle on the rows of C<$other> whose fields hold these values, each field
qualified as C<other.field> in the C<where>. An undef value refers to
nothing: its condition is C<sql('IS NULL AND 1 = 0')>, which is never true.
The handle is C<single> when the fields are exactly the primary key or a
unique key of C<$other>, otherwise C<multi>. Croaks when C<$other> is not in
the map.

=back

=cut

sub _fk_handle {
    my $self = shift;
    my ($other, $values) = @_;

    my $map = $self->db_map;
    my $t   = $map->table($other) or croak "The table '$other' is not in the database map";

    my $theirs = join "\0" => sort keys %$values;
    my $single = grep { join("\0" => sort @$_) eq $theirs } grep { $_ && @$_ } $t->{pk}, @{$t->{unique} // []};

    return DBIx::QuickORM::Handle->new(
        orm    => $self,
        source => $self->_table_source($other),
        where  => {map { ("$other.$_" => $values->{$_} // sql('IS NULL AND 1 = 0')) } keys %$values},
        state  => $single ? 'single' : 'multi',
    );
}

=pod

=over 4

=item $bool = $orm->_can_connect

True unless the ORM was given a C<dbh>: whether the connector can open another
connection.

=item _offline => {dialect => $dialect, db_map => $map, raw_tables => \%names}

A private C<new> argument from L<DBIx::QuickORM::ORM>'s C<offline>: C<init>
connects through a L<DBIx::QuickORM::Connection::Offline> with these instead
of a database, and needs no connection argument.

=item _build_schema => sub { my ($dbh) = @_; ... }

A private C<new> argument from L<DBIx::QuickORM::ORM>'s C<deploy>: C<init>
calls it with the first handle before connecting on that handle, and the
connection rescans.

=item $code = $orm->_build_connector

Turns the one connection argument into the connector, removing it from the
object, and sets C<_can_connect>.

=item ($code, $can_connect) = $class->_connector_for(\%args)

What C<_build_connector> builds, from the connection form in C<%args>,
which it removes: the connector, and whether it can open more than one
handle (not for a C<dbh>). Croaks as C<new> does for a missing, doubled, or
malformed form.

=back

=cut

sub _build_connector {
    my $self = shift;
    my ($code, $can_connect) = $self->_connector_for($self);
    $self->{+_CAN_CONNECT} = $can_connect;
    return $code;
}

sub _connector_for {
    my $class = shift;
    my ($args) = @_;

    my @forms = grep { exists $args->{$_} } qw/dbh connect credentials/;
    croak "new() needs exactly one of 'dbh', 'connect', or 'credentials'" . (@forms ? ", got: " . join(', ' => @forms) : '') unless @forms == 1;

    my ($form) = @forms;
    my $arg    = delete $args->{$form};
    my $can    = $form ne 'dbh';

    if ($form eq 'connect') {
        croak "'connect' must be a code reference" unless ref($arg) eq 'CODE';
        return ($arg, $can);
    }

    if ($form eq 'dbh') {
        croak "'dbh' must be a DBI database handle" unless blessed($arg) && $arg->isa('DBI::db');
        my $code = sub {
            croak "This ORM was given a 'dbh', so it cannot open another database connection" unless $arg;
            my $dbh = $arg;
            undef $arg;
            return $dbh;
        };
        return ($code, $can);
    }

    croak "'credentials' must be a hashref with a 'dsn'" unless ref($arg) eq 'HASH' && $STR->($arg->{dsn});
    my @unknown = sort grep { !m/^(?:dsn|user|pass|attrs)$/ } keys %$arg;
    croak "Unknown key(s) in 'credentials': " . join(', ' => @unknown) if @unknown;
    croak "'attrs' in 'credentials' must be a hashref"                 if defined($arg->{attrs}) && ref($arg->{attrs}) ne 'HASH';

    my ($dsn, $user, $pass) = @{$arg}{qw/dsn user pass/};
    croak "Do not turn AutoCommit off in 'credentials' attrs; the ORM manages transactions"
        if $arg->{attrs} && exists($arg->{attrs}->{AutoCommit}) && !$arg->{attrs}->{AutoCommit};

    my $attrs = {%{$arg->{attrs} // {}}, RaiseError => 1, AutoCommit => 1};
    return (sub { DBI->connect($dsn, $user, $pass, $attrs) }, $can);
}

=pod

=over 4

=item $debug = $orm->_build_debug

A new L<DBIx::QuickORM::Debug>, loaded only here, so an ORM without
C<debug> never loads it.

=item $builder = $orm->_build_sql_builder

The C<sql_builder> argument as an object, the default when none was given.

=back

=cut

sub _build_debug {
    require DBIx::QuickORM::Debug;
    return DBIx::QuickORM::Debug->new;
}

sub _build_sql_builder {
    my $self = shift;

    my $role    = 'DBIx::QuickORM::Role::SQLBuilder';
    my $builder = $self->{+SQL_BUILDER} // 'DBIx::QuickORM::SQLBuilder::SQLAbstract';

    unless (blessed($builder)) {
        croak "'sql_builder' must be a class name or object"                           unless $STR->($builder) && $builder =~ m/^\w+(?:::\w+)*$/;
        $self->load_class("'sql_builder' names the class '$builder', which", $builder) unless $builder->can('new');
        $builder = $builder->new;
    }

    croak "'sql_builder' must compose $role" unless $builder->DOES($role);
    return $builder;
}

=pod

=over 4

=item \@builders = $orm->_where_builders($what, \@builders)

A copy of the list, each class loaded unless it has C<build_where>. Croaks,
naming C<$what>, for a list of the wrong shape (as C<new> checks it) or a
builder not composing L<DBIx::QuickORM::Role::WhereBuilder>.

=back

=cut

sub _where_builders {
    my $self = shift;
    my ($what, $builders) = @_;

    my ($want, $check) = @{$SHAPES{where_builders}};
    croak "$what must be $want" unless $check->($builders);

    my $role = 'DBIx::QuickORM::Role::WhereBuilder';
    for my $builder (@$builders) {
        $self->load_class("$what names the class '$builder', which", $builder) unless blessed($builder) || $builder->can('build_where');
        croak "$what names '$builder', which does not compose $role"           unless $builder->DOES($role);
    }

    return [@$builders];
}

=pod

=over 4

=item $conn = $orm->_connect(%args)

A new Connection with these arguments, on a new handle from the connector
unless they give a C<dbh>.

=back

=cut

sub _connect {
    my $self = shift;
    my %args = @_;
    $args{dbh} //= $self->{+CONNECTOR}->();
    return DBIx::QuickORM::Connection->new(%args);
}

=pod

=over 4

=item $new = $orm->_connect_like($conn)

A new Connection from the connector with the settings of the given one and
the map as the ORM finished building it, without any temporary tables or
views: for a forked child's reconnect, and for queries run on a second
connection.

=back

=cut

sub _connect_like {
    my $self = shift;
    my ($conn) = @_;
    return $self->_connect(db_map => $self->{+FINISHED_MAP}, map { $_ => $conn->$_ } qw/retain_cache enforce_canon debug isolation time_zone datetime_parsers lookup_class/);
}

my @DEFAULT_AUTOTYPE = qw/UUID JSON DateTime/;

=pod

=over 4

=item $map = $orm->_copy_map($db_map)

A copy of a given map as a L<DBIx::QuickORM::Map>, or undef for undef.

=back

=cut

sub _copy_map {
    my $self = shift;
    my ($given) = @_;
    return undef unless defined $given;

    my $data = blessed($given) && $given->isa('DBIx::QuickORM::Map') ? $given->tables : $given;
    croak "'db_map' must be a DBIx::QuickORM::Map or a hashref of map data" unless ref($data) eq 'HASH';
    return DBIx::QuickORM::Map->new(tables => $data)->clone;
}

=pod

=over 4

=item $orm->_drop_absent_elective($map)

Drops the per-table arguments naming an C<elective> table the map lacks, as
the table or as an C<fks> target, before C<_setup_map> checks them.

=item $note = $orm->_absent_note($name)

What a "not in the database map" error adds: the Connection's
C<_gone_note>, or that the table is elective and absent.

=item $orm->_setup_map($map, $given)

Adjusts the Connection's map in place by the arguments, in the order C<new>
lists them, through the methods below. C<$given> is true when the map came
from C<db_map> rather than a scan.

=back

=cut

sub _drop_absent_elective {
    my $self   = shift;
    my ($map)  = @_;
    my @absent = grep { !$map->table($_) } @{$self->{+ELECTIVE} // []} or return;
    my %absent = map  { $_ => 1 } @absent;

    for my $arg (TYPES(), OMIT(), DEFAULT_FIELDS(), PKS(), ROW_CLASSES()) {
        my $given = $self->{$arg};
        next unless ref($given) eq 'HASH';
        $self->{$arg} = {map { $absent{$_} ? () : ($_ => $given->{$_}) } keys %$given};
    }
    if (ref(my $fks = $self->{+FKS}) eq 'HASH') {
        $self->{+FKS} = {
            map {
                my $t = $_;
                $absent{$t} ? () : ($t => ref($fks->{$t}) eq 'HASH' ? {map { $absent{$_} ? () : ($_ => $fks->{$t}->{$_}) } keys %{$fks->{$t}}} : $fks->{$t})
            } keys %$fks
        };
    }
    return;
}

sub _absent_note {
    my $self   = shift;
    my ($name) = @_;
    my $gone   = $self->connection->_gone_note($name);
    return $gone                                                   if length $gone;
    return " (it is elective, and this database does not have it)" if grep { $_ eq $name } @{$self->{+ELECTIVE} // []};
    return '';
}

sub _setup_map {
    my $self = shift;
    my ($map, $given) = @_;

    $self->_autotype($map, $given);
    $self->_apply_types($map);
    $self->_apply_fks($map);
    $self->_apply_pks($map);
    $self->_apply_default_fields($map);
    $self->_apply_row_classes($map);
    $self->_apply_key_types($map);
    $self->_apply_passthrough($map);
}

=pod

=over 4

=item $orm->_autotype($map, $given)

Sets each field's C<orm_type> from the autotype list, as C<new> describes. A
given map keeps its types, which are only loaded, when C<new> got neither
C<autotype> nor C<append_autotype>.

=back

=cut

sub _autotype {
    my $self = shift;
    my ($map, $given) = @_;

    my $asked  = exists $self->{+AUTOTYPE};
    my $append = exists $self->{+APPEND_AUTOTYPE};
    return $self->_require_map_types($map) if $given && !$asked && !$append;

    croak "'autotype' must be undef or an arrayref of type names" if $asked && defined($self->{+AUTOTYPE}) && !$STR_LIST->($self->{+AUTOTYPE});
    croak "'append_autotype' must be an arrayref of type names" if $append && !$STR_LIST->($self->{+APPEND_AUTOTYPE});

    my @types = (
        (map { $self->_load_type(autotype        => $_) } $asked  ? @{$self->{+AUTOTYPE} // []}  : @DEFAULT_AUTOTYPE),
        (map { $self->_load_type(append_autotype => $_) } $append ? @{$self->{+APPEND_AUTOTYPE}} : ()),
    );

    my $dialect = $self->{+CONNECTION}->dialect;
    for my $table (values %{$map->tables}) {
        for my $name (keys %{$table->{fields}}) {
            my $field = $table->{fields}->{$name};
            delete $field->{orm_type};
            next if ($field->{db_type} // '') =~ m/\[\d*\]\z/;

            my $type = first { $_->[1]->{$field->{type} // ''} || ($_->[2] && $_->[0]->matches($name, $field, $dialect)) } @types;
            $field->{orm_type} = $type->[0] if $type;
        }
    }
}

=pod

=over 4

=item $orm->_apply_types($map)

Applies C<types>, loading each type it names. A named field gets the type in
place of any autotype, or none for undef. Its C<format> and C<generate> hints
become the ones given (none for the plain form).

Then C<type_options> fills each hint a field of that type lacks. C<format> and
C<generate> fall back separately. Each type it names is loaded. A field left
with a hint but no type croaks.

=back

=cut

sub _apply_types {
    my $self = shift;
    my ($map) = @_;

    my %hints = (
        format   => ['a code reference',                     sub { ref($_[0]) eq 'CODE' }],
        generate => ["'none', 'prefer_db', or 'prefer_orm'", sub { defined($_[0]) && $_[0] =~ m/^(?:none|prefer_db|prefer_orm)\z/ }],
    );
    my $hint = sub {
        my ($arg, $name, $value) = @_;
        croak "'$arg' needs $hints{$name}->[0] for '$name'" unless $hints{$name}->[1]->($value);
        return $value;
    };

    my $spec  = sub { $OPT_STR->($_[0]) || ref($_[0]) eq 'HASH' };
    my $types = $self->_table_arg($map, TYPES(), 'a hashref of table => {field => type, undef, or {class => type, format => code, generate => mode}}', $HASH_OF->($spec));
    for my $table (sort keys %$types) {
        my $fields = $types->{$table};
        $self->_check_fields($map, TYPES(), $table, sort keys %$fields);

        for my $name (keys %$fields) {
            my $field = $map->field($table, $name);
            my $given = ref($fields->{$name}) ? $fields->{$name} : {class => $fields->{$name}};
            my @bad   = sort grep { $_ ne 'class' && !$hints{$_} } keys %$given;
            croak "'types' gives the field '$name' of the table '$table' the unknown key(s): " . join(', ' => @bad) if @bad;

            for my $h (sort keys %hints) {
                delete $field->{$h};
                $field->{$h} = $hint->(TYPES(), $h, $given->{$h}) if exists $given->{$h};
            }
            next unless exists $given->{class};
            delete $field->{orm_type};
            $field->{orm_type} = $self->require_type($given->{class}, TYPES()) if defined $given->{class};
        }
    }

    my $options = $self->{+TYPE_OPTIONS} // {};
    croak "'type_options' must be a hashref of type => {format => code, generate => mode}" unless $HASH_OF->(sub { ref($_[0]) eq 'HASH' })->($options);

    my %by_type;
    for my $type (sort keys %$options) {
        my @bad = sort grep { !$hints{$_} } keys %{$options->{$type}};
        croak "'type_options' gives the type '$type' the unknown key(s): " . join(', ' => @bad) if @bad;
        my $class = $self->require_type($type, TYPE_OPTIONS());
        $by_type{$class}{$_} = $hint->(TYPE_OPTIONS(), $_, $options->{$type}->{$_}) for grep { exists $options->{$type}->{$_} } sort keys %hints;
    }

    for my $table (sort keys %{$map->tables}) {
        my $fields = $map->table($table)->{fields};
        for my $name (sort keys %$fields) {
            my $field = $fields->{$name};
            for my $h (sort keys %hints) {
                my $value = $by_type{$field->{orm_type} // ''}{$h};
                $field->{$h} //= $value if defined $value;
                next unless defined($field->{$h}) && !$field->{orm_type};
                croak "The field '$name' of the table '$table' has a $h but no type; a $h applies only to a typed field";
            }
        }
    }
}

=pod

=over 4

=item $orm->_apply_fks($map)

Applies C<fks>: adds each link to the table's foreign keys, through C<_add_fk>.

=back

=cut

sub _apply_fks {
    my $self = shift;
    my ($map) = @_;

    my $links = sub {
        ref($_[0]) eq 'ARRAY' && !grep { !$LINK->($_) } @{$_[0]};
    };
    my $fks = $self->_table_arg($map, FKS(), 'a hashref of table => {table => [{field => field}]}', $HASH_OF->($links));

    for my $table (sort keys %$fks) {
        for my $other (sort keys %{$fks->{$table}}) {
            croak "'fks' names the table '$other', which is not in the database map" unless $map->table($other);

            for my $link (@{$fks->{$table}->{$other}}) {
                $self->_check_fields($map, FKS(), $table, sort keys %$link);
                $self->_check_fields($map, FKS(), $other, sort values %$link);
                $self->_add_fk($map, $table, $other, $link);
            }
        }
    }
}

=pod

=over 4

=item $orm->_apply_pks($map)

Applies C<pks>: sets the primary key of each named view, or of a table the
database reports no primary key for. Croaks for a table that has one and for a
field the table or view lacks.

=back

=cut

sub _apply_pks {
    my $self  = shift;
    my ($map) = @_;
    my $pks   = $self->_table_arg($map, PKS(), 'a hashref of table or view => [fields]', $STR_LIST);
    for my $name (sort keys %$pks) {
        my $record = $map->table($name);
        croak "'pks' gives '$name' no fields" unless @{$pks->{$name}};
        croak "'pks' names the table '$name', which has a primary key (" . join(', ' => @{$record->{pk}}) . "), so 'pk' cannot declare one"
            if !$record->{view} && $record->{pk} && @{$record->{pk}};
        $self->_check_fields($map, PKS(), $name, @{$pks->{$name}});
        $map->table($name)->{pk} = [@{$pks->{$name}}];
    }
}

=pod

=over 4

=item $orm->_apply_default_fields($map)

Applies C<omit> and C<default_fields>, setting each named table's default
fields, with the croaks C<new> lists, then C<auto_omit> on the other tables.

=back

=cut

sub _apply_default_fields {
    my $self = shift;
    my ($map) = @_;

    my $omit   = $self->_table_arg($map, OMIT(),           'a hashref of table => [fields]', $STR_LIST);
    my $fields = $self->_table_arg($map, DEFAULT_FIELDS(), 'a hashref of table => [fields]', $STR_LIST);

    my @both = sort grep { exists $fields->{$_} } keys %$omit;
    croak "'omit' and 'default_fields' both name the table(s): " . join(', ' => @both) if @both;

    for my $table (sort keys %$omit) {
        $self->_check_fields($map, OMIT(), $table, @{$omit->{$table}});

        my %omit = map  { $_ => 1 } @{$omit->{$table}};
        my @pk   = grep { $omit{$_} } @{$map->pk($table) // []};
        croak "'omit' names primary key field(s) of the table '$table': " . join(', ' => @pk) if @pk;

        $self->_set_default_fields($map, OMIT(), $table, grep { !$omit{$_} } keys %{$map->table($table)->{fields}});
    }

    for my $table (sort keys %$fields) {
        $self->_check_fields($map, DEFAULT_FIELDS(), $table, @{$fields->{$table}});
        $self->_set_default_fields($map, DEFAULT_FIELDS(), $table, @{$fields->{$table}}, @{$map->pk($table) // []});
    }

    my $auto    = $self->{+AUTO_OMIT} or return;
    my @classes = map { $self->require_type($_, 'auto_omit') } @{$auto->{types} // []};
    my $dialect = $self->{+CONNECTION}->dialect;
    my %db      = map { (($dialect->_base_type($_))[0] => 1) } @{$auto->{db_types} // []};

    for my $table (sort grep { !exists($omit->{$_}) && !exists($fields->{$_}) } keys %{$map->tables}) {
        my $t = $map->table($table);
        next if $t->{default_fields};     # a given db_map's own
        next unless @{$t->{pk} // []};    # a field left out could never be fetched for a row without a key

        my %key = map { $_ => 1 } @{$t->{pk}}, map { @$_ } @{$t->{unique} // []};
        for my $links (values %{$t->{fk} // {}}) {
            $key{$_} = 1 for map { keys %$_ } @$links;
        }

        my @out = grep {
            my $field = $t->{fields}->{$_};
            my $type  = $field->{orm_type};
            !$key{$_} && ($db{$field->{type} // ''} || ($type && grep { $type->isa($_) } @classes));
        } keys %{$t->{fields}};
        next unless @out;

        my %out = map { $_ => 1 } @out;
        $self->_set_default_fields($map, AUTO_OMIT(), $table, grep { !$out{$_} } keys %{$t->{fields}});
    }
}

=pod

=over 4

=item $orm->_apply_row_classes($map)

Applies C<row_classes>, then C<row_namespace> to each table left without a
row class (through C<_namespace_class>, and a class found there must do
L<DBIx::QuickORM::Role::Row>), then loads every row class the map
names and the ORM's C<row_class>, unless the class already has a C<new>.

=back

=cut

sub _apply_row_classes {
    my $self = shift;
    my ($map) = @_;

    my $classes = $self->_table_arg($map, ROW_CLASSES(), 'a hashref of table => class name or undef', $OPT_STR);
    $map->table($_)->{row_class} = $classes->{$_} for keys %$classes;

    if (defined(my $ns = $self->{+ROW_NAMESPACE})) {
        for my $name (grep { !exists $map->table($_)->{row_class} } sort keys %{$map->tables}) {
            my $class = $self->_namespace_class($ns, $name) or next;
            my $what  = "'row_namespace' gives the table '$name' the row class '$class', which";
            next unless $class->can('new') || $self->load_class($what, $class, 1);
            $class->DOES('DBIx::QuickORM::Role::Row') or croak "$what does not do DBIx::QuickORM::Role::Row";
            $map->table($name)->{row_class} = $class;
        }
    }

    $self->load_row_class($_) for grep { defined } $self->{+ROW_CLASS}, map { $_->{row_class} } values %{$map->tables};
}

=pod

=over 4

=item $class = $orm->_namespace_class($namespace, $table)

The table's row class under C<row_namespace>: the namespace and the part
C<row_class_name> gives for the table, or by default each C<_>-separated part
of the name with its first letter upper-cased, joined.

Undef when the part is undef. Warns and returns undef when the part is not an
identifier.

=back

=cut

my $DEFAULT_ROW_CLASS_NAME = sub {
    join '' => map { ucfirst } split /_/ => $_[0];
};

sub _namespace_class {
    my $self = shift;
    my ($ns, $table) = @_;
    my $part = ($self->{+ROW_CLASS_NAME} // $DEFAULT_ROW_CLASS_NAME)->($table);
    return undef unless defined $part;
    return "${ns}::$part" if $part =~ m/^[A-Za-z_]\w*\z/;
    carp "'row_namespace' skips the table '$table': '$part' is not a valid class name part";
    return undef;
}

=pod

=over 4

=item $orm->_apply_key_types($map)

Records each table's C<pk_types> (see L<DBIx::QuickORM::Map>) when a primary
key field has a type. Croaks when such a type has no
C<canonical_key_value>, and when a field whose type can generate values has
C<< generate => 'prefer_orm' >> on a column the database refuses values for.

=back

=cut

sub _apply_key_types {
    my $self = shift;
    my ($map) = @_;

    for my $name (keys %{$map->tables}) {
        my $table = $map->table($name);
        delete $table->{pk_types};
        my @types = map { $table->{fields}->{$_}->{orm_type} } @{$table->{pk} // []};
        next unless grep { defined } @types;

        for my $i (grep { defined $types[$_] } 0 .. $#types) {
            my $field = $table->{pk}->[$i];
            my $rec   = $table->{fields}->{$field};
            croak "The primary key field '$field' of the table '$name' has the type '$types[$i]', which has no canonical_key_value(); pass types => {'$name' => {'$field' => undef}} to key it by its plain value"
                unless $types[$i]->can('canonical_key_value');
            croak "The primary key field '$field' of the table '$name' has generate => 'prefer_orm', but the database refuses values for it (such as GENERATED ALWAYS AS IDENTITY); give it generate => 'prefer_db'"
                if ($rec->{generate} // '') eq 'prefer_orm' && $rec->{db_refuses_value} && $types[$i]->can('generate_key_value');
        }
        $table->{pk_types} = \@types;
    }
}

=pod

=over 4

=item $orm->_apply_passthrough($map)

Sets C<passthrough> on each typed field whose type's C<inflate_is_identity> is
true for that field, and removes it from every other field.

=back

=cut

sub _apply_passthrough {
    my $self = shift;
    my ($map) = @_;

    for my $table (values %{$map->tables}) {
        for my $field (values %{$table->{fields}}) {
            delete $field->{passthrough};
            my $type = $field->{orm_type} or next;
            $field->{passthrough} = 1 if $type->can('inflate_is_identity') && $type->inflate_is_identity($field);
        }
    }
}

=pod

=over 4

=item \%arg = $orm->_table_arg($map, $name, $want, \&check)

The named argument, or an empty hash when it was not given. Croaks unless it
is a hashref whose values pass C<check> (C<$want> describes the shape), or
when it names a table not in the map.

=back

=cut

sub _table_arg {
    my $self = shift;
    my ($map, $arg, $want, $check) = @_;

    return {} unless exists $self->{$arg};

    my $value = $self->{$arg};
    croak "'$arg' must be $want" unless $HASH_OF->($check)->($value);

    for my $table (sort keys %$value) {
        croak "'$arg' names the table '$table', which is not in the database map" unless $map->table($table);
    }

    return $value;
}

=pod

=over 4

=item $orm->_check_fields($map, $name, $table, @fields)

Croaks for the first field not in the table.

=back

=cut

sub _check_fields {
    my $self = shift;
    my ($map, $arg, $table, @fields) = @_;

    for my $field (@fields) {
        croak "'$arg' names the field '$field' of the table '$table', which is not in the database map" unless $map->field($table, $field);
    }
}

=pod

=over 4

=item $class = $orm->_lookup_class($name)

The full class name for the C<lookup> argument. The Connection loads it and
checks its role.

=item $class = $orm->_type_class($type)

The full class name for a type name.

=back

=cut

sub _lookup_class {
    my $self = shift;
    my ($name) = @_;

    return $name =~ m/^\+(.+)$/ ? $1 : "DBIx::QuickORM::LookupTable::$name";
}

sub _type_class {
    my $self = shift;
    my ($type) = @_;

    my $class = $type =~ m/^\+(.+)$/ ? $1 : "DBIx::QuickORM::Type::$type";
    croak "'$type' is not a valid type name" unless $class =~ m/^\w+(?:::\w+)*$/;

    return $class;
}

=pod

=over 4

=item $orm->_require_map_types($map)

Loads every type a given map names.

=back

=cut

sub _require_map_types {
    my $self = shift;
    my ($map) = @_;

    for my $table (values %{$map->tables}) {
        $self->require_type("+$_->{orm_type}", 'db_map') for grep { defined $_->{orm_type} } values %{$table->{fields}};
    }
}

=pod

=over 4

=item [$class, \%base_types, $has_matches] = $orm->_load_type($arg, $type)

Loads an autotype for C<_autotype>: its class, its C<base_types> as a set, and
whether it has C<matches>. Croaks naming the argument when the type cannot be
loaded, or has neither.

=back

=cut

sub _load_type {
    my $self = shift;
    my ($arg, $type) = @_;

    my $class = $self->require_type($type, $arg);

    my $matches = $class->can('matches') ? 1 : 0;
    croak "'$arg' names the type '$class', which has neither 'base_types' nor 'matches'" unless $matches || $class->can('base_types');

    my %base_types = map { $_ => 1 } $class->can('base_types') ? $class->base_types : ();
    return [$class, \%base_types, $matches];
}

=pod

=over 4

=item $orm->_add_fk($map, $table, $other, \%link)

Adds a foreign key from the table to the other one, unless the table already
has the same link. Croaks when it has a link on the same fields that points at
different fields of the other table.

=back

=cut

sub _add_fk {
    my $self = shift;
    my ($map, $table, $other, $link) = @_;

    my $ours  = join "\0" => sort keys %$link;
    my $known = $map->table($table)->{fk}->{$other} //= [];

    for my $have (@$known) {
        next   unless join("\0" => sort keys %$have) eq $ours;
        return unless grep { $have->{$_} ne $link->{$_} } keys %$link;
        croak "'fks' gives the table '$table' a foreign key to '$other' on (" . join(', ' => sort keys %$link) . ") that differs from the one it has";
    }

    push @$known => {%$link};
}

=pod

=over 4

=item $orm->_set_default_fields($map, $arg, $table, @fields)

Sets the table's default fields to C<@fields>, sorted and without duplicates.
Croaks naming the argument when C<@fields> is empty.

=back

=cut

sub _set_default_fields {
    my $self = shift;
    my ($map, $arg, $table, @fields) = @_;

    my %seen;
    @fields = sort grep { !$seen{$_}++ } @fields;
    croak "'$arg' leaves no fields to select from the table '$table'" unless @fields;

    $map->table($table)->{default_fields} = \@fields;
}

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
