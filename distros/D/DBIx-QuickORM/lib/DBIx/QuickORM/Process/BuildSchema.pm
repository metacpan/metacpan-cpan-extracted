package DBIx::QuickORM::Process::BuildSchema;
use strict;
use warnings;

our $VERSION = '0.000033';

use Carp qw/croak/;
use Scalar::Util qw/blessed/;

use Object::HashBase qw{
    <dialect
    <tables
    <types
    <orm
    <pretty
    <namespace
    +enums
    +one_off
    +resolved
    +handle_views
    +items
};

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Process::BuildSchema - Turn table definitions into the SQL that creates them.

=head1 DESCRIPTION

Takes the tables an ORM class defines for schema building and a dialect, and
gives the statements that create them on that database, in an order that
works: every table after the tables its foreign keys name, and the views
after every table, each after the views it reads. Keys between
tables that reference each other are added after all the tables, with
C<ALTER TABLE>, which SQLite and DuckDB cannot do, so they croak there.

Use it through C<build_sql> and C<deploy> on an ORM class (see
L<DBIx::QuickORM::ORM>).

=head1 SYNOPSIS

    my $build = DBIx::QuickORM::Process::BuildSchema->new(
        dialect => DBIx::QuickORM::Dialect->for_name('postgresql'),
        tables  => [map { DBIx::QuickORM::DSL->table_schema($_) } @table_classes],
    );
    my @sql = $build->statements;

=head1 ATTRIBUTES

=over 4

=item $dialect = $build->dialect

The L<DBIx::QuickORM::Dialect> object to write SQL for. Required.

=item \@tables = $build->tables

What L<DBIx::QuickORM::DSL>'s C<table_schema> gives for each table class:
C<< {name => $table, spec => \%spec} >> from a C<schema> block,
C<< {name => $view, view => {sql => $sql, depends => \@names}} >> from one
giving C<view_sql>, or C<< {name => $table, sql => $sql, depends => \@tables} >>
from C<schema_sql>.
Required.

=item \%spec = $build->orm

What the C<schema> block inside the ORM's C<orm> block describes, as
L<DBIx::QuickORM::SchemaBuilder::ORM>'s C<spec>, or undef: its settings,
extensions, and SQL go around the tables.

=item $class = $build->namespace

The ORM class whose enums (L<DBIx::QuickORM::DSL>'s C<enum>) a column's
C<enum> names, or undef for none.

=item $bool = $build->pretty

Writes each table's columns and constraints on lines of their own.

=item $class = $build->types

The class whose C<require_type> loads field types, the ORM class. Default
L<DBIx::QuickORM>.

=back

=cut

sub init {
    my $self = shift;
    croak "'dialect' is required"                  unless $self->{+DIALECT};
    croak "'tables' must be an arrayref of tables" unless ref($self->{+TABLES}) eq 'ARRAY';
    $self->{+TYPES} //= do { require DBIx::QuickORM; 'DBIx::QuickORM' };
    $self->{+ENUMS}   = {};
    $self->{+ONE_OFF} = {};
}

=head1 PUBLIC METHODS

=over 4

=item @sql = $build->statements

=item @groups = $build->groups

The statements, in order, or the same as arrayrefs in groups: the ORM's
statements and the named enums the tables use before the tables, each table
with its one-off enums, sequences, and indexes, the keys added afterwards,
each view, and the ORM's SQL given C<after>. Empty groups are left out.
Croaks for two definitions of one table, a column type or collation missing
for the database, an enum nothing defines, raw SQL missing for it, a cycle
among raw SQL tables, or keys between tables that reference each other on a
database that cannot add them later.

=back

=cut

sub statements {
    my $self = shift;
    return map { @$_ } $self->groups;
}

sub groups {
    my $self    = shift;
    my $dialect = $self->{+DIALECT};

    my ($tables, $views) = $self->_items;
    my (%table, %deps, %fks);
    for my $name (keys %$tables) {
        my $t = $table{$name} = $tables->{$name};
        if ($t->{spec}) {
            $fks{$name}  = [$self->_foreign_keys($t->{spec})];
            $deps{$name} = [map { $_->{table} } @{$fks{$name}}];
        }
        else {
            $deps{$name} = $t->{depends};
        }
    }

    # Create whatever has its dependencies in place. When nothing does, the rest
    # are in cycles: one builder table among them takes its keys to them later.
    my (@order, %later);
    my %left = map { $_ => 1 } keys %table;
    while (%left) {
        my @ready = grep {
            my $n = $_;
            !grep { $left{$_} && $_ ne $n } @{$deps{$n}}
        } sort keys %left;
        if (@ready) {
            push @order => @ready;
            delete @left{@ready};
            next;
        }
        my ($name) = grep { $table{$_}->{spec} } sort keys %left
            or croak "The tables " . join(', ' => map { "'$_'" } sort keys %left) . " depend on each other, and raw SQL tables cannot add their keys later";
        $later{$name}->{$_} = 1 for grep { $left{$_} && $_ ne $name } @{$deps{$name}};
        $deps{$name} = [grep { !$later{$name}->{$_} } @{$deps{$name}}];
    }

    my (@tables, @alter);
    for my $name (@order) {
        my $t = $table{$name};
        unless ($t->{spec}) {
            push @tables => [$t->{sql}];
            next;
        }
        my @now   = grep { !$later{$name}->{$_->{table}} } @{$fks{$name}};
        my @after = grep { $later{$name}->{$_->{table}} } @{$fks{$name}};
        my $spec  = $self->_resolve($t->{spec}, $name);
        push @tables => [(map { $dialect->create_enum_sql(@$_) } @{$self->{+ONE_OFF}->{$name}}), $dialect->create_table_sql($name, $spec, foreign_keys => \@now, pretty => $self->{+PRETTY})];
        push @alter  => map { $dialect->add_foreign_key_sql($name, $_) } @after;
    }

    my ($before, $after) = $self->_orm_statements;
    return grep { @$_ } ($before, @tables, \@alter, (map { [$_] } $self->_view_statements($views)), $after);
}

=pod

=over 4

=item @sql = $build->enum_statements

The statements that create the named enums every builder table uses, sorted
by name: what C<groups> puts before the tables, alone.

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
        my ($entry, $sql)     = $self->_pick_entry($entries) or croak "The $kind '$name' gives no SQL for $on: give it, or '" . lc($dialect->name) . " => undef' to build without it there";
        next unless defined $sql;    # not on this dialect
        $sql = $$sql if ref($sql) eq 'SCALAR';
        $sql =~ s/;\s*\z// unless ref $sql;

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
    my @after;
    for my $item (@{$orm->{sql} // []}) {
        my ($found, $sql) = $dialect->pick_entry($item->{sql});
        next unless defined $sql;    # SQL for other databases only
        $sql = $$sql if ref $sql;
        push @{$item->{after} ? \@after : \@before} => $sql =~ s/;\s*\z//r;
    }
    return (\@before, \@after);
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
    my $self = shift;
    my ($views) = @_;
    my (@order, %left);
    %left = map { $_ => 1 } keys %$views;
    while (%left) {
        my @ready = grep {
            my $n = $_;
            !grep { $left{$_} && $_ ne $n } @{$views->{$n}->{depends}}
        } sort keys %left;
        croak "The views " . join(', ' => map { "'$_'" } sort keys %left) . " depend on each other" unless @ready;
        push @order => @ready;
        delete @left{@ready};
    }
    return @order;
}

=pod

=over 4

=item \%tables = $build->map_tables

The map the definitions describe, as the tables of a L<DBIx::QuickORM::Map>,
before the ORM's setup: a record for each table a C<schema> block describes
and each view built from a handle. Tables and views given as SQL are left
out. A column given as SQL gets the facts of the type its SQL starts with,
and no fill facts.

A field record holds the dialect's C<field_facts> for its column type, with
C<db_fills> for a default, identity, generated column, or rowid alias, and
C<db_refuses_value> for a generated column. A table holds its C<pk>, its
C<unique> keys (each sorted, the primary key not repeated), and its C<fk>
links. A view built from a handle holds the fields it selects, with no fill
facts, and C<view> set to 1.

=back

=cut

sub map_tables {
    my $self    = shift;
    my $dialect = $self->{+DIALECT};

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

    my %fields;
    for my $f (@{$spec->{columns}}) {
        if (exists $f->{sql}) {
            my ($type) = $dialect->_literal_sql($f->{sql}) =~ m/^\s*(\w+(?:\s*\([^)]*\))?)/;
            $fields{$f->{name}} = {%{$dialect->field_facts($type // '')}, table => $name, name => $f->{name}};
            next;
        }
        my $fills   = exists($f->{default}) || $f->{identity} || defined($f->{generated}) || $f->{name} eq $rowid;
        my $refuses = defined($f->{generated});
        $fields{$f->{name}} = {%{$dialect->field_facts($f->{db_type}, undef, $fills, $refuses)}, table => $name, name => $f->{name}};
    }

    my $pk     = $spec->{pk} ? [@{$spec->{pk}}]        : undef;
    my $pk_key = $pk         ? join("\0" => sort @$pk) : '';
    my (%seen, @unique);
    for my $u ((map { [$_->{name}] } grep { $_->{unique} } @{$spec->{columns}}), (map { $_->{columns} } @{$spec->{uniques} // []})) {
        my @sorted = sort @$u;
        my $key    = join "\0" => @sorted;
        next if $key eq $pk_key || $seen{$key}++;
        push @unique => \@sorted;
    }

    my %fk;
    for my $fk ($self->_foreign_keys($spec)) {
        push @{$fk{$fk->{table}}} => {map { ($fk->{columns}->[$_] => $fk->{their_columns}->[$_]) } 0 .. $#{$fk->{columns}}};
    }

    return {fields => \%fields, pk => $pk, unique => \@unique, fk => \%fk};
}

sub _handle_view {
    my $self = shift;
    my ($name, $view, $tables) = @_;

    require DBIx::QuickORM::Map;
    my $map   = DBIx::QuickORM::Map->new(tables => $tables)->clone;
    my $class = $self->{+TYPES};
    my $orm   = $class->new(_offline => {dialect => $self->{+DIALECT}, db_map => $map}, $class->isa('DBIx::QuickORM::ORM') ? () : (row_class => undef));

    my $h = $view->{sql}->($orm);
    croak "The view '$name' gives a code reference, which must return a handle of the ORM it is given" unless blessed($h) && $h->isa('DBIx::QuickORM::Handle');
    my $source = $h->source;
    croak "The view '$name' is built from a handle on a query, whose columns cannot be traced; give it as SQL" if $source->isa('DBIx::QuickORM::Source::Query');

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
            delete @rec{qw/db_fills db_refuses_value orm_type passthrough format generate/};
        }
        else {
            push @missing => $column;
            next;
        }
        $record{$column} = {%rec, table => $name, name => $column};
    }
    croak "The view '$name' selects " . join(', ' => map { "'$_'" } @missing) . ", which no table field gives: give the column type in 'columns'" if @missing;

    return ($select, {fields => \%record, pk => undef, unique => [], fk => {}, view => 1});
}

=head1 PRIVATE METHODS

=over 4

=item @fks = $build->_foreign_keys(\%spec)

The table's foreign keys: one for each column's C<references> (with its
C<on_delete> and C<on_update>), then those from C<add_foreign_key>.

=item @names = $build->_view_order(\%views)

The views' names, each after the views it depends on. Croaks for views that
depend on each other.

=item \%record = $build->_table_record($name, \%resolved_spec)

=item ($select_sql, \%record) = $build->_handle_view($name, \%view, \%tables)

A table's map record, and a view built from a handle: the code gets an
offline ORM of the C<types> class over the tables so far, its handle's
C<SELECT> has its binds written in, and the record holds the columns it
selects. A column that is one source field keeps that field's facts, a
column in the view's C<columns> gets that column type's, and any other
croaks.

=item ($tables, $views) = $build->_items

=item ($tables, $views) = $build->_pick_items

=item ($entry, $sql) = $build->_pick_entry(\@entries)

The tables and views for the dialect: builder tables as given, raw tables
and views from the entry for the dialect (the exact one, then C<any_mysql>,
then C<any>, across every call's entries), left out where that entry is
undef. Croaks for a name defined twice, or a raw table or view with no entry
for the dialect.

=item @sql = $build->_enum_sql

The C<CREATE TYPE> statements of the named enums recorded so far.

=item (\@before, \@after) = $build->_orm_statements

The ORM's settings, extensions, the named enums the tables use (sorted by
name), and its SQL without C<after>, which go before the tables, and its SQL with C<after>, which goes last. SQL with
no entry for the database is left out.

=item @sql = $build->_view_statements(\%views)

The C<CREATE VIEW> statements, each view after the views it depends on.
Croaks for views that depend on each other, or a query missing for the
database.

=item \%spec = $build->_resolve(\%spec, $table)

A copy of the spec with each column's type loaded and its C<db_type> and
C<collate> chosen for the dialect. An enum column gets the dialect's enum
column, and its check, where the dialect gives one, joins the table's. Its
enum is recorded: a named one for the statements before the tables (two
enums of one name with different values croak), a one-off one, named
C<${table}_enum_N>, for the table's own statements.

=back

=cut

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
            $column->{type}    = $types->require_type($column->{type}, "column '$column->{name}'") if defined $column->{type};
            $column->{db_type} = $dialect->column_type($column);
            if (exists $column->{collate}) {
                my $collate = $dialect->pick_value($column->{collate});
                croak "The column '$column->{name}' of the table '$table' has no collation for " . $dialect->name unless defined $collate;
                $column->{collate} = $collate;
            }
        }
        push @columns => $column;
    }
    $self->{+ONE_OFF}->{$table} = \@one_off;

    return {%$spec, columns => \@columns, checks => [@{$spec->{checks} // []}, @checks]};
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
