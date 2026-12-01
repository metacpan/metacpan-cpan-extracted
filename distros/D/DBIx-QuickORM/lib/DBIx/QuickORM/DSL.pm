package DBIx::QuickORM::DSL;
use strict;
use warnings;

our $VERSION = '0.000033';

use Carp qw/croak/;
use Importer();
use Role::Tiny();
use Scalar::Util qw/refaddr/;

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::DSL - Blocks for defining an ORM as classes.

=head1 DESCRIPTION

Three blocks define an ORM as classes: C<orm> in the ORM class, C<table> in a
class that adjusts one table, and C<row> in a row class. They only collect
arguments for L<DBIx::QuickORM's C<new>|DBIx::QuickORM/"PUBLIC METHODS">. The
database stays the only schema, so a table block adjusts what the scan finds
and never declares columns. L<DBIx::QuickORM::ORM> turns what they collect
into those arguments.

A fourth, C<schema>, describes a table class's table for schema building
(L<DBIx::QuickORM::Manual::SchemaBuilding>): creating the database's tables
from code. It does not run when the class loads, and an ORM over a database
that exists never uses it.

C<use DBIx::QuickORM::DSL @tags> imports blocks with their keywords, through
L<Importer>. Each tag holds one block and its keywords, and the blocks
imported decide what the package is:

=over 4

=item C<:orm>: the ORM class.

=item C<:table>: a table class.

=item C<:row>: a row class.

=item C<:table> with C<:row>: a table class that is also that table's row class.

=item C<:view>: a view class, as C<:table> is for tables (with C<:row> too).

=item C<:schema>: with C<:table> or C<:view>, the table's or view's schema for schema building.

=item C<:temp>: the schema keywords for C<< $orm->temp_table >> callbacks, in a C<use> of its own (see L</":temp">).

=back

Any keyword can also be imported by name, such as C<enum> alone in a module
of enum definitions:

    use DBIx::QuickORM::DSL 'enum';

A tag only makes its block available. A package registers when the block
runs: a C<table> block records the table spec, and a C<row> block makes a
combined package its table's row class. A package that imports C<:row> but
never runs a C<row> block gets the default row class.

Importer's renaming works, so a keyword can take another name. A renamed
keyword is installed only under its new name:

    use DBIx::QuickORM::DSL ':table', type => {-as => 'col_type'};

The import croaks for an empty list, C<:orm> together with C<:table> or
C<:row>, C<:temp> with anything else, or a package that already has a sub of
a name it would install.

Keywords work only inside their block. Called anywhere else, they croak.

Each block runs when the module's code runs, once per package. When it
finishes it removes itself and its keywords from the package, under whatever
names they were imported, so none is left behind as a method.

C<no DBIx::QuickORM::DSL> (or C<no DBIx::QuickORM::DSL @tags>) removes the
names that still hold the DSL's own subs. It may come after the blocks: a
block compiled before it still calls its keywords.

Perl compiles named subs before any block runs, wherever they are in the file.
A sub named like a keyword (C<type>, C<name>) and compiled before that C<no>,
or with no C<no>, replaces the keyword, so its block croaks when it runs. To
have such a sub, rename the keyword (C<< type => {-as => 'my_type'} >>), move
the sub to another package, or put C<no DBIx::QuickORM::DSL> before it.

=head1 SYNOPSIS

The ORM class, in F<lib/My/ORM.pm>:

    package My::ORM;
    use DBIx::QuickORM::DSL ':orm';

    orm {
        row_class 'My::ORM::Row';
        override(omit => {posts => ['views']});
    };

    1;

A row class for every table, in F<lib/My/ORM/Row.pm>:

    package My::ORM::Row;
    use DBIx::QuickORM::DSL ':row';

    row {
        parent;
    };

    sub label { my $self = shift; $self->table . ' ' . $self->field('id') }

    1;

A table class that is also the table's row class, in F<lib/My/ORM/Users.pm>.
Modules directly under F<My/ORM/> are found and loaded:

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

A table class that removes the DSL's names with C<no>, so a row method can
take a keyword's name, in F<lib/My/ORM/Posts.pm>:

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

Using it:

    use My::ORM;

    my $orm = My::ORM->new(
        credentials => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
    );

    my $bob  = $orm->insert(users => {name => 'Bob'});
    my $name = $bob->display_name;    # a method from My::ORM::Users

    my $post = $orm->insert(
        posts => {
            user_id => $bob->field('id'),
            title   => 'Hi',
        },
    );

    my $what = $post->label;    # a method from My::ORM::Row
    my $hi   = $post->name;     # a method from My::ORM::Posts

=head2 Schema building, if you want it

C<:schema> is optional. It describes tables, views, and what goes around
them, only to generate the SQL that creates them (C<CREATE TABLE> and the
like) for a new database. It is never the ORM's source of truth: the ORM
still reads every table from the database, and an ORM over an existing
database ignores these definitions. See
L<DBIx::QuickORM::Manual::SchemaBuilding>.

The ORM class may define enums for its tables, in F<lib/My/Shop.pm>:

    package My::Shop;
    use DBIx::QuickORM::DSL qw/:orm enum/;

    enum status => [qw/open shipped/];

    orm { };

    1;

A table class describes its table, in F<lib/My/Shop/Orders.pm>:

    package My::Shop::Orders;
    use DBIx::QuickORM::DSL qw/:table :schema/;

    table { name 'orders' };

    schema {
        column 'id'     => sub { db_type 'integer'; primary_key; identity };
        column 'status' => sub { enum 'status'; not_null; default 'open' };
        column 'total'  => {db_type => 'numeric(10,2)', check => \'total >= 0'};
    };

    1;

A view class, with C<:view> in place of C<:table>, can build its query from
a handle, in F<lib/My/Shop/OpenOrders.pm>:

    package My::Shop::OpenOrders;
    use DBIx::QuickORM::DSL qw/:view :schema/;

    view { name 'open_orders'; pk 'id' };

    schema {
        view_sql any => sub { $_[0]->handle('orders')->where({status => 'open'}) }, depends => ['orders'];
    };

    1;

Getting the SQL, or creating the schema on a new database before the usual
scan:

    my $sql = My::Shop->build_sql(dialect => 'postgresql', pretty => 1);    # or qorm-generate-sql --pretty --dialect postgresql My::Shop
    my $orm = My::Shop->new(credentials => {dsn => $dsn, user => $user, pass => $pass}, deploy => 1);

=cut

my @COLUMNS  = qw/column db_type type not_null primary_key identity unique default check collate generated references indexed enum foreign_key add_index/;
my %KEYWORDS = (
    orm    => [qw/row_class autotype append_autotype auto_omit retain_cache tables override schema setting extension schema_sql/],
    table  => [qw/name omit default_fields type fk pk row_class elective/],
    view   => [qw/name omit default_fields type fk pk row_class elective/],
    row    => [qw/with_role parent/],
    schema => [qw/schema_sql view_sql/, @COLUMNS],
);
my @TEMP = (@COLUMNS, qw/fill row_class/);    # the :temp tag, which has no block

my %ORM_SPECS;                                # package => what its orm block collected
my %TABLE_SPECS;                              # package => what its table block collected
my %IMPORTED;                                 # package => {block => 1} for every block it imported
my %RAN;                                      # package => {block => 1} for every block that ran
my %GLOBS;                                    # package => {keyword => {name => \*glob}} for every name the DSL installed
my %ORM_SCHEMAS;                              # package => {code => $sub} from the schema block inside its orm block, and {spec => ...} once run
my %SCHEMA_SPECS;                             # package => {code => $sub} from its schema block, or {raw => [{sql => {...}, depends => [...]}, ...]} from schema_sql
my %ENUMS;                                    # namespace => {name => {name, values, at, package}}
my @PENDING;                                  # enum definitions whose namespace was not found yet
our $BUILDING;                                # {block, package, spec} while a block runs, {block, package, builder} for a schema block or temp_table callback, with {column} in a column

our %EXPORT_TAGS = ((map { ($_ => [$_, @{$KEYWORDS{$_}}]) } keys %KEYWORDS), temp => [@TEMP]);
our @EXPORT_OK   = do {
    my %seen;
    grep { !$seen{$_}++ } map { @$_ } values %EXPORT_TAGS;
};

my %OURS;                                     # keyword => our sub
my %NAME_OF;                                  # refaddr of our sub => keyword

=pod

=head1 EXPORTS

Nothing is exported by default. Each tag brings its block and the block's
keywords. A keyword croaks outside a block that takes it.

=head2 :orm

=over 4

=item orm { ... }

Defines the ORM class: makes the package a subclass of
L<DBIx::QuickORM::ORM>, whose C<new> uses what the block collected.

=item row_class $class_or_undef

=item autotype @types

=item append_autotype @types

=item retain_cache $bool

The L<DBIx::QuickORM's C<new>|DBIx::QuickORM/"PUBLIC METHODS"> arguments of
the same names:

    orm {
        row_class 'My::ORM::Row';    # every table's rows
        autotype 'JSON';             # only JSON: users.created stays a string
        retain_cache 1;
    };

C<autotype> with no types turns autotyping off:

    orm { autotype };    # no automatic types: only those given (a table class's type, or types)

C<append_autotype> adds types after the C<autotype> list, or after the
default one:

    orm {
        append_autotype '+My::Type::Email';    # UUID, JSON, DateTime, then this
    };

L<DBIx::QuickORM::Role::Type> shows a type such as C<My::Type::Email>.

=item auto_omit types => \@types, db_types => \@db_types

The C<auto_omit> argument of L<DBIx::QuickORM's C<new>|DBIx::QuickORM/"PUBLIC METHODS">,
given as a list:

    orm {
        auto_omit
            types    => ['DateTime'],    # users.created, by its ORM type
            db_types => ['json'];        # users.prefs, by its database type
    };

Both are left out of default selects, and fetched when a row reads them.

A table class's bare C<omit;> selects every field again (see L</omit @fields>).

=item tables $namespace

=item tables \@classes

Where the table classes are, instead of the classes directly under the ORM
class's own namespace:

    orm { tables 'My::ORM' };    # the classes directly under My::ORM

Or a list of classes:

    orm { tables ['My::ORM::Users'] };    # this class only: posts keeps the defaults

A listed class is loaded unless its C<table> block has run, so it may be
defined in the same file.

=back

=cut

sub orm(&) { _run(orm => scalar(caller), @_) }

sub row_class {
    if ($BUILDING && $BUILDING->{block} eq 'temp' && !$BUILDING->{column}) {
        croak "'row_class' takes one class name or undef" unless @_ == 1;
        $BUILDING->{builder}->row_class(@_);
        return;
    }
    _building('row_class')->{spec}->{row_class} = $_[0];
}
sub autotype        { _building('autotype')->{spec}->{autotype}               = [@_] }
sub append_autotype { _building('append_autotype')->{spec}->{append_autotype} = [@_] }
sub auto_omit       { _building('auto_omit')->{spec}->{auto_omit}             = {@_} }
sub retain_cache    { _building('retain_cache')->{spec}->{retain_cache}       = $_[0] }
sub tables          { _building('tables')->{spec}->{tables}                   = $_[0] }

=pod

=over 4

=item override(%args)

Any other L<DBIx::QuickORM's C<new>|DBIx::QuickORM/"PUBLIC METHODS">
arguments. They beat the keywords above, and several calls add up:

    orm {
        retain_cache 1;
        override(retain_cache => 0);                       # beats the keyword
        override(types => {users => {prefs => undef}});    # another argument: both calls apply
    };

The arguments of all calls are gathered into one set. A later call's
argument replaces an earlier call's argument of the same name whole: two
calls giving C<types> do not merge.

The connection arguments (C<dbh>, C<connect>, C<credentials>) croak.

=back

=cut

sub override {
    my %args = @_;

    my @conn = sort grep { exists $args{$_} } qw/dbh connect credentials/;
    croak "override() cannot take the connection argument(s): " . join(', ' => @conn) if @conn;

    my $spec = _building('override')->{spec};
    $spec->{override} = {%{$spec->{override} // {}}, %args};
}

=pod

=head2 :orm, the schema block

=over 4

=item schema { my $builder = shift; ... }

Inside an C<orm> block, what schema building creates before and after the
tables (see L<DBIx::QuickORM::Manual::SchemaBuilding>). Like a table's
C<schema> block, it runs only when schema building needs it, once. Its
keywords are the methods of L<DBIx::QuickORM::SchemaBuilder::ORM> of the same
name, and the block also gets the builder. In F<lib/My/App.pm>:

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

With its table class, in F<lib/My/App/Users.pm>:

    package My::App::Users;
    use DBIx::QuickORM::DSL qw/:table :schema/;

    table { name 'users' };

    schema {
        column 'id'    => sub { db_type 'integer'; primary_key; identity };
        column 'email' => sub { db_type 'citext'; unique };    # the extension's type
    };

    1;

=item setting $name => $value

=item extension $name

=item schema_sql dialect => $sql, ..., after => 1

SQL of your own, keyed by dialect as below. A dialect without an entry skips
it. The same keyword as a table class's C<schema_sql>: inside this block it
means this.

=back

Enums are defined outside any block, with C<enum> (see L</enum>), and the
named enums the tables use come right after the extensions.

=head2 Per-dialect SQL

C<schema_sql> and C<view_sql> take C<< dialect => $sql >> pairs, keyed
C<postgresql>, C<mysql>, C<mariadb>, C<sqlite>, C<duckdb>, C<any_mysql>
(MySQL and MariaDB), or C<any> (every database). The exact dialect wins, then
C<any_mysql>, then C<any>. An undef value means "not on this database".
Options may sit among the pairs.

=head2 :table

=over 4

=item table { ... }

Adjusts one table. Croaks without C<name>, or with both C<omit> and
C<default_fields>.

In a package whose C<row> block has run (before or after this block), the
table's row class is that package. Importing C<:row> alone does not make it
one.

=item name $table

The table, as the database names it. Required: package names never decide
anything.

=item omit @fields

=item default_fields @fields

The table's entry in the L<DBIx::QuickORM's C<new>|DBIx::QuickORM/"PUBLIC METHODS">
argument of the same name. Several calls add up:

    table {
        name 'posts';
        default_fields qw/title/;    # and the primary key: id, title
    };

A bare C<omit;> selects every field, in place of what C<auto_omit> would
leave out:

    table {
        name 'users';
        omit;    # every field, prefs too
    };

=item row_class $class_or_undef

The table's entry in C<row_classes>. Undef gives hashrefs:

    table {
        name 'posts';
        row_class undef;    # posts come back as hashrefs
    };

In a package that also runs a C<row> block it may only name that package.
Otherwise that block croaks.

=back

=cut

sub table(&) { _run(table => scalar(caller), @_) }

sub name           { _building('name')->{spec}->{name} = $_[0] }
sub omit           { push @{_building('omit')->{spec}->{omit}}                     => @_ }
sub default_fields { push @{_building('default_fields')->{spec}->{default_fields}} => @_ }

=pod

=over 4

=item type $field => $type_or_undef

=item type $field => {class => $type_or_undef, format => \&code, generate => $mode}

The field's entry in C<types>: a type name (C<JSON>, or C<+My::Type> for a
full class name), undef to remove the field's type, or the hashref form with
field hints (see L<DBIx::QuickORM::Role::Type/Field hints>):

    table {
        name 'tokens';    # token CHAR(36): a legacy table of upper case UUIDs
        type token => {
            class  => 'UUID',
            format => sub { uc $_[0] },    # gets the text written, returns what is sent: 0190A6E8-...
        };
    };

=back

=cut

sub type {
    return _column_one(type => @_) if $BUILDING && $BUILDING->{column};
    my ($field, $type) = @_;
    croak "'type' can only be used inside a 'table' or 'view' block, or a column" unless $BUILDING && ($BUILDING->{block} eq 'table' || $BUILDING->{block} eq 'view');
    _building('type')->{spec}->{types}->{$field} = $type;
}

=pod

=over 4

=item fk $other_table => {$our_field => $their_field}

A foreign key to add, as in C<fks>. Several may name one table. A view has
no keys in the database, so its class (see L</":view">) declares them for
C<follow_fk> and joins:

    # CREATE VIEW popular_posts AS SELECT * FROM posts WHERE views > 100
    view {
        name 'popular_posts';
        pk 'id';
        fk users => {user_id => 'id'};
    };

=back

=cut

sub fk {
    my ($other, $link) = @_;
    push @{_building('fk')->{spec}->{fks}->{$other}} => $link;
}

=pod

=over 4

=item pk @fields

The entry in C<pks>: the primary key of a view, or of a table the database
reports none for. See C<pks> in L<DBIx::QuickORM/"PUBLIC METHODS">.

    table {
        name 'post_tags';     # no primary key in the database
        pk qw/post_id tag/;
    };

=back

=cut

sub pk { _building('pk')->{spec}->{pks} = [@_] }

=pod

=over 4

=item elective

The table may be missing from the database: C<new> leaves it out instead of
croaking, with what this class says about it. A handle on it then croaks,
saying it is elective and absent.

    table {
        name 'audit';
        elective;    # new works without an audit table
    };

Needed for a C<schema_sql> or C<view_sql> entry of undef, which builds
without the table on that database (see C<schema_sql> under L</":schema">).

=back

=cut

sub elective { _building('elective')->{spec}->{elective} = 1; return }

=pod

=head2 :view

=over 4

=item view { ... }

Adjusts one view, as C<table> adjusts a table, with the same keywords (C<pk>
being the one a view most often needs). It says the class names a view:
C<new> croaks when the database object is a table. A C<:schema> view class
gives its query with C<view_sql>. C<:view> and C<:table> never share a
package. It combines with C<:row> and C<:schema> as C<:table> does.

=back

=cut

sub view(&) { _run(view => scalar(caller), @_) }

=pod

=head2 :row

=over 4

=item row { ... }

Sets up the package as a row class. Its keywords act on the package at once.
In a package with a C<table> block, it makes the package that table's row
class.

=back

=cut

sub row(&) { _run(row => scalar(caller), @_) }

=pod

=over 4

=item with_role

=item with_role $role

Applies the role, L<DBIx::QuickORM::Role::Row> unless given. A row class
that is no L<DBIx::QuickORM::Row> takes the row logic this way:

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

=back

=cut

sub with_role {
    my ($role) = @_;
    Role::Tiny->apply_roles_to_package(_building('with_role')->{package}, $role // 'DBIx::QuickORM::Role::Row');
}

=pod

=over 4

=item parent

=item parent $class

Loads the class and adds it to the package's C<@ISA>, as C<use parent> does:
L<DBIx::QuickORM::Row> unless given. A class already in C<@ISA> is not added
again. The class may be another row class built with this DSL.

A class that already has a C<new> method is not loaded, so it may be defined
in the same file, with no F<.pm> of its own.

=back

=cut

sub parent {
    my ($class) = @_;
    $class //= 'DBIx::QuickORM::Row';

    my $package = _building('parent')->{package};
    {
        local $BUILDING;    # the class may run its own blocks as it loads
        require DBIx::QuickORM;
        DBIx::QuickORM->load_class("parent names the class '$class', which", $class) unless $class->can('new');
    }

    no strict 'refs';
    my $isa = \@{"$package\::ISA"};
    push @$isa => $class unless grep { $_ eq $class } @$isa;
}

=pod

=head2 :schema

=over 4

=item schema { my $builder = shift; ... }

The table's schema, for schema building, through the keywords below (or the
L<DBIx::QuickORM::SchemaBuilder::Table> builder the block gets). The block
does not run when the class loads: its code is kept, and runs only when
schema building needs it, once. The package needs a C<table> block naming
the table.

The keywords and the builder's methods mix:

    schema {
        my $builder = shift;
        $builder->add_column('id', {db_type => 'integer', primary_key => 1});
        column 'name' => {db_type => 'text'};
    };

=item schema_sql dialect => $sql, ..., depends => \@tables

At a table class's top level, the table as the SQL that creates it, per
dialect (see L</"Per-dialect SQL">):

    package My::ORM::Audit;
    use DBIx::QuickORM::DSL qw/:table :schema/;

    table { name 'audit'; elective };

    schema_sql
        postgresql => 'CREATE TABLE audit (id bigserial PRIMARY KEY, user_id integer REFERENCES users (id))',
        depends    => ['users'];
    schema_sql
        any_mysql => 'CREATE TABLE audit (id bigint AUTO_INCREMENT PRIMARY KEY, user_id integer)';
    schema_sql any => undef;    # no audit table elsewhere

A dialect without an entry croaks when the schema is built there, and an
undef entry builds without the table, so the table must be C<elective>.

C<depends> names the tables it references, created first, for this call's
dialects: several calls may give dialects their own. A dialect in two calls
croaks, and so does C<schema_sql> with a C<schema> block.

=item view_sql dialect => $query, ..., depends => \@names, columns => \%types

Inside the C<schema> block of a view class (a C<view> block, see
L</":view">), the view's query, per dialect, with the same rules as
C<schema_sql>. A query is SQL, or a code reference that gets an offline ORM
and returns a handle:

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

C<columns> gives the column type of each computed column a handle selects,
which no table field gives (see L<DBIx::QuickORM::SchemaBuilder::View>).
Views come after every table. The block describes no table, and croaks in a
C<table> class. What a scan cannot tell about a view, such as its C<pk>,
belongs in its C<view> block.

=back

=head3 Columns

=over 4

=item column $name => sub { ... }

=item column $name => {%options}

=item column $name => \$sql

A column. The block uses the column keywords below. The hashref gives the
same as keys, a keyword that takes no arguments taking a true value, and
C<references> its arguments as an arrayref:

    column 'id'    => sub { db_type 'integer'; primary_key; identity };
    column 'email' => {db_type => 'citext', not_null => 1, unique => 1};
    column 'org'   => {db_type => 'integer', references => ['orgs', 'id', {on_delete => 'cascade'}]};
    column 'note'  => \'text COLLATE "C" NOT NULL';

SQL is everything after the column's name, written as given.

=item db_type $type

=item db_type {postgresql => $type, any_mysql => $type, any => $type, ...}

The column's type as the database spells it, or one per database:

    column 'title' => sub {
        db_type {
            any_mysql => 'varchar(200)',    # MySQL and MariaDB
            any       => 'text',            # PostgreSQL and the others
        };
    };

=item type $type

A type class (C<JSON>, C<UUID>, or C<+My::Type>) whose C<db_type_for> gives
the column type when there is no C<db_type>
(L<DBIx::QuickORM::Role::Type/db_type_for>):

    column 'prefs' => sub { type 'JSON' };    # jsonb on PostgreSQL 9.4 and later

In a table's C<schema> block that is all it does: the field's type in the
ORM comes from the scan's autotyping, or from C<type> in the C<table> block.
In a C<temp_table> callback it also sets the field's type.

=item not_null

=item primary_key

=item identity

=item unique

=item indexed

=item indexed {postgresql => \%options, sqlite => undef, ...}

The column is C<NOT NULL>, part of the primary key, numbered by the database,
unique, or indexed (per dialect with the hash):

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

=item default $value | \$sql | sql(...)

=item check \$sql | sql(...)

=item generated \$sql | sql(...)

=item collate $name | {postgresql => $name, ...}

The column's default, check, generating expression, and collation. A plain
default is a value, and a reference to SQL or an C<sql()> marker
(L<DBIx::QuickORM::Value>) is an SQL expression:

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

=item references $table

=item references $table, $column

=item references $table, $column, {on_delete => $action, on_update => $action}

=item references $table, {on_delete => $action}

A foreign key to the other table's column, the column of the same name when
not given:

    table { name 'profiles' };

    schema {
        # users.id, since the column is named id too
        column 'id'        => sub { db_type 'integer'; primary_key; references 'users', {on_delete => 'cascade'} };
        column 'mentor_id' => sub { db_type 'integer'; references 'users', 'id', {on_delete => 'set null'} };
        column 'pinned'    => sub { db_type 'integer'; references 'posts', 'id' };
    };

=item enum $name

=item enum $namespace, $name

=item enum \@values

The column holds one of an enum's values: one defined for the ORM class
being built, one defined for the namespace given, or a one-off enum for this
column alone. See L</enum> below.

    column 'status'   => sub { enum 'status' };             # defined for the ORM class
    column 'mood'     => sub { enum 'My::ORM', 'mood' };    # defined for My::ORM
    column 'priority' => sub { enum [qw/low high/] };       # this column's own

=back

The options are those of L<DBIx::QuickORM::SchemaBuilder::Table>'s
C<add_column>, which describes each.

=head3 Table constraints

Each takes what it applies to, then an optional hashref of options.

=over 4

=item primary_key $column | \@columns

=item unique $column | \@columns => {name => $name}

=item check \$sql => {name => $name}

=item foreign_key $column | \@columns => {table => $table, columns => $theirs, name => $name, on_delete => $action, on_update => $action}

=item add_index $column | \@columns => {name => $name, unique => $bool, using => $type, dialect => \%by_dialect}

The table's primary key, a unique constraint, a check, a foreign key (to the
other table's columns of the same names without C<columns>), and an index:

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

C<primary_key>, C<unique>, and C<check> mean the column's own inside a
column. The builder's C<add_index>, C<add_unique>, C<add_check>,
C<add_foreign_key>, and C<primary_key> describe the options.

=back

=head3 enum

=over 4

=item enum $name => \@values

=item enum $namespace, $name => \@values

Outside any block, defines an enum for an ORM class: the namespace given, or
else the nearest package in the module's own name that is an ORM class
(C<My::ORM::Users> finds C<My::ORM>), loaded when it is not yet. Columns of
that ORM's tables use it by name. Defining one again with the same values is
fine, with other values it croaks. With no ORM class found yet, the
definition waits until an ORM builds, and croaks then if none was found.

    package My::ORM::Enums;
    use DBIx::QuickORM::DSL 'enum';

    enum mood   => [qw/happy sad/];
    enum status => [qw/open closed/];

    1;

With a namespace, it is for that ORM class, wherever the module is:

    enum 'My::Shop', size => [qw/small large/];

=back

=cut

sub schema(&) {
    my ($code) = @_;
    my $package = caller;
    if ($BUILDING && $BUILDING->{block} eq 'orm') {
        croak "The orm block in $package gives 'schema' twice" if $ORM_SCHEMAS{$package};
        $ORM_SCHEMAS{$package} = {code => $code};
        return;
    }
    _claim_schema(schema => $package);
    $SCHEMA_SPECS{$package} = {code => $code};
    return;
}

sub schema_sql {
    my @args = @_;
    if ($BUILDING && $BUILDING->{block} eq 'orm_schema') {
        $BUILDING->{builder}->schema_sql(@args);
        return;
    }
    my $package = caller;
    croak "'schema_sql' can only be used at the top level of a table class, or inside the 'schema' block of an 'orm' block" if $BUILDING;

    require DBIx::QuickORM::Dialect;
    my ($sql, $opts) = DBIx::QuickORM::Dialect->dialect_pairs("'schema_sql'", \@args, options => ['depends']);
    croak "'schema_sql' takes 'depends' as an arrayref of table names" if exists($opts->{depends}) && ref($opts->{depends}) ne 'ARRAY';

    my $schema = $SCHEMA_SPECS{$package};
    croak "$package defines its table with a 'schema' block, so it takes no 'schema_sql'" if $schema && $schema->{code};
    unless ($schema) {
        _claim_schema(schema_sql => $package);
        $schema = $SCHEMA_SPECS{$package} = {raw => []};
    }
    for my $key (sort keys %$sql) {
        croak "$package gives '$key' in two 'schema_sql' calls" if grep { exists $_->{sql}->{$key} } @{$schema->{raw}};
    }
    push @{$schema->{raw}} => {sql => $sql, depends => [@{$opts->{depends} // []}]};
    return;
}

# The keywords of the schema block inside an orm block, which runs as a block of its own.
sub _orm_schema_building {
    my ($keyword) = @_;
    return $BUILDING->{builder} if $BUILDING && $BUILDING->{block} eq 'orm_schema';
    croak "'$keyword' can only be used inside the 'schema' block of an 'orm' block";
}

sub setting   { _orm_schema_building('setting')->setting(@_);     return }
sub extension { _orm_schema_building('extension')->extension(@_); return }

sub view_sql {
    my $building = _building('view_sql');
    require DBIx::QuickORM::SchemaBuilder::View;
    ($building->{view} //= DBIx::QuickORM::SchemaBuilder::View->new(name => $building->{builder}->name))->add_sql(@_);
    return;
}

sub column {
    my ($name, $how) = @_;
    my $building = _table_building('column');
    croak "'column' cannot be used inside another column" if $building->{column};
    croak "'column' takes a name, then a block, a hashref of options, or SQL" unless @_ == 1 || @_ == 2;
    my $opts = $how;
    if (ref($how) eq 'CODE') {
        $opts = {};
        local $building->{column} = {name => $name, opts => $opts};
        $how->();
    }
    $building->{builder}->add_column($name, defined($opts) ? ($opts) : ());
    return;
}

sub db_type   { _column_one(db_type => @_) }
sub not_null  { _column_flag(not_null => @_) }
sub identity  { _column_flag(identity => @_) }
sub default   { _column_one(default   => @_) }
sub generated { _column_one(generated => @_) }
sub collate   { _column_one(collate   => @_) }

sub indexed {
    croak "'indexed' takes nothing, or a hashref of dialect => index options" if @_ > 1;
    _set_column(indexed => @_ ? $_[0] : 1);
}

sub references {
    croak "'references' takes a table, then optionally its column and a hashref of 'on_delete' and 'on_update'" unless @_ >= 1 && @_ <= 3;
    _set_column(references => [@_]);
}

sub primary_key {
    return _column_flag(primary_key => @_) if $BUILDING && $BUILDING->{column};
    _table_building('primary_key')->{builder}->primary_key(@_);
    return;
}

sub unique {
    return _column_flag(unique => @_) if $BUILDING && $BUILDING->{column};
    _table_building('unique')->{builder}->add_unique(@_);
    return;
}

sub check {
    return _column_one(check => @_) if $BUILDING && $BUILDING->{column};
    _table_building('check')->{builder}->add_check(@_);
    return;
}

sub foreign_key {
    croak "Inside a column, give its foreign key with 'references'" if $BUILDING && $BUILDING->{column};
    _table_building('foreign_key')->{builder}->add_foreign_key(@_);
    return;
}

sub add_index {
    croak "Inside a column, index it with 'indexed'" if $BUILDING && $BUILDING->{column};
    _table_building('add_index')->{builder}->add_index(@_);
    return;
}

sub enum {
    my @args = @_;
    if ($BUILDING && $BUILDING->{column}) {
        croak "Define enums outside any block: enum NAME => \\\@values, then use one with enum NAME" if ref($args[-1]) eq 'ARRAY' && @args > 1;
        return _set_column(enum => $args[0])                                  if @args == 1 && defined($args[0]);
        return _set_column(enum => {namespace => $args[0], name => $args[1]}) if @args == 2 && !grep { !defined($_) || ref($_) } @args;
        croak "'enum' in a column takes an enum's name, a namespace and a name, or an arrayref of values";
    }
    croak "'enum' can only be used inside a column, or outside any block to define an enum" if $BUILDING;
    _define_enum([caller], @args);
    return;
}

=pod

=head2 :temp

=over 4

=item use DBIx::QuickORM::DSL ':temp'

The column keywords, the table constraints, C<enum>, C<fill>, and
C<row_class>, for the callback of C<< $orm->temp_table(sub { ... }) >>. They
act on the builder being built, which the callback still gets:

    use DBIx::QuickORM::DSL ':temp';

    my $titles = $orm->temp_table(sub {
        column 'id'    => sub { db_type 'integer'; primary_key; references 'posts', 'id' };
        column 'title' => {db_type => 'text', not_null => 1};
        add_index 'title';
        $orm->handle('posts')->fields(['id', 'title']);
    });

    no DBIx::QuickORM::DSL;

When the callback returns a handle or C<\[$select_sql, @binds]>, the table is
filled from it, as C<fill> does. Anything else it returns is ignored. With
C<fill> too, both must be the same.

The keywords stay in the package, since the callbacks call them whenever
they run. Put C<no DBIx::QuickORM::DSL> after the last use, so they do not
remain as methods: calls compiled before it still work.

C<:temp> goes in a C<use> of its own. It first removes every DSL name in the
package, so in a package with blocks too, import the block tags and write the
blocks first, then C<use DBIx::QuickORM::DSL ':temp'>:

    package My::App::Reports;
    use DBIx::QuickORM::DSL qw/:table :schema/;

    table  { name 'reports' };
    schema { column 'id' => sub { db_type 'integer'; primary_key } };

    use DBIx::QuickORM::DSL ':temp';

    sub ranked {
        my ($self, $orm) = @_;
        return $orm->temp_table(sub { column 'rank' => {db_type => 'integer'} });
    }

    no DBIx::QuickORM::DSL;

=item fill $handle

=item fill \[$select_sql, @binds]

=item row_class $class_or_undef

The builder's C<fill> and C<row_class>. A handle fills the columns by name,
whatever their order:

    my $copy = $orm->temp_table(sub {
        column 'title' => {db_type => 'text'};
        column 'id'    => {db_type => 'integer'};
        fill $orm->handle('posts')->fields(['id', 'title']);
    });

A C<SELECT> fills them by position. The arrayref holds the SQL first, then
its binds:

    my $popular = $orm->temp_table(sub {
        column 'post_id' => {db_type => 'integer'};    # gets the posts' id
        column 'title'   => {db_type => 'text'};
        fill \['SELECT id, title FROM posts WHERE views > ?', 100];
        row_class undef;    # rows come back as hashrefs
    });

=back

=cut

sub fill {
    my $building = _table_building('fill');
    croak "'fill' can only be used in a temp_table() callback" unless $building->{block} eq 'temp' && !$building->{column};
    $building->{builder}->fill(@_);
    return;
}

%OURS    = map { $_ => \&{$_} } @EXPORT_OK;
%NAME_OF = map { (refaddr($OURS{$_}) => $_) } keys %OURS;

=pod

=head1 PUBLIC METHODS

=over 4

=item $spec = DBIx::QuickORM::DSL->orm_spec($package)

=item $spec = DBIx::QuickORM::DSL->table_spec($package)

What the package's C<orm> or C<table> block collected, or undef when it has
none. It is the registry's own hash, so do not change it. These methods load
nothing: load the class first.

    require My::ORM::Users;

    my $spec = DBIx::QuickORM::DSL->table_spec('My::ORM::Users');
    my $name = $spec->{name};     # 'users'
    my $omit = $spec->{omit};     # ['prefs']

=back

=cut

sub orm_spec   { $ORM_SPECS{$_[1]} }
sub table_spec { $TABLE_SPECS{$_[1]} }

=pod

=over 4

=item \%spec = DBIx::QuickORM::DSL->orm_schema($package)

What the C<schema> block inside the package's C<orm> block describes, as
L<DBIx::QuickORM::SchemaBuilder::ORM>'s C<spec>, or undef without one. The
block runs on the first call, and its spec is kept.

    my $spec = DBIx::QuickORM::DSL->orm_schema('My::App');
    my $exts = $spec->{extensions};    # ['citext']

=item \%schema = DBIx::QuickORM::DSL->table_schema($package)

The schema a table class defines, for schema building, or undef when it
defines none. Its shape depends on how the class defines it:

=over 4

=item C<< {name => $table, spec => \%spec} >>

A C<schema> block with columns:
L<DBIx::QuickORM::SchemaBuilder::Table>'s C<spec>. The block runs on the
first call, and its spec is kept.

=item C<< {name => $view, view => {entries => [...]}} >>

A view class's C<schema> block, which gives C<view_sql>:
L<DBIx::QuickORM::SchemaBuilder::View>'s C<spec>.

=item C<< {name => $table, raw => [{sql => \%by_dialect, depends => [...]}, ...]} >>

C<schema_sql>, one entry per call.

=back

Croaks when the package has no C<table> block naming its table.
Like C<table_spec>, it loads nothing.

    require My::Shop::Orders;

    my $schema  = DBIx::QuickORM::DSL->table_schema('My::Shop::Orders');
    my $table   = $schema->{name};                                       # 'orders'
    my @columns = map { $_->{name} } @{$schema->{spec}->{columns}};    # id, status, total

    require My::ORM::Audit;
    my $audit = DBIx::QuickORM::DSL->table_schema('My::ORM::Audit');
    my $pg    = $audit->{raw}->[0]->{sql}->{postgresql};                 # 'CREATE TABLE audit ...'

=back

=cut

sub orm_schema {
    my $class     = shift;
    my ($package) = @_;
    my $schema    = $ORM_SCHEMAS{$package} or return undef;
    $schema->{spec} //= do {
        require DBIx::QuickORM::SchemaBuilder::ORM;
        my $builder = DBIx::QuickORM::SchemaBuilder::ORM->new;
        croak "A 'schema' block cannot run inside another block" if $BUILDING;
        local $BUILDING = {block => 'orm_schema', package => $package, builder => $builder};
        $schema->{code}->($builder);
        $builder->spec;
    };
    return $schema->{spec};
}

sub table_schema {
    my $class     = shift;
    my ($package) = @_;
    my $schema    = $SCHEMA_SPECS{$package} or return undef;
    my $table     = $TABLE_SPECS{$package}  or croak "$package defines a schema but has no 'table' or 'view' block naming it";
    my $is_view   = ($table->{kind} // 'table') eq 'view';
    croak "$package is a view class, so it gives its query with view_sql inside a 'schema' block, not with schema_sql" if $is_view && !$schema->{code};
    my $name = $table->{name};
    return {name => $name, raw => [map { +{sql => {%{$_->{sql}}}, depends => [@{$_->{depends}}]} } @{$schema->{raw}}]} unless $schema->{code};

    $schema->{built} //= do {
        require DBIx::QuickORM::SchemaBuilder::Table;
        my $builder = DBIx::QuickORM::SchemaBuilder::Table->new(name => $name);
        croak "A 'schema' block cannot run inside another block" if $BUILDING;
        local $BUILDING = {block => 'schema', package => $package, builder => $builder};
        $schema->{code}->($builder);
        my $spec = $builder->spec;
        croak "The 'schema' block in $package calls fill(), which is for temporary tables only" if $builder->_fill;
        croak "The 'schema' block in $package calls row_class(), which is for temporary tables only: set the row class in its 'table' block" if exists $spec->{row_class};
        croak "$package gives 'view_sql', so it names a view: use a 'view' block (import :view) in place of its 'table' block" if $BUILDING->{view} && !$is_view;
        croak "$package is a view class, so its 'schema' block gives its query with 'view_sql'"                                if $is_view          && !$BUILDING->{view};

        if (my $view = $BUILDING->{view}) {
            my $empty = !@{$spec->{columns}} && !@{$spec->{indexes}} && !@{$spec->{checks}} && !@{$spec->{uniques}} && !@{$spec->{foreign_keys}} && !$spec->{pk};
            croak "The 'schema' block in $package gives 'view_sql' and also describes a table; give one or the other" unless $empty;
            +{view => $view->spec};
        }
        else {
            +{spec => $spec};
        }
    };
    return {name => $name, %{$schema->{built}}};
}

=pod

=over 4

=item ($name, \@values) = DBIx::QuickORM::DSL->enum_values($namespace, $enum, $what)

What a column's C<enum> names: C<< (undef, \@values) >> for a one-off
arrayref, otherwise the enum's name and values, from the namespace given in
C<< {namespace => $class, name => $name} >>, or else C<$namespace> (the ORM
class being built). Definitions still waiting for their namespace are
placed first, croaking for any that has none. Croaks, starting with
C<$what>, when no namespace is given or the enum is not defined.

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

=back

=cut

sub enum_values {
    my $class = shift;
    my ($namespace, $enum, $what) = @_;
    return (undef, [@$enum]) if ref($enum) eq 'ARRAY';

    _place_pending() if @PENDING;
    my ($ns, $name) = ref($enum) eq 'HASH' ? @{$enum}{qw/namespace name/} : ($namespace, $enum);
    croak "$what uses the enum '$name', but this ORM is no ORM class, so it has no enums" unless defined $ns;
    my $def = ($ENUMS{$ns} // {})->{$name} or croak "$what uses the enum '$name', which nothing defines for $ns";
    return ($name, [@{$def->{values}}]);
}

sub import {
    my ($class, @args) = @_;
    my @caller  = caller;
    my $package = $caller[0];

    croak "Name the tags or keywords to import, such as :orm, :table, :view, :row, :schema, or :temp" unless @args;
    if (grep { $_ eq ':temp' } @args) {
        croak "Import :temp in a 'use' of its own, after this package's blocks" if @args > 1;
        _remove($package, sort keys %OURS);
    }

    my @symbols;    # [name, keyword]
    Importer->import_into($class, \@caller, @args, sub { push @symbols => [$_[0], $NAME_OF{refaddr($_[1])}] });

    # A keyword renamed explicitly is installed only under its new name, not also under the tag's.
    my %renamed = map { ($_->[1] => 1) } grep { $_->[0] ne $_->[1] } @symbols;
    @symbols = grep { $_->[0] ne $_->[1] || !$renamed{$_->[1]} } @symbols;

    my %got    = map  { ($_->[1] => 1) } @symbols;
    my @blocks = grep { $got{$_} } sort keys %KEYWORDS;
    # 'schema' is a block and also a keyword of 'orm', which shares 'schema_sql' with it too: a block named by
    # another block's keyword counts only with a keyword no other block has.
    @blocks = grep {
        my $b     = $_;
        my %other = map { ($_ => 1) } map { @{$KEYWORDS{$_}} } grep { $_ ne $b } @blocks;
        !$other{$b} || grep { $got{$_} && !$other{$_} } @{$KEYWORDS{$b}};
    } @blocks;

    my $imported = {%{$IMPORTED{$package} // {}}, map { $_ => 1 } @blocks};
    croak "$package cannot be both an ORM class and a table, view, or row class"           if $imported->{orm}   && ($imported->{table} || $imported->{view} || $imported->{row});
    croak "$package cannot be both a table class and a view class; import :table or :view" if $imported->{table} && $imported->{view};
    $IMPORTED{$package} = $imported;

    for my $symbol (@symbols) {
        my ($name, $keyword) = @$symbol;
        my $code = _code($package, $name);
        croak "$package already has a sub named '$name', which the DSL would replace" if $code && $code != $OURS{$keyword};
    }

    no strict 'refs';
    for my $symbol (@symbols) {
        my ($name, $keyword) = @$symbol;
        *{"$package\::$name"} = $OURS{$keyword};
        $GLOBS{$package}->{$keyword}->{$name} = \*{"$package\::$name"};
    }
}

sub unimport {
    my ($class, @tags) = @_;
    my $package = caller;

    my @bad = grep { !($EXPORT_TAGS{s/^://r} && m/^:/ || $OURS{$_}) } @tags;
    croak "Unknown tag(s) or keyword(s): " . join(', ' => @bad) . ", give :orm, :table, :view, :row, :schema, :temp, or keywords" if @bad;

    _remove($package, @tags ? (map { m/^:(\w+)\z/ ? @{$EXPORT_TAGS{$1}} : $_ } @tags) : sort keys %OURS);
}

=head1 PRIVATE METHODS

These are functions, called directly within this module.

=over 4

=item $building = _building($keyword)

The block being built. Croaks unless one is running that takes the keyword.

=back

=cut

sub _building {
    my ($keyword) = @_;

    return $BUILDING if $BUILDING && grep { $_ eq $keyword } @{$KEYWORDS{$BUILDING->{block}}};

    my @blocks = map { "'$_'" } grep {
        my $blk = $_;
        grep { $_ eq $keyword } @{$KEYWORDS{$blk}}
    } sort keys %KEYWORDS;
    croak "'$keyword' can only be used inside " . join(' or ' => @blocks) . " block";
}

=pod

=over 4

=item $building = _table_building($keyword)

The table being described: a C<schema> block's, or a C<temp_table> callback's
under C<:temp>. Croaks outside both.

=item $column = _column($keyword)

The column being described, C<< {name, opts} >>. Croaks outside a column.

=item _set_column($keyword, $value)

=item _column_one($keyword, @args)

=item _column_flag($keyword, @args)

Set a column option, croaking when the column already has it. C<_column_one>
takes exactly one argument, C<_column_flag> none (it sets 1).

=item $value = DBIx::QuickORM::DSL->_temp_building($builder, \&code)

Runs a C<temp_table> callback with its builder being built, so the C<:temp>
keywords act on it, and returns what it returns, in scalar context.

=back

=cut

sub _table_building {
    my ($keyword) = @_;
    return $BUILDING if $BUILDING && $BUILDING->{builder} && ($BUILDING->{block} eq 'schema' || $BUILDING->{block} eq 'temp');
    croak "'$keyword' can only be used inside a 'schema' block, or a temp_table() callback with :temp";
}

sub _column {
    my ($keyword) = @_;
    return $BUILDING->{column} if $BUILDING && $BUILDING->{column};
    croak "'$keyword' can only be used inside a column: column 'name' => sub { $keyword ... }";
}

sub _set_column {
    my ($keyword, $value) = @_;
    my $column = _column($keyword);
    croak "column '$column->{name}' gives '$keyword' twice" if exists $column->{opts}->{$keyword};
    $column->{opts}->{$keyword} = $value;
    return;
}

sub _column_one {
    my ($keyword, @args) = @_;
    croak "'$keyword' takes one argument" unless @args == 1;
    _set_column($keyword => $args[0]);
}

sub _column_flag {
    my ($keyword, @args) = @_;
    croak "'$keyword' takes no arguments inside a column" if @args;
    _set_column($keyword => 1);
}

sub _temp_building {
    my $class = shift;
    my ($builder, $code) = @_;
    local $BUILDING = {block => 'temp', package => undef, builder => $builder};
    return scalar $code->($builder);
}

=pod

=over 4

=item _define_enum(\@caller, @args)

Defines an enum from C<enum>'s arguments outside a block, in its namespace,
or waiting for one.

=item $namespace = _enum_namespace($package)

The package, or the nearest package its name is inside of, that is an ORM
class, each loaded first when it is not. Undef when there is none. A package
with no module file is skipped, and one whose file fails to load rethrows
its error.

=item _add_enum($namespace, \%definition)

Records a definition, croaking when the name has other values there.

=item _place_pending()

Records the waiting definitions whose namespace is found now, croaking for
any that still has none.

=back

=cut

sub _define_enum {
    my ($caller, @args) = @_;
    my $ns = @args == 3 ? shift(@args) : undef;
    my ($name, $values) = @args;
    croak "'enum' defines with a name and an arrayref of values, as enum mood => [...] or enum 'My::ORM', mood => [...]" unless @args == 2 && defined($name) && !ref($name) && length($name) && ref($values) eq 'ARRAY';
    croak "'enum' takes a package name as its namespace, such as 'My::ORM'" if defined($ns) && $ns !~ m/^\w+(?:::\w+)*\z/;
    my %seen;
    croak "The enum '$name' needs distinct plain strings as values" if !@$values || grep { !defined($_) || ref($_) || $seen{$_}++ } @$values;

    my $def = {name => $name, values => [@$values], package => $caller->[0], at => "$caller->[1] line $caller->[2]"};
    $ns //= _enum_namespace($caller->[0]);
    if (defined $ns) { _add_enum($ns, $def) }
    else             { push @PENDING => $def }
}

sub _enum_namespace {
    my ($package) = @_;
    my @parts = split /::/ => $package;
    while (@parts) {
        my $ns = join '::' => @parts;
        pop @parts;
        (my $file = "$ns.pm") =~ s{::}{/}g;
        unless (exists $INC{$file}) {
            local ($@, $BUILDING);
            # A package with no file is fine, a file that fails to load is not.
            eval { require $file; 1 } or $@ =~ m/^Can't locate \Q$file\E in \@INC/ or die $@;
        }
        return $ns if ($IMPORTED{$ns} // {})->{orm} || $ns->isa('DBIx::QuickORM::ORM');
    }
    return undef;
}

sub _add_enum {
    my ($ns, $def) = @_;
    my $have = ($ENUMS{$ns} // {})->{$def->{name}};
    if ($have) {
        return if join("\0" => @{$have->{values}}) eq join("\0" => @{$def->{values}});
        croak "The enum '$def->{name}' of $ns, at $def->{at}, is already defined with other values (" . join(', ' => @{$have->{values}}) . ") at $have->{at}";
    }
    $ENUMS{$ns}->{$def->{name}} = $def;
    return;
}

sub _place_pending {
    my @left;
    for my $def (@PENDING) {
        my $ns = _enum_namespace($def->{package});
        defined($ns) ? _add_enum($ns, $def) : push(@left => $def);
    }
    @PENDING = @left;
    return unless @left;
    my $def = $left[0];
    croak "The enum '$def->{name}' at $def->{at} belongs to no ORM class: no package in $def->{package}'s name is one, so give the namespace, as enum 'My::ORM', $def->{name} => [...]";
}

=pod

=over 4

=item _run($block, $package, \&code)

Runs a block: checks its keywords are still the DSL's, runs the code with the
block being built, records the spec, and removes the block and its keywords.
Croaks inside another block, when the block was not imported, and when it
already ran.

=back

=cut

sub _run {
    my ($block, $package, $code) = @_;

    croak "A '$block' block cannot run inside another block" if $BUILDING;
    croak "The '$block' block is not imported into $package" unless $IMPORTED{$package}->{$block};
    croak "The '$block' block in $package already ran; each block runs once per package" if $RAN{$package}->{$block};

    # The block's code calls its keywords through the globs they were installed in, even after 'no'
    # deleted the names. A same-named sub compiled before that 'no' replaced the sub in the glob.
    for my $keyword (@{$KEYWORDS{$block}}) {
        my $globs = $GLOBS{$package}->{$keyword};
        for my $name (sort keys %$globs) {
            my $code = *{$globs->{$name}}{CODE};
            next if $code && $code == $OURS{$keyword};
            croak "The DSL keyword '$keyword' in $package, installed as '$name', was replaced or removed before its '$block' block ran; " . "rename the keyword (e.g. $keyword => {-as => 'my_$keyword'}), move any sub named '$name' to another package, " . "or put 'no DBIx::QuickORM::DSL' before that sub";
        }
    }

    my $spec = {};
    {
        local $BUILDING = {block => $block, package => $package, spec => $spec};
        $code->();
    }

    _finish_orm($package, $spec)                   if $block eq 'orm';
    _finish_table($package, $spec, $block)         if $block eq 'table' || $block eq 'view';
    _claim_table($package, $TABLE_SPECS{$package}) if $block eq 'row' && $TABLE_SPECS{$package};

    $RAN{$package}->{$block} = 1;
    _remove($package, $block, @{$KEYWORDS{$block}});

    return;
}

=pod

=over 4

=item _finish_orm($package, \%spec)

Records an C<orm> spec and makes the package a L<DBIx::QuickORM::ORM>.

=back

=cut

sub _finish_orm {
    my ($package, $spec) = @_;

    require DBIx::QuickORM::ORM;
    no strict 'refs';
    push @{"$package\::ISA"} => 'DBIx::QuickORM::ORM' unless $package->isa('DBIx::QuickORM::ORM');

    $ORM_SPECS{$package} = $spec;
}

=pod

=over 4

=item _finish_table($package, \%spec, $block)

Checks and records a C<table> or C<view> spec (C<kind> says which), naming
the package as the row class when its C<row> block already ran.

=back

=cut

sub _finish_table {
    my ($package, $spec, $block) = @_;

    croak "The '$block' block in $package needs a 'name'" unless defined($spec->{name}) && length($spec->{name});
    croak "The '$block' block in $package gives both 'omit' and 'default_fields'" if $spec->{omit} && $spec->{default_fields};
    $spec->{kind} = $block;

    _claim_table($package, $spec) if $RAN{$package}->{row};

    $TABLE_SPECS{$package} = $spec;
}

=pod

=over 4

=item _claim_table($package, \%spec)

Names the package as the row class in its table spec, once both its C<table>
and C<row> blocks have run. Croaks when the
table block's C<row_class> names another class.

=back

=cut

sub _claim_schema {
    my ($what, $package) = @_;
    croak "'$what' cannot be used inside a block" if $BUILDING;
    croak "The ':schema' tag is not imported into $package" unless $IMPORTED{$package}->{schema};
    croak "$package already defines its table's schema; give one 'schema' block, or 'schema_sql' calls" if $SCHEMA_SPECS{$package};
    $RAN{$package}->{schema} = 1;
    # The block's code keeps calling the keywords it was compiled with, so they can go now.
    _remove($package, 'schema', @{$KEYWORDS{schema}});
    return;
}

sub _claim_table {
    my ($package, $spec) = @_;

    my $named = $spec->{row_class};
    croak "$package is the row class of the table '$spec->{name}', but its 'row_class' names " . ($named // 'undef') if exists($spec->{row_class}) && !(defined($named) && $named eq $package);
    $spec->{row_class} = $package;
}

=pod

=over 4

=item $code = _code($package, $name)

The sub named in the package, or undef.

=back

=cut

sub _code {
    my ($package, $name) = @_;

    no strict 'refs';
    return undef unless exists ${"$package\::"}{$name};
    return *{"$package\::$name"}{CODE};
}

=pod

=over 4

=item _remove($package, @keywords)

Deletes the names the DSL installed for the keywords, when they are still in
the package and still hold the DSL's sub, keeping the glob's other slots. The
deleted globs keep the sub, so blocks already compiled still call it.

=back

=cut

sub _remove {
    my ($package, @keywords) = @_;

    no strict 'refs';
    my $stash = \%{"$package\::"};

    for my $keyword (@keywords) {
        my $globs = $GLOBS{$package}->{$keyword} or next;
        for my $name (keys %$globs) {
            next unless exists $stash->{$name} && \*{"$package\::$name"} == $globs->{$name};
            my $code = *{$globs->{$name}}{CODE};
            next unless $code && $code == $OURS{$keyword};

            # Deleting the glob drops its other slots too, so put back the ones in use.
            my $glob = delete $stash->{$name};
            for my $slot (qw/SCALAR ARRAY HASH IO/) {
                my $ref = *{$glob}{$slot} or next;
                next if $slot eq 'SCALAR' && !defined($$ref);
                *{"$package\::$name"} = $ref;
            }
        }
    }

    mro::method_changed_in($package);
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
