#!/usr/bin/env perl
# k219: required-ness is the upstream (v1.37.4) `required` list verbatim.
# Both directions: a field upstream leaves optional builds without it and
# serializes without it; a field upstream requires makes construction fail.
use strict;
use warnings;
use Test::More;
use IO::K8s;
use IO::K8s::Api::Apps::V1::DaemonSetCondition;
use IO::K8s::Api::Apps::V1::DeploymentCondition;
use IO::K8s::Api::Apps::V1::ReplicaSetCondition;
use IO::K8s::Api::Apps::V1::StatefulSetCondition;
use IO::K8s::Api::Apps::V1::ControllerRevision;
use IO::K8s::Api::Apps::V1::StatefulSetSpec;
use IO::K8s::Api::Rbac::V1::RoleRef;
use IO::K8s::Api::Scheduling::V1::PriorityClass;
use IO::K8s::Api::Policy::V1::PodDisruptionBudgetStatus;
use IO::K8s::Api::Resource::V1::ResourceClaim;
use IO::K8s::Api::Resource::V1::DeviceClass;
use IO::K8s::Api::Resource::V1beta1::ResourceClaimTemplate;
use IO::K8s::Api::Resource::V1beta2::ResourceClaimTemplateSpec;
use IO::K8s::Api::Batch::V1::CronJob;
use IO::K8s::Api::Autoscaling::V1::HorizontalPodAutoscaler;
use IO::K8s::Api::Autoscaling::V2::HorizontalPodAutoscaler;
use IO::K8s::Api::Admissionregistration::V1::ValidatingAdmissionPolicyBinding;
use IO::K8s::Api::Admissionregistration::V1::ValidatingAdmissionPolicyBindingSpec;
use IO::K8s::Api::Authentication::V1::TokenReviewSpec;
use IO::K8s::Api::Networking::V1::IPAddress;
use IO::K8s::Api::Core::V1::Event;
use IO::K8s::Apimachinery::Pkg::Apis::Meta::V1::WatchEvent;

my $meta = { name => 'x' };

subtest 'upstream optional: builds and serializes without the field' => sub {
    my @cases = (
        [ 'DaemonSetCondition without status and type',
          sub { IO::K8s::Api::Apps::V1::DaemonSetCondition->new } ],
        [ 'DeploymentCondition without status and type',
          sub { IO::K8s::Api::Apps::V1::DeploymentCondition->new } ],
        [ 'ReplicaSetCondition without status and type',
          sub { IO::K8s::Api::Apps::V1::ReplicaSetCondition->new } ],
        [ 'StatefulSetCondition without status and type',
          sub { IO::K8s::Api::Apps::V1::StatefulSetCondition->new } ],
        [ 'ControllerRevision without revision',
          sub { IO::K8s::Api::Apps::V1::ControllerRevision->new(metadata => $meta, data => { a => 1 }) } ],
        [ 'RoleRef without apiGroup',
          sub { IO::K8s::Api::Rbac::V1::RoleRef->new(kind => 'Role', name => 'r') } ],
        [ 'PriorityClass without value',
          sub { IO::K8s::Api::Scheduling::V1::PriorityClass->new(metadata => $meta) } ],
        [ 'PodDisruptionBudgetStatus without its counters',
          sub { IO::K8s::Api::Policy::V1::PodDisruptionBudgetStatus->new } ],
        [ 'ResourceClaim (resource.k8s.io/v1) without spec',
          sub { IO::K8s::Api::Resource::V1::ResourceClaim->new(metadata => $meta) } ],
        [ 'DeviceClass (resource.k8s.io/v1) without spec',
          sub { IO::K8s::Api::Resource::V1::DeviceClass->new(metadata => $meta) } ],
        [ 'ResourceClaimTemplate (v1beta1) without spec',
          sub { IO::K8s::Api::Resource::V1beta1::ResourceClaimTemplate->new(metadata => $meta) } ],
        [ 'ResourceClaimTemplateSpec (v1beta2) without spec',
          sub { IO::K8s::Api::Resource::V1beta2::ResourceClaimTemplateSpec->new } ],
    );
    for my $case (@cases) {
        my ($name, $build) = @$case;
        my $obj = eval { $build->() };
        ok($obj, "$name builds") or diag $@;
        ok(eval { $obj->TO_JSON; 1 }, "$name serializes") or diag $@;
    }
    my $rr = eval { IO::K8s::Api::Rbac::V1::RoleRef->new(kind => 'Role', name => 'r') };
    ok($rr && !exists $rr->TO_JSON->{apiGroup}, 'the absent field stays out of the JSON');
};

subtest 'upstream required: construction fails without the field' => sub {
    my @cases = (
        [ 'CronJob.spec',
          sub { IO::K8s::Api::Batch::V1::CronJob->new(metadata => $meta) }, 'spec' ],
        [ 'HorizontalPodAutoscaler.spec (autoscaling/v1)',
          sub { IO::K8s::Api::Autoscaling::V1::HorizontalPodAutoscaler->new(metadata => $meta) }, 'spec' ],
        [ 'HorizontalPodAutoscaler.spec (autoscaling/v2)',
          sub { IO::K8s::Api::Autoscaling::V2::HorizontalPodAutoscaler->new(metadata => $meta) }, 'spec' ],
        [ 'ValidatingAdmissionPolicyBinding.spec',
          sub { IO::K8s::Api::Admissionregistration::V1::ValidatingAdmissionPolicyBinding->new(metadata => $meta) }, 'spec' ],
        [ 'ValidatingAdmissionPolicyBindingSpec.policyName',
          sub { IO::K8s::Api::Admissionregistration::V1::ValidatingAdmissionPolicyBindingSpec->new(validationActions => ['Deny']) }, 'policyName' ],
        [ 'ValidatingAdmissionPolicyBindingSpec.validationActions',
          sub { IO::K8s::Api::Admissionregistration::V1::ValidatingAdmissionPolicyBindingSpec->new(policyName => 'p') }, 'validationActions' ],
        [ 'TokenReviewSpec.token',
          sub { IO::K8s::Api::Authentication::V1::TokenReviewSpec->new }, 'token' ],
        [ 'IPAddress.spec',
          sub { IO::K8s::Api::Networking::V1::IPAddress->new(metadata => $meta) }, 'spec' ],
        [ 'core/v1 Event.metadata',
          sub { IO::K8s::Api::Core::V1::Event->new(involvedObject => { kind => 'Pod' }) }, 'metadata' ],
        [ 'WatchEvent.object',
          sub { IO::K8s::Apimachinery::Pkg::Apis::Meta::V1::WatchEvent->new(type => 'ADDED') }, 'object' ],
    );
    for my $case (@cases) {
        my ($name, $build, $field) = @$case;
        my $obj = eval { $build->() };
        ok(!$obj, "$name is refused");
        like($@, qr/Missing required arguments?:[^\n]*\b\Q$field\E\b/, "$name is named in the error");
    }
};

subtest 'the registry records the same' => sub {
    my $reg = \%IO::K8s::Resource::_attr_registry;
    my @optional = (
        [ 'IO::K8s::Api::Apps::V1::DaemonSetCondition', 'status' ],
        [ 'IO::K8s::Api::Apps::V1::StatefulSetSpec',    'serviceName' ],
        [ 'IO::K8s::Api::Rbac::V1::RoleRef',            'apiGroup' ],
    );
    my @required = (
        [ 'IO::K8s::Api::Batch::V1::CronJob',           'spec' ],
        [ 'IO::K8s::Api::Core::V1::Event',              'metadata' ],
    );
    ok(!$reg->{$_->[0]}{$_->[1]}{required}, "$_->[0].$_->[1] is optional") for @optional;
    ok($reg->{$_->[0]}{$_->[1]}{required},  "$_->[0].$_->[1] is required") for @required;
};

done_testing;
