#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;
use lib 't/lib';
use Test::API::Docker::Mock;
use API::Docker::Type::SystemInfo;

plan skip_all => 'route assertions are fixture-only' if is_live();

# karr k117: SystemInfo.NRI, a v1.55 field grafted onto the v1.51 model by
# maint/spec-overlay.yaml. system_info_nri.json is a real capture, taken
# 2026-12-19 against Docker Engine 29.8.0 (API 1.56, linux/amd64) with NRI
# enabled in daemon.json ("nri-opts": {"enable": true}, no socket, no
# plugins), read through GET /v1.56/info. The one edit is "Name" (the
# daemon's hostname), redacted to "docker-host" as in system_info.json;
# every other value is verbatim. The engine sends NRI only to a request
# under /v1.53 or later: /v1.41, /v1.51 and /v1.52 answer without the key.
# Podman 5.8.4 (API 1.44) answers without NRI under every version asked.

subtest 'NRI is a typed field of system info' => sub {
  my $docker = test_docker(
    'GET /info' => load_fixture('system_info_nri'),
  );
  my $raw = $docker->system->info;
  is(ref $raw, 'HASH', 'info still returns the raw response');
  ok(exists $raw->{NRI}, 'the engine sent NRI');

  my $info = API::Docker::Type::SystemInfo->from_data($raw);
  can_ok($info, 'nri');
  my $nri = $info->nri;
  isa_ok($nri, 'API::Docker::Type::NRIInfo');
  is_deeply($nri->info, [
    [ 'plugin-path',        '/usr/libexec/docker/nri-plugins' ],
    [ 'plugin-config-path', '/etc/docker/nri/conf.d' ],
  ], 'info is a list of label/value pairs');

  ok(!exists $info->unknown_fields->{NRI}, 'NRI is no longer an unknown field');
  is_deeply($info->rejected_fields, {}, 'nothing rejected');
  is_deeply($info->TO_JSON->{NRI}, $raw->{NRI},
    'serialises back under its wire name, unchanged');
};

subtest 'an absent NRI stays unset' => sub {
  my %without = %{ load_fixture('system_info_nri') };
  delete $without{NRI};
  my $info = API::Docker::Type::SystemInfo->from_data(\%without);
  ok(!defined $info->nri, 'nri undef');
  ok(!exists $info->TO_JSON->{NRI}, 'no NRI key written');
};

done_testing;
