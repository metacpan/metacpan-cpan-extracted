#!/usr/bin/env perl
# k213: IO::K8s::PrometheusOperator tracks prometheus-operator v0.96.0. The new
# spec fields exist with their upstream types and constraints, the Hetzner and
# OpenStack enums no longer take the lower-case spellings, and the storage and
# volume types the CRDs embed are the core classes now.
use strict;
use warnings;
use Test::More;
use File::Find;

use IO::K8s;
use IO::K8s::Resource;
use IO::K8s::PrometheusOperator;

my $P   = 'IO::K8s::PrometheusOperator';
my $SEC = 'IO::K8s::Api::Core::V1::SecretKeySelector';
my $reg = \%IO::K8s::Resource::_attr_registry;

my @classes;
find({ no_chdir => 1, wanted => sub {
    return unless /\.pm$/;
    (my $c = $File::Find::name) =~ s{^.*?lib/}{};
    $c =~ s{/}{::}g; $c =~ s{\.pm$}{};
    push @classes, $c;
} }, 'lib/IO/K8s/PrometheusOperator');
require_ok($_) for sort @classes;

sub attr { my ($class, $f) = @_; return $reg->{"$P\::$class"}{$f} }

subtest 'pin' => sub {
    is(IO::K8s::PrometheusOperator->upstream_version, 'v0.96.0', 'upstream_version');
    like(IO::K8s::PrometheusOperator->crd_sources->{base}, qr{/v0\.96\.0/}, 'crd_sources follow the pin');
};

subtest 'extraScrapeMetrics on every Kind that scrapes' => sub {
    for my $class (qw(V1::PodMonitorSpec V1::ProbeSpec V1::PrometheusSpec V1::ServiceMonitorSpec
                      V1alpha1::PrometheusAgentSpec V1alpha1::ScrapeConfigSpec)) {
        ok(attr($class, 'extraScrapeMetrics'), "$class extraScrapeMetrics")
            and ok(attr($class, 'extraScrapeMetrics')->{is_bool}, "$class extraScrapeMetrics is a Bool");
    }
};

subtest 'Prometheus' => sub {
    ok(attr('V1::PrometheusSpec', 'retentionPercentage')->{is_quantity}, 'retentionPercentage is a Quantity');
    is(attr('V1::PrometheusSpec', 'ruleConfigMapsMinimumCount')->{options}{minimum}, 0,
        'ruleConfigMapsMinimumCount has minimum 0');
    my $spec = "$P\::V1::PrometheusSpec"->new(
        retentionPercentage => '80', ruleConfigMapsMinimumCount => 2, extraScrapeMetrics => \1,
    );
    my $json = $spec->TO_JSON;
    is($json->{retentionPercentage}, '80', 'retentionPercentage on the wire');
    is($json->{ruleConfigMapsMinimumCount}, 2, 'ruleConfigMapsMinimumCount on the wire');
    ok($json->{extraScrapeMetrics}, 'extraScrapeMetrics on the wire');
    eval { "$P\::V1::PrometheusSpec"->new(ruleConfigMapsMinimumCount => -1) };
    like($@, qr/ruleConfigMapsMinimumCount|minimum/i, 'a negative minimum count is refused');
};

subtest 'Alertmanager' => sub {
    my $spec = "$P\::V1::AlertmanagerSpec"->new(
        alertmanagerConfigFileSystemMode => 'DenyAll',
        clusterPeerName                  => 'peer-a',
        autoGomemlimit                   => { enabled => \1, ratio => '0.8', refreshInterval => '30s' },
        web                              => { corsOrigin => 'https://.*\.example\.com' },
    );
    isa_ok($spec->autoGomemlimit, "$P\::V1::AutoGomemlimitSpec");
    is($spec->web->corsOrigin, 'https://.*\.example\.com', 'web.corsOrigin');
    is($spec->TO_JSON->{autoGomemlimit}{ratio}, '0.8', 'ratio stays a string on the wire');
    eval { "$P\::V1::AlertmanagerSpec"->new(alertmanagerConfigFileSystemMode => 'AllowSome') };
    like($@, qr/alertmanagerConfigFileSystemMode|enum/i, 'the file system mode is an enum');

    my $tg = "$P\::V1::GlobalTelegramConfig"->new(
        botToken => { name => 'tg', key => 'token' }, botTokenFile => '/etc/tg/token',
    );
    isa_ok($tg->botToken, $SEC, 'telegram botToken');
    is($tg->TO_JSON->{botTokenFile}, '/etc/tg/token', 'botTokenFile');
};

subtest 'remote write' => sub {
    for my $dir (qw(V1 V1alpha1)) {
        my $rw = "$P\::$dir\::RemoteWriteSpec"->new(
            url      => 'https://mimir.example.com/push',
            mode     => 'StatelessST',
            googleIAM => { credentials => { name => 'gcp', key => 'sa.json' } },
            sigv4    => { region => 'eu-west-1', serviceName => 's3' },
            queueConfig => { capacity => 0, shardByLabels => [qw(__name__ job)] },
        );
        isa_ok($rw->googleIAM, "$P\::$dir\::GoogleIAM", "$dir googleIAM");
        isa_ok($rw->googleIAM->credentials, $SEC, "$dir googleIAM credentials");
        is($rw->sigv4->serviceName, 's3', "$dir sigv4 serviceName");
        is_deeply($rw->queueConfig->shardByLabels, [qw(__name__ job)], "$dir shardByLabels");
        is($rw->TO_JSON->{mode}, 'StatelessST', "$dir mode");
        eval { "$P\::$dir\::RemoteWriteSpec"->new(url => 'u', mode => 'Fast') };
        like($@, qr/mode|enum/i, "$dir mode is an enum");
        eval { "$P\::$dir\::QueueConfig"->new(capacity => -1) };
        like($@, qr/capacity|minimum/i, "$dir queue capacity has minimum 0");
    }
    my $am = "$P\::V1::AlertmanagerEndpoints"->new(name => 'am', namespace => 'm', port => 9093, sigv4 => { serviceName => 'aps' });
    is($am->sigv4->serviceName, 'aps', 'alerting.alertmanagers[].sigv4.serviceName');
};

subtest 'web tls clientAuthType is an enum' => sub {
    ok("$P\::V1::WebTLSConfig"->new(clientAuthType => 'RequireAndVerifyClientCert'), 'upstream value');
    eval { "$P\::V1::WebTLSConfig"->new(clientAuthType => 'Whatever') };
    like($@, qr/clientAuthType|enum/i, 'other values are refused');
};

subtest 'AlertmanagerConfig' => sub {
    my $route = "$P\::V1alpha1::Route"->new(receiver => 'r', labels => [ { key => 'team', value => 'a' } ]);
    isa_ok($route->labels->[0], "$P\::V1alpha1::KeyValue");
    is_deeply($route->TO_JSON->{labels}, [ { key => 'team', value => 'a' } ], 'route labels on the wire');
    ok("$P\::V1alpha1::SlackConfig"->new(postUpdatesToThread => \1)->TO_JSON->{postUpdatesToThread},
        'slack postUpdatesToThread');
    is("$P\::V1alpha1::RocketChatConfig"->new(messageText => 'm')->messageText, 'm', 'rocketchat messageText');
    is("$P\::V1alpha1::SNSConfig"->new(sigv4 => { serviceName => 'sns' })->sigv4->serviceName, 'sns',
        'sns sigv4 serviceName');
};

subtest 'ScrapeConfig enums take the upstream spellings only' => sub {
    ok("$P\::V1alpha1::HetznerSDConfig"->new(role => 'Hcloud'), 'Hcloud');
    eval { "$P\::V1alpha1::HetznerSDConfig"->new(role => 'hcloud') };
    like($@, qr/role|enum/i, 'hcloud is refused');
    ok("$P\::V1alpha1::OpenStackSDConfig"->new(role => 'Instance', region => 'r', availability => 'Internal'), 'Internal');
    eval { "$P\::V1alpha1::OpenStackSDConfig"->new(role => 'Instance', region => 'r', availability => 'internal') };
    like($@, qr/availability|enum/i, 'internal is refused');
};

subtest 'embedded core types are the core classes' => sub {
    my $spec = "$P\::V1::StorageSpec"->new(emptyDir => { medium => 'Memory', mode => 420 });
    isa_ok($spec->emptyDir, 'IO::K8s::Api::Core::V1::EmptyDirVolumeSource');
    is($spec->TO_JSON->{emptyDir}{mode}, 420, 'emptyDir mode on the wire');
    is(attr('V1::ThanosSpec', 'volumeMounts')->{class}, 'IO::K8s::Api::Core::V1::VolumeMount', 'volumeMounts');
    is(attr('V1::EmbeddedPersistentVolumeClaim', 'status')->{class},
        'IO::K8s::Api::Core::V1::PersistentVolumeClaimStatus', 'volumeClaimTemplate status');
};

done_testing;
