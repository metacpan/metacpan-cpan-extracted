use strict;
use warnings;

use Test2::V0;
use FindBin;
use lib "$FindBin::Bin/lib";

use Test::Infisical qw(mock_sdk json_response error_response secret_payload);

subtest 'create sends the secret and returns it' => sub {
    my ( $sdk, $ua ) =
        mock_sdk( json_response( 200, { secret => secret_payload( secretKey => 'NEW', secretValue => 'v' ) } ) );

    my $secret = $sdk->secrets->create(
        project_id   => 'proj-1',
        environment  => 'dev',
        secret_name  => 'NEW',
        secret_value => 'v',
    );

    is( $secret->secret_key,   'NEW', 'returned secret' );
    is( $secret->secret_value, 'v',   'returned value' );

    my $req = $ua->last_request;
    is( $req->{method},                  'POST',                                      'POST' );
    is( $req->{url},                     'https://infisical.test/api/v4/secrets/NEW', 'v4 endpoint' );
    is( $req->{headers}{'Content-Type'}, 'application/json',                          'JSON body' );
    is(
        $req->{json},
        { projectId => 'proj-1', environment => 'dev', secretPath => '/', type => 'shared', secretValue => 'v' },
        'only the given fields are sent',
    );
};

subtest 'numbers are sent as JSON strings' => sub {
    my ( $sdk, $ua ) = mock_sdk( json_response( 200, { secret => secret_payload() } ) );
    my $pin = 123456;
    $sdk->secrets->create(
        project_id   => 'p',
        environment  => 'dev',
        secret_name  => 'PIN',
        secret_value => $pin,
        tag_ids      => [42]
    );
    like( $ua->last_request->{content}, qr/"secretValue":"123456"/, 'value is a string' );
    like( $ua->last_request->{content}, qr/"tagIds":\["42"\]/,      'nested values too' );
};

subtest 'optional fields' => sub {
    my ( $sdk, $ua ) = mock_sdk( json_response( 200, { secret => secret_payload() } ) );

    $sdk->secrets->create(
        project_id              => 'proj-1',
        environment             => 'dev',
        secret_path             => '/backend',
        secret_name             => 'API_KEY',
        secret_value            => q{},
        secret_comment          => 'billing',
        tag_ids                 => [ 'tag-1', 'tag-2' ],
        skip_multiline_encoding => 1,
        secret_metadata         => [ { key => 'owner', value => 'payments' }, { key => 'ticket', is_encrypted => 1 } ],
    );

    is(
        $ua->last_request->{json},
        {
            projectId             => 'proj-1',
            environment           => 'dev',
            secretPath            => '/backend',
            type                  => 'shared',
            secretValue           => q{},
            secretComment         => 'billing',
            tagIds                => [ 'tag-1', 'tag-2' ],
            skipMultilineEncoding => T(),
            secretMetadata        => [
                { key => 'owner',  value => 'payments', isEncrypted => F() },
                { key => 'ticket', value => q{},        isEncrypted => T() },
            ],
        },
        'camelCase body with JSON booleans',
    );
    ok( JSON::PP::is_bool( $ua->last_request->{json}{skipMultilineEncoding} ), 'sent as a JSON boolean, not 1' );
};

subtest 'the returned secret takes its location from the call' => sub {
    my %response = %{ secret_payload( secretKey => 'NEW', workspace => 'proj-1', environment => 'staging' ) };
    delete @response{qw(secretPath tags)};    # the real POST response has neither
    my ( $sdk, $ua ) = mock_sdk( json_response( 200, { secret => \%response } ) );

    my $secret = $sdk->secrets->create(
        project_id   => 'proj-1',
        environment  => 'staging',
        secret_path  => '/backend',
        secret_name  => 'NEW',
        secret_value => 'v',
    );
    is( $secret->secret_path, '/backend', 'path' );
    is( $secret->environment, 'staging',  'environment' );
    is( $secret->project_id,  'proj-1',   'project' );
    is( $secret->tags,        [],         'tags are empty, as documented' );
};

subtest 'approval policy' => sub {
    my ( $sdk, $ua ) =
        mock_sdk( json_response( 200, { approval => { id => 'apr-1', slug => 'bright-otter', status => 'open' } } ) );

    my $err = dies {
        $sdk->secrets->create( project_id => 'p', environment => 'prod', secret_name => 'K', secret_value => 'v' )
    };
    isa_ok( $err, 'Infisical::SDK::Error::ApprovalRequired' );
    isa_ok( $err, 'Infisical::SDK::Error' );
    is( $err->approval->{slug}, 'bright-otter', 'approval attached' );
    like( $err->message, qr/Changing secret 'K' requires approval; Infisical opened approval request bright-otter/,
        'message' );
};

subtest 'already exists' => sub {
    my ( $sdk, $ua ) = mock_sdk( error_response( 400, 'Secret already exist' ) );
    my $err = dies {
        $sdk->secrets->create( project_id => 'p', environment => 'dev', secret_name => 'K', secret_value => 'v' )
    };
    is( $err->status_code,               400, 'request error' );
    is( scalar( my @r = $ua->requests ), 1,   'not retried' );
};

subtest 'validation' => sub {
    my ( $sdk, $ua ) = mock_sdk();
    my %base = ( project_id => 'p', environment => 'dev', secret_name => 'K' );

    like( dies { $sdk->secrets->create(%base) }, qr/missing required argument: secret_value/, 'value required' );
    like(
        dies { $sdk->secrets->create( %base, secret_value => undef ) },
        qr/argument 'secret_value' must be a string/,
        'undef value'
    );
    like( dies { $sdk->secrets->create( %base, secret_value => 'v', tag_ids => 'tag-1' ) },
        qr/argument 'tag_ids' must be an array reference/, 'tag_ids' );
    like(
        dies { $sdk->secrets->create( %base, secret_value => 'v', secret_metadata => [ { value => 'x' } ] ) },
        qr/argument 'secret_metadata' must be an array reference of hashes/,
        'metadata needs a key',
    );
    for my $reminder (qw(secret_reminder_repeat_days secret_reminder_note)) {
        like(
            dies { $sdk->secrets->create( %base, secret_value => 'v', $reminder => 30 ) },
            qr/unrecognized argument: $reminder at /,
            "$reminder is not supported",
        );
    }
    is( [ $ua->requests ], [], 'nothing sent' );
};

done_testing;
