#!/usr/bin/env perl
# k212: the Prometheus Operator CRDs ThanosRuler (monitoring.coreos.com/v1),
# AlertmanagerConfig and PrometheusAgent (monitoring.coreos.com/v1alpha1) are
# part of the provider: all 10 upstream CRD files are listed in crd_sources,
# the three Kinds are in the resource_map, build from nested hashes, round
# trip through TO_JSON, and type their credential fields as
# Core::V1::SecretKeySelector.
use strict;
use warnings;
use Test::More;
use File::Find;

use IO::K8s;
use IO::K8s::PrometheusOperator;
use IO::K8s::Resource;

my $reg = \%IO::K8s::Resource::_attr_registry;
my $SEC = 'IO::K8s::Api::Core::V1::SecretKeySelector';
my $P   = 'IO::K8s::PrometheusOperator';

subtest 'provider lists all ten upstream CRDs' => sub {
    my $src = IO::K8s::PrometheusOperator->crd_sources;
    is_deeply([ sort @{ $src->{files} } ], [ map { "monitoring.coreos.com_$_.yaml" } qw(
        alertmanagerconfigs alertmanagers podmonitors probes prometheusagents
        prometheuses prometheusrules scrapeconfigs servicemonitors thanosrulers
    ) ], 'crd_sources names the 10 upstream manifests');

    my $map = IO::K8s::PrometheusOperator->new->resource_map;
    is(scalar keys %$map, 10, 'resource_map has 10 entries');
    is($map->{ThanosRuler},       'PrometheusOperator::V1::ThanosRuler',              'ThanosRuler');
    is($map->{AlertmanagerConfig}, 'PrometheusOperator::V1alpha1::AlertmanagerConfig', 'AlertmanagerConfig');
    is($map->{PrometheusAgent},    'PrometheusOperator::V1alpha1::PrometheusAgent',    'PrometheusAgent');
};

my %kind = (
    ThanosRuler        => [ 'monitoring.coreos.com/v1',       'V1',       'thanosrulers' ],
    AlertmanagerConfig => [ 'monitoring.coreos.com/v1alpha1', 'V1alpha1', 'alertmanagerconfigs' ],
    PrometheusAgent    => [ 'monitoring.coreos.com/v1alpha1', 'V1alpha1', 'prometheusagents' ],
);

subtest 'class metadata' => sub {
    for my $kind (sort keys %kind) {
        my ($av, $dir, $plural) = @{ $kind{$kind} };
        my $class = "$P\::$dir\::$kind";
        use_ok($class) or BAIL_OUT("cannot load $class");
        is($class->api_version, $av, "$kind api_version");
        is($class->kind, $kind, "$kind kind");
        is($class->resource_plural, $plural, "$kind resource_plural");
        ok($class->does('IO::K8s::Role::Namespaced'), "$kind is namespaced");
    }
};

my $k8s = IO::K8s->new(with => ['IO::K8s::PrometheusOperator']);

subtest 'ThanosRuler' => sub {
    my $obj = $k8s->new_object('ThanosRuler',
        metadata => { name => 'ruler', namespace => 'monitoring' },
        spec     => {
            replicas             => 2,
            image                => 'quay.io/thanos/thanos:v0.38.0',
            queryEndpoints       => ['dnssrv+_http._tcp.thanos-query.monitoring.svc'],
            ruleSelector         => { matchLabels => { role => 'alert-rules' } },
            objectStorageConfig  => { name => 'thanos-objstore', key => 'objstore.yaml' },
            alertmanagersConfig  => { name => 'am-config', key => 'alertmanagers.yaml' },
            remoteWrite          => [ {
                url       => 'https://mimir.example.com/api/v1/push',
                basicAuth => {
                    username => { name => 'rw', key => 'user' },
                    password => { name => 'rw', key => 'pass' },
                },
            } ],
        },
    );
    isa_ok($obj, "$P\::V1::ThanosRuler");
    isa_ok($obj->spec, "$P\::V1::ThanosRulerSpec");
    isa_ok($obj->spec->objectStorageConfig, $SEC, 'objectStorageConfig');
    isa_ok($obj->spec->alertmanagersConfig, $SEC, 'alertmanagersConfig');
    isa_ok($obj->spec->remoteWrite->[0]->basicAuth->password, $SEC, 'remoteWrite basicAuth password');

    my $json = $obj->TO_JSON;
    is($json->{apiVersion}, 'monitoring.coreos.com/v1', 'apiVersion on the wire');
    is($json->{kind}, 'ThanosRuler', 'kind on the wire');
    is($json->{spec}{replicas}, 2, 'replicas');
    is_deeply($json->{spec}{objectStorageConfig}, { name => 'thanos-objstore', key => 'objstore.yaml' },
        'objectStorageConfig on the wire');
    is_deeply($json->{spec}{remoteWrite}[0]{basicAuth}{password}, { name => 'rw', key => 'pass' },
        'remoteWrite password on the wire');

    my $again = $k8s->inflate($obj->to_json);
    isa_ok($again, "$P\::V1::ThanosRuler", 'inflate by kind');
    is_deeply($again->TO_JSON, $json, 'JSON round trip');
};

subtest 'AlertmanagerConfig' => sub {
    my $obj = $k8s->new_object('AlertmanagerConfig',
        metadata => { name => 'team-a', namespace => 'monitoring' },
        spec     => {
            route => {
                receiver => 'slack',
                groupBy  => ['alertname'],
                matchers => [ { name => 'severity', value => 'critical', matchType => '=' } ],
            },
            receivers => [ {
                name         => 'slack',
                slackConfigs => [ {
                    channel    => '#alerts',
                    apiURL     => { name => 'slack', key => 'url' },
                    httpConfig => {
                        basicAuth => {
                            username => { name => 'proxy', key => 'user' },
                            password => { name => 'proxy', key => 'pass' },
                        },
                        tlsConfig => { ca => { secret => { name => 'ca', key => 'ca.crt' } } },
                    },
                    actions => [ { type => 'button', text => 'Runbook', url => 'https://runbook.example.com' } ],
                } ],
                webhookConfigs => [ { url => 'https://hook.example.com' } ],
            } ],
            inhibitRules => [ {
                sourceMatch => [ { name => 'severity', value => 'critical' } ],
                targetMatch => [ { name => 'severity', value => 'warning' } ],
                equal       => ['alertname'],
            } ],
            muteTimeIntervals => [ {
                name          => 'nights',
                timeIntervals => [ { times => [ { startTime => '22:00', endTime => '06:00' } ], weekdays => ['monday:friday'] } ],
            } ],
        },
    );
    isa_ok($obj, "$P\::V1alpha1::AlertmanagerConfig");
    my $slack = $obj->spec->receivers->[0]->slackConfigs->[0];
    isa_ok($slack, "$P\::V1alpha1::SlackConfig");
    isa_ok($slack->apiURL, $SEC, 'slack apiURL');
    isa_ok($slack->httpConfig->basicAuth->password, $SEC, 'httpConfig basicAuth password');

    my $json = $obj->TO_JSON;
    is($json->{apiVersion}, 'monitoring.coreos.com/v1alpha1', 'apiVersion on the wire');
    is($json->{spec}{receivers}[0]{slackConfigs}[0]{apiURL}{key}, 'url', 'apiURL on the wire');
    is($json->{spec}{route}{matchers}[0]{matchType}, '=', 'matcher type on the wire');
    is_deeply($json->{spec}{muteTimeIntervals}[0]{timeIntervals}[0]{times}[0],
        { startTime => '22:00', endTime => '06:00' }, 'time range on the wire');

    my $again = $k8s->inflate($obj->to_json);
    isa_ok($again, "$P\::V1alpha1::AlertmanagerConfig", 'inflate by kind');
    is_deeply($again->TO_JSON, $json, 'JSON round trip');
};

subtest 'PrometheusAgent' => sub {
    my $obj = $k8s->new_object('PrometheusAgent',
        metadata => { name => 'agent', namespace => 'monitoring' },
        spec     => {
            mode               => 'DaemonSet',
            serviceAccountName => 'prometheus-agent',
            serviceMonitorSelector => {},
            remoteWrite => [ {
                url    => 'https://mimir.example.com/api/v1/push',
                sigv4  => {
                    region    => 'eu-central-1',
                    accessKey => { name => 'aws', key => 'access' },
                    secretKey => { name => 'aws', key => 'secret' },
                },
                oauth2 => {
                    clientId     => { secret => { name => 'oauth', key => 'id' } },
                    clientSecret => { name => 'oauth', key => 'secret' },
                    tokenUrl     => 'https://idp.example.com/token',
                },
            } ],
        },
    );
    isa_ok($obj, "$P\::V1alpha1::PrometheusAgent");
    isa_ok($obj->spec, "$P\::V1alpha1::PrometheusAgentSpec");
    my $rw = $obj->spec->remoteWrite->[0];
    isa_ok($rw->sigv4->accessKey, $SEC, 'sigv4 accessKey');
    isa_ok($rw->oauth2->clientSecret, $SEC, 'oauth2 clientSecret');

    my $json = $obj->TO_JSON;
    is($json->{apiVersion}, 'monitoring.coreos.com/v1alpha1', 'apiVersion on the wire');
    is($json->{spec}{mode}, 'DaemonSet', 'mode');
    is_deeply($json->{spec}{remoteWrite}[0]{sigv4}{secretKey}, { name => 'aws', key => 'secret' },
        'sigv4 secretKey on the wire');

    my $again = $k8s->inflate($obj->to_json);
    isa_ok($again, "$P\::V1alpha1::PrometheusAgent", 'inflate by kind');
    is_deeply($again->TO_JSON, $json, 'JSON round trip');

    eval { $k8s->new_object('PrometheusAgent', metadata => { name => 'x' }, spec => { mode => 'Deployment' }) };
    like($@, qr/mode|enum|Deployment/i, 'mode enum is checked');
};

subtest 'no credential field of the new classes is a ConfigMapKeySelector' => sub {
    my $CM = 'IO::K8s::Api::Core::V1::ConfigMapKeySelector';
    my @classes;
    find({ no_chdir => 1, wanted => sub {
        return unless /\.pm$/;
        (my $c = $File::Find::name) =~ s{^.*?lib/}{};
        $c =~ s{/}{::}g; $c =~ s{\.pm$}{};
        push @classes, $c;
    } }, 'lib/IO/K8s/PrometheusOperator');
    require_ok($_) for sort @classes;
    my @cm;
    for my $class (sort @classes) {
        for my $f (sort keys %{ $reg->{$class} }) {
            push @cm, "$class.$f" if ($reg->{$class}{$f}{class} // '') eq $CM;
        }
    }
    is_deeply(\@cm, [
        "$P\::V1::SecretOrConfigMap.configMap",
        "$P\::V1alpha1::SecretOrConfigMap.configMap",
    ], 'configMap of SecretOrConfigMap stays the only ConfigMapKeySelector field');
};

subtest 'the CRD of AlertmanagerConfig comes out of to_crd' => sub {
    # upstream's month pattern carries an inline (?i) group, which is no
    # ECMA262: the class keeps it as the plain string upstream wrote
    my $crd = eval { "$P\::V1alpha1::AlertmanagerConfig"->to_crd->TO_JSON };
    is($@, '', 'to_crd does not croak');
    my $months = $crd->{spec}{versions}[0]{schema}{openAPIV3Schema}{properties}{spec}{properties}
        {muteTimeIntervals}{items}{properties}{timeIntervals}{items}{properties}{months}{items}{pattern};
    like($months, qr/^\^\(\(\?i\)january\|/, 'months pattern is upstream\'s text');
};

done_testing;
