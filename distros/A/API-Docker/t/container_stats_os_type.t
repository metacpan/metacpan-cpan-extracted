#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;
use lib 't/lib';
use Test::API::Docker::Mock;
use API::Docker::Type::ContainerStatsResponse;

plan skip_all => 'route assertions are fixture-only' if is_live();

# karr k117: ContainerStatsResponse.os_type, a v1.55 field grafted onto the
# v1.51 model by maint/spec-overlay.yaml. container_stats.json is a real
# capture, taken 2026-12-17 against Docker Engine 29.8.0 (API 1.56,
# linux/amd64) from a disposable container started from the locally cached
# alpine:3 (`sleep 120`), read through
# GET /containers/{id}/stats?stream=false&one-shot=true, then stopped and
# removed by its id. What a Windows engine answers for os_type, and what
# Podman 5.8.4 answers, was not measured.

subtest 'os_type is a typed field of a stats sample' => sub {
  my $docker = test_docker(
    'GET /containers/mock123/stats' => load_fixture('container_stats'),
  );
  my $raw = $docker->containers->stats('mock123');
  is(ref $raw, 'HASH', 'stats still returns the raw sample');
  is($raw->{os_type}, 'linux', 'the engine sent os_type');

  my $s = API::Docker::Type::ContainerStatsResponse->from_data($raw);
  is($s->os_type, 'linux', 'os_type');
  ok(!exists $s->unknown_fields->{os_type}, 'os_type is no longer an unknown field');
  is($s->TO_JSON->{os_type}, 'linux', 'serialises back under its wire name');
};

subtest 'an absent os_type stays unset' => sub {
  my %without = %{ load_fixture('container_stats') };
  delete $without{os_type};
  my $s = API::Docker::Type::ContainerStatsResponse->from_data(\%without);
  ok(!defined $s->os_type, 'os_type undef');
  ok(!exists $s->TO_JSON->{os_type}, 'no os_type key written');
};

done_testing;
