package DBIx::QuickORM::SchemaBuilder::Table;
use strict;
use warnings;

our $VERSION = '0.000042';

use Carp qw/croak/;
use Scalar::Util qw/blessed/;
use DBIx::QuickORM::Util qw/is_sql/;
use DBIx::QuickORM::Registry::Dialect;

use Object::HashBase qw{
    <orm
    <name
    +columns
    +indexes
    +pk
    +row_class
    +built
    +fill
    +checks
    +uniques
    +foreign_keys
    +table_options
};

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::SchemaBuilder::Table - Describe a table: its columns, indexes, and keys.

=head1 DESCRIPTION

A table's C<schema> block is passed this builder (see
L<DBIx::QuickORM::DSL>). Use it to describe the table as plain data, which the
dialect turns into SQL. L<DBIx::QuickORM::SchemaBuilder::Table::Temp>, the
builder returned by C<< $orm->temp_table >>, is a subclass.

=head1 SYNOPSIS

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

    table posts => schema {
        my $t = shift;
        $t->add_column(id      => {db_type => 'integer', primary_key => 1, identity => 1});
        $t->add_column(user_id => {db_type => 'integer', not_null => 1,    references => ['users', 'id']});
        $t->add_column(title   => {db_type => 'text',    not_null => 1});
        $t->add_index('user_id');
    };

B<NOTES:>

=over 4

=item 1.

The DSL column and constraint keywords call these methods.

=item 2.

The methods that change the table return the builder. They croak if called after the table is built.

=back

For more details see L<DBIx::QuickORM::Manual::SchemaBuilding>.

=head1 ATTRIBUTES AND METHODS

=over 4

=item $name = $t->name

Returns the name of the table as a string.

=item $orm = $t->orm

Returns the L<DBIx::QuickORM> object building a temporary table, or undef for any other table.

=back

=cut

my %COLUMN_OPTS = map { $_ => 1 } qw/db_type type not_null primary_key identity unique default check collate generated references indexed enum/;
my %FK_OPTS     = map { $_ => 1 } qw/table columns name on_delete on_update/;
my %INDEX_OPTS  = map { $_ => 1 } qw/name unique using dialect/;
my %ENTRY_OPTS  = map { $_ => 1 } qw/name unique using/;

sub init {
    my $self = shift;
    croak "A table builder needs a 'name'" unless defined($self->{+NAME}) && length($self->{+NAME});
    $self->{+COLUMNS}      = [];
    $self->{+INDEXES}      = [];
    $self->{+CHECKS}       = [];
    $self->{+UNIQUES}      = [];
    $self->{+FOREIGN_KEYS} = [];
}

=pod

=over 4

=item $t->add_column($name, \%options)

=item $t->add_column($name, \$sql)

=item $t->add_field(...)

Adds a column, from options or from SQL.

B<Arguments:>

=over 4

=item 1.

$name - Required: The column's name.

=back

=over 4

=item * db_type => $type - Optional: The type as the database spells it, or C<\%by_dialect>.

=item * type => $type - Optional: A type class. Without C<db_type>, the class decides the column type (L<DBIx::QuickORM::Manual::Dialects/"COLUMN TYPES">).

=item * not_null => 1 - Optional: Makes the column C<NOT NULL>.

=item * primary_key => 1 - Optional: Makes the column part of the primary key, in the order added.

=item * identity => 1 - Optional: Makes it an identity column, which the database numbers (on SQLite through a trigger, unless it is the integer primary key). Give C<\%by_dialect> of true or false values to choose per database. The build croaks if that hash has no entry for the dialect.

=item * unique => 1 - Optional: Makes the column unique.

=item * indexed => 1 - Optional: Adds an index on the column. Give C<\%by_dialect> instead to set C<name>, C<unique>, or C<using> per dialect. In that hash, undef means no index on that dialect, and C<\$sql> is the whole statement.

=item * default => $value - Optional: The column's default, as a value, or as C<\$sql> or C<sql()> for an expression.

=item * generated => \$sql - Optional: The expression that computes the column.

=item * references => [$table, $column, \%actions] - Optional: A foreign key. If you give only C<$table>, the key references the column with the same name in that table.

=item * enum => $name - Optional: An enum's name, or C<\@values> for a one-off enum.

=item * check => \$sql - Optional: A check on the column.

=item * collate => $name - Optional: The column's collation, or C<\%by_dialect> with undef for no collation on a dialect.

=back

    $t->add_column(id      => {db_type => 'integer', primary_key => 1, identity => 1});
    $t->add_column(name    => \'text NOT NULL');
    $t->add_column(prefs   => {type => 'JSON'});
    $t->add_column(created => {type => 'DateTime', not_null => 1, default => \'CURRENT_TIMESTAMP'});

The binds of an C<sql()> marker are written into the SQL as literals:

    use DBIx::QuickORM::Value qw/sql/;

    $t->add_column(status => sql('text NOT NULL DEFAULT ?', 'draft'));    # "status" text NOT NULL DEFAULT 'draft'

B<NOTES:>

=over 4

=item 1.

C<add_field()> is the same method.

=item 2.

The SQL is everything that follows the column's name in C<CREATE TABLE>. When the ORM is offline, it takes the field's type from the first word of the SQL.

=item 3.

A C<\%by_dialect> is keyed by dialect key (L<DBIx::QuickORM::Manual::Dialects/DIALECT KEYS>).

=item 4.

C<enum> cannot be combined with C<db_type> or C<type>, and C<indexed> cannot be combined with C<unique>.

=back

=back

=cut

sub add_field { my $self = shift; $self->add_column(@_) }

sub add_column {
    my $self = shift;
    $self->_check_open('add_column');
    my ($name, $how) = @_;

    croak "add_column() takes the column's name first: add_column('note', \\'text')" if ref($name);
    croak "add_column() needs a column name" unless defined($name) && length($name);
    croak "add_column('$name') takes one hashref of options, or SQL" if @_ > 2;
    croak "The column '$name' is already added"                      if grep { $_->{name} eq $name } @{$self->{+COLUMNS}};

    if (ref($how) eq 'SCALAR' || is_sql($how)) {
        push @{$self->{+COLUMNS}} => {name => $name, sql => $how};
        return $self;
    }
    croak "add_column('$name') takes a hashref of options, \\\$sql, or an sql() marker" . (ref($how) ? '' : ". Write the type as {db_type => '$how'}") if defined($how) && ref($how) ne 'HASH';

    my %opts = %{$how // {}};
    my @bad  = sort grep { !$COLUMN_OPTS{$_} } keys %opts;
    croak "column '$name' got unknown option(s): " . join(', ' => @bad) . ". It takes: " . join(', ' => sort keys %COLUMN_OPTS) if @bad;

    for my $opt (qw/db_type collate identity/) {
        my $value = $opts{$opt};
        next unless ref($value);
        my $plain = $opt eq 'identity' ? 'a true or false value' : 'a string';
        croak "column '$name': '$opt' must be $plain, or a hashref of database => value" unless ref($value) eq 'HASH';
        if (my $why = DBIx::QuickORM::Registry::Dialect->_unknown_key("column '$name': '$opt'", keys %$value)) { croak $why }
    }
    $opts{enum} = $self->_check_enum($name, $opts{enum})                                      if exists $opts{enum};
    croak "column '$name': 'enum' sets the column's type, so it takes no 'db_type' or 'type'" if exists($opts{enum}) && (exists($opts{db_type}) || exists($opts{type}));
    if (my $index = $opts{indexed}) {
        croak "column '$name': a 'unique' column already has an index, so it takes no 'indexed'" if $opts{unique};
        $self->_check_index_dialects("column '$name': 'indexed'", $index)                        if ref $index;
    }
    for my $opt (qw/check generated/) {
        croak "column '$name': '$opt' must be \\\$sql or an sql() marker" if exists($opts{$opt}) && !(ref($opts{$opt}) eq 'SCALAR' || is_sql($opts{$opt}));
    }
    $opts{references} = $self->_check_references($name, $opts{references}) if exists $opts{references};

    push @{$self->{+COLUMNS}} => {%opts, name => $name};
    return $self;
}

=pod

=over 4

=item $t->add_index($column)

=item $t->add_index($column, \%options)

=item $t->add_index(\@columns, \%options)

Adds an index over one column or several.

B<Arguments:>

=over 4

=item * name => $name - Optional: The index name. Defaults to the table name with C<_idx_N>.

=item * unique => 1 - Optional: Makes it a unique index.

=item * using => $type - Optional: The index type, or C<\$sql> for everything after C<USING>.

=item * dialect => \%by_dialect - Optional: Options per dialect, merged over the others. Give undef for no index on a dialect, or C<\$sql> for the whole statement.

=back

    $t->add_index('user_id');
    $t->add_index(['user_id', 'title'], {name => 'posts_user_title', unique => 1});
    $t->add_index('title', {
        dialect => {
            postgresql => {using => \q{gin (to_tsvector('english', title))}},
            sqlite     => undef,
        },
    });

B<NOTES:>

=over 4

=item 1.

C<using> currently works on PostgreSQL, MySQL, and MariaDB. If it is set for any other database, building the table croaks. Other dialects may add support later.

=item 2.

SQL given to C<using> is not checked. The database reports any mistake in it.

=back

=back

=cut

sub add_index {
    my $self = shift;
    $self->_check_open('add_index');
    my ($columns, $opts) = $self->_target(add_index => @_);
    my @bad = sort grep { !$INDEX_OPTS{$_} } keys %$opts;
    croak "add_index() got unknown option(s): " . join(', ' => @bad) . ". It takes 'name', 'unique', 'using', and 'dialect'" if @bad;
    $self->_check_using('add_index()', $opts->{using})                                                                       if exists $opts->{using};
    $self->_check_index_dialects('add_index()', $opts->{dialect})                                                            if exists $opts->{dialect};
    push @{$self->{+INDEXES}} => {%$opts, columns => $columns};
    return $self;
}

=pod

=over 4

=item $t->primary_key($column)

=item $t->primary_key(\@columns)

Sets the primary key, in place of C<< primary_key => 1 >> on columns.

This example uses the L<Extended|DBIx::QuickORM::Manual::DocSchema::Extended> documentation schema.

    $t->primary_key(['post_id', 'tag']);

=back

=cut

sub primary_key {
    my $self = shift;
    $self->_check_open('primary_key');
    croak "primary_key() takes one column name or an arrayref of them" unless @_ == 1;
    my ($columns) = $self->_target(primary_key => @_);
    $self->{+PK} = $columns;
    return $self;
}

=pod

=over 4

=item $t->row_class($class)

=item $t->row_class(undef)

Sets the temporary table's row class. Pass undef to get rows as hashrefs. If the
table has a primary key, they are the row cache's own hashrefs, so never change
them.

    my $temp = $orm->temp_table(sub {
        my $t = shift;
        $t->add_column(id => {db_type => 'integer'});
        $t->row_class(undef);
    });

B<NOTES:>

=over 4

=item 1.

This works for temporary tables only. Calling it in a C<schema> block croaks.

=back

=back

=cut

sub row_class {
    my $self = shift;
    $self->_check_open('row_class');
    croak "row_class() takes one class name or undef" unless @_ == 1;
    $self->{+ROW_CLASS} = $_[0];
    return $self;
}

=pod

=over 4

=item $t->add_check(\$sql)

=item $t->add_check(\$sql, {name => $name})

Adds a C<CHECK> on the table.

B<Arguments:>

=over 4

=item 1.

\$sql - Required: The check expression, as C<\$sql> or an C<sql()> marker.

=back

=over 4

=item * name => $name - Optional: The constraint's name.

=back

    $t->add_check(\'views >= 0');                                     # CHECK (views >= 0)
    $t->add_check(sql('title <> ?', ''), {name => 'title_given'});    # CONSTRAINT "title_given" CHECK (title <> '')

=back

=cut

sub add_check {
    my $self = shift;
    $self->_check_open('add_check');
    my ($sql, $opts) = @_;
    croak "add_check() takes \\\$sql or an sql() marker, then an optional hashref of options" unless (ref($sql) eq 'SCALAR' || is_sql($sql)) && @_ <= 2;
    $opts = $self->_options(add_check => $opts);
    my @bad = sort grep { $_ ne 'name' } keys %$opts;
    croak "add_check() got unknown option(s): " . join(', ' => @bad) . ". It takes 'name'" if @bad;
    push @{$self->{+CHECKS}} => {%$opts, sql => $sql};
    return $self;
}

=pod

=over 4

=item $t->add_unique($column)

=item $t->add_unique(\@columns, {name => $name})

Adds a C<UNIQUE> constraint over the columns.

B<Arguments:>

=over 4

=item 1.

$column - Required: A column name, or an arrayref of them.

=back

=over 4

=item * name => $name - Optional: The constraint's name.

=back

    $t->add_unique(['user_id', 'title'], {name => 'one_title_per_user'});

=back

=cut

sub add_unique {
    my $self = shift;
    $self->_check_open('add_unique');
    my ($columns, $opts) = $self->_target(add_unique => @_);
    my @bad = sort grep { $_ ne 'name' } keys %$opts;
    croak "add_unique() got unknown option(s): " . join(', ' => @bad) . ". It takes 'name'" if @bad;
    push @{$self->{+UNIQUES}} => {%$opts, columns => $columns};
    return $self;
}

=pod

=over 4

=item $t->add_foreign_key($column, {table => $table})

=item $t->add_foreign_key(\@columns, {table => $table, columns => \@theirs, name => $name, on_delete => $action, on_update => $action})

Adds a foreign key over one column or several.

B<Arguments:>

=over 4

=item * table => $table - Required: The other table.

=item * columns => \@theirs - Optional: The columns in the other table. Defaults to the same names.

=item * name => $name - Optional: The constraint's name.

=item * on_delete => $action - Optional: C<cascade>, C<set null>, C<set default>, C<restrict>, or C<no action>.

=item * on_update => $action - Optional: C<cascade>, C<set null>, C<set default>, C<restrict>, or C<no action>.

=back

    $t->add_foreign_key('user_id', {
        table     => 'users',
        columns   => ['id'],
        on_delete => 'cascade',
    });

B<NOTES:>

=over 4

=item 1.

DuckDB has no foreign key actions. MySQL, MariaDB, Oracle, and Exasol have only some. Building the table croaks for an action that the database does not have (L<DBIx::QuickORM::Manual::Dialects/SCHEMA BUILDING>).

=back

=back

=cut

sub add_foreign_key {
    my $self = shift;
    $self->_check_open('add_foreign_key');
    my ($columns, $opts) = $self->_target(add_foreign_key => @_);
    my @bad = sort grep { !$FK_OPTS{$_} } keys %$opts;
    croak "add_foreign_key() got unknown option(s): " . join(', ' => @bad) . ". It takes 'table', 'columns', 'name', 'on_delete', and 'on_update'" if @bad;
    my %fk    = %$opts;
    my $table = delete $fk{table};
    croak "add_foreign_key() needs the other table: {table => \$name}" unless defined($table) && !ref($table) && length($table);
    my $theirs = exists($fk{columns}) ? (ref($fk{columns}) eq 'ARRAY' ? [@{$fk{columns}}] : [$fk{columns}]) : [@$columns];
    delete $fk{columns};
    croak "add_foreign_key() needs as many of the other table's columns as its own" unless @$theirs == @$columns;
    push @{$self->{+FOREIGN_KEYS}} => {%fk, columns => $columns, table => $table, their_columns => $theirs};
    return $self;
}

=pod

=over 4

=item $t->table_options(dialect => $sql, ...)

Adds SQL to put after the closing parenthesis of the table's C<CREATE TABLE>,
per dialect.

B<Arguments:>

=over 4

=item * dialect => $sql - Required: The SQL for a dialect, keyed by dialect key (L<DBIx::QuickORM::Manual::Dialects/DIALECT KEYS>).

=back

    $t->table_options(
        any_mysql  => 'ROW_FORMAT=COMPRESSED',
        postgresql => 'WITH (fillfactor = 70)',
    );    # nothing on the other databases

B<NOTES:>

=over 4

=item 1.

If a dialect has no entry, or its entry is undef, nothing is added for that dialect.

=item 2.

Several calls add up, in the order given. The entry for each dialect is chosen separately from each call's arguments.

=item 3.

The SQL is not checked. The database reports any mistake in it.

=back

=back

=cut

sub table_options {
    my $self = shift;
    $self->_check_open('table_options');
    my ($sql) = DBIx::QuickORM::Registry::Dialect->dialect_pairs('table_options()', [@_]);
    push @{$self->{+TABLE_OPTIONS} //= []} => $sql;
    return $self;
}

=pod

=over 4

=item $t->fill($handle)

=item $t->fill(\[$select_sql, @binds])

Fills the temporary table from the query once it is created.

    my $names = $orm->temp_table(sub {
        my $t = shift;
        $t->add_column(id   => {db_type => 'integer', primary_key => 1});
        $t->add_column(name => {db_type => 'text'});
        $t->fill($orm->handle('users')->fields(['name']));    # the primary key is selected too
    });

A C<SELECT> fills the columns by position, in the order added:

    my $popular = $orm->temp_table(sub {
        my $t = shift;
        $t->add_column(post_id => {db_type => 'integer'});
        $t->add_column(title   => {db_type => 'text'});
        $t->fill(\['SELECT id, title FROM posts WHERE views > ?', 10]);
    });

B<NOTES:>

=over 4

=item 1.

This works for temporary tables only. Calling it in a C<schema> block croaks.

=item 2.

A handle fills the columns by name. Each field it selects must be a column.

=item 3.

Croaks if given a join, or a handle over SQL without C<fields>. Give a C<SELECT> instead.

=back

=back

=cut

sub fill {
    my $self = shift;
    $self->_check_open('fill');
    croak "fill() takes one handle or \\[\$select_sql, \@binds]" unless @_ == 1 && ref($_[0]);
    croak "fill() was called already" if $self->{+FILL};
    $self->{+FILL} = $_[0];
    return $self;
}

=pod

=over 4

=item $spec = $t->spec

Returns the description as plain data, which the dialect turns into SQL.

    my $t = DBIx::QuickORM::SchemaBuilder::Table->new(name => 'tags');
    $t->add_column(name => {db_type => 'text'});
    $t->primary_key('name');

    my $spec = $t->spec;    # {columns => [{name => 'name', db_type => 'text'}], pk => ['name'], indexes => [], ...}

B<NOTES:>

=over 4

=item 1.

The spec holds C<columns>, C<indexes>, C<pk>, C<checks>, C<uniques>, and C<foreign_keys>. It holds C<row_class> once it is set, and C<table_options> once C<table_options()> is called.

=item 2.

Croaks if the primary key is set both with C<primary_key()> and with C<< primary_key => 1 >> on a column. Also croaks if a constraint uses a column that was not added.

=back

=back

=cut

sub spec {
    my $self    = shift;
    my @columns = @{$self->{+COLUMNS}};
    my @marked  = map { $_->{name} } grep { $_->{primary_key} } @columns;
    croak "The table '$self->{+NAME}' has its primary key both in primary_key() and in the 'primary_key' of a column. Use only one of them" if @marked && $self->{+PK};
    my $pk    = $self->{+PK} // (@marked ? \@marked : undef);
    my %named = map { ($_->{name} => 1) } @columns;
    for my $c (@{$pk // []}, map { @{$_->{columns}} } @{$self->{+INDEXES}}, @{$self->{+UNIQUES}}, @{$self->{+FOREIGN_KEYS}}) {
        croak "The table '$self->{+NAME}' uses the column '$c' in a key or an index, but has no column of that name" unless $named{$c};
    }
    return {
        columns      => [map { +{%$_, (ref($_->{references}) ? (references => {%{$_->{references}}}) : ())} } @columns],
        indexes      => [map { +{%$_, columns => [@{$_->{columns}}]} } @{$self->{+INDEXES}}],
        pk           => $pk ? [@$pk] : undef,
        checks       => [map { +{%$_} } @{$self->{+CHECKS}}],
        uniques      => [map { +{%$_, columns => [@{$_->{columns}}]} } @{$self->{+UNIQUES}}],
        foreign_keys => [map { +{%$_, columns => [@{$_->{columns}}], their_columns => [@{$_->{their_columns}}]} } @{$self->{+FOREIGN_KEYS}}],
        (exists($self->{+ROW_CLASS}) ? (row_class     => $self->{+ROW_CLASS})                         : ()),
        ($self->{+TABLE_OPTIONS}     ? (table_options => [map { +{%$_} } @{$self->{+TABLE_OPTIONS}}]) : ()),
    };
}

sub _target {
    my $self = shift;
    my ($method, $target, $opts, @extra) = @_;
    croak "$method() takes one column or an arrayref of columns, then an optional hashref of options" if @extra;
    my @columns = ref($target) eq 'ARRAY' ? @$target : (defined($target) && !ref($target) && length($target)) ? ($target) : croak "$method() needs a column name or an arrayref of them";
    croak "$method() needs at least one column" unless @columns;
    croak "$method() takes column names as plain strings" if grep { !defined($_) || ref($_) || !length($_) } @columns;
    return (\@columns, $self->_options($method, $opts));
}

sub _options {
    my $self = shift;
    my ($method, $opts) = @_;
    return {}                                        unless defined $opts;
    croak "$method() takes its options as a hashref" unless ref($opts) eq 'HASH';
    return {%$opts};
}

sub _check_enum {
    my $self = shift;
    my ($column, $enum) = @_;
    if (ref($enum) eq 'ARRAY') {
        my %seen;
        croak "column '$column': 'enum' values must be distinct plain strings" if !@$enum || grep { !defined($_) || ref($_) || $seen{$_}++ } @$enum;
        return [@$enum];
    }
    if (ref($enum) eq 'HASH') {
        my ($ns, $name) = @{$enum}{qw/namespace name/};
        croak "column '$column': 'enum' as a hashref is {namespace => \$class, name => \$name}" unless keys(%$enum) == 2 && defined($ns) && defined($name) && !ref($ns) && !ref($name);
        return {namespace => $ns, name => $name};
    }
    croak "column '$column': 'enum' takes an enum's name or an arrayref of values" unless defined($enum) && !ref($enum) && length($enum);
    return $enum;
}

sub _check_references {
    my $self = shift;
    my ($column, $refs) = @_;
    my @args = ref($refs) eq 'ARRAY'    ? @$refs     : ($refs);
    my $opts = ref($args[-1]) eq 'HASH' ? pop(@args) : {};
    my ($table, $their, @extra) = @args;
    croak "column '$column': 'references' takes a table, then optionally its column and a hashref of 'on_delete' and 'on_update'" if @extra || !(defined($table) && !ref($table) && length($table)) || (defined($their) && (ref($their) || !length($their)));
    my @bad = sort grep { $_ ne 'on_delete' && $_ ne 'on_update' } keys %$opts;
    croak "column '$column': 'references' got unknown option(s): " . join(', ' => @bad) . ". It takes 'on_delete' and 'on_update'" if @bad;
    return {%$opts, table => $table, column => $their // $column};
}

sub _check_using {
    my $self = shift;
    my ($what, $using) = @_;
    return if ref($using) eq 'SCALAR' || (defined($using) && $using =~ m/^\w+\z/);
    croak "$what: 'using' must be an index type name, such as 'btree', or a reference to the SQL that follows USING";
}

sub _check_index_dialects {
    my $self = shift;
    my ($what, $by) = @_;
    croak "$what must be 1, or a hashref of dialect => index options, undef, or a reference to the index's SQL" unless ref($by) eq 'HASH';
    if (my $why = DBIx::QuickORM::Registry::Dialect->_unknown_key($what, keys %$by)) { croak $why }
    for my $key (sort keys %$by) {
        my $entry = $by->{$key};
        next if !defined($entry) || ref($entry) eq 'SCALAR';
        croak "$what: the '$key' entry must be an options hash, undef, or a reference to the index's SQL" unless ref($entry) eq 'HASH';
        my @bad = sort grep { !$ENTRY_OPTS{$_} } keys %$entry;
        croak "$what: the '$key' entry got unknown option(s): " . join(', ' => @bad) . ". It takes 'name', 'unique', and 'using'" if @bad;
        $self->_check_using("$what: the '$key' entry", $entry->{using})                                                           if exists $entry->{using};
    }
    return;
}

sub _check_open {
    my $self = shift;
    my ($method) = @_;
    croak "$method() cannot change a table that was built already" if $self->{+BUILT};
}

sub _fill { $_[0]->{+FILL} }

sub _finish {
    my $self = shift;
    my ($create) = @_;
    croak "This table builder was built already" if $self->{+BUILT};
    croak "The table '$self->{+NAME}' needs at least one column" unless @{$self->{+COLUMNS}};
    my $out = $create->();
    $self->{+BUILT} = 1;
    return $out;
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
