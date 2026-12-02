use strict;
use warnings;

use Test2::V0;
use FindBin;
use lib "$FindBin::Bin/lib";

use Test::Infisical qw(mock_sdk json_response secret_payload);

subtest 'update sends only the changed fields' => sub {
    my ( $sdk, $ua ) =
        mock_sdk( json_response( 200, { secret => secret_payload( secretValue => 'new', version => 2 ) } ) );

    my $secret = $sdk->secrets->update(
        project_id   => 'proj-1',
        environment  => 'dev',
        secret_name  => 'API_KEY',
        secret_value => 'new',
    );

    is( $secret->version,      2,     'new version returned' );
    is( $secret->secret_value, 'new', 'new value returned' );

    my $req = $ua->last_request;
    is( $req->{method}, 'PATCH',                                         'PATCH' );
    is( $req->{url},    'https://infisical.test/api/v4/secrets/API_KEY', 'v4 endpoint' );
    is( $req->{json},
        { projectId => 'proj-1', environment => 'dev', secretPath => '/', type => 'shared', secretValue => 'new' },
        'body', );
};

subtest 'rename and comment only' => sub {
    my ( $sdk, $ua ) = mock_sdk( json_response( 200, { secret => secret_payload( secretKey => 'RENAMED' ) } ) );

    my $secret = $sdk->secrets->update(
        project_id      => 'proj-1',
        environment     => 'dev',
        secret_path     => '/a/b',
        secret_name     => 'API_KEY',
        new_secret_name => 'RENAMED',
        secret_comment  => q{},
    );

    is( $secret->secret_key, 'RENAMED', 'renamed' );
    is(
        $ua->last_request->{json},
        {
            projectId     => 'proj-1',
            environment   => 'dev',
            secretPath    => '/a/b',
            type          => 'shared',
            newSecretName => 'RENAMED',
            secretComment => q{},
        },
        'empty comment is sent so it can be cleared',
    );
};

subtest 'the returned secret takes its location from the call' => sub {
    my %response = %{ secret_payload( secretKey => 'RENAMED', secretValue => q{}, secretComment => q{} ) };
    delete @response{qw(secretPath tags)};    # the real PATCH response has neither
    my ( $sdk, $ua ) = mock_sdk( json_response( 200, { secret => \%response } ) );

    my $secret = $sdk->secrets->update(
        project_id      => 'proj-1',
        environment     => 'dev',
        secret_path     => '/a/b',
        secret_name     => 'API_KEY',
        new_secret_name => 'RENAMED',
    );
    is( $secret->secret_key,  'RENAMED', 'key' );
    is( $secret->secret_path, '/a/b',    'path' );
    is( $secret->environment, 'dev',     'environment' );
    is( $secret->project_id,  'proj-1',  'project' );
};

subtest 'approval policy' => sub {
    my ( $sdk, $ua ) = mock_sdk( json_response( 200, { approval => { id => 'apr-2' } } ) );
    my $err = dies {
        $sdk->secrets->update( project_id => 'p', environment => 'prod', secret_name => 'K', secret_value => 'v' )
    };
    isa_ok( $err, 'Infisical::SDK::Error::ApprovalRequired' );
    like( $err->message, qr/approval request apr-2/, 'falls back to the approval id' );
};

subtest 'nothing to update' => sub {
    my ( $sdk, $ua ) = mock_sdk();
    my $err = dies {
        $sdk->secrets->update( project_id => 'p', environment => 'dev', secret_name => 'K' )
    };
    isa_ok( $err, 'Infisical::SDK::Error::Validation' );
    like( $err->message, qr/nothing to update/, 'message' );
    is( [ $ua->requests ], [], 'nothing sent' );
};

done_testing;
