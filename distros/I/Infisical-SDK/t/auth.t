use strict;
use warnings;

use Test2::V0;
use FindBin;
use lib "$FindBin::Bin/lib";

use Test::Infisical qw(json_response error_response);
use Infisical::SDK;

sub fresh_sdk {
    my $ua = Test::Infisical::MockUA->new(@_);
    return ( Infisical::SDK->new( site_url => 'https://infisical.test/', ua => $ua ), $ua );
}

my $login_ok = json_response( 200,
    { accessToken => 'tok-123', expiresIn => 7200, accessTokenMaxTTL => 7200, tokenType => 'Bearer' } );

subtest 'login exchanges credentials for a token used on later requests' => sub {
    my ( $sdk, $ua ) = fresh_sdk( $login_ok, json_response( 200, { secrets => [], imports => [] } ) );

    is( $sdk->auth->access_token, undef, 'no token before login' );

    my $returned = $sdk->auth->universal_auth->login( client_id => 'cid', client_secret => 'csecret' );
    ref_is( $returned, $sdk, 'login returns the SDK for chaining' );

    my $login = $ua->last_request;
    is( $login->{method}, 'POST', 'POST' );
    is(
        $login->{url},
        'https://infisical.test/api/v1/auth/universal-auth/login',
        'trailing slash on site_url is dropped'
    );
    is( $login->{json}, { clientId => 'cid', clientSecret => 'csecret' }, 'credentials sent as JSON' );
    is( $login->{headers}{Authorization}, undef,                          'no bearer token on the login call' );

    is( $sdk->auth->access_token, 'tok-123', 'token stored' );

    $sdk->secrets->list( project_id => 'p', environment => 'dev' );
    is( $ua->last_request->{headers}{Authorization}, 'Bearer tok-123', 'token sent on later calls' );
};

subtest 'chained construction and login' => sub {
    my $ua  = Test::Infisical::MockUA->new($login_ok);
    my $sdk = Infisical::SDK->new( ua => $ua )->auth->universal_auth->login( client_id => 'a', client_secret => 'b' );
    isa_ok( $sdk, 'Infisical::SDK' );
    is( $sdk->auth->access_token, 'tok-123', 'chained SDK is authenticated' );
    is(
        $ua->last_request->{url},
        'https://app.infisical.com/api/v1/auth/universal-auth/login',
        'defaults to Infisical Cloud'
    );
};

subtest 'unknown constructor options are rejected' => sub {
    my $err = dies { Infisical::SDK->new( siteUrl => 'https://infisical.internal', timeout => 5 ) };
    isa_ok( $err, 'Infisical::SDK::Error::Validation' );
    like( $err->message, qr/^Infisical::SDK->new: unrecognized argument: siteUrl$/, 'names the typo' );
};

subtest 'invalid constructor values are rejected' => sub {
    my @cases = (
        [ site_url    => q{},              qr/'site_url' must be an http:\/\/ or https:\/\/ URL/ ],
        [ site_url    => 'localhost:8080', qr/'site_url' must be an http:\/\/ or https:\/\/ URL/ ],
        [ timeout     =>  0,               qr/'timeout' must be a positive number/ ],
        [ max_retries => -1,               qr/'max_retries' must be zero or a positive integer/ ],
        [ ua          => 'x',              qr/'ua' must be an object with a 'request' method/ ],
    );
    for my $case (@cases) {
        my ( $name, $value, $message ) = @{$case};
        my $err = dies { Infisical::SDK->new( $name => $value ) };
        isa_ok( $err, ['Infisical::SDK::Error::Validation'], "$name => '$value'" );
        like( $err->message, qr/^Infisical::SDK->new: argument $message/, "$name => '$value' names the problem" );
    }
};

subtest 'credentials fall back to environment variables' => sub {
    local $ENV{INFISICAL_UNIVERSAL_AUTH_CLIENT_ID}     = 'env-id';
    local $ENV{INFISICAL_UNIVERSAL_AUTH_CLIENT_SECRET} = 'env-secret';

    my ( $sdk, $ua ) = fresh_sdk($login_ok);
    $sdk->auth->universal_auth->login;
    is( $ua->last_request->{json}, { clientId => 'env-id', clientSecret => 'env-secret' }, 'read from %ENV' );

    ( $sdk, $ua ) = fresh_sdk($login_ok);
    $sdk->auth->universal_auth->login( client_id => 'explicit', organization_slug => 'sub-org' );
    is(
        $ua->last_request->{json},
        { clientId => 'explicit', clientSecret => 'env-secret', organizationSlug => 'sub-org' },
        'explicit arguments win, organization_slug is passed through',
    );
};

subtest 'missing credentials fail before any request' => sub {
    local $ENV{INFISICAL_UNIVERSAL_AUTH_CLIENT_ID};
    local $ENV{INFISICAL_UNIVERSAL_AUTH_CLIENT_SECRET};

    my ( $sdk, $ua ) = fresh_sdk();
    my $err = dies { $sdk->auth->universal_auth->login( client_id => 'cid' ) };
    isa_ok( $err, 'Infisical::SDK::Error::Validation' );
    like( $err->message, qr/pass client_secret or set the INFISICAL_UNIVERSAL_AUTH_CLIENT_SECRET/, 'names the fix' );
    is( [ $ua->requests ], [], 'nothing sent' );
};

subtest 'rejected credentials raise a request error without leaking them' => sub {
    my ( $sdk, $ua ) = fresh_sdk( error_response( 401, 'Invalid credentials', reqId => 'req-9' ) );
    my $err = dies { $sdk->auth->universal_auth->login( client_id => 'cid', client_secret => 'super-secret' ) };
    isa_ok( $err, 'Infisical::SDK::Error::Request' );
    is( $err->status_code, 401,                   'status' );
    is( $err->request_id,  'req-9',               'request id' );
    is( $err->message,     'Invalid credentials', 'server message' );
    unlike( "$err", qr/super-secret/, 'client secret not in the error' );
    is( $sdk->auth->access_token, undef, 'no token stored' );
};

subtest 'a login response without a token is an error' => sub {
    my $no_token = qr/->login: the login response has no access token$/;
    my @cases    = (
        [ json_response( 200, {} ),                     $no_token ],
        [ json_response( 200, { accessToken => q{} } ), $no_token ],
        [
            { status => 200, success => 1, reason => 'OK', headers => {}, content => '<html>proxy login</html>' },
            qr/returned 200, but the body is not a JSON object\. Check that site_url points/,
        ],
    );
    for my $case (@cases) {
        my ( $response, $message ) = @{$case};

        my ( $sdk, $ua ) = fresh_sdk( $login_ok, $response );
        $sdk->auth->universal_auth->login( client_id => 'cid', client_secret => 'csecret' );

        my $err = dies { $sdk->auth->universal_auth->login( client_id => 'cid', client_secret => 'csecret' ) };
        isa_ok( $err, ['Infisical::SDK::Error'], 'SDK error' );
        like( $err->message, $message, 'message' );
        is( $sdk->auth->access_token, 'tok-123', 'token from the earlier login kept' );
    }
};

done_testing;
