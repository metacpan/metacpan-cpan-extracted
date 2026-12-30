#!/usr/bin/env perl
# external-secrets v2.15.0 added fields (Password.prefix/suffix, GithubAccessToken
# appIDRef/installIDRef, Conjur azure/gcp/iam, Barbican application credentials)
# and stopped requiring GithubAccessToken appID/installID, Barbican
# auth.username/password and KeeperSecurity folderID. Literals are quoted from
# the v2.15.0 deploy/crds/bundle.yaml; no network is needed.
use strict;
use warnings;
use Test::More;

use IO::K8s;
use IO::K8s::ExternalSecrets;

my $k8s = IO::K8s->new(with => ['IO::K8s::ExternalSecrets']);

sub required_of {
    my ($class) = @_;
    eval "require $class" or die $@;
    my $reg = $IO::K8s::Resource::_attr_registry{$class};
    return [ sort grep { $reg->{$_}{required} } keys %$reg ];
}

sub roundtrip {
    my ($obj) = @_;
    return $k8s->inflate($k8s->object_to_json($obj));
}

subtest 'required follows v2.15.0' => sub {
    is_deeply(required_of('IO::K8s::ExternalSecrets::V1alpha1::GithubAccessTokenSpec'), ['auth'],
        'GithubAccessToken spec requires only auth');
    is_deeply(required_of('IO::K8s::ExternalSecrets::V1::BarbicanAuth'), [],
        'Barbican auth.username/password are optional');
    is_deeply(required_of('IO::K8s::ExternalSecrets::V1::KeeperSecurityProvider'), ['authRef'],
        'KeeperSecurity folderID is optional');
};

subtest 'GithubAccessToken with appIDRef/installIDRef' => sub {
    my $o = $k8s->new_object('GithubAccessToken',
        metadata => { name => 'gh', namespace => 'default' },
        spec => {
            appIDRef     => { name => 'gh-app', key => 'appid' },
            installIDRef => { name => 'gh-app', key => 'installid' },
            auth         => { privateKey => { secretRef => { name => 'gh-key', key => 'pem' } } },
        });
    my $re = roundtrip($o);
    is($re->spec->appIDRef->key, 'appid', 'appIDRef survives');
    is($re->spec->installIDRef->name, 'gh-app', 'installIDRef survives');
    ok(!defined $re->spec->appID, 'appID stays unset');
};

subtest 'Password prefix/suffix, also in ClusterGenerator' => sub {
    my $o = $k8s->new_object('Password',
        metadata => { name => 'pw' }, spec => { length => 16, prefix => 'pre-', suffix => '-suf' });
    my $re = roundtrip($o);
    is($re->spec->prefix, 'pre-', 'prefix survives');
    is($re->spec->suffix, '-suf', 'suffix survives');

    my $cg = $k8s->new_object('ClusterGenerator', metadata => { name => 'cg' },
        spec => { kind => 'Password', generator => { passwordSpec => { prefix => 'x-' } } });
    is(roundtrip($cg)->spec->generator->passwordSpec->prefix, 'x-', 'ClusterGenerator passwordSpec.prefix survives');
};

subtest 'Conjur azure/gcp/iam auth' => sub {
    my $o = $k8s->new_object('SecretStore', metadata => { name => 's', namespace => 'default' },
        spec => { provider => { conjur => { url => 'https://c', auth => {
            azure => { account => 'a', serviceID => 's', hostId => 'h', clientId => 'cid' },
        } } } });
    is(roundtrip($o)->spec->provider->conjur->auth->azure->clientId, 'cid', 'azure survives');

    $o = $k8s->new_object('SecretStore', metadata => { name => 's', namespace => 'default' },
        spec => { provider => { conjur => { url => 'https://c', auth => {
            gcp => { account => 'a', hostId => 'h', secretRef => { jwt => { name => 'j', key => 'k' } } },
            iam => { account => 'a', serviceID => 's', hostId => 'h', insecure => \1,
                     secretRef => { accessKeyIDSecretRef => { name => 'n', key => 'ak' },
                                    secretAccessKeySecretRef => { name => 'n', key => 'sk' } } },
        } } } });
    my $auth = roundtrip($o)->spec->provider->conjur->auth;
    is($auth->gcp->secretRef->jwt->key, 'k', 'gcp survives');
    is($auth->iam->secretRef->secretAccessKeySecretRef->key, 'sk', 'iam survives');
    like($k8s->object_to_json($o), qr/"insecure":true/, 'iam.insecure serializes as boolean');
};

subtest 'Barbican application credentials' => sub {
    my $o = $k8s->new_object('SecretStore', metadata => { name => 's', namespace => 'default' },
        spec => { provider => { barbican => { authURL => 'https://k', auth => {
            authType => 'applicationCredential',
            applicationCredentialID     => { secretRef => { name => 'n', key => 'id' } },
            applicationCredentialSecret => { secretRef => { name => 'n', key => 'secret' } },
        } } } });
    my $auth = roundtrip($o)->spec->provider->barbican->auth;
    is($auth->authType, 'applicationCredential', 'authType survives');
    is($auth->applicationCredentialID->secretRef->key, 'id', 'applicationCredentialID survives');
    is($auth->applicationCredentialSecret->secretRef->key, 'secret', 'applicationCredentialSecret survives');
    ok(!defined $auth->username, 'username is optional');
};

done_testing;
