use strict;
use warnings;

use Test2::V0;
use FindBin;
use lib "$FindBin::Bin/lib";

use Test::Infisical qw(mock_sdk json_response secret_payload);

my %location = ( project_id => 'proj-1', environment => 'dev' );

sub secret {
    my ( $key, $value, $path ) = @_;
    return secret_payload( secretKey => $key, secretValue => $value, secretPath => $path // '/' );
}

subtest 'list returns Secret objects and sends the right query' => sub {
    my ( $sdk, $ua ) =
        mock_sdk( json_response( 200, { secrets => [ secret( A => 1 ), secret( B => 2 ) ], imports => [] } ) );

    my @secrets = $sdk->secrets->list( %location, tag_slugs => [ 'prod', 'db' ] );

    is( [ map { $_->secret_key } @secrets ], [qw(A B)], 'secrets in order' );
    isa_ok( $_, 'Infisical::SDK::Secret' ) for @secrets;

    my $req = $ua->last_request;
    is( $req->{path}, 'https://infisical.test/api/v4/secrets', 'v4 endpoint' );
    is(
        $req->{query},
        {
            projectId              => 'proj-1',
            environment            => 'dev',
            secretPath             => '/',
            recursive              => 'false',
            includeImports         => 'true',
            expandSecretReferences => 'true',
            viewSecretValue        => 'true',
            tagSlugs               => 'prod,db',
        },
        'query string',
    );
};

subtest 'scalar context returns the count' => sub {
    my ( $sdk, $ua ) =
        mock_sdk( json_response( 200, { secrets => [ secret( A => 1 ), secret( B => 2 ), secret( C => 3 ) ] } ) );
    my $count = $sdk->secrets->list(%location);
    is( $count, 3, 'count' );
};

subtest 'recursive listing keeps one secret per key, closest to the listed folder' => sub {
    my ( $sdk, $ua ) = mock_sdk(
        json_response(
            200,
            {
                secrets => [
                    secret( SHARED   => 'deep',   '/app/api/v1' ),
                    secret( DB_URL   => 'nested', '/app/api' ),
                    secret( SHARED   => 'nested', '/app/api' ),
                    secret( DB_URL   => 'top',    '/app' ),
                    secret( ONLY_API => 'x',      '/app/api' ),
                    secret( SHARED   => 'top',    '/app' ),
                    secret( SIBLING  => 'one',    '/app/worker' ),
                    secret( SIBLING  => 'two',    '/app/api' ),
                ],
            }
        )
    );

    my @secrets = $sdk->secrets->list( %location, secret_path => '/app', recursive => 1 );
    my %by_key  = map { $_->secret_key => $_ } @secrets;

    is( scalar @secrets,                       4,      'no duplicate keys' );
    is( $ua->last_request->{query}{recursive}, 'true', 'recursive requested' );
    is( $by_key{DB_URL}->secret_value,         'top',  'top-level folder wins over a subfolder' );
    is( $by_key{SHARED}->secret_value,         'top',  'top-level folder wins over deeper ones, regardless of order' );
    is( $by_key{SHARED}->secret_path,          '/app', 'the winning secret keeps its own path' );
    is( $by_key{SIBLING}->secret_value, 'two', 'between folders at the same depth, the path that sorts first wins' );
    is(
        [ map { $_->secret_key } @secrets ],
        [qw(DB_URL ONLY_API SHARED SIBLING)],
        'server order of the winners is kept'
    );
};

subtest 'the same-depth winner does not depend on server order' => sub {
    my @siblings = ( secret( SIBLING => 'api', '/app/api' ), secret( SIBLING => 'worker', '/app/worker' ) );
    for my $order ( [ 0, 1 ], [ 1, 0 ] ) {
        my ( $sdk, $ua ) = mock_sdk( json_response( 200, { secrets => [ @siblings[ @{$order} ] ] } ) );
        my @secrets = $sdk->secrets->list( %location, secret_path => '/app', recursive => 1 );
        is( [ map { $_->secret_path } @secrets ], ['/app/api'], "server order @{$order}" );
    }
};

subtest 'duplicates are kept when not recursive' => sub {
    my ( $sdk, $ua ) = mock_sdk( json_response( 200, { secrets => [ secret( A => 1 ), secret( A => 2 ) ] } ) );
    is( scalar( my @s = $sdk->secrets->list(%location) ), 2, 'dedupe only applies to recursive listings' );
};

subtest 'imported secrets are merged, local and later imports win' => sub {

    # Like the real API, imported secrets carry the importing folder's path and an empty workspace.
    my $imported = sub {
        my ( $key, $value ) = @_;
        return {
            secretKey         => $key,
            secretValue       => $value,
            secretPath        => '/',
            workspace         => q{},
            secretValueHidden => JSON::PP::false,
        };
    };
    my ( $sdk, $ua ) = mock_sdk(
        json_response(
            200,
            {
                secrets => [ secret( LOCAL => 'local' ), secret( OVERRIDE => 'local' ) ],
                imports => [
                    {
                        secretPath  => '/shared',
                        environment => 'dev',
                        secrets     => [
                            $imported->( OVERRIDE   => 'first-import' ),
                            $imported->( IMPORTED   => 'first-import' ),
                            $imported->( ONLY_FIRST => 'first' ),
                        ],
                    },
                    {
                        secretPath  => '/common',
                        environment => 'prod',
                        secrets     => [ $imported->( IMPORTED => 'second-import' ) ],
                    },
                ],
            }
        )
    );

    my @secrets = $sdk->secrets->list(%location);
    my %by_key  = map { $_->secret_key => $_ } @secrets;

    is( [ sort keys %by_key ],           [qw(IMPORTED LOCAL ONLY_FIRST OVERRIDE)], 'one entry per key' );
    is( $by_key{OVERRIDE}->secret_value, 'local',                                  'local secret wins over an import' );
    is( $by_key{IMPORTED}->secret_value,  'second-import', 'later import wins over an earlier one' );
    is( $by_key{IMPORTED}->secret_path,   '/common',       'imported secret records where it came from' );
    is( $by_key{IMPORTED}->environment,   'prod',          'and from which environment' );
    is( $by_key{ONLY_FIRST}->secret_path, '/shared',       'path from its own import' );
    is( $by_key{IMPORTED}->project_id,    'proj-1',        'project from the request, not the empty workspace' );
};

subtest 'imports cannot be turned off' => sub {
    my ( $sdk, $ua ) = mock_sdk();
    my $err = dies { $sdk->secrets->list( %location, include_imports => 0 ) };
    isa_ok( $err, 'Infisical::SDK::Error::Validation' );
    like( $err->message, qr/include_imports/, 'include_imports is not an argument' );
    is( [ $ua->requests ], [], 'nothing sent' );
};

subtest 'attach_to_env exports secrets to %ENV' => sub {
    my ( $sdk, $ua ) = mock_sdk(
        json_response(
            200,
            {
                secrets => [
                    secret( INFISICAL_TEST_A => 'alpha' ),
                    secret( INFISICAL_TEST_B => 'beta', '/a' ),
                    secret( INFISICAL_TEST_B => 'deep', '/a/b' )
                ],
                imports => [
                    {
                        secretPath  => '/x',
                        environment => 'dev',
                        secrets     => [ { secretKey => 'INFISICAL_TEST_C', secretValue => 'gamma' } ]
                    }
                ],
            }
        )
    );

    local %ENV = %ENV;
    $ENV{INFISICAL_TEST_A} = 'stale';

    $sdk->secrets->list( %location, recursive => 1, attach_to_env => 1 );

    is( $ENV{INFISICAL_TEST_A}, 'alpha', 'existing variable overwritten' );
    is( $ENV{INFISICAL_TEST_B}, 'beta',  'deduplicated value exported' );
    is( $ENV{INFISICAL_TEST_C}, 'gamma', 'imported secret exported' );

SKIP: {
        skip 'shell quoting differs on Windows', 1 if $^O eq 'MSWin32';
        is( scalar qx{$^X -e 'print \$ENV{INFISICAL_TEST_A}'}, 'alpha', 'visible to child processes' );
    }
};

subtest 'attach_to_env refuses hidden values without touching %ENV' => sub {
    my ( $sdk, $ua ) = mock_sdk(
        json_response(
            200,
            {
                secrets => [
                    secret( INFISICAL_TEST_VISIBLE => 'ok' ),
                    secret_payload(
                        secretKey         => 'INFISICAL_TEST_HIDDEN',
                        secretValue       => '<hidden-by-infisical>',
                        secretValueHidden => JSON::PP::true,
                    ),
                ],
            }
        )
    );

    local %ENV = %ENV;
    $ENV{INFISICAL_TEST_HIDDEN} = 'working-credential';

    my $err = dies { $sdk->secrets->list( %location, attach_to_env => 1 ) };
    isa_ok( $err, 'Infisical::SDK::Error' );
    like(
        $err->message,
        qr/cannot read the value of INFISICAL_TEST_HIDDEN; %ENV was left unchanged/,
        'names the hidden secret'
    );
    is( $ENV{INFISICAL_TEST_HIDDEN}, 'working-credential', 'existing value kept' );
    ok( !exists $ENV{INFISICAL_TEST_VISIBLE}, 'nothing exported' );
};

subtest 'attach_to_env exports UTF-8 bytes' => sub {
    my ( $sdk, $ua ) =
        mock_sdk( json_response( 200, { secrets => [ secret( INFISICAL_TEST_UTF8 => "caf\x{e9} \x{2603}" ) ] } ) );

    local %ENV = %ENV;
    $sdk->secrets->list( %location, attach_to_env => 1 );
    is( $ENV{INFISICAL_TEST_UTF8}, "caf\xc3\xa9 \xe2\x98\x83", 'stored as UTF-8 bytes' );

SKIP: {
        skip 'shell quoting differs on Windows', 1 if $^O eq 'MSWin32';
        is( unpack( 'H*', scalar qx{$^X -e 'print \$ENV{INFISICAL_TEST_UTF8}'} ),
            '636166c3a920e29883', 'child process reads the same bytes' );
    }
};

subtest 'attach_to_env needs real values' => sub {
    my ( $sdk, $ua ) = mock_sdk();
    my $err = dies { $sdk->secrets->list( %location, attach_to_env => 1, view_secret_value => 0 ) };
    isa_ok( $err, 'Infisical::SDK::Error::Validation' );
    like( $err->message, qr/attach_to_env needs view_secret_value/, 'message' );
    is( [ $ua->requests ], [], 'nothing sent' );
};

subtest 'references are always expanded' => sub {
    my ( $sdk, $ua ) = mock_sdk();
    my $err = dies { $sdk->secrets->list( %location, expand_secret_references => 0 ) };
    isa_ok( $err, 'Infisical::SDK::Error::Validation' );
    like( $err->message, qr/unrecognized argument: expand_secret_references/, 'message' );
    is( [ $ua->requests ], [], 'nothing sent' );
};

subtest 'a response that is not a list of secrets is an error' => sub {
    my %import = ( secretPath => '/x', environment => 'dev' );
    my @cases  = (
        [ 'empty body',             json_response( 200, undef ) ],
        [ 'no secrets',             json_response( 200, {} ) ],
        [ 'secrets not an array',   json_response( 200, { secrets => {} } ) ],
        [ 'imports not an array',   json_response( 200, { secrets => [], imports => {} } ) ],
        [ 'import not a hash',      json_response( 200, { secrets => [], imports => ['oops'] } ) ],
        [ 'import with no secrets', json_response( 200, { secrets => [], imports => [ {%import} ] } ) ],
    );
    for my $case (@cases) {
        my ( $name, $response ) = @{$case};
        my ( $sdk,  $ua )       = mock_sdk($response);

        my $err = dies { $sdk->secrets->list( %location, attach_to_env => 1 ) };
        isa_ok( $err, ['Infisical::SDK::Error'], "$name: SDK error" );
        is(
            $err->message,
            'Infisical::SDK::Secrets->list: the response from Infisical is not a list of secrets. '
                . 'Check that site_url points to your Infisical instance.',
            "$name: message"
        );
    }

    my ( $sdk, $ua ) =
        mock_sdk( json_response( 200, { secrets => [], imports => [ { %import, secrets => ['oops'] } ] } ) );
    my $err = dies { $sdk->secrets->list(%location) };
    isa_ok( $err, ['Infisical::SDK::Error'], 'an imported secret that is not a hash is an SDK error' );
    like( $err->message, qr/^The response from Infisical has no secret/, 'message' );

    ( $sdk, $ua ) = mock_sdk( json_response( 200, { secrets => [] } ) );
    is( [ $sdk->secrets->list(%location) ], [], 'an empty folder is not an error' );
};

subtest 'without attach_to_env, %ENV is left alone' => sub {
    my ( $sdk, $ua ) = mock_sdk( json_response( 200, { secrets => [ secret( INFISICAL_TEST_UNTOUCHED => 'x' ) ] } ) );
    local %ENV = %ENV;
    $sdk->secrets->list(%location);
    ok( !exists $ENV{INFISICAL_TEST_UNTOUCHED}, 'not exported' );
};

done_testing;
