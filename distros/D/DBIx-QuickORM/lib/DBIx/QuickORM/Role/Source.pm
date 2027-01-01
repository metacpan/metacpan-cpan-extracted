package DBIx::QuickORM::Role::Source;
use strict;
use warnings;

our $VERSION = '0.000042';

use Role::Tiny;

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Role::Source - The role composed by every source of a handle.

=head1 DESCRIPTION

This module is internal to this distribution. It is the role every handle source composes: a table, a query, or a join.

=head1 ATTRIBUTES AND METHODS

=head2 REQUIRED METHODS

=over 4

=item $name = $source->table

Returns the name of the table that the rows belong to. Returns undef if the rows do not belong to a table.

B<NOTES:>

=over 4

=item 1.

If the source has no table or no primary key, its rows bypass the lookup table. The ORM cannot update, refresh, or delete them.

=back

=item \@fields = $source->pk

Returns the primary key fields, or undef if there is no primary key.

=item $fields = $source->select_fields($given)

Returns the C<fields> request for the SQL builder (see L<DBIx::QuickORM::Role::SQLBuilder>), given the C<fields> of the handle.

B<Arguments:>

=over 4

=item 1.

$given - Optional: An arrayref of field names, or a hashref of computed fields. The primary key is added to an arrayref. A hashref is used as it is. C<$given> is undef when the handle has no C<fields>.

=back

B<NOTES:>

=over 4

=item 1.

The result may be undef, which selects every field.

=item 2.

A table or join croaks if given a name it does not have. A query passes the names on unchecked.

=back

=item \%fields = $source->field_records

Returns the field records (L<DBIx::QuickORM::Map/FIELD RECORDS>), keyed by the names used in the SQL and in the fetched rows.

B<NOTES:>

=over 4

=item 1.

The hash may be shared between calls. Never change it.

=back

=item ($sql, \@binds) = $source->from_sql($dialect)

Returns the SQL that follows C<FROM>, and its binds as C<[$field, $value]> pairs.

B<Arguments:>

=over 4

=item 1.

$dialect - Required: A L<DBIx::QuickORM::Dialect>.

=back

=item ($sql, \@binds) = $source->query_sql

If the source is a query, returns its SQL and binds. A handle that adds nothing to the query runs this SQL unchanged. For any other source, returns an empty list.

=item (\@rows, \&build) = $source->results($orm, \@raw, $ingest, %opts)

Turns the fetched rows into the iterator's rows. It also returns the code that builds each row as it is handed out.

B<Arguments:>

=over 4

=item 1.

$orm - Required: The L<DBIx::QuickORM>.

=item 2.

\@raw - Required: The fetched rows, as hashrefs keyed by field name.

=item 3.

$ingest - Required: If false, the rows stay as fetched and out of the lookup table. A handle with C<no_cache()> set passes false.

=back

=over 4

=item * row_class => $class - Optional: The class set with C<row_class()> on the handle. This key is present only if the handle sets a row class, even when it sets undef.

=item * canonical => $bool - Optional: Given by C<< data_only(canonical => 1) >>. With C<< row_class => undef >>, the builder returns the row cache's own hashes instead of shallow copies.

=back

B<NOTES:>

=over 4

=item 1.

C<\&build> may be undef. The rows are then handed out as they are.

=item 2.

Ingesting happens at once. Building happens as each row is handed out.

=back

=back

=cut

requires qw/table pk select_fields field_records from_sql query_sql results/;

# Returns a hashref from each column label to the key used for it in the fetched rows, or undef when the labels are the
# keys.
sub _row_names { undef }

# Returns a hashref for each table that the source reads: 'table', and 'as' for its name in the SQL. A joined table also
# has 'link', from the fields of the table it is joined to, to its own.
sub _tables { my $table = $_[0]->table; return {table => $table, as => $table} }

# Returns the name of a temporary table or view that the source reads, or undef. Only its own connection can read it.
sub _temporary { undef }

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
