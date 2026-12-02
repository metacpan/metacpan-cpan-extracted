use strict;
use warnings;

use Test2::V0;
use FindBin;
use lib "$FindBin::Bin/lib";

use Test::Infisical qw(json_response error_response network_error);
use Infisical::SDK::HTTP;

sub client {
    my ( $ua, %args ) = @_;
    return Infisical::SDK::HTTP->new( base_url => 'https://infisical.test', ua => $ua, retry_delay => 0, %args );
}

subtest 'rate limited requests are retried' => sub {
    my $ua = Test::Infisical::MockUA->new(
        error_response( 429, 'slow down' ),
        error_response( 429, 'slow down' ),
        json_response( 200, { ok => 1 } ),
    );
    is( client($ua)->post( '/x', json => {} ), { ok => 1 }, 'eventually succeeds' );
    is( scalar( my @r = $ua->requests ),       3,           'three attempts, even for a POST' );
};

subtest 'Retry-After is honoured' => sub {
    my $ua = Test::Infisical::MockUA->new( json_response( 429, { message => 'x' }, 'Retry-After' => '0' ),
        json_response( 200, {} ) );
    client( $ua, retry_delay => 60 )->get('/x');
    is( $ua->pending, 0, 'retried after Retry-After rather than the 60s backoff' );
};

subtest 'retries give up after max_retries' => sub {
    my $ua  = Test::Infisical::MockUA->new( map { error_response( 429, 'slow down' ) } 1 .. 3 );
    my $err = dies { client( $ua, max_retries => 2 )->get('/x') };
    is( $err->status_code, 429, 'last response raised' );
    is( $ua->pending,      0,   'one attempt plus two retries' );
};

subtest 'network errors' => sub {
    my $ua =
        Test::Infisical::MockUA->new( network_error('Timed out while waiting for socket to become ready for reading'),
        json_response( 200, {} ) );
    ok( lives { client($ua)->get('/x') }, 'GET retried after a timeout' );

    $ua = Test::Infisical::MockUA->new( network_error(q{Could not connect to 'infisical.test:443': Connection refused}),
        json_response( 200, {} ) );
    ok( lives { client($ua)->post( '/x', json => {} ) }, 'POST retried when the connection never opened' );

    # What HTTP::Tiny reports when the TLS handshake times out.
    for my $wants (qw(read write)) {
        $ua = Test::Infisical::MockUA->new(
            network_error("SSL connection failed for infisical.test: SSL wants a $wants first"),
            json_response( 200, {} ) );
        ok( lives { client($ua)->get('/x') }, "GET retried after the TLS handshake timed out (wants a $wants)" );
    }

    $ua = Test::Infisical::MockUA->new( network_error('Timed out while waiting for socket to become ready for reading'),
        json_response( 200, {} ) );
    my $err = dies { client($ua)->patch( '/x', json => {} ) };
    isa_ok( $err, 'Infisical::SDK::Error::Network' );
    is( $ua->pending, 1,       'PATCH not retried after a timeout, so a change is never applied twice' );
    is( $err->method, 'PATCH', 'method' );
    like( $err->message, qr{^PATCH https://infisical\.test/x failed: Timed out while waiting}, 'message' );

    for my $reason ( q{Cannot parse URL: 'localhost:8080/x'}, 'SSL connection failed for infisical.test: handshake' ) {
        $ua  = Test::Infisical::MockUA->new( network_error($reason), json_response( 200, {} ) );
        $err = dies { client($ua)->get('/x') };
        isa_ok( $err, ['Infisical::SDK::Error::Network'], $reason );
        is( $ua->pending, 1, "GET not retried after '$reason', which a retry cannot fix" );
    }
};

subtest 'error bodies' => sub {
    my $ua = Test::Infisical::MockUA->new(
        json_response(
            422,
            {
                statusCode => 422,
                message    => [ { path => ['secretValue'], message => 'Required' } ],
                error      => 'ValidationFailure'
            }
        ),
        {
            status  => 502,
            success => q{},
            reason  => 'Bad Gateway',
            headers => {},
            content => '<html>bad gateway</html>'
        },
        error_response( 403, 'You are not allowed', reqId => 'req-1' ),
    );
    my $http = client( $ua, max_retries => 0 );

    my $err = dies { $http->post( '/x', json => {} ) };
    like( $err->message, qr/"error":"ValidationFailure"/, '422 message is the whole body as JSON' );
    is( ref $err->body, 'HASH', 'decoded body kept' );

    $err = dies { $http->get('/x') };
    is( $err->status_code, 502,                        'non-JSON error' );
    is( $err->message,     'Bad Gateway',              'falls back to the reason phrase' );
    is( $err->body,        '<html>bad gateway</html>', 'raw body kept' );

    $err = dies { $http->get('/x') };
    is( $err->request_id, 'req-1', 'request id captured' );
};

subtest 'query strings' => sub {
    my $ua = Test::Infisical::MockUA->new( json_response( 200, {} ) );
    client($ua)->get( '/x', query => { a => 'b c', skip => undef, path => '/a/b' } );
    is( $ua->last_request->{query}, { a => 'b c', path => '/a/b' }, 'undef values dropped, values escaped' );
};

subtest 'a success body that is not a JSON object is an error' => sub {
    my $ua = Test::Infisical::MockUA->new(
        { status => 200, success => 1, reason => 'OK', headers => {}, content => '<html>captive portal</html>' },
        json_response( 200, [] ),
    );
    my $http = client($ua);

    for my $kind ( 'HTML', 'a JSON array' ) {
        my $err = dies { $http->get('/x') };
        isa_ok( $err, ['Infisical::SDK::Error'], "$kind: SDK error" );
        ok( !$err->isa('Infisical::SDK::Error::Request'), "$kind: not a request error, the status was 200" );
        is(
            $err->message,
            'GET https://infisical.test/x returned 200, but the body is not a JSON object. '
                . 'Check that site_url points to your Infisical instance.',
            "$kind: message"
        );
    }
};

subtest 'empty success body' => sub {
    my $ua = Test::Infisical::MockUA->new(
        { status => 204, success => 1, reason => 'No Content', headers => {}, content => q{} } );
    is( client($ua)->get('/x'), undef, 'undef' );
};

subtest 'escape_path_segment' => sub {
    is( Infisical::SDK::HTTP->escape_path_segment('A-b_c.d~e'), 'A-b_c.d~e',       'unreserved characters kept' );
    is( Infisical::SDK::HTTP->escape_path_segment('a/b c?#'),   'a%2Fb%20c%3F%23', 'reserved characters escaped' );
    is( Infisical::SDK::HTTP->escape_path_segment("caf\x{e9}"), 'caf%C3%A9',       'characters encoded as UTF-8' );
};

subtest 'default user agent' => sub {
    my $http = Infisical::SDK::HTTP->new( base_url => 'https://infisical.test', timeout => 3 );
    isa_ok( $http->ua, 'HTTP::Tiny' );
    like( $http->ua->agent, qr{^infisical-perl-sdk/}, 'identifies the SDK' );
    is( $http->ua->timeout, 3, 'timeout passed through' );
    ok( $http->ua->verify_SSL, 'TLS certificates verified' );
    is( $http->ua->max_redirect, 0, 'redirects not followed, so the token cannot leak to another host' );
};

done_testing;
