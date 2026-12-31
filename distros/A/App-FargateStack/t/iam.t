#!/usr/bin/env perl

use strict;
use warnings;

use App::IAM;
use App::FargateStack::Builder::IAM;
use English qw(-no_match_vars);
use JSON;
use Test::More;
use URI::Escape qw(uri_escape_utf8);

my $role_name   = 'FargateTestRole';
my $policy_name = 'FargateTestPolicy';
my $role_arn    = "arn:aws:iam::123456789012:role/$role_name";
my $policy_arn  = "arn:aws:iam::123456789012:policy/$policy_name";

my $document = {
  Version   => '2012-10-17',
  Statement => [
    { Effect => 'Allow', Action => 's3:GetObject', Resource => 'arn:aws:s3:::example/path%2F*' },
  ],
};

my $encoded = uri_escape_utf8( encode_json($document) );
my $role = { Role => { Arn => $role_arn, RoleName => $role_name, AssumeRolePolicyDocument => $encoded } };

my ( @calls, @clients, @credentials );
my %response = (
  GetRole                  => $role,
  CreateRole               => $role,
  GetRolePolicy            => { PolicyDocument => $encoded },
  PutRolePolicy            => {},
  DeleteRolePolicy         => {},
  DeleteRole               => {},
  ListPolicies             => { Policies => [ { PolicyName => $policy_name, Arn => $policy_arn } ] },
  CreatePolicy             => { Policy => { Arn => $policy_arn } },
  ListAttachedRolePolicies => { AttachedPolicies => [ { PolicyName => $policy_name, PolicyArn => $policy_arn } ] },
  SimulatePrincipalPolicy  => { EvaluationResults => [ { EvalDecision => 'allowed' }, { EvalDecision => 'implicitDeny' } ] },
);

########################################################################
sub respond {
########################################################################
  my ( $operation, $parameters ) = @_;

  push @calls, [ $operation, $parameters ];

  my $result = $response{$operation};

  die $result
    if !ref $result;

  # Return a fresh response as the real API would.
  return decode_json( encode_json($result) );
}

{
  package Local::IAMBuilder;

  sub new {
    my ( $class, $iam, $policy ) = @_;

    return bless {
      iam    => $iam,
      policy => $policy,
      dryrun => 1,
      config => { role => { name => $role_name, policy_name => $policy_name } },
    }, $class;
  }

  sub get_config { return shift->{config}; }
  sub get_dryrun { return shift->{dryrun}; }
  sub fetch_iam { return shift->{iam}; }
  sub get_cache { return 0; }
  sub create_default { return $role_name; }
  sub create_fargate_policy { return shift->{policy}; }
  sub create_fargate_task_policy { return shift->{policy}; }
  sub log_trace { return; }
  sub log_info { return; }
  sub log_warn { return; }
  sub inc_existing_resources { return; }
  sub inc_required_resources { return; }
  sub display_diffs { return; }
  sub save_policy { return; }

  sub common_args {
    my ( $self, @keys ) = @_;

    return @{$self}{@keys};
  }
}

{
  no warnings qw(redefine once);

  local *Amazon::Credentials::new = sub {
    my ( $class, %options ) = @_;

    push @credentials, \%options;

    return bless {}, $class;
  };

  local *Amazon::API::IAM::new = sub {
    my ( $class, %options ) = @_;

    push @clients, \%options;

    return bless {}, $class;
  };

  local *Amazon::API::IAM::GetRole = sub { return respond( 'GetRole', $_[1] ); };
  local *Amazon::API::IAM::CreateRole = sub { return respond( 'CreateRole', $_[1] ); };
  local *Amazon::API::IAM::GetRolePolicy = sub { return respond( 'GetRolePolicy', $_[1] ); };
  local *Amazon::API::IAM::PutRolePolicy = sub { return respond( 'PutRolePolicy', $_[1] ); };
  local *Amazon::API::IAM::DeleteRolePolicy = sub { return respond( 'DeleteRolePolicy', $_[1] ); };
  local *Amazon::API::IAM::DeleteRole = sub { return respond( 'DeleteRole', $_[1] ); };
  local *Amazon::API::IAM::ListPolicies = sub { return respond( 'ListPolicies', $_[1] ); };
  local *Amazon::API::IAM::CreatePolicy = sub { return respond( 'CreatePolicy', $_[1] ); };
  local *Amazon::API::IAM::ListAttachedRolePolicies = sub { return respond( 'ListAttachedRolePolicies', $_[1] ); };
  local *Amazon::API::IAM::SimulatePrincipalPolicy = sub { return respond( 'SimulatePrincipalPolicy', $_[1] ); };
  local *App::IAM::execute = sub { die 'unexpected AWS CLI invocation'; };

  my $iam = App::IAM->new(
    profile         => 'sandbox',
    region          => 'us-east-1',
    role_name       => $role_name,
    policy_name     => $policy_name,
    policy_document => $document,
  );

  subtest 'role discovery and creation' => sub {
    my $result = $iam->role_exists;

    is $result->{Role}->{Arn}, $role_arn, 'full role response';
    is_deeply $result->{Role}->{AssumeRolePolicyDocument}, $document, 'trust document decoded';
    is_deeply $calls[-1], [ GetRole => { RoleName => $role_name } ], 'native get role';
    is_deeply $credentials[-1], { profile => 'sandbox', region => 'us-east-1' }, 'credentials';
    is $clients[-1]->{use_paginator}, 1, 'automatic pagination';

    my $before = scalar @calls;
    is $iam->create_role( undef, $document ), $role_arn, 'existing role returns ARN';
    is scalar @calls, $before + 1, 'existing role not recreated';

    $response{GetRole} = "API ERROR(404): GetRole\nCode: NoSuchEntity\n";
    is $iam->create_role( undef, $document ), $role_arn, 'missing role created';
    is $calls[-1]->[0], 'CreateRole', 'creation operation';
    is $calls[-1]->[1]->{RoleName}, $role_name, 'role name';
    is_deeply decode_json( $calls[-1]->[1]->{AssumeRolePolicyDocument} ), $document, 'trust policy JSON';
    ok $iam->check_result, 'creation success';

    $response{GetRole} = "API ERROR(403): GetRole\nCode: AccessDenied\n";
    $before = scalar @calls;
    eval { $iam->create_role( undef, $document ); };
    like $EVAL_ERROR, qr/AccessDenied/sm, 'discovery error propagated';
    is scalar @calls, $before + 1, 'no mutation after access denied';

    $response{GetRole} = $role;
    ok $iam->role_exists, 'subsequent success clears error';
    is scalar @clients, 1, 'client reused';
  };

  subtest 'inline policy documents' => sub {
    is_deeply $iam->get_role_policy( $role_name, $policy_name ), $document, 'encoded policy decoded';
    is_deeply $calls[-1], [ GetRolePolicy => { RoleName => $role_name, PolicyName => $policy_name } ], 'policy lookup';
    is_deeply decode_json( $iam->get_last_result ), $document, 'decoded policy retained';

    $response{GetRolePolicy} = { PolicyDocument => encode_json($document) };
    is_deeply $iam->get_role_policy( $role_name, $policy_name ), $document, 'literal percent escapes preserved';
    $response{GetRolePolicy} = { PolicyDocument => $document };
    is_deeply $iam->get_role_policy( $role_name, $policy_name ), $document, 'already decoded policy accepted';

    $response{GetRolePolicy} = { PolicyDocument => 'malformed' };
    ok !defined $iam->get_role_policy( $role_name, $policy_name ), 'malformed document rejected';
    is $iam->get_last_result, q{}, 'failed decode does not retain old result';
    is $iam->get_error_code, 1, 'decode error recorded';

    is_deeply $iam->put_role_policy( policy_name => $policy_name, policy => $document ), {}, 'successful write';
    is $calls[-1]->[0], 'PutRolePolicy', 'native policy write';
    is $calls[-1]->[1]->{RoleName}, $role_name, 'default role';
    is $calls[-1]->[1]->{PolicyName}, $policy_name, 'policy name';
    is_deeply decode_json( $calls[-1]->[1]->{PolicyDocument} ), $document, 'policy sent as JSON';
    ok $iam->check_result, 'empty success recorded';

    is_deeply $iam->delete_role_policy( $role_name, $policy_name ), {}, 'delete inline policy';
    is_deeply $calls[-1], [ DeleteRolePolicy => { RoleName => $role_name, PolicyName => $policy_name } ], 'delete request';
    is_deeply $iam->delete_role($role_name), {}, 'delete role';
    is_deeply $calls[-1], [ DeleteRole => { RoleName => $role_name } ], 'role deletion request';
  };

  subtest 'managed policy discovery and creation' => sub {
    is $iam->policy_exists, $policy_arn, 'exact local policy match';
    is_deeply $calls[-1], [ ListPolicies => { Scope => 'Local' } ], 'local policies request';

    my $before = scalar @calls;
    is $iam->create_policy, $policy_arn, 'existing policy ARN';
    is scalar @calls, $before + 1, 'existing policy not recreated';

    $response{ListPolicies} = { Policies => [ { PolicyName => "$policy_name-other", Arn => "$policy_arn-other" } ] };
    ok !defined $iam->policy_exists, 'no exact match';
    ok $iam->check_result, 'missing policy is a successful listing';
    is $iam->create_policy, $policy_arn, 'new policy ARN';
    is $calls[-1]->[0], 'CreatePolicy', 'native creation';
    is $calls[-1]->[1]->{PolicyName}, $policy_name, 'policy name';
    is_deeply decode_json( $calls[-1]->[1]->{PolicyDocument} ), $document, 'managed policy JSON';

    $response{ListPolicies} = "API ERROR(403): ListPolicies\nCode: AccessDenied\n";
    $before = scalar @calls;
    eval { $iam->create_policy; };
    like $EVAL_ERROR, qr/AccessDenied/sm, 'listing failure';
    is scalar @calls, $before + 1, 'failed listing does not create policy';

    is $iam->is_policy_attached( $role_name, $policy_arn ), $policy_arn, 'exact attachment matched';
    is_deeply $calls[-1], [ ListAttachedRolePolicies => { RoleName => $role_name } ], 'attachment request';
    ok !defined $iam->is_policy_attached( $role_name, "$policy_arn-other" ), 'different ARN not matched';
  };

  subtest 'builder discovery and planning' => sub {
    my $builder = Local::IAMBuilder->new( $iam, $document );

    $response{GetRole} = $role;
    my @result = App::FargateStack::Builder::IAM::create_role( $builder, 'ecs' );
    is_deeply \@result, [ $role_name, $role_arn ], 'builder reuses existing role';

    $response{GetRole} = "API ERROR(404): GetRole\nCode: NoSuchEntity\n";
    my $before = scalar @calls;
    @result = App::FargateStack::Builder::IAM::create_role( $builder, 'ecs' );
    is_deeply \@result, [ $role_name, undef ], 'missing role planned';
    is scalar @calls, $before + 1, 'plan has no role mutation';

    $response{GetRole} = "API ERROR(403): GetRole\nCode: AccessDenied\n";
    $before = scalar @calls;
    eval { App::FargateStack::Builder::IAM::create_role( $builder, 'ecs' ); };
    like $EVAL_ERROR, qr/AccessDenied/sm, 'builder rejects denied discovery';
    is scalar @calls, $before + 1, 'denied discovery cannot create role';

    $response{GetRolePolicy} = { PolicyDocument => $encoded };
    $before = scalar @calls;
    App::FargateStack::Builder::IAM::create_policy( $builder, $iam, 'ecs' );
    is scalar @calls, $before + 1, 'matching decoded policy requires no mutation';

    $response{GetRolePolicy} = "API ERROR(404): GetRolePolicy\nCode: NoSuchEntity\n";
    $before = scalar @calls;
    App::FargateStack::Builder::IAM::create_policy( $builder, $iam, 'ecs' );
    is scalar @calls, $before + 1, 'missing policy planned, not written';

    $response{GetRolePolicy} = "API ERROR(403): GetRolePolicy\nCode: AccessDenied\n";
    $before = scalar @calls;
    eval { App::FargateStack::Builder::IAM::create_policy( $builder, $iam, 'ecs' ); };
    like $EVAL_ERROR, qr/AccessDenied/sm, 'builder rejects denied policy lookup';
    is scalar @calls, $before + 1, 'denied lookup cannot write policy';
  };

  subtest 'obsolete task policy' => sub {
    my $builder = Local::IAMBuilder->new( $iam, q{} );
    $builder->{config}->{task_role} = { name => $role_name, policy_name => $policy_name };

    $response{GetRolePolicy} = { PolicyDocument => $document };
    my $before = scalar @calls;

    App::FargateStack::Builder::IAM::create_policy( $builder, $iam, 'task' );

    is scalar @calls, $before + 1, 'plan does not remove obsolete policy';

    $builder->{dryrun} = 0;
    App::FargateStack::Builder::IAM::create_policy( $builder, $iam, 'task' );

    is_deeply $calls[-1], [ DeleteRolePolicy => { RoleName => $role_name, PolicyName => $policy_name } ],
      'apply deletes only the configured inline policy';

    $response{GetRolePolicy} = "API ERROR(404): GetRolePolicy\nCode: NoSuchEntity\n";
    $before = scalar @calls;

    App::FargateStack::Builder::IAM::create_policy( $builder, $iam, 'task' );

    is scalar @calls, $before + 1, 'absent policy does not need deletion';

    $response{GetRolePolicy} = "API ERROR(403): GetRolePolicy\nCode: AccessDenied\n";
    $before = scalar @calls;

    eval { App::FargateStack::Builder::IAM::create_policy( $builder, $iam, 'task' ); };

    like $EVAL_ERROR, qr/AccessDenied/xsm, 'discovery failure propagated';
    is scalar @calls, $before + 1, 'no delete after discovery failure';
  };

  subtest 'PassRole simulation' => sub {
    my $principal = 'arn:aws:iam::123456789012:user/developer';
    my $service = 'ecs-tasks.amazonaws.com';
    my $resources = [ $role_arn, "$role_arn-other" ];

    is_deeply $iam->simulate_passrole( $principal, $resources, $service ),
      [qw(allowed implicitDeny)], 'decisions projected';

    is_deeply $calls[-1], [
      SimulatePrincipalPolicy => {
        PolicySourceArn => $principal,
        ActionNames => ['iam:PassRole'],
        ResourceArns => $resources,
        ContextEntries => [
          { ContextKeyName => 'iam:PassedToService', ContextKeyValues => [$service], ContextKeyType => 'string' },
        ],
      }
    ], 'native simulation parameters';

    $response{SimulatePrincipalPolicy} = "API ERROR(403): SimulatePrincipalPolicy\nCode: AccessDenied\n";
    ok !defined $iam->simulate_passrole( $principal, $resources, $service ), 'simulation failure';
    like $iam->get_error, qr/AccessDenied/sm, 'simulation error retained';
  };
}

done_testing;

1;
