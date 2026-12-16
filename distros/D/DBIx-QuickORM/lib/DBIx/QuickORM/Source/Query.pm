package DBIx::QuickORM::Source::Query;
use strict;
use warnings;

our $VERSION = '0.000038';

use Carp qw/croak/;

use Object::HashBase qw{
    <sql
    <binds
};

use Role::Tiny::With qw/with/;
with 'DBIx::QuickORM::Role::Source';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Source::Query - A query as a source.

=head1 DESCRIPTION

This module is internal to this distribution. It holds an SQL query and its binds, for a handle to use as its source (L<DBIx::QuickORM::Role::Source>).

=head1 ATTRIBUTES AND METHODS

=over 4

=item $sql = $source->sql

Returns the SQL of the query as a string.

B<NOTES:>

=over 4

=item 1.

The SQL is required and must not be blank. It is run as written.

=back

=item \@binds = $source->binds

Returns an arrayref of the bind values for the SQL. The default is an empty arrayref.

B<NOTES:>

=over 4

=item 1.

The binds are sent without types.

=back

=back

=cut

sub init {
    my $self = shift;

    my $sql = $self->{+SQL};
    croak "A query source needs its SQL as a string" unless defined($sql) && !ref($sql) && $sql =~ m/\S/;
    croak "'binds' must be an arrayref"              unless ref($self->{+BINDS} //= []) eq 'ARRAY';
}

=pod

=over 4

=item undef = $source->table

=item undef = $source->pk

Both return undef. A query has no table, so it has no primary key.

=item $fields = $source->select_fields($given)

Returns C<$given> as it is. C<$given> is the value set with C<fields()> on the handle, or undef to select every field returned by the query.

B<Arguments:>

=over 4

=item 1.

$given - Optional: The value set with C<fields()> on the handle.

=back

=item {} = $source->field_records

Returns an empty hashref. Fields returned by a query have no field records.

=back

=cut

sub table         { undef }
sub pk            { undef }
sub select_fields { $_[1] }
sub field_records { +{} }

=pod

=over 4

=item ($sql, \@binds) = $source->from_sql($dialect)

Returns the query in parentheses, aliased C<qorm_query>. The handle uses this when it adds a C<where>, an order, a window, or fields.

B<Arguments:>

=over 4

=item 1.

$dialect - Required: A L<DBIx::QuickORM::Dialect>. It is not used.

=back

B<NOTES:>

=over 4

=item 1.

Some databases require distinct field names in the results of a subquery.

=item 2.

An C<ORDER BY> inside the query may be lost.

=back

=back

=cut

sub from_sql {
    my $self = shift;
    my ($sql, $binds) = $self->query_sql;
    return ("($sql) qorm_query", $binds);
}

=pod

=over 4

=item ($sql, \@binds) = $source->query_sql

Returns the query and its binds. When the handle adds nothing, it runs them as they are.

=back

=cut

sub query_sql {
    my $self = shift;
    return ($self->{+SQL}, [map { [undef, $_] } @{$self->{+BINDS}}]);
}

=pod

=over 4

=item (\@rows, \&build) = $source->results($orm, \@raw, $ingest, %opts)

Returns the rows as fetched and a builder for them. The builder uses the class set with C<row_class()> on the handle. If the handle did not set one, the builder uses the ORM's row class.

B<Arguments:>

=over 4

=item 1.

$orm - Required: The L<DBIx::QuickORM>.

=item 2.

\@raw - Required: The fetched rows.

=item 3.

$ingest - Required: It is not used. The rows belong to no table, so they bypass the lookup table.

=back

=over 4

=item * row_class => $class - Optional: The class set with C<row_class()> on the handle.

=item * canonical => $bool - Optional: Not used. The rows are never cached, so they are never copied.

=back

=back

=cut

sub results {
    my $self = shift;
    my ($orm, $raw, $ingest, %opts) = @_;
    return ($raw, $orm->_row_builder(undef, %opts));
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
