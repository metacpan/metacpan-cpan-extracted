package DBIx::QuickORM::LookupTable;
use strict;
use warnings;

our $VERSION = '0.000033';

use Carp qw/croak/;
use Scalar::Util qw/weaken/;

use DBIx::QuickORM::RowState();

use Object::HashBase qw{
    <connection
    <db_map
    <retain
    <debug
    <row_states
};

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::LookupTable - Base class for the lookup tables.

=head1 DESCRIPTION

A lookup table decides which row hashes are canonical, and may cache rows by
primary key. Each Connection builds one, of the class the ORM's C<lookup>
argument names (C<< lookup => 'Identity' >> unless given). A bare name gets
the C<DBIx::QuickORM::LookupTable::> prefix, and a leading C<+> marks a fully
qualified class. The class is loaded when needed, and must compose
L<DBIx::QuickORM::Role::LookupTable>, which says what the Connection calls.

=over 4

=item L<DBIx::QuickORM::LookupTable::Identity>

The default. One canonical hash per table and primary key, cached, with
writes and re-reads replacing it, inside and outside transactions.

=item L<DBIx::QuickORM::LookupTable::Scoped>

No cache, and every copy of a row canonical, except across a transaction
boundary: row data from outside a transaction cannot write in it, and row data
from one that rolled back cannot write anywhere.

=item L<DBIx::QuickORM::LookupTable::Unchecked>

No cache, and all row data canonical: no checks at all.

=back

This class holds what every implementation needs from its Connection. An
implementation need not inherit it, but then must hold the connection weakly
itself.

=head1 SYNOPSIS

    # one that ships, by its short name
    my $orm    = DBIx::QuickORM->new(credentials => \%credentials, lookup => 'Scoped');
    my $lookup = $orm->connection->lookup;    # a DBIx::QuickORM::LookupTable::Scoped

    # one of your own, by its full name
    my $mine = DBIx::QuickORM->new(credentials => \%credentials, lookup => '+My::LookupTable');

L<DBIx::QuickORM::Role::LookupTable> shows how to write one.

=head1 ATTRIBUTES

Each but C<connection> comes from the connection unless given.

=over 4

=item $conn = $lookup->connection

Required: the L<DBIx::QuickORM::Connection>, held weakly, since it holds the
lookup table. Once the connection is freed the lookup table cannot be used,
so nothing should keep one past its connection.

=item $map = $lookup->db_map

The connection's L<DBIx::QuickORM::Map>, which gives each table's primary key.

=item $bool = $lookup->retain

The connection's C<retain_cache>.

=item $debug = $lookup->debug

The connection's L<DBIx::QuickORM::Debug>, or undef.

=item $rs = $lookup->row_states

The connection's L<DBIx::QuickORM::RowState>, through which an implementation
marks the hashes it holds.

=back

=cut

sub init {
    my $self = shift;
    my $conn = $self->{+CONNECTION} or croak "'connection' is required";
    $self->{+DB_MAP}     = $conn->db_map       unless exists $self->{+DB_MAP};
    $self->{+RETAIN}     = $conn->retain_cache unless exists $self->{+RETAIN};
    $self->{+DEBUG}      = $conn->debug        unless exists $self->{+DEBUG};
    $self->{+ROW_STATES} = $conn->row_states   unless exists $self->{+ROW_STATES};
    weaken($self->{+CONNECTION});
}

=head1 PRIVATE METHODS

=over 4

=item $status = $lookup->_stored_status(\%row_data)

The C<canon_status> of row data that is not in the database, from its
L<DBIx::QuickORM::RowState>: C<deleted> (with the marking call under
C<debug>) or C<not_in_db>. Undef for row data with neither mark.

=back

=cut

sub _stored_status {
    my $self   = shift;
    my ($data) = @_;
    my $state  = DBIx::QuickORM::RowState->state($data) or return undef;
    return {cause => 'not_in_db'} if $state eq 'vivified';
    my $by = $self->{+DEBUG} && $self->{+DEBUG}->deleted_by(DBIx::QuickORM::RowState->deleted_origin($data));
    return {cause => 'deleted', $by ? (by => $by) : ()};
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
