use warnings;
use Test::More;
use strict;
use IO::String;
use Plack::Request;
use JSON qw/from_json to_json/;
use URI;
use URI::QueryParam;

require 't/test-lib.pm';
require 't/test-yubikey.pm';

no warnings 'once';

SKIP: {
    eval "use Auth::Yubikey_WebClient";
    if ($@) {
        skip 'Auth::Yubikey_WebClient not found', 0;
    }
    my $client = LLNG::Manager::Test->new( {
            ini => {
                logLevel                  => 'error',
                yubikey2fActivation       => 1,
                yubikey2fClientID         => "myid",
                yubikey2fSecretKey        => "cG9uZXk=",
                yubikey2fSelfRegistration => 1,
                authentication            => 'Demo',
                userDB                    => 'Same',
                'demoExportedVars'        => {
                    'cn'   => 'cn',
                    'mail' => 'mail',
                    'uid'  => 'uid',
                },
            }
        }
    );

    my ( $res, $host, $url, $query );

    # Login
    my $id = $client->login("dwho");

    # Display Yubikey register page
    ok(
        $res = $client->_get(
            '/2fregisters/yubikey',
            accept => 'application/json',
            cookie => "lemonldap=$id",
        ),
        'Auth query'
    );
    count(1);

    expectXpath(
        $res,
        '//span[@trspan="clickOnYubikey"]',
        "Found prompt message"
    );
    expectXpath(
        $res,
        '//form[@id="yubikey2fregister"]//input[@name="otp"]',
        "Found OTP field"
    );
    expectXpath(
        $res,
        '//form[@id="yubikey2fregister"]//input[@name="UBKName"]',
        "Found name field"
    );
    ok( $res->[2]->[0] =~ /yubikey2fregistration\.(?:min\.)?js/,
        'Found Yubikey registration js' );
    count(1);

    my $register = sub {
        my ( $query, $csrf ) = @_;
        return $client->_post(
            '/2fregisters/yubikey/register',
            $query,
            length => length($query),
            cookie => "lemonldap=$id",
            ( $csrf ? ( custom => { HTTP_X_CSRF_CHECK => 1 } ) : () ),
        );
    };
    my $ubkCount = sub {
        my $psession = $client->p->getPersistentSession("dwho")->data;
        return scalar @{ from_json( $psession->{_2fDevices} || '[]' ) };
    };

    my $form = URI->new;
    $form->query_form(
        UBKName => "MyYubikey",
        otp     => "ccccccdddwho10000000000000000000"
    );

    # A cross-site form cannot send the CSRF header (#3884)
    ok( $res = $register->( $form->query ),
        'Registration without CSRF header' );
    count(1);
    expectBadRequest($res);
    ok( $res->[2]->[0] =~ 'csrfError', 'Registration expects CSRF header' );
    is( $ubkCount->(), 0, 'No device registered' );
    count(2);

    $form->query_param( "otp", "invalid" );
    ok( $res = expectJSON( $register->( $form->query, 1 ) ), 'Invalid otp' );
    is( $res->{error}, 'PE2', 'Found error message' );
    count(2);

    $form->query_param( "otp",     "ccccccdddwho10000000000000000000" );
    $form->query_param( "UBKName", "aaaaaaaaaaaaaaaaaaaaaaaa<" );
    ok( $res = expectJSON( $register->( $form->query, 1 ) ),
        'Invalid UBKname' );
    is( $res->{error}, 'badName', 'Found error message' );
    count(2);

    # The OTP must be accepted by the validation server (#3884)
    $form->query_param( "otp",     "ccccccdddwho20000000000000000000" );
    $form->query_param( "UBKName", "MyYubikey" );
    ok( $res = expectJSON( $register->( $form->query, 1 ) ),
        'Registration with a refused OTP' );
    is( $res->{error}, 'PE96', 'Bad OTP' );
    is( $ubkCount->(), 0,      'No device registered' );
    count(3);

    # Non-ASCII letters are allowed (#3836)
    $form->query_param( "otp",     "ccccccdddwho10000000000000000000" );
    $form->query_param( "UBKName", "Ma clé UBK" );
    ok( $res = expectJSON( $register->( $form->query, 1 ) ),
        'Correct registration attempt' );
    is( $res->{result}, 1, 'Yubikey registered' );
    count(2);

    my $psession = $client->p->getPersistentSession("dwho")->data;
    my $devices  = from_json( $psession->{_2fDevices} );
    is( $devices->[0]->{type},     "UBK",          "Found registered yubikey" );
    is( $devices->[0]->{_yubikey}, "ccccccdddwho", "Correct device ID" );
    is( $devices->[0]->{name},     "Ma clé UBK",   "Accented name stored" );
    ok( my $epoch = $devices->[0]->{epoch}, "Epoch is defined" );
    count(4);

    # Try to authenticate
    # -------------------
    ok(
        $res = $client->_post(
            '/',
            IO::String->new('user=dwho&password=dwho'),
            length => 23,
            accept => 'application/json',
        ),
        'Auth query'
    );
    count(1);

    ( $host, $url, $query ) =
      expectForm( $res, undef, '/yubikey2fcheck?skin=bootstrap',
        'token', 'code' );

    # Authenticate with good OTP for wrong user
    $query =~ s/code=/code=ccccccdddwho20000000000000000000/;

    ok(
        $res = $client->_post(
            '/yubikey2fcheck',
            IO::String->new($query),
            length => length($query),
            accept => 'text/html',
        ),
        'Post code'
    );
    count(1);

    expectPortalError( $res, 96, "Bad OTP code" );

    # Try to authenticate again
    ok(
        $res = $client->_post(
            '/',
            IO::String->new('user=dwho&password=dwho'),
            length => 23,
            accept => 'application/json',
        ),
        'Auth query'
    );
    count(1);

    ( $host, $url, $query ) =
      expectForm( $res, undef, '/yubikey2fcheck?skin=bootstrap',
        'token', 'code' );

    # Authenticate with good OTP for wrong user
    $query =~ s/code=/code=ccccccrtyler10000000000000000000/;

    ok(
        $res = $client->_post(
            '/yubikey2fcheck',
            IO::String->new($query),
            length => length($query),
            accept => 'text/html',
        ),
        'Post code'
    );
    count(1);
    expectPortalError( $res, 96, "Bad OTP code" );

    # Try to authenticate again, again
    ok(
        $res = $client->_post(
            '/',
            IO::String->new('user=dwho&password=dwho'),
            length => 23,
            accept => 'application/json',
        ),
        'Auth query'
    );
    count(1);

    ( $host, $url, $query ) =
      expectForm( $res, undef, '/yubikey2fcheck?skin=bootstrap',
        'token', 'code' );

    # Authenticate with good OTP for good user
    $query =~ s/code=/code=ccccccdddwho10000000000000000000/;

    ok(
        $res = $client->_post(
            '/yubikey2fcheck',
            IO::String->new($query),
            length => length($query),
            accept => 'text/html',
        ),
        'Post code'
    );
    count(1);
    $id = expectCookie($res);

    $res = $client->_get(
        '/2fregisters',
        cookie => "lemonldap=$id",
        accept => "test/html",
    );

    {
        my $delete_query = buildForm( { epoch => $epoch } );
        $res = $client->_post(
            "/2fregisters/yubikey/delete",
            $delete_query,
            length => length($delete_query),
            cookie => "lemonldap=$id",
        );
        my $json = expectBadRequest($res);
        ok( $res->[2]->[0] =~ 'csrfError',
            "Deletion expects valid CSRF token" );
        count(1);
    }

    # Deletion
    $res = $client->_get(
        '/2fregisters',
        cookie => "lemonldap=$id",
        accept => 'text/html',
    );
    my $delete_query = buildForm( { epoch => $epoch } );
    ok(
        $res = $client->_post(
            "/2fregisters/yubikey/delete",
            $delete_query,
            length => length($delete_query),
            cookie => "lemonldap=$id",
            custom => {
                HTTP_X_CSRF_CHECK => 1,
            },
        ),
        'Post deletion'
    );
    $res = expectJSON($res);
    is( $res->{result}, 1 );
    $psession = $client->p->getPersistentSession("dwho")->data;
    $devices  = from_json( $psession->{_2fDevices} );
    is( scalar @$devices, 0, "No device found anymore" );
    count(3);

    # This user has no UBK, the activation rule should not trigger
    ok(
        $res = $client->_post(
            '/',
            IO::String->new('user=msmith&password=msmith'),
            length => 27,
            accept => 'application/json',
        ),
        'Auth query'
    );
    count(1);
    $id = expectCookie($res);

}
clean_sessions();

done_testing( count() );

