#  -*-cperl-*-
#
#  DBD::Patroni::dr - Driver class for DBD::Patroni
#
#  Copyright (c) 2025 Xavier Guimard
#
#  You may distribute under the terms of either the GNU General Public
#  License or the Artistic License, as specified in the Perl README file.

package DBD::Patroni::dr;

use strict;
use warnings;

use DBI;
use DBD::Patroni;

our $VERSION       = '0.05';
our $imp_data_size = 0;

sub connect {
    my ( $drh, $dsn, $user, $pass, $attr ) = @_;

    $attr //= {};

    # Parse DSN for Patroni parameters
    my ( $clean_dsn, $dsn_params ) = DBD::Patroni::_parse_dsn($dsn);
    $dsn = $clean_dsn;

    # Extract Patroni-specific attributes (attr takes precedence over DSN)
    my $patroni_url = delete $attr->{patroni_url} // $dsn_params->{patroni_url};
    my $patroni_lb  = delete $attr->{patroni_lb}  // $dsn_params->{patroni_lb}
      // 'round_robin';
    my $patroni_timeout = delete $attr->{patroni_timeout}
      // $dsn_params->{patroni_timeout} // 3;

    # Extract SSL options for Patroni API (not for DBD::Pg)
    my $patroni_ssl_verify = delete $attr->{patroni_ssl_verify}
      // $dsn_params->{patroni_ssl_verify};
    my $patroni_ssl_ca_file = delete $attr->{patroni_ssl_ca_file}
      // $dsn_params->{patroni_ssl_ca_file};
    my $patroni_ssl_cert_file = delete $attr->{patroni_ssl_cert_file}
      // $dsn_params->{patroni_ssl_cert_file};
    my $patroni_ssl_key_file = delete $attr->{patroni_ssl_key_file}
      // $dsn_params->{patroni_ssl_key_file};

    # Driver-level cluster discovery cache (opt-in, disabled by default).
    my $patroni_shared_cache_raw = delete $attr->{patroni_shared_cache}
      // $dsn_params->{patroni_shared_cache};
    my $patroni_shared_cache =
      defined($patroni_shared_cache_raw)
      ? ( $patroni_shared_cache_raw =~ /^(1|yes|on|true)$/i ? 1 : 0 )
      : 0;
    my $patroni_cache_ttl = delete $attr->{patroni_cache_ttl}
      // $dsn_params->{patroni_cache_ttl} // 30;

    # Build SSL options hash for _discover_cluster
    my %ssl_opts;
    if ( defined $patroni_ssl_verify ) {

        # Accept 0, 1, 'no', 'yes', 'off', 'on', 'false', 'true'
        $ssl_opts{verify} =
          ( $patroni_ssl_verify =~ /^(1|yes|on|true)$/i ) ? 1 : 0;
    }
    $ssl_opts{ca_file}   = $patroni_ssl_ca_file   if $patroni_ssl_ca_file;
    $ssl_opts{cert_file} = $patroni_ssl_cert_file if $patroni_ssl_cert_file;
    $ssl_opts{key_file}  = $patroni_ssl_key_file  if $patroni_ssl_key_file;

    unless ($patroni_url) {
        return _connect_failed( $drh, 'patroni_url is required' );
    }

    # Validate parameters before any network access
    unless ( $patroni_cache_ttl =~ /\A\d+\z/ ) {
        return _connect_failed( $drh,
"patroni_cache_ttl must be a non-negative integer (got '$patroni_cache_ttl')"
        );
    }
    if ( $ssl_opts{cert_file} xor $ssl_opts{key_file} ) {
        return _connect_failed( $drh,
'patroni_ssl_cert_file and patroni_ssl_key_file must be provided together'
        );
    }

    # Capture the user-supplied host/port (if any) before _build_dsn rewrites
    # them — this is what we fall back to when cluster discovery fails.
    my ( $fallback_host, $fallback_port ) =
      DBD::Patroni::_extract_host_port($dsn);

    my %config = (
        dsn                  => $dsn,
        user                 => $user,
        pass                 => $pass,
        attr                 => $attr,
        patroni_url          => $patroni_url,
        patroni_lb           => $patroni_lb,
        patroni_timeout      => $patroni_timeout,
        patroni_ssl_opts     => \%ssl_opts,
        patroni_shared_cache => $patroni_shared_cache,
        patroni_cache_ttl    => $patroni_cache_ttl,
        fallback_host        => $fallback_host,
        fallback_port        => $fallback_port,
    );

    # Discover cluster (optionally via the driver-level shared cache) and
    # connect to leader/replica, or to the DSN host if Patroni is unreachable
    my ( $conn, $error ) =
      DBD::Patroni::_connect_cluster( \%config, allow_fallback => 1 );
    return _connect_failed( $drh, $error ) unless $conn;

    # Create the DBI database handle
    my ( $outer, $dbh ) = DBI::_new_dbh(
        $drh,
        {
            Name => $dsn,
        }
    );

    # Store our private data
    $dbh->{patroni_config} = \%config;
    DBD::Patroni::db::_install_connections( $dbh, $conn );

    # Copy attributes from leader handle
    $dbh->STORE( Active     => 1 );
    $dbh->STORE( AutoCommit => $conn->{leader_dbh}{AutoCommit} );

    return $outer;
}

# Report a connect() failure: $DBD::Patroni::errstr and $DBI::errstr
sub _connect_failed {
    my ( $drh, $msg ) = @_;
    $drh->set_err( $DBI::stderr, $msg );
    $DBD::Patroni::errstr = $msg;
    return;
}

sub data_sources {
    return ("dbi:Patroni:");
}

sub disconnect_all { }

sub DESTROY { }

1;
