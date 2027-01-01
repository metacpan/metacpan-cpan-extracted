package DBIx::QuickORM::Role::Dialect::DriverTransactions;
use strict;
use warnings;

our $VERSION = '0.000042';

use Role::Tiny;
use Object::HashBase qw/+session_level +session_baseline/;

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Role::Dialect::DriverTransactions - The role composed by dialects whose transactions open and end through the driver.

=head1 DESCRIPTION

A dialect composes this role when the database has no C<BEGIN> statement that
works while the handle commits each statement. Its root transactions open and
end through the driver instead. The Oracle, SQL Server, Firebird, Exasol, and
Generic dialects compose it.

=head1 SYNOPSIS

=for highlighter language=perl

    package My::Dialect;
    use parent 'DBIx::QuickORM::Dialect';
    use Role::Tiny::With qw/with/;
    with 'DBIx::QuickORM::Role::Dialect::DriverTransactions';

=head1 ATTRIBUTES AND METHODS

=over 4

=item $dialect->begin_root($conn, $level)

=item $dialect->commit_root($conn)

=item $dialect->rollback_root($conn)

These replace the versions in L<DBIx::QuickORM::Dialect>, which describes what
each must do:

=over 4

=item * C<begin_root()> - Calls C<guard_statement()> on the Connection. If C<$level> is given and is not the session's isolation level, it sets that level. It then turns C<AutoCommit> off on the handle.

=item * C<commit_root()> - Calls C<commit()> on the handle, then turns C<AutoCommit> on again.

=item * C<rollback_root()> - Calls C<rollback()> on the handle, then turns C<AutoCommit> on again. If C<rollback()> fails, it calls C<lose_session()> on the Connection and dies with the error. C<lose_session()> closes the handle, which ends a transaction that may still be open on the server.

=back

B<NOTES:>

=over 4

=item 1.

C<begin_root()> sets the level with C<set_session_level()>, before the driver opens the transaction. The level then lasts for the session. SQL Server and Firebird work this way. C<begin_root()> calls C<set_session_level()> only when C<$level> is given and differs from the session's level.

=item 2.

On Oracle, the level must be set inside the transaction. A dialect for such a database overrides C<begin_root()>. If the override turns C<AutoCommit> off and then sends SQL that fails, it must roll back through the driver. If the rollback fails too, it must call C<lose_session()>.

=back

=item $dialect->init_session_level($level)

Records C<$level> as the session's level and as its baseline, which is the
level that the session has between transactions. If C<$level> is undef, it
records the level from C<session_isolation_level()>. Returns nothing. The
Connection calls it after C<init_session()>.

On SQL Server and Firebird, a level lasts for the session. After a transaction
at another level, C<commit_root()> and C<rollback_root()> return the session
to the baseline.

B<Arguments:>

=over 4

=item 1.

$level - Optional: The session's current level, in upper case.

=back

=back

=head2 REQUIRED METHODS

A dialect must define C<set_session_level()> if C<supports_isolation()> is
true and it does not override C<begin_root()>. The role calls it only when the
session's level must change.

=over 4

=item $dialect->set_session_level($conn, $level)

Sets the session's isolation level to C<$level> before a root transaction
opens. Returns nothing. Croaks if the level cannot be set. The role then
treats the session's level as unknown, so the next transaction with a level
sets it again. Send the statement through C<< $conn->dbh >>. The role also
calls this method after a transaction in which a statement failed, when
C<< $conn->do() >> still refuses every statement.

B<Arguments:>

=over 4

=item 1.

$conn - Required: The L<DBIx::QuickORM::Connection>.

=item 2.

$level - Required: An upper-case level that C<check_isolation()> accepts.

=back

=back

=head2 METHODS YOU CAN OVERRIDE

=over 4

=item $bool = $dialect->reset_session_level($conn, $level)

Returns the session to its baseline level, C<$level>, after a root transaction
at another level ends. By default it calls C<set_session_level()>. Returns
true on success. If it fails, it returns false, and warns if the connection
still works. The role then treats the session's level as unknown, and tries
again at the end of the next transaction. An override must not die, since the
transaction has already ended.

B<Arguments:>

=over 4

=item 1.

$conn - Required: The L<DBIx::QuickORM::Connection>.

=item 2.

$level - Required: The session's baseline level, in upper case.

=back

=back

=cut

sub begin_root {
    my $self = shift;
    my ($conn, $level) = @_;
    $conn->guard_statement('BEGIN');
    if (defined($level) && $level ne ($self->{+SESSION_LEVEL} // '')) {
        delete $self->{+SESSION_LEVEL};    # unknown if setting it fails
        $self->set_session_level($conn, $level);
        $self->{+SESSION_LEVEL} = $level;
    }
    $conn->dbh->{AutoCommit} = 0;
    return;
}

sub commit_root {
    my $self = shift;
    my ($conn) = @_;
    $conn->guard_statement('COMMIT');
    my $dbh = $conn->dbh;
    $dbh->commit;
    $dbh->{AutoCommit} = 1;
    $self->_leave_session_level($conn);
    return;
}

sub rollback_root {
    my $self = shift;
    my ($conn) = @_;
    $conn->guard_statement('ROLLBACK');
    my $dbh = $conn->dbh;
    unless (eval { $dbh->rollback; 1 }) {
        my $err = $@;
        $conn->lose_session;
        die $err;
    }
    $dbh->{AutoCommit} = 1;
    $self->_leave_session_level($conn);
    return;
}

# SQL Server and Firebird keep the isolation level for the session, not for one transaction. The Connection sets the
# tracked level and the baseline once init_session() succeeds. The level of the session changes only when it must,
# through set_session_level() and reset_session_level() on the dialect.
sub init_session_level {
    my $self = shift;
    my ($level) = @_;
    $self->{+SESSION_LEVEL} = $self->{+SESSION_BASELINE} = $level // $self->session_isolation_level;
    return;
}

# The transaction has ended, so a failure only warns, and only while the connection still works.
sub reset_session_level {
    my $self = shift;
    my ($conn, $level) = @_;
    return 1 if eval { $self->set_session_level($conn, $level); 1 };
    my $err = $@;
    warn "Could not return the session to its baseline isolation level after the transaction ended: $err" if $conn->dbh->ping;
    return 0;
}

# The transaction has ended, so a failure to return to the baseline only warns, and leaves the session's level unknown.
# The end of the next transaction then tries again.
sub _leave_session_level {
    my $self     = shift;
    my ($conn)   = @_;
    my $baseline = $self->{+SESSION_BASELINE};
    return if !defined($baseline) || $baseline eq ($self->{+SESSION_LEVEL} // '');
    delete $self->{+SESSION_LEVEL};
    $self->{+SESSION_LEVEL} = $baseline if $self->reset_session_level($conn, $baseline);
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
