package Net::Blossom::Server::Backend::Postgres::_Handle;

use strictures 2;

use Carp qw(croak);
use Exporter qw(import);
use Scalar::Util qw(blessed);

our @EXPORT_OK = qw(
    _validate_dbh _require_idle _require_transaction _require_placeholders
);

sub _validate_dbh {
    my ($dbh) = @_;
    croak "dbh must be a DBI database handle"
        unless blessed($dbh) && $dbh->can('do') && $dbh->can('selectrow_array');
    my $driver = eval { $dbh->{Driver}{Name} };
    croak "dbh must be a Postgres DBI handle" unless defined $driver && $driver eq 'Pg';
    _require_idle($dbh);
    $dbh->{RaiseError} = 1;
    $dbh->{PrintError} = 0;
    $dbh->{pg_enable_utf8} = 0;
    return $dbh;
}

sub _require_placeholders {
    my ($dbh) = @_;
    croak "Postgres dbh requires pg_placeholder_dollaronly disabled"
        if $dbh->{pg_placeholder_dollaronly};
    return;
}

sub _require_idle {
    my ($dbh, $reason) = @_;
    croak "dbh must be an active DBI handle" unless $dbh->{Active};
    croak($reason || "dbh must have AutoCommit enabled") unless $dbh->{AutoCommit};
    # Only status 1 is idle. SQL BEGIN can leave DBI AutoCommit enabled.
    croak "dbh must be an idle PostgreSQL connection" unless $dbh->pg_ping == 1;
    _require_placeholders($dbh);
    return;
}

sub _require_transaction {
    my ($dbh, $operation) = @_;
    croak "$operation requires an active transaction"
        unless $dbh->{private_net_blossom_transaction} && !$dbh->{AutoCommit};
    _require_placeholders($dbh);
    return;
}

1;
