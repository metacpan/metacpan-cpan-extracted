package DBIx::QuickORM::LookupTable::Identity;
use strict;
use warnings;

our $VERSION = '0.000033';

use Carp qw/croak confess/;
use Scalar::Util qw/weaken/;
use Role::Tiny::With;

use DBIx::QuickORM::RowState();

use parent 'DBIx::QuickORM::LookupTable';
use Object::HashBase qw{
    <stack
    +marks
    +lookup_overridden
};

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::LookupTable::Identity - The canon row hash for each table and primary key, cached.

=head1 DESCRIPTION

The default lookup table (C<< lookup => 'Identity' >>). It implements
L<DBIx::QuickORM::Role::LookupTable> and inherits L<DBIx::QuickORM::LookupTable>.

The lookup table maps each table and primary key to the I<canon> row hash:
the ORM's canonical copy of that row. A hash is canon when it is the same
reference as the entry the levels give for its key. Rows arrive through
C<ingest()> (reads) and C<store()> (writes), and leave through C<forget()>.

The table is a stack of levels: the outside level, plus one per open
transaction or savepoint. Writes go to the top level. Reads inside a
transaction look from the top level down to the root transaction level, never
the outside level, and stop at the first level that knows the key.
L<DBIx::QuickORM/Transactions> describes what users see.

=over 4

=item *

A root transaction pushes an empty level, so nothing from before it is canon
inside it. The outside level stays as a cache.

=item *

A savepoint pushes an empty level, so the parent's entries stay canon in it.

=item *

C<clear()> or C<forget()> inside a transaction also marks the key, the
table, or everything as cleared in its level, hiding the levels below.

=item *

A savepoint commit merges its entries and marks into its parent. A savepoint
rollback discards it, so the parent's entries are canon again.

=item *

A root commit clears what its marks name from the outside level, then merges
its entries into it, replacing those for the same keys. A root rollback
discards it.

=item *

Inside a transaction, a key that a C<store()>, a C<forget()>, or a replacing
C<ingest()> touches leaves the outside level at once. C<forget()> with no table
empties the outside level.

=item *

An C<ingest()> of a key the transaction lacks reuses the outside hash when it
agrees on every field both hold and holds no field the read lacks. New fields
are added to it in place, and it
stays outside too, so an object holding it from before the transaction is
canon again.

=back

Fields C<ingest()> adds in place to a hash a savepoint's parent holds stay
visible to the parent after a savepoint rollback.

Outside a transaction, entries are held weakly unless C<retain> is set.
Inside one they are strong. A root commit weakens the entries it merges,
again unless C<retain> is set. A freed weak entry reads as a miss and is
deleted when met.

A primary key argument (C<$pk> below) is a hashref holding the key fields, so
row data works. Callers convert other key forms before calling, as the ORM's
key arguments do.

An untyped key field is keyed by its value as it is. A typed one is keyed by
its type's C<canonical_key_value>, so its database text, its inflated value,
and other forms of the same value all find one entry. The map's C<pk_types>
says which fields are typed.

It croaks on a table with no primary key, a missing or undef key field, and a
reference in an untyped key field.

=head2 Row state

Whether a row hash is stored (deleted, vivified) is kept by
L<DBIx::QuickORM::RowState>. The lookup table marks the hashes only it holds
(the entries C<gone> drops, and an entry C<ingest> or an update replaces)
through the Connection's row state, passed as C<row_states>.

=head2 Who made a hash stop being canon

Only with C<debug> (the ORM's C<< debug => 1 >>, a L<DBIx::QuickORM::Debug>).
Without it nothing below is recorded, and C<canon_status> works out what it
can.

The public APIs that may write or replace canon row data set the Debug
object's C<caller> slot (see L<DBIx::QuickORM::Debug>). Building row objects
from rows already read runs outside the reader's frame: a public call a row
class's C<init> makes is recorded as itself, unless an enclosing call (a
C<txn>, say) already set the slot.

When a hash stops being canon, the lookup table notes why in the Debug
object, with that caller when one is set:

=over 4

=item *

C<replaced>: another hash became the entry for its key (a read of changed
data or of fewer fields, a write, or a primary key change).

=item *

C<cache_cleared>: its key was cleared on its own (C<clear> or C<forget> with
a key).

=back

Clearing a whole table or everything walks no entries. It records the
caller once, per table or for everything, and C<canon_status> reports it as
the last clear. A transaction rollback records nothing.

Nothing is noted when a hash becomes canon again (a savepoint rollback, say),
so a note can be older than a later clear of the whole table.

=head1 SYNOPSIS

    # one of its own, with its own row state, apart from the ORM's
    my $lookup = DBIx::QuickORM::LookupTable::Identity->new(
        connection => $orm->connection,
        row_states => DBIx::QuickORM::RowState->new,
    );

    my $bob = $lookup->ingest(
        users => {
            id   => 1,
            name => 'Bob',
        },
    );
    my $canon = $lookup->is_canon(users => $bob);    # 1

    $lookup->begin_root;                               # a transaction
    my $held = $lookup->lookup(users => {id => 1});    # undef: it never reads the outside level

    $lookup->push_level;                               # a savepoint
    my $robert = $lookup->store(
        users => {
            id   => 1,
            name => 'Robert',
        },
    );
    $lookup->commit_level;                             # savepoint commit
    $lookup->commit_level;                             # root commit

    my $now = $lookup->lookup(users => {id => 1});     # $robert
    my $old = $lookup->is_canon(users => $bob);        # 0

=head1 ATTRIBUTES

Those of L<DBIx::QuickORM::LookupTable>, and:

=over 4

=item $levels = $lookup->stack

The levels, each C<< {table => {key => $row_hash}} >>. The first is the
outside level, the last is the top. Each transaction level's clear marks are
kept beside it, privately.

=back

=cut

sub init {
    my $self = shift;
    $self->SUPER::init();
    $self->{+STACK} = [{}];
    $self->{+MARKS} = [undef];

    # Decided once, so the fast find pays a hash read instead of a can() call.
    $self->{+LOOKUP_OVERRIDDEN} = $self->can('lookup') != \&lookup;
}

=head1 PUBLIC METHODS

The examples use a lookup table of their own, built as the SYNOPSIS shows,
and drive its levels by hand. The ORM's lookup table follows its
Connection's transactions instead.

=over 4

=item $bool = $lookup->caches

True: C<lookup> finds rows by primary key.

=item $row_data = $lookup->lookup_value($table, $field, $value)

C<lookup> by a plain value for a table keyed by one untyped field, which is
its key string as it is. A subclass that overrides C<lookup> gets it called
here too.

=back

=cut

sub caches { 1 }

# Outside a transaction this reads the outside level directly, as _find would, saving a call on the fast find.
sub lookup_value {
    my ($self, $table, $field, $value) = @_;
    return $self->lookup($table, {$field => $value}) if $self->{+LOOKUP_OVERRIDDEN};
    return $self->_find($table, "$value")            if @{$self->{+STACK}} > 1;
    return $self->_get(0, $table, "$value");
}

=over 4

=item $lookup->begin_root

Starts a root transaction: pushes an empty level above the outside level.
Croaks when a transaction is already open.

=back

=cut

sub begin_root {
    my $self = shift;
    croak "A transaction is already open" if $self->_in_txn;
    push @{$self->{+STACK}} => {};
    push @{$self->{+MARKS}} => undef;
}

=over 4

=item $lookup->push_level

Starts a savepoint: pushes an empty level, so its cost does not depend on the
rows held. Croaks when no transaction is open.

=back

=cut

sub push_level {
    my $self = shift;
    croak "No transaction is open" unless $self->_in_txn;
    push @{$self->{+STACK}} => {};
    push @{$self->{+MARKS}} => undef;
}

=over 4

=item $lookup->commit_level

Commits the innermost savepoint, or the root transaction when no savepoint is
open. Croaks when no transaction is open.

A savepoint commit merges its entries and marks into its parent, at a cost
that grows with the keys it touched. A root commit clears what its marks name
from the outside level, then merges its entries into it, weakened unless
C<retain>.

=back

=cut

sub commit_level {
    my $self  = shift;
    my $stack = $self->{+STACK};
    croak "No transaction is open" unless $self->_in_txn;
    my $child = pop @$stack;
    my $mark  = pop @{$self->{+MARKS}};
    return $self->_merge($child, $mark) if @$stack > 1;

    my $outside = $stack->[0];
    $self->_apply_marks($outside, $mark) if $mark;
    for my $table (keys %$child) {
        my $rows = $outside->{$table} //= {};
        for my $key (keys %{$child->{$table}}) {
            $rows->{$key} = $child->{$table}->{$key};
            weaken($rows->{$key}) unless $self->{+RETAIN};
        }
    }
    return;
}

=over 4

=item $lookup->rollback_level

Rolls back the innermost savepoint, or the root transaction when no savepoint
is open: discards the top level. Croaks when no transaction is open.

=back

=cut

sub rollback_level {
    my $self = shift;
    croak "No transaction is open" unless $self->_in_txn;
    pop @{$self->{+STACK}};
    pop @{$self->{+MARKS}};
    return;
}

=over 4

=item $bool = $lookup->is_canon($table, \%row_data)

True when the hash is the entry for its primary key. False when it is not, when
no entry exists, and for row data that is deleted or not in the database, as
C<canon_status> says.

=back

=cut

sub is_canon {
    my $self = shift;
    my ($table, $data) = @_;
    return 0 if DBIx::QuickORM::RowState->state($data);
    my $canon = $self->lookup($table, $data) or return 0;
    return $canon == $data ? 1 : 0;
}

=over 4

=item $status = $lookup->canon_status($table, \%row_data)

Undef while the hash is canon. Otherwise a hashref saying why not.

    my $one = $lookup->ingest(
        users => {
            id   => 1,
            name => 'Ann',
        },
    );
    my $two = $lookup->ingest(
        users => {
            id   => 1,
            name => 'Annie',
        },
    );

    my $canon = $lookup->canon_status(users => $two);    # undef
    my $stale = $lookup->canon_status(users => $one);    # {cause => 'replaced'}

    $lookup->begin_root;
    my $before = $lookup->canon_status(users => $two);    # {cause => 'txn'}
    $lookup->rollback_level;

    $lookup->clear('users');
    my $cleared = $lookup->canon_status(users => $two);    # {cause => 'not_cached'}

Its C<cause> is one of:

=over 4

=item C<deleted>

The row was deleted, or found gone. C<by> is the call that marked it, when
known.

=item C<not_in_db>

The hash was built by C<vivify>, or its insert was rolled back.

=item C<txn>

A transaction is open, and the hash is the entry from before it began.

=item C<replaced> or C<cache_cleared>

As noted when it stopped being canon (see L</Who made a hash stop being
canon>), with C<by> when that call is known. Without C<debug> nothing is
noted, so a hash whose key another hash holds is C<replaced> with no C<by>,
and a copy that was never canon looks the same.

=item C<not_cached>

No entry holds it: it was read around the cache (C<no_cache>, C<bare>), its
transaction rolled back, or its table or everything was cleared.
C<last_clear> is the call that last cleared its table or everything, when
there was one and it is known.

=back

C<by> and C<last_clear> are the first four elements of C<caller(0)>: package,
file, line, and the public method called. Croaks as C<lookup> does for a hash
without its key, unless it is deleted or not in the database.

=back

=cut

sub canon_status {
    my $self = shift;
    my ($table, $data) = @_;

    my $stored = $self->_stored_status($data);
    return $stored if $stored;

    my $key   = $self->_key($table, $data);
    my $canon = $self->_find($table, $key);
    return undef            if $canon         && $canon == $data;
    return {cause => 'txn'} if $self->_in_txn && ($self->_get(0, $table, $key) // 0) == $data;

    return {cause => 'replaced'} if $canon && !$self->{+DEBUG};    # no note without debug, but another hash holds the key
    if (my $note = $self->{+DEBUG} && $self->{+DEBUG}->decanon($data)) {
        return {cause => $note->[0], $note->[1] ? (by => $note->[1]) : ()};
    }

    my $clear = $self->{+DEBUG} && $self->{+DEBUG}->last_clear($table);
    return {cause => 'not_cached', $clear ? (last_clear => $clear) : ()};
}

=over 4

=item $row_data = $lookup->lookup($table, $pk)

The canon hash for C<$pk>, or undef.

=back

=cut

sub lookup {
    my $self = shift;
    my ($table, $pk) = @_;
    return $self->_find($table, $self->_key($table, $pk));
}

=over 4

=item $row_data = $lookup->ingest($table, \%row_data)

Takes in a row read from the database and returns the canon hash.

    my $ann = $lookup->ingest(
        users => {
            id   => 1,
            name => 'Ann',
        },
    );

    # it agrees on every field both hold: the read's new field joins the entry
    my $same = $lookup->ingest(
        users => {
            id    => 1,
            name  => 'Ann',
            email => 'ann@example.com',
        },
    );    # $ann, now with an email

    # a field differs: the read replaces the entry
    my $new = $lookup->ingest(
        users => {
            id    => 1,
            name  => 'Annie',
            email => 'ann@example.com',
        },
    );
    my $stale = $lookup->is_canon(users => $ann);    # 0

When an entry exists, holds no field the given hash lacks, and agrees on
every field both hold (NULL and missing differ), new fields are added to it
and it is returned. Otherwise the given hash becomes the entry and is
returned. A read of fewer fields than the entry holds therefore replaces it:
rows holding the old hash keep those fields but are no longer canon, and need
a refresh (or C<cas>) before a write.

Inside a transaction, a key no transaction level holds is compared the same
way with the outside level's entry, which is reused in the top level when it
agrees.

=back

=cut

sub ingest {
    my $self = shift;
    my ($table, $data) = @_;
    my $key = $self->_key($table, $data);

    my $canon = $self->_find($table, $key);
    my $reuse = !$canon && @{$self->{+STACK}} > 1 && ($canon = $self->_get(0, $table, $key));
    return $self->_store($table, $data, $key) unless $canon;

    # The same row either way, so a replacement carries over a mark that it was inserted.
    return $self->_replace($table, $canon, $data, $key) if $self->merge_or_replace($table, $canon, $data) eq 'replace';

    # A merge only adds fields: rows holding the hash keep inflated values built from the fields it had.
    $canon->{$_} = $data->{$_} for grep { !exists $canon->{$_} } keys %$data;
    $self->{+STACK}->[-1]->{$table}->{$key} = $canon if $reuse;
    return $canon;
}

=over 4

=item \@row_data = $lookup->ingest_many($table, \@rows)

C<ingest> for each row in order, returning the canon hashes. For a table keyed
by one untyped field, outside a transaction, it reads the key and the table's
entries directly and compares fields inline, which makes a fetch of many rows
cheaper. Otherwise, or when a subclass overrides C<ingest>, C<merge_or_replace>,
or C<differ>, it calls C<ingest> for each row.

=back

=cut

sub ingest_many {
    my $self = shift;
    my ($table, $rows) = @_;

    return []                                         unless @$rows;
    return [map { $self->ingest($table, $_) } @$rows] unless @{$self->{+STACK}} == 1 && $self->can('ingest') == \&ingest && $self->can('merge_or_replace') == \&merge_or_replace && $self->can('differ') == \&differ;

    # pk() croaks for a table not in the map.
    my $map = $self->{+DB_MAP};
    my $t   = $map->table($table) || $map->pk($table);
    my $pk  = $t->{pk};
    return [map { $self->ingest($table, $_) } @$rows] unless $pk && @$pk == 1 && !$t->{pk_types};

    my $field  = $pk->[0];
    my $retain = $self->{+RETAIN};

    my @out;
    ROW: for my $row (@$rows) {
        # A copy of the element, not of the hash: reading the key of an undef row would otherwise autovivify a
        # hash into the caller's array. A replacement may open a transaction (a hook), so each row checks.
        my $data = $row;
        if (@{$self->{+STACK}} > 1) {
            push @out => $self->ingest($table, $data);
            next ROW;
        }

        my $v = $data->{$field} // confess "The primary key field '$field' of the table '$table' is missing or undefined";
        confess "The primary key field '$field' of the table '$table' has no type, so its value cannot be a reference" if ref $v;
        my $key = "$v";
        # Looked up for each row, since a replacement may clear the cache.
        my $entries = $self->{+STACK}->[0]->{$table} //= {};
        my $canon   = $entries->{$key};

        unless ($canon) {
            $entries->{$key} = $data;
            weaken($entries->{$key}) unless $retain;
            push @out => $data;
            next ROW;
        }

        # As ingest, with differ inlined: NULL equals only NULL, otherwise compare as strings.
        my @new;
        for my $f (keys %$data) {
            if (exists $canon->{$f}) {
                my ($x, $y) = ($canon->{$f}, $data->{$f});
                next if defined($x) ? (defined($y) && $x eq $y) : !defined($y);
                push @out => $self->_replace($table, $canon, $data, $key);
                next ROW;
            }
            push @new => $f;
        }

        for my $f (keys %$canon) {
            next if exists $data->{$f};
            push @out => $self->_replace($table, $canon, $data, $key);
            next ROW;
        }

        $canon->{$_} = $data->{$_} for @new;
        push @out => $canon;
    }

    return \@out;
}

=over 4

=item $choice = $lookup->merge_or_replace($table, \%canon, \%row_data)

The policy C<ingest> follows for a read of a row the lookup table holds:
C<'merge'> keeps the held hash, adding the read's new fields to it, and
C<'replace'> makes the read the entry.

    package My::LookupTable::Trusting;
    use parent 'DBIx::QuickORM::LookupTable::Identity';

    # a read of fewer fields keeps the held hash, instead of replacing it
    sub merge_or_replace {
        my ($self, $table, $canon, $data) = @_;
        for my $field (keys %$data) {
            next unless exists $canon->{$field};
            return 'replace' if $self->differ($canon->{$field}, $data->{$field});
        }
        return 'merge';
    }

Then:

    my $orm = DBIx::QuickORM->new(credentials => \%credentials, lookup => '+My::LookupTable::Trusting');

    my $ann = $orm->insert(
        users => {
            name  => 'Ann',
            email => 'ann@example.com',
        },
    );
    my $short = $orm->handle('users')
        ->fields(['id', 'name'])
        ->where({id => $ann->field('id')})
        ->only;
    my $kept = $ann->is_canon;    # 1, though the read lacks email (the default would replace it)

It replaces when a field both hold differs (by C<differ>), or when the read
lacks a field the held hash has, since a read cannot vouch for a field it did
not fetch. Otherwise it merges.

A subclass may override it. A merge never changes a field the held hash
already has, so a merge despite a difference keeps the stale value in it,
which is the subclass's choice to make.

=back

=cut

sub merge_or_replace {
    my $self = shift;
    my ($table, $canon, $data) = @_;
    for my $field (keys %$data) {
        next unless exists $canon->{$field};
        return 'replace' if $self->differ($canon->{$field}, $data->{$field});
    }
    return 'replace' if grep { !exists $data->{$_} } keys %$canon;
    return 'merge';
}

=over 4

=item $row_data = $lookup->store($table, \%row_data)

Makes the hash the entry for its primary key, replacing any other, and returns
it. This is the write path.

Inside a transaction the key is removed from the outside level. To re-key
after a primary key change, C<forget> the old key first.

=back

=cut

sub store {
    my $self = shift;
    my ($table, $data) = @_;
    my $key = $self->_key($table, $data);
    return $self->_store($table, $data, $key, $self->{+DEBUG} ? $self->_find($table, $key) : undef);    # the entry it replaces is only needed for the note
}

=over 4

=item $lookup->clear

=item $lookup->clear($table)

=item $lookup->clear($table, $pk)

Clears everything, one table, or one row from the top level only.

    $lookup->begin_root;
    my $ann = $lookup->store(
        users => {
            id   => 1,
            name => 'Ann',
        },
    );

    $lookup->push_level;
    $lookup->clear('users');                             # hides the rows the levels below hold
    my $hidden = $lookup->lookup(users => {id => 1});    # undef
    $lookup->rollback_level;

    my $back = $lookup->lookup(users => {id => 1});    # $ann
    $lookup->commit_level;

Inside a transaction it also marks them as cleared there, so the levels below
no longer show them. A savepoint rollback brings them back. A root commit
clears them from the outside level, and a root rollback leaves the outside
level as it was.

With a key and C<debug>, the hash that was canon for it is noted as
C<cache_cleared> (see L</Who made a hash stop being canon>).

=back

=cut

sub clear {
    my $self = shift;
    my ($table, $pk) = @_;
    my $stack = $self->{+STACK};
    my $top   = $stack->[-1];

    # Inside a transaction a mark hides the same from the levels below, and a root commit applies it outside.
    my $mark = @$stack > 1 ? ($self->{+MARKS}->[-1] //= {}) : undef;
    if (!defined $table) {
        $stack->[-1] = {};
        $mark->{all} = 1 if $mark;
        $self->{+DEBUG}->note_clear if $self->{+DEBUG};
    }
    elsif (@_ < 2) {
        delete $top->{$table};
        $mark->{tables}->{$table} = 1       if $mark;
        $self->{+DEBUG}->note_clear($table) if $self->{+DEBUG};
    }
    else {
        $self->_clear_key($table, $self->_key($table, $pk), 'cache_cleared');
    }
    return;
}

=over 4

=item $row_data = $lookup->update_entry($table, $old_pk, \%old_data, \%row_data)

The write path of an update: makes C<%row_data> the entry for its primary key
in place of the entry for C<$old_pk>, and returns it.

    my $old = $lookup->store(
        users => {
            id   => 1,
            name => 'Ann',
        },
    );
    my $new = $lookup->update_entry(
        users => {id => 1},
        $old,
        {
            id   => 2,
            name => 'Ann',
        },
    );

    my $was = $lookup->lookup(users => {id => 1});    # undef: the old key is gone
    my $now = $lookup->lookup(users => {id => 2});    # $new

A changed key first clears the old key (noting C<replaced>), as C<forget>
does. So does a new key that cannot be read (a key field set to NULL, say),
which then croaks as C<lookup> does.

Inside a transaction a mark that the entry for C<$old_pk> was inserted
carries over, when that entry is not C<%old_data> (the caller carries that
one).

=back

=cut

sub update_entry {
    my $self = shift;
    my ($table, $old_pk, $old_data, $data) = @_;

    my $old_key = $self->_key($table, $old_pk);

    # A mark that the row was inserted in the open transaction also carries over from the canonical copy when the
    # row data is another hash (a bare one, say). Marks exist only inside a transaction, so only then is it looked up.
    my $canon = @{$self->{+STACK}} > 1 ? $self->_find($table, $old_key) : undef;

    my ($key, $err);
    {
        local $@;
        $key = eval { $self->_key($table, $data) };
        $err = $@
    }
    # A changed key, or one the row cache cannot hold (the write set it to NULL, say), drops the old entry.
    unless (defined($key) && $key eq $old_key) {
        $self->_clear_key($table, $old_key, 'replaced');
        $self->_touch($table, $old_key, 'replaced');
        die $err unless defined $key;
    }
    $self->{+ROW_STATES}->carry_inserted($canon, $data) if $canon && $canon != $old_data;

    # The entry being replaced is only needed for the note.
    return $self->_store($table, $data, $key, $self->{+DEBUG} ? $self->_find($table, $key) : undef);
}

=over 4

=item $lookup->forget

=item $lookup->forget($table)

=item $lookup->forget($table, $pk)

What C<clear> does, and inside a transaction the same from the outside level,
noting its entry the same way.

    my $ann = $lookup->store(
        users => {
            id   => 1,
            name => 'Ann',
        },
    );

    $lookup->begin_root;
    $lookup->clear(users => {id => 1});    # the outside level keeps it
    $lookup->rollback_level;
    my $kept = $lookup->is_canon(users => $ann);    # 1

    $lookup->begin_root;
    $lookup->forget(users => {id => 1});            # the outside level drops it at once
    $lookup->rollback_level;
    my $lost = $lookup->is_canon(users => $ann);    # 0

A root commit then merges what the transaction holds at that point (rows
read or written again after the forget). A root rollback brings back
nothing.

This is how C<clear_cache>, a delete, a primary key change, a row found gone,
or a bulk update or delete drops entries.

=back

=cut

sub forget {
    my $self = shift;
    my ($table, @pk) = @_;
    unless (@pk) {
        $self->clear(@_);
        $self->_touch(@_);
        return;
    }

    my $key = $self->_key($table, $pk[0]);
    $self->_clear_key($table, $key, 'cache_cleared');
    $self->_touch($table, $key, 'cache_cleared');
    return;
}

=over 4

=item $lookup->gone($table, \%key)

Forgets a row the database no longer has and marks its entry deleted.

    my $ann = $lookup->store(
        users => {
            id   => 1,
            name => 'Ann',
        },
    );
    $lookup->gone(users => {id => 1});

    my $held  = $lookup->lookup(users => {id => 1});      # undef
    my $state = DBIx::QuickORM::RowState->state($ann);    # 'deleted'

The caller marks the row data it holds itself.

Inside a transaction the outside level's entry is marked too. Rolling back
the row state's level unmarks it, as the Connection's rollback does. The
lookup table's own C<rollback_level> does not.

=back

=cut

sub gone {
    my $self = shift;
    my ($table, $key) = @_;
    my $canon = $self->lookup($table, $key);

    # A lookup inside a transaction never reads the outside level, so its held hash is fetched directly before forget drops it.
    my $outside = $self->_in_txn ? $self->_get(0, $table, $self->_key($table, $key)) : undef;

    $self->forget($table, $key);
    $self->{+ROW_STATES}->mark_deleted(grep { $_ } $canon, $outside);
}

=over 4

=item $lookup->remove_table($table)

Drops every entry for the table from every level, with no marks: for a
temporary table or view that no longer exists, whose rows nothing should find
again.

=back

=cut

sub remove_table {
    my $self = shift;
    my ($table) = @_;
    delete $_->{$table} for @{$self->{+STACK}};
    return;
}

=pod

=over 4

=item $lookup->clear_txn_levels

Empties every level above the outside level, keeping the number of levels.

    $lookup->begin_root;
    my $ann = $lookup->store(
        users => {
            id   => 1,
            name => 'Ann',
        },
    );

    $lookup->clear_txn_levels;                         # the outcome is unknown
    my $held = $lookup->lookup(users => {id => 1});    # undef
    $lookup->rollback_level;                           # the level is still there to end

For a transaction whose outcome is unknown, after which no row held from
inside it can be trusted. The outside level is kept: keys the transaction
stored, replaced, or forgot are already gone from it. With C<debug> it
records a clear of everything.

=back

=cut

sub clear_txn_levels {
    my $self  = shift;
    my $stack = $self->{+STACK};
    $_ = {}    for @$stack[1 .. $#$stack];
    $_ = undef for @{$self->{+MARKS}}[1 .. $#$stack];
    $self->{+DEBUG}->note_clear if $self->{+DEBUG};
    return;
}

=head1 PRIVATE METHODS

=over 4

=item $bool = $lookup->_in_txn

True while a root transaction is open: its levels, as the Connection's
transaction events pushed them.

=back

=cut

sub _in_txn { @{$_[0]->{+STACK}} > 1 ? 1 : 0 }

=over 4

=item $lookup->_clear_key($table, $key, $cause)

C<clear> of one row by its key string. With C<debug>, notes the hash that was
canon for it, at any level the mark hides, with C<$cause>.

=back

=cut

sub _clear_key {
    my $self = shift;
    my ($table, $key, $cause) = @_;
    my $stack = $self->{+STACK};
    $self->_decanon($cause, $self->_find($table, $key)) if $self->{+DEBUG};
    delete $stack->[-1]->{$table}->{$key};
    $self->{+MARKS}->[-1]->{keys}->{$table}->{$key} = 1 if @$stack > 1;
    return;
}

=pod

=over 4

=item $key = $lookup->_key($table, \%pk)

The key string for the key fields in the hash, typed fields through their
type's C<canonical_key_value>. Croaks as the DESCRIPTION says.

=back

=cut

sub _key {
    my $self = shift;
    my ($table, $pk) = @_;

    my $map    = $self->{+DB_MAP};
    my $t      = $map->table($table) || $map->pk($table);    # pk() croaks for a table not in the map
    my $fields = $t->{pk};
    confess "The table '$table' has no primary key" unless $fields && @$fields;
    my $types = $t->{pk_types};

    # The common case: one untyped key field, keyed by its value.
    if (@$fields == 1 && !$types) {
        my $v = $pk->{$fields->[0]} // confess "The primary key field '$fields->[0]' of the table '$table' is missing or undefined";
        confess "The primary key field '$fields->[0]' of the table '$table' has no type, so its value cannot be a reference" if ref $v;
        return "$v";
    }

    my @vals = map { $pk->{$_} // confess "The primary key field '$_' of the table '$table' is missing or undefined" } @$fields;
    for my $i (0 .. $#vals) {
        my $type = $types && $types->[$i];
        if    ($type)         { $vals[$i] = $type->canonical_key_value($vals[$i], $map->field($table, $fields->[$i]), $self->{+CONNECTION}) }
        elsif (ref $vals[$i]) { confess "The primary key field '$fields->[$i]' of the table '$table' has no type, so its value cannot be a reference" }
    }

    return "$vals[0]" if @vals == 1;
    return join '' => map { length($_) . ':' . $_ } @vals;
}

=over 4

=item $row_data = $lookup->_replace($table, \%old, \%row_data, $key)

Makes the hash the entry for C<$key> in place of C<%old>, the entry an ingest
replaces, and returns it. A mark that C<%old> was inserted in an open
transaction carries over to the new hash, as for a re-read of the same row.
Every ingest that replaces an entry goes through here. Writes (C<store>,
C<update_entry>) go to C<_store> directly, and a transaction's commit moves
entries between levels on its own.

=back

=cut

sub _replace {
    my $self = shift;
    my ($table, $old, $data, $key) = @_;
    $self->{+ROW_STATES}->carry_inserted($old, $data);
    return $self->_store($table, $data, $key, $old);
}

=over 4

=item $row_data = $lookup->_store($table, \%row_data, $key, \%old)

C<store> with the key string already built, so C<ingest> builds it once.
C<\%old> is the entry it replaces, if any, which it notes as C<replaced>, as
it does an outside entry a transaction drops.

=back

=cut

sub _store {
    my $self = shift;
    my ($table, $data, $key, $old) = @_;
    my $stack = $self->{+STACK};
    $stack->[-1]->{$table}->{$key} = $data;
    $self->_decanon(replaced => $old) if $self->{+DEBUG} && $old && $old != $data;

    if (@$stack > 1) {
        my $outside = $stack->[0]->{$table};
        my $held    = $outside && delete $outside->{$key};
        $self->_decanon(replaced => $held) if $self->{+DEBUG} && $held && $held != $data && (!$old || $held != $old);
    }
    elsif (!$self->{+RETAIN}) {
        weaken($stack->[-1]->{$table}->{$key});
    }

    return $data;
}

=over 4

=item $lookup->_decanon($cause, \%row_data)

Notes in the Debug object that the hash stopped being canon, and why. Does
nothing for undef.

=back

=cut

sub _decanon {
    my $self = shift;
    my ($cause, $data) = @_;
    $self->{+DEBUG}->note_decanon($cause, $data) if $self->{+DEBUG};
    return;
}

=over 4

=item $row_data = $lookup->_find($table, $key)

The canon hash for the key string, or undef. Outside a transaction it is the
outside level's entry. Inside one, the levels are read from the top down to
the root transaction level, never the outside level. The first level that
holds the key, or marks it, its table, or everything as cleared, decides.

=back

=cut

sub _find {
    my $self = shift;
    my ($table, $key) = @_;
    my $stack = $self->{+STACK};
    return $self->_get(0, $table, $key) unless @$stack > 1;

    my $marks = $self->{+MARKS};
    for (my $i = $#$stack; $i > 0; $i--) {
        my $rows = $stack->[$i]->{$table};
        return $rows->{$key} if $rows && exists $rows->{$key};
        my $mark = $marks->[$i] or next;
        my $keys = $mark->{keys} && $mark->{keys}->{$table};
        return undef if $mark->{all} || ($mark->{tables} && $mark->{tables}->{$table}) || ($keys && $keys->{$key});
    }
    return undef;
}

=over 4

=item $lookup->_merge(\%child, \%mark)

A savepoint commit: applies the popped level's marks to its parent with
C<_apply_marks>, carrying them into the parent's marks, then copies the popped level's entries into the parent.

=back

=cut

sub _merge {
    my $self = shift;
    my ($child, $mark) = @_;
    my $parent = $self->{+STACK}->[-1];

    $self->_apply_marks($parent, $mark, $self->{+MARKS}->[-1] //= {}) if $mark;

    for my $table (keys %$child) {
        my $rows = $parent->{$table} //= {};
        $rows->{$_} = $child->{$table}->{$_} for keys %{$child->{$table}};
    }
    return;
}

=pod

=over 4

=item $lookup->_apply_marks(\%level, \%mark)

=item $lookup->_apply_marks(\%level, \%mark, \%into)

Clears what the marks name (everything, tables, keys) from the level, and
adds them to the C<\%into> marks when given.

=back

=cut

sub _apply_marks {
    my $self = shift;
    my ($level, $mark, $into) = @_;

    if ($mark->{all}) {
        %$level = ();
        $into->{all} = 1 if $into;
    }
    for my $table (keys %{$mark->{tables} // {}}) {
        delete $level->{$table};
        $into->{tables}->{$table} = 1 if $into;
    }
    my $keys = $mark->{keys} // {};
    for my $table (keys %$keys) {
        for my $key (keys %{$keys->{$table}}) {
            delete $level->{$table}->{$key}     if $level->{$table};
            $into->{keys}->{$table}->{$key} = 1 if $into;
        }
    }
    return;
}

=over 4

=item $row_data = $lookup->_get($index, $table, $key)

The entry for the key string in the level at C<$index> of the stack, or undef.
A freed weak entry is deleted.

=back

=cut

sub _get {
    my $self = shift;
    my ($index, $table, $key) = @_;
    my $rows = $self->{+STACK}->[$index]->{$table} or return undef;
    return undef unless exists $rows->{$key};
    return $rows->{$key} // delete $rows->{$key};
}

=over 4

=item $lookup->_touch

=item $lookup->_touch($table)

=item $lookup->_touch($table, $key, $cause)

Inside a transaction, removes everything, the table, or the key string from
the outside level. With C<debug>, a removed entry for a key is noted with
C<$cause>.

=back

=cut

sub _touch {
    my $self = shift;
    my ($table, $key, $cause) = @_;
    my $stack = $self->{+STACK};
    return unless @$stack > 1;
    if (!defined $table) { $stack->[0] = {}; return }
    my $rows = $stack->[0]->{$table} or return;
    if (defined $key) {
        my $gone = delete $rows->{$key};
        $self->_decanon($cause, $gone) if $self->{+DEBUG};
    }
    else { delete $stack->[0]->{$table} }
    return;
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
