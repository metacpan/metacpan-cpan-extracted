package DBIx::QuickORM::LookupTable::Scoped;
use strict;
use warnings;

our $VERSION = '0.000042';

use Role::Tiny::With;

use parent 'DBIx::QuickORM::LookupTable';
use Object::HashBase qw{
    +depth
};

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::LookupTable::Scoped - A lookup table that checks rows at transaction boundaries and caches nothing.

=head1 DESCRIPTION

This is the lookup table for C<< lookup => 'Scoped' >>. It keeps no row cache,
so every read sends a query and returns new row data. It still protects
transactions (L</CHECKS>), but it does not catch a write from an older copy of
a row (L</"MISSING CHECKS">).

L<DBIx::QuickORM::Manual::Caching/"LOOKUP TABLES"> compares the speed and the
checks of the three lookup tables.

=head1 SYNOPSIS

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=for highlighter language=perl

    my $orm = DBIx::QuickORM->new(credentials => \%credentials, lookup => 'Scoped');

    my $ann = $orm->insert(users => {name => 'Ann'});
    my $id  = $ann->field('id');

    my $one = $orm->find(users => $id);
    my $two = $orm->find(users => $id);    # new row data: both are canonical

=head1 CHECKS

Every copy of a row is canonical, except in these cases:

=over 4

=item * Row data that is deleted, has lost its key, or is not in the database is not canonical anywhere.

=item * Row data from outside a transaction is not canonical inside it. If you write with it under C<enforce_canon>, which is the default in a transaction, the write croaks.

=item * Row data from a transaction or savepoint that rolled back is not canonical anywhere. If you write with it, the write croaks until you refresh it, even with C<enforce_canon> off.

=item * Row data read with C<no_cache()> or C<bare()> inside a transaction counts as read before the transaction began, so it is not canonical there. Outside a transaction it is canonical.

=back

When a savepoint commits, row data read or written in it counts as read in the
enclosing transaction. When the root transaction commits, that row data counts
as read outside a transaction.

=head1 MISSING CHECKS

If one of these cases matters to your program, use
L<DBIx::QuickORM::LookupTable::Identity> (the default):

=over 4

=item * An older copy of a row is still canonical, so a write from it is not caught.

=item * Row data read before a transaction is canonical again once the transaction ends, even when the transaction changed that row.

=item * Raw row data from another connection, or from a connection inherited by a forked child, is not caught.

=item * C<find()>, C<find_many()>, and C<refresh_row()> may treat the row data of another table or ORM as a row of this table. They never do so with a row object.

=back

=head1 LIMITS

C<new()> on the ORM croaks if C<retain_cache> is true. Reads always query the
database, whatever their C<cache> option.

=cut

sub init {
    my $self = shift;
    $self->SUPER::init();
    $self->{+DEPTH} = 0;
}

=head1 ATTRIBUTES AND METHODS

This class has the methods of L<DBIx::QuickORM::Role::LookupTable>. The ones
that drop rows (C<gone()>, C<forget()>, C<clear()>, C<remove_table()>) do
nothing, since the lookup table holds nothing. The method below differs from
the role's description.

=cut

sub caches { 0 }

sub lookup { undef }

sub gone         { }
sub forget       { }
sub clear        { }
sub remove_table { }

sub is_canon { $_[0]->canon_status($_[1], $_[2]) ? 0 : 1 }

sub ingest       { $_[0]->_tag($_[2]) }
sub store        { $_[0]->_tag($_[2]) }
sub update_entry { $_[0]->_tag($_[4]) }

sub ingest_many {
    my $self = shift;
    my ($table, $rows) = @_;
    $self->_tag($_) for @$rows;
    return $rows;
}

=pod

=over 4

=item $status = $lookup->canon_status($table, \%row_data)

Returns undef while the row data is canonical. Otherwise it returns a hashref. Its C<cause> key holds the reason.

B<Arguments:>

=over 4

=item 1.

$table - Required: The table name.

=item 2.

\%row_data - Required: The row hash.

=back

    my $txn    = $orm->txn;
    my $before = $orm->canon_status(users => $ann);    # {cause => 'txn'}

    my $read = $orm->find(users => $id);
    my $in   = $orm->canon_status(users => $read);     # undef
    $txn->rollback;

    my $after = $orm->canon_status(users => $ann);     # undef: outside again
    my $dead  = $orm->canon_status(users => $read);    # {cause => 'rolled_back'}

The cause is C<deleted>, C<key_lost>, C<not_in_db>, C<txn>, or C<rolled_back>.
L<DBIx::QuickORM/canon_status> explains each cause.

=back

=cut

sub canon_status {
    my $self = shift;
    my ($table, $data) = @_;

    my $stored = $self->_stored_status($data);
    return $stored if $stored;

    # _stored_status() has already reported vivified, rolled-back, key-lost and deleted row data. Outside a
    # transaction, all other row data is canonical, even data stored by another connection's open transaction.
    # Inside a transaction, row data counts as from outside it if the data was never stored in a transaction, or was
    # stored before the current transaction opened. The row state's token for the storing level tells which it is.
    return undef unless $self->{+DEPTH};
    my $token = DBIx::QuickORM::RowState->_stored_token($data);
    return {cause => 'txn'} if !$token || $token->{outside};
    return undef;
}

# {{{ Transaction events

# The row state keeps the level tokens. Only the depth is needed here.
sub begin_root       { $_[0]->{+DEPTH}++; return }
sub push_level       { $_[0]->{+DEPTH}++; return }
sub rollback_level   { $_[0]->{+DEPTH}--; return }
sub commit_level     { $_[0]->{+DEPTH}--; return }
sub clear_txn_levels { }

# }}} Transaction events

sub _tag {
    my $self = shift;
    my ($data) = @_;

    # mark_stored() is called instead of _defer_stored(), because canon_status() reads the level token before the
    # transaction ends.
    $self->{+ROW_STATES}->mark_stored($data) if $self->{+DEPTH};
    return $data;
}

with 'DBIx::QuickORM::Role::LookupTable';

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
