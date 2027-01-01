#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;
use JSON::MaybeXS;

use WWW::OpenBao;

# Offline, stubbed _http: what the croak messages may carry.
package Test::OpenBao::HTTPStub;

sub new { my ($class, $response) = @_; return bless { response => $response }, $class }
sub request { $_[0]->{response} }

package main;

sub error_of {
  my ($response, $code, %args) = @_;
  my $bao = WWW::OpenBao->new(
    endpoint => 'http://bao.example:8200',
    token    => 'the-token',
    _http    => Test::OpenBao::HTTPStub->new($response),
    %args,
  );
  eval { $code->($bao) };
  return $@;
}

my $read = sub { $_[0]->read_secret('app/db') };

#### a non-JSON 2xx body is described, never quoted
{
  my $err = error_of({
    status  => 200,
    success => 1,
    headers => { 'content-type' => 'text/plain' },
    content => 'password=hunter2',
  }, $read);
  like $err, qr{^OpenBao GET v1/secret/data/app/db: 200 response is not JSON \(Content-Type text/plain, 16 bytes\)},
    'status, content type and length';
  unlike $err, qr/hunter2/, 'no body content';
}

#### an error body that echoes what was sent is redacted
sub echo {
  my (@echo) = @_;
  return {
    status  => 400,
    success => 0,
    content => encode_json({ errors => [ "bad request", @echo ] }),
  };
}

my %case = (
  token     => [ [ 'the-token' ], $read ],
  jwt       => [ [ 'the-jwt' ], sub { $_[0]->login_k8s(role => 'r', jwt => 'the-jwt') } ],
  secret_id => [ [ 'the-secret-id' ],
    sub { $_[0]->login_approle(role_id => 'r', secret_id => 'the-secret-id') } ],
  unseal    => [ [ 'the-unseal-key' ], sub { $_[0]->unseal('the-unseal-key') } ],
  password  => [ [ 'pa"ss<w>&rd' ],
    sub { $_[0]->configure_database('pg', password => 'pa"ss<w>&rd') } ],
  url_password => [ [ 'url-pass' ], sub {
    $_[0]->configure_database('pg', connection_url => 'postgresql://u:url-pass@db/x');
  } ],
  kv_values => [ [ 'hunter2', "gr\x{fc}n-wert", 'deep-value' ], sub {
    $_[0]->write_secret('app/db',
      { pass => 'hunter2', other => "gr\x{fc}n-wert", list => [ { x => 'deep-value' } ] });
  } ],
);

for my $name (sort keys %case) {
  my ($secrets, $code) = @{ $case{$name} };
  my $err = error_of(echo(@$secrets), $code);
  like $err, qr/: 400 .*bad request.*\[redacted\]/s, "$name: status and server text stay";
  for my $secret (@$secrets) {
    my $wire = substr encode_json([$secret]), 2, -2;
    ok index($err, $wire) < 0, "$name: the sent value is not in the message";
  }
}

#### Go writes <, > and & as \u escapes
{
  my $err = error_of({
    status => 400, success => 0,
    content => '{"errors":["pa\u003cs\u0026s\u003e"]}',
  }, sub { $_[0]->configure_database('pg', password => 'pa<s&s>') });
  like $err, qr/\["\[redacted\]"\]/, 'HTML-escaped echo is redacted';
}

#### an empty token leaves the message alone
{
  my $err = error_of(echo('plain'), $read, token => '');
  like $err, qr/"plain"/, 'nothing to redact';
}

#### redirect targets
{
  my %target = (
    'https://u:p%40@active.example:8200/v1/x?token=1' => 'https://active.example:8200',
    '//other.example/v1/x'                            => 'http://other.example',
    '/v1/x'                                           => 'http://bao.example:8200',
    'HTTP://[::1]:8200'                               => 'http://[::1]:8200',
    'http://the-token.example/'                       => 'http://[redacted].example',
  );
  for my $location (sort keys %target) {
    my $err = error_of({
      status => 307, success => 0, content => '',
      headers => { location => $location },
    }, $read);
    like $err, qr/: 307 redirect to \Q$target{$location}\E not followed/, "origin of $location";
  }
  my $err = error_of({ status => 300, success => 0, content => '', headers => {} }, $read);
  like $err, qr/: 300 redirect to an unnamed target not followed/, 'no Location header';
}

#### the client is built to follow no redirect
{
  my $bao = WWW::OpenBao->new(endpoint => 'http://bao.example:8200');
  is $bao->_http->max_redirect, 0, 'max_redirect is 0';
}

#### nested values of a write are secrets too, harmless fields stay readable
sub redacted_only {
  my ($name, $code, $secrets, $kept) = @_;
  my $err = error_of(echo(@$secrets, @$kept), $code);
  for my $secret (@$secrets) {
    ok index($err, qq{"$secret"}) < 0, "$name: '$secret' is redacted";
  }
  for my $value (@$kept) {
    ok index($err, qq{"$value"}) >= 0, "$name: '$value' stays";
  }
}

redacted_only('nested config',
  sub { $_[0]->enable_auth('x', 'oidc', description => 'team login',
    config => { oidc_client_secret => 'nested-secret', providers => [ { apikey => 'listed-secret' } ],
      password => 'pw', default_lease_ttl => '3600s' }) },
  [ 'nested-secret', 'listed-secret', 'pw' ],
  [ 'team login', 'oidc', '3600s' ]);

redacted_only('database config',
  sub { $_[0]->configure_database('pg', plugin_name => 'pg-plugin', allowed_roles => ['app-role'],
    username => 'root-user', tls_key => 'PEM-material') },
  [ 'PEM-material' ],
  [ 'pg-plugin', 'app-role', 'root-user' ]);

redacted_only('role options',
  sub { $_[0]->ensure_approle_role('r', token_policies => ['app-policy'], token_ttl => '1200s') },
  [], [ 'app-policy', '1200s' ]);

redacted_only('KV data has no harmless keys',
  sub { $_[0]->write_secret('app/db', { username => 'kv-user', type => 'kv-type',
    nested => { description => 'kv-desc' } }) },
  [ 'kv-user', 'kv-type', 'kv-desc' ], []);

#### the password inside a connection_url, alone
my %url = (
  'URL'               => [ 'postgresql://u:url-pw@db:5432/x',          'url-pw' ],
  'URL encoded'       => [ 'postgresql://u:p%40ss%21@db/x',            'p%40ss%21', 'p@ss!' ],
  'URL with @'        => [ 'mongodb://u:a@b@db/x',                     'a@b' ],
  'MySQL DSN'         => [ 'root:my@pw/x@tcp(db:3306)/app',            'my@pw/x' ],
  'MySQL unix'        => [ 'root:sock-pw@unix(/run/m.sock)/app',       'sock-pw' ],
  'MySQL bare'        => [ 'root:bare-pw@/app',                        'bare-pw' ],
  'key=value'         => [ 'host=db user=u password=kv-pw sslmode=x',  'kv-pw' ],
  'key=value quoted'  => [ q{host=db password='two words' user=u},     'two words' ],
  'semicolons'        => [ 'server=db;user id=u;Password=ado-pw;x=1',  'ado-pw' ],
  'query'             => [ 'sqlserver://db?user=u&password=q%26pw&x=1', 'q%26pw', 'q&pw' ],
);
for my $name (sort keys %url) {
  my ($url, @passwords) = @{ $url{$name} };
  redacted_only("connection_url $name",
    sub { $_[0]->configure_database('db', connection_url => $url) },
    \@passwords, []);
}
redacted_only('connection_url template',
  sub { $_[0]->configure_database('db', connection_url => 'postgresql://{{username}}:{{password}}@db/x') },
  [], [ '{{password}}' ]);

#### valid JSON that is no object is an error without content
for my $content ('["hunter2"]', '"hunter2"', '12345', 'null', '0', 'true') {
  my $err = error_of({ status => 200, success => 1, content => $content }, $read);
  like $err, qr{^OpenBao GET v1/secret/data/app/db: 200 response is not a JSON object at },
    "$content is no object";
}

done_testing;
