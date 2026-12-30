#!/usr/bin/env perl
# DeviceTaintRuleSpec.taint in resource.k8s.io/v1beta2 is a v1beta2.DeviceTaint
# upstream, not a v1.DeviceTaint: the class stays inside its API version.
use strict;
use warnings;
use Test::More;
use IO::K8s;
use IO::K8s::Api::Resource::V1beta2::DeviceTaintRuleSpec;
use IO::K8s::Api::Resource::V1beta2::DeviceTaintRule;

my $taint_class = 'IO::K8s::Api::Resource::V1beta2::DeviceTaint';
my $reg = $IO::K8s::Resource::_attr_registry{'IO::K8s::Api::Resource::V1beta2::DeviceTaintRuleSpec'};

is $reg->{taint}{class}, $taint_class, 'registry: taint is a V1beta2::DeviceTaint';

my $spec = IO::K8s::Api::Resource::V1beta2::DeviceTaintRuleSpec->new(
  taint => { key => 'example.com/broken', effect => 'NoSchedule' },
);
isa_ok $spec->taint, $taint_class, 'a hash taint becomes a V1beta2::DeviceTaint';
is_deeply $spec->TO_JSON,
  { taint => { key => 'example.com/broken', effect => 'NoSchedule' } },
  'TO_JSON round trip';

my $k8s = IO::K8s->new;
my $rule = $k8s->inflate({
  apiVersion => 'resource.k8s.io/v1beta2',
  kind       => 'DeviceTaintRule',
  metadata   => { name => 'broken-gpu' },
  spec       => { taint => { key => 'k', effect => 'NoExecute' } },
});
isa_ok $rule, 'IO::K8s::Api::Resource::V1beta2::DeviceTaintRule';
isa_ok $rule->spec->taint, $taint_class, 'inflated taint';

done_testing;
