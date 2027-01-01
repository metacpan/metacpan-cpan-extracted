package DBIx::QuickORM::Process::BuildSchema;
use strict;
use warnings;

our $VERSION = '0.000042';

use Carp qw/croak/;
use Scalar::Util qw/blessed/;
use DBIx::QuickORM::Process::TypeMapper;

use Object::HashBase qw{
    <dialect
    <tables
    <types
    <orm
    <pretty
    <namespace
    +enums
    +resolved
    +handle_views
    +items
    <column_types
    +type_mapper
};

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Process::BuildSchema - Turn table definitions into the SQL that creates them.

=head1 DESCRIPTION

This module is internal to this distribution. It does the schema building behind C<build_sql()> in L<DBIx::QuickORM::ORM>.

=head1 ATTRIBUTES AND METHODS

=over 4

=item $dialect = $build->dialect

Returns the L<DBIx::QuickORM::Dialect> the SQL is written for.

B<NOTES:>

=over 4

=item 1.

The C<dialect> argument to C<new()> is required.

=back

=item \@tables = $build->tables

Returns an arrayref of the table and view definitions to build.

B<NOTES:>

=over 4

=item 1.

The C<tables> argument to C<new()> is required.

=item 2.

Each entry is C<< {name => $name, spec => \%spec} >> from a C<schema> block, C<< {name => $name, view => \%view} >> from a block that sets C<view_sql>, or C<< {name => $name, raw => \@entries} >> from C<schema_sql>.

=back

=item \%spec = $build->orm

Returns the C<spec()> hashref of the C<orm> block's C<schema> block (L<DBIx::QuickORM::SchemaBuilder::ORM>), or undef if the C<orm> block has no C<schema> block. The hashref holds the settings, extensions, C<header>, and C<footer>.

=item $class = $build->namespace

Returns the name of the ORM class that defines the named enums a column can use with C<enum>, or undef if it was not set.

=item $bool = $build->pretty

Returns true if each column and constraint is written on a line of its own.

=item $class = $build->types

Returns the name of the class whose C<require_type()> loads field types. The default is L<DBIx::QuickORM>.

=item \%types = $build->column_types

Returns the C<column_types> hashref given to C<new()>, or undef. It holds the changes made by one ORM (L<DBIx::QuickORM/CONSTRUCTION>).

=back

=cut

sub init {
    my $self = shift;
    croak "'dialect' is required"                  unless $self->{+DIALECT};
    croak "'tables' must be an arrayref of tables" unless ref($self->{+TABLES}) eq 'ARRAY';
    $self->{+TYPES} //= do { require DBIx::QuickORM; 'DBIx::QuickORM' };
    $self->{+TYPE_MAPPER} = DBIx::QuickORM::Process::TypeMapper->new(dialect => $self->{+DIALECT}, column_types => $self->{+COLUMN_TYPES});
    $self->{+ENUMS}       = {};
}

=pod

=over 4

=item @sql = $build->statements

=item @groups = $build->groups

C<statements()> returns the statements in the order they must run. C<groups()>
returns the same statements as arrayrefs, in groups. The order is:

=over 4

=item 1.

The settings, extensions, named enums, and C<header> of the C<orm> block.

=item 2.

Each table, with its one-off enums, sequences, and indexes.

=item 3.

The foreign keys that are added after every table is created.

=item 4.

Each view.

=item 5.

The C<footer> of the C<orm> block.

=back

B<NOTES:>

=over 4

=item 1.

A table comes after the tables that its foreign keys reference. A view comes after the views that it reads.

=item 2.

When tables reference each other, foreign keys to a table that does not exist yet are added with C<ALTER TABLE> after every table is created. On SQLite they are part of C<CREATE TABLE>, because SQLite accepts them there. DuckDB supports neither, so building croaks there.

=item 3.

Croaks in these cases:

=over 4

=item * A table is defined twice.

=item * A type, a collation, or raw SQL is missing for the database.

=item * A column uses an enum that is not defined, or two enums with the same name have different values.

=item * Raw SQL tables or views form a cycle.

=back

=back

=back

=cut

sub statements {
    my $self = shift;
    return map { @$_ } $self->groups;
}

sub groups {
    my $self    = shift;
    my $dialect = $self->{+DIALECT};
    my $early   = $dialect->supports_early_fks;

    # What is not created yet, with what each depends on.
    my ($tables, $views) = $self->_items;
    my %left = map { $_ => $tables->{$_}->{depends} } keys %$tables;
    my %fks  = map { $_->{name} => [$self->_foreign_keys($_->{spec})] } grep { $_->{spec} } values %$tables;
    $left{$_} = [map { $_->{table} } @{$fks{$_}}] for keys %fks;

    # Create whatever has its dependencies in place. When nothing does, the tables left include a cycle, so one
    # builder table among them is created first. It adds its foreign keys to the others later, unless the database
    # accepts a key to a table that does not exist yet.
    my (@tables, @alter);
    while (%left) {
        my @ready = $self->_ready(\%left);
        @ready = (grep { $fks{$_} } sort keys %left)[0] unless @ready;
        croak "The tables " . join(', ' => map { "'$_'" } sort keys %left) . " depend on each other, and raw SQL tables cannot add their keys later" unless @ready;

        for my $name (@ready) {
            delete $left{$name};
            my $t = $tables->{$name};
            unless ($t->{spec}) { push @tables => [$t->{sql}]; next }

            my @now   = grep { $early || !$left{$_->{table}} } @{$fks{$name}};
            my @later = grep { !$early && $left{$_->{table}} } @{$fks{$name}};
            my $spec  = $self->_resolve($t->{spec}, $name);
            push @tables => [(map { $dialect->create_enum_sql(@$_) } @{$spec->{enums}}), $dialect->create_table_sql($name, $spec, foreign_keys => \@now, pretty => $self->{+PRETTY})];
            push @alter  => map { $dialect->add_foreign_key_sql($name, $_) } @later;
        }
    }

    my ($before, $after) = $self->_orm_statements;
    return grep { @$_ } ($before, @tables, \@alter, (map { [$_] } $self->_view_statements($views)), $after);
}

# Given the names not created yet, each with the names it depends on, returns those that can be created next.
sub _ready {
    my $self = shift;
    my ($left) = @_;
    return grep {
        my $n = $_;
        !grep { $left->{$_} && $_ ne $n } @{$left->{$n}}
    } sort keys %$left;
}

=pod

=over 4

=item @sql = $build->enum_statements

Returns the statements that create the named enums used by the tables, sorted by name.

=back

=cut

sub enum_statements {
    my $self = shift;
    my ($tables) = $self->_items;
    $self->_resolve($_->{spec}, $_->{name}) for grep { $_->{spec} } map { $tables->{$_} } sort keys %$tables;
    return $self->_enum_sql;
}

sub _enum_sql {
    my $self  = shift;
    my $enums = $self->{+ENUMS};
    return map { $self->{+DIALECT}->create_enum_sql($_, $enums->{$_}) } sort keys %$enums;
}

sub _items {
    my $self = shift;
    return @{$self->{+ITEMS} //= [$self->_pick_items]};
}

sub _pick_items {
    my $self    = shift;
    my $dialect = $self->{+DIALECT};
    my $on      = "the " . $dialect->name . " dialect";

    my (%tables, %views, %seen);
    for my $t (@{$self->{+TABLES}}) {
        my $name = $t->{name};
        croak "The table '$name' is defined twice" if $seen{$name}++;

        if ($t->{spec}) {
            $tables{$name} = $t;
            next;
        }

        my ($kind,  $entries) = $t->{view} ? ('view', $t->{view}->{entries}) : ('table', $t->{raw});
        my ($entry, $sql)     = $self->_pick_entry($entries) or croak "The $kind '$name' has no SQL for $on. Add SQL for this dialect, or add '" . lc($dialect->name) . " => undef' to leave the $kind out there";
        next unless defined $sql;                  # not on this dialect
        $sql = $$sql if ref($sql) eq 'SCALAR';
        $sql =~ s/\s*;?\s*\z// unless ref $sql;    # a heredoc ends in a newline

        if ($kind eq 'view') {
            $views{$name} = {sql => $sql, depends => $entry->{depends}, columns => $entry->{columns}};
        }
        else {
            $tables{$name} = {name => $name, sql => $sql, depends => $entry->{depends}};
        }
    }

    return (\%tables, \%views);
}

sub _pick_entry {
    my $self = shift;
    my ($entries) = @_;
    for my $key ($self->{+DIALECT}->db_type_keys) {
        for my $entry (@$entries) {
            return ($entry, $entry->{sql}->{$key}) if exists $entry->{sql}->{$key};
        }
    }
    return;
}

sub _orm_statements {
    my $self    = shift;
    my $dialect = $self->{+DIALECT};
    my $orm     = $self->{+ORM} // {};

    my @before = (
        (map { $dialect->setting_sql(@$_) } @{$orm->{settings}    // []}),
        (map { $dialect->extension_sql($_) } @{$orm->{extensions} // []}),
        $self->_enum_sql,
    );
    # A dialect with no entry skips it: such SQL is for other databases only.
    my $pick = sub {
        map {
            my (undef, $sql) = $dialect->pick_entry($_);
            defined($sql) ? (ref($sql) ? $$sql : $sql) =~ s/\s*;?\s*\z//r : ();
        } @_;
    };
    push @before => $pick->(@{$orm->{header} // []});
    return (\@before, [$pick->(@{$orm->{footer} // []})]);
}

sub _view_statements {
    my $self    = shift;
    my ($views) = @_;
    my $dialect = $self->{+DIALECT};

    my @sql;
    for my $name ($self->_view_order($views)) {
        my $sql = $views->{$name}->{sql};
        if (ref($sql) eq 'CODE') {
            $self->map_tables unless $self->{+HANDLE_VIEWS};
            $sql = $self->{+HANDLE_VIEWS}->{$name};
        }
        push @sql => $dialect->create_view_sql($name, $sql);
    }

    return @sql;
}

sub _view_order {
    my $self    = shift;
    my ($views) = @_;
    my %left    = map { $_ => $views->{$_}->{depends} } keys %$views;
    my @order;
    while (%left) {
        my @ready = $self->_ready(\%left) or croak "The views " . join(', ' => map { "'$_'" } sort keys %left) . " depend on each other";
        push @order => @ready;
        delete @left{@ready};
    }
    return @order;
}

=pod

=over 4

=item \%tables = $build->map_tables

Returns the tables of the L<DBIx::QuickORM::Map> described by the definitions, before the ORM's setup.

B<NOTES:>

=over 4

=item 1.

The result holds a record for each table defined by a C<schema> block and each view built from a handle. Tables and views given as SQL are left out.

=item 2.

Each field gets the facts that C<field_facts()> on the dialect returns for its type. Its C<db_fills> and C<db_refuses_value> facts come from the column's default, identity, or generated expression, and C<db_fills_after_insert> marks a column that SQLite numbers with a trigger. On MySQL and MariaDB, an identity column also gets C<< auto_increment => 1 >>.

=item 3.

If a column is given as SQL, its field gets the facts of the type the SQL starts with, and no fill facts.

=item 4.

A view's field gets the facts of the source field it selects, or of its type in the view's C<columns>. Croaks for any other view field.

=item 5.

A unique index is a unique key of its table, as it is in a scan. One given as SQL is left out.

=back

=back

=cut

sub map_tables {
    my $self = shift;

    my ($items, $all_views) = $self->_items;
    my %views = map { ref($all_views->{$_}->{sql}) eq 'CODE' ? ($_ => $all_views->{$_}) : () } keys %$all_views;

    my %tables;
    for my $t (values %$items) {
        next unless $t->{spec};
        $tables{$t->{name}} = $self->_table_record($t->{name}, $self->_resolve($t->{spec}, $t->{name}));
    }

    $self->{+HANDLE_VIEWS} = {};
    for my $name ($self->_view_order(\%views)) {
        my ($select, $record) = $self->_handle_view($name, $views{$name}, \%tables);
        $self->{+HANDLE_VIEWS}->{$name} = $select;
        $tables{$name} = $record;
    }

    return \%tables;
}

sub _table_record {
    my $self = shift;
    my ($name, $spec) = @_;
    my $dialect = $self->{+DIALECT};
    my $rowid   = $dialect->rowid_alias($spec) // '';
    my %after   = map { $_ => 1 } $dialect->fills_after_insert($spec);

    my (%fields, $unlisted);
    for my $f (@{$spec->{columns}}) {
        if (exists $f->{sql}) {
            my $sql = $dialect->_literal_sql($f->{sql});
            my ($type) = $sql =~ m/^\s*(\w+(?:\s*\([^)]*\))?)/;
            $fields{$f->{name}} = {%{$dialect->field_facts($type // '')}, table => $name, name => $f->{name}};
            $unlisted ||= $sql =~ m/\bUNIQUE\b/i;
            next;
        }
        my $fills   = exists($f->{default}) || $f->{identity} || defined($f->{generated}) || $f->{name} eq $rowid;
        my $refuses = defined($f->{generated});
        # a MySQL-family dialect marks it auto_increment, so its insert id is trusted
        my $auto = $f->{identity} ? 1 : undef;
        $fields{$f->{name}} = {%{$dialect->field_facts($f->{db_type}, undef, $fills, $refuses, $after{$f->{name}}, $auto)}, table => $name, name => $f->{name}};
    }

    # A unique index is a unique key too, as in a scan. One given as SQL only marks the table, since its fields are not
    # known.
    my @all     = $dialect->_dialect_indexes($name, $spec);
    my @indexes = grep { $_->{unique} && !ref $_->{using} } @all;
    $unlisted ||= grep { defined($_->{sql}) ? $_->{sql} =~ m/\bUNIQUE\b/i : $_->{unique} && ref $_->{using} } @all;

    my $pk     = $spec->{pk} ? [@{$spec->{pk}}]        : undef;
    my $pk_key = $pk         ? join("\0" => sort @$pk) : '';
    my (%seen, @unique);
    for my $u ((map { [$_->{name}] } grep { $_->{unique} } @{$spec->{columns}}), (map { $_->{columns} } @{$spec->{uniques} // []}, @indexes)) {
        my @sorted = sort @$u;
        my $key    = join "\0" => @sorted;
        next if $key eq $pk_key || $seen{$key}++;
        push @unique => \@sorted;
    }

    my %fk;
    for my $fk ($self->_foreign_keys($spec)) {
        push @{$fk{$fk->{table}}} => {map { ($fk->{columns}->[$_] => $fk->{their_columns}->[$_]) } 0 .. $#{$fk->{columns}}};
    }

    return {fields => \%fields, pk => $pk, unique => \@unique, fk => \%fk, $unlisted ? (unlisted_unique => 1) : ()};
}

sub _handle_view {
    my $self = shift;
    my ($name, $view, $tables) = @_;

    require DBIx::QuickORM::Map;
    my $map   = DBIx::QuickORM::Map->new(tables => $tables);
    my $class = $self->{+TYPES};
    my $orm   = $class->new(_offline => {dialect => $self->{+DIALECT}, db_map => $map}, _internal => 1, $class->isa('DBIx::QuickORM::ORM') ? () : (row_class => undef));

    my $h = $view->{sql}->($orm);
    croak "The code reference of the view '$name' must return a handle made from the ORM that is passed to it" unless blessed($h) && $h->isa('DBIx::QuickORM::Handle');
    my $source = $h->source;
    croak "The view '$name' is built from a handle on SQL, so the types of its columns are not known. Write the view as SQL instead" if $source->isa('DBIx::QuickORM::Source::Query');

    my ($src, $sql, $binds) = $orm->_temp_select(view_sql => $h, 0);
    my $select = $orm->connection->inline_binds($src, $sql, $binds);

    my %request = $h->_select_request;
    my $fields  = $request{fields};
    my %columns = ref($fields) eq 'HASH' ? %$fields : map { ($_ => $_) } @$fields;
    my $records = $source->field_records;
    my $types   = $view->{columns} // {};

    my (%record, @missing);
    for my $column (sort keys %columns) {
        my $expr = $columns{$column};
        my %rec;
        if (defined $types->{$column}) {
            %rec = %{$self->{+DIALECT}->field_facts($types->{$column})};
        }
        elsif (!ref($expr) && $records->{$expr}) {
            %rec = %{$records->{$expr}};
            delete @rec{qw/db_fills db_refuses_value db_fills_after_insert auto_increment orm_type passthrough format generate/};
        }
        else {
            push @missing => $column;
            next;
        }
        $record{$column} = {%rec, table => $name, name => $column};
    }
    croak "The view '$name' selects values that are not plain columns of a table, so their types are not known: " . join(', ' => map { "'$_'" } @missing) . ". Set each type in 'columns', such as columns => {$missing[0] => 'integer'}" if @missing;

    return ($select, {fields => \%record, pk => undef, unique => [], fk => {}, view => 1});
}

sub _foreign_keys {
    my $self = shift;
    my ($spec) = @_;
    my @fks;
    for my $column (grep { $_->{references} } @{$spec->{columns}}) {
        my $refs = $column->{references};
        push @fks => {columns => [$column->{name}], table => $refs->{table}, their_columns => [$refs->{column}], map { exists($refs->{$_}) ? ($_ => $refs->{$_}) : () } qw/on_delete on_update/};
    }
    return (@fks, @{$spec->{foreign_keys} // []});
}

sub _resolve {
    my $self = shift;
    my ($spec, $table) = @_;
    return $self->{+RESOLVED}->{$table} //= $self->_resolve_spec($spec, $table);
}

sub _resolve_spec {
    my $self = shift;
    my ($spec, $table) = @_;
    my $dialect = $self->{+DIALECT};
    my $types   = $self->{+TYPES};

    my (@columns, @checks, @one_off);
    for my $c (@{$spec->{columns}}) {
        my $column = {%$c};
        if (exists $column->{enum}) {
            require DBIx::QuickORM::DSL;
            my $what = "The column '$column->{name}' of the table '$table'";
            my ($name, $values) = DBIx::QuickORM::DSL->enum_values($self->{+NAMESPACE}, delete($column->{enum}), $what);
            if (defined $name) {
                my $have = $self->{+ENUMS}->{$name};
                croak "$what uses the enum '$name', and another enum of that name has other values" if $have && join("\0" => @$have) ne join("\0" => @$values);
                $self->{+ENUMS}->{$name} = $values;
            }
            else {
                push @one_off => [$name = "${table}_enum_" . (@one_off + 1), $values];
            }
            my ($db_type, $check) = $dialect->enum_column($column->{name}, $name, $values);
            $column->{db_type} = $db_type;
            push @checks => {sql => \$check} if defined $check;
        }
        unless (exists $column->{sql}) {
            $column->{type} = $types->require_type($column->{type}, "column '$column->{name}' of the table '$table'") if defined $column->{type};
            $dialect->_resolve_column($column, "The column '$column->{name}' of the table '$table'", $self->{+TYPE_MAPPER});
        }
        push @columns => $column;
    }

    # enums: the types to create for the columns that list their own values, as [$name, \@values]
    return {%$spec, columns => \@columns, checks => [@{$spec->{checks} // []}, @checks], enums => \@one_off};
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
