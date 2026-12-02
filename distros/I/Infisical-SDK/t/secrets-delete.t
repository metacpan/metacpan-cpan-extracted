use strict;
use warnings;

use Test2::V0;
use FindBin;
use lib "$FindBin::Bin/lib";

use Test::Infisical qw(mock_sdk json_response error_response network_error secret_payload);

subtest 'delete sends the location and returns the deleted secret' => sub {
    my %response = %{ secret_payload( secretKey => 'API_KEY', secretValue => 'abc123' ) };
    delete $response{secretPath};
    my ( $sdk, $ua ) = mock_sdk( json_response( 200, { secret => \%response } ) );

    my $secret = $sdk->secrets->delete(
        project_id  => 'proj-1',
        environment => 'dev',
        secret_path => '/a/b',
        secret_name => 'API_KEY',
    );

    isa_ok( $secret, 'Infisical::SDK::Secret' );
    is( $secret->secret_key,   'API_KEY', 'key' );
    is( $secret->secret_value, 'abc123',  'value before the delete' );
    is( $secret->secret_path,  '/a/b',    'path from the call' );
    is( $secret->environment,  'dev',     'environment' );
    is( $secret->project_id,   'proj-1',  'project' );

    my $req = $ua->last_request;
    is( $req->{method}, 'DELETE',                                        'DELETE' );
    is( $req->{url},    'https://infisical.test/api/v4/secrets/API_KEY', 'v4 endpoint' );

    my %body = ( projectId => 'proj-1', environment => 'dev', secretPath => '/a/b', type => 'shared' );
    is( $req->{json}, \%body, 'body' );
};

subtest 'the folder defaults to the root and the name is escaped' => sub {
    my ( $sdk, $ua ) = mock_sdk( json_response( 200, { secret => secret_payload( secretKey => 'A/B' ) } ) );

    $sdk->secrets->delete( project_id => 'proj-1', environment => 'dev', secret_name => 'A/B' );

    my $req = $ua->last_request;
    is( $req->{url},              'https://infisical.test/api/v4/secrets/A%2FB', 'slash escaped' );
    is( $req->{json}{secretPath}, '/',                                           'root folder' );
};

subtest 'a missing secret is a 404' => sub {
    my ( $sdk, $ua ) = mock_sdk( error_response( 404, 'Secret not found', reqId => 'req-9' ) );
    my $err = dies { $sdk->secrets->delete( project_id => 'p', environment => 'dev', secret_name => 'GONE' ) };
    isa_ok( $err, 'Infisical::SDK::Error::Request' );
    is( $err->status_code, 404,                'status' );
    is( $err->request_id,  'req-9',            'request id' );
    is( $err->message,     'Secret not found', 'message' );
};

subtest 'approval policy' => sub {
    my ( $sdk, $ua ) = mock_sdk( json_response( 200, { approval => { id => 'apr-3', slug => 'delete-key' } } ) );
    my $err = dies { $sdk->secrets->delete( project_id => 'p', environment => 'prod', secret_name => 'K' ) };
    isa_ok( $err, 'Infisical::SDK::Error::ApprovalRequired' );
    is( $err->approval->{id}, 'apr-3', 'approval request' );
    like( $err->message, qr/approval request delete-key/, 'message names the request' );
};

subtest 'a delete that timed out is not retried' => sub {
    my ( $sdk, $ua ) = mock_sdk( network_error('Timed out'), json_response( 200, {} ) );

    my $err = dies { $sdk->secrets->delete( project_id => 'p', environment => 'dev', secret_name => 'API_KEY' ) };
    isa_ok( $err, 'Infisical::SDK::Error::Network' );
    is( $ua->pending, 1, 'one attempt, because a retry after a delete that succeeded would get a 404' );
};

subtest 'arguments are checked before any request' => sub {
    my ( $sdk, $ua ) = mock_sdk();
    my %where = ( project_id => 'p', environment => 'dev' );

    my $err = dies { $sdk->secrets->delete(%where) };
    isa_ok( $err, 'Infisical::SDK::Error::Validation' );
    like( $err->message, qr/secret_name/, 'missing secret_name' );

    $err = dies { $sdk->secrets->delete( %where, secret_name => 'K', secretPath => '/x' ) };
    isa_ok( $err, 'Infisical::SDK::Error::Validation' );
    like( $err->message, qr/secretPath/, 'unknown argument named' );

    is( [ $ua->requests ], [], 'nothing sent' );
};

done_testing;
