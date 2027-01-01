package DBIx::QuickORM::Source::Join;
use strict;
use warnings;

our $VERSION = '0.000042';

use Carp qw/confess/;
use Scalar::Util qw/refaddr/;

use DBIx::QuickORM::JoinRow();

use Object::HashBase qw{
    <db_map
    +components
    +tables
    +labels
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

Croaks if a table is not in the map, or if a component name is already taken.

=item 4.

A join is immutable. C<extend()> returns a new join.

=back

=item $map = $join->db_map

Returns the L<DBIx::QuickORM::Map> that holds the joined tables.

=back

=cut

sub init {
    my $self = shift;

    my $map        = $self->{+DB_MAP};
    my $components = $self->{+COMPONENTS};

    my %seen;
    for my $i (0 .. $#$components) {
        my ($as, $table) = @{$components->[$i]}{qw/as table/};
        my $t = $map->table_ref($table) or confess "The table '$table' is not in the database map";    # a dropped temporary table
        push @{$self->{+TEMP_RECORDS}} => [$table, $t] if $t->{temp};
        confess "The join already has a component named '$as'. Give this one another name with 'as'" if $seen{$as}++;
        push @{$self->{+TABLES}} => $t;
    }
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

sub field_records { $_[0]->_labels->{records} }
sub _row_names    { $_[0]->_labels->{names} }
sub _tables       { @{$_[0]->{+COMPONENTS}} }
sub _temporary    { my $temps = $_[0]->{+TEMP_RECORDS}; return $temps ? $temps->[0]->[0] : undef }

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

=item * as => $name - Optional: The component name for the new table. The default is the table name.

=item * from => $name - Optional: The component that the new table joins from. The default is the base table.

=item * link => \%link - Required: C<< {from_field => field} >>, the fields the join matches on.

=back

B<NOTES:>

=over 4

=item 1.

Croaks if C<$table> is not in the map, or if the component name is already taken.

=back

=back

=cut

sub extend {
    my $self = shift;
    my ($type, $table, %opts) = @_;
    $self->_check_temps;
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
    confess "The join has no component named '$as'. Its components: " . join(', ' => map { $_->{as} } @$components) unless $c;
    return $c->{table};
}

# Returns, as text for an error, each 'from' that lets join() find a foreign key between a component and $table. Returns
# '' if no component has one.
sub _from_choices {
    my $self = shift;
    my ($map, $table) = @_;
    my $has_fk = sub { (($map->table_ref($_[0]) // {})->{fk} // {})->{$_[1]} };
    return join ' or ' => map { "from => '$_->{as}'" } grep { $has_fk->($_->{table}, $table) || $has_fk->($table, $_->{table}) } @{$self->{+COMPONENTS}};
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

    my $label_of = $self->_labels->{label_of};
    my @bad      = grep { !ref($_) && !$label_of->{$_} } ref($given) eq 'HASH' ? values %$given : @{$given // []};
    confess "A join names fields as component.field, and '$bad[0]' is not a field of a component. The components: " . join(', ' => map { $_->{as} } @{$self->{+COMPONENTS}}) if @bad;

    return $given if ref($given) eq 'HASH';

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

\@raw - Required: The fetched rows, as hashrefs keyed by C<component.field>.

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

Each component is built with the row class of its table. If the same canonical copy appears in several rows of the result, those rows share one row object for it.

=item 3.

Croaks if C<row_class> is anything other than undef.

=back

=back

=cut

sub results {
    my $self = shift;
    my ($orm, $raw, $ingest, %opts) = @_;
    confess "A join handle's row_class can only be undef (for each row's raw data). Its components use their tables' row classes" if defined $opts{row_class};

    # The fetched rows are keyed by component.field, so each one is the raw data of its join row.
    return ($raw, undef) if exists($opts{row_class}) && !$ingest;

    my $components = $self->{+COMPONENTS};
    my $map        = $self->{+DB_MAP};
    my $lookup     = $orm->connection->lookup;

    my $first = $raw->[0] // {};           # every row has the same keys
    my @rows  = map { [$_, []] } @$raw;    # each row, with a list for the part of each component

    # The handle's own table goes last. The row cache keeps the data that it got last. So when a table is joined to itself
    # and the joined side has other fields, the rows of the handle's own table are the canonical ones.
    for my $i (reverse 0 .. $#$components) {
        my ($as, $table, $type) = @{$components->[$i]}{qw/as table type/};
        my $t      = $map->table_ref($table);
        my @pk     = @{$t->{pk} // []};
        my @fields = grep { exists $first->{"$as.$_"} } keys %{$t->{fields}};
        my @keys   = map  { "$as.$_" } @fields;
        my $left   = ($type // '') eq 'left';
        my @tell   = @pk ? @pk : @fields;       # all undef when a left join matched nothing

        my @found;
        for my $row (@rows) {
            my %part;
            @part{@fields} = @{$row->[0]}{@keys};
            next if $left && !grep { defined $part{$_} } @tell;
            $row->[1]->[$i] = \%part;
            push @found => $row->[1];
        }

        next unless $ingest && @pk;
        my $canon = $lookup->ingest_many($table, [map { $_->[$i] } @found]);
        $found[$_]->[$i] = $canon->[$_] for 0 .. $#found;
    }

    return ($raw, undef) if exists $opts{row_class};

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
        return bless({aliases => \@aliases, rows => \%rows, data => $data}, 'DBIx::QuickORM::JoinRow');
    };

    return (\@rows, $build);
}

# Returns the labels of the join's columns. They are made at the first read, since a chain of join() calls makes a
# source for each call and reads only the last. 'names' maps each label to its component.field, 'label_of' maps it back,
# and 'records' maps both to the field's record.
sub _labels {
    my $self = shift;
    return $self->{+LABELS} //= do {
        my (%names, %label_of, %records);
        for my $i (0 .. $#{$self->{+TABLES}}) {
            my ($as, $fields) = ($self->{+COMPONENTS}->[$i]->{as}, $self->{+TABLES}->[$i]->{fields});
            my $k = 0;
            for my $field (sort keys %$fields) {
                my ($label, $name) = ("qorm_${i}_" . $k++, "$as.$field");
                $names{$label}   = $name;
                $label_of{$name} = $label;
                $records{$label} = $records{$name} = $fields->{$field};
            }
        }
        +{names => \%names, label_of => \%label_of, records => \%records};
    };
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
