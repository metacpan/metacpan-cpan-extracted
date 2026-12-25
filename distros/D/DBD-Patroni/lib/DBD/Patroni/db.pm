#  -*-cperl-*-
#
#  DBD::Patroni::db - Database class for DBD::Patroni
#
#  Copyright (c) 2025 Xavier Guimard
#
#  You may distribute under the terms of either the GNU General Public
#  License or the Artistic License, as specified in the Perl README file.

package DBD::Patroni::db;

use strict;
use warnings;

use DBI;
use DBD::Patroni;
use Scalar::Util qw(refaddr);
use Carp         ();

our $VERSION       = '0.05';
our $imp_data_size = 0;

# Distinct connections held by $dbh (the replica one may be the leader one)
sub _handles {
    my $dbh = shift;
    my @handles =
      grep { defined } $dbh->{patroni_leader_dbh}, $dbh->{patroni_replica_dbh};
    return @handles if @handles < 2;
    return refaddr( $handles[0] ) == refaddr( $handles[1] )
      ? ( $handles[0] )
      : @handles;
}

# Disconnect and forget the current leader/replica connections
sub _drop_connections {
    my $dbh = shift;
    for my $handle ( _handles($dbh) ) {
        eval {
            # Statements still being fetched keep their buffered rows (a
            # replica fetch loop survives a leader failure): do not finish
            # them, just silence "disconnect invalidates N active statement
            # handles"
            local $handle->{Warn} = 0;
            $handle->disconnect;
        };
    }
    $dbh->{patroni_leader_dbh}  = undef;
    $dbh->{patroni_replica_dbh} = undef;
    return;
}

# Install the connections returned by DBD::Patroni::_connect_cluster() and
# update the degraded mode state.
sub _install_connections {
    my ( $dbh, $conn, $sync_autocommit ) = @_;
    my $config = $dbh->{patroni_config};

    $dbh->{patroni_leader_dbh}  = $conn->{leader_dbh};
    $dbh->{patroni_replica_dbh} = $conn->{replica_dbh} // $conn->{leader_dbh};

    # New connections are opened with the connect() attributes: give them
    # the current AutoCommit setting of our handle.
    if ( $sync_autocommit && defined $dbh->{AutoCommit} ) {
        my $ac = $dbh->{AutoCommit} ? 1 : 0;
        for my $handle ( _handles($dbh) ) {
            $handle->{AutoCommit} = $ac
              if ( $handle->{AutoCommit} ? 1 : 0 ) != $ac;
        }
    }

    if ( $conn->{degraded} ) {
        $config->{degraded}      = 1;
        $config->{degraded_role} = $conn->{degraded_role};
        $config->{degraded_next_check} =
          time + ( $DBD::Patroni::DEGRADED_RETRY_INTERVAL // 30 );
    }
    elsif ( delete $config->{degraded} ) {
        delete @$config{qw(degraded_role degraded_next_check)};
        warn
"DBD::Patroni: Patroni cluster $config->{patroni_url} is reachable again, leaving degraded mode\n";
    }
    return 1;
}

# Rediscover cluster and reconnect
sub _rediscover_cluster {
    my $dbh = shift;
    $dbh = tied(%$dbh) || $dbh;    # always work on the inner handle
    my $config = $dbh->{patroni_config};

    # Close old connections: whatever happens next, they are not used again
    _drop_connections($dbh);

    # A connection error means the cached cluster topology is likely stale —
    # always drop it before rediscovering, even when the cache is enabled.
    DBD::Patroni::_invalidate_cluster_cache( $config->{patroni_url} )
      if $config->{patroni_shared_cache};

    # Rediscover cluster (refills the shared cache if enabled), falling
    # back to the DSN host if Patroni is unreachable
    my ( $conn, $error ) =
      DBD::Patroni::_connect_cluster( $config, allow_fallback => 1 );
    unless ($conn) {
        $config->{last_error} = $error;
        return 0;
    }

    delete $config->{last_error};
    _install_connections( $dbh, $conn, 1 );
    return 1;
}

# In degraded mode, try (rate limited, never inside a transaction) to get
# back to normal leader/replica routing. The fallback connection is kept
# when Patroni is still unreachable. Returns 1 if normal mode was restored.
sub _maybe_leave_degraded {
    my $dbh    = shift;
    my $config = $dbh->{patroni_config} or return 0;
    return 0 unless $config->{degraded};
    return 0 if $dbh->{patroni_in_txn} || $dbh->{patroni_txn_aborted};

    # Nor while a statement is being fetched on the fallback connection
    return 0 if grep { $_->{ActiveKids} } _handles($dbh);

    my $interval = $DBD::Patroni::DEGRADED_RETRY_INTERVAL;
    return 0 if !defined $interval || $interval < 0;

    my $now = time;
    return 0 if ( $config->{degraded_next_check} // 0 ) > $now;
    $config->{degraded_next_check} = $now + $interval;

    my ($conn) = DBD::Patroni::_connect_cluster( $config, allow_fallback => 0 );
    return 0 unless $conn;

    _drop_connections($dbh);
    _install_connections( $dbh, $conn, 1 );
    return 1;
}

# End the transaction of every connection with AutoCommit off (best effort)
sub _end_txn {
    my ( $dbh, @handles ) = @_;
    @handles = _handles($dbh) unless @handles;
    for my $handle (@handles) {
        eval { $handle->rollback unless $handle->{AutoCommit} };
    }
    return;
}

# The replica connection, if distinct from the leader one
sub _distinct_replica {
    my $dbh     = shift;
    my $replica = $dbh->{patroni_replica_dbh};
    my $leader  = $dbh->{patroni_leader_dbh};
    return undef unless $replica;
    return undef if $leader && refaddr($replica) == refaddr($leader);
    return $replica;
}

# Target of a statement: the leader inside a transaction (AutoCommit off,
# begin_work, or a BEGIN sent as SQL), so that reads see the transaction's
# writes and row locks work; otherwise the replica for read-only queries.
sub _target {
    my ( $dbh, $statement, $info ) = @_;
    my $leader = $dbh->{patroni_leader_dbh};
    return 'leader'
      if !$dbh->{AutoCommit}
      || $dbh->{patroni_in_txn}
      || ( $leader && !$leader->{AutoCommit} );
    return DBD::Patroni::_is_readonly( $statement, $info )
      ? 'replica'
      : 'leader';
}

# After a connection error outside a statement (commit, rollback):
# rediscover the cluster (best effort). Returns true if it was a connection
# error.
sub _reconnect_after_loss {
    my ( $dbh, $errstr, $state ) = @_;
    return 0 unless DBD::Patroni::_is_connection_error( $errstr, $state );
    warn "DBD::Patroni: Connection error on leader, rediscovering cluster...\n";
    _rediscover_cluster($dbh);
    return 1;
}

sub _no_connection {
    my ( $dbh, $target ) = @_;
    my $config = $dbh->{patroni_config} || {};
    return DBD::Patroni::_set_err(
        $dbh,
        $DBI::stderr,
        "DBD::Patroni: no connection to the server ($target)"
          . (
            $config->{last_error}
            ? " (cluster rediscovery failed: $config->{last_error})"
            : ''
          ),
        '08006'
    );
}

sub _copy_err {
    my ( $dbh, $from ) = @_;
    return DBD::Patroni::_set_err( $dbh, $from->err, $from->errstr,
        $from->state );
}

sub prepare {
    my ( $dbh, $statement, @attribs ) = @_;

    return unless defined $statement;

    my $info   = DBD::Patroni::_sql_info($statement);
    my $target = _target( $dbh, $statement, $info );
    my $key    = "patroni_${target}_dbh";

    # No connection left after a failed rediscovery: try again
    unless ( $dbh->{$key} ) {
        warn
          "DBD::Patroni: No connection to $target, rediscovering cluster...\n";
        $dbh->{patroni_txn_aborted} = 1 if $dbh->{patroni_in_txn};
        _rediscover_cluster($dbh);
    }
    my $target_dbh = $dbh->{$key}
      or return _no_connection( $dbh, $target );

    my $real_sth = $target_dbh->prepare( $statement, @attribs )
      or return _copy_err( $dbh, $target_dbh );

    # Create DBI statement handle
    my ( $outer, $sth ) = DBI::_new_sth(
        $dbh,
        {
            Statement => $statement,
        }
    );

    $sth->{patroni_real_sth}     = $real_sth;
    $sth->{patroni_target}       = $target;
    $sth->{patroni_statement}    = $statement;
    $sth->{patroni_prepare_attr} = [@attribs];
    $sth->{patroni_sql_info}     = $info;

    return $outer;
}

sub do {
    my ( $dbh, $statement, $attr, @bind ) = @_;
    my $info   = DBD::Patroni::_sql_info($statement);
    my $target = _target( $dbh, $statement, $info );

    my $result = DBD::Patroni::_with_retry(
        $dbh, $target,
        sub {
            my $handle = $dbh->{"patroni_${target}_dbh"};

            # No connection (failed rediscovery): let the retry rediscover
            die DBD::Patroni::_connection_error( undef,
                "no connection to the server ($target)", '08003' )
              unless $handle;

            my $rv = $handle->do( $statement, $attr, @bind );

            # Propagate error state from underlying handle
            unless ( defined $rv ) {
                my ( $err, $errstr, $state ) =
                  ( $handle->err, $handle->errstr, $handle->state );
                die DBD::Patroni::_connection_error( $err, $errstr, $state )
                  if DBD::Patroni::_is_connection_error( $errstr, $state );

                # Propagate error to our dbh
                DBD::Patroni::_set_err( $dbh, $err, $errstr, $state );
            }
            return $rv;
        },
        $dbh,
        $statement,
        $info,
    );

    return $result;
}

sub ping {
    my $dbh = shift;
    return $dbh->{patroni_leader_dbh}->ping if $dbh->{patroni_leader_dbh};
    return 0;
}

sub disconnect {
    my $dbh = shift;
    for my $handle ( _handles($dbh) ) {
        $handle->disconnect;
    }
    delete @$dbh{qw(patroni_in_txn patroni_txn_aborted)};
    $dbh->STORE( Active => 0 );
    return 1;
}

# Transactions: always on leader
sub begin_work {
    my $dbh = shift;

    return DBD::Patroni::_set_err( $dbh, $DBI::stderr,
        $DBD::Patroni::TXN_ABORTED_MSG, '25P02' )
      if $dbh->{patroni_txn_aborted};

    # Not in a transaction yet: a good time to leave degraded mode, or to
    # reconnect after a failed rediscovery
    unless ( $dbh->{patroni_in_txn} ) {
        _maybe_leave_degraded($dbh);
        _rediscover_cluster($dbh) unless $dbh->{patroni_leader_dbh};
    }

    my $leader = $dbh->{patroni_leader_dbh}
      or return _no_connection( $dbh, 'leader' );
    my $rv = $leader->begin_work;
    return _copy_err( $dbh, $leader ) if !$rv || $leader->err;
    $dbh->{patroni_in_txn} = 1;
    return $rv;
}

# Call commit or rollback on the leader. DBD::Pg may return true and still
# set an error (e.g. commit on a terminated connection after begin_work):
# the error decides. Returns ($rv, $err, $errstr, $state, $ineffective).
sub _end_on_leader {
    my ( $dbh, $leader, $method ) = @_;

    # With AutoCommit on (no begin_work) the call is a no-op in DBD::Pg: a
    # transaction opened by a BEGIN sent as SQL stays open on the server
    my $ineffective = $leader->{AutoCommit} ? 1 : 0;
    my $rv;
    if ($ineffective) {

        # Same warning as DBI's, but reported at the application's line
        Carp::carp("$method ineffective with AutoCommit enabled")
          if $dbh->FETCH('Warn');
        local $leader->{Warn} = 0;
        $rv = $leader->$method;
    }
    else {
        $rv = $leader->$method;
    }
    my @err =
        ( !$rv || $leader->err )
      ? ( $leader->err, $leader->errstr, $leader->state )
      : ();

    # Do not leave the replica connection idle in a transaction
    if ( my $replica = _distinct_replica($dbh) ) {
        _end_txn( $dbh, $replica );
    }
    return ( $rv, @err[ 0 .. 2 ], $ineffective );
}

sub commit {
    my $dbh    = shift;
    my $in_txn = delete $dbh->{patroni_in_txn};

    # The transaction died with a previous connection: nothing to commit
    if ( delete $dbh->{patroni_txn_aborted} ) {
        _end_txn($dbh);
        return DBD::Patroni::_set_err(
            $dbh,
            $DBI::stderr,
            'DBD::Patroni: transaction aborted by a connection loss, '
              . 'it has been rolled back (nothing committed)',
            '25P02'
        );
    }

    my $leader = $dbh->{patroni_leader_dbh}
      or return _no_connection( $dbh, 'leader' );
    my ( $rv, $err, $errstr, $state, $ineffective ) =
      _end_on_leader( $dbh, $leader, 'commit' );
    $dbh->{patroni_in_txn} = 1 if $in_txn && $ineffective;

    if ($err) {

        # Connection lost: reconnect now, so that the next transaction
        # starts on a live connection (and can be retried)
        if ( _reconnect_after_loss( $dbh, $errstr, $state ) ) {
            delete $dbh->{patroni_in_txn};
            return DBD::Patroni::_set_err(
                $dbh,
                $err,
                "DBD::Patroni: connection lost during commit, the "
                  . "transaction may or may not have been committed: $errstr",
                DBD::Patroni::_failure_state($state)
            );
        }
        return DBD::Patroni::_set_err( $dbh, $err, $errstr, $state );
    }
    return $rv;
}

sub rollback {
    my $dbh     = shift;
    my $in_txn  = delete $dbh->{patroni_in_txn};
    my $aborted = delete $dbh->{patroni_txn_aborted};
    my $leader  = $dbh->{patroni_leader_dbh};

    # The transaction died with a previous connection (the server rolled it
    # back): just reset the current connections
    if ( $aborted || !$leader ) {
        _end_txn($dbh);
        return 1;
    }

    my ( $rv, $err, $errstr, $state, $ineffective ) =
      _end_on_leader( $dbh, $leader, 'rollback' );
    $dbh->{patroni_in_txn} = 1 if $in_txn && $ineffective;

    if ($err) {

        # A lost connection rolls the transaction back on the server side;
        # reconnect now so that the next transaction starts on a live one
        if ( _reconnect_after_loss( $dbh, $errstr, $state ) ) {
            delete $dbh->{patroni_in_txn};
            return 1;
        }
        return DBD::Patroni::_set_err( $dbh, $err, $errstr, $state );
    }
    return $rv;
}

# Call a method on the leader connection and report its error, if any, on
# our handle (the DBD::Pg handles never raise nor print errors).
sub _delegate {
    my ( $dbh, $method, @args ) = @_;
    my $leader = $dbh->{patroni_leader_dbh}
      or return _no_connection( $dbh, 'leader' );
    my @result =
      wantarray
      ? $leader->$method(@args)
      : scalar $leader->$method(@args);
    return _copy_err( $dbh, $leader ) if $leader->err;
    return wantarray ? @result : $result[0];
}

# Statement handles returned by the catalog methods are DBD::Pg ones:
# give them the error reporting attributes of our handle.
sub _delegate_sth {
    my ( $dbh, $method, @args ) = @_;
    my $sth = _delegate( $dbh, $method, @args ) or return;
    for my $attr (
        qw(RaiseError PrintError RaiseWarn HandleError HandleSetErr
        ShowErrorStatement)
      )
    {
        my $val = $dbh->SUPER::FETCH($attr) or next;
        $sth->{$attr} = $val;
    }
    return $sth;
}

# Delegate to leader. quote() and quote_identifier() only need DBI's
# generic implementation when no connection is available.
sub quote {
    my $dbh = shift;
    return $dbh->SUPER::quote(@_) unless $dbh->{patroni_leader_dbh};
    return _delegate( $dbh, 'quote', @_ );
}

sub quote_identifier {
    my $dbh = shift;
    return $dbh->SUPER::quote_identifier(@_)
      unless $dbh->{patroni_leader_dbh};
    return _delegate( $dbh, 'quote_identifier', @_ );
}

sub last_insert_id   { return _delegate( shift, 'last_insert_id', @_ ) }
sub tables           { return _delegate( shift, 'tables',         @_ ) }
sub get_info         { return _delegate( shift, 'get_info',       @_ ) }
sub table_info       { return _delegate_sth( shift, 'table_info',       @_ ) }
sub column_info      { return _delegate_sth( shift, 'column_info',      @_ ) }
sub primary_key_info { return _delegate_sth( shift, 'primary_key_info', @_ ) }
sub foreign_key_info { return _delegate_sth( shift, 'foreign_key_info', @_ ) }

sub STORE {
    my ( $dbh, $attr, $val ) = @_;

    # Handle DBI standard attributes
    if ( $attr eq 'AutoCommit' ) {
        $dbh->{patroni_leader_dbh}->{AutoCommit} = $val
          if $dbh->{patroni_leader_dbh};
        $dbh->{patroni_replica_dbh}->{AutoCommit} = $val
          if $dbh->{patroni_replica_dbh}
          && refaddr( $dbh->{patroni_replica_dbh} ) !=
          refaddr( $dbh->{patroni_leader_dbh} );
        $dbh->{AutoCommit} = $val;

        # Turning AutoCommit on commits the open transaction (an aborted
        # one still has to be rolled back explicitly)
        delete $dbh->{patroni_in_txn}
          if $val && !$dbh->{patroni_txn_aborted};
        return 1;
    }

    if ( $attr eq 'Active' ) {
        $dbh->{Active} = $val;
        return 1;
    }

    if ( $attr =~ /^patroni_/ ) {
        $dbh->{$attr} = $val;
        return 1;
    }

    # The "connected" callback runs on each PostgreSQL connection (see
    # DBD::Patroni::_pg_connect), not on our handle
    if ( $attr eq 'Callbacks' && ref $val eq 'HASH' && $val->{connected} ) {
        $val = {%$val};
        delete $val->{connected};
    }

    return $dbh->SUPER::STORE( $attr, $val ) if $DBD::Patroni::OWN_ATTR{$attr};

    # Forward to leader dbh for other attributes
    if ( $dbh->{patroni_leader_dbh} ) {
        $dbh->{patroni_leader_dbh}->{$attr} = $val;
    }

    # Store in our hash for DBI attributes
    $dbh->{$attr} = $val;
    return 1;
}

sub FETCH {
    my ( $dbh, $attr ) = @_;

    if ( $attr =~ /^patroni_/ ) {
        return $dbh->{$attr};
    }

    # Handle DBI standard attributes
    if ( $attr eq 'AutoCommit' ) {
        return $dbh->{AutoCommit};
    }

    if ( $attr eq 'Active' ) {
        return $dbh->{Active};
    }

    return $dbh->SUPER::FETCH($attr) if $DBD::Patroni::OWN_ATTR{$attr};

    # Forward to leader for other common attributes
    if ( $dbh->{patroni_leader_dbh} ) {
        return $dbh->{patroni_leader_dbh}->{$attr}
          if exists $dbh->{patroni_leader_dbh}->{$attr};
    }

    return $dbh->{$attr};
}

sub DESTROY {
    my $dbh = shift;
    $dbh->disconnect if $dbh->FETCH('Active');
}

1;
