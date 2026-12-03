package DBIx::QuickORM::RowState;
use strict;
use warnings;

our $VERSION = '0.000034';

use Hash::Util::FieldHash qw/fieldhash/;
use Scalar::Util qw/refaddr/;

use Object::HashBase qw{
    <debug
    +levels
};

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::RowState - Whether a row hash is deleted or not yet inserted.

=head1 DESCRIPTION

Keeps marks beside row hashes, never in them. The C<deleted> mark is for a row
deleted from the database, and the C<vivified> mark is for a row not inserted
yet. Rows read the marks through C<is_in_db()> and C<was_deleted()>. Each
connection holds an instance that undoes or sets marks as its transactions roll
back.

=head1 SYNOPSIS

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=for highlighter language=perl

    my $row_data = {
        id   => 1,
        name => 'Ann',
    };

    my $state = DBIx::QuickORM::RowState->state($row_data);    # 'deleted', 'vivified', or undef

    my $rs = DBIx::QuickORM::RowState->new;
    $rs->push_level;                  # a transaction or savepoint begins
    $rs->mark_inserted($row_data);
    $rs->rollback_level;              # $row_data is now vivified

B<NOTES:>

=over 4

=item 1.

The marks are global, shared by every connection. The class methods read and write them with no instance.

=item 2.

When a level rolls back, it unmarks the hashes it marked deleted, and marks the hashes it inserted vivified.

=item 3.

When a savepoint commits, it hands its records to its parent. When a root transaction commits, it drops them.

=item 4.

The connection pushes, commits, and rolls back a level with each transaction and savepoint, whichever lookup table the ORM uses.

=back

For more details see L<DBIx::QuickORM::Manual::Caching>.

=head1 ATTRIBUTES AND METHODS

=over 4

=item $debug = $rs->debug

Returns the L<DBIx::QuickORM::Debug> object given to C<new()>, or undef if none was given.

B<NOTES:>

=over 4

=item 1.

With a L<DBIx::QuickORM::Debug>, C<mark_deleted()> notes the call that marked each hash.

=back

=back

=cut

# {deleted => 1 or the hash a copy follows, vivified => 1}, each only when it applies.
fieldhash my %STATE;

sub init { $_[0]->{+LEVELS} = [] }

=pod

=over 4

=item $state = DBIx::QuickORM::RowState->state(\%row_data)

Returns C<'deleted'> or C<'vivified'>, or undef if the hash has neither mark.

    my $state = DBIx::QuickORM::RowState->state($row_data);

=item DBIx::QuickORM::RowState->mark_vivified(\%row_data)

Marks a hash vivified, meaning C<vivify()> built it and it was never read from the database.

    DBIx::QuickORM::RowState->mark_vivified($row_data);

B<NOTES:>

=over 4

=item 1.

No rollback undoes this mark.

=back

=back

=cut

sub mark_vivified { $STATE{$_[1]}->{vivified} = 1; return }

sub state {
    my $state = $STATE{$_[1]} or return undef;
    my $del   = $state->{deleted};
    return $_[0]->state($del) if ref $del;    # a copy follows the hash it was copied from
    return $del ? 'deleted' : $state->{vivified} ? 'vivified' : undef;
}

=pod

=over 4

=item $origin = DBIx::QuickORM::RowState->deleted_origin(\%row_data)

For a hash that reads as deleted, returns the hash that was marked first. That
is the hash itself, or for a copy, the hash the copy follows. The example under
C<copy()> shows this.

    my $origin = DBIx::QuickORM::RowState->deleted_origin($copy);

=back

=cut

sub deleted_origin {
    my $data = $_[1];
    $data = $STATE{$data}->{deleted} while $STATE{$data} && ref $STATE{$data}->{deleted};
    return $data;
}

=pod

=over 4

=item DBIx::QuickORM::RowState->copy(\%from, \%to)

Gives a copy of a row hash the original's marks. A deleted copy follows the
original, so a rollback that unmarks the original unmarks the copy too.

    my $rs   = DBIx::QuickORM::RowState->new;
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
    my $state = DBIx::QuickORM::RowState->state($copy);              # undef, unmarked along with $data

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

=over 4

=item $rs->push_level

Tells the instance that a transaction or savepoint began.

    $rs->push_level;

=item $rs->commit_level

Tells the instance that the innermost level committed. A savepoint hands its
records to its parent, and a root transaction drops them.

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

Tells the instance that the innermost level rolled back. It unmarks the hashes it marked deleted, then
marks the hashes it inserted vivified.

    $rs->rollback_level;

=item $rs->clear_levels

Forgets every level's records, for a transaction whose outcome is unknown.
The number of levels stays, so nothing is unmarked or marked later.

    my $rs   = DBIx::QuickORM::RowState->new;
    my $data = {
        id   => 1,
        name => 'Ann',
    };

    $rs->push_level;
    $rs->mark_inserted($data);
    $rs->clear_levels;      # the outcome is unknown
    $rs->rollback_level;    # marks nothing, because $data has no state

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

=pod

=over 4

=item $rs->mark_deleted(@row_data)

Marks each hash deleted, unless it already reads as deleted. Inside a
transaction, the innermost level records the mark, so rolling back that level
unmarks the hash.

    $rs->mark_deleted($data);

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

=pod

=over 4

=item $rs->mark_inserted(@row_data)

Records each hash as inserted in the innermost level, so rolling back that
level marks the hash vivified. Does nothing outside a transaction.

    $rs->mark_inserted($row_data);

=item $rs->carry_inserted(\%old, \%new)

When a write or refresh gave a row new row data, records the new hash as
inserted wherever the old one is. A rollback then marks both vivified.

    my $rs  = DBIx::QuickORM::RowState->new;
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

B<NOTES:>

=over 4

=item 1.

Does nothing outside a transaction.

=back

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
