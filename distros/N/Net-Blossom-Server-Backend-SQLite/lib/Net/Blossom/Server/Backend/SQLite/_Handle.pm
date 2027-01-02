package Net::Blossom::Server::Backend::SQLite::_Handle;

use strictures 2;

use Carp qw(croak);
use Exporter qw(import);
use Scalar::Util qw(blessed);

our @EXPORT_OK = qw(_validate_dbh _require_idle _require_transaction);

sub _validate_dbh {
    my ($dbh) = @_;
    croak "dbh must be a DBI database handle"
        unless blessed($dbh) && $dbh->can('do') && $dbh->can('selectrow_array');
    my $driver = eval { $dbh->{Driver}{Name} };
    croak "dbh must be a SQLite DBI handle"
        unless defined $driver && $driver eq 'SQLite';
    _require_idle($dbh);
    $dbh->{RaiseError} = 1;
    $dbh->{PrintError} = 0;
    return $dbh;
}

sub _require_safe_writes {
    my ($dbh) = @_;
    # HandleSetErr can suppress errors before RaiseError sees them.
    croak "SQLite dbh must not have a HandleSetErr callback" if $dbh->{HandleSetErr};

    # With count_changes ON, DML returns a result set and DBI may report
    # zero affected rows even when we inserted a blob or updated an owner.
    my $count_changes = $dbh->selectrow_array('PRAGMA count_changes');
    croak "SQLite PRAGMA count_changes must be OFF"
        unless defined $count_changes && $count_changes eq '0';
    return;
}

sub _require_idle {
    my ($dbh, $reason) = @_;
    croak "dbh must be an active DBI handle" unless $dbh->{Active};
    croak($reason || "dbh must have AutoCommit enabled") unless $dbh->{AutoCommit};
    croak "dbh has an active SQLite transaction" unless $dbh->sqlite_get_autocommit;
    _require_safe_writes($dbh);
    return;
}

sub _require_transaction {
    my ($dbh, $operation) = @_;
    croak "$operation requires an active transaction"
        unless $dbh->{private_net_blossom_transaction} && !$dbh->{AutoCommit};
    _require_safe_writes($dbh);
    return;
}

1;
