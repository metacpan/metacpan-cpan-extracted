use strict;
use Test::More;
use IO::Select;
use IO::String;
use Lemonldap::NG::Common::Session;
use Time::Fake;

BEGIN {
    require 't/test-lib.pm';
    require 't/pubsub.pm';
}

SKIP: {
    eval {
        require Protocol::WebSocket::Client;
        require Protocol::WebSocket::Frame;
        require Protocol::WebSocket::Handshake::Server;
        require IPC::Run;
    };
    skip( 'Missing test dependencies', 1 ) if $@;

    &startPubsub;
    my $client = LLNG::Manager::Test->new( {
            ini => {
                messageBroker        => '::Web',
                messageBrokerOptions => {
                    server => "localhost:" . $main::pubsubPort,
                    token  => $main::pubsubToken,
                },
            }
        }
    );
    my $pub;
    ok(
        $pub = Lemonldap::NG::Common::MessageBroker::Web->new( {
                messageBrokerOptions => {
                    server => "localhost:" . $main::pubsubPort,
                    token  => $main::pubsubToken,
                },
            },
            $client->p->logger,
        ),
        'Local publisher'
    );

    # Simple test to verify that unlog is well propagated inside portal
    subtest "Simple login/logout" => sub {
        my $id = $client->login('dwho');
        $client->logout($id);
    };

    # Test to verify that cache is cleaned when an unlog event is read
    # from pub/sub
    subtest "External logout" => sub {
        my $id = $client->login('dwho');
        ok(
            unlink(
                $client->ini->{globalStorageOptions}->{Directory} . '/'
                  . ( $ENV{LLNG_HASHED_SESSION_STORE} ? id2storage($id) : $id )
            ),
            'Delete session from global storage'
        );
        my $sd = $client->ini->{globalStorageOptions}->{Directory};
        note "Push unlog event";
        $pub->publish( 'llng_events', { action => 'unlog', id => $id } );
        Time::Fake->offset('+6s');
        my $res;
        ok( $res = $client->_get( '/', cookie => "lemonldap=$id" ),
            'Try / after 6 seconds' );
        expectReject($res);
    };

    # Test to verify that:
    #  - unlog event only unlog the good id
    #  - session destroyed without event still exist in cache
    subtest "External logout with 2 ids" => sub {
        my $id  = $client->login('dwho');
        my $id2 = $client->login('french');
        ok(
            unlink(
                $client->ini->{globalStorageOptions}->{Directory} . '/'
                  . ( $ENV{LLNG_HASHED_SESSION_STORE} ? id2storage($id) : $id )
            ),
            'Delete session from global storage'
        );
        my $sd = $client->ini->{globalStorageOptions}->{Directory};
        note "Push unlog event";
        $pub->publish( 'llng_events', { action => 'unlog', id => $id } );

        # 6+6 because time already updated to +6
        Time::Fake->offset('+12s');
        my $res;
        ok( $res = $client->_get( '/', cookie => "lemonldap=$id" ),
            'Try / after 6 seconds' );
        expectReject($res);
        ok(
            unlink(
                $client->ini->{globalStorageOptions}->{Directory} . '/'
                  . (
                    $ENV{LLNG_HASHED_SESSION_STORE} ? id2storage($id2) : $id2
                  )
            ),
            'Delete session from global storage'
        );
        Time::Fake->offset('+18s');
        ok(
            $res = $client->_get( '/', cookie => "lemonldap=$id2" ),
            'Try with unlogged user without event (still in cache)'
        );
        expectOK($res);
    };

    # Test to verify that subscribe channels are kept after Redis restart
    # from pub/sub
    subtest "Reconnect after server crash" => sub {
        my $id = $client->login('dwho');
        &stopPubsub;
        sleep 2;
        &startPubsub;
        my $res;
        Time::Fake->offset('+24s');
        ok( $res = $client->_get( '/', cookie => "lemonldap=$id" ),
            'Reinit websocket connection' );
        expectAuthenticatedAs( $res, 'dwho' );
        ok(
            unlink(
                $client->ini->{globalStorageOptions}->{Directory} . '/'
                  . ( $ENV{LLNG_HASHED_SESSION_STORE} ? id2storage($id) : $id )
            ),
            'Delete session from global storage'
        );
        my $sd = $client->ini->{globalStorageOptions}->{Directory};
        note "Push unlog event";
        $pub->publish( 'llng_events', { action => 'unlog', id => $id } );
        Time::Fake->offset('+30s');
        ok( $res = $client->_get( '/', cookie => "lemonldap=$id" ),
            'Try / after 6 seconds' );
        expectReject($res);
    };

    # Clients that don't send their request must not freeze the server (#3829)
    subtest "Idle clients don't block the server" => sub {
        my $id = $client->login('dwho');

        my $connect = sub {
            IO::Socket::INET->new(
                PeerAddr => 'localhost',
                PeerPort => $main::pubsubPort,
                Proto    => 'tcp',
            );
        };

        # Client that sends one byte, then nothing
        ok( my $idle = $connect->(), 'Idle client connected' );
        $idle->syswrite('G');

        # Publisher that doesn't send the announced body
        ok( my $slow = $connect->(), 'Slow publisher connected' );
        $slow->syswrite( "POST /publish HTTP/1.1\r\n"
              . "Authorization: Bearer $main::pubsubToken\r\n"
              . "Content-Length: 100\r\n\r\n{" );

        ok(
            unlink(
                $client->ini->{globalStorageOptions}->{Directory} . '/'
                  . ( $ENV{LLNG_HASHED_SESSION_STORE} ? id2storage($id) : $id )
            ),
            'Delete session from global storage'
        );

        # Publish without waiting forever if the server is stuck
        my $body = JSON::to_json(
            { channel => 'llng_events', action => 'unlog', id => $id } );
        ok( my $sock = $connect->(), 'Publisher connected' );
        $sock->syswrite( "POST /publish HTTP/1.1\r\n"
              . "Authorization: Bearer $main::pubsubToken\r\n"
              . 'Content-Length: '
              . length($body)
              . "\r\n\r\n$body" );
        my $resp = '';
        my $sel  = IO::Select->new($sock);
        while ( $sel->can_read(3) ) {
            last unless $sock->sysread( my $buf, 4096 );
            $resp .= $buf;
        }
        like( $resp, qr{^HTTP/1.1 200}, 'Message published' )
          or explain $resp;

        Time::Fake->offset('+36s');
        my $res;
        ok( $res = $client->_get( '/', cookie => "lemonldap=$id" ),
            'Try / after 6 seconds' );
        expectReject($res);
        close $_ for ( $idle, $slow, $sock );
    };

    # The server is still down when the client reconnects: it tries again
    # later
    subtest "Reconnect when the server comes back" => sub {
        my $id = $client->login('dwho');
        &stopPubsub;
        Time::Fake->offset('+50s');
        my $res;
        ok( $res = $client->_get( '/', cookie => "lemonldap=$id" ),
            'Request while the server is down' );
        expectAuthenticatedAs( $res, 'dwho' );
        &startPubsub;
        Time::Fake->offset('+70s');
        ok( $res = $client->_get( '/', cookie => "lemonldap=$id" ),
            'Request when the server is back' );
        expectAuthenticatedAs( $res, 'dwho' );
        ok(
            unlink(
                $client->ini->{globalStorageOptions}->{Directory} . '/'
                  . ( $ENV{LLNG_HASHED_SESSION_STORE} ? id2storage($id) : $id )
            ),
            'Delete session from global storage'
        );
        note "Push unlog event";
        $pub->publish( 'llng_events', { action => 'unlog', id => $id } );
        Time::Fake->offset('+80s');
        ok( $res = $client->_get( '/', cookie => "lemonldap=$id" ),
            'Try / after 10 seconds' );
        expectReject($res);
    };

    # Messages may be lost after a failed attempt, not after a first
    # successful connection (#3940)
    subtest "Messages lost after a failed attempt" => sub {
        my $opts = {
            messageBrokerOptions => {
                server => "localhost:" . $main::pubsubPort,
                token  => $main::pubsubToken,
            },
        };
        my $broker = Lemonldap::NG::Common::MessageBroker::Web->new( $opts,
            $client->p->logger );
        $broker->subscribe('test');
        ok( $broker->{connected},   'Connected at the first attempt' );
        ok( !$broker->lostMessages, 'Nothing lost' );
        &stopPubsub;
        $broker = Lemonldap::NG::Common::MessageBroker::Web->new( $opts,
            $client->p->logger );
        $broker->subscribe('test');
        ok( !$broker->{connected},  'First attempt failed' );
        ok( !$broker->lostMessages, 'Not connected: nothing reported' );
        &startPubsub;
        $broker->{nextTry} = 0;
        $broker->getNextMessage('test');
        ok( $broker->{connected},   'Connected when the server is back' );
        ok( $broker->lostMessages,  'Messages may have been lost' );
        ok( !$broker->lostMessages, 'Reported once' );
    };

    # Unreachable server: the messages already received are still returned,
    # and the attempts are more and more spaced out (#3941)
    subtest "Unreachable server" => sub {
        my $broker = Lemonldap::NG::Common::MessageBroker::Web->new( {
                messageBrokerOptions =>
                  { server => 'localhost:' . main::freePort() }
            },
            $client->p->logger,
        );
        $broker->subscribe('test');
        ok( !$broker->{connected}, 'Not connected' );
        push @{ $broker->{messages}{test} }, { action => 'buffered' };
        my $msg = $broker->getNextMessage('test');
        is( $msg && $msg->{action},
            'buffered', 'Message already received returned' );
        my @delays = ( $broker->{retryDelay} );
        for ( 1 .. 6 ) {
            $broker->{nextTry} = 0;
            $broker->getNextMessage('test');
            push @delays, $broker->{retryDelay};
        }
        is_deeply(
            \@delays,
            [ 10, 20, 40, 80, 160, 300, 300 ],
            'Attempts spaced out up to 5 minutes'
        );
    };

    # Server certificate is verified unless SSL_verify_mode is 0 (#3830)
    subtest "TLS certificate verification" => sub {
        eval { require IO::Socket::SSL::Utils };
        plan skip_all => 'IO::Socket::SSL::Utils not available' if $@;

        my $dir = File::Temp::tempdir( CLEANUP => 1 );

        # Time::Fake is used above: make certificates valid from yesterday
        my $notBefore = time - 86400;
        my ( $caCert, $caKey ) = IO::Socket::SSL::Utils::CERT_create(
            CA         => 1,
            not_before => $notBefore,
            subject    => { commonName => 'Test CA' },
        );
        my ( $cert, $key ) = IO::Socket::SSL::Utils::CERT_create(
            issuer          => [ $caCert, $caKey ],
            purpose         => 'server',
            not_before      => $notBefore,
            subject         => { commonName => 'localhost' },
            subjectAltNames => [ [ DNS => 'localhost' ] ],
        );
        IO::Socket::SSL::Utils::PEM_cert2file( $caCert, "$dir/ca.pem" );
        IO::Socket::SSL::Utils::PEM_cert2file( $cert,   "$dir/cert.pem" );
        IO::Socket::SSL::Utils::PEM_key2file( $key, "$dir/key.pem" );
        &stopPubsub;
        &startPubsub(
            '--cert' => "$dir/cert.pem",
            '--key'  => "$dir/key.pem"
        );

        our @errors;
        {

            package t::BrokerLogger;
            sub new      { bless {}, shift }
            sub error    { push @main::errors, $_[1] }
            sub AUTOLOAD { }
        }

        my $test = sub {
            my ( $host, %opts ) = @_;
            @errors = ();
            my $lwpSslOpts = delete $opts{lwpSslOpts} // {};
            my %orig       = %$lwpSslOpts;
            my $conf       = { lwpSslOpts => $lwpSslOpts };
            my $broker     = Lemonldap::NG::Common::MessageBroker::Web->new( {
                    %$conf,
                    messageBrokerOptions => {
                        server => "https://$host:" . $main::pubsubPort,
                        token  => $main::pubsubToken,
                        %opts,
                    },
                },
                t::BrokerLogger->new,
            );
            $broker->subscribe('test');
            $broker->publish( 'test', { action => 'tlstest' } );
            my $msg;

            if ( $broker->{connected} ) {
                for ( 1 .. 30 ) {
                    last if $msg = $broker->getNextMessage('test');
                    usleep 100000;
                }
            }
            is_deeply( $conf->{lwpSslOpts}, \%orig, 'lwpSslOpts not modified' );
            return ( $broker->{connected}, $msg );
        };

        my ( $connected, $msg ) = $test->('localhost');
        ok( !$connected, 'Self-signed certificate rejected by default' );
        ok( ( grep { /SSL error/ } @errors ),     'Subscribe error logged' );
        ok( ( grep { /publish error/ } @errors ), 'Publish error logged' );

        ( $connected, $msg ) =
          $test->( 'localhost', SSL_ca_file => "$dir/ca.pem" );
        ok( $connected, 'Certificate accepted with SSL_ca_file' );
        is( $msg->{action}, 'tlstest', 'Message received' );

        ( $connected, $msg ) =
          $test->( '127.0.0.1', SSL_ca_file => "$dir/ca.pem" );
        ok( !$connected, 'Certificate rejected for a different host name' );

        ( $connected, $msg ) = $test->( '127.0.0.1', SSL_verify_mode => 0 );
        ok( $connected, 'Certificate accepted with SSL_verify_mode = 0' );
        is( $msg->{action}, 'tlstest', 'Message received' );

        # lwpSslOpts are used too
        ( $connected, $msg ) = $test->( 'localhost',
            lwpSslOpts => { SSL_ca_file => "$dir/ca.pem" } );
        ok( $connected, 'Certificate accepted with lwpSslOpts/SSL_ca_file' );
        is( $msg->{action}, 'tlstest', 'Message received' );

        ( $connected, $msg ) = $test->(
            '127.0.0.1',
            lwpSslOpts => { SSL_verify_mode => 0, verify_hostname => 0 }
        );
        ok( $connected,
            'Certificate accepted with lwpSslOpts/SSL_verify_mode = 0' );
        is( $msg->{action}, 'tlstest', 'Message received' );

        # messageBrokerOptions override lwpSslOpts
        ( $connected, $msg ) = $test->(
            'localhost',
            lwpSslOpts      => { SSL_verify_mode => 0 },
            SSL_verify_mode => 1,
        );
        ok( !$connected, 'messageBrokerOptions override lwpSslOpts' );
    };
    eval { &stopPubsub };
}

clean_sessions();
done_testing();
