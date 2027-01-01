package DBIx::QuickORM::RowState;
use strict;
use warnings;

our $VERSION = '0.000042';

use Hash::Util::FieldHash qw/fieldhash/;
use Scalar::Util qw/blessed refaddr weaken/;

use Object::HashBase qw{
    <debug
    +levels
};

# A level's stored set is first compacted past this many addresses.
use constant STORED_MIN => 32;

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::RowState - Tracks row hashes that are deleted, not yet inserted, rolled back, or missing their key.

=head1 DESCRIPTION

This class keeps a mark beside a row hash, and never changes the hash. Rows
read the marks through C<is_in_db()> and C<was_deleted()>. Each connection
holds an instance, which sets the marks and corrects them when a transaction
rolls back. The marks are:

=over 4

=item * C<deleted> - The row was deleted from the database.

=item * C<vivified> - The row was built by C<vivify()> and is not inserted yet.

=item * C<rolled_back> - The row data was stored by a transaction or savepoint that then rolled back.

=item * C<key_lost> - The primary key of the row is unknown. A write set the key with C<sql()> and the database could not return it, an insert stored the key as C<NULL>, or an insert reported no row. After an insert that reported no row, the row may or may not have been written.

=back

=head1 SYNOPSIS

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=for highlighter language=perl

    my $row_data = {
        id   => 1,
        name => 'Ann',
    };

    my $state = DBIx::QuickORM::RowState->state($row_data);    # 'deleted', 'rolled_back', 'key_lost', 'vivified', or undef

    my $rs = DBIx::QuickORM::RowState->new;
    $rs->push_level;                  # a transaction or savepoint begins
    $rs->mark_inserted($row_data);
    $rs->rollback_level;              # $row_data is now rolled_back

B<NOTES:>

=over 4

=item 1.

The marks are global, shared by every connection. The class methods read and write them with no instance.

=item 2.

Each open transaction or savepoint is a level. When a level rolls back, the hashes marked deleted in it lose that mark, and so do the old hashes marked C<key_lost> in it. The hashes stored or inserted in that level become C<rolled_back>.

=item 3.

When a savepoint commits, its records move to its parent. When a root transaction commits, its records are discarded.

=item 4.

The connection pushes, commits, and rolls back a level with each transaction and savepoint, whichever lookup table the ORM uses.

=back

For more details see L<DBIx::QuickORM::Manual::Caching>.

=head1 ATTRIBUTES AND METHODS

=over 4

=item $debug = $rs->debug

Returns the L<DBIx::QuickORM::Debug> object given to C<new()>, or undef if it was not given.

B<NOTES:>

=over 4

=item 1.

With a L<DBIx::QuickORM::Debug>, C<mark_deleted()> notes the call that marked each hash.

=back

=back

=cut

# Per hash: deleted (1, or the hash a copy follows), key_lost (the write's frame, or 1), vivified (1), stored and
# inserted (the level token of the transaction that last stored or inserted the hash), and stored_via (the hash a
# copy follows for 'stored'). Each key is set only when it applies. A level token is the level's own record. A
# rollback makes it {dead => 1}, a savepoint commit {into => $parent}, and a root commit {outside => 1}.
# mark_stored() sets 'stored' at once, and _defer_stored() sets it only when the level rolls back.
fieldhash my %STATE;

sub init { $_[0]->{+LEVELS} = [] }

=pod

=over 4

=item $state = DBIx::QuickORM::RowState->state(\%row_data)

Returns the mark of the hash as a string: C<'deleted'>, C<'rolled_back'>, C<'key_lost'> or C<'vivified'>. If the hash has several marks, the first one in that list is returned. Returns undef if the hash is not marked.

    my $state = DBIx::QuickORM::RowState->state($row_data);

=item $kind = DBIx::QuickORM::RowState->rolled_back(\%row_data)

Returns C<'inserted'> for row data inserted in a level that rolled back, C<'stored'> for other row data stored in such a level, or undef.

    my $kind = DBIx::QuickORM::RowState->rolled_back($row_data);

=item $rs->mark_stored(@row_data)

Records each hash as stored by the innermost level, so rolling back that level makes it C<rolled_back>. Does nothing outside a transaction. Lookup tables that hold row data call it. A hash that is already C<rolled_back> stays so.

    $rs->mark_stored($row_data);

=item $hash = DBIx::QuickORM::RowState->insert_refused(@row_data)

Returns the first hash that must not be inserted, or undef. A hash must not be inserted if it was inserted, read or written in a level that rolled back. A row object in C<@row_data> counts as its row data.

    my $dead = DBIx::QuickORM::RowState->insert_refused(@rows);

=item $bool = DBIx::QuickORM::RowState->blocked(\%row_data)

Returns true if the hash is marked C<rolled_back> or C<key_lost>. The connection checks it before each write.

    my $blocked = DBIx::QuickORM::RowState->blocked($row_data);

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
    # a copy follows the hash it was copied from
    return $_[0]->state($del) if ref $del;
    return 'deleted'          if $del;
    return 'rolled_back'      if ($state->{stored} || $state->{inserted} || $state->{stored_via}) && $_[0]->rolled_back($_[1]);
    return $state->{key_lost} ? 'key_lost' : $state->{vivified} ? 'vivified' : undef;
}

# Follows each token to its end, and returns 'inserted' or 'stored' when one is dead, checking 'inserted' first.
# A token that a root commit made outside is dropped here, so a commit does no work for the hashes it marked.
sub rolled_back {
    my $state = $STATE{$_[1]} or return undef;
    for my $kind (qw/inserted stored/) {
        my $token = $state->{$kind} or next;
        $token = $token->{into} while $token->{into};
        return $kind           if $token->{dead};
        delete $state->{$kind} if $token->{outside};
    }
    if (my $via = $state->{stored_via}) { return 'stored' if $_[0]->rolled_back($via) }
    delete $STATE{$_[1]} unless %$state;
    return undef;
}

sub blocked { my $state = $STATE{$_[1]} or return undef; $state->{key_lost} || $_[0]->rolled_back($_[1]) }

sub insert_refused {
    my $class = shift;
    for my $item (@_) {
        # A plain hash costs one lookup. $data is a new variable, because $item aliases the caller's rows.
        my $data  = ref($item) eq 'HASH' ? $item : blessed($item) && $item->can('row_data') ? $item->row_data : next;
        my $state = ref($data) eq 'HASH'                          && $STATE{$data} or next;
        return $data if ($state->{inserted} || $state->{stored} || $state->{stored_via}) && $class->rolled_back($data);
    }
    return undef;
}

# Row data that a rolled-back level stored, and that a refresh then found gone, stays blocked for good (build a
# new row).
sub _gone_rolled_back { ($_[0]->state($_[1]) // '') eq 'deleted' && ($_[0]->rolled_back($_[1]) // '') eq 'stored' }

# Records the hash as stored by the innermost level, but sets no token until that level rolls back. The level keeps
# weak references to the hashes by address, and only a rollback or clear_levels() sets their tokens. Until then
# nothing can tell which level stored the hash, so Scoped, whose canon_status() reads that token, calls mark_stored()
# instead. A live hash stored again adds nothing. A freed hash leaves an undef value, which a new hash at the same
# address replaces: that hash was stored in this level too. $undo is an optional sub, called if the level rolls back.
sub _defer_stored {
    my $self = shift;
    my ($data, $undo) = @_;
    my $levels = $self->{+LEVELS};
    return unless @$levels;
    my $level = $levels->[-1];
    push @{$level->{undo}} => $undo if $undo;
    my $set  = $level->{stored} //= {};
    my $addr  = refaddr($data);
    return if $set->{$addr};
    weaken($set->{$addr} = $data);
    $self->_compact_stored($level) if keys(%$set) > ($level->{stored_at} // STORED_MIN);
    return;
}

# Drops the addresses of freed hashes from a level's stored set. The next compaction comes once the set grows past
# twice its live size, or past STORED_MIN when that is larger.
sub _compact_stored {
    my $self    = shift;
    my ($level) = @_;
    my $set     = $level->{stored};
    delete @$set{grep { !$set->{$_} } keys %$set};
    my $twice = 2 * keys(%$set);
    $level->{stored_at} = $twice > STORED_MIN ? $twice : STORED_MIN;
    return;
}

sub mark_stored { my $self = shift; my $levels = $self->{+LEVELS}; $self->_mark_token(stored => $levels->[-1], @_) if @$levels; return }

# The given token replaces the hash's current token, since a commit's 'into' chain already leads an older level's
# token to the current token. A dead token stays, so storing a rolled-back hash again never makes it writable.
sub _mark_token {
    my $self = shift;
    my ($kind, $token, @data) = @_;
    for my $data (@data) {
        my $state = $STATE{$data} //= {};
        if (my $old = $state->{$kind}) {
            $old = $old->{into} while $old->{into};
            next if $old->{dead};
        }
        $state->{$kind} = $token;
    }
    return;
}

# Returns the token a hash was last stored under, resolved through savepoint commits, or undef if the hash has
# no stored token.
sub _stored_token {
    my $state = $STATE{$_[1]}    or return undef;
    my $token = $state->{stored} or return undef;
    $token = $token->{into} while $token->{into};
    return $token;
}

=pod

=over 4

=item $rs->mark_key_lost(\@frame, \%new_row_data, @old_row_data)

=item $rs->mark_key_lost(undef, \%new_row_data, @old_row_data)

Marks each hash C<key_lost>. The connection calls it when a write sets a
primary key field with C<sql()> and the database cannot return the new key. It
also calls it when an insert stores C<NULL> as the key, and when an insert
reports no row and the key is unknown.

C<\%new_row_data> is the row data returned by the write, without the key.
C<@old_row_data> are the hashes that still hold the old key. If a frame is
given, it is recorded as the C<caller> frame of the write that lost the key.

    my $rs = DBIx::QuickORM::RowState->new;
    $rs->mark_key_lost(['main', 'app.pl', 7, 'DBIx::QuickORM::update_row'], $data);
    my $state = DBIx::QuickORM::RowState->state($data);    # 'key_lost'

B<NOTES:>

=over 4

=item 1.

A rollback never removes the mark from C<\%new_row_data>, since that hash has no key.

=item 2.

Inside a transaction, the innermost level records the marks on
C<@old_row_data>, so rolling back that level unmarks them. The old key is
then in the database again.

=item 3.

The connection passes the frame only with C<debug> on. It is the frame held in the C<caller> slot of L<DBIx::QuickORM::Debug>.

=back

=item $frame = DBIx::QuickORM::RowState->key_lost_by(\%row_data)

Returns the frame recorded by C<mark_key_lost()>, 1 if the hash is marked without a frame, or undef if the hash is not marked.

    my $by = DBIx::QuickORM::RowState->key_lost_by($data);    # ['main', 'app.pl', 7, 'DBIx::QuickORM::update_row']

=back

=cut

sub mark_key_lost {
    my $self = shift;
    my ($frame, $new, @old) = @_;
    $STATE{$_}->{key_lost} = $frame // 1 for $new, @old;

    my $levels = $self->{+LEVELS};
    push @{$levels->[-1]->{key_lost}} => @old if @$levels && @old;
    return;
}

sub key_lost_by { my $state = $STATE{$_[1]} or return undef; $state->{key_lost} }

=pod

=over 4

=item $origin = DBIx::QuickORM::RowState->deleted_origin(\%row_data)

For a hash that reads as deleted, returns the hash that was marked first. That
is the hash itself, or for a copy, the hash it was first copied from. The example under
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

Copies the marks of C<\%from> to C<\%to>, a copy of that row hash. The
C<key_lost> mark is not copied.

=over 4

=item * If C<\%from> is deleted, C<\%to> is deleted too, and a rollback that unmarks C<\%from> also unmarks C<\%to>.

=item * If C<\%from> is not yet marked stored, a later rollback that makes C<\%from> C<rolled_back> does the same to C<\%to>. This holds for a copy of a copy.

=item * If C<\%from> is vivified, C<\%to> is vivified too, and is not linked to C<\%from>.

=back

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
    my $state = $STATE{$from};
    # _defer_stored() sets no token until a rollback. So when $from has no 'stored' token, $to gets a link to the hash
    # that $from is linked to, or to $from itself. The link always goes to the first hash in the chain of copies, so
    # following it takes one step. A vivified hash is never stored, so its copies get no link.
    $STATE{$to}->{stored_via} = ($state && $state->{stored_via}) || $from unless $state && ($state->{stored} || $state->{vivified});
    return                                                                unless $state;
    $STATE{$to}->{$_} = $state->{$_} for grep { $state->{$_} } qw/vivified stored inserted/;
    $STATE{$to}->{deleted} = ref($state->{deleted}) ? $state->{deleted} : $from if $state->{deleted};
    return;
}

=pod

=over 4

=item $rs->push_level

Tells the instance that a transaction or savepoint began.

    $rs->push_level;

=item $rs->commit_level

Tells the instance that the innermost level committed. When a savepoint
commits, its records move to its parent. When a root transaction commits, its
records are discarded.

    my $rs   = DBIx::QuickORM::RowState->new;
    my $data = {
        id   => 1,
        name => 'Ann',
    };

    $rs->push_level;        # a transaction
    $rs->push_level;        # a savepoint
    $rs->mark_inserted($data);
    $rs->commit_level;      # the savepoint's record moves to the transaction
    $rs->rollback_level;    # so the transaction's rollback makes $data rolled_back

=item $rs->rollback_level

Tells the instance that the innermost level rolled back. It unmarks the hashes
marked deleted or C<key_lost> in that level. The hashes stored or inserted in
that level become C<rolled_back>.

    $rs->rollback_level;

=item $rs->clear_levels

Call this when the outcome of a transaction is unknown. Every hash stored or
inserted in any level becomes C<rolled_back>. The records of the levels are then
discarded, and the number of levels stays the same. A later C<rollback_level()> marks and
unmarks nothing.

    my $rs   = DBIx::QuickORM::RowState->new;
    my $data = {
        id   => 1,
        name => 'Ann',
    };

    $rs->push_level;
    $rs->mark_inserted($data);
    $rs->clear_levels;      # the outcome is unknown, so $data is rolled_back
    $rs->rollback_level;    # marks nothing more

B<NOTES:>

=over 4

=item 1.

Marks on deleted and C<key_lost> hashes stay, since the database may hold either outcome.

=back

=back

=cut

# Each level is its own token (see %STATE). It holds the deleted and key_lost hashes to unmark on a rollback, and
# its stored set: weak references, by address, to the hashes recorded by _defer_stored(), to mark on a rollback.
sub push_level { push @{$_[0]->{+LEVELS}} => {}; return }

sub clear_levels {
    my $self = shift;
    for my $mark (@{$self->{+LEVELS}}) {
        $self->_end_dead($mark);
        $mark = {};
    }
    return;
}

# Makes a level's token dead, and gives it to every hash that the level stored.
sub _end_dead {
    my $self = shift;
    my ($mark) = @_;
    my ($stored, $undo) = @$mark{qw/stored undo/};
    %$mark = (dead => 1);
    $self->_mark_token(stored => $mark, grep { $_ } values %{$stored // {}});
    $_->() for @{$undo // []};
    return;
}

sub commit_level {
    my $self   = shift;
    my $levels = $self->{+LEVELS};
    my $mark   = pop @$levels or return;
    unless (@$levels) {
        %$mark = (outside => 1);
        return;
    }

    my $into = $levels->[-1];
    if (my $stored = $mark->{stored}) {    # the parent rolls back what this level stored
        if (my $set = $into->{stored}) {
            while (my ($addr, $data) = each %$stored) {
                next if !$data || $set->{$addr};
                weaken($set->{$addr} = $data);
            }
            $self->_compact_stored($into) if keys(%$set) > ($into->{stored_at} // STORED_MIN);
        }
        else {
            @$into{qw/stored stored_at/} = @$mark{qw/stored stored_at/};
        }
    }
    push @{$into->{deleted}}  => @{$mark->{deleted}}  if $mark->{deleted};
    push @{$into->{key_lost}} => @{$mark->{key_lost}} if $mark->{key_lost};
    push @{$into->{undo}}     => @{$mark->{undo}}     if $mark->{undo};
    %$mark = (into => $into);
    return;
}

sub rollback_level {
    my $self = shift;
    my $mark = pop @{$self->{+LEVELS}} or return;
    for my $kind (qw/deleted key_lost/) {
        for my $data (@{$mark->{$kind} // []}) {
            next unless $STATE{$data};
            delete $STATE{$data}->{$kind};
            delete $STATE{$data} unless %{$STATE{$data}};
        }
    }
    $self->_end_dead($mark);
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
    my $level  = @$levels ? $levels->[-1] : undef;
    for my $data (@_) {
        next if ($self->state($data) // '') eq 'deleted';
        $STATE{$data}->{deleted} = 1;    # also replaces a copy's link to a hash not marked deleted
        $self->{+DEBUG}->note_deleted($data) if $self->{+DEBUG};
        push @{$level->{deleted}} => $data if $level;
    }
    return;
}

=pod

=over 4

=item $rs->mark_inserted(@row_data)

Records each hash as inserted by the innermost level, so rolling back that
level makes the hash C<rolled_back>. Does nothing outside a transaction. A
hash that is already C<rolled_back> stays so.

    $rs->mark_inserted($row_data);

=item $rs->carry_inserted(\%old, \%new)

When a row gets new row data from a write or refresh, records the new hash
as inserted by the level that inserted the old hash. A rollback of that level then
makes both C<rolled_back>. A hash that is already C<rolled_back> stays so. Does
nothing when a root commit already made the old hash's insert final.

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

    $rs->rollback_level;    # both are now rolled_back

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
    $self->_mark_token(inserted => $levels->[-1], @_);
    return;
}

sub carry_inserted {
    my $self = shift;
    my ($old, $new) = @_;
    return unless @{$self->{+LEVELS}} && $old && $new && $old != $new;
    my $state = $STATE{$old}       or return;
    my $token = $state->{inserted} or return;

    # An insert that a root commit made outside has nothing to carry, and must not replace the new hash's token.
    $token = $token->{into} while $token->{into};
    return if $token->{outside};
    $self->_mark_token(inserted => $state->{inserted}, $new);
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
