#  -*-cperl-*-
#
#  DBD::Patroni::st - Statement class for DBD::Patroni
#
#  Copyright (c) 2025 Xavier Guimard
#
#  You may distribute under the terms of either the GNU General Public
#  License or the Artistic License, as specified in the Perl README file.

package DBD::Patroni::st;

use strict;
use warnings;

use DBD::Patroni;
use Scalar::Util qw(refaddr);

our $VERSION       = '0.05';
our $imp_data_size = 0;

sub execute {
    my ( $sth, @bind ) = @_;
    my $dbh = $sth->{Database};
    $dbh = tied(%$dbh) || $dbh;    # work on the inner database handle

    # The target is decided at execute time: a statement prepared outside a
    # transaction and executed inside one runs on the leader (re-prepared
    # there), and goes back to the replica afterwards
    my $info = $sth->{patroni_sql_info} //=
      DBD::Patroni::_sql_info( $sth->{patroni_statement} );
    my $target =
      DBD::Patroni::db::_target( $dbh, $sth->{patroni_statement}, $info );
    $sth->{patroni_target} = $target;
    _set_active( $sth, 0 );

    return DBD::Patroni::_with_retry(
        $dbh, $target,
        sub {
            my $handle = $dbh->{"patroni_${target}_dbh"};

            # No connection (failed rediscovery): let the retry rediscover
            die DBD::Patroni::_connection_error( undef,
                "no connection to the server ($target)", '08003' )
              unless $handle;

            # Re-prepare the statement if it does not belong to the current
            # connection (reconnection, end of degraded mode...)
            my $real_sth = $sth->{patroni_real_sth};
            unless ( $real_sth
                && $real_sth->{Database}
                && refaddr( $real_sth->{Database} ) == refaddr($handle)
                && $real_sth->{Database}{Active} )
            {
                $real_sth = $handle->prepare( $sth->{patroni_statement},
                    @{ $sth->{patroni_prepare_attr} || [] } );
                unless ($real_sth) {
                    my ( $err, $errstr, $state ) =
                      ( $handle->err, $handle->errstr, $handle->state );
                    die DBD::Patroni::_connection_error( $err, $errstr, $state )
                      if DBD::Patroni::_is_connection_error( $errstr, $state );
                    return DBD::Patroni::_set_err( $sth, $err, $errstr,
                        $state );
                }
                unless ( _rebind( $sth, $real_sth ) ) {
                    return DBD::Patroni::_set_err( $sth, $real_sth->err,
                        $real_sth->errstr, $real_sth->state );
                }
                $sth->{patroni_real_sth} = $real_sth;
            }
            my $rv = $real_sth->execute(@bind);

            # Check for connection errors that need retry
            unless ( defined $rv ) {
                my ( $err, $errstr, $state ) =
                  ( $real_sth->err, $real_sth->errstr, $real_sth->state );
                die DBD::Patroni::_connection_error( $err, $errstr, $state )
                  if DBD::Patroni::_is_connection_error( $errstr, $state );

                # Propagate error to our sth (shared with its dbh)
                DBD::Patroni::_set_err( $sth, $err, $errstr, $state );
            }

            # Copy NUM_OF_FIELDS and Active to our sth for DBI
            if ( $real_sth->{NUM_OF_FIELDS} ) {
                $sth->STORE( 'NUM_OF_FIELDS', $real_sth->{NUM_OF_FIELDS} );
            }
            _set_active( $sth, defined $rv && $real_sth->{Active} );
            return $rv;
        },
        $sth,
        $sth->{patroni_statement},
        $info,
    );
}

# Call a method on the real statement handle and report its error, if
# any, on ours (the DBD::Pg handles never raise nor print errors).
sub _delegate {
    my ( $sth, $method, @args ) = @_;
    my $real_sth = $sth->{patroni_real_sth} or return;
    my @result =
      wantarray
      ? $real_sth->$method(@args)
      : scalar $real_sth->$method(@args);
    if ( $real_sth->err ) {
        return DBD::Patroni::_set_err( $sth, $real_sth->err,
            $real_sth->errstr, $real_sth->state );
    }
    return wantarray ? @result : $result[0];
}

# Keep our Active flag in line with the real statement (DBI relies on it,
# e.g. fetchall_arrayref with a row count)
sub _set_active {
    my ( $sth, $active ) = @_;
    $active = $active ? 1 : 0;
    $sth->STORE( 'Active', $active )
      if ( $sth->FETCH('Active') ? 1 : 0 ) != $active;
    return;
}

# Rows go through our own field buffer (_set_fbav), so that columns bound
# with bind_col/bind_columns on our handle (handled by DBI) survive the
# re-preparation of the real statement after a reconnection.
sub fetch {
    my $sth = shift;
    my $row = _delegate( $sth, 'fetchrow_arrayref' );
    unless ($row) {
        _set_active( $sth, 0 );
        return;
    }
    return $sth->_set_fbav($row);
}
*fetchrow_arrayref = \&fetch;

sub fetchrow_array {
    my $sth = shift;
    my $row = fetch($sth) or return;
    return @$row;
}

# Bulk fetches are delegated to the real statement when no column is bound
# on ours (much faster than row by row); otherwise DBI's generic versions,
# built on fetch, are used. fetchall_hashref always uses DBI's.
sub fetchall_arrayref {
    my ( $sth, $slice, @rest ) = @_;
    return $sth->SUPER::fetchall_arrayref( $slice, @rest )
      if $sth->{patroni_bound_cols} || ref $slice eq 'HASH';
    my $rows     = _delegate( $sth, 'fetchall_arrayref', $slice, @rest );
    my $real_sth = $sth->{patroni_real_sth};
    _set_active( $sth, $real_sth && $real_sth->{Active} );
    return $rows;
}

sub fetchrow_hashref {
    my ( $sth, $name ) = @_;
    return $sth->SUPER::fetchrow_hashref($name) if $sth->{patroni_bound_cols};
    my $row = _delegate( $sth, 'fetchrow_hashref',
        $name // $sth->FETCH('FetchHashKeyName') // 'NAME' );
    my $real_sth = $sth->{patroni_real_sth};
    _set_active( $sth, $real_sth && $real_sth->{Active} );
    return $row;
}

sub bind_col {
    my $sth = shift;
    $sth->{patroni_bound_cols} = 1;
    return $sth->SUPER::bind_col(@_);
}

sub finish {
    my $sth = shift;
    _set_active( $sth, 0 );
    return 1 unless $sth->{patroni_real_sth};
    return _delegate( $sth, 'finish' );
}

# rows() keeps the previous error state in DBI and DBD::Pg shares it with
# the connection: do not copy it (it may belong to another statement)
sub rows {
    my $sth = shift;
    return -1 unless $sth->{patroni_real_sth};
    return $sth->{patroni_real_sth}->rows;
}

# Parameters bound with bind_param/bind_param_inout are recorded, to be
# bound again on the real statement when it is re-prepared.
sub bind_param {
    my ( $sth, $param, @args ) = @_;
    my $rv = _delegate( $sth, 'bind_param', $param, @args ) or return;
    $sth->{patroni_binds}{$param} = [ 'bind_param', $param, @args ];
    return $rv;
}

sub bind_param_inout {
    my ( $sth, $param, @args ) = @_;
    my $rv = _delegate( $sth, 'bind_param_inout', $param, @args ) or return;
    $sth->{patroni_binds}{$param} = [ 'bind_param_inout', $param, @args ];
    return $rv;
}

# Bind the recorded parameters on a newly prepared real statement handle
sub _rebind {
    my ( $sth, $real_sth ) = @_;
    my $binds = $sth->{patroni_binds} or return 1;
    my @params =
      sort { ( $a =~ /^\d+$/ && $b =~ /^\d+$/ ) ? $a <=> $b : $a cmp $b }
      keys %$binds;
    for my $param (@params) {
        my ( $method, @args ) = @{ $binds->{$param} };
        $real_sth->$method(@args) or return 0;
    }
    return 1;
}

sub STORE {
    my ( $sth, $attr, $val ) = @_;

    if ( $attr =~ /^patroni_/ ) {
        $sth->{$attr} = $val;
        return 1;
    }

    return $sth->SUPER::STORE( $attr, $val );
}

sub FETCH {
    my ( $sth, $attr ) = @_;

    if ( $attr =~ /^patroni_/ ) {
        return $sth->{$attr};
    }

    # Delegate to real sth for common attributes
    if ( $sth->{patroni_real_sth} ) {
        my $real_sth = $sth->{patroni_real_sth};
        if ( $attr eq 'NAME' || $attr eq 'NAME_lc' || $attr eq 'NAME_uc' ) {
            return $real_sth->{$attr};
        }
        if ( $attr eq 'TYPE' || $attr eq 'PRECISION' || $attr eq 'SCALE' ) {
            return $real_sth->{$attr};
        }
        if ( $attr eq 'NULLABLE' || $attr eq 'NUM_OF_FIELDS' ) {
            return $real_sth->{$attr};
        }
        if ( $attr eq 'NUM_OF_PARAMS' ) {
            return $real_sth->{$attr};
        }
    }

    return $sth->SUPER::FETCH($attr);
}

sub DESTROY {
    my $sth = shift;
    eval { $sth->STORE( 'Active', 0 ) if $sth->FETCH('Active') };
    $sth->{patroni_real_sth}->finish if $sth->{patroni_real_sth};
}

1;
