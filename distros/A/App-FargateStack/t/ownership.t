#!/usr/bin/env perl

use strict;
use warnings;

use App::FargateStack::Ownership qw(owner_tag has_owner_tag resource_boolean retain_resource certificate_arn arn_in_scope);
use English qw(-no_match_vars);
use Test::More;

subtest 'stack ownership' => sub {
  my $config = { app => { name => 'example' }, region => 'us-east-1', account => '123456789012' };

  is owner_tag($config), 'App::FargateStack:example', 'stack tag';

  ok has_owner_tag( $config, [ { Key => 'CreatedBy', Value => 'App::FargateStack:example' } ] ), 'current stack';
  ok !has_owner_tag( $config, [ { Key => 'CreatedBy', Value => 'App::FargateStack:other' } ] ), 'other stack';
  ok !has_owner_tag( $config, [ { Key => 'CreatedBy', Value => 'FargateStack' } ] ), 'legacy ownership unknown';
  ok !has_owner_tag( $config, [] ), 'untagged resource';
  ok arn_in_scope( $config, 'arn:aws:acm:us-east-1:123456789012:certificate/example', 'acm' ), 'same account and region';
  ok !arn_in_scope( $config, 'arn:aws:acm:us-west-2:123456789012:certificate/example', 'acm' ), 'other region';
  ok !arn_in_scope( $config, 'arn:aws:acm:us-east-1:123456789013:certificate/example', 'acm' ), 'other account';
};

subtest 'retention' => sub {
  is retain_resource( {}, 1 ), 1, 'ACM default retain';
  is retain_resource( {}, 0 ), 0, 'ALB default delete';
  is retain_resource( { retain => 'false' }, 1 ), 0, 'YAML false';
  is retain_resource( { retain => 'true' }, 0 ), 1, 'YAML true';
  is retain_resource( { retain => 0 }, 1 ), 0, 'numeric false';

  eval { retain_resource( { retain => 'perhaps' }, 1 ); };
  like $EVAL_ERROR, qr/retain must be true or false/sm, 'invalid setting rejected';
};

subtest 'certificate configuration compatibility' => sub {
  my $config = { certificate_arn => 'old-root' };
  my $task   = { certificate_arn => 'old-task' };

  is certificate_arn( $config, {} ), 'old-root', 'legacy root';
  is certificate_arn( $config, $task ), 'old-task', 'legacy task takes precedence';

  $config->{certificate} = { arn => 'new' };
  is certificate_arn( $config, $task ), 'new', 'explicit new configuration takes precedence';
};

subtest 'resource booleans' => sub {
  is resource_boolean( {}, 'readonly', 0 ), 0, 'missing value defaults to false';
  is resource_boolean( { readonly => 0 }, 'readonly', 1 ), 0, 'numeric false';
  is resource_boolean( { readonly => 'false' }, 'readonly', 1 ), 0, 'YAML false';
  is resource_boolean( { readonly => 1 }, 'readonly', 0 ), 1, 'numeric true';
  is resource_boolean( { readonly => 'true' }, 'readonly', 0 ), 1, 'YAML true';

  eval { resource_boolean( { readonly => 'maybe' }, 'readonly', 0 ); };
  like $EVAL_ERROR, qr/readonly must be true or false/sm, 'invalid flag rejected';
};

done_testing;

1;
