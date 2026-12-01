package DBIx::QuickORM::RowState;
use strict;
use warnings;

our $VERSION = '0.000033';

use Hash::Util::FieldHash qw/fieldhash/;
use Scalar::Util qw/refaddr/;

use Object::HashBase qw{
    <debug
    +levels
};

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::RowState - Whether a row hash is stored, kept beside it.

=head1 DESCRIPTION

A little state for row hashes, keyed by the hash itself (a fieldhash), never
stored in it. Each mark is present only when it applies:

=over 4

=item *

C<deleted>: set by a row C<delete>, a C<delete_row>, and a refresh or find
that finds nothing in the database. A miss from the cache alone marks
nothing. A handle's bulk delete marks nothing, unless given C<mark_deleted>.

=item *

C<vivified>: the hash was built by the ORM's C<vivify>, never read from the
database, or its insert was rolled back.

=back

The marks are shared by every connection, so the class methods read and
write them with no instance. Each Connection also holds an instance, which
makes the marks follow its transactions:

=over 4

=item *

A hash marked deleted inside a transaction is unmarked when that level rolls
back, and so is every copy made of it with C<copy>.

=item *

A hash inserted inside a transaction (C<mark_inserted>) is marked vivified
when that level rolls back. A hash inserted and then deleted in it ends up
vivified too, and so does the new hash of a row inserted and then updated or
refreshed in it (C<carry_inserted>).

=back

A savepoint commit carries both records to its parent. A root commit drops
them. The Connection's transaction code calls the level methods, for every
lookup table implementation alike.

=head1 SYNOPSIS

    my $row_data = {
        id   => 1,
        name => 'Ann',
    };

    my $state = DBIx::QuickORM::RowState->state($row_data);    # 'deleted', 'vivified', or undef

    # one of its own: a Connection's follows that Connection's transactions
    my $rs = DBIx::QuickORM::RowState->new;
    $rs->push_level;                  # a transaction or savepoint begins
    $rs->mark_inserted($row_data);
    $rs->rollback_level;              # $row_data is now vivified

=head1 ATTRIBUTES

=over 4

=item $debug = $rs->debug

The ORM's L<DBIx::QuickORM::Debug>, or undef. With one, C<mark_deleted>
notes the call that marked each hash.

=back

=cut

# {deleted => 1 or the hash a copy follows, vivified => 1}, each only when it applies.
fieldhash my %STATE;

sub init { $_[0]->{+LEVELS} = [] }

=head1 PUBLIC METHODS

These may be called on the class or on an instance.

=over 4

=item $state = DBIx::QuickORM::RowState->state(\%row_data)

C<'deleted'>, C<'vivified'>, or undef for a hash with neither mark.

=item DBIx::QuickORM::RowState->mark_vivified(\%row_data)

Marks a hash vivified (built by C<vivify>). No rollback undoes it.

=back

=cut

sub mark_vivified { $STATE{$_[1]}->{vivified} = 1; return }

sub state {
    my $state = $STATE{$_[1]} or return undef;
    my $del   = $state->{deleted};
    return $_[0]->state($del) if ref $del;    # a copy follows the hash it was copied from
    return $del ? 'deleted' : $state->{vivified} ? 'vivified' : undef;
}

=over 4

=item $origin = DBIx::QuickORM::RowState->deleted_origin(\%row_data)

For a hash that reads as deleted, the hash first marked: itself, or for a copy,
the hash it follows.

=back

=cut

sub deleted_origin {
    my $data = $_[1];
    $data = $STATE{$data}->{deleted} while $STATE{$data} && ref $STATE{$data}->{deleted};
    return $data;
}

=over 4

=item DBIx::QuickORM::RowState->copy(\%from, \%to)

Gives a copy of a row hash the original's state.

    my $rs = DBIx::QuickORM::RowState->new;
    my $data = {
        id   => 1,
        name => 'Ann',
    };

    $rs->push_level;
    $rs->mark_deleted($data);

    my $copy = {%$data};
    DBIx::QuickORM::RowState->copy($data, $copy);
    my $origin = DBIx::QuickORM::RowState->deleted_origin($copy);    # $data
    my $gone   = DBIx::QuickORM::RowState->state($copy);             # 'deleted'

    $rs->rollback_level;
    my $state = DBIx::QuickORM::RowState->state($copy);              # undef: unmarked with $data

A deleted copy follows the hash first marked deleted, so a rollback that
unmarks that hash unmarks the copy too.

=back

=cut

sub copy {
    my (undef, $from, $to) = @_;
    my $state = $STATE{$from} or return;
    $STATE{$to}->{vivified} = 1                                                  if $state->{vivified};
    $STATE{$to}->{deleted}  = ref($state->{deleted}) ? $state->{deleted} : $from if $state->{deleted};
    return;
}

=pod

The rest are instance methods.

=over 4

=item $rs->push_level

A transaction or savepoint began.

=item $rs->commit_level

The innermost one committed: a savepoint carries its records to its parent,
a root transaction drops them.

    my $rs   = DBIx::QuickORM::RowState->new;
    my $data = {
        id   => 1,
        name => 'Ann',
    };

    $rs->push_level;        # a transaction
    $rs->push_level;        # a savepoint
    $rs->mark_inserted($data);
    $rs->commit_level;      # the savepoint hands its record to the transaction
    $rs->rollback_level;    # so the transaction's rollback marks $data vivified

=item $rs->rollback_level

The innermost one rolled back: unmarks the hashes it marked deleted, then
marks the hashes it inserted vivified.

=item $rs->clear_levels

For a transaction whose outcome is unknown: forgets every level's records,
keeping the number of levels, so nothing is unmarked or marked later.

    my $rs   = DBIx::QuickORM::RowState->new;
    my $data = {
        id   => 1,
        name => 'Ann',
    };

    $rs->push_level;
    $rs->mark_inserted($data);
    $rs->clear_levels;      # the outcome is unknown
    $rs->rollback_level;    # marks nothing: $data has no state

=back

=cut

sub push_level { push @{$_[0]->{+LEVELS}} => undef; return }

sub clear_levels { $_ = undef for @{$_[0]->{+LEVELS}}; return }

sub commit_level {
    my $self   = shift;
    my $levels = $self->{+LEVELS};
    my $mark   = pop @$levels or return;
    return unless @$levels;

    my $into = $levels->[-1] //= {};
    push @{$into->{deleted}} => @{$mark->{deleted}} if $mark->{deleted};
    $into->{inserted}->{refaddr($_)} = $_ for values %{$mark->{inserted} // {}};
    return;
}

sub rollback_level {
    my $self = shift;
    my $mark = pop @{$self->{+LEVELS}} or return;
    for my $data (@{$mark->{deleted} // []}) {
        delete $STATE{$data}->{deleted};
        delete $STATE{$data} unless %{$STATE{$data}};
    }
    $STATE{$_}->{vivified} = 1 for values %{$mark->{inserted} // {}};
    return;
}

=over 4

=item $rs->mark_deleted(@row_data)

Marks each hash deleted, unless it already reads as deleted. Inside a
transaction the top level records the hashes it newly marked, so rolling that
level back unmarks them. A copy that follows a hash a rollback unmarked is
marked in its own right.

=back

=cut

sub mark_deleted {
    my $self   = shift;
    my $levels = $self->{+LEVELS};
    my $level  = @$levels ? ($levels->[-1] //= {}) : undef;
    for my $data (@_) {
        next if ($self->state($data) // '') eq 'deleted';
        $STATE{$data}->{deleted} = 1;    # also replaces a copy's stale follow of an unmarked hash
        $self->{+DEBUG}->note_deleted($data) if $self->{+DEBUG};
        push @{$level->{deleted}} => $data if $level;
    }
    return;
}

=over 4

=item $rs->mark_inserted(@row_data)

Records each hash as inserted in the top level, so rolling that level back
marks it vivified. Does nothing outside a transaction.

=item $rs->carry_inserted(\%old, \%new)

For a write or refresh that gave a row new row data: when an open level
recorded the old hash as inserted, it records the new one too, so a rollback
of that level marks both vivified.

    my $rs = DBIx::QuickORM::RowState->new;
    my $old = {
        id   => 1,
        name => 'Ann',
    };

    $rs->push_level;
    $rs->mark_inserted($old);

    # an update gave the row new row data
    my $new = {
        id   => 1,
        name => 'Annie',
    };
    $rs->carry_inserted($old, $new);

    $rs->rollback_level;    # both are now vivified

Does nothing outside a transaction.

=back

=cut

sub mark_inserted {
    my $self   = shift;
    my $levels = $self->{+LEVELS};
    return unless @$levels;
    my $set = ($levels->[-1] //= {})->{inserted} //= {};
    $set->{refaddr($_)} = $_ for @_;
    return;
}

sub carry_inserted {
    my $self = shift;
    my ($old, $new) = @_;
    my $levels = $self->{+LEVELS};
    return unless @$levels && $old && $new && $old != $new;
    my $id = refaddr($old);
    for my $mark (@$levels) {
        my $set = $mark && $mark->{inserted} or next;
        $set->{refaddr($new)} = $new if $set->{$id};
    }
    return;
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
