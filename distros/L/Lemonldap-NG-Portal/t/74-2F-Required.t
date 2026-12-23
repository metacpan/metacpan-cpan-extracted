use warnings;
use Test::More;
use strict;
use IO::String;
use JSON qw(to_json from_json);
use URI::Escape;

require 't/test-lib.pm';
my $maintests = 18;

SKIP: {
    eval { require Convert::Base32 };
    if ($@) {
        skip 'Convert::Base32 is missing', $maintests;
    }

    my $client = LLNG::Manager::Test->new( {
            ini => {
                logLevel               => 'error',
                totp2fSelfRegistration => 1,
                totp2fActivation       => 1,
                totp2fAuthnLevel       => 5,
                sfRequired             => 1,
                tokenUseGlobalStorage  => 1,
            }
        }
    );
    my $res;

    # Try to authenticate
    # -------------------
    ok(
        $res = $client->_post(
            '/',
            IO::String->new('user=dwho&password=dwho'),
            length => 23
        ),
        'Auth query'
    );
    expectRedirection( $res, qr'http://auth.example.com/+2fregisters/?' );
    my $pdata = 'lemonldappdata=' . expectCookie( $res, 'lemonldappdata' );
    my $regToken =
      from_json( uri_unescape( $pdata =~ s/^lemonldappdata=//r ) )
      ->{sfRegToken};
    ok( $regToken, 'Found registration token in pdata' );
    count(1);
    ok( $res = $client->_get( '/2fregisters', cookie => $pdata ),
        'Follow redirection to /2fregisters' );
    ok( $res->[2]->[0] =~ m#/2fregisters/totp#, 'Found TOTP link' );

    # TOTP form
    ok(
        $res = $client->_get(
            '/2fregisters/totp',
            cookie => $pdata,
            accept => 'text/html',
        ),
        'Form registration'
    );
    ok( $res->[2]->[0] =~ /totpregistration\.(?:min\.)?js/, 'Found TOTP js' );

    # JS query
    ok(
        $res = $client->_post(
            '/2fregisters/totp/getkey',
            IO::String->new(''),
            cookie => $pdata,
            length => 0,
            custom => {
                HTTP_X_CSRF_CHECK => 1,
            },
        ),
        'Get new key'
    );
    eval { $res = JSON::from_json( $res->[2]->[0] ) };
    ok( not($@), 'Content is JSON' )
      or explain( $res->[2]->[0], 'JSON content' );
    my ( $key, $token );
    ok( $key   = $res->{secret}, 'Found secret' );
    ok( $token = $res->{token},  'Found token' );
    $key = Convert::Base32::decode_base32($key);

    # Post code
    my $code;
    ok( $code = getTotp($key), 'Code' );
    ok( $code =~ /^\d{6}$/,    'Code contains 6 digits' );
    my $s = "code=$code&token=$token";
    ok(
        $res = $client->_post(
            '/2fregisters/totp/verify',
            IO::String->new($s),
            length => length($s),
            cookie => $pdata,
            custom => {
                HTTP_X_CSRF_CHECK => 1,
            },
        ),
        'Post code'
    );
    $pdata = 'lemonldappdata=' . expectCookie( $res, 'lemonldappdata' );
    eval { $res = JSON::from_json( $res->[2]->[0] ) };
    ok( not($@), 'Content is JSON' )
      or explain( $res->[2]->[0], 'JSON content' );
    ok( $res->{result} == 1, 'Key is registered' );

    ok(
        $res = $client->_get(
            '/2fregisters',
            accept => "text/html",
            query  => "continue=1",
            cookie => $pdata,
        ),
        "Continue login"
    );

    # Make sure we are redirected to the portal with a correctly updated session
    expectRedirection( $res, qr'^http://auth.example.com/$' );
    my $id      = expectCookie($res);
    my $session = getSession($id);
    is( $session->{data}->{_2f},                 "totp" );
    is( $session->{data}->{authenticationLevel}, "5" );
    like( $session->{data}->{_2fDevices}, qr/TOTP/ );
    count(3);

    # The registration token must not be accepted as a 2FA login token
    ok( $code = getTotp($key), 'Code' );
    ok(
        $res = $client->_post(
            '/totp2fcheck',
            { token => $regToken, code => $code },
            accept => 'text/html',
        ),
        'Post code with registration token'
    );
    ok( !getCookies($res)->{lemonldap},
        'Registration token is refused as 2FA login token' );
    ok( $client->p->_sfEngine->regOtt->getToken( $regToken, 1 ),
        'Refused registration token is not consumed' );
    count(4);

    # Try to sign in normally
    ok(
        $res = $client->_post(
            '/',
            IO::String->new('user=dwho&password=dwho'),
            length => 23,
            accept => 'text/html',
        ),
        'Auth query'
    );
    my ( $host, $url, $query ) =
      expectForm( $res, undef, '/totp2fcheck', 'token' );
    ok( $code = getTotp($key), 'Code' );
    $query =~ s/code=/code=$code/;
    ok(
        $res = $client->_post(
            '/totp2fcheck', IO::String->new($query),
            length => length($query),
        ),
        'Post code'
    );
    $id = expectCookie($res);
    $client->logout($id);

    # A 2FA login token must not be accepted as a registration token (#3855)
    # dwho now has a TOTP device. Without a 2F authnLevel, nothing else would
    # prevent the registration of a second device through /2fregisters
    foreach my $globalStorage ( 0, 1 ) {
        my $client = LLNG::Manager::Test->new( {
                ini => {
                    logLevel               => 'error',
                    totp2fSelfRegistration => 1,
                    totp2fActivation       => 1,
                    sfRequired             => 1,
                    tokenUseGlobalStorage  => $globalStorage,
                }
            }
        );

        # Password only: get the 2FA login form
        ok(
            $res = $client->_post(
                '/',
                IO::String->new('user=dwho&password=dwho'),
                length => 23,
                accept => 'text/html',
            ),
            "Auth query (tokenUseGlobalStorage=$globalStorage)"
        );
        my ( $host, $url, $query ) =
          expectForm( $res, undef, '/totp2fcheck', 'token' );
        my ($loginToken) = $query =~ /token=([^&]+)/;
        ok( $loginToken, 'Found 2FA login token' );

        # Forge a pdata cookie containing the login token
        my $forged = 'lemonldappdata='
          . uri_escape( to_json( { sfRegToken => $loginToken } ) );

        ok(
            $res = $client->_post(
                '/2fregisters/totp/getkey',
                IO::String->new(''),
                cookie => $forged,
                length => 0,
                custom => { HTTP_X_CSRF_CHECK => 1 },
            ),
            'Try to get a new key with the login token'
        );
        my $json = eval { from_json( $res->[2]->[0] ) } || {};
        ok( !$json->{secret}, 'Login token refused for registration' )
          or explain( $res->[2]->[0], 'error' );
        is( $res->[0], 500, 'Registration rejected' );

        # Try to finish the registration anyway
        my ( $newcode, $newtoken ) = ( '000000', 'none' );
        if ( $json->{secret} and $json->{token} ) {
            $newcode =
              getTotp( Convert::Base32::decode_base32( $json->{secret} ) );
            $newtoken = $json->{token};
        }
        my $s = "code=$newcode&token=$newtoken&TOTPName=attacker";
        ok(
            $res = $client->_post(
                '/2fregisters/totp/verify',
                IO::String->new($s),
                length => length($s),
                cookie => $forged,
                custom => { HTTP_X_CSRF_CHECK => 1 },
            ),
            'Try to register a new TOTP with the login token'
        );
        $json = eval { from_json( $res->[2]->[0] ) } || {};
        ok( !$json->{result}, 'No device registered' )
          or explain( $res->[2]->[0], 'error' );
        my $psession = getPSession('dwho');
        unlike( $psession->{data}->{_2fDevices},
            qr/attacker/, 'Persistent session not modified' );

        ok(
            $res = $client->_get(
                '/2fregisters',
                accept => 'text/html',
                query  => 'continue=1',
                cookie => $forged,
            ),
            'Try to continue login with the login token'
        );
        ok( !getCookies($res)->{lemonldap}, 'No SSO cookie' );
        count(10);

        # The login token is still usable for a regular 2FA login
        ok( $code = getTotp($key), 'Code' );
        $query =~ s/code=/code=$code/;
        ok(
            $res = $client->_post(
                '/totp2fcheck', IO::String->new($query),
                length => length($query),
            ),
            'Post code'
        );
        count(2);
        $id = expectCookie($res);
        $client->logout($id);

        # A registration token, even with the right type, is refused for a
        # user who already has a usable second factor (#3855)
        my $regToken = $client->p->_sfEngine->regOtt->createToken( {
                %{ getPSession('dwho')->{data} },
                uid            => 'dwho',
                _user          => 'dwho',
                _whatToTrace   => 'dwho',
                _type          => 'sfRegister',
                _2fRealSession => $id,
            }
        );
        $forged = 'lemonldappdata='
          . uri_escape( to_json( { sfRegToken => $regToken } ) );
        ok(
            $res = $client->_post(
                '/2fregisters/totp/getkey',
                IO::String->new(''),
                cookie => $forged,
                length => 0,
                custom => { HTTP_X_CSRF_CHECK => 1 },
            ),
            'Try to get a new key with a registration token of a user'
              . ' who has a second factor'
        );
        $json = eval { from_json( $res->[2]->[0] ) } || {};
        ok( !$json->{secret}, 'Registration token refused' )
          or explain( $res->[2]->[0], 'error' );
        is( $res->[0], 500, 'Registration rejected' );
        ok(
            $res = $client->_get(
                '/2fregisters',
                accept => 'text/html',
                cookie => $forged,
            ),
            'Try to display the registration page'
        );
        expectRedirection( $res, qr#^http://auth\.example\.com/?$# );
        count(4);
    }
}
count($maintests);

clean_sessions();

done_testing( count() );

