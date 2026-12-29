package DBIx::QuickORM::Role::Dialect::DriverTransactions;
use strict;
use warnings;

our $VERSION = '0.000041';

use Role::Tiny;
use Object::HashBase qw/+session_level +session_baseline +root_level/;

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

These replace the versions in L<DBIx::QuickORM::Dialect>, which describes
what each must do. C<begin_root()> calls C<guard_statement()> on the
Connection, sets the session's isolation level when C<$level> differs from
it, and turns C<AutoCommit> off on the handle. The other two call
C<commit()> or C<rollback()> on the handle, then turn C<AutoCommit> on again.
If C<rollback()> fails, C<rollback_root()> calls C<lose_session()> on the
Connection, which ends a transaction that may still be open on the server,
and dies with the error.

B<NOTES:>

=over 4

=item 1.

C<begin_root()> sets the level through C<set_session_level()> on the dialect, before the driver opens the transaction, so the level lasts for the session, as on SQL Server and Firebird. It calls C<set_session_level()> only when C<supports_isolation()> is true and C<$level> differs from the session's level. A dialect whose level must be set inside the transaction, as on Oracle, overrides C<begin_root()>. An override that sends SQL after turning C<AutoCommit> off must roll back through the driver if that SQL fails, and call C<lose_session()> if the rollback fails too.

=back

=item $dialect->init_session_level($level)

Records the session's level and its baseline as C<$level>, or as the level
from C<session_isolation_level()> when C<$level> is undef. Returns nothing.
L<DBIx::QuickORM::Dialect> says when the Connection calls it. On SQL Server
and Firebird, where a level lasts for the session, C<commit_root()> and
C<rollback_root()> return the session to the baseline after a transaction at
another level.

B<Arguments:>

=over 4

=item 1.

$level - Optional: The session's current level, in upper case.

=back

=back

=head2 REQUIRED METHODS

A dialect where C<supports_isolation()> is true defines this, unless it
overrides C<begin_root()> as Oracle does. The role calls it only when the
session's level must change.

=over 4

=item $dialect->set_session_level($conn, $level)

Sets the session's isolation level to C<$level> before a root transaction
opens. Returns nothing. Croaks if the level cannot be set, which leaves the
session's level unknown, so the next transaction with a level sets it again.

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

Puts the session back at its baseline level, C<$level>, after a root
transaction at another level ends. By default it calls C<set_session_level()>.
Returns true on success. On failure it returns false, which leaves the
session's level unknown, and warns if the connection still works. An override
must not die, since the transaction has already ended.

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
    $self->_enter_session_level($conn, $level) if $self->supports_isolation;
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

# SQL Server and Firebird keep a level for the session rather than for one transaction. The Connection seeds the
# tracked level and the baseline once init_session() succeeds, begin_root() calls _enter_session_level(), and these call
# set_session_level() and reset_session_level() on the dialect only when the session's level must change.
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

sub _enter_session_level {
    my $self = shift;
    my ($conn, $level) = @_;
    if (defined($level) && $level ne ($self->{+SESSION_LEVEL} // '')) {
        delete $self->{+SESSION_LEVEL};    # unknown if setting it fails
        $self->set_session_level($conn, $level);
        $self->{+SESSION_LEVEL} = $level;
    }
    $self->{+ROOT_LEVEL} = $level;
    return;
}

# The transaction has ended, so a failure to return to the baseline only warns, and leaves the session's level unknown.
sub _leave_session_level {
    my $self     = shift;
    my ($conn)   = @_;
    my $level    = delete $self->{+ROOT_LEVEL};
    my $baseline = $self->{+SESSION_BASELINE};
    return unless defined($level) && defined($baseline) && $level ne $baseline;

    if ($self->reset_session_level($conn, $baseline)) { $self->{+SESSION_LEVEL} = $baseline }
    else                                              { delete $self->{+SESSION_LEVEL} }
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
