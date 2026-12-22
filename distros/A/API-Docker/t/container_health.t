#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;
use lib 't/lib';
use Test::API::Docker::Mock;

plan skip_all => 'route assertions are fixture-only' if is_live();

# karr k117: ContainerSummary.Health, a v1.55 field grafted onto the v1.51
# model by maint/spec-overlay.yaml. containers_list_health.json is a real
# capture, taken 2026-12-17 against Docker Engine 29.8.0 (API 1.56, linux/amd64)
# from a disposable container (alpine:3 already cached locally, running
# `sleep 120` with a one-second `true` healthcheck), read through
# GET /containers/json?all=1 filtered to that one container once the daemon
# reported it healthy, and removed again by its id. Podman 5.8.4 has no
# comparable data and was not used.

subtest 'Health is a typed field of the container list' => sub {
  my $docker = test_docker(
    'GET /containers/json' => load_fixture('containers_list_health'),
  );
  my $containers = $docker->containers->list(all => 1);
  is(scalar @$containers, 1, 'one container');
  my $c = $containers->[0];
  isa_ok($c, 'API::Docker::Type::ContainerSummary');

  my $health = $c->health;
  isa_ok($health, 'API::Docker::Type::ContainerSummary::Health');
  is($health->status, 'healthy', 'status');
  is($health->failing_streak, 0, 'failing_streak');

  ok(!exists $c->unknown_fields->{Health}, 'Health is no longer an unknown field');
  is_deeply($c->TO_JSON->{Health}, { Status => 'healthy', FailingStreak => 0 },
    'Health serialises back under its wire names');
};

# containers_list.json (Docker 29.7.2, API 1.55 -- see t/containers.t) is a
# container with no healthcheck at all, and the engine still answers Health
# for it, with Status "none": that is what the swagger describes.
subtest 'a container with no healthcheck reports none' => sub {
  my $docker = test_docker(
    'GET /containers/json' => load_fixture('containers_list'),
  );
  my $c = $docker->containers->list(all => 1)->[0];
  isa_ok($c->health, 'API::Docker::Type::ContainerSummary::Health');
  is($c->health->status, 'none', 'status');
  is($c->health->failing_streak, 0, 'failing_streak');
  ok(!exists $c->unknown_fields->{Health}, 'Health is not an unknown field');
};

done_testing;
