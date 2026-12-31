#!/usr/bin/env perl

use strict;
use warnings;

use App::FargateStack::Builder;
use App::FargateStack::Builder::HTTPService;
use English qw(-no_match_vars);
use JSON;
use Test::More;

{
  package Local::EC2;

  sub new { return bless { calls => [], error => q{} }, shift; }
  sub describe_security_group { return { GroupId => 'sg-existing', GroupName => 'test-alb' }; }
  sub create_security_group { die 'existing security group must not be recreated'; }
  sub authorize_security_group_ingress {
    my ( $self, %args ) = @_;
    push @{ $self->{calls} }, \%args;
    return { Return => JSON::true };
  }
  sub is_sg_authorized {
    my ( $self, $group, $source, $port ) = @_;

    push @{ $self->{checked_ports} }, $port;

    return !$self->{missing_ports};
  }
  sub check_result { return 1; }
  sub get_error { return q{}; }
  sub describe_security_group_rules {
    my ( $self, %args ) = @_;
    $self->{filters} = $args{filters};
    return $self->{rules};
  }
  sub describe_network_interfaces {
    my ( $self, $ids, $query ) = @_;
    $self->{eni_ids} = $ids;
    return [
      { Groups => [ { GroupId => 'sg-efs-a' }, { GroupId => 'sg-efs-b' } ] },
      { Groups => [ { GroupId => 'sg-efs-a' } ] },
    ];
  }
  sub revoke_security_group_ingress {
    my ( $self, %args ) = @_;
    push @{ $self->{revocations} }, \%args;
    return { Return => JSON::true };
  }

  package Local::EFS;

  sub describe_mount_targets {
    my ( $self, $id, $query ) = @_;

    $self->{query} = $query;

    return []
      if $self->{no_targets};

    return [ { NetworkInterfaceId => 'eni-a' }, {}, { NetworkInterfaceId => 'eni-b' } ];
  }
  sub check_result { return 1; }

  package Local::Builder;

  sub new {
    my ($class) = @_;

    return bless {
      ec2 => Local::EC2->new,
      efs => bless({}, 'Local::EFS'),
      config => {
        app => { name => 'test' },
        tasks => { web => { type => 'http' } },
        alb => { port => 443, redirect_80 => 1 },
        security_groups => { fargate => { group_id => 'sg-task' } },
      },
    }, $class;
  }

  sub get_http { return 'web'; }
  sub get_config { return shift->{config}; }
  sub get_dryrun { return shift->{dryrun} // 0; }
  sub fetch_ec2 { return shift->{ec2}; }
  sub get_ec2 { return shift->{ec2}; }
  sub fetch_efs { return shift->{efs}; }
  sub create_default { return 'test-alb'; }

  sub common_args {
    my ( $self, @keys ) = @_;
    my %args = ( %{ $self->{config} }, config => $self->{config}, dryrun => 0 );
    return @args{@keys};
  }

  sub log_debug { return; }
  sub log_info { return; }
  sub log_warn { return; }
  sub benchmark { return; }
  sub create_target_group { return; }
  sub create_listeners { return; }
  sub is_https { return 0; }
  sub create_alb { return; }

  sub get_efs_sgs { return App::FargateStack::Builder::get_efs_sgs(@_); }
  sub is_efs_ingress_authorized { return App::FargateStack::Builder::is_efs_ingress_authorized(@_); }
}

my $builder = Local::Builder->new;
my $ec2 = $builder->get_ec2;

subtest 'reuse ALB security group' => sub {
  is App::FargateStack::Builder::HTTPService::create_alb_security_group($builder),
    'sg-existing', 'existing security group ID is retained';
  is $builder->get_config->{security_groups}->{alb}->{group_id}, 'sg-existing', 'existing group saved in config';
  is_deeply $ec2->{calls}, [
    { group_id => 'sg-existing', port => 443, cidr => '0.0.0.0/0' },
    { group_id => 'sg-existing', port => 80, cidr => '0.0.0.0/0' },
  ], 'ingress targets the real group';

  $ec2->{calls} = [];
  App::FargateStack::Builder::HTTPService::build_http_service($builder);
  is_deeply $ec2->{calls}, [], 'already authorized ALB ingress not recreated';
};

subtest 'backend ingress ports' => sub {
  $builder->{config}->{tasks}->{web} = {
    type => 'http', container_port => 8080, health_check => { enabled => 1, port => 8081 },
  };
  $ec2->{missing_ports} = 1;
  $ec2->{checked_ports} = [];
  $ec2->{calls} = [];

  App::FargateStack::Builder::HTTPService::build_http_service($builder);
  is_deeply $ec2->{checked_ports}, [8080, 8081], 'check both backend ports';
  is_deeply $ec2->{calls}, [
    map { { group_id => 'sg-task', source_group => 'sg-existing', port => $_ } } (8080, 8081)
  ], 'authorize application and health check ports';
};

subtest 'EFS group discovery and revocation' => sub {
  my $config = { id => 'fs-test' };

  is_deeply $builder->get_efs_sgs($config), [qw(sg-efs-a sg-efs-b)], 'unique EFS security groups';
  ok !exists $config->{security_groups}, 'discovery does not modify configuration';

  $config->{security_groups} = [qw(sg-efs-a sg-efs-b)];
  is $builder->fetch_efs->{query}, 'MountTargets', 'native mount target collection';
  is_deeply $ec2->{eni_ids}, [qw(eni-a eni-b)], 'mount target ENIs selected';
  my $rule = {
    GroupId => 'sg-efs-a',
    IpProtocol => 'tcp',
    IsEgress => JSON::false,
    FromPort => 2049,
    ToPort => 2049,
    ReferencedGroupInfo => { GroupId => 'sg-task' },
  };
  $ec2->{rules} = [$rule];
  ok !App::FargateStack::Builder::is_efs_ingress_authorized( $builder, $config ), 'one authorized group is insufficient';
  is_deeply $ec2->{filters}, [ { Name => 'group-id', Values => [qw(sg-efs-a sg-efs-b)] } ], 'native EFS group filter';
  push @{ $ec2->{rules} }, { %{$rule}, GroupId => 'sg-efs-b' };
  ok App::FargateStack::Builder::is_efs_ingress_authorized( $builder, $config ), 'both groups authorized';

  App::FargateStack::Builder::revoke_efs_ingress( $builder, 'sg-task', $config );
  is_deeply $ec2->{revocations}, [
    map { { group_id => $_, protocol => 'tcp', port => 2049, source_group => 'sg-task' } } qw(sg-efs-a sg-efs-b)
  ], 'revoke uses named adapter arguments for each group';
};

subtest 'EFS ingress authorization' => sub {
  my $builder = Local::Builder->new;
  my $ec2     = $builder->get_ec2;
  my $config  = { id => 'fs-test' };

  App::FargateStack::Builder::authorize_efs_ingress( $builder, 'sg-task', $config );
  is_deeply $ec2->{calls}, [
    map { { group_id => $_, protocol => 'tcp', port => 2049, source_group => 'sg-task' } } qw(sg-efs-a sg-efs-b)
  ], 'discovered mount-target groups authorized';
  ok !exists $config->{security_groups}, 'discovered groups not persisted';

  $ec2->{calls} = [];
  $config->{security_groups} = ['sg-efs-b'];

  App::FargateStack::Builder::authorize_efs_ingress( $builder, 'sg-task', $config );
  is_deeply $ec2->{calls}, [
    { group_id => 'sg-efs-b', protocol => 'tcp', port => 2049, source_group => 'sg-task' }
  ], 'only explicitly selected group authorized';
  is_deeply $config->{security_groups}, ['sg-efs-b'], 'explicit configuration preserved';

  $ec2->{calls} = [];
  $config->{security_groups} = [qw(sg-efs-a sg-unrelated)];

  eval { App::FargateStack::Builder::authorize_efs_ingress( $builder, 'sg-task', $config ); };
  like $EVAL_ERROR, qr/security group .*sg-unrelated.*not attached/sm, 'unrelated group rejected';
  is_deeply $ec2->{calls}, [], 'all groups checked before modifying any rule';

  $config->{security_groups} = [];
  eval { App::FargateStack::Builder::authorize_efs_ingress( $builder, 'sg-task', $config ); };
  like $EVAL_ERROR, qr/nonempty array/sm, 'empty explicit list rejected';

  delete $config->{security_groups};
  $builder->fetch_efs->{no_targets} = 1;
  eval { App::FargateStack::Builder::authorize_efs_ingress( $builder, 'sg-task', $config ); };
  like $EVAL_ERROR, qr/no mount-target security groups/sm, 'missing mount targets reported';
  is_deeply $ec2->{calls}, [], 'no authorization on failed discovery';

  $builder->fetch_efs->{no_targets} = 0;
  $builder->{dryrun} = 1;
  App::FargateStack::Builder::authorize_efs_ingress( $builder, 'sg-task', $config );
  is_deeply $ec2->{calls}, [], 'dryrun does not modify groups';

  $builder->{dryrun} = 0;
  $ec2->{rules} = [
    map { {
      GroupId => $_, IpProtocol => 'tcp', IsEgress => JSON::false,
      FromPort => 2049, ToPort => 2049, ReferencedGroupInfo => { GroupId => 'sg-task' },
    } } qw(sg-efs-a sg-efs-b)
  ];

  App::FargateStack::Builder::authorize_efs_ingress( $builder, 'sg-task', $config );
  is_deeply $ec2->{calls}, [], 'existing authorization not repeated';
};

done_testing;

1;
