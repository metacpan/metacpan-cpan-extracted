package DBIx::QuickORM::Source::Join;
use strict;
use warnings;

our $VERSION = '0.000041';

use Carp qw/croak confess/;
use Scalar::Util qw/refaddr/;

use DBIx::QuickORM::JoinRow();

use Object::HashBase qw{
    <db_map
    +components
    +labels
    +label_of
    +records
    +temp_records
};

use Role::Tiny::With qw/with/;
with 'DBIx::QuickORM::Role::Source';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Source::Join - Tables joined together, as a source.

=head1 DESCRIPTION

This module is internal to this distribution. A handle uses it as its source (L<DBIx::QuickORM::Role::Source>) after you call C<join()>, C<inner_join()>, or C<left_join()>.

=head1 ATTRIBUTES AND METHODS

=over 4

=item $join = DBIx::QuickORM::Source::Join->new(db_map => $map, components => \@components)

Creates a join of a base table and the tables joined to it.

B<Arguments:>

=over 4

=item * db_map => $map - Required: The L<DBIx::QuickORM::Map>.

=item * components => \@components - Required: The base table C<< {as => $name, table => $table} >>, then one C<< {as => $name, table => $table, type => $type, from => $name, link => \%link} >> for each joined table, in join order.

=back

B<NOTES:>

=over 4

=item 1.

C<as> is the component's alias in the SQL. C<type> is C<inner> or C<left>.

=item 2.

C<link> is C<< {from_field => field} >>. It maps fields of the component named C<from> to fields of this component.

=item 3.

Croaks if a table is not in the map, if a component name is already taken, or if the C<from> option does not match an earlier component.

=item 4.

A join is immutable. C<extend()> returns a new join.

=back

=item $map = $join->db_map

Returns the L<DBIx::QuickORM::Map> that holds the joined tables.

=back

=cut

sub init {
    my $self = shift;

    my $map        = $self->{+DB_MAP} or croak "A 'db_map' is required";
    my $components = $self->{+COMPONENTS};
    croak "'components' must be an arrayref of at least the base table" unless ref($components) eq 'ARRAY' && @$components;

    my (%seen, %labels, %label_of, %records);
    for my $i (0 .. $#$components) {
        my ($as, $table, $from) = @{$components->[$i]}{qw/as table from/};
        my $t = $map->table_ref($table) or confess "The table '$table' is not in the database map";
        push @{$self->{+TEMP_RECORDS}} => [$table, $t] if $t->{temp};
        confess "The join has no component named '$from'"      if $i && !$seen{$from};
        confess "The join already has a component named '$as'" if $seen{$as}++;

        my @fields = sort keys %{$t->{fields}};
        for my $k (0 .. $#fields) {
            my $label = "qorm_${i}_$k";
            $labels{$label}              = [$i, $fields[$k]];
            $label_of{"$as.$fields[$k]"} = $label;
            $records{$label}             = $records{"$as.$fields[$k]"} = $t->{fields}->{$fields[$k]};
        }
    }

    $self->{+LABELS}   = \%labels;
    $self->{+LABEL_OF} = \%label_of;
    $self->{+RECORDS}  = \%records;
}

=pod

=over 4

=item undef = $join->table

=item undef = $join->pk

Both return undef. The rows belong to no single table, so you cannot write through a join.

=item () = $join->query_sql

Returns an empty list, because a join is not a query.

=item \%fields = $join->field_records

Returns the field records, keyed both by internal label and by C<component.field>.

=back

=cut

sub table     { undef }
sub pk        { undef }
sub query_sql { () }

sub field_records { $_[0]->{+RECORDS} }

=pod

=over 4

=item $join2 = $join->extend($type, $table, as => $name, from => $name, link => \%link)

Returns a new join with one more component.

B<Arguments:>

=over 4

=item 1.

$type - Required: C<inner> or C<left>.

=item 2.

$table - Required: The table to join.

=back

=over 4

=item * as => $name - Optional: The component name for the new table. Default: the table name.

=item * from => $name - Optional: The component the new table joins from. Default: the base table.

=item * link => \%link - Required: C<< {from_field => field} >>, the fields the join matches on.

=back

B<NOTES:>

=over 4

=item 1.

Croaks if C<$type> is not C<inner> or C<left>. Also croaks if C<$table> is not in the map, if the component name is already taken, or if the C<from> option does not match an earlier component.

=back

=back

=cut

sub extend {
    my $self = shift;
    my ($type, $table, %opts) = @_;

    croak "A join is 'inner' or 'left'" unless $type eq 'inner' || $type eq 'left';
    my $component = {type => $type, table => $table, as => $opts{as} // $table, from => $opts{from} // $self->{+COMPONENTS}->[0]->{as}, link => $opts{link}};
    # _db_map is private: the handle passes its current map, which may have gained a temporary table since this join was built.
    return ref($self)->new(db_map => $opts{_db_map} // $self->{+DB_MAP}, components => [@{$self->{+COMPONENTS}}, $component]);
}

=pod

=over 4

=item @tables = $join->tables

Returns the table of every component, in join order.

=item $table = $join->component_table($name)

Returns the table of a component.

B<Arguments:>

=over 4

=item 1.

$name - Optional: The component name. Pass undef for the base table.

=back

B<NOTES:>

=over 4

=item 1.

Croaks when there is no such component.

=back

=back

=cut

sub tables {
    map { $_->{table} } @{$_[0]->{+COMPONENTS}};
}

sub component_table {
    my $self       = shift;
    my ($as)       = @_;
    my $components = $self->{+COMPONENTS};
    return $components->[0]->{table} unless defined $as;
    my ($c) = grep { $_->{as} eq $as } @$components;
    confess "The join has no component named '$as'" unless $c;
    return $c->{table};
}

=pod

=over 4

=item $fields = $join->select_fields($given)

Returns the select list as a hashref of internal label to C<component.field>.

B<Arguments:>

=over 4

=item 1.

$given - Optional: An arrayref of C<component.field> names, or a hashref of computed fields. A hashref is returned as it is. Without C<$given>, the list holds the default fields of each component.

=back

B<NOTES:>

=over 4

=item 1.

Each component's primary key is always added.

=item 2.

Croaks if a plain field name is not in C<component.field> form, or names no component or field.

=back

=back

=cut

sub select_fields {
    my $self = shift;
    my ($given) = @_;

    my $label_of = $self->{+LABEL_OF};
    my @bad      = grep { !ref($_) && !$label_of->{$_} } ref($given) eq 'HASH' ? values %$given : @{$given // []};
    confess "A join names fields as component.field, and '$bad[0]' is not a field of a component" if @bad;
    return $given                                                                                 if ref($given) eq 'HASH';

    my $map = $self->{+DB_MAP};
    my @names;
    for my $c (@{$self->{+COMPONENTS}}) {
        my $t = $map->table_ref($c->{table});
        push @names => map { "$c->{as}.$_" } @{$given ? [] : $t->{default_fields} // [sort keys %{$t->{fields}}]}, @{$t->{pk} // []};
    }

    return {map { $label_of->{$_} => $_ } @{$given // []}, @names};
}

=pod

=over 4

=item ($sql, \@binds) = $join->from_sql($dialect)

Returns the base table and every C<JOIN ... ON ...>, each aliased by its component name. There are no binds.

B<Arguments:>

=over 4

=item 1.

$dialect - Required: A L<DBIx::QuickORM::Dialect>.

=back

B<NOTES:>

=over 4

=item 1.

Croaks when a temporary table or view among the components has ended or been replaced.

=back

=back

=cut

sub from_sql {
    my $self = shift;
    my ($dialect) = @_;
    $self->_check_temps if $self->{+TEMP_RECORDS};

    my $q = sub {
        join '.' => map { $dialect->quote_identifier($_) } @_;
    };
    my ($base, @joined) = @{$self->{+COMPONENTS}};

    my $sql = $q->($base->{table}) . ' ' . $q->($base->{as});
    for my $c (@joined) {
        my $on = join ' AND ' => map { $q->($c->{from}, $_) . ' = ' . $q->($c->{as}, $c->{link}->{$_}) } sort keys %{$c->{link}};
        $sql .= ' ' . uc($c->{type}) . ' JOIN ' . $q->($c->{table}) . ' ' . $q->($c->{as}) . " ON $on";
    }

    return ($sql, []);
}

=pod

=over 4

=item (\@rows, \&build) = $join->results($orm, \@raw, $ingest, %opts)

Splits each fetched row into its components and builds it into a L<DBIx::QuickORM::JoinRow>.

B<Arguments:>

=over 4

=item 1.

$orm - Required: The L<DBIx::QuickORM>.

=item 2.

\@raw - Required: The fetched rows.

=item 3.

$ingest - Required: If true, each component with a primary key is ingested into the lookup table.

=back

=over 4

=item * row_class => undef - Optional: Pass undef to get the raw C<data> of each join row instead of a L<DBIx::QuickORM::JoinRow>.

=item * canonical => $bool - Optional: Not used. The raw C<data> of each join row is a new hash.

=back

B<NOTES:>

=over 4

=item 1.

If a left-joined component matched nothing, it is undef.

=item 2.

Each component is built with the row class of its table. A canon row that appears more than once in the result gets one row object.

=item 3.

Croaks if C<row_class> is anything other than undef.

=back

=back

=cut

sub results {
    my $self = shift;
    my ($orm, $raw, $ingest, %opts) = @_;
    confess "A join handle's row_class can only be undef (for each row's raw data). Its components use their tables' row classes" if defined $opts{row_class};

    my $components = $self->{+COMPONENTS};
    my $labels     = $self->{+LABELS};
    my $map        = $self->{+DB_MAP};
    my $lookup     = $orm->connection->lookup;

    my @pks  = map { my $pk = $map->pk($_->{table}); $pk && @$pk ? $pk : undef } @$components;
    my @left = map { ($_->{type} // '') eq 'left' } @$components;

    my @rows;
    for my $row (@$raw) {
        my (%data, @parts);
        for my $label (keys %$row) {
            my ($i, $field) = @{$labels->{$label}};
            $data{"$components->[$i]->{as}.$field"} = $parts[$i]->{$field} = $row->{$label};
        }

        for my $i (0 .. $#$components) {
            my $part = $parts[$i] //= {};
            next unless $left[$i];
            my $pk = $pks[$i];
            $parts[$i] = undef unless grep { defined $part->{$_} } $pk ? @$pk : keys %$part;
        }

        push @rows => [\%data, \@parts];
    }

    # Call ingest_many() once per table, with its parts in row order and, within a row, in join order. For each table,
    # that matches the order that one ingest() call per part would use.
    if ($ingest) {
        my (@tables, %slots);
        for my $i (grep { $pks[$_] } 0 .. $#$components) {
            my $table = $components->[$i]->{table};
            push @tables           => $table unless $slots{$table};
            push @{$slots{$table}} => $i;
        }
        for my $table (@tables) {
            my $idx  = $slots{$table};
            my @refs = map {
                my $p = $_->[1];
                map { defined $p->[$_] ? \$p->[$_] : () } @$idx
            } @rows;
            my $out = $lookup->ingest_many($table, [map { $$_ } @refs]);
            ${$refs[$_]} = $out->[$_] for 0 .. $#refs;
        }
    }

    return (\@rows, sub { $_[0]->[0] }) if exists $opts{row_class};

    my @aliases  = map { $_->{as} } @$components;
    my @builders = map { $orm->_row_builder($_->{table}) } @$components;
    my %built;
    my $build = sub {
        my ($data, $parts) = @{$_[0]};
        my %rows;
        for my $i (0 .. $#$components) {
            my $part = $parts->[$i] or next;
            my $make = $builders[$i];
            $rows{$aliases[$i]} = $built{refaddr($part)} //= $make ? $make->($part) : $part;
        }
        return DBIx::QuickORM::JoinRow->new(aliases => \@aliases, rows => \%rows, data => $data);
    };

    return (\@rows, $build);
}

sub _check_temps {
    my $self = shift;
    my $map  = $self->{+DB_MAP};
    for my $temp (@{$self->{+TEMP_RECORDS}}) {
        my ($table, $was) = @$temp;
        my $now = $map->table_ref($table);
        next if $now && $now == $was;
        confess "The temporary table or view '$table' this join was made for " . ($now ? "was replaced by another of the same name" : "no longer exists (dropped, rolled back, or its connection replaced)");
    }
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
