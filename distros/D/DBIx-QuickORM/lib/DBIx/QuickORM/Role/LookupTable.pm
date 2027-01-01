package DBIx::QuickORM::Role::LookupTable;
use strict;
use warnings;

our $VERSION = '0.000042';

use Role::Tiny;

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Role::LookupTable - The role composed by every lookup table.

=head1 DESCRIPTION

This is the role every lookup table composes. A lookup table decides which row
hashes are canonical, and may cache rows by primary key. Compose this role to
write a lookup table of your own, then name it in the C<lookup> argument to the
ORM.

=head1 SYNOPSIS

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=for highlighter language=perl

    package My::LookupTable;    # no cache, and every row is canonical unless deleted or not in the database
    use parent 'DBIx::QuickORM::LookupTable';
    use Role::Tiny::With;

    use DBIx::QuickORM::RowState;

    sub caches { 0 }    # so lookup() finds nothing and cache options always miss
    sub lookup { undef }

    # reads and writes keep the row data they are given
    sub ingest       { my ($self, $table, $data)                = @_; $data }
    sub ingest_many  { my ($self, $table, $rows)                = @_; $rows }
    sub store        { my ($self, $table, $data)                = @_; $data }
    sub update_entry { my ($self, $table, $old_pk, $old, $data) = @_; $data }

    sub canon_status {
        my ($self, $table, $data) = @_;
        my $state = DBIx::QuickORM::RowState->state($data) or return undef;
        my $gone = $state eq 'vivified' || (DBIx::QuickORM::RowState->rolled_back($data) // '') eq 'inserted';
        return {cause => $gone ? 'not_in_db' : $state};
    }

    sub is_canon { my ($self, $table, $data) = @_; $self->canon_status($table, $data) ? 0 : 1 }

    # it holds nothing, so there is nothing to drop and no transaction level to track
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

    package main;

    my $orm = DBIx::QuickORM->new(credentials => \%credentials, lookup => '+My::LookupTable');

    my $ann = $orm->insert(users => {name => 'Ann'});
    my $one = $orm->find(users => $ann->field('id'));    # new row data, canonical too

    $ann->delete;
    my $status = $orm->canon_status(users => $ann);    # {cause => 'deleted'}

B<NOTES:>

=over 4

=item 1.

C<debug()> comes from the base class, L<DBIx::QuickORM::LookupTable>.

=item 2.

The lookup table must hold its connection weakly. The base class does this.

=item 3.

Compose the role in the root class of an implementation. Composing it again in a subclass replaces the parent's overrides with the role's defaults.

=item 4.

Row state (deleted, vivified, rolled back) belongs to L<DBIx::QuickORM::RowState>, not the lookup table. Mark the hashes you hold through C<row_states()> on the connection. Inside a transaction, mark the row data you return with C<mark_stored()>, so a rollback blocks its writes.

=item 5.

The connection, not the lookup table, tracks whether a transaction is open. C<txns()> on the connection lists the open transactions.

=back

For more details see L<DBIx::QuickORM::Manual::Caching/"LOOKUP TABLES">.

=head1 ATTRIBUTES AND METHODS

The examples use an ORM with the default lookup table
(L<DBIx::QuickORM::LookupTable::Identity>) as C<$orm>, and its lookup table as
C<$lookup>.

=over 4

=item $row_data = $lookup->lookup_value($table, $field, $value)

Returns the canonical row data for a key given as a plain value, or undef if
the lookup table does not hold the row. It is called only for a table whose
primary key is one untyped field. C<find()> on the connection uses it as a fast
path.

B<Arguments:>

=over 4

=item 1.

$table - Required: The table name.

=item 2.

$field - Required: The key field.

=item 3.

$value - Required: The key value.

=back

    my $data = $lookup->lookup_value(users => 'id', $id);    # the canonical row data for this id, or undef

=back

=cut

sub lookup_value { $_[0]->lookup($_[1], {$_[2] => $_[3]}) }

# A lookup table that holds rows returns a sub here that takes a hash of the given table out of its levels.
sub _dropper { undef }

=pod

=over 4

=item $bool = $lookup->differ($old, $new)

Returns true if two raw field values differ. They differ when they are unequal
as strings, or when one is NULL (undef) and the other is not. You can call it on
the class.

B<Arguments:>

=over 4

=item 1.

$old - Required: A raw value.

=item 2.

$new - Required: A raw value.

=back

    my $same  = $lookup->differ('1',   1);        # 0: equal as strings
    my $null  = $lookup->differ(undef, undef);    # 0: NULL equals only NULL
    my $empty = $lookup->differ(undef, '');       # 1

B<NOTES:>

=over 4

=item 1.

A row uses it to decide which inflated values to keep when its row data is replaced.

=back

=back

=cut

sub differ {
    shift;
    my ($x, $y) = @_;
    return 0 if !defined($x) && !defined($y);
    return 1 if !defined($x) || !defined($y);
    return $x eq $y ? 0 : 1;
}

=pod

=over 4

=item $text = $lookup->canon_reason(\%status)

Turns the cause in a C<canon_status()> result into sentences for the error
thrown when row data is not canonical. When the call that caused it was
recorded, the text reports that call.

B<Arguments:>

=over 4

=item 1.

\%status - Required: A result from C<canon_status()>.

=back

    my $text = $lookup->canon_reason({cause => 'deleted'});
    # 'the row was deleted. Construct the ORM with debug => 1 to record which call did it.'

An implementation with causes of its own overrides C<canon_reason()>, and
calls the role's version for the other causes:

    package My::LookupTable::Replica;
    use parent 'My::LookupTable';

    # canon_status() (not shown) gives a 'replica' cause of its own
    sub canon_reason {
        my ($self, $status) = @_;
        return 'it was read from a replica.' if $status->{cause} eq 'replica';
        return $self->DBIx::QuickORM::Role::LookupTable::canon_reason($status);
    }

B<NOTES:>

=over 4

=item 1.

C<canon_reason()> in this role covers every cause returned by the lookup tables that ship with QuickORM.

=item 2.

Some causes come with a recorded call. If C<debug> is off, no call is recorded, and the text tells you how to turn C<debug> on.

=item 3.

Call the role's version by its full name. C<SUPER::> cannot reach it from a class that composes the role itself.

=back

=back

=cut

my %CANON_REASON = (
    replaced      => ['the row was fetched or written again elsewhere in the code, leaving this copy stale.',                                                                       'Last replaced by'],
    cache_cleared => ['its cached copy was cleared.',                                                                                                                               'Last cleared by'],
    deleted       => ['the row was deleted.',                                                                                                                                       'Deleted by'],
    key_lost      => ['its primary key is unknown: a write set it with sql() that the database could not return, an insert stored it as NULL, or an insert reported no row and may or may not have written it.', 'Written by'],
    not_in_db     => ['the row is not in the database.'],
    rolled_back   => ['it was read or written in a transaction that rolled back.'],
    txn           => ['it was read before the open transaction began, and rows from before a transaction are not canonical in it.'],
    not_cached    => ['the row cache holds no copy of it (another copy took its place and is gone now, it was read around the cache or before a reconnect or a fork, its transaction rolled back, or the cache was cleared).', 'Last cache clear:'],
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

=pod

=head2 REQUIRED METHODS


=over 4

=item $bool = $lookup->caches

=item $bool = $class->caches

Returns true if C<lookup()> can find rows by primary key. You can call it on the class.

    my $caches = $lookup->caches;    # 1

B<NOTES:>

=over 4

=item 1.

If C<caches()> returns false, C<lookup()> and C<lookup_value()> must return undef. Reads then always query the database, whatever their C<cache> option, and the ORM croaks if C<retain_cache> is true.

=back

=item $debug = $lookup->debug

Returns the L<DBIx::QuickORM::Debug> object of the ORM, or undef when the ORM has no debug object.

=item $row_data = $lookup->ingest($table, \%row_data)

Takes a row read from the database. Returns the row data to use for it. That is
either the given hash, or the canonical hash already held by the lookup table.

B<Arguments:>

=over 4

=item 1.

$table - Required: The table name.

=item 2.

\%row_data - Required: The row as read.

=back

    my $data = $lookup->ingest(users => {id => 1, name => 'Ann'});

=item \@row_data = $lookup->ingest_many($table, \@rows)

Takes rows read from the database and returns the row data to use for each, in the same order. It may return the given arrayref.

B<Arguments:>

=over 4

=item 1.

$table - Required: The table name.

=item 2.

\@rows - Required: The rows as read.

=back

    my $rows = $lookup->ingest_many(
        users => [
            {id => 1, name => 'Ann'},
            {id => 2, name => 'Bo'},
        ],
    );

=item $row_data = $lookup->store($table, \%row_data)

Takes a row just inserted into the database. Returns the row data to use.

B<Arguments:>

=over 4

=item 1.

$table - Required: The table name.

=item 2.

\%row_data - Required: The row as written.

=back

    my $cy = $lookup->store(users => {id => 3, name => 'Cy'});

=item $row_data = $lookup->update_entry($table, \%old_pk, \%old_data, \%row_data)

Called after a row is updated with new row data, possibly under a new
primary key. Returns the row data to use.

B<Arguments:>

=over 4

=item 1.

$table - Required: The table name.

=item 2.

\%old_pk - Required: The primary key before the update.

=item 3.

\%old_data - Required: The row data before the update.

=item 4.

\%row_data - Required: The row data after the update.

=back

    my $new = $lookup->update_entry(
        users => {id => 3},
        $cy,
        {
            id   => 4,
            name => 'Cy',
        },
    );

=item $row_data = $lookup->lookup($table, \%pk)

Returns the canonical row data for the key, or undef if the lookup table does not hold that row.

B<Arguments:>

=over 4

=item 1.

$table - Required: The table name.

=item 2.

\%pk - Required: The primary key.

=back

    my $held = $lookup->lookup(users => {id => 4});    # $new

=item $lookup->gone($table, \%pk)

Tells the lookup table that the database no longer has the row.

B<Arguments:>

=over 4

=item 1.

$table - Required: The table name.

=item 2.

\%pk - Required: The primary key.

=back

    $lookup->gone(users => {id => 4});

=item $lookup->forget

=item $lookup->forget($table)

=item $lookup->forget($table, \%pk)

Drops every row, one table's rows, or one row. Inside a transaction, it also
drops the rows read before the transaction began.

B<Arguments:>

=over 4

=item 1.

$table - Optional: The table name.

=item 2.

\%pk - Optional: The primary key.

=back

    # what clear_cache() on the ORM calls
    $orm->clear_cache(users => $id);    # $lookup->forget(users => {id => $id})
    $orm->clear_cache('users');         # $lookup->forget('users')
    $orm->clear_cache;                  # $lookup->forget

=item $lookup->clear

=item $lookup->clear($table)

=item $lookup->clear($table, \%pk)

Drops everything, a table, or one row from the top level only. The top level
is the innermost transaction level, or the outside level when no transaction is
open.

B<Arguments:>

=over 4

=item 1.

$table - Optional: The table name.

=item 2.

\%pk - Optional: The primary key.

=back

    $lookup->clear('users');

=item $lookup->remove_table($table)

Tells the lookup table that the table no longer exists, because a temporary
table or view ended. The lookup table must drop everything it holds for that
table, at every level.

B<Arguments:>

=over 4

=item 1.

$table - Required: The table name.

=back

    my $temp = $orm->temp_view($orm->handle('posts'));
    $temp->drop;    # calls $lookup->remove_table($temp->name)

=item $bool = $lookup->is_canon($table, \%row_data)

Returns true if writes may use the row data.

B<Arguments:>

=over 4

=item 1.

$table - Required: The table name.

=item 2.

\%row_data - Required: The row hash.

=back

    my $ok = $lookup->is_canon(users => $ann->row_data);    # 1

=item $status = $lookup->canon_status($table, \%row_data)

Returns undef while the row data is canonical. Otherwise it returns
C<< {cause => $cause, ...} >>.

B<Arguments:>

=over 4

=item 1.

$table - Required: The table name.

=item 2.

\%row_data - Required: The row hash.

=back

    my $status = $lookup->canon_status(users => $ann->row_data);    # undef

B<NOTES:>

=over 4

=item 1.

L<DBIx::QuickORM/canon_status> lists the causes that ship.

=back

=item $lookup->begin_root

=item $lookup->push_level

Called when a root transaction or a savepoint begins.

    my $txn = $orm->txn;    # begin_root
    my $sp  = $orm->txn;    # push_level

B<NOTES:>

=over 4

=item 1.

The connection calls it after the C<BEGIN> or C<SAVEPOINT>, before C<txns()> on the connection lists the new transaction.

=back

=item $lookup->commit_level

=item $lookup->rollback_level

Called when the innermost transaction commits or rolls back.

    $sp->commit;            # commit_level
    $txn->rollback;         # rollback_level

B<NOTES:>

=over 4

=item 1.

The connection calls it after the database commits or rolls back, once the transaction has left C<txns()>.

=back

=item $lookup->clear_txn_levels

Called when a transaction's outcome is unknown. Every level above the outside
level must then be empty.

    my $txn = $orm->txn;
    $orm->insert(users => {name => 'Ann'});
    $lookup->clear_txn_levels;    # nothing cached inside $txn stays

=back

=cut

requires qw{
    caches debug
    ingest ingest_many store update_entry lookup gone forget clear remove_table
    is_canon canon_status
    begin_root push_level commit_level rollback_level clear_txn_levels
};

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
