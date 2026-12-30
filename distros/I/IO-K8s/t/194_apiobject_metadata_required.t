#!/usr/bin/env perl
# `use IO::K8s::APIObject metadata_required => 1` makes metadata required for
# a Kind whose upstream schema lists it as required (core/v1 Event,
# StorageVersion, ResourcePoolStatusRequest): the registry records it, a hash
# still coerces to ObjectMeta, serialization is unchanged, and building or
# inflating without metadata fails.
use strict;
use warnings;
use Test::More;
use IO::K8s;
use JSON::MaybeXS ();
use IO::K8s::Api::Core::V1::Event;
use IO::K8s::Api::Apiserverinternal::V1alpha1::StorageVersion;
use IO::K8s::Api::Resource::V1alpha3::ResourcePoolStatusRequest;

my $OBJMETA = 'IO::K8s::Apimachinery::Pkg::Apis::Meta::V1::ObjectMeta';

{
  package TestMetaRequired::Kind;
  use IO::K8s::APIObject
    api_version     => 'test.example.com/v1',
    resource_plural => 'metarequireds',
    metadata_required => 1;
  with 'IO::K8s::Role::Namespaced';
  k8s size => Int;
}

{
  package TestMetaOptional::Kind;
  use IO::K8s::APIObject
    api_version     => 'test.example.com/v1',
    resource_plural => 'metaoptionals';
  with 'IO::K8s::Role::Namespaced';
  k8s size => Int;
}

subtest 'registry' => sub {
  my $reg = \%IO::K8s::Resource::_attr_registry;
  ok $reg->{'TestMetaRequired::Kind'}{metadata}{required}, 'required is recorded';
  is $reg->{'TestMetaRequired::Kind'}{metadata}{class}, $OBJMETA, 'with the ObjectMeta class';
  ok !$reg->{'TestMetaOptional::Kind'}{metadata}{required}, 'without the parameter metadata stays optional';
};

subtest 'a class with metadata_required' => sub {
  my $o = TestMetaRequired::Kind->new(metadata => { name => 'x', namespace => 'ns' }, size => 3);
  isa_ok $o->metadata, $OBJMETA, 'a hash coerces to ObjectMeta';
  is $o->metadata->name, 'x', 'and keeps its values';
  is_deeply $o->TO_JSON,
    { apiVersion => 'test.example.com/v1', kind => 'Kind',
      metadata => { name => 'x', namespace => 'ns' }, size => 3 },
    'TO_JSON';
  my $again = TestMetaRequired::Kind->new(%{ $o->TO_JSON });
  is_deeply $again->TO_JSON, $o->TO_JSON, 'TO_JSON round trip through the constructor';

  my $obj = eval { TestMetaRequired::Kind->new(size => 1) };
  ok !$obj, 'construction without metadata fails';
  like $@, qr/Missing required arguments?:[^\n]*\bmetadata\b/, 'naming metadata';
  ok !eval { TestMetaRequired::Kind->new(metadata => undef, size => 1) }, 'metadata => undef fails';

  my $opt = TestMetaOptional::Kind->new(size => 1);
  ok $opt, 'the same class without the parameter builds without metadata';
};

subtest 'Kinds that carry the parameter' => sub {
  my @cases = (
    [ 'StorageVersion', 'IO::K8s::Api::Apiserverinternal::V1alpha1::StorageVersion', {} ],
    [ 'ResourcePoolStatusRequest', 'IO::K8s::Api::Resource::V1alpha3::ResourcePoolStatusRequest',
      { spec => { driver => 'example.com/driver' } } ],
  );
  for my $c (@cases) {
    my ($name, $class, $args) = @$c;
    my $obj = eval { $class->new(%$args) };
    ok !$obj, "$name without metadata fails";
    like $@, qr/Missing required arguments?:[^\n]*\bmetadata\b/, "$name names metadata";
    $obj = eval { $class->new(%$args, metadata => { name => 'n' }) };
    ok $obj, "$name with metadata builds" or diag $@;
    isa_ok $obj->metadata, $OBJMETA, "$name metadata";
  }

  my $ok = eval {
    IO::K8s->new->inflate({
      apiVersion => 'internal.apiserver.k8s.io/v1alpha1', kind => 'StorageVersion' });
    1 };
  ok !$ok, 'inflate of a StorageVersion manifest without metadata fails';
};

subtest 'core/v1 Event with a hash metadata' => sub {
  my $ev = IO::K8s::Api::Core::V1::Event->new(
    metadata       => { name => 'ev1', namespace => 'default' },
    involvedObject => { kind => 'Pod', name => 'p' },
    reason         => 'Started',
  );
  isa_ok $ev->metadata, $OBJMETA, 'metadata';
  ok eval { $ev->add_label(app => 'web'); 1 }, 'add_label runs' or diag $@;
  is $ev->metadata->labels->{app}, 'web', 'and sets the label';
  my $json = $ev->to_json;
  like $json, qr/"app"\s*:\s*"web"/, 'to_json carries it';
  my $back = IO::K8s::Api::Core::V1::Event->new(%{ JSON::MaybeXS->new->decode($json) });
  is_deeply $back->TO_JSON, $ev->TO_JSON, 'to_json round trip';
};

done_testing;
