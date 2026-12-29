package DBIx::QuickORM::Map;
use strict;
use warnings;

our $VERSION = '0.000041';

use Carp qw/croak confess/;
use Scalar::Util qw/blessed/;
use DBIx::QuickORM::Map::Table();

use Object::HashBase qw{
    <tables
};

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Map - The database map: tables, fields, and keys.

=head1 DESCRIPTION

Internal to this distribution. A map holds the tables, fields, and keys known to the ORM. Each table is a L<DBIx::QuickORM::Map::Table> object that wraps the table's record.

=head1 ATTRIBUTES AND METHODS

=over 4

=item \%tables = $map->tables

Returns the hashref of table names to L<DBIx::QuickORM::Map::Table> objects that the map itself uses, not a copy.

=item \%records = $map->dump

Returns a hashref of table names to plain table records. Use it to read or
dump the whole map.

B<NOTES:>

=over 4

=item 1.

Records are read-only once the ORM is built.

=item 2.

Records hold plain data only: strings, hashes, arrays, and a field's C<format> code reference.

=item 3.

A table record holds its C<name>, C<fields> (name to field record), C<pk> (an arrayref, or undef), C<unique> (arrayrefs, each sorted, the primary key not repeated), and C<fk> (table name to a list of C<< {from_field => field} >> links).

=item 4.

A table record may also hold C<default_fields>, C<row_class> (undef when rows are hashrefs), C<pk_types> (the C<orm_type> of each key field, set only when a key field has a type), and C<read_back> (set only when the ORM was given a mode for the table).

=item 5.

A view's record has C<view> set to 1, and a PostgreSQL materialized view's record also has C<materialized>. A temporary table's or view's record has C<temp> set to 1, and lives only in the connection's own map. On SQL Server, a scanned table's or view's record has C<triggers> set to 1 when it has an enabled trigger. A C<db_map> given in place of a scan must set it for such a table, and for an updatable view over one, which the scan does not flag.

=item 6.

A field record holds C<db_type> (as the database reports it), C<type> (its lowercased base name), C<size> (when declared), and C<affinity> (C<string>, C<numeric>, C<binary>, or C<boolean>). A scanned field record also holds its C<table> and C<name>.

=item 7.

A field record may also hold C<time> (for a date or a time, the C<time> fact in L<DBIx::QuickORM::Dialect/db_type_map>), C<orm_type> and its hints C<format> and C<generate> (see L<DBIx::QuickORM::Role::Type>), C<passthrough> (C<inflate()> on its type changes nothing), C<db_fills> (the database fills it when an insert leaves it out), C<db_fills_after_insert> (it is filled after the insert, too late for C<RETURNING>), C<db_refuses_value> (the database rejects a value for it), and C<auto_increment> (1 or 0, MySQL family only, from a scan or from an identity field in a declared schema).

=item 8.

Names are exact and case-sensitive. A foreign key may name a table not in the map.

=back

=back

=cut

sub init {
    my $self = shift;
    croak "'tables' must be a hashref" unless ref($self->{+TABLES}) eq 'HASH';
    my $given = $self->{+TABLES};
    $self->{+TABLES} = {map { ($_ => $self->_wrap($_, $given->{$_})) } keys %$given};
}

=pod

=over 4

=item $map = DBIx::QuickORM::Map->new(tables => \%tables)

Builds a map over C<\%tables>, which maps table names to plain records, in
the form C<dump()> returns, or to L<DBIx::QuickORM::Map::Table> objects. Records are wrapped,
not copied, and a record without a C<name> gains one in place. Use C<clone()>
for a map that shares nothing with the given hashes.

B<Arguments:>

=over 4

=item * tables => \%tables - Required: Records or table objects by name.

=back

=item $copy = $map->clone

Returns a new map over a deep copy of the data.

B<NOTES:>

=over 4

=item 1.

Code references are kept as they are. Croaks if the data holds any other reference that is not a hash or an array.

=back

=back

=cut

sub clone {
    my $self = shift;
    return ref($self)->new(tables => $self->_copy($self->dump));
}

=pod

=over 4

=item $copy = $map->shallow_copy

Returns a new map over a copy of the table hash only.

B<NOTES:>

=over 4

=item 1.

The table objects are shared. Adding or removing a table touches one map only, but nothing may change a shared record.

=back

=back

=cut

sub shallow_copy {
    my $self = shift;
    return ref($self)->new(tables => {%{$self->{+TABLES}}});
}

=pod

=over 4

=item $map->add_table($name, \%record)

=item $map->remove_table($name)

Adds or removes one table, for the temporary tables and views of a connection.

B<Arguments:>

=over 4

=item 1.

$name - Required: The table name.

=item 2.

\%record - Required by C<add_table()>: The table record, or a L<DBIx::QuickORM::Map::Table>.

=back

B<NOTES:>

=over 4

=item 1.

Only a connection's own copy of the map changes this way.

=item 2.

C<add_table()> croaks if the name is taken.

=back

=back

=cut

sub add_table {
    my $self = shift;
    my ($name, $record) = @_;
    croak "The table '$name' is already in the database map" if $self->{+TABLES}->{$name};
    $self->{+TABLES}->{$name} = $self->_wrap($name, $record);
    return;
}

sub remove_table {
    my $self = shift;
    my ($name) = @_;
    delete $self->{+TABLES}->{$name};
    return;
}

=pod

=over 4

=item $table = $map->table($name)

Returns the table's L<DBIx::QuickORM::Map::Table> object, or undef if there is no such table.

=item \%record = $map->table_ref($name)

=item \%field = $map->field($table, $name)

Returns the table or field record, or undef if it is not in the map.

B<Arguments:>

=over 4

=item 1.

Required: The table name, given as C<$name> to C<table_ref()> and as C<$table> to C<field()>.

=item 2.

$name - Required by C<field()>: The field name.

=back

=back

=cut

sub table { $_[0]->{+TABLES}->{$_[1]} }

sub table_ref {
    my $t = $_[0]->{+TABLES}->{$_[1]} // return undef;
    return $t->();
}

sub dump {
    my $self   = shift;
    my $tables = $self->{+TABLES};
    return {map { ($_ => $tables->{$_}->()) } keys %$tables};
}

sub field {
    my $self = shift;
    my ($table, $name) = @_;
    my $t = $self->{+TABLES}->{$table} // return undef;
    return $t->()->{fields}->{$name};
}

=pod

=over 4

=item \@fields = $map->pk($table)

Returns the primary key fields in key order, or undef if the table has no primary key.

B<Arguments:>

=over 4

=item 1.

$table - Required: The table name. Croaks if there is no such table.

=back

=back

=cut

sub pk {
    my $self    = shift;
    my ($table) = @_;
    my $t       = $self->{+TABLES}->{$table} // croak "The table '$table' is not in the database map";
    return $t->()->{pk};
}

=pod

=over 4

=item \@values = $map->normalize_pk($table, $pk)

Returns the table's primary key values, in key order, from any key form.

B<Arguments:>

=over 4

=item 1.

$table - Required: The table name.

=item 2.

$pk - Required: A hashref holding the key fields (others ignored), a row, an arrayref of the values in key order, or one value for a single-field key.

=back

B<NOTES:>

=over 4

=item 1.

The values are returned as given. The caller must deflate them.

=item 2.

If given a blessed object that is not a row, such as a C<DateTime> or a value marker, it treats the object as a value.

=item 3.

Croaks if the table has no primary key, or if given one value for a compound key, an arrayref of the wrong length, a missing or undef value, or any other unblessed reference.

=back

=back

=cut

sub normalize_pk {
    my $self = shift;
    my ($table, $pk) = @_;

    my $fields = $self->pk($table);
    confess "The table '$table' has no primary key" unless $fields && @$fields;
    my $names = join(', ' => @$fields);

    $pk = $pk->row_data if blessed($pk) && $pk->can('row_data');

    my @values;
    if (ref($pk) eq 'HASH') {
        @values = map { $pk->{$_} } @$fields;
    }
    elsif (ref($pk) eq 'ARRAY') {
        confess "The table '$table' has " . @$fields . " primary key field(s) ($names), but the arrayref holds " . @$pk . " value(s)" unless @$pk == @$fields;
        @values = @$pk;
    }
    else {
        confess "Primary key must be a value, an arrayref, a hashref, or a row, but got $pk"                                                      if ref($pk) && !blessed($pk);
        confess "The table '$table' has a compound primary key ($names). Give a hashref of its fields or an arrayref of its values in that order" if @$fields > 1;
        @values = ($pk);
    }

    for my $i (0 .. $#$fields) {
        confess "The primary key field '$fields->[$i]' of the table '$table' is missing or undefined" unless defined $values[$i];
    }

    return \@values;
}

sub _wrap {
    my $self = shift;
    my ($name, $record) = @_;
    return $record if blessed($record) && $record->isa('DBIx::QuickORM::Map::Table');
    croak "The database map's table '$name' must be a hashref" unless ref($record) eq 'HASH';
    $record->{name} //= $name;    # set in place, since the record's builder may keep adding to it (temp tables do)
    return DBIx::QuickORM::Map::Table->new($record);
}

sub _copy {
    my $self = shift;
    my ($data) = @_;

    my $type = ref($data) or return $data;
    # a field's format, which nothing changes
    return $data                                                 if $type eq 'CODE';
    return {map { $_ => $self->_copy($data->{$_}) } keys %$data} if $type eq 'HASH';
    return [map { $self->_copy($_) } @$data]                     if $type eq 'ARRAY';
    croak "The database map holds only strings, hashes, arrays, and code references, but found a '$type' reference";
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
