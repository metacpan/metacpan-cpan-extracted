#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;
use lib 't/lib';
use Test::API::Docker::Mock;

plan skip_all => 'route assertions are fixture-only' if is_live();

# karr k117: ContainerInspectResponse.Storage, a v1.55 field grafted onto the
# v1.51 model by maint/spec-overlay.yaml. container_inspect_storage.json is a
# real capture, taken 2026-12-17 against Docker Engine 29.8.0 (API 1.56,
# linux/amd64) from a disposable container created from the locally cached
# alpine:3 (never started), read through GET /containers/{id}/json and
# removed again by its id. Podman 5.8.4 was not used.

subtest 'Storage is a typed field of container inspect' => sub {
  my $docker = test_docker(
    'GET /containers/mock123/json' => load_fixture('container_inspect_storage'),
  );
  my $c = $docker->containers->inspect('mock123');
  isa_ok($c, 'API::Docker::Type::ContainerInspectResponse');

  my $storage = $c->storage;
  isa_ok($storage, 'API::Docker::Type::Storage');
  isa_ok($storage->root_fs, 'API::Docker::Type::RootFSStorage');
  isa_ok($storage->root_fs->snapshot, 'API::Docker::Type::RootFSStorageSnapshot');
  is($storage->root_fs->snapshot->name, 'overlayfs', 'snapshotter name');

  ok(!exists $c->unknown_fields->{Storage}, 'Storage is no longer an unknown field');
  is_deeply($c->TO_JSON->{Storage}, { RootFS => { Snapshot => { Name => 'overlayfs' } } },
    'Storage serialises back under its wire names');
};

# container_inspect.json (Docker 29.7.2, API 1.55, see t/containers.t) is the
# older capture and answers the same Storage; and an engine that does not
# know the field leaves it out, which the model reads as unset.
subtest 'the older capture agrees, and an absent Storage stays unset' => sub {
  my $data = load_fixture('container_inspect');
  my $docker = test_docker('GET /containers/mock123/json' => $data);
  is($docker->containers->inspect('mock123')->storage->root_fs->snapshot->name,
    'overlayfs', 'Docker 29.7.2 capture');

  my %without = %$data;
  delete $without{Storage};
  my $bare = test_docker('GET /containers/mock123/json' => \%without)
    ->containers->inspect('mock123');
  ok(!defined $bare->storage, 'storage undef');
  ok(!exists $bare->TO_JSON->{Storage}, 'no Storage key written');
};

done_testing;
