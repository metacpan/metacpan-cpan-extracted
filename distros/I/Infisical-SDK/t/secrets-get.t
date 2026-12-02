use strict;
use warnings;

use Test2::V0;
use FindBin;
use lib "$FindBin::Bin/lib";

use Test::Infisical qw(mock_sdk json_response error_response secret_payload);

subtest 'get fetches a secret by name' => sub {
    my ( $sdk, $ua ) = mock_sdk(
        json_response(
            200,
            {
                secret => secret_payload(
                    secretKey      => 'DB_URL',
                    secretValue    => 'postgres://db',
                    secretPath     => '/backend',
                    version        => 4,
                    secretMetadata => [ { key => 'owner', value => 'payments', isEncrypted => JSON::PP::false } ],
                    tags           => [ { id  => 't1',    slug  => 'prod',     color       => '#fff' } ],
                )
            }
        )
    );

    my $secret = $sdk->secrets->get(
        project_id  => 'proj-1',
        environment => 'dev',
        secret_path => '/backend',
        secret_name => 'DB_URL',
    );

    isa_ok( $secret, 'Infisical::SDK::Secret' );
    is(
        $secret,
        object {
            call secret_key          => 'DB_URL';
            call secret_value        => 'postgres://db';
            call secret_path         => '/backend';
            call environment         => 'dev';
            call project_id          => 'proj-1';
            call version             => 4;
            call type                => 'shared';
            call secret_value_hidden => 0;
            call secret_metadata     => [ { key => 'owner', value => 'payments', is_encrypted => 0 } ];
            call tags                => [ { id  => 't1',    slug  => 'prod',     color        => '#fff' } ];
        },
        'response mapped to a Secret',
    );

    my $req = $ua->last_request;
    is( $req->{method}, 'GET',                                          'GET' );
    is( $req->{path},   'https://infisical.test/api/v4/secrets/DB_URL', 'v4 endpoint' );
    is(
        $req->{query},
        {
            projectId              => 'proj-1',
            environment            => 'dev',
            secretPath             => '/backend',
            type                   => 'shared',
            includeImports         => 'true',
            expandSecretReferences => 'true',
            viewSecretValue        => 'true',
        },
        'query string with defaults',
    );
};

subtest 'optional arguments and URL escaping' => sub {
    my ( $sdk, $ua ) = mock_sdk( json_response( 200, { secret => secret_payload() } ) );

    $sdk->secrets->get(
        {
            project_id        => 'proj-1',
            environment       => 'prod',
            secret_name       => 'WEIRD NAME/1',
            version           => 2,
            view_secret_value => 0,
        }
    );

    my $req = $ua->last_request;
    is( $req->{path}, 'https://infisical.test/api/v4/secrets/WEIRD%20NAME%2F1', 'name escaped as one path segment' );
    like(
        $req->{query},
        {
            version                => 2,
            type                   => 'shared',
            secretPath             => '/',
            includeImports         => 'true',
            expandSecretReferences => 'true',
            viewSecretValue        => 'false',
        },
        'hash reference arguments and false flags; always shared, expanded and with imports',
    );
};

subtest 'imports cannot be turned off' => sub {
    my ( $sdk, $ua ) = mock_sdk();
    my %args = ( project_id => 'p', environment => 'dev', secret_name => 'K', include_imports => 0 );

    my $err = dies { $sdk->secrets->get(%args) };
    isa_ok( $err, 'Infisical::SDK::Error::Validation' );
    like( $err->message, qr/include_imports/, 'include_imports is not an argument' );
    is( [ $ua->requests ], [], 'nothing sent' );
};

subtest 'not found' => sub {
    my ( $sdk, $ua ) = mock_sdk( error_response( 404, q{Secret with name 'NOPE' not found} ) );
    my $err = dies { $sdk->secrets->get( project_id => 'p', environment => 'dev', secret_name => 'NOPE' ) };
    isa_ok( $err, 'Infisical::SDK::Error::Request' );
    is( $err->status_code, 404, 'status 404' );
    like(
        "$err",
        qr/^\[URL=\S+\] \[Method=GET\] \[StatusCode=404\] Secret with name 'NOPE' not found at \S+ line \d+\.$/,
        'stringifies with request context and caller location'
    );
    like( $err->file, qr/secrets-get\.t$/, 'reports the caller file' );
};

subtest 'validation' => sub {
    my ( $sdk, $ua ) = mock_sdk();

    like(
        dies { $sdk->secrets->get( project_id => 'p', environment => 'dev' ) },
        qr/^Infisical::SDK::Secrets->get: missing required argument: secret_name at /,
        'missing argument',
    );
    like(
        dies { $sdk->secrets->get( project_id => 'p', environment => 'dev', secret_name => 'X', secretPath => '/a' ) },
        qr/unrecognized argument: secretPath/,
        'unknown argument rejected',
    );
    like(
        dies { $sdk->secrets->get( project_id => 'p', environment => 'dev', secret_name => 'X', secret_path => 'a' ) },
        qr/argument 'secret_path' must be a folder path that starts with '\/'/,
        'bad secret_path',
    );
    like(
        dies { $sdk->secrets->get( project_id => 'p', environment => 'dev', secret_name => 'X', type => 'personal' ) },
        qr/unrecognized argument: type/,
        'type is not an option; only shared secrets are supported',
    );
    like(
        dies {
            $sdk->secrets->get(
                project_id               => 'p',
                environment              => 'dev',
                secret_name              => 'X',
                expand_secret_references => 0,
            )
        },
        qr/unrecognized argument: expand_secret_references/,
        'references are always expanded',
    );
    like(
        dies { $sdk->secrets->get( project_id => 'p', environment => 'dev', secret_name => 'X', version => 'latest' ) },
        qr/argument 'version' must be a positive integer/,
        'bad version',
    );
    like( dies { $sdk->secrets->get('X') }, qr/expected named arguments/, 'positional argument' );
    isa_ok( dies { $sdk->secrets->get('X') }, 'Infisical::SDK::Error::Validation' );
    is( [ $ua->requests ], [], 'nothing sent' );
};

subtest 'a response without a secret is an error' => sub {
    my ( $sdk, $ua ) = mock_sdk( json_response( 200, {} ), json_response( 200, { secret => { secretValue => 'v' } } ) );
    my %args = ( project_id => 'proj-1', environment => 'dev', secret_name => 'DB_URL' );

    for my $case ( 'no secret', 'no secretKey' ) {
        my $err = dies { $sdk->secrets->get(%args) };
        isa_ok( $err, ['Infisical::SDK::Error'], "$case: SDK error" );
        is(
            $err->message,
            'The response from Infisical has no secret, or the secret has no name. '
                . 'Check that site_url points to your Infisical instance.',
            "$case: message"
        );
    }
};

done_testing;
