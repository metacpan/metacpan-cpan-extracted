#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;

use WWW::OpenBao;

my $bao = WWW::OpenBao->new(
  endpoint => 'http://vault:8200',
  token    => 'test-token',
);

ok  $bao,                                 'constructor';
is  $bao->endpoint, 'http://vault:8200',  'endpoint';
is  $bao->token,    'test-token',         'token';
is  $bao->kv_mount, 'secret',             'default kv_mount';

is $bao->_kv_path('foo/bar'),
   'v1/secret/data/foo/bar',              'kv data path';
is $bao->_kv_metadata_path('foo/bar'),
   'v1/secret/metadata/foo/bar',          'kv metadata path';
is $bao->_kv_delete_path('foo/bar'),
   'v1/secret/delete/foo/bar',            'kv soft-delete path';
is $bao->_kv_undelete_path('foo/bar'),
   'v1/secret/undelete/foo/bar',          'kv undelete path';
is $bao->_kv_destroy_path('foo/bar'),
   'v1/secret/destroy/foo/bar',           'kv destroy path';

$bao->token('new-token');
is $bao->token, 'new-token',              'token is writable (login flows)';

my $bao2 = WWW::OpenBao->new(
  endpoint => 'http://vault:8200',
  kv_mount => 'myapp',
);
is $bao2->_kv_path('a/b'),
   'v1/myapp/data/a/b',                   'custom kv_mount honoured';

# k11: segments are escaped, separators and unreserved characters are not
is $bao->_kv_path('a b/c?d#e%f'),
   'v1/secret/data/a%20b/c%3Fd%23e%25f',  'kv path escapes space ? # %';
is $bao->_kv_metadata_path("k\x{20ac}"),
   'v1/secret/metadata/k%E2%82%AC',          'kv path escapes characters as UTF-8';
is $bao->_kv_path('foo-bar_1.2~x/y'),
   'v1/secret/data/foo-bar_1.2~x/y',      'kv path keeps unreserved characters and /';

#### slashes are cleaned before sending, "." and ".." are refused
{
  package Test::OpenBao::PathStub;
  sub new { return bless { urls => [] }, shift }
  sub request {
    my ($self, $method, $url) = @_;
    push @{ $self->{urls} }, "$method $url";
    return { status => 200, success => 1,
      content => '{"data":{},"auth":{"client_token":"t"}}' };
  }
  package main;

  my $stub  = Test::OpenBao::PathStub->new;
  my $clean = WWW::OpenBao->new(
    endpoint           => 'http://vault:8200',
    _http              => $stub,
    kv_mount           => '/kv//team/',
    k8s_auth_mount     => '/k8s/',
    approle_auth_mount => 'app//role/',
    database_mount     => '//db/',
  );
  my $sent = sub {
    my ($code) = @_;
    @{ $stub->{urls} } = ();
    $code->($clean);
    my $line = $stub->{urls}[-1];
    $line =~ s{ http://vault:8200/v1/}{ };
    return $line;
  };

  my @case = (
    [ 'leading slash', sub { $_[0]->read_secret('/app') }, 'GET kv/team/data/app' ],
    [ 'repeated slashes', sub { $_[0]->read_secret('//a//b') }, 'GET kv/team/data/a/b' ],
    [ 'write', sub { $_[0]->write_secret('/a//b', {}) }, 'POST kv/team/data/a/b' ],
    [ 'exists', sub { $_[0]->secret_exists('/a//b/') }, 'GET kv/team/metadata/a/b' ],
    [ 'delete', sub { $_[0]->delete_secret('/a//b') }, 'DELETE kv/team/metadata/a/b' ],
    [ 'soft delete', sub { $_[0]->soft_delete_secret('/a', 1) }, 'POST kv/team/delete/a' ],
    [ 'undelete', sub { $_[0]->undelete_secret('/a', 1) }, 'POST kv/team/undelete/a' ],
    [ 'destroy', sub { $_[0]->destroy_secret('/a', 1) }, 'PUT kv/team/destroy/a' ],
    [ 'list keeps the trailing slash', sub { $_[0]->list_secrets('/a//b//') }, 'LIST kv/team/metadata/a/b/' ],
    [ 'list without one', sub { $_[0]->list_secrets('a') }, 'LIST kv/team/metadata/a' ],
    [ 'list of the root', sub { $_[0]->list_secrets('') }, 'LIST kv/team/metadata/' ],
    [ 'list of "/"', sub { $_[0]->list_secrets('/') }, 'LIST kv/team/metadata/' ],
    [ 'dots inside a name', sub { $_[0]->read_secret('.a/b..c/...') }, 'GET kv/team/data/.a/b..c/...' ],
    [ 'k8s mount', sub { $_[0]->login_k8s(role => 'r', jwt => 'j') }, 'POST auth/k8s/login' ],
    [ 'approle mount', sub { $_[0]->approle_role_id('r') }, 'GET auth/app/role/role/r/role-id' ],
    [ 'enable approle', sub { $_[0]->enable_approle }, 'POST sys/auth/app/role' ],
    [ 'database mount', sub { $_[0]->database_credentials('r') }, 'GET db/creds/r' ],
    [ 'enable engine', sub { $_[0]->enable_engine('/kv//x/', 'kv-v2') }, 'POST sys/mounts/kv/x' ],
  );
  for my $case (@case) {
    my ($name, $code, $expected) = @$case;
    is $sent->($code), $expected, $name;
  }

  my @refused = (
    [ 'read ..',    sub { $_[0]->read_secret('a/../b') } ],
    [ 'read .',     sub { $_[0]->read_secret('./a') } ],
    [ 'delete ..',  sub { $_[0]->delete_secret('a/..') } ],
    [ 'list ..',    sub { $_[0]->list_secrets('../') } ],
    [ 'mount ..',   sub { $_[0]->enable_engine('a/../b', 'kv-v2') } ],
  );
  for my $case (@refused) {
    my ($name, $code) = @$case;
    @{ $stub->{urls} } = ();
    eval { $code->($clean) };
    like $@, qr/^path segment "\." or "\.\." is not allowed/, "$name croaks";
    is scalar @{ $stub->{urls} }, 0, "$name sends nothing";
  }
}

#### no empty path and no trailing slash where one secret is meant
{
  my $stub = Test::OpenBao::PathStub->new;
  my $bao3 = WWW::OpenBao->new(endpoint => 'http://vault:8200', _http => $stub);
  my %call = (
    read_secret          => sub { $bao3->read_secret($_[0]) },
    read_secret_metadata => sub { $bao3->read_secret_metadata($_[0]) },
    write_secret         => sub { $bao3->write_secret($_[0], {}) },
    delete_secret        => sub { $bao3->delete_secret($_[0]) },
    soft_delete_secret   => sub { $bao3->soft_delete_secret($_[0]) },
    soft_delete_versions => sub { $bao3->soft_delete_secret($_[0], 1) },
    undelete_secret      => sub { $bao3->undelete_secret($_[0], 1) },
    destroy_secret       => sub { $bao3->destroy_secret($_[0], 1) },
  );
  for my $name (sort keys %call) {
    for my $path (undef, '', '/', 'app/', '/app//') {
      my $shown = defined $path ? "'$path'" : 'undef';
      @{ $stub->{urls} } = ();
      eval { $call{$name}->($path) };
      like $@, qr{^secret path must not be empty or end in "/"}, "$name($shown) croaks";
      is scalar @{ $stub->{urls} }, 0, "$name($shown) sends nothing";
    }
  }
}

done_testing;
