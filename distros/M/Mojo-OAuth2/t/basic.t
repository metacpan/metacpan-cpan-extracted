#! perl

use 5.020;
use warnings;

use Test::More;

use Crypt::Digest::SHA256 'sha256';
use Crypt::PK::RSA;
use Crypt::JWT 'encode_jwt';
use Mojo::Parameters;
use MIME::Base64 'encode_base64url';

use Mojo::OIDC::Metadata;

my $issuer = 'https://example.com';
my $client_id = 'me';
my $redirect_uri = 'http://localhost/callback';
my $code = 'ABCD';
my $kid = 1234;

my $private = Crypt::PK::RSA->new;
$private->generate_key(256, 65537);
my $public = $private->export_key_jwk('public', 1);
$public->{kid} = $kid;

my %config = (
	issuer                 => $issuer,
	authorization_endpoint => "$issuer/auth",
	jwks_uri               => "$issuer/.well-known/keys",
);
my $metadata = Mojo::OIDC::Metadata->new(\%config, jwks => { keys => [ $public ] });

my $client = $metadata->create_client(client_id => $client_id);
my ($url, $ticket) = $client->create_authorization_request(
	redirect_uri => $redirect_uri,
	scope        => 'email',
);
my $saved = Mojo::Parameters->new($ticket);

my %expected_params = (
	response_type         => 'code',
	client_id             => $client_id,
	state                 => $saved->param('state'),
	nonce                 => $saved->param('nonce'),
	code_challenge        => encode_base64url(sha256($saved->param('code_verifier'))),
	code_challenge_method => 'S256',
	redirect_uri          => $redirect_uri,
	scope                 => 'openid email',
);
is_deeply $url->query->to_hash, \%expected_params, 'Got expected query elements';

my $response = Mojo::Parameters->new(
	state => $saved->param('state'),
	code  => $code,
	iss   => 'https://example.com',
);
my $authorization = $client->accept_authorization_response($response, $ticket);
ok $authorization->is_success, 'Authorization was successful';

my %expected_response = (
	grant_type    => 'authorization_code',
	code          => $code,
	code_verifier => $saved->param('code_verifier'),
	redirect_uri  => $redirect_uri,
);
is_deeply $authorization->payload, \%expected_response;

my $error_response = Mojo::Parameters->new(
	state             => $saved->param('state'),
	error             => 'invalid_request',
	error_description => 'The request is missing a required parameter',
	iss               => 'https://example.com',
);
my $error = $client->accept_authorization_response($error_response, $ticket);
ok !$error->is_success;
is $error->error, 'invalid_request';

my %payload = (
	iss   => $issuer,
	sub   => 'you',
	aud   => $client_id,
	nonce => $saved->param('nonce'),
);
my $id_token = encode_jwt(
	payload       => \%payload,
	alg           => 'RS256',
	key           => $private,
	auto_iat      => 1,
	relative_exp  => 600,
	extra_headers => { kid => $kid },
);

$client->validate_id_token($id_token, $ticket);

done_testing;
