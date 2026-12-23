use warnings;
use Test::More;
use strict;
use IO::String;
use LWP::UserAgent;
use LWP::Protocol::PSGI;

our $receivedCode;
LWP::Protocol::PSGI->register(
    sub {
        my $req = Plack::Request->new(@_);
        if ( $req->path_info eq '/init' ) {
            my $json = from_json( $req->content );
            is( $json->{user}, "dwho", ' Init req gives dwho' );
            is( $json->{uid},  "dwho", ' Found uid attribute' );
            is( $json->{destination}, "dwho-destination",
                ' Found destination attribute' );
            my $code = $json->{code};
            ok( $code, "Received code from LLNG" );
            $receivedCode = $code;
        }
        elsif ( $req->path_info eq '/vrfy' ) {
            die "Not supposed to happen";
        }
        else {
            fail( ' Bad REST call ' . $req->path_info );
        }
        return [
            200,
            [ 'Content-Type' => 'application/json', 'Content-Length' => 12 ],
            ['{"result":1}']
        ];
    }
);

require 't/test-lib.pm';
require 't/smtp.pm';

use_ok('Lemonldap::NG::Common::FormEncode');

my $res;
my $client = LLNG::Manager::Test->new( {
        ini => {
            logLevel              => 'error',
            localSessionStorage   => "Cache::NullCache",
            tokenUseGlobalStorage => 1,
            authentication        => 'Demo',
            userDB                => 'Same',
            restSessionServer     => 1,
            'sfExtra'             => {
                'work' => {
                    'over' => {
                        rest2fResendInterval => 10,
                        rest2fCodeActivation => '\d{6}',
                        rest2fInitUrl        => 'http://auth.example.com/init',
                        rest2fInitArgs       =>
                          { uid => 'uid', "destination", "destination" },
                    },
                    'logo'     => 'work.jpg',
                    'label'    => "Work Label",
                    'type'     => 'REST',
                    'register' => 1,
                    'level'    => 5,
                },
                'work2' => {
                    'over' => {
                        mail2fCodeRegex => '\w{4}',
                    },
                    'logo'     => 'work.jpg',
                    'label'    => "Work Label",
                    'type'     => 'Mail2F',
                    'register' => 1,
                    'level'    => 5,
                },
                'home' => {
                    'over' => {
                        mail2fCodeRegex           => '\w{4}',
                        generic2fFormatRegex      => '(?<!@example.com)$',
                        generic2fFormatErrorLabel => 'invalidDomain',
                    },
                    'logo'     => 'home.jpg',
                    'label'    => "Home Label",
                    'rule'     => '$uid eq "dwho"',
                    'type'     => 'Mail2F',
                    'register' => 1,
                    'level'    => 5,
                },
                'homeregrule' => {
                    'logo'     => 'homeregrule.jpg',
                    'label'    => "Home Regrule Label",
                    'rule'     => '$ENV{REMOTE_ADDR} eq "1.2.3.4"',
                    'type'     => 'Mail2F',
                    'register' => 1,
                    'regrule'  => '$ENV{CANNOT_REGISTER} != 1',
                    'level'    => 5,
                },
            },
        }
    }
);

subtest "Register and use mail based custom SF as dwho" => sub {
    my ( $id, $host, $url, $query );

    ok(
        $res = $client->_post(
            '/',
            IO::String->new('user=dwho&password=dwho'),
            length => 23,
            accept => 'text/html',
        ),
        'Auth query'
    );

    $id = expectCookie($res);

    $res = $client->_get(
        '/2fregisters',
        cookie => "lemonldap=$id",
        accept => 'text/html',
    );
    ok( getHtmlElement( $res, '//a[@href="/2fregisters/home"]' ),
        "Found link to home register" );
    ok( getHtmlElement( $res, '//img[@src="/static/bootstrap/home.jpg"]' ),
        "Found image for home" );
    ok( getHtmlElement( $res, '//a[@href="/2fregisters/work"]' ),
        "Found link to work register" );
    ok( getHtmlElement( $res, '//img[@src="/static/bootstrap/work.jpg"]' ),
        "Found image for work" );

    $res = $client->_get(
        '/2fregisters/home',
        cookie => "lemonldap=$id",
        accept => 'text/html',
    );

    # Ajax send mail
    $query = buildForm( { generic => 'test@test.com' } );
    $res   = $client->_post(
        '/2fregisters/home/sendcode',
        IO::String->new($query),
        length => length $query,
        cookie => "lemonldap=$id",
        accept => 'application/json',
        custom => {
            HTTP_X_CSRF_CHECK => 1,
        },
    );

    $res = expectJSON($res);
    is( $res->{result}, 1 );
    ok( $res->{token} );
    my $token = $res->{token};

    like( mail(), qr%Doctor Who%,     'Found session attribute in mail' );
    like( mail(), qr%<b>(\w{4})</b>%, 'Found 2F code in mail' );

    mail() =~ qr%<b>(\w{4})</b>%;
    is( envelope()->{to}->[0], 'test@test.com',
        'Sent to self registered mail' );

    my $code = $1;

    $query = buildForm(
        { generic => 'test@test.com', genericcode => $code, token => $token } );
    $res = $client->_post(
        '/2fregisters/home/verify',
        IO::String->new($query),
        length => length $query,
        cookie => "lemonldap=$id",
        accept => 'application/json',
        custom => {
            HTTP_X_CSRF_CHECK => 1,
        },
    );

    $res = expectJSON($res);
    is( $res->{result}, 1 );

    # Login with dwho, with 2FA
    # -----------------
    clear_mail();
    ok(
        $res = $client->_post(
            '/',
            IO::String->new('user=dwho&password=dwho'),
            length => 23,
            accept => 'text/html',
        ),
        'Auth query'
    );

    ( $host, $url, $query ) =
      expectForm( $res, undef, '/home2fcheck?skin=bootstrap', 'token', 'code' );

    like( mail(), qr%Doctor Who%,     'Found session attribute in mail' );
    like( mail(), qr%<b>(\w{4})</b>%, 'Found 2F code in mail' );

    mail() =~ qr%<b>(\w{4})</b>%;
    $code = $1;

    is( envelope()->{to}->[0], 'test@test.com',
        'Sent to self registered mail' );

    # The 2FA login token must not be accepted as a registration state token
    # of the generic module (#3855)
    my ($loginToken) = $query =~ /token=([^&]+)/;
    my $regQuery = buildForm( {
            generic     => 'attacker@test.com',
            genericcode => $code,
            token       => $loginToken
        }
    );
    $res = $client->_post(
        '/2fregisters/home/verify',
        IO::String->new($regQuery),
        length => length $regQuery,
        cookie => "lemonldap=$id",
        accept => 'application/json',
        custom => {
            HTTP_X_CSRF_CHECK => 1,
        },
    );
    is( $res->[0], 400, 'Login token refused for generic registration' );
    like( $res->[2]->[0], qr/PE82/, 'Error is PE82 (token expired)' );
    unlike( getPSession('dwho')->{data}->{_2fDevices},
        qr/attacker/, 'No device registered with the login token' );

    $query =~ s/code=/code=${code}/;
    ok(
        $res = $client->_post(
            '/home2fcheck',
            IO::String->new($query),
            length => length($query),
            accept => 'text/html',
        ),
        'Post code'
    );

    $id = expectCookie($res);
    expectSessionAttributes(
        $client, $id,
        _2f                 => "home",
        authenticationLevel => 5
    );
};

subtest "Register a 2F that is not always available on login" => sub {
    getPSession('dwho')->remove;
    my ( $id, $host, $url, $query );

    ok(
        $res = $client->_post(
            '/',
            IO::String->new('user=dwho&password=dwho'),
            length => 23,
            accept => 'text/html',
        ),
        'Auth query'
    );

    $id = expectCookie($res);

    $res = $client->_get(
        '/2fregisters',
        cookie => "lemonldap=$id",
        accept => 'text/html',
    );
    ok( getHtmlElement( $res, '//a[@href="/2fregisters/homeregrule"]' ),
        "Found link to homeregrule register" );

    $res = $client->_get(
        '/2fregisters/homeregrule',
        cookie => "lemonldap=$id",
        accept => 'text/html',
    );

    # Ajax send mail
    $query = buildForm( { generic => 'test@test.com' } );
    $res   = $client->_post(
        '/2fregisters/homeregrule/sendcode',
        IO::String->new($query),
        length => length $query,
        cookie => "lemonldap=$id",
        accept => 'application/json',
        custom => {
            HTTP_X_CSRF_CHECK => 1,
        },
    );

    $res = expectJSON($res);
    is( $res->{result}, 1 );
    ok( $res->{token} );
    my $token = $res->{token};

    like( mail(), qr%Doctor Who%,     'Found session attribute in mail' );
    like( mail(), qr%<b>(\w{6})</b>%, 'Found 2F code in mail' );

    mail() =~ qr%<b>(\w{6})</b>%;
    is( envelope()->{to}->[0], 'test@test.com',
        'Sent to self registered mail' );

    my $code = $1;

    $query = buildForm(
        { generic => 'test@test.com', genericcode => $code, token => $token } );
    $res = $client->_post(
        '/2fregisters/homeregrule/verify',
        IO::String->new($query),
        length => length $query,
        cookie => "lemonldap=$id",
        accept => 'application/json',
        custom => {
            HTTP_X_CSRF_CHECK => 1,
        },
    );

    $res = expectJSON($res);
    is( $res->{result}, 1 );

    # Login with dwho, with 2FA
    # -----------------
    clear_mail();
    ok(
        $res = $client->_post(
            '/',
            IO::String->new('user=dwho&password=dwho'),
            length => 23,
            accept => 'text/html',
        ),
        'Auth query'
    );

    # 2fa is not asked is rule doesn't match
    $id = expectCookie($res);

    # But 2FA is registrable manually
    $res = $client->_get(
        '/2fregisters',
        cookie => "lemonldap=$id",
        accept => 'text/html',
    );
    like(
        $res->[2]->[0],
        qr@data-target="#remove2fModal"@,
        "Found remove button"
    );
    like(
        $res->[2]->[0],
        qr@href="/2fregisters/homeregrule"@,
        "Found add button"
    );

# If the registration rule doesn't match, 2FA is displayed but no longer registrable
    $res = $client->_get(
        '/2fregisters',
        cookie => "lemonldap=$id",
        accept => 'text/html',
        custom => {
            CANNOT_REGISTER => 1,
        },
    );
    unlike(
        $res->[2]->[0],
        qr@data-target="#remove2fModal"@,
        "Remove button not displayed"
    );
    unlike(
        $res->[2]->[0],
        qr@href="/2fregisters/homeregrule"@,
        "Add button not displayed"
    );

    # Renaming an existing device must not be blocked by the registration rule
    my $_2fDevices = from_json( getPSession('dwho')->data->{'_2fDevices'} );
    my $epoch      = $_2fDevices->[0]->{epoch};
    ok( $epoch, "Found registered device epoch" );

    my $rename_query = buildForm( { epoch => $epoch, label => "renamed" } );
    $res = $client->_post(
        '/2fregisters/homeregrule/modify',
        IO::String->new($rename_query),
        length => length($rename_query),
        cookie => "lemonldap=$id",
        accept => 'application/json',
        custom => {
            CANNOT_REGISTER   => 1,
            HTTP_X_CSRF_CHECK => 1,
        },
    );
    $res = expectJSON($res);
    is( $res->{result}, 1, "Rename allowed even if registration is denied" );
    $_2fDevices = from_json( getPSession('dwho')->data->{'_2fDevices'} );
    is( $_2fDevices->[0]->{name}, "renamed", "Device was renamed" );

    # The new name goes through the same checks as a new device name
    $rename_query =
      buildForm( { epoch => $epoch, label => '<b id="injected">x</b>' } );
    $res = $client->_post(
        '/2fregisters/homeregrule/modify',
        IO::String->new($rename_query),
        length => length($rename_query),
        cookie => "lemonldap=$id",
        accept => 'application/json',
        custom => { HTTP_X_CSRF_CHECK => 1 },
    );
    $res = expectJSON($res);
    is( $res->{error}, 'badName', "Rename with forbidden characters refused" );
    $_2fDevices = from_json( getPSession('dwho')->data->{'_2fDevices'} );
    is( $_2fDevices->[0]->{name}, "renamed", "Device name unchanged" );

    # Too long names are truncated to max2FDevicesNameLength (20)
    $rename_query = buildForm( { epoch => $epoch, label => 'a' x 30 } );
    $res          = $client->_post(
        '/2fregisters/homeregrule/modify',
        IO::String->new($rename_query),
        length => length($rename_query),
        cookie => "lemonldap=$id",
        accept => 'application/json',
        custom => { HTTP_X_CSRF_CHECK => 1 },
    );
    $res = expectJSON($res);
    is( $res->{result}, 1, "Rename with a long name allowed" );
    $_2fDevices = from_json( getPSession('dwho')->data->{'_2fDevices'} );
    is( $_2fDevices->[0]->{name}, 'a' x 20, "Long name truncated" );

    # A name stored before these checks is escaped in the 2F manager
    my $sso     = getSession($id);
    my $saved   = $sso->data->{_2fDevices};
    my $devices = from_json($saved);
    $devices->[0]->{name} = q{"><b id="injected">x</b>'};
    $sso->update( { _2fDevices => to_json($devices) } );
    $res = $client->_get(
        '/2fregisters',
        cookie => "lemonldap=$id",
        accept => 'text/html',
    );
    unlike(
        $res->[2]->[0],
        qr@<b id="injected">@,
        "Stored name is not interpreted as HTML"
    );
    my $escaped = '&quot;&gt;&lt;b id=&quot;injected&quot;&gt;x&lt;/b&gt;&#39;';
    like( $res->[2]->[0], qr@value="\Q$escaped\E"@, "Name escaped in input" );
    like( $res->[2]->[0],
        qr@oldlabel='\Q$escaped\E'@, "Name escaped in oldlabel" );
    $sso->update( { _2fDevices => $saved } );

    # Non-ASCII letters are allowed (#3836)
    my $accented = "Cl\xc3\xa9 \xc3\xbcnicode \xd0\x96";    # UTF-8 bytes
    $rename_query = buildForm( { epoch => $epoch, label => $accented } );
    $res          = $client->_post(
        '/2fregisters/homeregrule/modify',
        IO::String->new($rename_query),
        length => length($rename_query),
        cookie => "lemonldap=$id",
        accept => 'application/json',
        custom => { HTTP_X_CSRF_CHECK => 1 },
    );
    $res = expectJSON($res);
    is( $res->{result}, 1, "Rename with accented characters allowed" );
    $_2fDevices = from_json( getPSession('dwho')->data->{'_2fDevices'} );
    is( $_2fDevices->[0]->{name}, $accented, "Accented name stored as is" );
    $res = $client->_get(
        '/2fregisters',
        cookie => "lemonldap=$id",
        accept => 'text/html',
    );
    like( $res->[2]->[0],
        qr@value="\Q$accented\E"@, "Accented name displayed in UTF-8" );

    # Truncation counts characters, not bytes
    $rename_query = buildForm( { epoch => $epoch, label => "\xc3\xa9" x 30 } );
    $res          = $client->_post(
        '/2fregisters/homeregrule/modify',
        IO::String->new($rename_query),
        length => length($rename_query),
        cookie => "lemonldap=$id",
        accept => 'application/json',
        custom => { HTTP_X_CSRF_CHECK => 1 },
    );
    $res = expectJSON($res);
    is( $res->{result}, 1, "Rename with a long accented name allowed" );
    $_2fDevices = from_json( getPSession('dwho')->data->{'_2fDevices'} );
    is(
        $_2fDevices->[0]->{name},
        "\xc3\xa9" x 20,
        "Long accented name truncated on a character boundary"
    );

    # Invalid UTF-8 and non-letter symbols are still refused
    for my $bad ( "Cl\xe9", "\xe2\x82\xac" ) {    # Latin-1 é, UTF-8 €
        $rename_query = buildForm( { epoch => $epoch, label => $bad } );
        $res          = $client->_post(
            '/2fregisters/homeregrule/modify',
            IO::String->new($rename_query),
            length => length($rename_query),
            cookie => "lemonldap=$id",
            accept => 'application/json',
            custom => { HTTP_X_CSRF_CHECK => 1 },
        );
        $res = expectJSON($res);
        is( $res->{error}, 'badName', "Rename with bad name refused" );
    }
    $_2fDevices = from_json( getPSession('dwho')->data->{'_2fDevices'} );
    is( $_2fDevices->[0]->{name}, "\xc3\xa9" x 20, "Device name unchanged" );

    # 2fa is asked if rule matches
    ok(
        $res = $client->_post(
            '/',
            IO::String->new('user=dwho&password=dwho'),
            length => 23,
            accept => 'text/html',
            ip     => "1.2.3.4",
        ),
        'Auth query'
    );
    expectForm( $res, undef, '/homeregrule2fcheck?skin=bootstrap',
        'token', 'code' );
};

subtest "Fail to register mail based custom SF as dwho" => sub {
    getPSession('dwho')->remove;

    ok(
        $res = $client->_post(
            '/',
            IO::String->new('user=dwho&password=dwho'),
            length => 23,
            accept => 'text/html',
        ),
        'Auth query'
    );

    my $id = expectCookie($res);

    $res = $client->_get(
        '/2fregisters/home',
        cookie => "lemonldap=$id",
        accept => 'text/html',
    );

    # Ajax send mail
    my $query = buildForm( { generic => 'test@test.com' } );
    $res = $client->_post(
        '/2fregisters/home/sendcode',
        IO::String->new($query),
        length => length $query,
        cookie => "lemonldap=$id",
        accept => 'application/json',
        custom => {
            HTTP_X_CSRF_CHECK => 1,
        },
    );

    $res = expectJSON($res);
    is( $res->{result}, 1 );
    ok( $res->{token} );
    my $token = $res->{token};

    like( mail(), qr%Doctor Who%,     'Found session attribute in mail' );
    like( mail(), qr%<b>(\w{4})</b>%, 'Found 2F code in mail' );

    mail() =~ qr%<b>(\w{4})</b>%;
    is( envelope()->{to}->[0], 'test@test.com',
        'Sent to self registered mail' );

    my $code = $1;
    $code .= '1';
    $query = buildForm(
        { generic => 'test@test.com', genericcode => $code, token => $token } );
    $res = $client->_post(
        '/2fregisters/home/verify',
        IO::String->new($query),
        length => length $query,
        cookie => "lemonldap=$id",
        accept => 'application/json',
        custom => {
            HTTP_X_CSRF_CHECK => 1,
        },
    );
    expectReject( $res, 400, 'PE96' );
    ok( !getPSession('dwho')->data->{_2fDevices},
        "No 2fDevice was registered" );
};

subtest "Fail regex filter validation" => sub {
    getPSession('dwho')->remove;

    ok(
        $res = $client->_post(
            '/',
            IO::String->new('user=dwho&password=dwho'),
            length => 23,
            accept => 'text/html',
        ),
        'Auth query'
    );

    my $id = expectCookie($res);

    $res = $client->_get(
        '/2fregisters/home',
        cookie => "lemonldap=$id",
        accept => 'text/html',
    );

    # Ajax send mail
    my $query = buildForm( { generic => 'test@example.com' } );
    $res = $client->_post(
        '/2fregisters/home/sendcode',
        IO::String->new($query),
        length => length $query,
        cookie => "lemonldap=$id",
        accept => 'application/json',
        custom => {
            HTTP_X_CSRF_CHECK => 1,
        },
    );

    $res = expectJSON($res);
    is( $res->{result} || 0, 0 );
    is( $res->{error}, 'invalidDomain', "Custom message was found" );
};

subtest "Register and use rest based custom SF as dwho" => sub {
    getPSession('dwho')->remove;
    my ( $id, $host, $url, $query );

    ok(
        $res = $client->_post(
            '/',
            IO::String->new('user=dwho&password=dwho'),
            length => 23,
            accept => 'text/html',
        ),
        'Auth query'
    );

    $id = expectCookie($res);

    $res = $client->_get(
        '/2fregisters/work',
        cookie => "lemonldap=$id",
        accept => 'text/html',
    );

    # Ajax send mail
    $query = buildForm( { generic => 'dwho-destination' } );
    $res   = $client->_post(
        '/2fregisters/work/sendcode',
        IO::String->new($query),
        length => length $query,
        cookie => "lemonldap=$id",
        accept => 'application/json',
        custom => {
            HTTP_X_CSRF_CHECK => 1,
        },
    );

    $res = expectJSON($res);
    is( $res->{result}, 1 );
    ok( $res->{token} );
    my $token = $res->{token};

    my $code = $receivedCode;

    $query = buildForm( {
            generic     => 'dwho-destination',
            genericcode => $code,
            genericname => 'my-contact',
            token       => $token
        }
    );
    $res = $client->_post(
        '/2fregisters/work/verify',
        IO::String->new($query),
        length => length $query,
        cookie => "lemonldap=$id",
        accept => 'application/json',
        custom => {
            HTTP_X_CSRF_CHECK => 1,
        },
    );

    $res = expectJSON($res);
    is( $res->{result}, 1 );

    # Login with dwho, with 2FA
    # -----------------
    clear_mail();
    ok(
        $res = $client->_post(
            '/',
            IO::String->new('user=dwho&password=dwho'),
            length => 23,
            accept => 'text/html',
        ),
        'Auth query'
    );

    ( $host, $url, $query ) =
      expectForm( $res, undef, '/work2fcheck?skin=bootstrap', 'token', 'code' );

    ok( $receivedCode, "Code was sent" );
    $receivedCode = undef;

    Time::Fake->offset("+30s");

    # Check resend
    like(
        $res->[2]->[0],
        qr,formaction=\"/work2fresend\?skin=bootstrap\",,
        "Found resend button"
    );

    ok(
        $res = $client->_post(
            '/work2fresend',
            IO::String->new($query),
            length => length($query),
            accept => 'text/html',
        ),
        'Resend code'
    );

    ok( $receivedCode, "Code was sent again" );
    $code = $receivedCode;

    $query =~ s/code=/code=${code}/;
    ok(
        $res = $client->_post(
            '/work2fcheck',
            IO::String->new($query),
            length => length($query),
            accept => 'text/html',
        ),
        'Post code'
    );

    $id = expectCookie($res);
    expectSessionAttributes(
        $client, $id,
        _2f                 => "work",
        authenticationLevel => 5
    );

    # Display registered 2FA
    $res = $client->_get(
        '/2fregisters',
        cookie => "lemonldap=$id",
        accept => 'text/html',
    );

    # Try to modify name
    my $rename = getHtmlElement( $res,
            '//span[@prefix="work" and @device="work"]'
          . '/span[@trspan="rename"]/..' )->get_node(1);

    ok( $rename, "Found rename button" );

    my $epoch    = $rename->getAttribute("epoch");
    my $prefix   = $rename->getAttribute("prefix");
    my $oldlabel = $rename->getAttribute("oldlabel");
    ok( $epoch,                    "Found epoch on rename button" );
    ok( $prefix,                   "Found prefix on rename button" );
    ok( $oldlabel,                 "Found oldlabel on rename button" );
    ok( $oldlabel eq "my-contact", "old label is equal to current label" );

    {
        my $rename_query =
          buildForm( { epoch => $epoch, label => "new-contact" } );
        $res = $client->_post(
            "/2fregisters/$prefix/modify",
            $rename_query,
            length => length($rename_query),
            cookie => "lemonldap=$id",
        );
        my $json = expectBadRequest($res);
        ok( $res->[2]->[0] =~ 'csrfError', "Rename expects valid CSRF token" );
    }

    $res = $client->_get(
        '/2fregisters',
        cookie => "lemonldap=$id",
        accept => "test/html",
    );

    $query = buildForm( { epoch => $epoch, label => "new-contact" } );
    ok(
        $res = $client->_post(
            "/2fregisters/$prefix/modify",
            IO::String->new($query),
            cookie => "lemonldap=$id",
            length => length($query),
            custom => {
                HTTP_X_CSRF_CHECK => 1,
            },
        ),
        'Post rename'
    );
    $res = expectJSON($res);
    is( $res->{result}, 1 );

    my $_2fDevices = from_json( getPSession('dwho')->data->{'_2fDevices'} );
    ok( $_2fDevices->[0]->{name} eq "new-contact", "Device was renamed" );

    $res = $client->_get(
        '/2fregisters',
        cookie => "lemonldap=$id",
        accept => "test/html",
    );

    # Delete
    my $unregister = getHtmlElement( $res,
            '//span[@prefix="work" and @device="work"]'
          . '/span[@trspan="unregister"]/..' )->get_node(1);

    ok( $unregister, "Found unregister button" );

    $epoch  = $unregister->getAttribute("epoch");
    $prefix = $unregister->getAttribute("prefix");
    ok( $epoch,  "Found epoch on delete button" );
    ok( $prefix, "Found prefix on delete button" );

    {
        my $delete_query = buildForm( { epoch => $epoch } );
        $res = $client->_post(
            "/2fregisters/$prefix/delete",
            $delete_query,
            length => length($delete_query),
            cookie => "lemonldap=$id",
        );
        my $json = expectBadRequest($res);
        ok( $res->[2]->[0] =~ 'csrfError',
            "Deletion expects valid CSRF token" );
    }

    $res = $client->_get(
        '/2fregisters',
        cookie => "lemonldap=$id",
        accept => "test/html",
    );

    $query = buildForm( { epoch => $epoch } );
    ok(
        $res = $client->_post(
            "/2fregisters/$prefix/delete",
            IO::String->new($query),
            cookie => "lemonldap=$id",
            length => length($query),
            custom => {
                HTTP_X_CSRF_CHECK => 1,
            },
        ),
        'Post deletion'
    );
    $res = expectJSON($res);
    is( $res->{result}, 1 );

    $_2fDevices = from_json( getPSession('dwho')->data->{'_2fDevices'} );
    ok( !@$_2fDevices, "Device was unregistered" );
};

subtest "Login and display available registrations for rtyler" => sub {

    my $query = "user=rtyler&password=rtyler";
    ok(
        $res = $client->_post(
            '/',
            IO::String->new($query),
            length => length($query),
            accept => 'text/html',
        ),
        'Auth query'
    );

    my $id = expectCookie($res);

    $res = $client->_get(
        '/2fregisters',
        cookie => "lemonldap=$id",
        accept => 'text/html',
    );
    ok(
        !getHtmlElement( $res, '//a[@href="/2fregisters/home"]' ),
        "Home is not offered because rule doesn't match"
    );
    ok( getHtmlElement( $res, '//a[@href="/2fregisters/work"]' ),
        "Found link to work register" );
    ok( getHtmlElement( $res, '//img[@src="/static/bootstrap/work.jpg"]' ),
        "Found image for work" );
};

clean_sessions();

done_testing();

