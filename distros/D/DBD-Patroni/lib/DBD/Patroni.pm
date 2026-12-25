#  -*-cperl-*-
#
#  DBD::Patroni - DBI driver for PostgreSQL with Patroni cluster support
#
#  Copyright (c) 2025 Xavier Guimard
#
#  You may distribute under the terms of either the GNU General Public
#  License or the Artistic License, as specified in the Perl README file.

use strict;
use warnings;

package DBD::Patroni;

use DBI;
require DBD::Pg;

our $VERSION = '0.05';
our $drh     = undef;    # Driver handle
our $err     = 0;        # DBI error code
our $errstr  = '';       # DBI error string
our $state   = '';       # DBI state
our $rr_idx  = 0;        # Round-robin index for replica selection

# Minimum delay (seconds) between two attempts to leave degraded mode (see
# "FALLBACK HOST (DEGRADED MODE)" in the POD). 0 tries before every
# statement, a negative value disables the attempts.
# Set it before or after loading the driver (DBI loads it lazily).
our $DEGRADED_RETRY_INTERVAL //= 30;

# Error returned while a transaction killed by a connection loss has not
# been rolled back by the application.
our $TXN_ABORTED_MSG =
  'DBD::Patroni: transaction aborted by a connection loss, rollback required';

# DBI attributes controlling how errors are reported, and the counts of our
# own statement handles. They belong to our handle only (DBI applies or
# maintains them) and are never taken from, nor forwarded to, the DBD::Pg
# handles, which must keep reporting nothing.
our %OWN_ATTR = map { $_ => 1 }
  qw(RaiseError PrintError RaiseWarn HandleError HandleSetErr
  ShowErrorStatement Callbacks Profile Kids ActiveKids ChildHandles);

# Driver-level cluster discovery cache (opt-in via patroni_shared_cache).
# Keyed by normalized patroni_url string. Each entry:
#   { leader => \%member, replicas => \@members, expires_at => epoch }
our %_cluster_cache;

# Load submodules
require DBD::Patroni::dr;
require DBD::Patroni::db;
require DBD::Patroni::st;

# DBI driver method - required for DBI->connect("dbi:Patroni:...")
sub driver {
    return $drh if $drh;
    my ( $class, $attr ) = @_;

    $class .= "::dr";

    $drh = DBI::_new_drh(
        $class,
        {
            Name        => 'Patroni',
            Version     => $VERSION,
            Err         => \$DBD::Patroni::err,
            Errstr      => \$DBD::Patroni::errstr,
            State       => \$DBD::Patroni::state,
            Attribution => 'DBD::Patroni by Xavier Guimard',
        }
    );
    return $drh;
}

# Discover Patroni cluster via REST API
sub _discover_cluster {
    my ( $urls, $timeout, $ssl_opts ) = @_;
    $timeout  //= 3;
    $ssl_opts //= {};

    require LWP::UserAgent;
    require JSON;

    my %ua_opts = (
        timeout   => $timeout,
        env_proxy => 1,
    );

    # Configure SSL options for Patroni API calls
    if ( defined $ssl_opts->{verify} ) {
        if ( $ssl_opts->{verify} ) {
            # Enable full SSL verification (hostname + certificate chain)
            $ua_opts{ssl_opts} = {
                verify_hostname => 1,
                SSL_verify_mode => 1,    # IO::Socket::SSL::SSL_VERIFY_PEER
            };
        }
        else {
            # Disable SSL verification (no hostname check, no cert verification)
            $ua_opts{ssl_opts} = {
                verify_hostname => 0,
                SSL_verify_mode => 0,    # IO::Socket::SSL::SSL_VERIFY_NONE
            };
        }
    }

    # Add CA file if specified
    if ( $ssl_opts->{ca_file} ) {
        $ua_opts{ssl_opts}{SSL_ca_file} = $ssl_opts->{ca_file};
    }

    # Add client certificate and key for mTLS (must be provided together)
    if ( $ssl_opts->{cert_file} || $ssl_opts->{key_file} ) {
        if ( !$ssl_opts->{cert_file} || !$ssl_opts->{key_file} ) {
            die "patroni_ssl_cert_file and patroni_ssl_key_file must be provided together\n";
        }
        $ua_opts{ssl_opts}{SSL_cert_file} = $ssl_opts->{cert_file};
        $ua_opts{ssl_opts}{SSL_key_file}  = $ssl_opts->{key_file};
    }

    my $ua = LWP::UserAgent->new(%ua_opts);

    for my $url ( split /[,\s]+/, $urls ) {
        next unless $url;
        my $resp = $ua->get($url);
        next unless $resp->is_success;

        my $data = eval { JSON::decode_json( $resp->decoded_content ) };
        next if $@ or !$data->{members} or ref( $data->{members} ) ne 'ARRAY';

        my ($leader) = grep { $_->{role} eq 'leader' } @{ $data->{members} };
        my @replicas = grep { $_->{role} ne 'leader' } @{ $data->{members} };

        return ( $leader, @replicas ) if $leader;
    }
    return;
}

# Select a replica based on load balancing mode
sub _select_replica {
    my ( $replicas, $mode ) = @_;
    return undef unless $replicas && @$replicas;

    $mode //= 'round_robin';

    if ( $mode eq 'random' ) {
        return $replicas->[ int( rand(@$replicas) ) ];
    }
    elsif ( $mode eq 'leader_only' ) {
        return undef;
    }
    else {    # round_robin
        return $replicas->[ $rr_idx++ % @$replicas ];
    }
}

# Parse and extract Patroni parameters from DSN
sub _parse_dsn {
    my ($dsn) = @_;
    my %params;
    my @remaining;

    for my $part ( split /;/, $dsn ) {
        if ( $part =~ /^(patroni_(?:url|lb|timeout|ssl_verify|ssl_ca_file|ssl_cert_file|ssl_key_file|shared_cache|cache_ttl))=(.*)$/i ) {
            $params{ lc($1) } = $2;
        }
        else {
            push @remaining, $part;
        }
    }

    return ( join( ';', @remaining ), \%params );
}

# Build a normalized cache key from a patroni_url string (order-insensitive).
sub _cache_key {
    my ($urls) = @_;
    return '' unless defined $urls;
    return join( ',', sort grep { length } split /[,\s]+/, $urls );
}

# Return the shared cache entry for $urls if it exists and has not expired.
sub _cache_lookup {
    my ($urls) = @_;
    my $entry = $_cluster_cache{ _cache_key($urls) };
    return ( $entry && $entry->{expires_at} > time ) ? $entry : undef;
}

# Discover cluster, optionally using the driver-level cache.
# Returns (leader, @replicas) just like _discover_cluster. When the cache is
# used, the members are shallow copies: handles never share (nor alter) the
# hashes stored in the cache.
sub _discover_cluster_cached {
    my ( $urls, $timeout, $ssl_opts, $use_cache, $ttl ) = @_;

    return _discover_cluster( $urls, $timeout, $ssl_opts ) unless $use_cache;

    if ( my $entry = _cache_lookup($urls) ) {
        return map { +{%$_} } $entry->{leader}, @{ $entry->{replicas} };
    }

    my ( $leader, @replicas ) = _discover_cluster( $urls, $timeout, $ssl_opts );
    return unless $leader;

    $_cluster_cache{ _cache_key($urls) } = {
        leader     => {%$leader},
        replicas   => [ map { +{%$_} } @replicas ],
        expires_at => time + ( $ttl // 30 ),
    };
    return ( $leader, @replicas );
}

# Drop a cached cluster entry (used after a connection failure).
sub _invalidate_cluster_cache {
    my ($urls) = @_;
    delete $_cluster_cache{ _cache_key($urls) };
    return;
}

# Extract user-supplied host/port from a DSN, before _build_dsn rewrites it.
# hostaddr= is used when host= is absent (a numeric address is a valid
# host= value for libpq). Returns ($host, $port) — either or both may be
# undef.
sub _extract_host_port {
    my ($dsn) = @_;
    return ( undef, undef ) unless defined $dsn;
    my ($host) = $dsn =~ /(?:^|;)\s*host\s*=\s*([^;]+)/i;
    ($host) = $dsn =~ /(?:^|;)\s*hostaddr\s*=\s*([^;]+)/i
      unless defined $host && length $host;
    my ($port) = $dsn =~ /(?:^|;)\s*port\s*=\s*([^;]+)/i;
    return ( $host, $port );
}

# Build DSN with host/port, cleaning up any existing host/port params
sub _build_dsn {
    my ( $dsn, $host, $port ) = @_;

    # Remove existing host/hostaddr/port parameters. Only whole keys are
    # removed (e.g. "sslhost=" or a value containing "port=" are kept), and
    # hostaddr must go too: libpq gives it precedence over host.
    $dsn =~ s/(?:^|;)\s*(?:host|hostaddr|port)\s*=[^;]*//gi;

    # Clean up multiple semicolons and leading/trailing semicolons
    $dsn =~ s/;+/;/g;
    $dsn =~ s/^;|;$//g;

    # Append new host/port
    return join( ';', grep { length } $dsn, "host=$host", "port=$port" );
}

# Single entry point for every DBD::Pg connection (leader, replica and
# fallback host). The inner handles never raise nor print errors: the
# DBD::Patroni handle reports them. Tests replace this function.
sub _pg_connect {
    my ( $dsn, $user, $pass, $attr ) = @_;
    my %attr = %{ $attr || {} };

    # Error handling attributes only apply to the DBD::Patroni handle, and
    # so do method callbacks; the "connected" callback is run for every
    # PostgreSQL connection (leader, replica, fallback, reconnections)
    delete @attr{ keys %OWN_ATTR };
    my $callbacks = $attr && $attr->{Callbacks};
    $attr{Callbacks} = { connected => $callbacks->{connected} }
      if ref $callbacks eq 'HASH' && $callbacks->{connected};
    return DBI->connect( "dbi:Pg:$dsn", $user, $pass,
        { %attr, RaiseError => 0, PrintError => 0 } );
}

# Fallback connection used when Patroni cluster discovery fails.
# Connects directly to the DSN-supplied host, detects its role via
# pg_is_in_recovery(), and returns ($dbh, $role) — or () on failure.
# Emits a warn() so the application notices the degraded state.
sub _connect_fallback {
    my ( $dsn, $host, $port, $user, $pass, $attr, $patroni_url ) = @_;
    return unless $host;

    my $fb_dsn = _build_dsn( $dsn, $host, $port // 5432 );
    my $dbh    = _pg_connect( $fb_dsn, $user, $pass, $attr );
    return unless $dbh;

    my $role = 'unknown';
    eval {
        my ($in_recovery) = $dbh->selectrow_array('SELECT pg_is_in_recovery()');
        $role = $in_recovery ? 'replica' : 'leader'
          if defined $in_recovery && !$dbh->err;

        # Do not leave the probe's transaction open with AutoCommit off
        $dbh->rollback unless $dbh->{AutoCommit};
    };

    warn sprintf(
        "DBD::Patroni: cluster discovery failed for %s, falling back to DSN host %s as %s (degraded mode)\n",
        $patroni_url // '?',
        $host, $role
    );
    return ( $dbh, $role );
}

# Discover the cluster and open the leader (and replica) connections.
# Single implementation used by connect(), by the rediscovery after a
# connection error and by the attempts to leave degraded mode.
#
#   $config: the patroni_config hash built by DBD::Patroni::dr::connect
#   %opt:    allow_fallback => 1 to connect to the DSN host= (degraded
#            mode) when the Patroni REST API cannot be reached
#
# Returns { leader_dbh, replica_dbh, degraded, degraded_role } on success,
# or (undef, $error_message) on failure.
sub _connect_cluster {
    my ( $config, %opt ) = @_;
    my $url = $config->{patroni_url};
    my ( $error, $discovery_failed );

  DISCOVERY:
    for my $attempt ( 0 .. 1 ) {

        # Remember whether the topology comes from the shared cache: a
        # cached leader may be stale, in which case one fresh discovery is
        # worth trying before giving up.
        my $from_cache =
          ( $config->{patroni_shared_cache} && _cache_lookup($url) ) ? 1 : 0;

        my ( $leader, @replicas );
        unless (
            eval {
                ( $leader, @replicas ) = _discover_cluster_cached(
                    $url,
                    $config->{patroni_timeout},
                    $config->{patroni_ssl_opts},
                    $config->{patroni_shared_cache},
                    $config->{patroni_cache_ttl},
                );
                1;
            }
          )
        {
            chomp( my $e = $@ );
            $error            = "Cannot discover cluster from: $url ($e)";
            $discovery_failed = 1;
            last DISCOVERY;
        }
        unless ($leader) {
            $error            = "Cannot discover cluster from: $url";
            $discovery_failed = 1;
            last DISCOVERY;
        }

        # Connect to leader via DBD::Pg
        my $leader_dbh = _pg_connect(
            _build_dsn( $config->{dsn}, $leader->{host}, $leader->{port} ),
            $config->{user}, $config->{pass}, $config->{attr} );
        unless ($leader_dbh) {
            $error =
              "Cannot connect to leader $leader->{host}:$leader->{port}: "
              . ( $DBI::errstr // 'unknown error' );

            # Do not let other handles reuse a leader we cannot reach
            if ( $config->{patroni_shared_cache} ) {
                _invalidate_cluster_cache($url);
                next DISCOVERY if $from_cache && $attempt == 0;
            }
            last DISCOVERY;
        }

        # Connect to replica (if available and not leader_only mode)
        my $replica_dbh;
        if ( @replicas && $config->{patroni_lb} ne 'leader_only' ) {
            my $replica = _select_replica( \@replicas, $config->{patroni_lb} );
            if ($replica) {
                $replica_dbh = _pg_connect(
                    _build_dsn(
                        $config->{dsn}, $replica->{host}, $replica->{port}
                    ),
                    $config->{user},
                    $config->{pass},
                    $config->{attr}
                );
            }
        }

        return {
            leader_dbh  => $leader_dbh,
            replica_dbh => $replica_dbh // $leader_dbh,
        };
    }

    # Patroni cannot be reached: use the DSN host= if any (degraded mode)
    if ( $discovery_failed && $opt{allow_fallback} && $config->{fallback_host} )
    {
        my ( $fb_dbh, $fb_role ) = _connect_fallback(
            $config->{dsn},
            $config->{fallback_host},
            $config->{fallback_port},
            $config->{user}, $config->{pass}, $config->{attr}, $url,
        );
        if ($fb_dbh) {
            return {
                leader_dbh    => $fb_dbh,
                replica_dbh   => $fb_dbh,
                degraded      => 1,
                degraded_role => $fb_role,
            };
        }
        $error .= "; cannot connect to fallback host $config->{fallback_host}: "
          . ( $DBI::errstr // 'unknown error' );
    }

    return ( undef, $error );
}

# Detect read-only queries (routable to a replica). Conservative: a false
# negative only sends a read to the leader.
sub _is_readonly {
    my ( $sql, $info ) = @_;
    return 0 unless defined $sql;

    # SELECT or WITH ... SELECT (CTE)
    return 0 unless $sql =~ /^\s*(SELECT|WITH\s+\w+.*?\bSELECT)\b/si;

    # Data-modifying CTEs, SELECT INTO, row locks (FOR UPDATE, FOR NO KEY
    # UPDATE, FOR SHARE, FOR KEY SHARE), and functions that write or depend
    # on the session's own writes: they need the leader
    return 0 if $sql =~ /\b(?:INSERT|UPDATE|DELETE|MERGE|INTO)\b/i;
    return 0 if $sql =~ /\bFOR\s+(?:KEY\s+)?SHARE\b/i;

    # Transaction control in a multi-statement text ("SELECT 1; BEGIN")
    return 0 if defined( ( $info || _sql_info($sql) )->{effect} );
    return 0
      if $sql =~
/\b(?:nextval|setval|currval|lastval|pg_(?:try_)?advisory_\w+|txid_current|pg_current_xact_id)\s*\(/i;
    return 1;
}

# Detect connection errors. The optional SQLSTATE makes the detection
# independent of the server/client locale (messages may be translated):
# class 08 (connection exception), 57P01-57P03 (shutdown, cannot connect
# now) and 25006 (read-only transaction: the node is, or became, a replica).
sub _is_connection_error {
    my ( $error, $state ) = @_;

    if ( _specific_state($state) ) {
        return 1 if $state =~ /^(?:08...|57P0[123]|25006)$/;

        # A specific SQLSTATE is trusted over the message (e.g. a user
        # RAISE EXCEPTION 'server closed the connection' is P0001), except
        # "recovery is in progress" (55000) raised by a node in recovery.
        return 0 unless $state eq '55000';
        return $error && $error =~ /recovery is in progress/i ? 1 : 0;
    }
    return 0 unless $error;

    return 1
      if $error =~
/(?:c(?:o(?:nnection (?:re(?:fused|set)|timed out)|uld not connect)|annot execute .* in a read-only transaction)|t(?:he database system is (?:s(?:hutting down|tarting up)|in recovery mode)|erminating connection)|no(?: connection to the server|t accepting connections)|re(?:covery is in progress|ad-only transaction)|(?:server closed the|lost) connection|hot standby mode is disabled)/i;

    return 0;
}

# True for a real SQLSTATE, false for none or a generic one set by DBI
sub _specific_state {
    my ($state) = @_;
    return 0 unless defined $state && $state =~ /^[0-9A-Z]{5}$/;
    return $state =~ /^(?:S1000|HY000|00000)$/ ? 0 : 1;
}

# SQLSTATE reported for a final connection failure: the original one when
# it says more than "connection exception" (25006, 57P01...), else 08006.
sub _failure_state {
    my ($state) = @_;
    return ( _specific_state($state) && $state !~ /^08/ ) ? $state : '08006';
}

# Detect errors meaning "this node does not accept writes" (a replica)
sub _is_readonly_error {
    my ( $error, $state ) = @_;
    return 1 if defined $state && $state eq '25006';
    return 0 unless $error;
    return $error =~ /read-only transaction|recovery is in progress/i ? 1 : 0;
}

# Exception thrown by the statement closures run by _with_retry() for a
# connection-type error.
sub _connection_error {
    my ( $err, $errstr, $state ) = @_;
    return { err => $err, errstr => $errstr, state => $state };
}

# Report an error on a handle through DBI (so that RaiseError, PrintError
# and HandleError apply) and return undef/empty list.
sub _set_err {
    my ( $h, $err, $errstr, $state ) = @_;
    $h->set_err( $err || $DBI::stderr, $errstr, $state );
    return;
}

# Split an SQL text into statements, dropping comments, string literals,
# quoted identifiers and dollar-quoted bodies (so that "DO $$ BEGIN ... END
# $$" or "SELECT 'COMMIT'" are not mistaken for transaction control).
# Returns an arrayref of trimmed statements, or undef when the text cannot
# be parsed reliably (unterminated quote or comment). Linear time: a single
# pass, no captures, only the previous character is looked at.
sub _sql_statements {
    my ($sql) = @_;
    my ( @stmts, @parts );
    my $depth = 0;
    my $len   = length $sql;
    pos($sql) = 0;

    # Dispatch on the current character: a failing \G regex would make
    # Perl scan the rest of the text for its literal (quadratic time)
    while ( ( my $start = pos($sql) ) < $len ) {
        my $c = substr( $sql, $start, 1 );
        if ( $c eq '-' && substr( $sql, $start + 1, 1 ) eq '-' ) {
            $sql =~ /\G--[^\n\r]*/gc;
            push @parts, ' ';
        }
        elsif ( $c eq '/' && substr( $sql, $start + 1, 1 ) eq '*' ) {
            pos($sql) = $start + 2;    # block comments nest
            my $level = 1;
            while ($level) {
                my $at = pos($sql);
                return undef if $at >= $len;
                my $two = substr( $sql, $at, 2 );
                if    ( $two eq '/*' ) { $level++; pos($sql) = $at + 2 }
                elsif ( $two eq '*/' ) { $level--; pos($sql) = $at + 2 }
                elsif ( $sql =~ m{\G[^/*]+}gc ) { }
                else                            { pos($sql) = $at + 1 }
            }
            push @parts, ' ';
        }
        elsif ( $c eq "'" ) {

            # E'...' strings accept backslash escapes
            my $prev  = $start     ? substr( $sql, $start - 1, 1 ) : '';
            my $prev2 = $start > 1 ? substr( $sql, $start - 2, 1 ) : '';
            pos($sql) = $start + 1;
            my $ok =
              ( ( $prev eq 'e' || $prev eq 'E' ) && $prev2 !~ /^[\w\$]$/ )
              ? $sql =~ /\G(?:[^'\\]+|''|\\.)*'/gcs
              : $sql =~ /\G(?:[^']+|'')*'/gc;
            return undef unless $ok;
            push @parts, "'' ";
        }
        elsif ( $c eq '"' ) {
            pos($sql) = $start + 1;
            $sql =~ /\G(?:[^"]+|"")*"/gc or return undef;
            push @parts, '"" ';
        }
        elsif ( $c eq '$'
            && !( $start && substr( $sql, $start - 1, 1 ) =~ /^[\w\$]$/ )
            && $sql =~ /\G\$(?:[A-Za-z_\x80-\xff][\w\x80-\xff]*)?\$/gc )
        {
            # Dollar quote (a "$" inside an identifier, a$b$c, is not one)
            my $tag = substr( $sql, $start, pos($sql) - $start );
            my $end = index( $sql, $tag, pos($sql) );
            return undef if $end < 0;
            pos($sql) = $end + length $tag;
            push @parts, "'' ";
        }
        elsif ( $sql =~ m{\G[^-/'"\$;()]+}gc ) {
            push @parts, substr( $sql, $start, pos($sql) - $start );
        }
        else {
            pos($sql) = $start + 1;
            if ( $c eq ';' && !$depth ) {
                push @stmts, join( '', @parts );
                @parts = ();
                next;
            }
            $depth++ if $c eq '(';
            $depth-- if $c eq ')' && $depth;
            push @parts, $c;
        }
    }
    push @stmts, join( '', @parts );
    for (@stmts) {
        s/^\s+//;
        s/\s+\z//;
    }
    return [ grep { length } @stmts ];
}

# Transaction control keywords can only start a statement: at the start of
# the text, after a ";", or after a comment. Texts without such a keyword
# nor block comment (most statements, including big INSERTs with CASE ...
# END) are not lexed.
my $TXN_KEYWORD_RE =
  qr{(?:\A|[;\n\r]|\*/)\s*(?:BEGIN|START|COMMIT|END|ABORT|ROLLBACK|PREPARE)\b}i;

# Analyze the transaction control of an SQL text, once:
#   effect: 1 if a transaction is open after it, 0 if it ends one, undef if
#           it has no transaction control statement. Conservative: when the
#           text cannot be analyzed and may open a transaction, 1 (a false
#           positive only costs a statement that is not replayed).
#   count:  number of statements (when the text was lexed)
#   end:    for a text made of a single transaction-ending statement,
#           'commit' or 'rollback' (plain), 'commit_chain' or
#           'rollback_chain' (AND CHAIN); undef otherwise.
sub _sql_info {
    my ($sql) = @_;
    return {}
      unless defined $sql
      && ( $sql =~ $TXN_KEYWORD_RE || index( $sql, '/*' ) >= 0 );

    my $stmts = _sql_statements($sql);
    my ( $open, $atomic );
    for my $stmt ( @{ $stmts || [] } ) {

        # SQL-standard function bodies: BEGIN ATOMIC ...; ...; END
        if ($atomic) {
            $atomic = 0 if $stmt =~ /^END\b/i;
            next;
        }
        if ( $stmt =~ /\bBEGIN\s+ATOMIC\b/i ) {
            $atomic = 1;
            next;
        }

        if ( $stmt =~ /^(?:BEGIN|START\s+TRANSACTION)\b/i ) {
            $open = 1;
        }
        elsif ( $stmt =~ /^(?:COMMIT|END|ABORT|ROLLBACK)\b/i ) {
            next
              if $stmt =~ /^ROLLBACK(?:\s+(?:WORK|TRANSACTION))?\s+TO\b/i
              || $stmt =~ /^(?:COMMIT|ROLLBACK)\s+PREPARED\b/i;

            # "AND CHAIN" starts a new transaction at once
            $open =
              (      $stmt =~ /\bAND\s+CHAIN\b/i
                  && $stmt !~ /\bAND\s+NO\s+CHAIN\b/i )
              ? 1
              : 0;
        }
        elsif ( $stmt =~ /^PREPARE\s+TRANSACTION\b/i ) {
            $open = 0;
        }
    }

    # Unparsable text, or unterminated BEGIN ATOMIC body
    if ( !$stmts || $atomic ) {
        return { effect => 1 }
          if $sql =~ /\b(?:BEGIN|START\s+TRANSACTION)\b/i;
        return {};
    }

    my %info = ( effect => $open, count => scalar @$stmts );
    if (   @$stmts == 1
        && $stmts->[0] =~
/^(COMMIT|END|ABORT|ROLLBACK)(?:\s+(?:WORK|TRANSACTION))?(?:\s+AND\s+(?:NO\s+)?CHAIN)?$/i
      )
    {
        $info{end} = $1 =~ /^(?:COMMIT|END)$/i ? 'commit' : 'rollback';
        $info{end} .= '_chain' if $stmts->[0] =~ /\bAND\s+CHAIN$/i;
    }
    return \%info;
}

sub _sql_txn_effect { return _sql_info(@_)->{effect} }
sub _sql_txn_end    { return _sql_info(@_)->{end} }

# Track the transaction state of $dbh after a statement ran on the server.
# $info is the _sql_info() of its text, $failed true if it failed (SQL
# error).
sub _track_txn {
    my ( $dbh, $info, $failed ) = @_;

    # Transactions driven by SQL commands instead of begin_work/AutoCommit
    my $open = $info->{effect};
    if ( defined $open && $failed ) {

        # A failed text may have stopped anywhere: only a single COMMIT or
        # ROLLBACK is known to end the transaction (PostgreSQL ends it even
        # when COMMIT fails); a single statement that failed changed
        # nothing; otherwise assume a transaction is open
        my $end = $info->{end} // '';
        if    ( $end eq 'commit' || $end eq 'rollback' ) { $open = 0 }
        elsif ( ( $info->{count} // 0 ) == 1 && !$end )  { $open = undef }
        else                                             { $open = 1 }
    }
    if ( defined $open ) {
        if ($open) { $dbh->{patroni_in_txn} = 1 }
        else       { delete $dbh->{patroni_in_txn} }
        return;
    }

    # AutoCommit off on our handle, or begin_work on the leader
    my $leader = $dbh->{patroni_leader_dbh};
    $dbh->{patroni_in_txn} = 1
      if !$dbh->{AutoCommit} || ( $leader && !$leader->{AutoCommit} );
    return;
}

# Open the transaction expected after "... AND CHAIN" on the (new) leader
sub _open_chained_txn {
    my ($dbh) = @_;
    $dbh->{patroni_in_txn} = 1;
    my $leader = $dbh->{patroni_leader_dbh};
    eval { $leader->do('BEGIN') } if $leader && $leader->{AutoCommit};
    return;
}

# Execute with automatic retry on failure (shared by do() and execute()).
#
#   $dbh       DBD::Patroni database handle (inner or outer)
#   $target    'leader' or 'replica' (for messages)
#   $code      closure running the statement: it returns the statement
#              result (SQL errors are reported with set_err) and dies with
#              _connection_error() on a connection-type error
#   $err_h     handle on which final errors are reported (default: $dbh)
#   $statement SQL text (tracks BEGIN/COMMIT/ROLLBACK sent as SQL)
#   $info      _sql_info($statement), computed if not given
#
# After a connection error the cluster is rediscovered and the statement is
# replayed once, but only outside a transaction: inside one, the statements
# already run were rolled back by the server with the old connection, and
# replaying only the last one on the new connection would commit half of
# the transaction. The transaction is marked aborted instead, and every
# statement fails until the application rolls it back.
sub _with_retry {
    my ( $dbh, $target, $code, $err_h, $statement, $info ) = @_;
    $dbh = tied(%$dbh) || $dbh;    # always work on the inner handle
    $err_h //= $dbh;
    my $wantarray = wantarray;

    $info //= _sql_info($statement);
    my $txn_end = $info->{end} // '';

    if ( $dbh->{patroni_txn_aborted} ) {

        # A ROLLBACK/COMMIT sent as SQL ends the aborted transaction, like
        # the rollback()/commit() methods: nothing is sent to the server
        # (it already rolled the transaction back)
        if ($txn_end) {
            delete @$dbh{qw(patroni_in_txn patroni_txn_aborted)};
            DBD::Patroni::db::_end_txn($dbh);

            # AND CHAIN: the application expects a new transaction
            _open_chained_txn($dbh) if $txn_end =~ /_chain$/;
            return '0E0'            if $txn_end =~ /^rollback/;
            return _set_err(
                $err_h,
                $DBI::stderr,
                'DBD::Patroni: transaction aborted by a connection loss, '
                  . 'it has been rolled back (nothing committed)',
                '25P02'
            );
        }
        return _set_err( $err_h, $DBI::stderr, $TXN_ABORTED_MSG, '25P02' );
    }

    # Degraded mode: periodically try to restore normal routing (never
    # inside a transaction)
    DBD::Patroni::db::_maybe_leave_degraded($dbh);

    my ( $err, $errstr, $state );
    for my $attempt ( 0 .. 1 ) {
        my ( $result, @results );
        my $ok = eval {
            if   ($wantarray) { @results = $code->() }
            else              { $result  = $code->() }
            1;
        };

        if ($ok) {
            _track_txn( $dbh, $info,
                $wantarray ? !@results : !defined $result );
            return $wantarray ? @results : $result;
        }

        my $error = $@;
        if ( ref $error eq 'HASH' ) {
            ( $err, $errstr, $state ) = @{$error}{qw(err errstr state)};
        }
        else {
            ( $err, $errstr, $state ) = ( undef, "$error", undef );
            chomp $errstr;
        }

        # Not a connection problem (e.g. a die in a callback): report it
        return _set_err( $err_h, $err, $errstr, $state )
          unless _is_connection_error( $errstr, $state );

        # Degraded mode on a replica: there is no leader to rediscover,
        # retrying on the same read-only host is pointless
        my $config = $dbh->{patroni_config} || {};
        if (   $config->{degraded}
            && ( $config->{degraded_role} // '' ) eq 'replica'
            && _is_readonly_error( $errstr, $state ) )
        {
            return _set_err(
                $err_h,
                $err,
                "DBD::Patroni: degraded mode, no leader available "
                  . "(Patroni unreachable, fallback host "
                  . "$config->{fallback_host} is a read-only replica): $errstr",
                '25006'
            );
        }

        # The replay failed too
        last if $attempt;

        my $in_txn = $dbh->{patroni_in_txn};
        warn
"DBD::Patroni: Connection error on $target, rediscovering cluster...\n";

        # Reconnect in any case, so that the next transaction works
        my $reconnected = DBD::Patroni::db::_rediscover_cluster($dbh);

        # A lost connection rolls the transaction back on the server side:
        # a ROLLBACK sent as SQL has nothing left to do
        if ( $txn_end eq 'rollback'
            || ( $txn_end eq 'rollback_chain' && $reconnected ) )
        {
            delete @$dbh{qw(patroni_in_txn patroni_txn_aborted)};
            _open_chained_txn($dbh) if $txn_end eq 'rollback_chain';
            return '0E0';
        }

        # COMMIT sent as SQL: the transaction is over, its outcome unknown
        if ( $in_txn && $txn_end eq 'commit' ) {
            delete @$dbh{qw(patroni_in_txn patroni_txn_aborted)};
            return _set_err(
                $err_h,
                $err,
                "DBD::Patroni: connection lost during COMMIT, the "
                  . "transaction may or may not have been committed: $errstr",
                _failure_state($state)
            );
        }

        # COMMIT AND CHAIN: same, and the chained transaction is lost
        if ( $in_txn && $txn_end eq 'commit_chain' ) {
            $dbh->{patroni_txn_aborted} = 1;
            return _set_err(
                $err_h,
                $err,
                "DBD::Patroni: connection lost during COMMIT AND CHAIN, the "
                  . "transaction may or may not have been committed, and the "
                  . "chained transaction is aborted (rollback required): $errstr",
                _failure_state($state)
            );
        }

        if ($in_txn) {
            $dbh->{patroni_txn_aborted} = 1;
            return _set_err(
                $err_h,
                $err,
                "DBD::Patroni: connection lost inside a transaction, "
                  . "the statement was not replayed and the transaction is "
                  . "aborted (rollback required): $errstr",
                _failure_state($state)
            );
        }

        unless ($reconnected) {
            $errstr .= " (cluster rediscovery failed: "
              . ( $config->{last_error} // 'unknown error' ) . ")";
            last;
        }
    }

    return _set_err( $err_h, $err, $errstr, _failure_state($state) );
}

1;

__END__

=encoding UTF-8

=head1 NAME

DBD::Patroni - DBI driver for PostgreSQL with Patroni cluster support

=head1 SYNOPSIS

    use DBI;

    # Standard DBI connection with patroni_url in DSN
    my $dbh = DBI->connect(
        "dbi:Patroni:dbname=mydb;patroni_url=http://patroni1:8008/cluster,http://patroni2:8008/cluster",
        $user, $password
    );

    # Or with attributes
    my $dbh = DBI->connect(
        "dbi:Patroni:dbname=mydb",
        $user, $password,
        {
            patroni_url => "http://patroni1:8008/cluster",
            patroni_lb  => "round_robin",
        }
    );

    # With HTTPS and disabled SSL verification (self-signed certs)
    my $dbh = DBI->connect(
        "dbi:Patroni:dbname=mydb;patroni_url=https://patroni1:8008/cluster;patroni_ssl_verify=0",
        $user, $password
    );

    # SELECT queries go to replica
    my $sth = $dbh->prepare("SELECT * FROM users WHERE id = ?");
    $sth->execute(1);

    # INSERT/UPDATE/DELETE queries go to leader
    $dbh->do("INSERT INTO users (name) VALUES (?)", undef, "John");

    $dbh->disconnect;

=head1 DESCRIPTION

DBD::Patroni is a DBI driver that wraps DBD::Pg and provides automatic
routing of queries to the appropriate node in a Patroni-managed PostgreSQL
cluster.

=head2 Features

=over 4

=item * Standard DBI interface - use DBI->connect("dbi:Patroni:...")

=item * Automatic leader discovery via Patroni REST API

=item * Read queries (SELECT) routed to replicas, outside transactions

=item * Write queries (INSERT, UPDATE, DELETE) and transactions routed to
the leader

=item * Configurable load balancing for replicas

=item * Automatic failover with retry on connection errors (never inside
a transaction, see L</TRANSACTIONS AND FAILOVER>)

=item * Optional process-wide cache of the cluster topology

=item * Fallback to the DSN C<host=> when the Patroni API is unreachable

=back

=head1 CONNECTION

    my $dbh = DBI->connect($dsn, $user, $pass, \%attr);

The DSN format is:

    dbi:Patroni:dbname=...;patroni_url=...;[other_pg_options]

All standard L<DBD::Pg> connection parameters are supported. C<host>,
C<hostaddr> and C<port> are replaced by the address of the node chosen
from the Patroni topology; a C<host> (or C<hostaddr>) given in the DSN is
only used as a fallback, see L</FALLBACK HOST (DEGRADED MODE)>.

Patroni-specific parameters can be in the DSN or attributes hash.
Attributes hash takes precedence.

If the connection fails, C<DBI-E<gt>connect> returns undef (or dies with
C<RaiseError>) and the reason is available in C<$DBI::errstr> and
C<$DBD::Patroni::errstr>.

=head1 CONNECTION ATTRIBUTES

=over 4

=item patroni_url (required)

Comma-separated list of Patroni REST API endpoints.

=item patroni_lb

Load balancing mode: C<round_robin> (default), C<random>, or C<leader_only>.

=item patroni_timeout

HTTP timeout in seconds for Patroni API calls. Default: 3

=item patroni_ssl_verify

Enable or disable SSL certificate verification for Patroni API calls.
Accepts: C<0>, C<1>, C<no>, C<yes>, C<off>, C<on>, C<false>, C<true>.

Set to C<0> or C<no> to disable SSL verification (hostname check and
certificate validation). This is useful for self-signed certificates
or testing environments.

B<Note:> These SSL options only affect connections to the Patroni REST API,
not the PostgreSQL database connections (use DBD::Pg sslmode for that).

=item patroni_ssl_ca_file

Path to a CA certificate file for Patroni API SSL verification.

=item patroni_ssl_cert_file

Path to a client certificate file for Patroni API mutual TLS authentication.
Must be used together with C<patroni_ssl_key_file>.

=item patroni_ssl_key_file

Path to a client private key file for Patroni API mutual TLS authentication.
Must be used together with C<patroni_ssl_cert_file>.

=item patroni_shared_cache

Enable a process-wide cluster discovery cache shared by every DBD::Patroni
handle that uses the same C<patroni_url>. Disabled by default (C<0>).
Accepts: C<0>, C<1>, C<no>, C<yes>, C<off>, C<on>, C<false>, C<true>.

When enabled, the first connection performs the HTTP discovery and stores
the topology (leader + replicas) in C<%DBD::Patroni::_cluster_cache>.
Subsequent connections to the same URL reuse the cached topology until
C<patroni_cache_ttl> elapses, avoiding redundant calls to the Patroni REST
API.

The cache is also automatically invalidated whenever a connection error
triggers a rediscovery — so a failover on one handle effectively refreshes
the topology for every later handle. Handles that already hold live
connections continue to use them until they themselves hit an error.

If a new connection cannot reach the leader taken from the cache (the
topology changed since it was cached), the entry is dropped and a fresh
discovery is made before C<connect> gives up.

=item patroni_cache_ttl

Time-to-live (seconds) for entries in the shared cluster cache. Default: 30.
Must be a non-negative integer (C<0> disables the reuse of cached entries);
any other value makes C<connect> fail. Only used when
C<patroni_shared_cache> is enabled.

=back

=head1 QUERY ROUTING

=over 4

=item * While a transaction is open, B<every> statement goes to the
leader: with C<AutoCommit> off (so such applications never use the
replica, although a replica connection is still opened), after C<begin_work> until C<commit>/C<rollback>, and between a
C<BEGIN> and a C<COMMIT>/C<ROLLBACK> sent as SQL (see
L</TRANSACTIONS AND FAILOVER>). Reads thus see the transaction's own
writes, and row locks work.

=item * Otherwise, B<SELECT> and B<WITH...SELECT> go to a replica, except
locking reads (C<FOR UPDATE>, C<FOR NO KEY UPDATE>, C<FOR SHARE>,
C<FOR KEY SHARE>), C<SELECT ... INTO>, data-modifying CTEs, and SELECTs
calling C<nextval>, C<setval>, C<currval>, C<lastval>, C<pg_advisory_*>
or C<txid_current>/C<pg_current_xact_id>, which go to the leader.

=item * All other queries go to the leader.

=item * C<begin_work>, C<commit> and C<rollback> act on the leader.

=back

The target is decided when the statement is executed: a statement prepared
outside a transaction and executed inside one is prepared again on the
leader (and goes back to the replica afterwards). The detection is based on
the SQL text and is conservative: a function that writes, called from a
plain SELECT outside a transaction, still goes to a replica (and fails
there).

=head1 FAILOVER

On a connection error (connection refused/reset/closed, server shutting
down or in recovery, write rejected because the node became a replica...),
DBD::Patroni will:

=over 4

=item 1. Query Patroni API to discover current leader

=item 2. Reconnect to new leader/replica (both connections are replaced)

=item 3. Retry the failed operation once, B<only if no transaction is
open> (see L</TRANSACTIONS AND FAILOVER>)

=back

If the retry fails too, or the rediscovery fails, the error is reported
through DBI (C<RaiseError>, C<PrintError>, C<HandleError> apply) with the
original SQLSTATE when it is specific (e.g. C<25006>, C<57P01>), else
C<08006>. Without C<RaiseError>, the method returns undef and sets
C<errstr>/C<state>.

Connection errors are recognized by their SQLSTATE (class C<08>,
C<57P01>-C<57P03>, C<25006>), so translated server messages are handled.
The (English) message is only used when there is no specific SQLSTATE: an
application error such as C<RAISE EXCEPTION 'server closed the connection'>
(SQLSTATE C<P0001>) is not taken for a connection loss.

If a previous rediscovery failed and no connection is left, the next
statement (or C<prepare>) triggers a new rediscovery.

=head2 Session state

A reconnection (failover, or leaving degraded mode) opens new PostgreSQL
sessions: session settings (C<SET>), temporary tables, advisory locks,
C<LISTEN> registrations and server-side prepared statements of the old
sessions are lost. Statement handles are prepared again transparently,
with their C<bind_param> values and C<bind_col>/C<bind_columns> bindings.
A statement being fetched when its connection is replaced keeps its
buffered rows: e.g. a loop fetching from the replica and writing to the
leader goes on after a leader failover (both connections are replaced).

To configure every session, use a C<connected> callback: it is run for
each PostgreSQL connection opened by the driver (leader, replica, fallback
host and every reconnection), with the DBD::Pg handle as argument.

    my $dbh = DBI->connect( $dsn, $user, $pass, {
        Callbacks => {
            connected => sub {
                $_[0]->do("SET statement_timeout = '5s'");
                return;
            },
        },
    } );

Other callbacks (on methods) apply to the DBD::Patroni handle.

=head2 Errors

Errors of the underlying DBD::Pg handles are reported on the DBD::Patroni
handles, so error messages start with C<DBD::Patroni::db> or
C<DBD::Patroni::st> (e.g. C<DBD::Patroni::db do failed: ...>). Statement
handles returned by the catalog methods (C<table_info>, C<column_info>,
...) are DBD::Pg handles which get the error attributes (C<RaiseError>,
C<PrintError>, C<HandleError>...) of the DBD::Patroni handle.

=head1 TRANSACTIONS AND FAILOVER

A connection loss kills the transaction open on that connection: the
server rolls it back. Replaying the failing statement alone on a new
connection would commit half of the transaction and report it as a
success, so DBD::Patroni never does that. A transaction is considered open:

=over 4

=item * after C<begin_work>, until C<commit> or C<rollback>;

=item * with C<AutoCommit> off, from the first statement executed after
connect, C<commit> or C<rollback>;

=item * after a C<BEGIN> or C<START TRANSACTION> sent as SQL (also
preceded by comments or by other statements in the same text), until a
C<COMMIT>, C<END>, C<ROLLBACK> or C<ABORT> sent as SQL (C<... AND CHAIN>
keeps a transaction open). Comments, string literals and dollar-quoted
bodies (C<DO $$ BEGIN ... END $$>) are ignored. A text that cannot be
analyzed (e.g. an unterminated literal or comment) and contains C<BEGIN>
or C<START TRANSACTION> is conservatively assumed to open a transaction,
until a C<COMMIT>/C<ROLLBACK> sent as SQL, a C<rollback> after an abort,
or C<disconnect>.

=back

After a C<BEGIN> sent as SQL with C<AutoCommit> on, the C<commit> and
C<rollback> methods are no-ops (DBD::Pg behaviour: they warn "commit
ineffective with AutoCommit enabled"): the transaction stays open, and
protected by the rules below. End it with C<COMMIT> or C<ROLLBACK> sent as
SQL.

When a connection error happens inside a transaction:

=over 4

=item * the cluster is rediscovered and new connections are opened, so
that the next transaction works;

=item * the failing statement is B<not> replayed and fails with SQLSTATE
C<08006>;

=item * every following statement fails with SQLSTATE C<25P02> and the
message C<transaction aborted by a connection loss, rollback required>;

=item * C<commit> fails (SQLSTATE C<25P02>): nothing is committed;

=item * C<rollback> clears that state (it succeeds: the server already
rolled the transaction back); the next transaction runs normally. A
C<ROLLBACK> sent as SQL does the same, and so does a C<COMMIT> sent as SQL
(which fails like C<commit>).

=back

A C<rollback> (method or SQL) that itself hits the connection loss
succeeds: the server rolled the transaction back anyway. The cluster is
rediscovered at once (also when C<commit> fails that way), so that the next
transaction starts on a live connection.

C<COMMIT AND CHAIN> sent as SQL that hits the connection loss fails: the
outcome of the first transaction is unknown, and the chained transaction is
aborted (rollback required).

A multi-statement text that fails may have stopped anywhere: unless it is a
single C<COMMIT> or C<ROLLBACK>, a failed text containing transaction
control is assumed to leave a transaction open.

These rules are deliberately conservative; in particular:

=over 4

=item * the first statement after C<begin_work> is not retried either (the
transaction was started on the lost connection);

=item * the replica is not used inside a transaction; should a replica
connection loss still be detected while one is open, it aborts the
transaction too, since the rediscovery replaces both connections;

=item * with C<AutoCommit> off, an application that only reads and never
calls C<commit> or C<rollback> stays in the aborted state after a failover
until it calls C<rollback>;

=item * setting C<AutoCommit> to 1 while the transaction is aborted does
not clear the aborted state: C<rollback> is still required.

=back

With C<AutoCommit> on and no C<begin_work>, each statement is its own
transaction and is still retried once after a reconnection. With
C<AutoCommit> off, the first statement of a transaction is retried too
(nothing was lost yet).

A connection lost during C<commit> (or a C<COMMIT> sent as SQL) itself is
reported as a failure; as with any database, whether the transaction was
committed is then unknown.

=head1 FALLBACK HOST (DEGRADED MODE)

If the DSN contains a C<host=> (or C<hostaddr=>, used when C<host=> is
absent) and optionally a C<port=> parameter, it is used as an implicit
fallback when the Patroni REST API cannot be reached (network partition,
Patroni restart, etc.). In that case:

=over 4

=item * The driver connects directly to the DSN-supplied host.

=item * C<SELECT pg_is_in_recovery()> is issued to detect whether that
host is the leader or a replica; a C<warn()> is emitted.

=item * That single connection is used for both reads and writes
(degraded mode — no replica load balancing).

=item * If that host is a replica, writes fail immediately with a
"degraded mode, no leader available" error (SQLSTATE C<25006>) instead of
triggering a useless rediscovery.

=item * At the start of a statement (C<do>, C<execute>, C<begin_work>),
outside a transaction, when no statement handle is still being fetched on
the fallback connection, and at most once every
C<$DBD::Patroni::DEGRADED_RETRY_INTERVAL> seconds (default: 30), the driver
tries a new discovery. If a leader is found and the connections succeed,
normal leader/replica routing is restored and a C<warn()> says so. If the
discovery still fails, the fallback connection keeps being used, without
error. Set the variable to C<0> to try before every statement, or to a
negative value to disable these attempts. Leaving degraded mode replaces
the (healthy) fallback session, see L</Session state>. A statement handle
that stays active (partially fetched and never finished, e.g. one kept by
C<prepare_cached>) prevents leaving degraded mode for as long as it stays
active: call C<finish> on it.

=item * A connection error in degraded mode triggers a rediscovery too,
which restores normal routing if Patroni is reachable again (or falls back
to the DSN host again).

=back

The fallback is only used when the Patroni API cannot be reached: if it
answers but the leader it reports cannot be connected to, the connection
fails.

There is no opt-in flag: a C<host=> in the DSN previously had no effect
(it was overwritten during cluster discovery), so this behavior is
strictly additive.

=head1 PACKAGE VARIABLES

=over 4

=item $DBD::Patroni::DEGRADED_RETRY_INTERVAL

Minimum delay, in seconds, between two attempts to leave degraded mode.
Default: 30. It can be set before or after DBI loads the driver. See
L</FALLBACK HOST (DEGRADED MODE)>.

=back

=head1 SEE ALSO

L<DBD::Pg>, L<DBI>

=head1 AUTHOR

Xavier Guimard

=head1 LICENSE

Same as Perl itself.

=cut
