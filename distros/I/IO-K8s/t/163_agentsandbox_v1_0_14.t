#!/usr/bin/env perl
# agent-sandbox v1.0.14 adds spec.failedPodPolicy (Retain/Recreate, default
# Retain) to Sandbox and SandboxTemplate and spec.readinessGracePeriodSeconds
# (integer, minimum 30) to SandboxWarmPool. Literals from the v1.0.14 CRDs
# under k8s/crds; no network needed.
use strict;
use warnings;
use Test::More;
use Test::Exception;

use IO::K8s;
use IO::K8s::AgentSandbox;

my $k8s = IO::K8s->new(with => ['IO::K8s::AgentSandbox']);

for my $kind (qw(Sandbox SandboxTemplate)) {
    subtest "$kind failedPodPolicy" => sub {
        my $spec_class = "IO::K8s::AgentSandbox::V1beta1::${kind}Spec";
        eval "require $spec_class" or die $@;
        my $reg = $IO::K8s::Resource::_attr_registry{$spec_class}{failedPodPolicy}{options};
        is_deeply($reg->{enum}, [qw(Retain Recreate)], 'enum');
        is($reg->{default}, 'Retain', 'default');
        dies_ok { $spec_class->new(failedPodPolicy => 'Delete') } 'value outside the enum is rejected';
        lives_ok { $spec_class->new(failedPodPolicy => 'Recreate') } 'Recreate accepted';
    };
}

subtest 'Sandbox failedPodPolicy round-trips' => sub {
    my $sb = $k8s->new_object('Sandbox', metadata => { name => 's', namespace => 'default' },
        spec => { failedPodPolicy => 'Recreate', podTemplate => { spec => { containers => [ { name => 'c', image => 'i' } ] } } });
    is($k8s->inflate($k8s->object_to_json($sb))->spec->failedPodPolicy, 'Recreate', 'survives');
};

subtest 'SandboxWarmPool readinessGracePeriodSeconds' => sub {
    my $wp = $k8s->new_object('SandboxWarmPool', metadata => { name => 'w', namespace => 'default' },
        spec => { readinessGracePeriodSeconds => 45, sandboxTemplateRef => { name => 't' } });
    my $json = $k8s->object_to_json($wp);
    like($json, qr/"readinessGracePeriodSeconds":45(?!")/, 'serializes as a number');
    is($k8s->inflate($json)->spec->readinessGracePeriodSeconds, 45, 'survives');
    dies_ok { IO::K8s::AgentSandbox::V1beta1::SandboxWarmPoolSpec->new(readinessGracePeriodSeconds => 29) }
        'minimum 30';
};

done_testing;
