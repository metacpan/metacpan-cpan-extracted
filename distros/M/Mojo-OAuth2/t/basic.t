#! perl

use 5.020;
use warnings;
use experimental qw/signatures postderef lexical_subs/;

use Test::More;

use Crypt::Digest::SHA256 'sha256';
use Crypt::PK::RSA;
use Crypt::JWT 'encode_jwt';
use Mojo::Parameters;
use MIME::Base64 'encode_base64url';

use Mojo::OIDC::Metadata;

use Mojolicious::Lite;

my $issuer = 'https://example.com';
my $client_id = 'me';
my $redirect_uri = 'http://localhost/callback';
my $code = 'ABCD';
my $kid = 1234;
my $token_endpoint = '/token';

my $private = Crypt::PK::RSA->new;
$private->generate_key(256, 65537);
my $public = $private->export_key_jwk('public', 1);
$public->{kid} = $kid;

app->log->level('info');
get '/.well-known/openid-configuration' => sub ($c) {
	$c->render(json => {
		issuer                 => $issuer,
		authorization_endpoint => '/auth',
		token_endpoint         => $token_endpoint,
		jwks_uri               => '/.well-known/keys',
	});
};
get '/.well-known/keys' => sub ($c) {
	$c->render(json => { keys => [ $public ] });
};

my $ua = Mojo::UserAgent->new;
$ua->server->app(app);

my $metadata = Mojo::OIDC::Metadata->new_from_discovery($issuer,
	ua             => $ua,
	well_known_url => '/.well-known/openid-configuration',
);

my $client = $metadata->create_client(client_id => $client_id, ua => $ua);
my ($url, $ticket) = $client->create_authorization_request(
	redirect_uri => $redirect_uri,
	scope        => 'email',
);
my $saved = Mojo::Parameters->new($ticket);
is_deeply $saved->names, [qw/code_verifier issuer nonce redirect_uri state/], 'Ticket keys are as expected';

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
	iss   => $issuer,
);
my $authorization = $client->accept_authorization_response($response, $ticket);
ok $authorization->is_success, 'Authorization was successful';

my %expected_response = (
	grant_type    => 'authorization_code',
	code          => $code,
	code_verifier => $saved->param('code_verifier'),
	redirect_uri  => $redirect_uri,
);
is_deeply $authorization->payload, \%expected_response, 'token payload is as expected';

my $error_response = Mojo::Parameters->new(
	state             => $saved->param('state'),
	error             => 'invalid_request',
	error_description => 'The request is missing a required parameter',
	iss               => $issuer,
);
my $error = $client->accept_authorization_response($error_response, $ticket);
ok !$error->is_success, 'Error response is not successful';
is $error->error, 'invalid_request', 'Error code is as expected';

post $token_endpoint => sub ($c) {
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
	$c->render(json => {
		access_token => 'ABCDEF',
		id_token     => $id_token,
		expires_in   => 60,
		token_type   => 'Bearer',
	});
};

my $tokens = $authorization->get_tokens;
ok $tokens->validate_id_token($ticket), 'ID token is valid';

done_testing;
