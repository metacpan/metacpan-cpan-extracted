use warnings;
use Test::More;
use strict;
use IO::String;
use Plack::Response;

require 't/test-lib.pm';

my $client = LLNG::Manager::Test->new( {
        ini => {
            logLevel                => 'error',
            useSafeJail             => 1,
            stayConnected           => '$env->{REMOTE_ADDR} eq "127.0.0.1"',
            loginHistoryEnabled     => 1,
            securedCookie           => 1,
            stayConnectedTimeout    => 1000,
            stayConnectedCookieName => 'llngpersistent',
            portalMainLogo          => 'common/logos/logo_llng_old.png',
            accept                  => 'text/html',
        }
    }
);

subtest "Register session, use it, then logout" => sub {
    my $res;
    ok(
        $res = $client->_post(
            '/',
            IO::String->new('user=dwho&password=dwho&stayconnected=1'),
            length => 39
        ),
        'Auth query'
    );
    my ( $host, $url, $query ) =
      expectForm( $res, undef, '/registerbrowser', 'fg', 'token' );

    # Push fingerprint
    $query =~ s/fg=/fg=aaa/;
    ok(
        $res = $client->_post(
            '/registerbrowser',
            IO::String->new($query),
            length => length($query),
            accept => 'text/html',
        ),
        'Post fingerprint'
    );
    my $id = expectCookie($res);
    expectRedirection( $res, 'http://auth.example.com/' );
    my $cid = expectCookie( $res, 'llngpersistent' );
    unlike(
        Plack::Response->new(@$res)->headers->header('Set-Cookie'),
        qr/llngpersistent=[^,]*domain=/,
        "Domain not set in stayconnected cookie"
    );
    ok( $res->[1]->[5] =~ /\bsecure\b/, ' Secure cookie found' )
      or explain( $res->[1]->[5], 'Secure cookie found' );

    # Try to connect with persistent connection cookie
    ok(
        $res = $client->_get(
            '/',
            cookie => "llngpersistent=$cid",
            accept => 'text/html',
        ),
        'Try to auth with persistent cookie'
    );
    expectOK($res);
    ( $host, $url, $query ) = expectForm( $res, '#', undef, 'fg', 'token' );

    # Push fingerprint
    $query =~ s/fg=/fg=aaa/;
    ok(
        $res = $client->_post(
            '/',
            IO::String->new($query),
            cookie => "llngpersistent=$cid",
            length => length($query),
            accept => 'text/html',
        ),
        'Post fingerprint'
    );
    expectRedirection( $res, 'http://auth.example.com/' );
    $id = expectCookie($res);

    # Make sure stayconnected session is cleaned up on logout
    my $session = getSession($cid);
    is( $session->{data}->{fingerprint}, 'aaa' );
    $client->logout($id);
    $session = getSession($cid);
    ok( $session->{error}, "Connection session cannot be found" );

    clean_sessions();
};

subtest "Make sure connection ID is saved on first login too" => sub {
    my $res;
    ok(
        $res = $client->_post(
            '/',
            IO::String->new('user=dwho&password=dwho&stayconnected=1'),
            length => 39
        ),
        'Auth query'
    );
    my ( $host, $url, $query ) =
      expectForm( $res, undef, '/registerbrowser', 'fg', 'token' );

    # Push fingerprint
    $query =~ s/fg=/fg=aaa/;
    ok(
        $res = $client->_post(
            '/registerbrowser',
            IO::String->new($query),
            length => length($query),
            accept => 'text/html',
        ),
        'Post fingerprint'
    );
    my $id = expectCookie($res);
    expectRedirection( $res, 'http://auth.example.com/' );
    my $cid = expectCookie( $res, 'llngpersistent' );
    unlike(
        Plack::Response->new(@$res)->headers->header('Set-Cookie'),
        qr/llngpersistent=[^,]*domain=/,
        "Domain not set in stayconnected cookie"
    );
    ok( $res->[1]->[5] =~ /\bsecure\b/, ' Secure cookie found' )
      or explain( $res->[1]->[5], 'Secure cookie found' );

    # Make sure stayconnected session is cleaned up on logout
    my $session = getSession($cid);
    is( $session->{data}->{fingerprint}, 'aaa' );
    $client->logout($id);
    $session = getSession($cid);
    ok( $session->{error}, "Connection session cannot be found" );

    clean_sessions();
};

subtest "Rule is false: posted stayconnected is ignored" => sub {
    my $res;
    ok(
        $res = $client->_post(
            '/',
            IO::String->new('user=dwho&password=dwho&stayconnected=1'),
            length => 39,
            ip     => '10.0.0.1',
            accept => 'text/html',
        ),
        'Auth query from a forbidden address'
    );
    expectRedirection( $res, 'http://auth.example.com/' );
    my $id = expectCookie($res);
    ok( !grep( /llngpersistent=[^0;]/, @{ $res->[1] } ),
        'No stayconnected cookie' );
    $client->logout($id);
    clean_sessions();
};

subtest "Rule is false: persistent cookie does not skip authentication" => sub {
    my $res;
    ok(
        $res = $client->_post(
            '/',
            IO::String->new('user=dwho&password=dwho&stayconnected=1'),
            length => 39
        ),
        'Auth query'
    );
    my ( $host, $url, $query ) =
      expectForm( $res, undef, '/registerbrowser', 'fg', 'token' );
    $query =~ s/fg=/fg=aaa/;
    ok(
        $res = $client->_post(
            '/registerbrowser',
            IO::String->new($query),
            length => length($query),
            accept => 'text/html',
        ),
        'Post fingerprint'
    );
    my $id  = expectCookie($res);
    my $cid = expectCookie( $res, 'llngpersistent' );

    # Get a fingerprint challenge from the allowed address
    ok(
        $res = $client->_get(
            '/',
            cookie => "llngpersistent=$cid",
            accept => 'text/html',
        ),
        'Try to auth with persistent cookie'
    );
    ( $host, $url, $query ) = expectForm( $res, '#', undef, 'fg', 'token' );
    $query =~ s/fg=/fg=aaa/;

    # Use it from a forbidden address
    ok(
        $res = $client->_get(
            '/',
            cookie => "llngpersistent=$cid",
            accept => 'text/html',
            ip     => '10.0.0.1',
        ),
        'Try to auth with persistent cookie from a forbidden address'
    );
    expectForm( $res, undef, undef, 'user', 'password' );
    ok(
        $res = $client->_post(
            '/',
            IO::String->new($query),
            cookie => "llngpersistent=$cid",
            length => length($query),
            accept => 'text/html',
            ip     => '10.0.0.1',
        ),
        'Post fingerprint from a forbidden address'
    );
    ok( !grep( /^lemonldap=[^;]+/, @{ $res->[1] } ),
        'User is not authenticated' )
      or explain( $res->[1], 'No lemonldap cookie' );

    $client->logout($id);
    clean_sessions();
};

done_testing();
