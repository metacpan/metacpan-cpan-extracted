#!/usr/bin/env perl
# k211: PrometheusOperator credential fields (basic auth, sigv4, OAuth2,
# bearer tokens, receiver secrets, ...) are corev1.SecretKeySelector upstream.
# They came out as Core::V1::ConfigMapKeySelector because both classes are
# {key,name,optional} and the shape match took the alphabetical first. Only
# SecretOrConfigMap.configMap is a ConfigMapKeySelector. The class name is
# user-visible (ref, isa); the wire form must not move.
use strict;
use warnings;
use Test::More;
use File::Find;

use IO::K8s::Resource;

my $reg = \%IO::K8s::Resource::_attr_registry;
my $CM  = 'IO::K8s::Api::Core::V1::ConfigMapKeySelector';
my $SEC = 'IO::K8s::Api::Core::V1::SecretKeySelector';

my @classes;
find({ no_chdir => 1, wanted => sub {
    return unless /\.pm$/;
    (my $c = $File::Find::name) =~ s{^.*?lib/}{};
    $c =~ s{/}{::}g; $c =~ s{\.pm$}{};
    push @classes, $c;
} }, 'lib/IO/K8s/PrometheusOperator');
ok(@classes > 100, 'found the PrometheusOperator classes') or BAIL_OUT('no classes');
require_ok($_) for sort @classes;

# every field that holds a key selector, by class
my (%secret, %configmap);
for my $class (sort @classes) {
    for my $f (sort keys %{ $reg->{$class} // {} }) {
        my $c = $reg->{$class}{$f}{class} // next;
        next unless $c eq $CM || $c eq $SEC;
        ($c eq $SEC ? \%secret : \%configmap)->{"$class.$f"} = 1;
    }
}

is_deeply([ sort keys %configmap ], [
    'IO::K8s::PrometheusOperator::V1::SecretOrConfigMap.configMap',
    'IO::K8s::PrometheusOperator::V1alpha1::SecretOrConfigMap.configMap',
], 'configMap of SecretOrConfigMap is the only ConfigMapKeySelector field');

cmp_ok(scalar(keys %secret), '>=', 49, 'the ~49 credential fields are SecretKeySelector');
for my $field (qw(
    V1::BasicAuth.password V1::BasicAuth.username V1::Sigv4.accessKey V1::Sigv4.secretKey
    V1::OAuth2.clientSecret V1::Authorization.credentials V1::SecretOrConfigMap.secret
    V1::ThanosSpec.objectStorageConfig V1::PrometheusSpec.additionalScrapeConfigs
    V1alpha1::ConsulSDConfig.tokenRef V1::Endpoint.bearerTokenSecret
)) {
    ok($secret{"IO::K8s::PrometheusOperator::$field"}, "$field is a SecretKeySelector");
}

subtest 'round trip keeps the wire form' => sub {
    my $ba = IO::K8s::PrometheusOperator::V1::BasicAuth->new(
        username => { name => 's', key => 'u' }, password => { name => 's', key => 'p', optional => \1 },
    );
    isa_ok($ba->password, $SEC);
    my $json = $ba->TO_JSON;
    is_deeply($json->{username}, { name => 's', key => 'u' }, 'TO_JSON username');
    is_deeply([ @{ $json->{password} }{qw(name key)} ], [qw(s p)], 'TO_JSON password');
    ok($json->{password}{optional}, 'TO_JSON keeps optional');
    my $soc = IO::K8s::PrometheusOperator::V1::SecretOrConfigMap->new(configMap => { name => 'c', key => 'k' });
    isa_ok($soc->configMap, $CM);
};

done_testing;
