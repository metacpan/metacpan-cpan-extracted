package DBIx::QuickORM::LookupTable::Scoped;
use strict;
use warnings;

our $VERSION = '0.000033';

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

C<< lookup => 'Scoped' >>. Rows work much as in L<DBIx::Class>: every read
gives new row data, nothing is cached, and two copies of one row are both
canonical. The one protection kept is the transaction boundary: row data from
outside a transaction is not canonical inside it, and row data from a
transaction that rolled back is not canonical anywhere. Writing with either
croaks under C<enforce_canon>, which inside a transaction is the default.

It implements L<DBIx::QuickORM::Role::LookupTable> and inherits
L<DBIx::QuickORM::LookupTable>.

=over 4

=item *

Row data read or written inside a transaction is tagged with that
transaction or savepoint (a fieldhash keyed by the hash, never stored in it).
It is canonical while its level is open. A savepoint commit hands its rows to
the enclosing level, a root commit makes them outside rows, and a rollback
ends them for good.

=item *

Row data from outside any transaction is not tagged, so outside a
transaction a read costs nothing beyond returning the row. Inside a
transaction untagged row data is not canonical.

=back

=head2 Risks

Only the boundary is checked:

=over 4

=item *

A stale copy of a row is canonical, inside a transaction or out: two reads
give two copies, and a write from the older one is not caught. Neither is a
row a forked child inherited, nor raw row data from another connection given to this one's CRUD
operations. Row objects always use their own ORM, so only raw hashes reach
the wrong connection.

=item *

Row data read before a transaction is canonical again once it ends, after a
commit too, even when the transaction changed that row. Such a copy holds the
old values, and a write from it can put them back.

=item *

Rows read around the lookup table (C<no_cache>, C<bare>) are never tagged.
Outside a transaction they are canonical, unlike with the default lookup
table. Inside one they count as read before it began, even when read in it.

=back

Use L<DBIx::QuickORM::LookupTable::Identity> (the default) where these
matter. C<retain_cache> croaks with this lookup table, and C<cache> options
always miss.

=head1 SYNOPSIS

    my $orm = DBIx::QuickORM->new(credentials => \%credentials, lookup => 'Scoped');

    my $ann = $orm->insert(users => {name => 'Ann'});
    my $id  = $ann->field('id');

    my $one = $orm->find(users => $id);
    my $two = $orm->find(users => $id);    # new row data: both are canonical

=cut

sub init {
    my $self = shift;
    $self->SUPER::init();
    fieldhash my %tags;
    $self->{+TAGS}   = \%tags;
    $self->{+LEVELS} = [];
}

=head1 PUBLIC METHODS

The role's, as described in L<DBIx::QuickORM::Role::LookupTable>. Those that
drop rows (C<gone>, C<forget>, C<clear>, C<remove_table>) do nothing, since
nothing is held. The examples continue the SYNOPSIS.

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

=over 4

=item $status = $lookup->canon_status($table, \%row_data)

Undef while canonical, otherwise a hashref with its C<cause>. The ORM's
C<canon_status> calls it with a row's row data:

    my $txn    = $orm->txn;
    my $before = $orm->canon_status(users => $ann);    # {cause => 'txn'}

    my $read = $orm->find(users => $id);
    my $in   = $orm->canon_status(users => $read);     # undef
    $txn->rollback;

    my $after = $orm->canon_status(users => $ann);     # undef: outside again
    my $dead  = $orm->canon_status(users => $read);    # {cause => 'rolled_back'}

The causes: C<deleted> or C<not_in_db> (from the row's
L<DBIx::QuickORM::RowState>), C<txn> for row data from outside the open
transaction, or C<rolled_back> for row data from a transaction or savepoint
that rolled back, or whose outcome is unknown (C<clear_txn_levels>).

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

=over 4

=item $text = $lookup->canon_reason(\%status)

Adds C<rolled_back> to the role's.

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

=head1 PRIVATE METHODS

=over 4

=item $row_data = $lookup->_tag(\%row_data)

Tags the row data with the open level, if any, and returns it.

=item $token = $lookup->_resolve($token)

Follows a token through the savepoint commits that handed it on, to the level
token that decides: open, dead (rolled back), or outside (root committed).

=back

=cut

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
