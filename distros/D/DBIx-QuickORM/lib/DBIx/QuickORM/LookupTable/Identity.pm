package DBIx::QuickORM::LookupTable::Identity;
use strict;
use warnings;

our $VERSION = '0.000042';

use Carp qw/croak confess/;
use Scalar::Util qw/weaken/;
use Role::Tiny::With;

use DBIx::QuickORM::RowState();

# A table's freed rows are first looked for once it has this many entries.
use constant SWEEP_MIN => 1000;

use parent 'DBIx::QuickORM::LookupTable';
use Object::HashBase qw{
    <stack
    +cleared
    +lookup_overridden
    +sweep_at
};

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::LookupTable::Identity - The default lookup table, which caches rows and keeps one copy of each row's data.

=head1 DESCRIPTION

This is the default lookup table (C<< lookup => 'Identity' >>). It keeps one
canonical row hash per table and primary key, so every row object for a row
shares it.

=head1 SYNOPSIS

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=for highlighter language=perl

    my $one = $orm->find(users => $id);
    my $two = $orm->handle('users')->where({id => $id})->only;    # the same row data as $one

    # a separate lookup table, with its own row state, apart from the ORM's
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
    my $held = $lookup->lookup(users => {id => 1});    # undef, because a transaction never reads the outside level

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

B<NOTES:>

=over 4

=item 1.

The lookup table keeps one entry for each table and primary key. After a read or a write, that entry is updated or replaced, both inside and outside transactions.

=item 2.

Outside a transaction, entries are held weakly unless C<retain> is set.

=item 3.

For a typed key field, the entry is keyed by C<canonical_key_value()> on the field's type, so every form of one value finds the same entry.

=item 4.

The lookup table croaks if the table has no primary key, if a key field is missing or undef, or if an untyped key field holds a reference.

=item 5.

With C<debug> on, the lookup table records which call made a hash stop being canonical (see C<canon_status()>).

=back

For more details see L<DBIx::QuickORM::Manual::Caching>.

=head1 LEVELS

The lookup table holds a stack of levels. The bottom level is the outside
level, and each open transaction or savepoint adds a level. Writes go to the
top level.

=over 4

=item * Inside a transaction, C<lookup()> does not return entries from the outside level, so row data read before the transaction is not canonical inside it.

=item * When a savepoint commits, its level merges into its parent. When the root transaction commits, its level merges into the outside level.

=item * When a savepoint or the root transaction rolls back, its level is discarded.

=item * Inside a transaction, a key is removed from the outside level at once when its row is written or C<forget()> is called for it. A read that replaces its entry removes it too.

=back

=head1 ATTRIBUTES AND METHODS

This class has the attributes and methods of L<DBIx::QuickORM::LookupTable>,
plus the methods below. The examples use the separate lookup table built in the
SYNOPSIS.

=over 4

=item $levels = $lookup->stack

Returns the cache as an arrayref of levels, with one level outside any transaction and one more for each open transaction or savepoint.

B<NOTES:>

=over 4

=item 1.

Each level is C<< {$table => {$key => \%row_data}} >>. The first level is the outside level, and the last is the top. An undef value stands for a row that was freed, or that was cleared in that level.

=back

=back

=cut

sub init {
    my $self = shift;
    $self->SUPER::init();
    $self->{+STACK}   = [{}];
    $self->{+CLEARED} = [{}];    # per level, the tables that were cleared in it. The outside level has nothing below to hide

    # Checked once here, so that the fast path of find() reads a hash entry instead of calling can().
    $self->{+LOOKUP_OVERRIDDEN} = $self->can('lookup') != \&lookup;
}

=pod

=over 4

=item $bool = $lookup->caches

Returns true, since C<lookup()> finds rows by primary key.

    my $caches = $lookup->caches;    # 1

=item $row_data = $lookup->lookup_value($table, $field, $value)

Returns the canonical hash for a primary key given as a plain value, or undef if
no entry exists for it. Use it for a table whose primary key is one untyped
field.

B<Arguments:>

=over 4

=item 1.

$table - Required: The table name.

=item 2.

$field - Required: The key field.

=item 3.

$value - Required: The key value.

=back

    my $ann  = $lookup->store(users => {id => 7, name => 'Ann'});
    my $same = $lookup->lookup_value(users => 'id', 7);    # $ann

B<NOTES:>

=over 4

=item 1.

If a subclass overrides C<lookup()>, C<lookup_value()> calls the override too.

=back

=back

=cut

sub caches { 1 }

# Outside a transaction this reads the outside level directly instead of calling _find(), which saves a call on
# the fast find.
sub lookup_value {
    my ($self, $table, $field, $value) = @_;
    return $self->lookup($table, {$field => $value}) if $self->{+LOOKUP_OVERRIDDEN};
    return $self->_find($table, "$value")            if @{$self->{+STACK}} > 1;
    return $self->_outside($table, "$value");
}

=pod

=over 4

=item $lookup->begin_root

Starts a root transaction by pushing an empty level above the outside level.

    $lookup->begin_root;
    my $seen = $lookup->lookup(users => {id => 7});    # undef: the outside level is hidden
    $lookup->rollback_level;

B<NOTES:>

=over 4

=item 1.

Croaks when a transaction is already open.

=back

=back

=cut

sub begin_root {
    my $self = shift;
    croak "A transaction is already open" if $self->_in_txn;
    push @{$self->{+STACK}}   => {};
    push @{$self->{+CLEARED}} => {};
}

=pod

=over 4

=item $lookup->push_level

Starts a savepoint by pushing an empty level. The parent level's entries stay
canonical in the savepoint.

    $lookup->begin_root;
    my $ann = $lookup->store(users => {id => 8, name => 'Ann'});
    $lookup->push_level;
    my $found = $lookup->lookup(users => {id => 8});    # $ann
    $lookup->commit_level;
    $lookup->commit_level;

B<NOTES:>

=over 4

=item 1.

Croaks when no transaction is open.

=back

=back

=cut

sub push_level {
    my $self = shift;
    croak "No transaction is open" unless $self->_in_txn;
    push @{$self->{+STACK}}   => {};
    push @{$self->{+CLEARED}} => {};
}

=pod

=over 4

=item $lookup->commit_level

Commits the innermost savepoint, or the root transaction when no savepoint is
open.

    $lookup->begin_root;
    my $cy = $lookup->store(users => {id => 9, name => 'Cy'});
    $lookup->commit_level;
    my $kept = $lookup->lookup(users => {id => 9});    # $cy, now outside

B<NOTES:>

=over 4

=item 1.

When a savepoint commits, its entries are merged into its parent level, along with the record of the tables and rows cleared in the savepoint.

=item 2.

When the root transaction commits, the tables and rows cleared during the transaction are cleared from the outside level. Then the transaction's entries are merged into the outside level. They are held weakly unless C<retain> is set.

=item 3.

Croaks when no transaction is open.

=back

=back

=cut

sub commit_level {
    my $self  = shift;
    my $stack = $self->{+STACK};
    croak "No transaction is open" unless @$stack > 1;
    my $level   = pop @$stack;
    my $cleared = pop @{$self->{+CLEARED}};
    my $parent  = $stack->[-1];
    my $outside = @$stack == 1;

    for my $table (keys %$cleared) {
        delete $parent->{$table};
        $self->{+CLEARED}->[-1]->{$table} = 1 unless $outside;
    }
    for my $table (keys %$level) {
        my $from = $level->{$table};
        my $rows = $parent->{$table} //= {};
        @$rows{keys %$from} = values %$from;
        next unless $outside;
        unless ($self->{+RETAIN}) {
            weaken($_) for grep { $_ } @$rows{keys %$from};    # the slice and grep alias the entries
        }
        $self->_sweep($table, $rows, scalar grep { $_ } values %$from) if keys(%$rows) > ($self->{+SWEEP_AT}->{$table} // SWEEP_MIN);
    }
    return;
}

=pod

=over 4

=item $lookup->rollback_level

Rolls back the innermost savepoint, or the root transaction when no savepoint
is open, by discarding the top level.

    $lookup->begin_root;
    $lookup->store(users => {id => 10, name => 'Di'});
    $lookup->rollback_level;
    my $gone = $lookup->lookup(users => {id => 10});    # undef

B<NOTES:>

=over 4

=item 1.

Croaks when no transaction is open.

=back

=back

=cut

sub rollback_level {
    my $self = shift;
    croak "No transaction is open" unless $self->_in_txn;
    pop @{$self->{+STACK}};
    pop @{$self->{+CLEARED}};
    return;
}

=pod

=over 4

=item $bool = $lookup->is_canon($table, \%row_data)

Returns true if the hash is the entry for its primary key.

B<Arguments:>

=over 4

=item 1.

$table - Required: The table name.

=item 2.

\%row_data - Required: The row hash.

=back

    my $ed   = $lookup->store(users => {id => 11, name => 'Ed'});
    my $copy = {%$ed};
    my $yes  = $lookup->is_canon(users => $ed);      # 1
    my $no   = $lookup->is_canon(users => $copy);    # 0

B<NOTES:>

=over 4

=item 1.

Returns false if the row data is deleted or not in the database.

=back

=back

=cut

sub is_canon {
    my $self = shift;
    my ($table, $data) = @_;
    return 0 if DBIx::QuickORM::RowState->state($data);
    my $canon = $self->lookup($table, $data) or return 0;
    return $canon == $data ? 1 : 0;
}

=pod

=over 4

=item $status = $lookup->canon_status($table, \%row_data)

Returns undef while the hash is canonical. Otherwise it returns a hashref, and its
C<cause> key holds the reason.

B<Arguments:>

=over 4

=item 1.

$table - Required: The table name.

=item 2.

\%row_data - Required: The row hash.

=back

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

L<DBIx::QuickORM/canon_status> lists the causes.

With C<debug> on, the hashref also holds the call that made the hash stop
being canonical, when that call is known. The C<by> key holds it for
C<deleted>, C<key_lost>, C<replaced>, and C<cache_cleared>. The C<last_clear>
key holds it for C<not_cached>.

B<NOTES:>

=over 4

=item 1.

The C<by> and C<last_clear> keys each hold the first four elements of C<caller(0)> for the call they report.

=item 2.

Without C<debug>, a hash that was never canonical also gets the C<replaced> cause while another hash is the entry for its key.

=item 3.

If the hash lacks its key, C<canon_status()> croaks, unless the hash is deleted, has lost its key, or is not in the database.

=back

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
    return {cause => 'txn'} if $self->_in_txn && ($self->_outside($table, $key) // 0) == $data;

    # Only debug mode records what replaced a hash. Without it, the cause is 'replaced' when another hash holds the key.
    return {cause => 'replaced'} if $canon && !$self->{+DEBUG};
    if (my $note = $self->{+DEBUG} && $self->{+DEBUG}->decanon($data)) {
        return {cause => $note->[0], $note->[1] ? (by => $note->[1]) : ()};
    }

    my $clear = $self->{+DEBUG} && $self->{+DEBUG}->last_clear($table);
    return {cause => 'not_cached', $clear ? (last_clear => $clear) : ()};
}

=pod

=over 4

=item $row_data = $lookup->lookup($table, \%pk)

Returns the canonical hash for the primary key, or undef if no entry exists for that key.

B<Arguments:>

=over 4

=item 1.

$table - Required: The table name.

=item 2.

\%pk - Required: A hash holding the key fields. You can also pass the row data.

=back

    my $fay   = $lookup->store(users => {id => 12, name => 'Fay'});
    my $found = $lookup->lookup(users => {id => 12});    # $fay

=back

=cut

sub lookup {
    my $self = shift;
    my ($table, $pk) = @_;
    return $self->_find($table, $self->_key($table, $pk));
}

=pod

=over 4

=item $row_data = $lookup->ingest($table, \%row_data)

Takes in a row read from the database and returns the canonical hash.

B<Arguments:>

=over 4

=item 1.

$table - Required: The table name.

=item 2.

\%row_data - Required: The row as read.

=back

    my $ann = $lookup->ingest(
        users => {
            id   => 1,
            name => 'Ann',
        },
    );

    # the fields present in both hashes match, so the new field is added to the entry
    my $same = $lookup->ingest(
        users => {
            id    => 1,
            name  => 'Ann',
            email => 'ann@example.com',
        },
    );    # $ann, now with an email

    # a field differs, so the read replaces the entry
    my $new = $lookup->ingest(
        users => {
            id    => 1,
            name  => 'Annie',
            email => 'ann@example.com',
        },
    );
    my $stale = $lookup->is_canon(users => $ann);    # 0

B<NOTES:>

=over 4

=item 1.

If a read has fewer fields than the entry holds, the read replaces the entry. Rows holding the old hash then need C<refresh()> before a write.

=item 2.

A NULL field and a missing field count as different.

=item 3.

Inside a transaction, if no transaction level holds the key, the read is compared with the outside level's entry. That entry is reused when they agree, and moves into the transaction's level until it ends.

=back

=back

=cut

sub ingest {
    my $self = shift;
    my ($table, $data) = @_;
    my $key = $self->_key($table, $data);

    my $canon = $self->_find($table, $key);
    # The row may be in the cache from before the transaction. If this read has the same values, that hash stays
    # canonical.
    $canon //= $self->_outside($table, $key) if @{$self->{+STACK}} > 1;
    return $self->_store($table, $data, $key) unless $canon;

    # The held hash is the same row whichever level it came from, so a replacement keeps the mark that the row
    # was inserted.
    return $self->_replace($table, $canon, $data, $key) if $self->merge_or_replace($table, $canon, $data) eq 'replace';

    # A merge only adds fields: rows holding the hash keep inflated values built from the fields it had.
    $canon->{$_} = $data->{$_} for grep { !exists $canon->{$_} } keys %$data;
    $self->_hold_in_txn($table, $key, $canon) if @{$self->{+STACK}} > 1;
    return $canon;
}

=pod

=over 4

=item \@row_data = $lookup->ingest_many($table, \@rows)

Takes in several rows read from the database, in order, and returns an arrayref of their canonical hashes.

B<Arguments:>

=over 4

=item 1.

$table - Required: The table name.

=item 2.

\@rows - Required: The rows as read.

=back

    my $rows = $lookup->ingest_many(
        users => [
            {id => 13, name => 'Gus'},
            {id => 14, name => 'Hal'},
        ],
    );

B<NOTES:>

=over 4

=item 1.

If a subclass overrides C<ingest()>, C<merge_or_replace()>, or C<differ()>, C<ingest_many()> calls C<ingest()> for each row, which is slower.

=back

=back

=cut

sub ingest_many {
    my $self = shift;
    my ($table, $rows) = @_;

    return []                                         unless @$rows;
    return [map { $self->ingest($table, $_) } @$rows] unless @{$self->{+STACK}} == 1 && $self->can('ingest') == \&ingest && $self->can('merge_or_replace') == \&merge_or_replace && $self->can('differ') == \&differ;

    # For a table that is not in the map, _table() croaks and says why.
    my $t  = $self->{+DB_MAP}->table_ref($table) || $self->{+CONNECTION}->_table($table);
    my $pk = $t->{pk};
    return [map { $self->ingest($table, $_) } @$rows] unless $pk && @$pk == 1;

    my $field  = $pk->[0];
    my $record = $t->{fields}->{$field};
    my $type   = $t->{pk_types} && $t->{pk_types}->[0];
    my $conn   = $self->{+CONNECTION};
    my $retain = $self->{+RETAIN};
    my $stack  = $self->{+STACK};

    # The table's entries are looked up again only after a replacement, which may clear the cache or open a
    # transaction (a hook). Once a transaction is open, the rest go through ingest().
    # The table's entry hash is made on the first store, so a batch that croaks on its first row leaves no trace in
    # the levels.
    my $entries = $stack->[0]->{$table};
    my @out;
    local $_;    # a type's code may assign to it
    ROW: for my $i (0 .. $#$rows) {
        # A copy of the element, not of the hash: reading the key of an undef row would otherwise autovivify a
        # hash into the caller's array.
        my $data = $rows->[$i];
        my $v    = $data->{$field} // confess "The primary key field '$field' of the table '$table' is missing or undefined";
        if    ($type)  { $v = $type->canonical_key_value($v, $record, $conn) }
        elsif (ref $v) { confess "The primary key field '$field' of the table '$table' has no type, so its value cannot be a reference" }
        my $canon = $entries && $entries->{$v};

        unless ($canon) {
            $entries //= ($stack->[0]->{$table} //= {});
            if ($retain) { $entries->{$v} = $data }
            else         { weaken($entries->{$v} = $data) }
            push @out => $data;
            next ROW;
        }

        # differ() is inlined here. NULL equals only NULL, and other values are compared as strings.
        my $same = 1;
        my @new;
        for my $f (keys %$data) {
            if (exists $canon->{$f}) {
                my ($x, $y) = ($canon->{$f}, $data->{$f});
                next if defined($x) ? (defined($y) && $x eq $y) : !defined($y);
                $same = 0;
                last;
            }
            push @new => $f;
        }
        if ($same) {
            for my $f (keys %$canon) {
                next if exists $data->{$f};
                $same = 0;
                last;
            }
        }

        if ($same) {
            $canon->{$_} = $data->{$_} for @new;
            push @out => $canon;
            next ROW;
        }

        push @out => $self->_replace($table, $canon, $data, "$v");
        if (@$stack > 1) {
            push @out => map { $self->ingest($table, $_) } @{$rows}[$i + 1 .. $#$rows];
            last ROW;
        }
        $entries = $stack->[0]->{$table};
    }
    $self->_sweep($table, $entries, scalar @$rows) if $entries && keys(%$entries) > ($self->{+SWEEP_AT}->{$table} // SWEEP_MIN);

    return \@out;
}

=pod

=over 4

=item $choice = $lookup->merge_or_replace($table, \%canon, \%row_data)

Chooses what C<ingest()> does when it reads a row that already has an entry.
With C<'merge'>, it keeps the held hash and adds the new fields from the read.
With C<'replace'>, the read becomes the new entry.

B<Arguments:>

=over 4

=item 1.

$table - Required: The table name.

=item 2.

\%canon - Required: The held hash.

=item 3.

\%row_data - Required: The row as read.

=back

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

    package main;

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

B<NOTES:>

=over 4

=item 1.

The default returns C<'replace'> when a field present in both hashes differs according to C<differ()>, or when the read is missing a field that the held hash has.

=item 2.

A merge never changes a field already present in the held hash, so merging despite a difference keeps the stale value.

=back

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

=pod

=over 4

=item $row_data = $lookup->store($table, \%row_data)

Stores a row that was just written. The hash becomes the entry for its primary
key, and any earlier entry for that key is replaced. Returns the hash.

B<Arguments:>

=over 4

=item 1.

$table - Required: The table name.

=item 2.

\%row_data - Required: The row as written.

=back

    my $ivy = $lookup->store(users => {id => 15, name => 'Ivy'});

B<NOTES:>

=over 4

=item 1.

Inside a transaction, the key leaves the outside level.

=item 2.

To re-key after a primary key change, call C<forget()> on the old key first, or use C<update_entry()>.

=back

=back

=cut

sub store {
    my $self = shift;
    my ($table, $data) = @_;
    my $key = $self->_key($table, $data);
    # Only debug mode needs the entry that this row replaces, to record what replaced it.
    return $self->_store($table, $data, $key, $self->{+DEBUG} ? $self->_find($table, $key) : undef);
}

=pod

=over 4

=item $lookup->clear

=item $lookup->clear($table)

=item $lookup->clear($table, \%pk)

Clears everything, one table, or one row from the top level only.

B<Arguments:>

=over 4

=item 1.

$table - Optional: The table name.

=item 2.

\%pk - Optional: The row's primary key.

=back

    $lookup->begin_root;
    my $ann = $lookup->store(
        users => {
            id   => 1,
            name => 'Ann',
        },
    );

    $lookup->push_level;
    $lookup->clear('users');                             # hides the rows held in the levels below
    my $hidden = $lookup->lookup(users => {id => 1});    # undef
    $lookup->rollback_level;

    my $back = $lookup->lookup(users => {id => 1});    # $ann
    $lookup->commit_level;

B<NOTES:>

=over 4

=item 1.

Inside a transaction, C<clear()> also hides those rows in the levels below. Rolling back the savepoint brings them back.

=item 2.

When the root transaction commits, the rows are cleared from the outside level. When it rolls back, the outside level stays as it was.

=item 3.

When given a key with C<debug> on, C<clear()> notes the hash that was canonical as C<cache_cleared>.

=back

=back

=cut

sub clear {
    my $self = shift;
    my ($table, $pk) = @_;
    return $self->_clear_key($table, $self->_key($table, $pk), 'cache_cleared') if @_ > 1;

    my $stack = $self->{+STACK};
    for my $name (defined($table) ? $table : map { keys %$_ } @$stack) {
        delete $stack->[-1]->{$name};
        $self->{+CLEARED}->[-1]->{$name} = 1 if @$stack > 1;    # hides the table's entries in the levels below
    }
    $self->{+DEBUG}->note_clear($table) if $self->{+DEBUG};
    return;
}

=pod

=over 4

=item $row_data = $lookup->update_entry($table, \%old_pk, \%old_data, \%row_data)

Stores a row after an update. C<%row_data> becomes the entry for its primary
key, and the entry for C<%old_pk> is removed. Returns C<%row_data>.

B<Arguments:>

=over 4

=item 1.

$table - Required: The table name.

=item 2.

\%old_pk - Required: The primary key before the update.

=item 3.

\%old_data - Required: The row data before the update.

=item 4.

\%row_data - Required: The row data after it.

=back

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

B<NOTES:>

=over 4

=item 1.

If the key changed, the old key is forgotten first, and its hash gets the C<replaced> cause.

=item 2.

If the new key cannot be read (a key field was set to NULL), the old key is still forgotten, and then C<update_entry()> croaks.

=back

=back

=cut

sub update_entry {
    my $self = shift;
    my ($table, $old_pk, $old_data, $data) = @_;

    my $old_key = $self->_key($table, $old_pk);

    # The open transaction may have marked the row as inserted. When $old_data is not the canonical hash, such as a bare
    # one, the mark is on the canonical hash and must carry over from there. Marks exist only inside a transaction, so
    # outside one the canonical hash is not looked up.
    my $canon = @{$self->{+STACK}} > 1 ? $self->_find($table, $old_key) : undef;

    my ($key, $err);
    {
        local $@;
        $key = eval { $self->_key($table, $data) };
        $err = $@
    }
    # When the key changed, or no key can be built from the new data (the write set a key field to NULL, say), the
    # old entry is dropped.
    unless (defined($key) && $key eq $old_key) {
        $self->_forget_key($table, $old_key, 'replaced');
        die $err unless defined $key;
    }
    $self->{+ROW_STATES}->carry_inserted($canon, $data) if $canon && $canon != $old_data;

    # Only debug mode needs the entry that this row replaces, to record what replaced it.
    return $self->_store($table, $data, $key, $self->{+DEBUG} ? $self->_find($table, $key) : undef);
}

=pod

=over 4

=item $lookup->forget

=item $lookup->forget($table)

=item $lookup->forget($table, \%pk)

Clears everything, one table, or one row from the top level. Inside a
transaction, it also clears the same entries from the outside level at once.

B<Arguments:>

=over 4

=item 1.

$table - Optional: The table name.

=item 2.

\%pk - Optional: The row's primary key.

=back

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

B<NOTES:>

=over 4

=item 1.

C<clear_cache()>, deletes, rows found gone, and bulk updates and deletes all drop entries through C<forget()>. A primary key change goes through C<update_entry()> instead.

=item 2.

When the root transaction commits, the entries in its level are merged into the outside level. When it rolls back, the entries forgotten from the outside level are not restored.

=back

=back

=cut

sub forget {
    my $self = shift;
    my ($table, $pk) = @_;
    return $self->_forget_key($table, $self->_key($table, $pk), 'cache_cleared') if @_ > 1;

    $self->clear(@_);
    my $outside = $self->{+STACK}->[0];
    delete @$outside{defined($table) ? $table : keys %$outside};
    return;
}

=pod

=over 4

=item $lookup->gone($table, \%pk)

Forgets a row that no longer exists in the database, and marks its entry deleted.

B<Arguments:>

=over 4

=item 1.

$table - Required: The table name.

=item 2.

\%pk - Required: The row's primary key.

=back

    my $ann = $lookup->store(
        users => {
            id   => 1,
            name => 'Ann',
        },
    );
    $lookup->gone(users => {id => 1});

    my $held  = $lookup->lookup(users => {id => 1});      # undef
    my $state = DBIx::QuickORM::RowState->state($ann);    # 'deleted'

B<NOTES:>

=over 4

=item 1.

C<gone()> marks only the entry. If the caller holds another copy of the row data, the caller must mark that copy.

=item 2.

Inside a transaction, the outside level's entry is marked too. Rolling back the row state's level unmarks it, but C<rollback_level()> on the lookup table does not.

=back

=back

=cut

sub gone {
    my $self = shift;
    my ($table, $key) = @_;
    my $canon = $self->lookup($table, $key);

    # Inside a transaction, lookup() never reads the outside level, so the row's hash in the outside level is fetched
    # directly before forget() drops it.
    my $outside = $self->_in_txn ? $self->_outside($table, $self->_key($table, $key)) : undef;

    $self->forget($table, $key);
    $self->{+ROW_STATES}->mark_deleted(grep { $_ } $canon, $outside);
}

=pod

=over 4

=item $lookup->remove_table($table)

Drops every entry for the table from every level. The row data is not marked as deleted. Use it for a
temporary table or view that no longer exists.

B<Arguments:>

=over 4

=item 1.

$table - Required: The table name.

=back

    my $jo = $lookup->store(users => {id => 16, name => 'Jo'});    # held for as long as $jo exists
    $lookup->remove_table('users');
    my $none = $lookup->lookup(users => {id => 16});                # undef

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
Use it when a transaction's outcome is unknown.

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

B<NOTES:>

=over 4

=item 1.

The outside level is kept. Keys touched by the transaction are already gone from it.

=item 2.

With C<debug> on, the lookup table records this as a clear of everything.

=back

=back

=cut

sub clear_txn_levels {
    my $self  = shift;
    my $stack = $self->{+STACK};
    $_ = {} for @$stack[1 .. $#$stack], @{$self->{+CLEARED}}[1 .. $#$stack];
    $self->{+DEBUG}->note_clear if $self->{+DEBUG};
    return;
}

sub _in_txn { @{$_[0]->{+STACK}} > 1 ? 1 : 0 }

# Inside a transaction the key stays as an undef entry, which hides its entries in the levels below.
sub _clear_key {
    my $self = shift;
    my ($table, $key, $cause) = @_;
    my $stack = $self->{+STACK};
    $self->{+DEBUG}->note_decanon($cause, $self->_find($table, $key)) if $self->{+DEBUG};
    if (@$stack > 1) { $stack->[-1]->{$table}->{$key} = undef }
    else             { delete $stack->[0]->{$table}->{$key} }
    return;
}

# Clears a key from the top level and from the outside level.
sub _forget_key {
    my $self = shift;
    my ($table, $key, $cause) = @_;
    $self->_clear_key($table, $key, $cause);
    my $outside = $self->{+STACK}->[0]->{$table} or return;
    my $gone    = delete $outside->{$key};
    $self->{+DEBUG}->note_decanon($cause, $gone) if $self->{+DEBUG};
    return;
}

sub _key {
    my $self = shift;
    my ($table, $pk) = @_;

    # For a table that is not in the map, _table() croaks and says why.
    my $map    = $self->{+DB_MAP};
    my $t      = $map->table_ref($table) || $self->{+CONNECTION}->_table($table);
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
    local $_;    # a type's code may assign to it, and the caller may have a list of keys there
    for my $i (0 .. $#vals) {
        my $type = $types && $types->[$i];
        if    ($type)         { $vals[$i] = $type->canonical_key_value($vals[$i], $map->field($table, $fields->[$i]), $self->{+CONNECTION}) }
        elsif (ref $vals[$i]) { confess "The primary key field '$fields->[$i]' of the table '$table' has no type, so its value cannot be a reference" }
    }

    return "$vals[0]" if @vals == 1;
    return join '' => map { length($_) . ':' . $_ } @vals;
}

sub _replace {
    my $self = shift;
    my ($table, $old, $data, $key) = @_;
    $self->{+ROW_STATES}->carry_inserted($old, $data);
    return $self->_store($table, $data, $key, $old);
}

sub _store {
    my $self = shift;
    my ($table, $data, $key, $old) = @_;
    my $stack = $self->{+STACK};
    $stack->[-1]->{$table}->{$key} = $data;
    $self->{+DEBUG}->note_decanon(replaced => $old) if $self->{+DEBUG} && $old && $old != $data;

    if (@$stack > 1) {
        $self->{+ROW_STATES}->_defer_stored($data);
        my $outside = $stack->[0]->{$table};
        my $held    = $outside && delete $outside->{$key};
        $self->{+DEBUG}->note_decanon(replaced => $held) if $self->{+DEBUG} && $held && $held != $data && (!$old || $held != $old);
    }
    elsif (!$self->{+RETAIN}) {
        my $rows = $stack->[-1]->{$table};
        weaken($rows->{$key});
        $self->_sweep($table, $rows, 1) if keys(%$rows) > ($self->{+SWEEP_AT}->{$table} // SWEEP_MIN);
    }

    return $data;
}

# A freed row leaves its key behind in the outside level. Those keys are dropped once the table has twice the entries
# that the last sweep left, so memory follows the most rows held at one time and not every row ever read. The caller
# still holds $held of the rows. No key is dropped while those are at least half of the entries, so reading a whole
# table does not also search it.
sub _sweep {
    my $self = shift;
    my ($table, $rows, $held) = @_;
    delete @$rows{grep { !$rows->{$_} } keys %$rows} if keys(%$rows) > 2 * $held;
    my $twice = 2 * keys(%$rows);
    $self->{+SWEEP_AT}->{$table} = $twice > SWEEP_MIN ? $twice : SWEEP_MIN;
    return;
}

# A hash read inside a transaction moves to the top level, out of the levels below, and is marked stored there. If
# that level rolls back, no level still holds the hash, so the next read builds new row data. The undef entry it leaves
# hides an older hash held further down.
sub _hold_in_txn {
    my $self = shift;
    my ($table, $key, $data) = @_;
    my $stack = $self->{+STACK};
    for my $i (0 .. $#$stack - 1) {
        my $rows = $stack->[$i]->{$table} or next;
        $rows->{$key} = undef if $rows->{$key} && $rows->{$key} == $data;
    }
    $stack->[-1]->{$table}->{$key} = $data;
    $self->{+ROW_STATES}->_defer_stored($data);
    return;
}

# Returns a sub that takes a hash out of every level that holds it. The undef entry hides an older hash further down.
sub _dropper {
    my $self = shift;
    my ($table, $data) = @_;
    my ($stack, $key) = ($self->{+STACK}, $self->_key($table, $data));
    weaken($data);
    return sub {
        for my $rows (grep { $_ } map { $_->{$table} } @$stack) {
            $rows->{$key} = undef if $data && $rows->{$key} && $rows->{$key} == $data;
        }
    };
}

# The first level that holds the key, or cleared it or its table, decides.
sub _find {
    my $self = shift;
    my ($table, $key) = @_;
    my $stack = $self->{+STACK};
    return $self->_outside($table, $key) unless @$stack > 1;

    for (my $i = $#$stack; $i > 0; $i--) {
        my $rows = $stack->[$i]->{$table};
        return $rows->{$key} if $rows && exists $rows->{$key};
        return undef         if $self->{+CLEARED}->[$i]->{$table};
    }
    return undef;
}

sub _outside {
    my $self = shift;
    my ($table, $key) = @_;
    my $rows = $self->{+STACK}->[0]->{$table} or return undef;
    return undef unless exists $rows->{$key};
    return $rows->{$key} // delete $rows->{$key};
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
