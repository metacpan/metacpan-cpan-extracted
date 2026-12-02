use strict;
use warnings;

use Test2::V0;

use Infisical::SDK;

my @required = qw(INFISICAL_PROJECT_ID INFISICAL_UNIVERSAL_AUTH_CLIENT_ID INFISICAL_UNIVERSAL_AUTH_CLIENT_SECRET);
skip_all 'set ' . join( ', ', @required ) . ' (and optionally INFISICAL_SITE_URL) to run against a live instance'
    if grep { !$ENV{$_} } @required;

# The identity needs admin access to a project with "dev" and "staging"
# environments. Everything is created under a fresh folder per run.
my $project_id = $ENV{INFISICAL_PROJECT_ID};
my $root       = sprintf 'perl-sdk-%d-%d', time, $$;

my $infisical = Infisical::SDK->new( $ENV{INFISICAL_SITE_URL} ? ( site_url => $ENV{INFISICAL_SITE_URL} ) : () )
    ->auth->universal_auth->login;

ok( $infisical->auth->access_token, 'logged in with Universal Auth' );

# Folders and imports are outside the SDK's scope, so the test sets them up through the transport directly.
my $http = $infisical->_http;

END {
    return unless $http;
    for my $environment (qw(dev staging)) {
        eval {
            $http->_request(
                DELETE => "/api/v2/folders/$root",
                json   => { projectId => $project_id, environment => $environment, path => '/', forceDelete => \1 },
            );
            1;
        } or diag "cleanup of /$root in $environment failed: $@";
    }
}
$http->post( '/api/v2/folders',
    json => { projectId => $project_id, environment => 'dev', path => '/', name => $root } );
$http->post( '/api/v2/folders',
    json => { projectId => $project_id, environment => 'dev', path => "/$root", name => 'nested' } );
$http->post( '/api/v2/folders',
    json => { projectId => $project_id, environment => 'staging', path => '/', name => $root } );
$http->post( '/api/v2/folders',
    json => { projectId => $project_id, environment => 'staging', path => "/$root", name => 'source' } );
$http->post(
    '/api/v2/secret-imports',
    json => {
        projectId   => $project_id,
        environment => 'dev',
        path        => "/$root",
        import      => { environment => 'staging', path => "/$root/source" },
    },
);

my %dev     = ( project_id => $project_id, environment => 'dev',     secret_path => "/$root" );
my %nested  = ( project_id => $project_id, environment => 'dev',     secret_path => "/$root/nested" );
my %staging = ( project_id => $project_id, environment => 'staging', secret_path => "/$root/source" );

subtest create => sub {
    my $secret = $infisical->secrets->create(
        %dev,
        secret_name     => 'DATABASE_URL',
        secret_value    => 'postgres://app@db/app',
        secret_comment  => 'created by the Perl SDK live test',
        secret_metadata => [ { key => 'owner', value => 'perl-sdk' } ],
    );
    isa_ok( $secret, 'Infisical::SDK::Secret' );
    is( $secret->secret_key,  'DATABASE_URL', 'key' );
    is( $secret->version,     1,              'first version' );
    is( $secret->secret_path, "/$root",       'path from the call, which the response does not include' );
    is( $secret->project_id,  $project_id,    'project' );

    $infisical->secrets->create( %dev,     secret_name => 'SHARED',      secret_value => 'top' );
    $infisical->secrets->create( %nested,  secret_name => 'SHARED',      secret_value => 'nested' );
    $infisical->secrets->create( %nested,  secret_name => 'NESTED_ONLY', secret_value => 'deep' );
    $infisical->secrets->create( %staging, secret_name => 'IMPORTED',    secret_value => 'from-staging' );
    $infisical->secrets->create( %staging, secret_name => 'SHARED',      secret_value => 'staging-loses' );

    my $err = dies { $infisical->secrets->create( %dev, secret_name => 'DATABASE_URL', secret_value => 'again' ) };
    isa_ok( $err, 'Infisical::SDK::Error::Request' );
    is( $err->status_code, 400, 'duplicate create is a 400' );
    diag "duplicate create error: $err";
};

subtest get => sub {
    my $secret = $infisical->secrets->get( %dev, secret_name => 'DATABASE_URL' );
    is( $secret->secret_value,    'postgres://app@db/app',                                        'value' );
    is( $secret->secret_comment,  'created by the Perl SDK live test',                            'comment' );
    is( $secret->secret_path,     "/$root",                                                       'path' );
    is( $secret->project_id,      $project_id,                                                    'project' );
    is( $secret->secret_metadata, [ { key => 'owner', value => 'perl-sdk', is_encrypted => 0 } ], 'metadata' );

    is( $infisical->secrets->get( %dev, secret_name => 'IMPORTED' )->secret_value,
        'from-staging', 'resolved through the import' );

    my $hidden = $infisical->secrets->get( %dev, secret_name => 'DATABASE_URL', view_secret_value => 0 );
    ok( $hidden->secret_value_hidden, 'value hidden on request' );

    my $err = dies { $infisical->secrets->get( %dev, secret_name => 'DOES_NOT_EXIST' ) };
    is( $err->status_code, 404, 'missing secret is a 404' );
};

subtest update => sub {
    my $secret = $infisical->secrets->update(
        %dev,
        secret_name  => 'DATABASE_URL',
        secret_value => 'postgres://app@replica/app'
    );
    is( $secret->version,     2,        'new version' );
    is( $secret->secret_path, "/$root", 'path from the call' );
    is( $infisical->secrets->get( %dev, secret_name => 'DATABASE_URL' )->secret_value,
        'postgres://app@replica/app', 'value changed' );
    is( $infisical->secrets->get( %dev, secret_name => 'DATABASE_URL', version => 1 )->secret_value,
        'postgres://app@db/app', 'old version still readable' );

    $infisical->secrets->update( %nested, secret_name => 'NESTED_ONLY', new_secret_name => 'NESTED_RENAMED' );
    is( $infisical->secrets->get( %nested, secret_name => 'NESTED_RENAMED' )->secret_value, 'deep', 'renamed' );
};

subtest list => sub {
    my %flat = map { $_->secret_key => $_ } $infisical->secrets->list(%dev);
    is( [ sort keys %flat ],          [qw(DATABASE_URL IMPORTED SHARED)], 'folder secrets plus imports' );
    is( $flat{SHARED}->secret_value,  'top',                              'local secret beats the import' );
    is( $flat{IMPORTED}->environment, 'staging',       'imported secret keeps its source environment' );
    is( $flat{IMPORTED}->secret_path, "/$root/source", 'and its source folder' );
    is( $flat{IMPORTED}->project_id,  $project_id,     'and the project' );

    my @recursive = $infisical->secrets->list( %dev, recursive => 1 );
    my %by_key    = map { $_->secret_key => $_ } @recursive;
    is( scalar @recursive,     scalar keys %by_key, 'no duplicate keys in a recursive listing' );
    is( [ sort keys %by_key ], [qw(DATABASE_URL IMPORTED NESTED_RENAMED SHARED)], 'subfolder secrets included' );
    is( $by_key{SHARED}->secret_value, 'top', 'top-level value wins over the nested one' );

    my @raw = @{
        $http->get(
            '/api/v4/secrets',
            query => {
                projectId      => $project_id,
                environment    => 'dev',
                secretPath     => "/$root",
                recursive      => 'true',
                includeImports => 'false'
            }
        )->{secrets}
    };
    is( scalar( grep { $_->{secretKey} eq 'SHARED' } @raw ), 2, 'the API itself returns the duplicate' );
};

subtest attach_to_env => sub {
    local %ENV = %ENV;
    $infisical->secrets->list( %dev, recursive => 1, attach_to_env => 1 );
    is( $ENV{DATABASE_URL},   'postgres://app@replica/app', 'DATABASE_URL exported' );
    is( $ENV{SHARED},         'top',                        'deduplicated value exported' );
    is( $ENV{NESTED_RENAMED}, 'deep',                       'nested secret exported' );
    is( $ENV{IMPORTED},       'from-staging',               'imported secret exported' );
};

subtest delete => sub {
    my $deleted = $infisical->secrets->delete( %nested, secret_name => 'NESTED_RENAMED' );
    is( $deleted->secret_key,   'NESTED_RENAMED', 'returns the deleted secret' );
    is( $deleted->secret_value, 'deep',           'with its value' );
    is( $deleted->secret_path,  "/$root/nested",  'and its folder' );

    my $err = dies { $infisical->secrets->get( %nested, secret_name => 'NESTED_RENAMED' ) };
    is( $err->status_code, 404, 'the secret is gone' );

    $err = dies { $infisical->secrets->delete( %nested, secret_name => 'NESTED_RENAMED' ) };
    isa_ok( $err, 'Infisical::SDK::Error::Request' );
    is( $err->status_code, 404, 'deleting it again is a 404' );

    $err = dies { $infisical->secrets->delete( %dev, secret_name => 'IMPORTED' ) };
    is( $err->status_code, 404, 'a secret that the folder only imports is not deleted' );
    is( $infisical->secrets->get( %staging, secret_name => 'IMPORTED' )->secret_value,
        'from-staging', 'the import source still has it' );
};

done_testing;
