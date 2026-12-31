#!/usr/bin/env perl

use strict;
use warnings;

use App::Command;
use App::FargateStack::Builder::Utils;
use App::STS;
use App::ApplicationAutoscaling;
use Test::More;

{
  package Local::Factory;

  use parent qw(Class::Accessor::Fast);
  use Role::Tiny::With;
  with 'App::FargateStack::Builder::Utils';

  sub get_global_options {
    return { profile => 'sandbox', region => 'us-east-1' };
  }
}

subtest 'native adapter factory' => sub {
  no warnings qw(redefine once);

  local *Amazon::Credentials::new = sub { die 'unexpected credential discovery'; };

  my $factory = Local::Factory->new({});

  my $sts = $factory->fetch_sts;
  isa_ok $sts, 'App::STS';
  is $sts->profile, 'sandbox', 'global profile retained';
  is $sts->region, 'us-east-1', 'global region retained';
  is $factory->fetch_api('STS'), $sts, 'factory shares named adapter cache';
  is $factory->fetch_sts( region => 'us-west-2' ), $sts, 'existing adapter updated';
  is $sts->region, 'us-west-2', 'updated region retained';
  is $factory->fetch_sts( region => undef ), $sts, 'undefined option ignored';
  is $sts->region, 'us-west-2', 'region not cleared';

  my $autoscaling = $factory->fetch_application_autoscaling;
  isa_ok $autoscaling, 'App::ApplicationAutoscaling';
  is $factory->fetch_application_autoscaling, $autoscaling, 'autoscaling adapter cached';
  is $factory->get('application-autoscaling'), $autoscaling, 'existing cache key preserved';
};

subtest 'no legacy runtime entry points' => sub {
  ok !App::Command->can('execute'), 'no external command runner';
  ok !App::STS->can('command'), 'no AWS CLI adapter command';
  ok !App::STS->can('get__service_name'), 'no CLI service name accessor';
  ok !Local::Factory->can('fetch_cli_api'), 'no CLI factory';
  ok !App::FargateStack::Builder::Utils->can('jmespath_mapping'), 'no JMESPath generator';
  ok( App::Command->can('get_logger'), 'shared logger retained' );
  ok( App::Command->can('get_last_result'), 'request state retained' );
};

done_testing;

1;
