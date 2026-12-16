package DBIx::QuickORM::LookupTable;
use strict;
use warnings;

our $VERSION = '0.000038';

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

This is the base class for lookup tables. A lookup table decides which row hashes are
canonical, and may cache rows by primary key. Each connection builds one, from
the class named by the C<lookup> argument to the ORM. This base class provides
the attributes every implementation takes from its connection: the map, the
C<retain> setting, the debug object, and the row states.

=head1 SYNOPSIS

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=for highlighter language=perl

    # a lookup table that ships, by its short name
    my $orm    = DBIx::QuickORM->new(credentials => \%credentials, lookup => 'Scoped');
    my $lookup = $orm->connection->lookup;    # a DBIx::QuickORM::LookupTable::Scoped

    # a lookup table of your own, by its full class name
    my $mine = DBIx::QuickORM->new(credentials => \%credentials, lookup => '+My::LookupTable');

B<NOTES:>

=over 4

=item 1.

L<DBIx::QuickORM::LookupTable::Identity> is the default. It caches one canonical hash per row.

=item 2.

L<DBIx::QuickORM::LookupTable::Scoped> caches nothing and checks only transaction boundaries.

=item 3.

L<DBIx::QuickORM::LookupTable::Unchecked> caches nothing and checks nothing.

=item 4.

A bare name gets the C<DBIx::QuickORM::LookupTable::> prefix. A leading C<+> marks a full class name.

=item 5.

The class is loaded when needed. It must compose L<DBIx::QuickORM::Role::LookupTable>, which shows how to write a lookup table.

=item 6.

An implementation does not have to inherit this class. If it does not, it must hold its connection weakly itself.

=back

For more details see L<DBIx::QuickORM::Manual::Caching/"LOOKUP TABLES">.

=head1 ATTRIBUTES AND METHODS

Unless given to C<new()>, every attribute except C<connection> is taken from the connection.

=over 4

=item $conn = $lookup->connection

Returns the L<DBIx::QuickORM::Connection> this lookup table belongs to.

B<NOTES:>

=over 4

=item 1.

C<new()> croaks if it is not given. The lookup table holds the connection weakly, since the connection holds the lookup table.

=item 2.

The lookup table cannot be used once its connection is freed.

=back

=item $map = $lookup->db_map

Returns the L<DBIx::QuickORM::Map> the lookup table reads primary keys from.

B<NOTES:>

=over 4

=item 1.

The default is the connection's L<DBIx::QuickORM::Map>.

=back

=item $bool = $lookup->retain

Returns true if the lookup table keeps cached rows alive after the program drops them, instead of holding them weakly.

B<NOTES:>

=over 4

=item 1.

The default is the connection's C<retain_cache> setting.

=back

=item $debug = $lookup->debug

Returns the L<DBIx::QuickORM::Debug> object the lookup table records into, or undef if no debug object is set.

B<NOTES:>

=over 4

=item 1.

The default is the connection's L<DBIx::QuickORM::Debug> object, or undef when the connection has no debug object.

=back

=item $rs = $lookup->row_states

Returns the L<DBIx::QuickORM::RowState> object that marks rows as deleted or not yet inserted.

B<NOTES:>

=over 4

=item 1.

The default is the connection's L<DBIx::QuickORM::RowState>. An implementation uses this object to mark its row hashes.

=back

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

sub _stored_status {
    my $self   = shift;
    my ($data) = @_;
    my $state  = DBIx::QuickORM::RowState->state($data) or return undef;
    return {cause => 'not_in_db'}                                                                              if $state eq 'vivified';
    return {cause => DBIx::QuickORM::RowState->rolled_back($data) eq 'inserted' ? 'not_in_db' : 'rolled_back'} if $state eq 'rolled_back';
    if ($state eq 'key_lost') {
        my $by = DBIx::QuickORM::RowState->key_lost_by($data);
        return {cause => 'key_lost', ref($by) ? (by => $by) : ()};
    }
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
