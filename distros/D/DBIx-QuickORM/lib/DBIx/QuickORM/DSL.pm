package DBIx::QuickORM::DSL;
use strict;
use warnings;

our $VERSION = '0.000042';

use Carp qw/croak/;
use Importer();
use Role::Tiny();
use Scalar::Util qw/refaddr blessed/;
use DBIx::QuickORM::Util qw/rethrow_at load_class/;

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::DSL - Define an ORM, its tables and views, and its row classes in code.

=head1 DESCRIPTION

This module provides keywords that define an ORM class, its tables and views,
its row classes, and the schema to build for a new database. The blocks only collect the
arguments accepted by C<new()> in L<DBIx::QuickORM>. The ORM still reads
every table from the database.

=head1 SYNOPSIS

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

The ORM class, in F<lib/My/ORM.pm>, adjusts a table inline:

=for highlighter language=perl

    package My::ORM;
    use DBIx::QuickORM::DSL ':orm';

    orm {
        retain_cache 1;

        table users => sub {
            omit 'prefs';
        };
    };

    1;

A table class that is also the table's row class, in F<lib/My/ORM/Posts.pm>:

    package My::ORM::Posts;
    use DBIx::QuickORM::DSL qw/:table :row/;

    table posts => sub {
        default_fields qw/title status/;
    };

    row { parent };

    sub is_draft { $_[0]->field('status') eq 'draft' }

    1;

Using it:

    my $orm = My::ORM->new(
        credentials => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
    );

    my $user = $orm->insert(users => {name => 'Bob'});
    my $post = $orm->insert(posts => {user_id => $user->field('id'), title => 'Hi'});

    my $draft = $post->is_draft;    # true

B<NOTES:>

=over 4

=item 1.

The ORM loads and uses the table classes directly under the ORM class's namespace. The C<tables> keyword changes where it looks.

=item 2.

You only need to declare a table to adjust it or to build its schema.

=item 3.

L<DBIx::QuickORM::Manual::DocSchema> shows a whole schema defined in the ORM class.

=back

For more details see L<DBIx::QuickORM::Manual::OrmClasses> and
L<DBIx::QuickORM::Manual::SchemaBuilding>.

=cut

my @COLUMNS = qw/column db_type type not_null primary_key identity unique default check collate generated references indexed enum foreign_key add_index table_options/;
my @TABLE   = qw/omit default_fields type fk pk row_class elective read_back/;
my @SCHEMA  = (qw/schema schema_sql view_sql/, @COLUMNS);
# The keywords that belong to each block itself.
my %KEYWORDS = (
    orm    => [qw/row_class autotype append_autotype auto_omit retain_cache read_back multi_statements column_types tables override schema setting extension schema_header schema_footer table view/],
    table  => [@TABLE],
    view   => [@TABLE],
    row    => [qw/with_role parent accessors field_accessors fk_accessors/],
    schema => [qw/view_sql/, @COLUMNS],
);
# %TAGS maps each tag to the keywords it imports. The orm tag also imports the table and schema keywords, which are
# used to define tables and views inside the orm block.
my %TAGS = do {
    my %seen;
    (
        orm   => [grep { !$seen{$_}++ } 'orm', @{$KEYWORDS{orm}}, @TABLE, @SCHEMA],
        table => ['table',  @TABLE, @SCHEMA],
        view  => ['view',   @TABLE, @SCHEMA],
        row   => ['row',    @{$KEYWORDS{row}}],
        temp  => [@COLUMNS, qw/fill row_class/],    # no block
    );
};

my %ORM_SPECS;                                      # package => what its orm block collected
# id => what its table or view collected: the package for a table class, '$orm/$name' for one in an orm block
my %TABLE_SPECS;
my %ORM_TABLES;                                     # package => [ids of the tables and views its orm block defines]
my %IMPORTED;                                       # package => {block => 1} for every block it imported
my %RAN;                                            # package => {block => 1} for every block that ran
# package => {keyword => {name => \*glob}} for every name the DSL installed
my %GLOBS;
# package => {code => $sub} from the schema block inside its orm block, and {spec => ...} once run
my %ORM_SCHEMAS;
# table/view id => {code => $sub} from its schema block, or
# {raw => [{sql => {...}, depends => [...]}, ...]} from schema_sql
my %SCHEMA_SPECS;
my %ENUMS;                                          # namespace => {name => {name, values, at, package}}
my @PENDING;                                        # enum definitions whose namespace was not found yet
# {block, package, spec} while a block runs,
# {block, package, builder} for a schema block or temp_table callback, with {column} in a column
our $BUILDING;

our %EXPORT_TAGS = %TAGS;
our @EXPORT_OK   = do {
    my %seen;
    grep { !$seen{$_}++ } map { @$_ } values %EXPORT_TAGS;
};

my %OURS;                                           # keyword => our sub
my %NAME_OF;                                        # refaddr of our sub => keyword

sub import {
    my ($class, @args) = @_;
    my @caller  = caller;
    my $package = $caller[0];

    croak "Name the tags or keywords to import, such as :orm, :table, :view, :row, or :temp" unless @args;
    if (grep { $_ eq ':temp' } @args) {
        croak "Import :temp in a 'use' of its own, after this package's blocks" if @args > 1;
        _remove($package, sort keys %OURS);
    }

    my @symbols;    # [name, keyword]
    if (grep { ref($_) || !(m/^:(\w+)\z/ ? $EXPORT_TAGS{$1} : $OURS{$_}) } @args) {
        Importer->import_into($class, \@caller, @args, sub { push @symbols => [$_[0], $NAME_OF{refaddr($_[1])}] });
    }
    else {          # all known tags or keywords, so expand them here and skip building Importer's menu
        my %seen;
        @symbols = map { [$_, $_] } grep { !$seen{$_}++ } map { m/^:(\w+)\z/ ? @{$EXPORT_TAGS{$1}} : $_ } @args;
    }

    # A keyword renamed explicitly is installed only under its new name, not also under the tag's.
    my %renamed = map { ($_->[1] => 1) } grep { $_->[0] ne $_->[1] } @symbols;
    @symbols = grep { $_->[0] ne $_->[1] || !$renamed{$_->[1]} } @symbols;

    # When orm is named, 'table' and 'view' define tables and views inside the orm block, so they do not make the
    # package a table or view class.
    my %tags     = map { (s/^://r => 1) } grep { !ref($_) && m/^:/ } @args;
    my %words    = map { ($_      => 1) } grep { !ref($_) && !m/^:/ } @args;
    my $orm      = $tags{orm} || $words{orm} || ($IMPORTED{$package} // {})->{orm};
    my @kinds    = grep { $tags{$_} || ($words{$_} && !($orm && ($_ eq 'table' || $_ eq 'view'))) } qw/orm table view row/;
    my $imported = {%{$IMPORTED{$package} // {}}, map { $_ => 1 } @kinds};
    croak "$package cannot be both an ORM class and a table, view, or row class"           if $imported->{orm}   && ($imported->{table} || $imported->{view} || $imported->{row});
    croak "$package cannot be both a table class and a view class. Import :table or :view" if $imported->{table} && $imported->{view};
    $IMPORTED{$package} = $imported;

    no strict 'refs';
    my $stash = \%{"$package\::"};
    for my $symbol (@symbols) {
        my ($name, $keyword) = @$symbol;
        next unless exists $stash->{$name};
        my $code = _code($package, $name);
        croak "$package already has a sub named '$name', which the DSL would replace. Import the keyword under another name, such as $keyword => {-as => 'my_$keyword'}" if $code && $code != $OURS{$keyword};
    }

    my $globs = $GLOBS{$package} //= {};
    for my $symbol (@symbols) {
        my ($name, $keyword) = @$symbol;
        my $glob = \*{"$package\::$name"};
        *$glob = $OURS{$keyword};
        $globs->{$keyword}->{$name} = $glob;
    }
}

sub unimport {
    my ($class, @tags) = @_;
    my $package = caller;

    my @bad = grep { !($EXPORT_TAGS{s/^://r} && m/^:/ || $OURS{$_}) } @tags;
    croak "Unknown tag(s) or keyword(s): " . join(', ' => @bad) . ". Give :orm, :table, :view, :row, :temp, or keywords" if @bad;

    _remove($package, @tags ? (map { m/^:(\w+)\z/ ? @{$EXPORT_TAGS{$1}} : $_ } @tags) : sort keys %OURS);
}

=pod

=head1 EXPORTS

C<use DBIx::QuickORM::DSL> croaks if it names no tag or keyword. Import keywords
by tag or by name:

    use DBIx::QuickORM::DSL ':orm';              # an ORM class
    use DBIx::QuickORM::DSL qw/:table :row/;     # a table class that is its own row class
    use DBIx::QuickORM::DSL ':view';             # a view class
    use DBIx::QuickORM::DSL ':row';              # a row class
    use DBIx::QuickORM::DSL 'enum';              # one keyword

=over 4

=item * C<:orm> - C<orm> and its keywords, plus the table, view, and schema keywords for tables defined in it.

=item * C<:table> - C<table>, the table keywords, and the schema keywords.

=item * C<:view> - C<view>, the table keywords, and the schema keywords.

=item * C<:row> - C<row>, C<with_role>, C<parent>, C<accessors>, C<field_accessors>, and C<fk_accessors>.

=item * C<:temp> - The column and constraint keywords, C<enum>, C<fill>, and C<row_class>, for C<temp_table()> callbacks.

=back

You can rename a keyword on import, as L<Importer> allows. A renamed keyword
is installed only under its new name:

    use DBIx::QuickORM::DSL qw/:table :row/, type => {-as => 'col_type'};

    table users => sub { col_type prefs => undef };

C<no DBIx::QuickORM::DSL> removes the keywords left in the package, so a row
method can take a keyword's name:

    package My::ORM::Users;
    use DBIx::QuickORM::DSL qw/:table :row/;

    table 'users';
    row { parent };

    no DBIx::QuickORM::DSL;

    sub type { $_[0]->field('name') }    # a row method named like a keyword

    1;

B<NOTES:>

=over 4

=item 1.

Keywords work only inside their blocks. The exception is C<enum>, which also defines enums outside any block. If you call a keyword anywhere else, it croaks.

=item 2.

Each block runs once per package, then removes its keywords from the package.

=item 3.

If a sub named like a keyword is compiled before C<no DBIx::QuickORM::DSL>, it replaces the keyword, and the block that uses the keyword croaks when it runs.

=item 4.

Croaks if you import C<:orm> together with C<:table>, C<:view>, or C<:row>. Also croaks if you import C<:table> together with C<:view>.

=back

=head2 ORM KEYWORDS

=over 4

=item orm { ... }

Defines the ORM class. The package becomes a subclass of
L<DBIx::QuickORM::ORM>, whose C<new()> takes its arguments from the block.

    orm {
        retain_cache 1;
        table 'users';
    };

B<NOTES:>

=over 4

=item 1.

Croaks if used inside another block, or if the package already ran an C<orm> block.

=back

=back

=cut

sub orm(&) { _run(orm => [caller], @_) }

=pod

=over 4

=item row_class $class

=item row_class undef

Sets the row class. In an C<orm> block, it applies to every table. In a
C<table> or C<view> sub, or in a C<:temp> callback, it applies to that table or
view only.

Pass undef to get rows as hashrefs. They are the row cache's own, so never
change them. For hashrefs that you may change, call C<data_only()> on the
handle.

    orm {
        row_class 'My::ORM::Row';                  # every table
        table posts => sub { row_class undef };    # posts as hashrefs
    };

B<NOTES:>

=over 4

=item 1.

In a table class that runs a C<row> block, C<row_class> may only name that package.

=back

=item autotype @types

Sets the types tried on each field, in order. See C<autotype> under
L<DBIx::QuickORM/CONSTRUCTION>.

    orm { autotype 'JSON' };    # users.created stays a string

With no types, it turns autotyping off:

    orm { autotype };    # no automatic types

=item append_autotype @types

Adds types to try after the C<autotype> list, or after the default list.

    orm { append_autotype '+My::Type::Email' };    # the default types, then this one

=item auto_omit types => \@types, db_types => \@db_types

Leaves fields of the given types out of default selects. See C<auto_omit>
under L<DBIx::QuickORM/CONSTRUCTION>.

B<Arguments:>

=over 4

=item * types => \@types - Optional: Type classes (C<DateTime>, or C<+My::Type> for a full class name). Fields of these types are left out.

=item * db_types => \@db_types - Optional: Types as the database reports them. Fields of these types are left out.

=back

    orm {
        auto_omit
            types    => ['DateTime'],    # users.created
            db_types => ['jsonb'];       # users.prefs
    };

=item retain_cache $bool

Keeps every cached row in memory until you call C<clear_cache()>. Use it when
your code looks up the same rows again and again, so that repeated C<find()>
calls can skip the database.

    orm { retain_cache 1 };

The default is false. By default a row is only cached while your code holds
it. When the last copy is gone, the next C<find()> for that row sends a query.
With C<retain_cache> on, the row stays cached and the next C<find()> returns it
without a query.

B<NOTES:>

=over 4

=item 1.

Memory use grows with every row read, until you call C<clear_cache()>. A row is also removed when it is deleted, when a bulk write changes its table, or when a transaction that read or wrote it rolls back.

=item 2.

A cached row can be out of date if another program changes the database. C<find()> returns the cached copy without checking.

=item 3.

C<retain_cache> needs a lookup table that caches rows, such as the default C<Identity> (L<DBIx::QuickORM::Manual::Glossary/"lookup table">). C<new()> croaks with C<Scoped>, C<Unchecked>, or any other lookup table whose C<caches()> returns false.

=item 4.

The keyword sets the C<retain_cache> argument to C<new()>. See L<DBIx::QuickORM::Manual::Caching/HOW LONG ROWS STAY IN CACHE>.

=back

=item read_back $mode

Sets how a row gets updated data after a write: C<'compat'>, C<'full'>,
C<'strict'>, C<'txn'> or C<'off'>. See L<DBIx::QuickORM::Manual::ReadBack>. In
an C<orm> block it sets the mode of every table that does not set its own. In
a table or view sub it sets the mode of that table. Croaks on an unknown mode.

    orm {
        read_back 'full';    # every table

        table posts => sub { read_back 'txn' };    # posts only
    };

=item multi_statements 0

Does nothing. It is accepted so that ORM classes written for 0.000039 keep
working. Croaks on a true value, since the ORM no longer reads rows back in a
multi-statement batch. It is allowed only in an C<orm> block.

=item column_types $name => $db_type, ...

=item column_types $name => {$dialect_key => $db_type, ...}, ...

Changes the column types that the ORM writes, by common name. The keyword
sets the C<column_types> argument to C<new()>, and is allowed only in an
C<orm> block. See C<column_types> under L<DBIx::QuickORM/CONSTRUCTION>.

    orm {
        column_types
            indexed_text => {any_mysql => 'varchar(191)'},    # MySQL and MariaDB only
            decimal      => 'numeric(20,6)';                  # every database
    };

=item tables $namespace

=item tables \@classes

Tells the ORM where to find its table classes, in place of the classes
directly under the ORM class.

    orm { tables 'My::ORM' };    # the table classes of another ORM class

It also takes a list of classes:

    orm { tables ['My::ORM::Posts'] };    # only this class

B<NOTES:>

=over 4

=item 1.

The ORM loads each listed class unless the class has already run C<table> or C<view>, so the class may be in the same file.

=back

=back

=cut

sub row_class {
    if ($BUILDING && $BUILDING->{block} eq 'temp' && !$BUILDING->{column}) {
        croak "'row_class' takes one class name or undef" unless @_ == 1;
        return _on_table([caller], row_class => 'row_class', @_);
    }
    _building('row_class')->{spec}->{row_class} = $_[0];
}
sub autotype        { _building('autotype')->{spec}->{autotype}               = [@_] }
sub append_autotype { _building('append_autotype')->{spec}->{append_autotype} = [@_] }
sub auto_omit       { _building('auto_omit')->{spec}->{auto_omit}             = {@_} }
sub retain_cache    { _building('retain_cache')->{spec}->{retain_cache}       = $_[0] }

sub read_back {
    croak "'read_back' takes one mode" unless @_ == 1;
    require DBIx::QuickORM::Connection;
    my ($mode, $bad) = DBIx::QuickORM::Connection->_read_back_mode($_[0]);
    croak $bad if $bad;
    _building('read_back')->{spec}->{read_back} = $mode;
}

# ORM classes written for v0.000039 may turn this off, which needs no action.
sub multi_statements {
    _building('multi_statements');
    croak "'multi_statements' cannot be turned on: QuickORM no longer reads rows back in a multi-statement batch. Remove it, or pass 0" if $_[0];
}

sub tables { _building('tables')->{spec}->{tables} = $_[0] }

sub column_types {
    croak "'column_types' takes common name => column type pairs" if @_ % 2;
    _building('column_types')->{spec}->{column_types} = {@_};
}

=pod

=over 4

=item override(%args)

Sets arguments of C<new()> that have no keyword, such as C<time_zone>. It takes
any argument under L<DBIx::QuickORM/CONSTRUCTION> except those in note 3.

    orm {
        override(
            time_zone  => 'America/New_York',
            ping_after => 300,
        );
    };

B<NOTES:>

=over 4

=item 1.

If an argument also has a keyword, the value given to C<override> is used.

=item 2.

You can call it more than once. If two calls give the same argument, the later value replaces the earlier one. Values are not merged.

=item 3.

Croaks if given a connection argument (C<dbh>, C<connect>, C<credentials>, or C<pool>), C<connect_to>, or C<replica_assignment>.

=back

=back

=cut

sub override {
    my %args = @_;

    my @conn = sort grep { exists $args{$_} } qw/dbh connect credentials pool connect_to replica_assignment/;
    croak "override() cannot take the connection or replica argument(s): " . join(', ' => @conn) if @conn;

    my $spec = _building('override')->{spec};
    $spec->{override} = {%{$spec->{override} // {}}, %args};
}

=pod

=head2 TABLE AND VIEW KEYWORDS

In the sub given to C<table> or C<view>, you can use the other keywords of this
section. You can also use C<row_class> and C<read_back> (L</ORM KEYWORDS>), and
C<schema> (L</SCHEMA KEYWORDS>). For a table, C<schema_sql> works there too.

=over 4

=item table 'NAME'

=item table NAME => sub { ... }

=item table NAME => schema { ... }

Declares a table, inside an C<orm> block or as a table class. The sub adjusts
it with the keywords below. A C<schema> block describes it for schema
building.

B<Arguments:>

=over 4

=item 1.

NAME - Required: The table's name in the database.

=item 2.

sub { ... } - Optional: Runs right away, with the table keywords available.

=item 3.

schema { ... } - Optional: See C<schema> below.

=back

    orm {
        table 'users';
        table posts => sub { default_fields qw/title status/ };
    };

B<NOTES:>

=over 4

=item 1.

C<new()> croaks when the table is not in the database, unless it is C<elective>.

=item 2.

Croaks if both the C<orm> block and a table class name the same table, or if two table classes name it.

=item 3.

A table class declares one C<table> or C<view>. If it also runs a C<row> block, it is that table's row class.

=back

=cut

sub table { _define(table => [caller], @_) }

=pod

=item omit @fields

=item omit

Leaves fields out of default selects. The ORM fetches an omitted field when
you read it.

    table users => sub { omit 'prefs' };

With no fields, every field is selected, including fields left out by C<auto_omit>:

    table users => sub { omit };    # every field

=item default_fields @fields

Sets the fields that default selects fetch, along with the primary key.

    table posts => sub { default_fields qw/title status/ };

B<NOTES:>

=over 4

=item 1.

You can call these keywords more than once, and the fields are combined.

=item 2.

Croaks if one table uses both C<omit> and C<default_fields>.

=item 3.

If a table uses C<omit> or C<default_fields>, C<auto_omit> is not applied to that table.

=back

=back

=cut

sub omit           { push @{_building('omit')->{spec}->{omit}}                     => @_ }
sub default_fields { push @{_building('default_fields')->{spec}->{default_fields}} => @_ }

=pod

=over 4

=item type $field => $type

=item type $field => undef

=item type $type

In a C<table> or C<view> sub, sets the type of a field. Give a short name such
as C<JSON>, or C<+My::Type> for a full class name. Pass undef for no type.

    table users => sub {
        type created => undef;    # a string, not a DateTime
        type prefs   => 'JSON';
    };

In a column, sets the type of that field. When you give no C<db_type>, it also
decides which column type the database gets
(L<DBIx::QuickORM::Manual::Dialects/"COLUMN TYPES">).

    column prefs => sub { type 'JSON' };    # jsonb on PostgreSQL

B<NOTES:>

=over 4

=item 1.

In a table sub it also takes C<< {class => $type, %hints} >>. See L<DBIx::QuickORM::Role::Type>.

=item 2.

If the table sub and a column of the C<schema> block both set the type of a field, the type from the table sub is used.

=back

=back

=cut

sub type {
    return _column_one(type => @_) if $BUILDING && $BUILDING->{column};
    my ($field, $type) = @_;
    croak "'type' can only be used inside a 'table' or 'view' sub, or a column" unless $BUILDING && ($BUILDING->{block} eq 'table' || $BUILDING->{block} eq 'view');
    _building('type')->{spec}->{types}->{$field} = $type;
}

=pod

=over 4

=item fk $table => {$our_field => $their_field}

Adds a foreign key not declared by the database, for C<follow_fk()> and
joins.

This example uses the L<Extended|DBIx::QuickORM::Manual::DocSchema::Extended> documentation schema.

    table comments => sub { fk users => {user_id => 'id'} };

=back

=cut

sub fk {
    my ($other, $link) = @_;
    push @{_building('fk')->{spec}->{fks}->{$other}} => $link;
}

=pod

=over 4

=item pk @fields

Sets the primary key of a view, or of a table that has no primary key in the
database.

This example uses the L<Extended|DBIx::QuickORM::Manual::DocSchema::Extended> documentation schema.

    view popular_posts => sub { pk 'id' };

=back

=cut

sub pk { _building('pk')->{spec}->{pks} = [@_] }

=pod

=over 4

=item elective

Marks a table or view that may be missing from the database. If it is
missing, C<new()> does not croak. C<handle()> croaks if you ask it for the missing table.

    table audit_log => sub { elective };

=back

=cut

sub elective { _building('elective')->{spec}->{elective} = 1; return }

=pod

=over 4

=item view 'NAME'

=item view NAME => sub { ... }

=item view NAME => schema { ... }

Declares a view, inside an C<orm> block or as a view class. The sub adjusts it
with the same keywords that a C<table> sub takes. A C<schema> block describes
it for schema building.

This example uses the L<Extended|DBIx::QuickORM::Manual::DocSchema::Extended> documentation schema.

    package My::ORM::PopularPosts;
    use DBIx::QuickORM::DSL ':view';

    view popular_posts => sub { pk 'id' };

    1;

B<NOTES:>

=over 4

=item 1.

C<new()> croaks if C<view> is given the name of a table, or C<table> is given the name of a view.

=back

=back

=cut

sub view { _define(view => [caller], @_) }

=pod

=head2 ROW KEYWORDS

=over 4

=item row { ... }

Makes the package a row class. In a table class, it makes the package that
table's row class, and defines C<qorm_single_table()> in it to return the
table's name (L<DBIx::QuickORM::Role::Row>).

    package My::ORM::Row;
    use DBIx::QuickORM::DSL ':row';

    row { parent };

    sub label { my $row = shift; $row->table . ' #' . $row->field('id') }

    1;

B<NOTES:>

=over 4

=item 1.

Importing C<:row> does not make a row class. The package must run a C<row> block.

=back

=back

=cut

sub row(&) { _run(row => [caller], @_) }

=pod

=over 4

=item with_role

=item with_role $role

Applies a role to the row class. The default is L<DBIx::QuickORM::Role::Row>.
Use it to add the row methods to a row class that does not inherit from
L<DBIx::QuickORM::Row>.

    package My::RawRow;
    use Object::HashBase qw{<orm <table row_data <qorm_table};
    use DBIx::QuickORM::DSL ':row';

    row {
        with_role;                      # DBIx::QuickORM::Role::Row
        with_role 'My::Role::Audit';    # a Role::Tiny role of your own
    };

    1;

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

Loads the given class and adds it to C<@ISA>. The default is
L<DBIx::QuickORM::Row>.

    row { parent 'My::ORM::Row' };

B<NOTES:>

=over 4

=item 1.

If the class already has a C<new()> method, it is not loaded, so it may be in the same file.

=back

=back

=cut

sub parent {
    my ($class) = @_;
    $class //= 'DBIx::QuickORM::Row';

    my $package = _building('parent')->{package};
    {
        local $BUILDING;    # the class may run its own blocks as it loads
        require DBIx::QuickORM;
        load_class("parent names the class '$class', which", $class) unless $class->can('new');
    }

    no strict 'refs';
    my $isa = \@{"$package\::ISA"};
    push @$isa => $class unless grep { $_ eq $class } @$isa;
}

=pod

=over 4

=item accessors

=item accessors $bool

Gives the row class a method for each field and foreign key of its table,
by defining C<qorm_accessors()> in the package. With no argument it turns
them on. The class must be for one table (C<qorm_single_table()> in
L<DBIx::QuickORM::Role::Row>).

    package My::Row::Posts;
    use DBIx::QuickORM::DSL ':row';

    row { parent; accessors };

    sub qorm_single_table { 'posts' }

    1;

Rows of a table with that class then have the methods:

    my $orm = DBIx::QuickORM->new(
        credentials => \%credentials,
        row_classes => {posts => 'My::Row::Posts'},
    );

    my $title = $orm->handle('posts')->one->title;    # field('title')

B<NOTES:>

=over 4

=item 1.

C<accessors 0> turns them off in a subclass of a class that turned them on.

=item 2.

A name the class can already call is skipped, so an accessor never replaces a
method. See L<DBIx::QuickORM::Manual::RowClasses/"GENERATED CLASSES AND ACCESSORS"> for what an accessor does.

=back

=back

=cut

sub accessors {
    croak "'accessors' takes no argument or one boolean" if @_ > 1;
    my $on      = @_ ? ($_[0] ? 1 : 0) : 1;
    my $package = _building('accessors')->{package};

    no strict 'refs';
    no warnings 'redefine';
    *{"$package\::qorm_accessors"} = sub { $on };
    return;
}

=pod

=over 4

=item field_accessors $field, {$field => $name}, ...

=item fk_accessors $field, {$field => $name}, {$name => [$table, link => \%link]}, ...

Give the row class an accessor for each field or foreign key that you list.
C<field_accessors> lists fields, and C<fk_accessors> lists foreign keys. The
class must be for one table, so it needs C<qorm_single_table()>
(L<DBIx::QuickORM::Role::Row>).

    package My::Row::Post;
    use DBIx::QuickORM::DSL ':row';

    row {
        parent;
        field_accessors 'title', {user_id => 'author_key'};
        fk_accessors             {user_id => 'author'};
    };

    sub qorm_single_table { 'posts' }

    1;

Each entry is one of these:

=over 4

=item * C<$field> - The accessor for that field, or for that field's foreign key, under its default name (L<DBIx::QuickORM::Manual::RowClasses/"GENERATED CLASSES AND ACCESSORS"> lists the names).

=item * C<< {$field => $name} >> - The same accessor under C<$name>. A renamed field gets no accessor under its own name.

=item * C<< {$name => [$table, link => \%link]} >> - An accessor named C<$name> for a foreign key between this table and C<$table>. C<%link> maps this table's fields to C<$table>'s fields, such as C<< {user_id => 'id'} >>, and the key may point either way. Use it for compound keys and for keys that point at this table. C<fk_accessors> only.

=back

B<NOTES:>

=over 4

=item 1.

Calling a keyword again in the same block adds to its list.

=item 2.

Building the ORM croaks, and adds no accessor at all, if an entry names any of
these:

=over 4

=item * A field the table does not have.

=item * A field that is not a single-field foreign key.

=item * A link that matches no foreign key.

=item * A table that is not in the map and is not elective.

=item * An accessor name that is not a Perl identifier, or is C<DESTROY>, C<AUTOLOAD>, or C<CLONE>.

=item * An accessor name that another entry gives to a different foreign key.

=back

=item 3.

If an entry names an C<elective> table that the database lacks, its accessor
is installed anyway. Calling it croaks, saying the table is not present.

=item 4.

If you also call C<accessors>, every other field and single-field foreign key
gets an accessor too, under its default name. A foreign key that you list gets
only the accessor that you listed. If a name you list is the default name of
another field or key, your entry gets the name.

=item 5.

These keywords define the class methods C<qorm_field_accessors()> and
C<qorm_fk_accessors()>, which return the entries as a list. Without the DSL,
define the methods yourself.

=back

=back

=cut

sub field_accessors { _accessor_list(field_accessors => 'qorm_field_accessors', @_) }
sub fk_accessors    { _accessor_list(fk_accessors    => 'qorm_fk_accessors',    @_) }

=pod

=head2 SCHEMA KEYWORDS

These keywords describe the schema to build for a new database. The ORM
still reads its tables from the database.

=over 4

=item schema { my $builder = shift; ... }

=item table NAME => schema { ... }

Describes a table's or view's schema. In an C<orm> block, it describes the
settings, extensions, and SQL to run before and after the tables. The block of
a table or view runs once, the first time the ORM class needs it, such as in
C<new()> or C<build_sql()>. The block in an C<orm> block runs only for schema
building.

    table users => sub {
        omit 'prefs';
        schema {
            my $t = shift;    # a DBIx::QuickORM::SchemaBuilder::Table
            column id    => sub { db_type 'integer'; primary_key; identity };
            column prefs => sub { type 'JSON' };
            $t->add_column(name => {db_type => 'text', not_null => 1});
        };
    };

B<NOTES:>

=over 4

=item 1.

You can write C<schema { ... }> as a statement inside an C<orm> block, a table sub, or a view sub. You can also pass it as the second argument to C<table> or C<view>.

=item 2.

The C<schema> block of an C<orm> block gets a L<DBIx::QuickORM::SchemaBuilder::ORM>. A table's C<schema> block gets a L<DBIx::QuickORM::SchemaBuilder::Table>.

=item 3.

A table may have only one C<schema> block, and cannot have one together with C<schema_sql>.

=back

=item schema_sql dialect => $sql, ..., depends => \@tables

In a table sub, sets the SQL that creates the table, one entry per dialect. For a view, use C<view_sql> instead.

B<Arguments:>

=over 4

=item * dialect => $sql - Required: The SQL for a dialect, keyed by dialect key (L<DBIx::QuickORM::Manual::Dialects/DIALECT KEYS>).

=item * depends => \@tables - Optional: The tables referenced by the SQL. They are created first.

=back

This example uses the L<Extended|DBIx::QuickORM::Manual::DocSchema::Extended> documentation schema.

    table audit_log => sub {
        elective;
        schema_sql
            postgresql => q{
                CREATE TABLE audit_log (
                    logged_at timestamptz NOT NULL,
                    user_id   integer     REFERENCES users (id),
                    action    text        NOT NULL
                )
            },
            depends => ['users'];
        schema_sql any => undef;    # no audit_log elsewhere
    };

B<NOTES:>

=over 4

=item 1.

If a dialect's entry is undef, the schema is built without the table there, and the table must be C<elective>.

=item 2.

If a dialect has no entry, building the schema for it croaks.

=item 3.

You can call it more than once, with different dialects. Croaks if two calls give the same dialect.

=back

=back

=cut

sub schema(&) {
    my ($code) = @_;
    my $frame = [caller];

    # When called for a value, for example in table NAME => schema {...}, schema() returns the block for table() or
    # view() to attach.
    return bless {code => $code, frame => $frame}, 'DBIx::QuickORM::DSL::Schema' if defined wantarray;

    my $block = $BUILDING ? $BUILDING->{block} : '';
    if ($block eq 'orm') {
        my $package = $BUILDING->{package};
        croak "The orm block in $package has two 'schema' blocks" if $ORM_SCHEMAS{$package};
        $ORM_SCHEMAS{$package} = {code => $code, frame => $frame};
        return;
    }
    croak "A 'schema' block goes in an orm block, in a 'table' or 'view' sub, or after a table or view's name" unless $block eq 'table' || $block eq 'view';
    croak "The $block '$BUILDING->{spec}->{name}' has two 'schema' blocks"                         if $BUILDING->{schema} && $BUILDING->{schema}->{code};
    croak "The $block '$BUILDING->{spec}->{name}' has 'schema_sql', so it takes no 'schema' block" if $BUILDING->{schema};
    $BUILDING->{schema} = {code => $code, frame => $frame};
    return;
}

sub schema_sql {
    my @args = @_;
    croak "'schema_sql' is for tables. Inside an orm block's 'schema' block, use 'schema_header' or 'schema_footer'" if $BUILDING && $BUILDING->{block} eq 'orm_schema';
    croak "'schema_sql' is for tables. For a view, write the query with 'view_sql' inside a 'schema' block"          if $BUILDING && $BUILDING->{block} eq 'view';
    croak "'schema_sql' can only be used inside a 'table' sub" unless $BUILDING && $BUILDING->{block} eq 'table';
    my $name = $BUILDING->{spec}->{name};

    require DBIx::QuickORM::Registry::Dialect;
    my ($sql, $opts) = DBIx::QuickORM::Registry::Dialect->dialect_pairs("'schema_sql'", \@args, options => ['depends']);
    croak "'schema_sql' takes 'depends' as an arrayref of table names" if exists($opts->{depends}) && ref($opts->{depends}) ne 'ARRAY';

    my $schema = $BUILDING->{schema} //= {raw => []};
    croak "The $BUILDING->{block} '$name' has a 'schema' block, so it takes no 'schema_sql'" if $schema->{code};
    for my $key (sort keys %$sql) {
        croak "The $BUILDING->{block} '$name' has '$key' in two 'schema_sql' calls" if grep { exists $_->{sql}->{$key} } @{$schema->{raw}};
    }
    push @{$schema->{raw}} => {sql => $sql, depends => [@{$opts->{depends} // []}]};
    return;
}

# Returns the builder for the keywords of a schema block inside an orm block.
sub _orm_schema_building {
    my ($keyword) = @_;
    return $BUILDING->{builder} if $BUILDING && $BUILDING->{block} eq 'orm_schema';
    croak "'$keyword' can only be used inside the 'schema' block of an 'orm' block";
}

=pod

=over 4

=item setting $name => $value

=item extension $name

=item schema_header dialect => $sql, ...

=item schema_footer dialect => $sql, ...

These go in the C<schema> block of an C<orm> block. They add a session
setting, an extension, SQL to run before the tables, and SQL to run after
them. See L<DBIx::QuickORM::SchemaBuilder::ORM> for each.

C<setting> and C<extension> apply to every database that you build the schema
for. If only one database has the setting or the extension, write its statement
in C<schema_header> instead.

B<Arguments:>

=over 4

=item * dialect => $sql - Required: For C<schema_header> and C<schema_footer>, the SQL keyed by dialect key (L<DBIx::QuickORM::Manual::Dialects/DIALECT KEYS>). If a dialect has no entry, or its entry is undef, nothing is added for that dialect.

=back

    orm {
        schema {
            setting client_min_messages => 'warning';
            extension 'citext';
            schema_header postgresql => 'CREATE SCHEMA IF NOT EXISTS archive';
            schema_footer postgresql => q{COMMENT ON TABLE users IS 'People who sign in'};
        };
    };

B<NOTES:>

=over 4

=item 1.

The schema is built in this order: settings, extensions, enums, header, tables and views, then footer.

=back

=back

=cut

sub setting       { _orm_schema_building('setting')->setting(@_);             return }
sub extension     { _orm_schema_building('extension')->extension(@_);         return }
sub schema_header { _orm_schema_building('schema_header')->schema_header(@_); return }
sub schema_footer { _orm_schema_building('schema_footer')->schema_footer(@_); return }

=pod

=over 4

=item view_sql dialect => $query, ..., depends => \@names, columns => \%types

In a view's C<schema> block, sets the view's query for each dialect,
keyed by dialect key (L<DBIx::QuickORM::Manual::Dialects/DIALECT KEYS>).

B<Arguments:>

=over 4

=item * dialect => $query - Required: SQL, a code reference, or undef to build no view for that dialect.

=item * depends => \@names - Optional: The tables and views read by the query. They are created first.

=item * columns => \%types - Optional: The column type of each computed column selected by a handle.

=back

A code reference gets an offline ORM and returns a handle. The handle's
query becomes the view's query:

    view shouted => schema {
        view_sql
            any => sub {
                my $orm = shift;
                $orm->handle('users')->fields({id => 'id', shout => \'upper(name)'});
            },
            depends => ['users'],
            columns => {shout => 'text'};    # a computed column's type
    };

This example uses the L<Extended|DBIx::QuickORM::Manual::DocSchema::Extended> documentation schema.

    view popular_posts => sub {
        pk 'id';
        schema {
            view_sql
                any     => 'SELECT id, title, views FROM posts WHERE views >= 100',
                depends => ['posts'];
        };
    };

=back

=cut

sub view_sql {
    my $building = _building('view_sql');
    require DBIx::QuickORM::SchemaBuilder::View;
    ($building->{view} //= DBIx::QuickORM::SchemaBuilder::View->new(name => $building->{builder}->name))->add_sql(@_);
    return;
}

=pod

=head2 COLUMN AND CONSTRAINT KEYWORDS

These keywords go in a table's C<schema> block or a C<temp_table()> callback.
The options are those accepted by C<add_column()> in
L<DBIx::QuickORM::SchemaBuilder::Table>.

=over 4

=item column $name => sub { ... }

=item column $name => \%options

=item column $name => \$sql

Adds a column. Describe it with a sub that calls the column keywords, with a
hashref of options that have the same names as the keywords, or with a
reference to SQL.

    column id    => sub { db_type 'integer'; primary_key; identity };
    column email => {db_type => 'varchar(255)', unique => 1};
    column note  => \'text COLLATE "C" NOT NULL';

B<NOTES:>

=over 4

=item 1.

In the hashref, give a true value for a keyword that takes no arguments, and an arrayref for C<references>.

=item 2.

The SQL is everything that follows the column's name in C<CREATE TABLE>.

=back

=back

=cut

sub column {
    my ($name, $how) = @_;
    my $building = _table_building('column');
    croak "'column' cannot be used inside another column" if $building->{column};
    croak "'column' takes a name, then a block, a hashref of options, or SQL" unless @_ == 1 || @_ == 2;
    my $opts = $how;
    _in_call(
        [caller],
        'column()',
        sub {
            if (ref($how) eq 'CODE') {
                $opts = {};
                local $building->{column} = {name => $name, opts => $opts};
                $how->();
            }
            $building->{builder}->add_column($name, defined($opts) ? ($opts) : ());
        }
    );
    return;
}

=pod

=over 4

=item db_type $type

=item db_type \%by_dialect

Sets the column type as the database spells it, or one type per dialect,
keyed by dialect key (L<DBIx::QuickORM::Manual::Dialects/DIALECT KEYS>).

    column title => sub { db_type {any_mysql => 'varchar(200)', any => 'text'} };

=item not_null

Makes the column C<NOT NULL>.

    column name => sub { db_type 'text'; not_null };

=item identity

=item identity \%by_dialect

Makes the column an identity column. The database fills it with the next number for each new row. With a
hashref, each dialect gets an identity when its entry is true. The build croaks
if the hash has no entry for the dialect.

    table users => schema {
        column id => sub { db_type 'integer'; primary_key; identity };
    };

    # a number beside a UUID key, and the hash form, choosing per database
    table jobs => schema {
        column id   => sub { type 'UUID';      primary_key };
        column run  => sub { db_type 'bigint'; unique; identity };
        column step => sub { db_type 'bigint'; unique; identity {duckdb => 0, any => 1} };
    };

=item default $value

=item default \$sql

Sets the column's default. If given a plain value, it is quoted. If given a
reference to SQL or an C<sql()> marker, the SQL is used as an expression.

    column views   => sub { db_type 'integer'; default 0 };
    column created => sub { type 'DateTime';   default \'CURRENT_TIMESTAMP' };

=item generated \$sql

Sets the expression that computes the column.

    column slug => sub { db_type 'text'; generated \'lower(title)' };

B<NOTES:>

=over 4

=item 1.

DuckDB, Oracle, and Firebird compute the value when it is read. PostgreSQL, MySQL, MariaDB, SQLite, and SQL Server store it. Exasol has no generated columns, so building the table croaks there.

=back

=item collate $name

=item collate \%by_dialect

Sets the column's collation. Pass a hashref to set one collation per
dialect. An undef entry means the column has no collation on that dialect.

    column code => sub { db_type 'text'; collate 'C' };

=back

=cut

sub db_type  { _column_one(db_type => @_) }
sub not_null { _column_flag(not_null => @_) }

sub identity {
    croak "'identity' takes nothing, or a hashref of dialect => true or false" if @_ > 1;
    _set_column(identity => @_ ? $_[0] : 1);
}
sub default   { _column_one(default   => @_) }
sub generated { _column_one(generated => @_) }
sub collate   { _column_one(collate   => @_) }

=pod

=over 4

=item indexed

=item indexed \%by_dialect

Adds an index on the column. With a hashref, each dialect gets its own index
options, or undef for no index there.

    column title => sub { db_type 'text'; indexed };
    column code  => sub { db_type 'text'; indexed {postgresql => {using => 'hash'}, sqlite => undef} };

=back

=cut

sub indexed {
    croak "'indexed' takes nothing, or a hashref of dialect => index options" if @_ > 1;
    _set_column(indexed => @_ ? $_[0] : 1);
}

=pod

=over 4

=item references $table

=item references $table, $column

=item references $table, $column, {on_delete => $action, on_update => $action}

Adds a foreign key to a column of the other table. Without C<$column>, it
references the column of the same name.

B<Arguments:>

=over 4

=item 1.

$table - Required: The other table.

=item 2.

$column - Optional: The column in the other table. Defaults to this column's name.

=back

=over 4

=item * on_delete => $action - Optional: C<cascade>, C<set null>, C<set default>, C<restrict>, or C<no action>.

=item * on_update => $action - Optional: C<cascade>, C<set null>, C<set default>, C<restrict>, or C<no action>.

=back

DuckDB accepts none of these actions. MySQL, MariaDB, Oracle, and Exasol accept
only some. Building the table croaks for an action that the database does not
accept (L<DBIx::QuickORM::Manual::Dialects/SCHEMA BUILDING>).

    column user_id => sub { db_type 'integer'; references 'users', 'id', {on_delete => 'cascade'} };

=back

=cut

sub references {
    croak "'references' takes a table, then optionally its column and a hashref of 'on_delete' and 'on_update'" unless @_ >= 1 && @_ <= 3;
    _set_column(references => [@_]);
}

=pod

=over 4

=item primary_key

=item primary_key $column

=item primary_key \@columns

In a column, makes the column part of the primary key. Outside a column,
sets the table's primary key.

    column id => sub { db_type 'integer'; primary_key };

This example uses the L<Extended|DBIx::QuickORM::Manual::DocSchema::Extended> documentation schema.

    table post_tags => schema {
        column post_id => {db_type => 'integer',     references => ['posts', 'id']};
        column tag     => {db_type => 'varchar(50)'};

        primary_key ['post_id', 'tag'];
    };

=back

=cut

sub primary_key {
    return _column_flag(primary_key => @_) if $BUILDING && $BUILDING->{column};
    return _on_table([caller], primary_key => 'primary_key', @_);
}

=pod

=over 4

=item unique

=item unique $column

=item unique \@columns => {name => $name}

In a column, makes the column unique. Outside a column, adds a unique
constraint over the given columns.

B<Arguments:>

=over 4

=item * name => $name - Optional: Outside a column, the constraint's name.

=back

    column email => sub { db_type 'varchar(255)'; unique };
    unique ['user_id', 'title'] => {name => 'one_title_per_user'};

=back

=cut

sub unique {
    return _column_flag(unique => @_) if $BUILDING && $BUILDING->{column};
    return _on_table([caller], unique => 'add_unique', @_);
}

=pod

=over 4

=item check \$sql

=item check \$sql => {name => $name}

In a column, adds a check on the column. Outside a column, adds a check on
the table.

B<Arguments:>

=over 4

=item 1.

\$sql - Required: The condition, as SQL or an C<sql()> marker.

=back

=over 4

=item * name => $name - Optional: Outside a column, the constraint's name.

=back

    column views => sub { db_type 'integer'; check \'views >= 0' };
    check \"title <> ''" => {name => 'title_given'};

=back

=cut

sub check {
    return _column_one(check => @_) if $BUILDING && $BUILDING->{column};
    return _on_table([caller], check => 'add_check', @_);
}

=pod

=over 4

=item foreign_key $column => {table => $table}

=item foreign_key \@columns => {table => $table, columns => \@theirs, name => $name, on_delete => $action, on_update => $action}

Adds a foreign key over one or more columns. It references the other
table's columns of the same names, unless C<columns> is given.

B<Arguments:>

=over 4

=item * table => $table - Required: The other table.

=item * columns => \@theirs - Optional: The columns in the other table. Defaults to the same names.

=item * name => $name - Optional: The constraint's name.

=item * on_delete => $action - Optional: C<cascade>, C<set null>, C<set default>, C<restrict>, or C<no action>.

=item * on_update => $action - Optional: C<cascade>, C<set null>, C<set default>, C<restrict>, or C<no action>.

=back

DuckDB accepts none of these actions. MySQL, MariaDB, Oracle, and Exasol accept
only some. Building the table croaks for an action that the database does not
accept (L<DBIx::QuickORM::Manual::Dialects/SCHEMA BUILDING>).

    foreign_key ['post_id', 'tag'] => {table => 'post_tags', on_delete => 'cascade'};

=back

=cut

sub foreign_key {
    croak "Inside a column, write 'references' instead of 'foreign_key'" if $BUILDING && $BUILDING->{column};
    return _on_table([caller], foreign_key => 'add_foreign_key', @_);
}

=pod

=over 4

=item add_index $column

=item add_index \@columns => {name => $name, unique => $bool, using => $type, dialect => \%by_dialect}

Adds an index over one or more columns. C<add_index()> in
L<DBIx::QuickORM::SchemaBuilder::Table> describes the options.

B<Arguments:>

=over 4

=item * name => $name - Optional: The index name. Defaults to the table name with C<_idx_N>.

=item * unique => 1 - Optional: Makes it a unique index.

=item * using => $type - Optional: The index type, or C<\$sql> for everything after C<USING>.

=item * dialect => \%by_dialect - Optional: Options per dialect, merged over the others. Give undef for no index on a dialect, or C<\$sql> for the whole statement.

=back

    add_index ['user_id', 'title'] => {name => 'posts_user_title', unique => 1};

=back

=cut

sub add_index {
    croak "Inside a column, index it with 'indexed'" if $BUILDING && $BUILDING->{column};
    return _on_table([caller], add_index => 'add_index', @_);
}

=pod

=over 4

=item table_options dialect => $sql, ...

Adds SQL to put after the closing parenthesis of the table's C<CREATE TABLE>,
keyed by dialect key (L<DBIx::QuickORM::Manual::Dialects/DIALECT KEYS>). See C<table_options()> in
L<DBIx::QuickORM::SchemaBuilder::Table>.

B<Arguments:>

=over 4

=item * dialect => $sql - Required: The SQL for a dialect. If a dialect has no entry, or its entry is undef, nothing is added for that dialect.

=back

    table posts => schema {
        column id    => sub { db_type 'integer'; primary_key };
        column title => sub { db_type 'text';    not_null };
        table_options any_mysql => 'ROW_FORMAT=COMPRESSED';    # nothing elsewhere
    };

B<NOTES:>

=over 4

=item 1.

You cannot use C<table_options> on a table given by C<schema_sql>. Put the options in its SQL.

=back

=back

=cut

sub table_options {
    croak "'table_options' is for the table. Call it outside the column"                                                       if $BUILDING && $BUILDING->{column};
    croak "Call 'table_options' in the table's 'schema' block. For a table given by 'schema_sql', put the options in that SQL" if $BUILDING && $BUILDING->{block} eq 'table';
    return _on_table([caller], table_options => 'table_options', @_);
}

=pod

=head2 ENUMS

=over 4

=item enum $name => \@values

=item enum $name

=item enum \@values

Defines an enum. In a column, it uses an enum, either by name or as a
one-off enum of the column's own.

B<Arguments:>

=over 4

=item 1.

$name - Required to define or name an enum: The enum's name.

=item 2.

\@values - Required to define an enum: Its values, as distinct plain strings. Given alone in a column, it makes a one-off enum.

=back

    orm {
        enum post_status => [qw/draft published/];

        table posts => schema {
            column status   => sub { enum 'post_status'; not_null; default 'draft' };
            column priority => sub { enum [qw/low high/] };    # this column's own
        };
    };

An enum defined in an C<orm> block always belongs to that ORM class. Outside any
block, it belongs to the closest ORM class at or above the package, such as
C<My::ORM> for C<My::ORM::Enums>. There you can also give another ORM class
before the name:

    package My::ORM::Enums;
    use DBIx::QuickORM::DSL 'enum';

    enum mood => [qw/happy sad/];                    # for My::ORM
    enum 'My::Shop', size => [qw/small large/];      # for My::Shop

    1;

To use an enum of another ORM class in a column, give that class before the
name:

    column size => sub { enum 'My::Shop', 'size' };

B<NOTES:>

=over 4

=item 1.

You can define an enum again with the same values. Croaks if you define it again with different values.

=item 2.

You can define an enum outside any block before its ORM class exists. The first schema build or temporary table that uses a named enum croaks if, by then, no ORM class matches that enum's package.

=back

=back

=cut

sub enum {
    my @args = @_;
    if ($BUILDING && $BUILDING->{column}) {
        croak "Define enums in the orm block or outside any block: enum NAME => \\\@values, then use one with enum NAME" if ref($args[-1]) eq 'ARRAY' && @args > 1;
        return _set_column(enum => $args[0])                                  if @args == 1 && defined($args[0]);
        return _set_column(enum => {namespace => $args[0], name => $args[1]}) if @args == 2 && !grep { !defined($_) || ref($_) } @args;
        croak "'enum' in a column takes an enum's name, a namespace and a name, or an arrayref of values";
    }
    if ($BUILDING && $BUILDING->{block} eq 'orm') {
        croak "Inside an orm block, 'enum' takes a name and an arrayref of values, such as enum mood => [...]" unless @args == 2 && ref($args[1]) eq 'ARRAY';
        _define_enum([caller], $BUILDING->{package}, @args);
        return;
    }
    croak "'enum' can only be used inside a column, in an orm block, or outside any block to define an enum" if $BUILDING;
    _define_enum([caller], @args);
    return;
}

=pod

=head2 TEMPORARY TABLE KEYWORDS

C<use DBIx::QuickORM::DSL ':temp'> imports the column and constraint
keywords, C<enum>, C<fill>, and C<row_class>, for the callback of
C<< $orm->temp_table(sub { ... }) >>:

    use DBIx::QuickORM::DSL ':temp';

    my $titles = $orm->temp_table(sub {
        column id    => sub { db_type 'integer'; primary_key };
        column title => {db_type => 'text', not_null => 1};
        $orm->handle('posts')->fields(['id', 'title']);    # fills the table
    });

    no DBIx::QuickORM::DSL;

B<NOTES:>

=over 4

=item 1.

Import C<:temp> with a C<use> statement of its own, after the package's blocks.

=item 2.

The keywords stay in the package, since the callbacks call them later. End with C<no DBIx::QuickORM::DSL>.

=item 3.

If the callback returns a handle or C<\[$select_sql, @binds]>, the table is filled from it. You do not need to call C<fill>.

=back

=over 4

=item fill $handle

=item fill \[$select_sql, @binds]

Fills the temporary table once it is created. If you pass a handle, the columns
are filled by name. If you pass a C<SELECT>, they are filled by position.

    my $popular = $orm->temp_table(sub {
        column post_id => {db_type => 'integer'};
        column title   => {db_type => 'text'};
        fill \['SELECT id, title FROM posts WHERE views > ?', 100];
    });

=back

=cut

sub fill {
    my $building = _table_building('fill');
    croak "'fill' can only be used in a temp_table() callback" unless $building->{block} eq 'temp' && !$building->{column};
    return _on_table([caller], fill => 'fill', @_);
}

%OURS    = map { $_ => \&{$_} } @EXPORT_OK;
%NAME_OF = map { (refaddr($OURS{$_}) => $_) } keys %OURS;

=pod

=head1 ATTRIBUTES AND METHODS

These class methods return the data declared through the DSL, for tools such
as a schema diff. The examples use this ORM class:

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

B<NOTES:>

=over 4

=item 1.

The data returned is read-only, and its shape may change while the distribution is experimental.

=back

=over 4

=item $spec = DBIx::QuickORM::DSL->orm_spec($package)

Returns a hashref of the arguments set in the package's C<orm> block, or undef if the package has no C<orm> block.
The tables are not included. See C<orm_tables()> for them.

    my $spec = DBIx::QuickORM::DSL->orm_spec('My::Blog');    # {retain_cache => 1}

=item $spec = DBIx::QuickORM::DSL->table_spec($id)

Returns a hashref of the settings declared for a table or view, or undef if
the id is not known.

B<Arguments:>

=over 4

=item 1.

$id - Required: The table class's package, or C<ORM/NAME> for a table in an C<orm> block.

=back

    my $spec = DBIx::QuickORM::DSL->table_spec('My::Blog/users');    # {kind => 'table', name => 'users', omit => ['prefs']}

=item @ids = DBIx::QuickORM::DSL->orm_tables($package)

Returns the ids of the tables and views declared in the package's C<orm> block, in
the order declared.

    my @ids = DBIx::QuickORM::DSL->orm_tables('My::Blog');    # ('My::Blog/users', 'My::Blog/posts')

=back

=cut

sub orm_spec   { $ORM_SPECS{$_[1]} }
sub table_spec { $TABLE_SPECS{$_[1]} }
sub orm_tables { @{$ORM_TABLES{$_[1]} // []} }

=pod

=over 4

=item $spec = DBIx::QuickORM::DSL->orm_schema($package)

Returns the spec from the C<orm> block's C<schema> block, or undef if there
is no C<schema> block. The first call runs the block.

    my $spec = DBIx::QuickORM::DSL->orm_schema('My::Blog');
    # {settings => [], extensions => ['citext'], header => [], footer => []}

=item $schema = DBIx::QuickORM::DSL->table_schema($id)

Returns the schema defined by a table or view, or undef if it has no C<schema>
block or C<schema_sql>. The first call runs its C<schema> block. C<$id> is the
package of the table class, or C<ORM/NAME> for a table in an C<orm> block.

    my $schema = DBIx::QuickORM::DSL->table_schema('My::Blog/posts');
    # {name => 'posts', spec => {columns => [{name => 'id', db_type => 'integer', primary_key => 1}, ...], pk => ['id'], ...}}

    my $none = DBIx::QuickORM::DSL->table_schema('My::Blog/users');    # undef

B<NOTES:>

=over 4

=item 1.

For a table with a C<schema> block, the result has a C<spec> key that holds a L<DBIx::QuickORM::SchemaBuilder::Table> spec. For a view, the result has a C<view> key.

=item 2.

For a table that uses C<schema_sql>, the result has a C<raw> key, with one entry per call in the form C<< {sql => {dialect => $sql}, depends => \@tables} >>.

=back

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
        _in_call($schema->{frame}, 'schema()', sub { $schema->{code}->($builder) });
        $builder->spec;
    };
    return $schema->{spec};
}

sub table_schema {
    my $class     = shift;
    my ($package) = @_;
    my $schema    = $SCHEMA_SPECS{$package} or return undef;
    my $table     = $TABLE_SPECS{$package};
    my $is_view   = $table->{kind} eq 'view';
    my $name      = $table->{name};
    return {name => $name, raw => [map { +{sql => {%{$_->{sql}}}, depends => [@{$_->{depends}}]} } @{$schema->{raw}}]} unless $schema->{code};

    $schema->{built} //= do {
        require DBIx::QuickORM::SchemaBuilder::Table;
        my $builder = DBIx::QuickORM::SchemaBuilder::Table->new(name => $name);
        croak "A 'schema' block cannot run inside another block" if $BUILDING;
        local $BUILDING = {block => 'schema', package => $package, builder => $builder};
        _in_call($schema->{frame}, 'schema()', sub { $schema->{code}->($builder) });
        my $spec = $builder->spec;
        croak "The 'schema' block in $package calls fill(), which is for temporary tables only"                                                           if $builder->_fill;
        croak "The 'schema' block in $package calls row_class(), which is for temporary tables only. Set the row class with row_class() in its table sub" if exists $spec->{row_class};
        croak "$package has 'view_sql', so it is a view. Declare it with 'view' in place of 'table'"                                                      if $BUILDING->{view} && !$is_view;
        croak "$package is a view, and its 'schema' block has no query. Add it with 'view_sql'"                                                           if $is_view          && !$BUILDING->{view};

        croak "The 'schema' block in $package has 'view_sql' and also describes a table. Remove one of the two" if $is_view && ($spec->{pk} || $spec->{table_options} || grep { @$_ } @{$spec}{qw/columns indexes checks uniques foreign_keys/});
        $is_view ? {view => $BUILDING->{view}->spec} : {spec => $spec};
    };
    return {name => $name, %{$schema->{built}}};
}

=pod

=over 4

=item ($name, $values) = DBIx::QuickORM::DSL->enum_values($namespace, $enum, $what)

Returns the name and values of the enum used by a column. Croaks if there is
no such enum.

B<Arguments:>

=over 4

=item 1.

$namespace - Required: The ORM class to look in. Pass undef when C<$enum> includes a namespace or is an arrayref of values.

=item 2.

$enum - Required: The C<enum> value from a column's spec. It is a name, C<< {namespace => $class, name => $name} >>, or C<\@values>.

=item 3.

$what - Required: The start of the error message, such as C<The column 'status' of the table 'posts'>.

=back

    my ($name, $values) = DBIx::QuickORM::DSL->enum_values('My::Blog', 'post_status', "The column 'status'");
    # ('post_status', ['draft', 'published'])

A one-off enum has no name:

    my ($none, $own) = DBIx::QuickORM::DSL->enum_values(undef, [qw/low high/], "The column 'priority'");
    # (undef, ['low', 'high'])

=back

=cut

sub enum_values {
    my $class = shift;
    my ($namespace, $enum, $what) = @_;
    return (undef, [@$enum]) if ref($enum) eq 'ARRAY';

    _place_pending() if @PENDING;
    my ($ns, $name) = ref($enum) eq 'HASH' ? @{$enum}{qw/namespace name/} : ($namespace, $enum);
    croak "$what uses the enum '$name', but only an ORM class has named enums, and this ORM has no class of its own. List the values instead, such as enum => [...]" unless defined $ns;
    my $def = ($ENUMS{$ns} // {})->{$name} or croak "$what uses the enum '$name', but $ns has no enum of that name. Define it in the orm block of $ns with enum $name => [...]";
    return ($name, [@{$def->{values}}]);
}

sub _building {
    my ($keyword) = @_;

    return $BUILDING if $BUILDING && grep { $_ eq $keyword } @{$KEYWORDS{$BUILDING->{block}}};

    my @blocks = map { "'$_'" } grep {
        my $blk = $_;
        grep { $_ eq $keyword } @{$KEYWORDS{$blk}}
    } sort keys %KEYWORDS;
    croak "'$keyword' can only be used inside " . join(' or ' => @blocks);
}

sub _table_building {
    my ($keyword) = @_;
    return $BUILDING if $BUILDING && $BUILDING->{builder} && ($BUILDING->{block} eq 'schema' || $BUILDING->{block} eq 'temp');
    croak "'$keyword' can only be used inside a 'schema' block, or a temp_table() callback with :temp";
}

# Gives a table-level keyword and its arguments to a method of the table's builder.
sub _on_table {
    my ($frame, $keyword, $method, @args) = @_;
    _in_call($frame, "$keyword()", sub { _table_building($keyword)->{builder}->$method(@args) });
    return;
}

sub _column {
    my ($keyword) = @_;
    return $BUILDING->{column} if $BUILDING && $BUILDING->{column};
    croak "'$keyword' can only be used inside a column: column 'name' => sub { $keyword ... }";
}

sub _set_column {
    my ($keyword, $value) = @_;
    my $column = _column($keyword);
    croak "column '$column->{name}' has '$keyword' twice" if exists $column->{opts}->{$keyword};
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

sub _define_enum {
    my ($caller, @args) = @_;
    my $ns = @args == 3 ? shift(@args) : undef;
    my ($name, $values) = @args;
    croak "'enum' takes a name and an arrayref of values, such as enum mood => [...] or enum 'My::ORM', mood => [...]" unless @args == 2 && defined($name) && !ref($name) && length($name) && ref($values) eq 'ARRAY';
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
            # A package may have no file of its own, so only a file that exists and fails to load is an error.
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
    croak "The enum '$def->{name}' at $def->{at} belongs to no ORM class, because neither $def->{package} nor a package above it in its name is an ORM class. Put the ORM class first, as in enum 'My::ORM', $def->{name} => [...]";
}

# The first call in a block defines the method, and every call adds to the list it returns.
sub _accessor_list {
    my ($keyword, $method, @entries) = @_;
    my $building = _building($keyword);

    my $list = $building->{spec}->{$keyword} //= do {
        my @list;
        no strict 'refs';
        no warnings 'redefine';
        *{"$building->{package}\::$method"} = sub { @list };
        \@list;
    };
    push @$list => @entries;
    return;
}

# A string error keeps its own location, and the keyword's call site is appended to it, so an error inside nested
# keywords shows a short trace.
sub _in_call {
    my ($frame, $what, $code) = @_;
    eval { $code->(); 1 } or rethrow_at($frame, $what, $@);
    return;
}

sub _run {
    my ($block, $frame, $code) = @_;
    my $package = $frame->[0];

    _start($block, $package);

    my $spec = {};
    {
        local $BUILDING = {block => $block, package => $package, spec => $spec};
        # called in void context, so a trailing schema block attaches to $BUILDING
        _in_call($frame, "$block()", $code);
    }

    _finish_orm($package, $spec)                   if $block eq 'orm';
    _claim_table($package, $TABLE_SPECS{$package}) if $block eq 'row' && $TABLE_SPECS{$package};

    $RAN{$package}->{$block} = 1;
    _remove($package, @{$TAGS{$block}});

    return;
}

sub _define {
    my ($kind, $frame, $name, @how) = @_;
    my $package   = $frame->[0];
    my ($how)     = @how;
    my $is_schema = blessed($how) && $how->isa('DBIx::QuickORM::DSL::Schema');
    croak "'$kind' takes a name, then optionally a sub or a schema block" unless defined($name) && !ref($name) && length($name) && @how <= 1 && (!@how || $is_schema || ref($how) eq 'CODE');

    my $inline = $BUILDING && $BUILDING->{block} eq 'orm';
    $package = $BUILDING->{package} if $inline;    # the ORM, even when a helper in another package calls this
    my $id = $inline ? "$package/$name" : $package;
    if ($inline) {
        croak "The orm block in $package defines '$name' twice" if $TABLE_SPECS{$id};
    }
    else {
        _start($kind, $package);
    }

    my $spec   = {name => $name, kind => $kind};
    my $schema = $is_schema ? {%$how} : undef;
    if ($how && !$is_schema) {
        local $BUILDING = {block => $kind, package => $package, spec => $spec};
        _in_call($frame, "$kind()", $how);    # called in void context, so a trailing schema block attaches to $BUILDING
        $schema = $BUILDING->{schema};
    }
    croak "The $kind '$name' in $package has both 'omit' and 'default_fields'. Use one of them" if $spec->{omit} && $spec->{default_fields};

    $TABLE_SPECS{$id}  = $spec;
    $SCHEMA_SPECS{$id} = $schema if $schema;

    if ($inline) {
        push @{$ORM_TABLES{$package}} => $id;
        return;
    }

    _claim_table($package, $spec) if $RAN{$package}->{row};
    $RAN{$package}->{$kind} = 1;
    _remove($package, @{$TAGS{$kind}});
    return;
}

# Checks that a block may run in the package, and that its keywords are still the DSL's.
sub _start {
    my ($block, $package) = @_;

    croak "A '$block' cannot be given inside another block"                    if $BUILDING;
    croak "$package is an ORM class, so '$block' belongs inside its orm block" if ($block eq 'table' || $block eq 'view') && $IMPORTED{$package}->{orm};
    croak "'$block' is not imported into $package" unless $IMPORTED{$package}->{$block};
    croak "$package already has its '$block'. A package can have only one" if $RAN{$package}->{$block};

    # A module may define a sub with the name of a keyword before its 'no DBIx::QuickORM::DSL'. That sub replaces the
    # keyword in the glob, and the block's code would then call it. 'no' may have deleted the names already, so the
    # saved globs are checked.
    for my $keyword (@{$TAGS{$block}}) {
        my $globs = $GLOBS{$package}->{$keyword};
        my @names = keys %$globs;
        @names = sort @names if @names > 1;
        for my $name (@names) {
            my $code = *{$globs->{$name}}{CODE};
            next if $code && $code == $OURS{$keyword};
            croak "The DSL keyword '$keyword' in $package, installed as '$name', was replaced or removed before its '$block' ran. " . "Rename the keyword (e.g. $keyword => {-as => 'my_$keyword'}), move any sub named '$name' to another package, " . "or put 'no DBIx::QuickORM::DSL' before that sub";
        }
    }

    return;
}

sub _finish_orm {
    my ($package, $spec) = @_;

    require DBIx::QuickORM::ORM;
    no strict 'refs';
    push @{"$package\::ISA"} => 'DBIx::QuickORM::ORM' unless $package->isa('DBIx::QuickORM::ORM');

    $ORM_SPECS{$package} = $spec;
}

sub _claim_table {
    my ($package, $spec) = @_;

    my $named = $spec->{row_class};
    croak "$package is the row class of the table '$spec->{name}', but its 'row_class' is " . ($named // 'undef') . ". Remove 'row_class' from the table sub" if exists($spec->{row_class}) && !(defined($named) && $named eq $package);
    $spec->{row_class} = $package;

    # Replaces the role's version, which with_role may have composed into the package.
    my $table = $spec->{name};
    no strict 'refs';
    no warnings 'redefine';
    *{"$package\::qorm_single_table"} = sub { $table };
}

sub _code {
    my ($package, $name) = @_;

    no strict 'refs';
    return undef unless exists ${"$package\::"}{$name};
    return *{"$package\::$name"}{CODE};
}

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

no Importer;    # imported functions are not methods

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
