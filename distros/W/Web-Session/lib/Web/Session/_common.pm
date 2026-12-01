package Web::Session::_common;

use strict;
use AutoLoader 'AUTOLOAD';

our $VERSION = '1.2.0';

# Number of sessions read per query by _forEachSession(). Values outside
# 1..1_000_000 fall back to the default (a huge value would break LIMIT)
our $BatchSize = 1000;

# Seconds during which a connection used is taken as alive if its socket has
# nothing to read, see _lazyPing() (and _usable() in Store/Postgres.pm)
our $PING_AFTER = 30;
our %CALLBACKS  = ( ping => \&_lazyPing );

# Attributes of the handles used by class methods (searchOn(), ...), made fork
# safe. These handles are shared through DBI->connect_cached(): in a pre-fork
# server, if the parent called a class method before forking, every child
# would get the parent's handle, so its socket: concurrent use corrupts the
# protocol and a child exiting closes the parent's server connection.
# - private_ws_pid: connect_cached() uses the attributes as part of its cache
#   key, so each process gets (and caches) its own handle
# - AutoInactiveDestroy: a handle inherited from the parent is not closed on
#   the server when the child destroys it
# Threads (ithreads) share the pid, but each one has its own interpreter, so
# its own connect_cached() cache: a handle is never shared between threads.
# A store connected before a fork is handled by _forgetInheritedHandle() in
# Store/DBI.pm
# - Callbacks, HandleError: see _lazyPing()
sub _forkSafeAttr {
    my ( $class, $attr ) = @_;
    return {
        HandleError => \&_pingNext,
        %$attr,
        AutoInactiveDestroy => 1,
        private_ws_pid      => $$,
        Callbacks           => \%CALLBACKS,
    };
}

# connect_cached() pings a cached handle each time it returns it: a round trip
# at each tie, as long as the query itself. A handle returned less than
# $PING_AFTER seconds ago whose socket has nothing to read is alive: a
# connection closed by the server (restart, wait_timeout, KILL) has an end of
# file or a reset to read. An older handle (a NAT or a load balancer may have
# dropped the connection without a word) and a driver without socket (SQLite)
# are pinged. Callbacks of DBI: when the callback undefines $_, ping() is not
# called and the callback returns its result. The hash is the same for every
# handle, as connect_cached() keys its cache with the attributes.
# A connection lost without a word (NAT, firewall, frozen server) keeps a
# quiet socket: the query fails. The HandleError of the handle (inherited by
# its statement handles) then makes the next reuse ping it, so that
# connect_cached() replaces it at once
sub _lazyPing {
    my ($dbh) = @_;
    my $last = $dbh->{private_ws_seen};
    my $now  = time;
    $dbh->{private_ws_seen} = $now;
    return
      unless ( defined $last
        and $now - $last < $PING_AFTER
        and _quietSocket($dbh) );
    undef $_;
    return 1;
}

# HandleError, see _lazyPing(). Returns false: RaiseError still applies
sub _pingNext {
    my ( undef, $h ) = @_;
    my $dbh = ( $h->{Type} // '' ) eq 'st' ? $h->{Database} : $h;
    $dbh->{private_ws_seen} = undef if ($dbh);
    return 0;
}

# Options added to the DataSource of a PostgreSQL connection that doesn't set
# them (see "TIMEOUTS" in Web::Session): without them, a request waits for the
# TCP timeout of the system (about 15 minutes) when the server stops
# answering, a network failure or a frozen primary for example. The mocked
# tests that compare DataSources empty this hash
our %PG_TIMEOUTS = ( connect_timeout => 5, tcp_user_timeout => 10_000 );

sub _pgDataSource {
    my ($dsn) = @_;
    return $dsn unless ( defined $dsn and $dsn =~ /^dbi:Pg:/i );
    foreach my $k ( sort keys %PG_TIMEOUTS ) {
        next if ( $dsn =~ /[:;\s]\Q$k\E\s*=/i );
        next if ( $k eq 'tcp_user_timeout' and !_tcpUserTimeout() );
        $dsn .= ( $dsn =~ /[:;]\z/ ? '' : ';' ) . "$k=$PG_TIMEOUTS{$k}";
    }
    return $dsn;
}

# Whether libpq knows tcp_user_timeout (libpq >= 12): it rejects an option it
# doesn't know, before connecting. Checked once, on a socket path that
# doesn't exist: no network involved
my $tcpUserTimeout;

sub _tcpUserTimeout {
    return $tcpUserTimeout if ( defined $tcpUserTimeout );
    require DBI;
    local $@;
    eval {
        DBI->connect( 'dbi:Pg:host=/nonexistent;tcp_user_timeout=1',
            '', '', { PrintError => 0, RaiseError => 0 } );
    };
    return $tcpUserTimeout =
      ( ( $DBI::errstr // '' ) =~ /tcp_user_timeout/ ) ? 0 : 1;
}

# Socket of a connection to a database server, per driver
my %SOCKET = (
    Pg      => 'pg_socket',
    mysql   => 'mysql_sockfd',
    MariaDB => 'mariadb_sockfd',
);

# Whether $dbh is active and its socket has nothing to read (no end of file,
# reset or unexpected data), without a round trip. False for a driver without
# socket
sub _quietSocket {
    my ($dbh) = @_;
    return 0 unless ( $dbh->{Active} );
    my $attr = $SOCKET{ $dbh->{Driver}->{Name} } or return 0;
    my $fd = eval { $dbh->{$attr} };
    return 0 unless ( defined $fd and $fd >= 0 );
    my $rin = '';
    vec( $rin, $fd, 1 ) = 1;

    # The descriptor number only: no Perl handle opened, none closed
    my $ready = select( my $rout = $rin, undef, undef, 0 );
    return ( defined $ready and $ready == 0 ) ? 1 : 0;
}

sub _tabInTab {
    my ( $class, $t1, $t2 ) = @_;

    # if no fields are required, return 0
    return 0 unless ( @$t1 and @$t2 );
    foreach my $f (@$t1) {
        unless ( grep { $_ eq $f } @$t2 ) {
            return 0;
        }
    }
    return 1;
}

sub _fieldIsIndexed {
    my ( $class, $args, $field ) = @_;
    my $index =
      ref( $args->{Index} ) ? $args->{Index} : [ split /\s+/, $args->{Index} ];
    return ( grep { $_ eq $field } @$index );
}

# Check the structure of a deleteIfLowerThan() rule
sub _checkRule {
    my ( $class, $rule ) = @_;
    unless ( ref($rule) eq 'HASH' ) {
        print STDERR "deleteIfLowerThan: rule must be a hash reference\n";
        return 0;
    }
    foreach my $type (qw(or and not)) {
        next unless defined $rule->{$type};
        unless ( ref( $rule->{$type} ) eq 'HASH' ) {
            print STDERR "deleteIfLowerThan: $type must be a hash reference\n";
            return 0;
        }
    }
    return 1;
}

# deleteIfLowerThan() thresholds are inserted into SQL queries, so they must
# be numbers
sub _checkThresholds {
    my ( $class, $rule ) = @_;
    return 1 unless ( ref($rule) eq 'HASH' );
    my $thresholds = $rule->{or} || $rule->{and};
    return 1 unless ( ref($thresholds) eq 'HASH' );
    foreach ( values %$thresholds ) {
        unless ( $class->_isNumber($_) ) {
            print STDERR "deleteIfLowerThan: threshold must be a number\n";
            return 0;
        }
    }
    return 1;
}

# Identifier (table or column name) inserted into an SQL query. It is quoted
# with the driver's quote_identifier() when the driver supports it the
# standard way. PostgreSQL folds unquoted names to lower case, so tables and
# columns created without quotes have lower case names: the name is
# lowercased before being quoted, which keeps the previous behaviour for
# names in mixed case (TableName => 'Sessions' still finds "sessions"). A
# "schema.table" name is quoted part by part, and a name that already
# contains quotes is left unchanged. Other drivers get the name as before:
# quoting could change its case or meaning there
sub _quoteIdentifier {
    my ( $class, $dbh, $name ) = @_;
    my $driver = $dbh->{Driver}->{Name};
    unless ( $driver =~ /^(?:Pg|mysql|MariaDB|SQLite)\z/ ) {
        $name =~ s/'/''/g;
        return $name;
    }
    return $name      if ( $name =~ /["`]/ );
    $name = lc($name) if ( $driver eq 'Pg' );
    return join '.', map { $dbh->quote_identifier($_) } split /\./, $name, -1;
}

# Column of an indexed field in SQL queries. Callers check Index with the
# field name, then insert the result of this method: backends that need
# another quoting override it
sub _quoteColumn {
    my ( $class, $dbh, $field ) = @_;
    return $class->_quoteIdentifier( $dbh, $field );
}

# Quoted table name, see _quoteIdentifier()
sub _tableName {
    my ( $class, $dbh, $args ) = @_;
    return $class->_quoteIdentifier( $dbh,
        $args->{TableName} || $Apache::Session::Store::DBI::TableName );
}

# Digits are bounded: MySQL rejects out-of-range literals
sub _isNumber {
    my ( $class, $value ) = @_;
    return ( defined($value)
          and $value =~ /^-?[0-9]{1,20}(?:\.[0-9]{1,20})?\z/ );
}

# The operator of a comparison is inserted into SQL queries
sub _checkOp {
    my ( $class, $op ) = @_;
    die "_buildCompareExpression: invalid operator '"
      . ( defined $op ? $op : 'undef' ) . "'\n"
      unless ( defined $op and ( $op eq '<' or $op eq '>' ) );
    return $op;
}

# searchLt() and searchGt() values are also inserted into SQL queries. Return
# the value without surrounding spaces (kept by the Lemonldap::NG CLI), or
# undef if it isn't a number
sub _checkSearchValue {
    my ( $class, $op, $value ) = @_;
    $value =~ s/^\s+|\s+\z//g if ( defined $value );
    unless ( $class->_isNumber($value) ) {
        print STDERR 'search'
          . ( $op eq '<' ? 'Lt' : 'Gt' )
          . ": value must be a number\n";
        return undef;
    }
    return $value;
}

# Run the SQL query $sub of searchLt() and searchGt(). The database may
# reject the comparison: a cast fails as soon as one session has a value that
# isn't an integer. The error is printed, then $scan compares the sessions in
# Perl, as the generic search of Lemonldap::NG does. {} if the scan fails
# too: these methods don't die (see "ERRORS" in Web::Session)
sub _searchQuery {
    my ( $class, $op, $sub, $scan ) = @_;
    my $name = 'search' . ( $op eq '<' ? 'Lt' : 'Gt' );
    my $res  = eval { $sub->() };
    return $res unless ($@);
    my $err = $@;
    chomp $err;
    print STDERR "$name: $err\n";
    return {} unless ($scan);
    print STDERR "$name: comparing all sessions in Perl instead\n";
    $res = eval { $scan->() };
    return $res unless ($@);
    $err = $@;
    chomp $err;
    print STDERR "$name: $err\n";
    return {};
}

# Perl test of searchLt() and searchGt(), for _searchByTest(). Sessions
# without the field are skipped, as by the SQL comparison
sub _compareTest {
    my ( $class, $op, $value ) = @_;
    return $op eq '<'
      ? sub { defined( $_[0] ) and $_[0] < $value }
      : sub { defined( $_[0] ) and $_[0] > $value };
}

# Perl version of searchLt() and searchGt(): read all sessions and keep those
# for which $test->( value of $selectField ) is true. As in SQL, a value that
# doesn't start with a number is 0: Perl would read "inf" or "nan" as
# Infinity and NaN
sub _searchByTest {
    my ( $class, $args, $selectField, $test, @fields ) = @_;
    my %res;
    $class->get_key_from_all_sessions(
        $args,
        sub {
            my ( $entry, $id ) = @_;
            my $v = $entry->{$selectField};
            $v = 0 if ( defined $v and $v !~ /^\s*-?[0-9]/ );
            return undef unless ( $test->($v) );
            if (@fields) {
                $res{$id}->{$_} = $entry->{$_} foreach (@fields);
            }
            else {
                $res{$id} = $entry;
            }
            undef;
        }
    );
    return \%res;
}

# Get the unserialize sub of a class (populate() may be inherited)
sub _unserializer {
    my ($class) = @_;
    my $p = $class->can('populate') or die "$class has no populate()\n";
    return $p->()->{unserialize};
}

# Batch size (LIMIT) used by _forEachSession() and by the batched purge of
# PgJSON: $BatchSize if it is an integer in 1..1_000_000, else 1000
sub _batchSize {
    my ($limit) = ( $BatchSize // '' ) =~ /^\s*([1-9][0-9]*)\s*\z/;
    return ( !$limit or $limit > 1_000_000 ) ? 1000 : $limit;
}

# Call $sub->( $id, $serialized ) for each session. If the driver supports
# LIMIT, sessions are read by batches to avoid loading the whole table in
# memory. No server-side cursor here: $sub may reuse the database handle.
sub _forEachSession {
    my ( $class, $dbh, $table_name, $sub ) = @_;
    my $limit = $class->_batchSize;
    my $sql   = "SELECT id,a_session FROM $table_name";
    unless ( $dbh->{Driver}->{Name} =~ /^(?:Pg|mysql|MariaDB|SQLite)\z/ ) {
        my $sth = $dbh->prepare_cached($sql);
        $sth->execute;
        while ( my @row = $sth->fetchrow_array ) {
            $sub->(@row);
        }
        return;
    }

    # Not a single snapshot: rows inserted during the iteration with an id
    # lower than the current position are not visited (harmless for purge
    # and sessions explorer)
    my ( $last, $rows );
    do {
        my $sth =
          $dbh->prepare_cached( $sql
              . ( defined($last) ? ' WHERE id > ?' : '' )
              . " ORDER BY id LIMIT $limit" );
        $sth->execute( defined($last) ? ($last) : () );
        $rows = $sth->fetchall_arrayref;
        $sub->(@$_) foreach (@$rows);
        $last = $rows->[-1]->[0] if (@$rows);
    } while ( @$rows >= $limit );
    return;
}

1;
__END__

sub searchOn {
    my ( $class, $args, $selectField, $value, @fields ) = splice @_;
    my %res = ();
    $class->get_key_from_all_sessions(
        $args,
        sub {
            my $entry = shift;
            my $id    = shift;
            return undef unless ( $entry->{$selectField} eq $value );
            if (@fields) {
                $res{$id}->{$_} = $entry->{$_} foreach (@fields);
            }
            else {
                $res{$id} = $entry;
            }
            undef;
        }
    );
    return \%res;
}

sub searchOnExpr {
    my ( $class, $args, $selectField, $value, @fields ) = splice @_;
    $value = quotemeta($value);
    $value =~ s/\\\*/\.\*/g;
    $value = qr/^$value$/;
    my %res = ();
    $class->get_key_from_all_sessions(
        $args,
        sub {
            my $entry = shift;
            my $id    = shift;
            return undef unless ( $entry->{$selectField} =~ $value );
            if (@fields) {
                $res{$id}->{$_} = $entry->{$_} foreach (@fields);
            }
            else {
                $res{$id} = $entry;
            }
            undef;
        }
    );
    return \%res;
}

1;

