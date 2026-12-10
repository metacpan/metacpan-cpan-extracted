package DBIx::QuickORM::LookupTable::Scoped;
use strict;
use warnings;

our $VERSION = '0.000035';

use Hash::Util::FieldHash qw/fieldhash/;
use Role::Tiny::With;

use parent 'DBIx::QuickORM::LookupTable';
use Object::HashBase qw{
    +levels
    +tags
};

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::LookupTable::Scoped - Guard transaction boundaries, with no row cache.

=head1 DESCRIPTION

This is the lookup table for C<< lookup => 'Scoped' >>. It caches nothing, so
rows work much as they do in L<DBIx::Class>. Its only checks are at transaction
boundaries.

=head1 SYNOPSIS

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=for highlighter language=perl

    my $orm = DBIx::QuickORM->new(credentials => \%credentials, lookup => 'Scoped');

    my $ann = $orm->insert(users => {name => 'Ann'});
    my $id  = $ann->field('id');

    my $one = $orm->find(users => $id);
    my $two = $orm->find(users => $id);    # new row data: both are canonical

B<NOTES:>

=over 4

=item 1.

Every read returns new row data. Every copy of a row is canonical, except in the cases below.

=item 2.

Row data from outside a transaction is not canonical inside it. If you write with it under C<enforce_canon>, the default in a transaction, the write croaks.

=item 3.

Row data from a transaction or savepoint that rolled back is not canonical anywhere.

=item 4.

When a savepoint commits, its rows pass to the enclosing level. When the root transaction commits, they become outside rows.

=item 5.

A stale copy is still canonical, so a write from an older copy of a row is not caught.

=item 6.

Row data read before a transaction is canonical again once it ends, even when the transaction changed that row.

=item 7.

Rows read around the lookup table (with C<no_cache()> or C<bare()>) are canonical outside a transaction. Inside one, they count as read before it began.

=item 8.

The lookup table does not catch raw row data from another connection, or from a connection a forked child inherited.

=item 9.

The ORM croaks if C<retain_cache> is set, and C<cache> options always miss.

=item 10.

Use L<DBIx::QuickORM::LookupTable::Identity> (the default) where these risks matter.

=back

For more details see L<DBIx::QuickORM::Manual::Caching/"LOOKUP TABLES">.

=cut

sub init {
    my $self = shift;
    $self->SUPER::init();
    fieldhash my %tags;
    $self->{+TAGS}   = \%tags;
    $self->{+LEVELS} = [];
}

=head1 ATTRIBUTES AND METHODS

This class has the methods of L<DBIx::QuickORM::Role::LookupTable>. The ones
that drop rows (C<gone()>, C<forget()>, C<clear()>, C<remove_table()>) do
nothing, since the lookup table holds nothing. The methods below differ from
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

Returns undef while the row data is canonical. Otherwise it returns a hashref whose C<cause> says why not.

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

B<What each cause means:>

=over 4

=item * C<deleted>, C<not_in_db> - The row's L<DBIx::QuickORM::RowState> marks it so.

=item * C<txn> - The row data is from outside the open transaction.

=item * C<rolled_back> - The row data is from a transaction or savepoint that rolled back, or whose outcome is unknown.

=back

=back

=cut

sub canon_status {
    my $self = shift;
    my ($table, $data) = @_;

    my $stored = $self->_stored_status($data);
    return $stored if $stored;

    my $token = $self->_resolve($self->{+TAGS}->{$data});
    return {cause => 'rolled_back'} if $token && $token->{dead};

    # Outside, and data from before the open transaction, are both "outside".
    my $outside = !$token || $token->{outside};
    return undef if $outside xor @{$self->{+LEVELS}};
    return {cause => 'txn'};
}

=pod

=over 4

=item $text = $lookup->canon_reason(\%status)

Does what C<canon_reason()> in L<DBIx::QuickORM::Role::LookupTable> does, and also covers the C<rolled_back> cause.

B<Arguments:>

=over 4

=item 1.

\%status - Required: A result from C<canon_status()>.

=back

    my $text = $orm->connection->lookup->canon_reason({cause => 'rolled_back'});
    # 'it was read or written in a transaction that rolled back.'

=back

=cut

sub canon_reason {
    my $self = shift;
    my ($status) = @_;
    return 'it was read or written in a transaction that rolled back.' if $status->{cause} eq 'rolled_back';
    return $self->DBIx::QuickORM::Role::LookupTable::canon_reason($status);
}

# {{{ Transaction events

sub begin_root     { push @{$_[0]->{+LEVELS}} => {}; return }
sub push_level     { push @{$_[0]->{+LEVELS}} => {}; return }
sub rollback_level { (pop @{$_[0]->{+LEVELS}})->{dead} = 1; return }

sub commit_level {
    my $self   = shift;
    my $levels = $self->{+LEVELS};
    my $token  = pop @$levels;
    if   (@$levels) { $token->{into}    = $levels->[-1] }
    else            { $token->{outside} = 1 }
    return;
}

sub clear_txn_levels {
    my $self = shift;
    for my $level (@{$self->{+LEVELS}}) {
        $level->{dead} = 1;
        $level = {};
    }
    return;
}

# }}} Transaction events

sub _tag {
    my $self   = shift;
    my ($data) = @_;
    my $levels = $self->{+LEVELS};
    $self->{+TAGS}->{$data} = $levels->[-1] if @$levels;
    return $data;
}

sub _resolve {
    my $self = shift;
    my ($token) = @_;
    $token = $token->{into} while $token && $token->{into};
    return $token;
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
