#!/usr/bin/env perl
# k209/k211: reuse_core picks the first wire-identical core candidate, so a
# {key,name,optional} object came out as Core::V1::ConfigMapKeySelector where
# upstream says SecretKeySelector, and a {name,value} item as HTTPHeader where
# upstream says Sysctl. A CRD schema carries no Go type names, so the choice
# is the provider overlay's: `core_prefer` (AutoGen option) names, per shape
# and optionally per field, which of the compatible candidates wins.
# Self-contained inline schema, no network, no spec/crd/ cache.
use strict;
use warnings;
use Test::More;

use IO::K8s::AutoGen;
use IO::K8s::Resource;

my $reg = \%IO::K8s::Resource::_attr_registry;
my $ns  = 0;

my $selector = sub {
    return { type => 'object', required => ['key'], properties => {
        key => { type => 'string' }, name => { type => 'string' }, optional => { type => 'boolean' },
    } };
};

sub thing_schema {
    return {
        type => 'object',
        'x-kubernetes-group-version-kind' =>
            [ { group => 'k209.example.com', version => 'v1', kind => 'Thing' } ],
        properties => {
            apiVersion => { type => 'string' }, kind => { type => 'string' }, metadata => { type => 'object' },
            spec => { type => 'object', properties => {
                bearerTokenSecret => $selector->(),
                configMap         => $selector->(),
                headers           => { type => 'object', additionalProperties => { type => 'array', items => $selector->() } },
                sysctls => { type => 'array', items => { type => 'object', required => [qw(name value)], properties => {
                    name => { type => 'string' }, value => { type => 'string' },
                } } },
                tags => { type => 'array', items => { type => 'object', required => [qw(name value)], properties => {
                    name => { type => 'string' }, value => { type => 'string' },
                } } },
            } },
        },
    };
}

sub spec_of {
    my (%opts) = @_;
    my $root = IO::K8s::AutoGen::get_or_generate(
        'k209.example.com.v1.Thing', thing_schema(), {}, 'IO::K8s::_AUTOGEN_k209_' . ++$ns,
        api_version => 'k209.example.com/v1', kind => 'Thing',
        resource_plural => 'things', is_namespaced => 1, %opts,
    );
    return $reg->{ $reg->{$root}{spec}{class} };
}

my $CORE = 'IO::K8s::Api::Core::V1::';

subtest 'without core_prefer the first wire-identical candidate still wins' => sub {
    my $spec = spec_of();
    is($spec->{bearerTokenSecret}{class}, "${CORE}ConfigMapKeySelector", 'selector shape: alphabetical first');
    is($spec->{tags}{class}, "${CORE}HTTPHeader", '{name,value}: preferred first');
};

my @prefer = (
    { keys => [qw(key name optional)], field => 'configMap', class => "${CORE}ConfigMapKeySelector" },
    { keys => [qw(key name optional)], class => "${CORE}SecretKeySelector" },
    { keys => [qw(name value)], field => 'sysctls', class => "${CORE}Sysctl" },
);

subtest 'core_prefer decides among compatible candidates, by shape and field' => sub {
    my $spec = spec_of(core_prefer => \@prefer);
    is($spec->{bearerTokenSecret}{class}, "${CORE}SecretKeySelector", 'shape rule picks SecretKeySelector');
    is($spec->{configMap}{class}, "${CORE}ConfigMapKeySelector", 'a field rule ahead of it keeps ConfigMapKeySelector');
    is($spec->{headers}{class}, "${CORE}SecretKeySelector", 'a map of lists is covered by the same rule');
    is($spec->{sysctls}{class}, "${CORE}Sysctl", 'field rule picks Sysctl for sysctls items');
    is($spec->{tags}{class}, "${CORE}HTTPHeader", 'the same shape under another field is untouched');
};

subtest 'core_prefer never forces an incompatible class' => sub {
    my $spec = spec_of(core_prefer => [ { keys => [qw(name value)], field => 'tags',
        class => "${CORE}SecretKeySelector" } ]);
    is($spec->{tags}{class}, "${CORE}HTTPHeader", 'a class outside the compatible candidates is ignored');
};

# --- the shipped provider classes ------------------------------------------
# The class a field names is user-visible (ref, isa, POD), and the wire form
# must not move: each case builds from literal data and reads TO_JSON back.

sub field_class {
    my ($class, $field) = @_;
    require_ok($class);
    my $c = $reg->{$class}{$field}{class};
    return $c;
}

subtest 'Traefik references are Traefik\'s own types, not SecretReference' => sub {
    my $T = 'IO::K8s::Traefik::V1alpha1::';
    my %want = (
        Route        => { middlewares => 'MiddlewareRef' },
        Service      => { middlewares => 'MiddlewareRef' },
        LoadBalancerSpec => { middlewares => 'MiddlewareRef' },
        Mirroring    => { middlewares => 'MiddlewareRef' },
        MirrorService => { middlewares => 'MiddlewareRef' },
        Chain        => { middlewares => 'MiddlewareRef' },
        TLS          => { options => 'TLSOptionRef', store => 'TLSStoreRef' },
        IngressRouteSpec => { parentRefs => 'IngressRouteRef' },
        RouteTCP     => { middlewares => 'ObjectReference' },
        TLSTCP       => { options => 'ObjectReference', store => 'ObjectReference' },
    );
    for my $class (sort keys %want) {
        for my $field (sort keys %{ $want{$class} }) {
            is(field_class("$T$class", $field), "$T$want{$class}{$field}", "$class.$field");
        }
    }
    my $route = "${T}Route"->new(match => 'Host(`a`)', middlewares => [ { name => 'm', namespace => 'ns' } ]);
    isa_ok($route->middlewares->[0], "${T}MiddlewareRef");
    is_deeply($route->TO_JSON->{middlewares}, [ { name => 'm', namespace => 'ns' } ], 'wire form unchanged');
};

subtest 'CertManager solver pod: SeccompProfile, Sysctl and its own Resources' => sub {
    my $C = 'IO::K8s::CertManager::V1::';
    is(field_class("${C}ACMEChallengeSolverHTTP01IngressPodSecurityContext", 'seccompProfile'),
        "${CORE}SeccompProfile", 'seccompProfile');
    is(field_class("${C}ACMEChallengeSolverHTTP01IngressPodSecurityContext", 'sysctls'),
        "${CORE}Sysctl", 'sysctls');
    is(field_class("${C}ACMEChallengeSolverHTTP01IngressPodSpec", 'resources'),
        "${C}ACMEChallengeSolverHTTP01IngressPodResources", 'resources');
    my $spec = "${C}ACMEChallengeSolverHTTP01IngressPodSpec"->new(
        resources       => { limits => { cpu => '1' }, requests => { memory => '64Mi' } },
        securityContext => {
            seccompProfile => { type => 'Localhost', localhostProfile => 'p.json' },
            sysctls        => [ { name => 'net.core.somaxconn', value => '1024' } ],
        },
    );
    isa_ok($spec->securityContext->seccompProfile, "${CORE}SeccompProfile");
    isa_ok($spec->securityContext->sysctls->[0], "${CORE}Sysctl");
    is_deeply($spec->TO_JSON, {
        resources       => { limits => { cpu => '1' }, requests => { memory => '64Mi' } },
        securityContext => {
            seccompProfile => { type => 'Localhost', localhostProfile => 'p.json' },
            sysctls        => [ { name => 'net.core.somaxconn', value => '1024' } ],
        },
    }, 'wire form unchanged');
};

done_testing;
