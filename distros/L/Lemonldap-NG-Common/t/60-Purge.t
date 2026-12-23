use warnings;
use strict;

use Test::More;
use Time::Fake;
use DBI;
use t::TestLogger;
BEGIN { use_ok('Lemonldap::NG::Common::Session') }

use File::Temp;
my $dir = File::Temp::tempdir( "sessionsXXXXXX", DIR => "t/", CLEANUP => 1 );
mkdir("$dir/global");
mkdir("$dir/global-lock");
mkdir("$dir/saml");
mkdir("$dir/saml-lock");
mkdir("$dir/persistent");
mkdir("$dir/persistent-lock");

my $conf = {
    logLevel           => "info",
    timeout            => '5000',
    samlStorage        => "Apache::Session::File",
    samlStorageOptions => {
        Directory     => "$dir/saml",
        LockDirectory => "$dir/saml-lock",
    },
    persistentStorage        => "Apache::Session::File",
    persistentStorageOptions => {
        Directory     => "$dir/persistent",
        LockDirectory => "$dir/persistent-lock",
    },
    globalStorage        => "Apache::Session::File",
    globalStorageOptions => {
        Directory     => "$dir/global",
        LockDirectory => "$dir/global-lock",
    },
};

sub _sum {
    my $sum = 0;
    map { $sum += $_ } @_;
    return $sum;
}

# Helper method to create sessions
sub _storeSession {
    my ( $backend, $kind, $name, $creation_time, $last_seen ) = @_;

    my $session = Lemonldap::NG::Common::Session->new( {
            storageModule        => $conf->{"${backend}Storage"},
            storageModuleOptions => $conf->{"${backend}StorageOptions"},
            kind                 => $kind,
            info                 => {
                _utime => $creation_time,
                ( $last_seen ? ( _lastSeen => $last_seen, ) : () ),
                name => $name,
            },
        }

    );
}

# Helper method to create OIDC refresh token sessions
sub _storeRtSession {
    my ( $backend, $client_id, $last_update, $name ) = @_;

    Lemonldap::NG::Common::Session->new( {
            storageModule        => $conf->{"${backend}Storage"},
            storageModuleOptions => $conf->{"${backend}StorageOptions"},
            kind                 => 'OIDCI',
            info                 => {
                _type         => 'refresh_token',
                _oidcRtUpdate => $last_update,
                _utime        => 10000,
                client_id     => $client_id,
                name          => $name,
            },
        }
    );
}

# Helper to cleanup all sessions
sub _cleanSessions {
    unlink glob "$dir/*/*";
}

# Helper to get all sessions
sub _getSessionsNames {
    my ($backend) = @_;
    my $sessions =
      Lemonldap::NG::Common::Apache::Session->get_key_from_all_sessions( {
            %{ $conf->{"${backend}StorageOptions"} },
            backend => $conf->{"${backend}Storage"},
        },
        "name"
      );
    return [ sort map { $sessions->{$_}->{name} } keys %$sessions ];
}

sub _test_purge {
    my ( $time, $extra_conf, $creation_opts, $purge_opts ) = @_;
    $extra_conf    //= {};
    $creation_opts //= [];
    $purge_opts    //= [];

    my $logger = t::TestLogger->new;
    my $purge  = Lemonldap::NG::Common::Session::Purge->new(
        conf   => { %$conf, %$extra_conf },
        logger => $logger,
        @$creation_opts
    );
    Time::Fake->offset($time);
    my $result = $purge->purge(@$purge_opts);

    # Check result
    ok( $result->{success}, "Function returns success" );

    # Consistency checks in stats
    my $total = delete $result->{stats}->{total};
    my $sum_time =
      _sum( map { $_->{duration_u} } values %{ $result->{stats} } );
    my $sum_errors = _sum( map { $_->{errors} } values %{ $result->{stats} } );
    my $sum_purged = _sum( map { $_->{purged} } values %{ $result->{stats} } );

    is( $result->{errors}, $total->{errors},
        'result.errors == result.stats.total.errors' );
    is( $sum_errors, $total->{errors},
        'sum(result.stats.*.errors) == result.stats.total.errors' );

    is( $result->{purged}, $total->{purged},
        'result.purged == result.stats.total.purged' );
    is( $sum_purged, $total->{purged},
        'sum(result.stats.*.purged) == result.stats.total.purged' );

    cmp_ok( $sum_time, "<=", $total->{duration_u},
        'sum(result.stats.*.duration_u) <= result.stats.total.duration_u' );

    # Log sent at info level
    $logger->contains( "info", qr/Session purge completed/ );
    return $result;
}

use_ok('Lemonldap::NG::Common::Session::Purge');

subtest "Purge with no timeoutActivity" => sub {
    _cleanSessions;
    _storeSession( "global", "SSO", "a", 10000 );
    _storeSession( "global", "SSO", "b", 12000 );

    _test_purge(16000);
    is_deeply( _getSessionsNames("global"),
        ["b"], "Session b is recent enough to survive" );

    _test_purge(20000);
    is_deeply( _getSessionsNames("global"), [], "No sessions remaining" );
};

subtest "Purge with timeoutActivity" => sub {
    _cleanSessions;

    # Old session, with recent activity
    _storeSession( "global", "SSO", "a", 10000, 15500 );

    # Old session, without recent activity
    _storeSession( "global", "SSO", "b", 10000, 11000 );

    # Recent session, without recent activity
    _storeSession( "global", "SSO", "c", 12000, 13000 );

    # Recent session, with recent activity
    _storeSession( "global", "SSO", "d", 12000, 15500 );

    _test_purge( 16000, { timeoutActivity => 1000 } );
    is_deeply( _getSessionsNames("global"),
        ["d"], "Only session d is recent enough to survive" );

    _test_purge( 17000, { timeoutActivity => 1000 } );
    is_deeply( _getSessionsNames("global"), [], "No sessions remaining" );
};

subtest "Multiple types in same backend" => sub {
    _cleanSessions;

    # Old SSO session
    _storeSession( "global", "SSO", "a", 10000 );

    # Recent SSO session
    _storeSession( "global", "SSO", "b", 12000 );

    # Old SAML session
    _storeSession( "global", "SAML", "sa", 10000 );

    # Recent SAML session
    _storeSession( "global", "SAML", "sb", 12000 );

    # Old persistent session
    _storeSession( "global", "Persistent", "pa", 10000 );

    # Recent persistent session
    _storeSession( "global", "Persistent", "pb", 12000 );

    _test_purge(16000);
    is_deeply(
        _getSessionsNames("global"),
        [ "b", "pa", "pb", "sb" ],
        "Only recent SSO/SAML sessions and all psessions"
    );

};
subtest "Multiple backends" => sub {
    _cleanSessions;

    # Old SSO session
    _storeSession( "global", "SSO", "a", 10000 );

    # Recent SSO session
    _storeSession( "global", "SSO", "b", 12000 );

    # Old SAML session
    _storeSession( "saml", "SAML", "sa", 10000 );

    # Recent SAML session
    _storeSession( "saml", "SAML", "sb", 12000 );

    # Old persistent session
    _storeSession( "persistent", "Persistent", "pa", 10000 );

    # Recent persistent session
    _storeSession( "persistent", "Persistent", "pb", 12000 );

    _test_purge(16000);
    is_deeply( _getSessionsNames("global"),
        ["b"], "Only SSO session b remains" );
    is_deeply( _getSessionsNames("saml"),
        ["sb"], "Only SAML session sb remains" );
    is_deeply(
        _getSessionsNames("persistent"),
        [ "pa", "pb" ],
        "Both psessions remain"
    );

};

subtest "Broken deleteIfLowerThan still falls back to GKFAS" => sub {
    _cleanSessions;
    _storeSession( "global", "SSO", "a", 10000 );
    _storeSession( "global", "SSO", "b", 12000 );

    my $dILT_called = 0;
    no warnings 'once';
    local *Apache::Session::File::deleteIfLowerThan = sub {
        $dILT_called = 1;
        return 0;
    };

    _test_purge(16000);

    is( $dILT_called, 1, "deleteIfLowerThan was called but failed" );
    is_deeply( _getSessionsNames("global"),
        ["b"], "Session b is recent enough to survive" );

    _test_purge(20000);
    is_deeply( _getSessionsNames("global"), [], "No sessions remaining" );
};

subtest "Forced removal of File sessions reports unlink failures" => sub {
    _cleanSessions;
    my $logger = t::TestLogger->new;
    my $purge  = Lemonldap::NG::Common::Session::Purge->new(
        conf   => $conf,
        logger => $logger,
        force  => 1,
    );
    my $options = { %{ $conf->{globalStorageOptions} },
        backend => $conf->{globalStorage}, };

    # A regular file is removed, a directory cannot be unlinked
    my $dirOpts = $conf->{globalStorageOptions};
    open my $fh, '>', "$dirOpts->{Directory}/removable" or die $!;
    close $fh;
    mkdir "$dirOpts->{Directory}/notremovable" or die $!;

    my $stats = { nb_error => { SSO => 2 } };
    $purge->_cleanup_errors( 'SSO', $options, $stats,
        [ 'removable', 'notremovable' ] );

    ok( !-e "$dirOpts->{Directory}/removable", 'Session file removed' );
    is( $stats->{nb_error}->{SSO}, 1, 'Only the removed session is uncounted' );
    ok( (
            grep { /^Session removable removed with force$/ }
              @{ $logger->{_logs}->{warn} || [] }
        ),
        'Removal logged'
    );
    ok( (
            grep { /^Unable to remove session notremovable/ }
              @{ $logger->{_logs}->{error} || [] }
        ),
        'Failure logged as an error'
    );
    ok( !( grep { /notremovable/ } @{ $logger->{_logs}->{warn} || [] } ),
        'Failure not reported as removed' );
    rmdir "$dirOpts->{Directory}/notremovable";
};

subtest "Purge falls back to searchLt wrapper without searchLt backend" => sub {
    _cleanSessions;
    _storeRtSession( "global", "rpid", 10000, "rt" );

    my $dILT_called = 0;
    no warnings 'once';
    local *Apache::Session::File::deleteIfLowerThan = sub {
        $dILT_called++;
        return ( 1, 0 );
    };

    _test_purge(
        16000,
        {
            oidcRPMetaDataOptions => {
                rp => {
                    oidcRPMetaDataOptionsClientID   => 'rpid',
                    oidcRPMetaDataOptionsRtActivity => 1000,
                },
            },
        }
    );

    cmp_ok( $dILT_called, '>', 0, "deleteIfLowerThan was called" );
    is_deeply( _getSessionsNames("global"),
        [], "Expired refresh token has been purged" );
};

subtest "Minimum refresh token activity timeout is used" => sub {
    _cleanSessions;

    # Several RPs with different timeouts: the result must not depend on the
    # hash order
    my %rpActivity = (
        rpShort => {
            oidcRPMetaDataOptionsClientID   => 'short',
            oidcRPMetaDataOptionsRtActivity => 1000,
        },
        rpLong => {
            oidcRPMetaDataOptionsClientID   => 'long',
            oidcRPMetaDataOptionsRtActivity => 5000,
        },
        rpLast => {
            oidcRPMetaDataOptionsClientID   => 'last',
            oidcRPMetaDataOptionsRtActivity => 2000,
        },
    );

    # At time 16000, 'short' and 'last' refresh tokens are expired
    # while 'long' is still valid
    _storeRtSession( "global", "short", 14500, "short" );
    _storeRtSession( "global", "long",  14500, "long" );
    _storeRtSession( "global", "last",  13500, "last" );

    no warnings 'once';
    local *Apache::Session::File::deleteIfLowerThan =
      sub { return ( 1, 0 ) };

    _test_purge( 16000, { oidcRPMetaDataOptions => \%rpActivity } );

    is_deeply( _getSessionsNames("global"),
        ["long"], "Only the unexpired refresh token remains" );
};

subtest "Force deletion handles MariaDBJSON, Patroni and SQLite" => sub {
    my $purge = Lemonldap::NG::Common::Session::Purge->new(
        conf   => {%$conf},
        logger => t::TestLogger->new,
        force  => 1,
    );

    no warnings 'once';
    foreach my $backend (
        qw(
        Apache::Session::Browseable::MariaDBJSON
        Apache::Session::Browseable::Patroni
        Apache::Session::SQLite
        Apache::Session::Browseable::SQLite
        )
      )
    {
        my $connected = 0;
        local *DBI::connect_cached =
          sub { $connected = 1; die "DBI connected\n"; };

        eval {
            $purge->_cleanup_errors( "global",
                { backend => $backend, DataSource => "dbi:fake:" },
                { nb_error => { global => 1 } }, ['id'] );
        };

        ok( $connected, "$backend is handled by force deletion" );
    }
};

done_testing();
