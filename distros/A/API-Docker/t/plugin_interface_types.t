#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;
use JSON::MaybeXS;
use lib 't/lib';
use Test::API::Docker::Mock;
use API::Docker::Type::Plugin;
use API::Docker::Type::PluginInterfaceType;

plan skip_all => 'fixture-only: the captures need a plugin installed' if is_live();

# karr k118: Plugin.Config.Interface.Types. The v1.51 swagger the model is
# generated from declares its items as PluginInterfaceType objects
# {Prefix, Capability, Version}; v1.55 declares them as strings. Typed as
# v1.51 says, `types` came back undef from every response and the strings sat
# in rejected_fields. maint/spec-overlay.yaml now takes v1.55's declaration
# over (`replace: true`).
#
# plugins_list.json and plugin_inspect.json are real captures, byte for byte
# as the daemon answered: taken 2026-12-18 against Docker Engine 29.8.0
# (API 1.56) with vieux/sshfs installed by
# `docker plugin install --disable --grant-all-permissions`, from
# GET /plugins and GET /plugins/vieux/sshfs:latest/json. GET /v1.41/plugins,
# /v1.51/plugins and /v1.56/plugins answered byte-identical bodies, so the
# strings are not a newer API version's wire format. The plugin was removed
# afterwards. Podman 5.8.4 answers GET /plugins with 404 "Path /plugins is
# not supported" and was not measured further.

my $JSON  = JSON::MaybeXS->new(canonical => 1, convert_blessed => 1);
my $TYPES = ['docker.volumedriver/1.0'];

sub interface_is {
  my ($plugin, $what) = @_;
  isa_ok($plugin, 'API::Docker::Type::Plugin', $what);
  my $i = $plugin->config->interface;
  is_deeply($i->types, $TYPES, "$what: types holds the strings the daemon sent");
  is_deeply($i->rejected_fields, {}, "$what: nothing rejected");
  ok(!exists $i->unknown_fields->{Types}, "$what: Types is not left in unknown_fields");
  is($i->socket, 'sshfs.sock', "$what: socket beside it");
}

subtest 'the captures carry strings, not objects' => sub {
  # The claim everything below stands on: if a recapture ever shows objects,
  # this is the line that says the model was right after all.
  is_deeply(load_fixture('plugins_list')->[0]{Config}{Interface}{Types}, $TYPES, 'GET /plugins');
  is_deeply(load_fixture('plugin_inspect')->{Config}{Interface}{Types}, $TYPES,
    'GET /plugins/{name}/json');
};

subtest 'plugins->list and plugins->inspect type them' => sub {
  my $docker = test_docker(
    'GET /plugins'                         => load_fixture('plugins_list'),
    'GET /plugins/vieux/sshfs:latest/json' => load_fixture('plugin_inspect'),
  );
  my $list = $docker->plugins->list;
  is(scalar @$list, 1, 'one plugin listed');
  interface_is($list->[0], 'list');
  interface_is($docker->plugins->inspect('vieux/sshfs:latest'), 'inspect');
};

subtest 'from_data types them' => sub {
  interface_is(API::Docker::Type::Plugin->from_data(load_fixture('plugin_inspect')), 'from_data');
};

subtest 'they go back out as the daemon sent them' => sub {
  my $raw = load_fixture('plugin_inspect');
  my $plugin = API::Docker::Type::Plugin->from_data($raw);
  is_deeply($JSON->decode($JSON->encode($plugin))->{Config}{Interface}, $raw->{Config}{Interface},
    'Config.Interface round-trips unchanged');
};

subtest 'a caller sets them as strings' => sub {
  my $i = API::Docker::Type::Plugin::Config::Interface->new(
    types  => ['docker.volumedriver/1.0', 'docker.authz/1.0'],
    socket => 'plugin.sock',
  );
  is_deeply($i->TO_JSON->{Types}, ['docker.volumedriver/1.0', 'docker.authz/1.0'], 'TO_JSON writes strings');
};

subtest 'PluginInterfaceType is still a class' => sub {
  # ADR 0001, rule 1: a public class name stays, even with nothing left in
  # the model that references it.
  my $t = API::Docker::Type::PluginInterfaceType->new(
    prefix => 'docker', capability => 'volumedriver', version => '1.0',
  );
  is_deeply($t->TO_JSON, { Prefix => 'docker', Capability => 'volumedriver', Version => '1.0' },
    'it constructs and serialises as before');
};

done_testing;
