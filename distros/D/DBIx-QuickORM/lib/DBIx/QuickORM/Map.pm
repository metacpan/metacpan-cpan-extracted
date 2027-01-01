package DBIx::QuickORM::Map;
use strict;
use warnings;

our $VERSION = '0.000042';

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

This module is internal to this distribution. A map holds the tables, fields, and keys known to the ORM. Each table is a L<DBIx::QuickORM::Map::Table> object that wraps the table's record.

L</TABLE RECORDS> and L</FIELD RECORDS> list the keys of these records. You
need them if you write a dialect or a field type, or if you pass a C<db_map>
to the ORM.

=head1 TABLE RECORDS

A table record is a hashref that describes one table or view. It holds plain
data only: strings, hashes, arrays, and a field's C<format> code reference.
Names are exact and case-sensitive. Never change a record after the ORM is
built.

Every record holds these keys:

=over 4

=item * C<name> - The table's name.

=item * C<fields> - A hashref of field names to field records (L</FIELD RECORDS>).

=item * C<pk> - An arrayref of the primary key's fields, in key order, or undef if the table has no primary key.

=item * C<unique> - An arrayref of the unique keys. Each key is a sorted arrayref of field names. The primary key is not repeated here.

=item * C<fk> - A hashref of the foreign keys, by the name of the other table. Each value is an arrayref with one hashref for each foreign key, such as C<< {user_id => 'id'} >>. The hashref maps this table's fields to the other table's fields. The other table may be missing from the map.

=back

Some records hold more:

=over 4

=item * C<view> - 1 for a view.

=item * C<materialized> - 1 for a materialized view, whose record also has C<view>.

=item * C<partition> - 1 for a partition, on PostgreSQL 10 and later.

=item * C<temp> - 1 for a temporary table or view. The record is only in the map of the connection that made it.

=item * C<triggers> - On SQL Server, 1 for a table or view with an enabled trigger. If the deletes or updates of a table run a trigger of another table through a foreign key action, it is C<delete>, C<update>, or C<delete update>. A C<db_map> given in place of a scan must set it for these tables. The scan does not set it for an updatable view over one, so set it for the view yourself (L<DBIx::QuickORM::Dialect::SQLServer/"TABLES WITH TRIGGERS">).

=item * C<unlisted_unique> - 1 for a table with a unique index over an expression or a column prefix, which C<unique> leaves out. A scan sets it on MySQL, MariaDB, and SQLite. On MySQL and MariaDB, a C<db_map> given in place of a scan must set it for such a table. Without it, C<upsert()> can overwrite another row that conflicts in that index.

=item * C<default_fields> - An arrayref of the fields selected by default. The options C<default_fields>, C<omit>, and C<auto_omit> set it.

=item * C<row_class> - The table's row class, or undef if its rows are hashrefs. If the key is missing, the table uses the ORM's C<row_class>.

=item * C<pk_types> - An arrayref of the C<orm_type> of each key field. It is set only if a key field has a type.

=item * C<read_back> - The table's read-back mode. It is set only if the ORM was given a mode for the table.

=back

=head1 FIELD RECORDS

A field record is a hashref that describes one field. A record from a scan
holds these keys, and a record that you write yourself should hold them too:

=over 4

=item * C<table>, C<name> - The names of the table and the field.

=item * C<db_type> - The column type, as the database reports it.

=item * C<type> - The base name of the column type in lower case, such as C<numeric> for C<NUMERIC(10,2)>.

=item * C<affinity> - The sort of data in the field: C<string>, C<numeric>, C<binary>, or C<boolean>.

=back

Some records hold more:

=over 4

=item * C<size> - The first number of the declared size, such as 255 for C<VARCHAR(255)> or 10 for C<NUMERIC(10,2)>.

=item * C<time> - What a date or time field holds, such as C<date> or C<timestamptz>. The entry C<db_type_map()> in L<DBIx::QuickORM::Dialect> lists the values.

=item * C<orm_type> - The class of the field's type (L<DBIx::QuickORM::Role::Type>).

=item * C<format>, C<generate> - Hints for the type. C<format> is a sub that changes the text sent to the database (L<DBIx::QuickORM::Manual::ScanOverrides/type_options>). C<generate> controls when the type generates a primary key (L<DBIx::QuickORM::Manual::Keys/GENERATED KEYS>).

=item * C<passthrough> - 1 if C<inflate()> on the type changes nothing.

=item * C<db_fills> - 1 if the database fills the field when an insert leaves it out.

=item * C<db_fills_after_insert> - 1 if the database fills the field after the insert, too late for C<RETURNING>.

=item * C<db_refuses_value> - 1 if the database rejects a value for the field.

=item * C<auto_increment> - 1 or 0, only on MySQL and MariaDB. It comes from a scan, or from an identity column in a declared schema.

=back

=head1 ATTRIBUTES AND METHODS

=over 4

=item \%tables = $map->tables

Returns the hashref of table names to L<DBIx::QuickORM::Map::Table> objects that the map itself uses, not a copy.

=item \%records = $map->dump

Returns a hashref of table names to plain table records (L</TABLE RECORDS>).
Use it to read or dump the whole map.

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

Croaks if the table has no primary key. It also croaks if given one value for a compound key, an arrayref of the wrong length, a missing or undef value, or any other unblessed reference.

=back

=back

=cut

sub normalize_pk {
    my $self = shift;
    my ($table, $pk) = @_;

    my $fields = $self->pk($table);
    confess "The table '$table' has no primary key" unless $fields && @$fields;

    $pk = $pk->row_data if blessed($pk) && $pk->can('row_data');

    my @values;
    if (ref($pk) eq 'HASH') {
        @values = map { $pk->{$_} } @$fields;
    }
    elsif (ref($pk) eq 'ARRAY') {
        my $names = join(', ' => @$fields);
        confess "The table '$table' has " . @$fields . " primary key field(s) ($names), but the arrayref holds " . @$pk . " value(s)" unless @$pk == @$fields;
        @values = @$pk;
    }
    else {
        confess "Primary key must be a value, an arrayref, a hashref, or a row, but got $pk"                                                      if ref($pk) && !blessed($pk);
        confess "The table '$table' has a compound primary key (" . join(', ' => @$fields) . "). Give a hashref of its fields or an arrayref of its values in that order" if @$fields > 1;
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
    return $data if $type eq 'CODE';    # a field's format, which nothing changes

    my $copy = $type eq 'HASH' ? {%$data} : $type eq 'ARRAY' ? [@$data] : undef;
    croak "The database map holds only strings, hashes, arrays, and code references, but found a '$type' reference" unless $copy;

    # Most values are strings, which are copied already.
    $_ = $self->_copy($_) for grep { ref } $type eq 'HASH' ? values %$copy : @$copy;
    return $copy;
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
