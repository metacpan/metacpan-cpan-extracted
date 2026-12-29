package DBIx::QuickORM::Txn;
use strict;
use warnings;

our $VERSION = '0.000041';

use Object::HashBase qw{
    <connection
    <name
    <depth
    <caller
    <failed
    +closed
};

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Txn - A transaction or savepoint.

=head1 DESCRIPTION

This object represents a transaction, or a savepoint used as a nested
transaction. Use it to commit or roll back, and to check the transaction's
state.

=head1 SYNOPSIS

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=for highlighter language=perl

    my $txn = $orm->txn;
    $orm->insert(users => {name => 'Carol'});
    $txn->commit;

    $orm->txn(sub {
        my $txn = shift;
        $orm->insert(users => {name => 'Temp'});
        $txn->rollback;
    });

B<NOTES:>

=over 4

=item 1.

If a transaction goes out of scope before you commit or roll it back, it rolls back with a warning.

=back

For more details see L<DBIx::QuickORM::Manual::Transactions>.

=head1 ATTRIBUTES AND METHODS

=over 4

=item $conn = $txn->connection

Returns the L<DBIx::QuickORM::Connection> the transaction runs on.

=item $name = $txn->name

Returns the name of the transaction as a string. For a savepoint, this is its name in SQL.

=item $depth = $txn->depth

Returns the nesting depth of the transaction. The outermost transaction has depth 1. A savepoint's depth is one greater than that of the transaction it was opened in.

=item $frame = $txn->caller

Returns the frame where the transaction was opened, as an arrayref of C<[$package, $file, $line]>.

=item $error = $txn->failed

Returns the error of a statement that failed inside the transaction, even one you caught, or undef if no statement failed.

If C<disconnect()> or C<reconnect()> on the ORM ended the transaction before any statement failed, it returns the reason, such as C<"its connection was closed by disconnect()">.

B<NOTES:>

=over 4

=item 1.

While the transaction is failed, every statement on the connection croaks, except a rollback.

=back

=item $txn->commit

Commits the transaction, or releases the savepoint. Returns 1.

    my $txn = $orm->txn;
    $orm->insert(posts => {user_id => $user->field('id'), title => 'Hello'});
    $txn->commit;

B<NOTES:>

=over 4

=item 1.

If the transaction has failed, it rolls back instead, then croaks.

=item 2.

If the database refuses the commit, it rolls back and rethrows the error.

=item 3.

It also croaks in these cases:

=over 4

=item * The transaction is finished.

=item * A transaction opened inside it is still open.

=item * An async query is pending.

=item * It is called in another process.

=back

=back

=item $txn->rollback

Rolls back the transaction or savepoint. Returns 1.

    my $outer = $orm->txn;
    $orm->insert(users => {name => 'Kept'});

    my $inner = $orm->txn;    # a savepoint
    $orm->insert(users => {name => 'Dropped'});
    $inner->rollback;

    $outer->commit;    # 'Kept' only

B<NOTES:>

=over 4

=item 1.

If a statement fails inside a savepoint, only the savepoint is marked failed. Rolling the savepoint back lets the outer transaction go on.

=item 2.

It croaks in these cases:

=over 4

=item * The transaction is finished.

=item * A transaction opened inside it is still open.

=item * An async query is pending.

=item * It is called in another process.

=back

=item 3.

If the connection is lost, rolling back croaks with the database error, and the transaction still ends.

=item 4.

C<disconnect()> and C<reconnect()> on the ORM end the transaction. After that, C<commit()> croaks and C<rollback()> does nothing.

=back

=back

=cut

# commit() and rollback() each set the Debug object's caller slot, which records who cleared the row cache of a
# transaction whose outcome is unknown (see the caller attribute of DBIx::QuickORM::Debug).
sub commit {
    my $self  = shift;
    my $debug = $self->{+CONNECTION}->debug;
    local $debug->{caller} = [(CORE::caller(0))[0 .. 3]] if $debug && !$debug->{caller};
    return $self->{+CONNECTION}->commit_txn($self);
}

sub rollback {
    my $self  = shift;
    my $debug = $self->{+CONNECTION}->debug;
    local $debug->{caller} = [(CORE::caller(0))[0 .. 3]] if $debug && !$debug->{caller};
    return $self->{+CONNECTION}->rollback_txn($self);
}

=pod

=over 4

=item $where = $txn->opened_at

Returns where the transaction was opened, as C<"FILE line N">.

    warn "Still open: " . $txn->opened_at;

=back

=cut

sub opened_at { "$_[0]->{+CALLER}->[1] line $_[0]->{+CALLER}->[2]" }

sub DESTROY {
    my $self = shift;

    # At program exit references to other objects may already be cleared. The database discards the transaction.
    return if ${^GLOBAL_PHASE} eq 'DESTRUCT';

    my $conn = $self->{+CONNECTION} or return;
    return unless $conn->pid == $$ && $conn->_is_open($self);

    my $where = $self->opened_at;
    local $@;
    my $ok = eval { $conn->_unwind($self); 1 };
    return warn "The transaction opened at $where went out of scope without commit() or rollback(), so it was rolled back\n" if $ok;

    # Nothing can close it once this object is gone, so it leaves the stack either way.
    my $err = $@;
    $conn->_abandon($self, $err);
    warn "The transaction opened at $where went out of scope without commit() or rollback(), and rolling it back failed: $err";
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
