#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;
use JSON::MaybeXS;
use lib 't/lib';
use Test::API::Docker::Mock;
use API::Docker::Type::Task;
use API::Docker::Type::Service;
use API::Docker::Type::TaskSpec::Resources;

plan skip_all => 'fixture-only: the captures come from a swarm service' if is_live();

# karr k117: TaskSpec.Resources.MemorySwappiness and .SwapBytes, v1.55 fields
# grafted onto the inline TaskSpec::Resources class of the v1.51 model by
# maint/spec-overlay.yaml. tasks_list.json and service_inspect.json are real
# captures, taken 2026-12-18 against Docker Engine 29.8.0 (API 1.56) on a
# single-node swarm, from a service created out of the locally cached
# debian:trixie with --limit-memory 64m --reserve-memory 32m
# --memory-swap 128m --memory-swappiness 10: GET /tasks (one running task;
# /v1.56/tasks and /v1.51/tasks answered byte-identical bodies) and
# GET /services/{id}. The service was removed and the swarm left afterwards.
# Only the whitespace was changed, by re-indenting the JSON. Podman 5.8.4 has
# no swarm and was not measured.

my $JSON = JSON::MaybeXS->new(canonical => 1, convert_blessed => 1);

subtest 'a task carries both fields typed' => sub {
  my $tasks = load_fixture('tasks_list');
  is(scalar @$tasks, 1, 'one task');
  is_deeply($tasks->[0]{Spec}{Resources},
    { Limits => { MemoryBytes => 67108864 }, Reservations => { MemoryBytes => 33554432 },
      SwapBytes => 134217728, MemorySwappiness => 10 },
    'the engine sent both, as siblings of Limits and Reservations');

  my $task = API::Docker::Type::Task->from_data($tasks->[0]);
  my $r = $task->spec->resources;
  isa_ok($r, 'API::Docker::Type::TaskSpec::Resources');
  is($r->memory_swappiness, 10, 'memory_swappiness');
  is($r->swap_bytes, 134217728, 'swap_bytes');
  is($r->limits->memory_bytes, 67108864, 'limits still typed beside them');
  ok(!exists $r->unknown_fields->{$_}, "$_ is no longer an unknown field")
    for qw( MemorySwappiness SwapBytes );

  my $out = $JSON->decode($JSON->encode($task))->{Spec}{Resources};
  is($out->{MemorySwappiness}, 10, 'MemorySwappiness serialises back under its wire name');
  is($out->{SwapBytes}, 134217728, 'SwapBytes serialises back under its wire name');
  like($JSON->encode($r), qr/"SwapBytes":134217728\b/, 'SwapBytes goes out as a JSON number');
};

subtest 'a service carries them in its task template' => sub {
  my $svc = API::Docker::Type::Service->from_data(load_fixture('service_inspect'));
  my $r = $svc->spec->task_template->resources;
  is($r->memory_swappiness, 10, 'memory_swappiness');
  is($r->swap_bytes, 134217728, 'swap_bytes');
};

subtest 'absent fields stay unset' => sub {
  my $task = load_fixture('tasks_list')->[0];
  delete @{ $task->{Spec}{Resources} }{qw( MemorySwappiness SwapBytes )};
  my $r = API::Docker::Type::Task->from_data($task)->spec->resources;
  ok(!defined $r->memory_swappiness, 'memory_swappiness undef');
  ok(!defined $r->swap_bytes, 'swap_bytes undef');
  my $out = $r->TO_JSON;
  ok(!exists $out->{$_}, "no $_ key written") for qw( MemorySwappiness SwapBytes );
};

subtest 'a caller can set -1, the unset/unlimited value the spec names' => sub {
  my $r = API::Docker::Type::TaskSpec::Resources->new(
    memory_swappiness => -1,
    swap_bytes        => -1,
  );
  is_deeply($r->TO_JSON, { MemorySwappiness => -1, SwapBytes => -1 }, 'both written as -1');
};

done_testing;
