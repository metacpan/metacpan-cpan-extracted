package DBIx::QuickORM::Source::Table;
use strict;
use warnings;

our $VERSION = '0.000039';

use Carp qw/croak/;

use Object::HashBase qw{
    <table
    <db_map
    +field_records
};

use Role::Tiny::With qw/with/;
with 'DBIx::QuickORM::Role::Source';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Source::Table - A table as a source.

=head1 DESCRIPTION

This module is internal to this distribution. It wraps a table of the map, for a handle to use as its source (L<DBIx::QuickORM::Role::Source>).

=head1 ATTRIBUTES AND METHODS

=over 4

=item $name = $source->table

Returns the name of the table as a string.

B<NOTES:>

=over 4

=item 1.

The table name is required. Croaks if the map has no such table.

=back

=item $map = $source->db_map

Returns the L<DBIx::QuickORM::Map> that holds the table.

B<NOTES:>

=over 4

=item 1.

The map is required.

=back

=back

=cut

sub init {
    my $self = shift;

    my ($table, $map) = @{$self}{+TABLE, +DB_MAP};
    croak "A 'db_map' is required"                        unless $map;
    croak "A 'table' is required"                         unless defined($table) && length($table);
    croak "The table '$table' is not in the database map" unless $map->table_ref($table);
}

=pod

=over 4

=item \@fields = $source->pk

Returns the primary key fields of the table, or undef if the table has no primary key.

=item () = $source->query_sql

Returns an empty list, because a table is not a query.

=back

=cut

sub pk        { $_[0]->{+DB_MAP}->pk($_[0]->{+TABLE}) }
sub query_sql { () }

=pod

=over 4

=item \%fields = $source->field_records

Returns the field records of the table, keyed both by name and by C<table.field>.

B<NOTES:>

=over 4

=item 1.

The hash is built on first use, and every later call returns the same shared hash. Never change it.

=back

=back

=cut

sub field_records {
    my $self = shift;
    return $self->{+FIELD_RECORDS} //= do {
        my $table  = $self->{+TABLE};
        my $fields = $self->{+DB_MAP}->table_ref($table)->{fields};
        +{%$fields, map { ("$table.$_" => $fields->{$_}) } keys %$fields};
    };
}

=pod

=over 4

=item \@fields = $source->select_fields($given)

Returns the fields to select.

B<Arguments:>

=over 4

=item 1.

$given - Optional: An arrayref of field names, or a hashref of computed fields. The primary key is added to an arrayref. A hashref is returned as it is. Without C<$given>, the result is the C<default_fields> of the table. If the table has no C<default_fields>, the result is every field, sorted by name.

=back

B<NOTES:>

=over 4

=item 1.

Croaks if a name in the arrayref is not a field of the table.

=back

=back

=cut

sub select_fields {
    my $self = shift;
    my ($given) = @_;

    return $given if ref($given) eq 'HASH';

    my $t = $self->{+DB_MAP}->table_ref($self->{+TABLE});
    if ($given) {
        $t->{fields}->{$_} or croak "The table '$self->{+TABLE}' has no field '$_'" for @$given;
        my %seen;
        return [grep { !$seen{$_}++ } @$given, @{$self->pk // []}];
    }

    return $t->{default_fields} // [sort keys %{$t->{fields}}];
}

=pod

=over 4

=item ($sql, \@binds) = $source->from_sql($dialect)

Returns the quoted table name, with no binds.

B<Arguments:>

=over 4

=item 1.

$dialect - Required: A L<DBIx::QuickORM::Dialect>.

=back

=back

=cut

sub from_sql {
    my $self = shift;
    my ($dialect) = @_;
    return ($dialect->quote_identifier($self->{+TABLE}), []);
}

=pod

=over 4

=item (\@rows, \&build) = $source->results($orm, \@raw, $ingest, %opts)

Returns the rows and a builder for them. The builder builds each row with the row class in effect for the table.

B<Arguments:>

=over 4

=item 1.

$orm - Required: The L<DBIx::QuickORM>.

=item 2.

\@raw - Required: The fetched rows.

=item 3.

$ingest - Required: If true and the table has a primary key, each row is ingested into the lookup table.

=back

=over 4

=item * row_class => $class - Optional: The handle's C<row_class>.

=item * canonical => $bool - Optional: When true and C<< row_class => undef >> is given, the builder returns the row cache's own hashes instead of copies.

=back

=back

=cut

sub results {
    my $self = shift;
    my ($orm, $raw, $ingest, %opts) = @_;

    my $table = $self->{+TABLE};
    my $pk    = $self->pk;
    # fresh hashes, nothing to copy
    return ($raw, $orm->_row_builder($table, %opts, canonical => 1)) unless $ingest && $pk && @$pk;

    my $lookup = $orm->connection->lookup;
    return ($lookup->ingest_many($table, $raw), $orm->_row_builder($table, %opts));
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
