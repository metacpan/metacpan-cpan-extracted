package DBIx::QuickORM::Role::LookupTable;
use strict;
use warnings;

our $VERSION = '0.000033';

use Role::Tiny;

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Role::LookupTable - What a Connection needs from a lookup table.

=head1 DESCRIPTION

A lookup table decides which row hashes are canonical, and may cache rows by
primary key. Each Connection builds one, of the class the ORM's C<lookup>
argument names. L<DBIx::QuickORM::LookupTable> describes the implementations
that ship, and is the base class most of them inherit.

The Connection calls the methods below. It reports transaction changes to
the lookup table (C<begin_root>, C<push_level>, C<commit_level>,
C<rollback_level>, C<clear_txn_levels>) after the database has changed: a
begin after the C<BEGIN> or C<SAVEPOINT> but before its C<txns> lists the new
transaction, a commit after the database commit succeeded and the
transaction left C<txns>, a rollback likewise, and C<clear_txn_levels> when
an outcome is unknown. Whether a transaction is open
is the Connection's to say (its C<txns>), not the lookup table's.

Row state (deleted, vivified) is not the lookup table's either: the
Connection keeps it in L<DBIx::QuickORM::RowState> and marks the row data it
is given. A lookup table that holds hashes of its own marks those through the
Connection's C<row_states>.

The lookup table must hold its connection weakly (the Connection holds the
lookup table), so it cannot be used after the connection is gone. The base
class does this.

=head2 Composing the role

Consume the role in the root class of an implementation. A role's default
method is installed into a class that does not define the method itself, even
when a parent class does, so composing it again in a subclass replaces the
parent's override with the default.

=head1 SYNOPSIS

A complete lookup table, with every required method:

    package My::LookupTable;    # no cache: every row canonical unless deleted or not in the database
    use parent 'DBIx::QuickORM::LookupTable';
    use Role::Tiny::With;

    use DBIx::QuickORM::RowState;

    sub caches { 0 }    # so lookup finds nothing, and cache options always miss
    sub lookup { undef }

    # reads and writes keep the row data they are given
    sub ingest       { my ($self, $table, $data)                = @_; $data }
    sub ingest_many  { my ($self, $table, $rows)                = @_; $rows }
    sub store        { my ($self, $table, $data)                = @_; $data }
    sub update_entry { my ($self, $table, $old_pk, $old, $data) = @_; $data }

    sub canon_status {
        my ($self, $table, $data) = @_;
        my $state = DBIx::QuickORM::RowState->state($data) or return undef;
        return {cause => $state eq 'deleted' ? 'deleted' : 'not_in_db'};
    }

    sub is_canon { my ($self, $table, $data) = @_; $self->canon_status($table, $data) ? 0 : 1 }

    # nothing held: nothing to drop, and no transaction levels to keep
    sub gone             { }
    sub forget           { }
    sub clear            { }
    sub remove_table     { }
    sub begin_root       { }
    sub push_level       { }
    sub commit_level     { }
    sub rollback_level   { }
    sub clear_txn_levels { }

    with 'DBIx::QuickORM::Role::LookupTable';

Then:

    my $orm = DBIx::QuickORM->new(credentials => \%credentials, lookup => '+My::LookupTable');

    my $ann = $orm->insert(users => {name => 'Ann'});
    my $one = $orm->find(users => $ann->field('id'));    # new row data, canonical too

    $ann->delete;
    my $status = $orm->canon_status(users => $ann);       # {cause => 'deleted'}

C<debug> comes from the base class.

=head1 REQUIRED METHODS

The examples here use an ORM with the default lookup table
(L<DBIx::QuickORM::LookupTable::Identity>) as C<$orm>, its Connection's
lookup table as C<$lookup>, and a user's C<$id>.

=over 4

=item $bool = $lookup->caches

=item $bool = $class->caches

True when C<lookup> can find rows by primary key. When false, C<lookup> and
C<lookup_value> must give undef, C<cache> options then always miss, and
C<retain_cache> croaks. Callable on the class.

=item $debug = $lookup->debug

The ORM's L<DBIx::QuickORM::Debug>, or undef.

=item $row_data = $lookup->ingest($table, \%row_data)

A row read from the database. Returns the row data to use for it: the given
hash, or a canonical one the lookup table holds.

=item \@row_data = $lookup->ingest_many($table, \@rows)

C<ingest> for each row, in order. It may return the given arrayref.

=item $row_data = $lookup->store($table, \%row_data)

A row written to the database (an insert). Returns the row data to use.

=item $row_data = $lookup->update_entry($table, \%old_pk, \%old_data, \%row_data)

An update gave the row new row data, possibly under a new primary key.
Returns the row data to use.

=item $row_data = $lookup->lookup($table, \%pk)

The canonical row data for the key, or undef.

=item $lookup->gone($table, \%pk)

The database no longer has the row.

=item $lookup->forget

=item $lookup->forget($table)

=item $lookup->forget($table, \%pk)

Drop everything, a table, or one row, including what an open transaction
holds from before it began.

    # what the ORM's clear_cache calls
    $orm->clear_cache(users => $id);    # $lookup->forget(users => {id => $id})
    $orm->clear_cache('users');         # $lookup->forget('users')
    $orm->clear_cache;                  # $lookup->forget

=item $lookup->clear

=item $lookup->clear($table)

=item $lookup->clear($table, \%pk)

Drop everything, a table, or one row from the top level: the innermost
transaction level, or the outside level when no transaction is open.

=item $lookup->remove_table($table)

The table no longer exists (a temporary table or view ended): drop
everything held for it, at every level.

=item $bool = $lookup->is_canon($table, \%row_data)

Whether writes may use the row data.

=item $status = $lookup->canon_status($table, \%row_data)

Undef while canonical, otherwise C<< {cause => $cause, ...} >>. The ORM's
C<canon_status> lists the causes that ship (L<DBIx::QuickORM/canon_status>).

=item $lookup->begin_root

=item $lookup->push_level

=item $lookup->commit_level

=item $lookup->rollback_level

=item $lookup->clear_txn_levels

The transaction changes described above: a root transaction or a savepoint
began, the innermost one committed or rolled back, or an outcome is unknown
and every level above the outside one must hold nothing.

=back

=cut

requires qw{
    caches debug
    ingest ingest_many store update_entry lookup gone forget clear remove_table
    is_canon canon_status
    begin_root push_level commit_level rollback_level clear_txn_levels
};

=head1 PROVIDED METHODS

Each may be overridden.

=over 4

=item $row_data = $lookup->lookup_value($table, $field, $value)

C<lookup> for a table whose primary key is the single untyped field
C<$field>, by its plain value. The Connection's fast C<find> uses it.

    my $data = $lookup->lookup_value(users => 'id', $id);    # as lookup(users => {id => $id})

=back

=cut

sub lookup_value { $_[0]->lookup($_[1], {$_[2] => $_[3]}) }

=over 4

=item $bool = $lookup->differ($old, $new)

True when two raw field values differ: they compare unequal as strings, or
one is NULL (undef) and the other is not.

    my $same  = $lookup->differ('1',   1);        # 0: equal as strings
    my $null  = $lookup->differ(undef, undef);    # 0: NULL equals only NULL
    my $empty = $lookup->differ(undef, '');       # 1

A row uses it to decide which inflated values to keep when its row data is
replaced. Callable on the class.

=back

=cut

sub differ {
    shift;
    my ($x, $y) = @_;
    return 0 if !defined($x) && !defined($y);
    return 1 if !defined($x) || !defined($y);
    return $x eq $y ? 0 : 1;
}

=over 4

=item $text = $lookup->canon_reason(\%status)

The cause in a C<canon_status> result as sentences for the non-canonical
croak, with the call behind it when known.

    my $text = $lookup->canon_reason({cause => 'deleted'});
    # 'the row was deleted. Construct the ORM with debug => 1 to record which call did it.'

For the causes that name a call (C<replaced>, C<cache_cleared>,
C<deleted>, C<not_cached>), it says how to record one when no call was
recorded and C<debug> is off.

It covers the causes every shipped implementation may give. One with causes
of its own (C<rolled_back> in L<DBIx::QuickORM::LookupTable::Scoped>)
overrides it and calls this one for the rest:

    package My::LookupTable::Replica;
    use parent 'My::LookupTable';

    # its canon_status (not shown) gives a 'replica' cause of its own
    sub canon_reason {
        my ($self, $status) = @_;
        return 'it was read from a replica.' if $status->{cause} eq 'replica';
        return $self->DBIx::QuickORM::Role::LookupTable::canon_reason($status);
    }

It calls the role's by its full name, which works in any class. C<SUPER::>
cannot reach it from a class that composes the role itself, as Scoped does.

=back

=cut

my %CANON_REASON = (
    replaced      => ['the row was fetched or written again elsewhere in the code, leaving this copy stale.', 'Last replaced by'],
    cache_cleared => ['its cached copy was cleared.',                                                         'Last cleared by'],
    deleted       => ['the row was deleted.',                                                                 'Deleted by'],
    not_in_db     => ['the row is not in the database.'],
    txn           => ['it was read before the open transaction began, and rows from before a transaction are not canonical in it.'],
    not_cached    => ['the row cache holds no copy of it (it was read around the cache, its transaction rolled back, or the cache was cleared).', 'Last cache clear:'],
);

sub canon_reason {
    my $self = shift;
    my ($status) = @_;
    my ($text, $lead) = @{$CANON_REASON{$status->{cause}} // ["the cause is '$status->{cause}'."]};
    my $frame = $status->{by} // $status->{last_clear};
    return "$text $lead $frame->[3] call in $frame->[1] at line $frame->[2]."     if $lead && $frame;
    return "$text Construct the ORM with debug => 1 to record which call did it." if $lead && !$self->debug;
    return $text;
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
