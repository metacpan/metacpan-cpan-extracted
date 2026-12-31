#!/usr/bin/env perl

use strict;
use warnings;

use App::FargateStack::Builder;
use App::FargateStack::Builder::EFS;
use English qw(-no_match_vars);
use JSON;
use Test::More;

{
  package Local::EFS;

  sub describe_file_system_by_token {
    my ( $self, $token ) = @_;

    return $self->{filesystem} ? [ $self->{filesystem} ] : [];
  }

  sub describe_file_systems {
    my ($self) = @_;

    return $self->{unrelated} ? [ $self->{unrelated} ] : [];
  }

  sub create_file_system {
    my ( $self, $params ) = @_;

    push @{ $self->{calls} }, [ filesystem => $params ];

    $self->{filesystem} = {
      FileSystemId => 'fs-test',
      FileSystemArn => 'arn:aws:elasticfilesystem:us-east-1:123456789012:file-system/fs-test',
      CreationToken => $params->{CreationToken},
      OwnerId => '123456789012',
      LifeCycleState => 'available',
      Tags => $params->{Tags},
    };

    return $self->{filesystem};
  }

  sub describe_mount_targets {
    my ($self) = @_;

    return [ values %{ $self->{targets} } ];
  }

  sub create_mount_target {
    my ( $self, $id, $subnet, $group ) = @_;

    push @{ $self->{calls} }, [ mount => $id, $subnet, $group ];

    my $target = {
      FileSystemId => $id, MountTargetId => "mt-$subnet", VpcId => 'vpc-test',
      AvailabilityZoneName => $subnet eq 'subnet-a' ? 'us-east-1a' : 'us-east-1b',
      LifeCycleState => 'available',
    };

    $self->{targets}->{ $target->{MountTargetId} } = $target;

    return $target;
  }

  sub describe_mount_target_security_groups { return ['sg-efs']; }

  sub delete_mount_target {
    my ( $self, $id ) = @_;

    push @{ $self->{calls} }, [ delete_mount => $id ];
    delete $self->{targets}->{$id};

    return {};
  }

  sub delete_file_system {
    my ( $self, $id ) = @_;

    die 'mount targets still present'
      if keys %{ $self->{targets} };

    push @{ $self->{calls} }, [ delete_filesystem => $id ];
    delete $self->{filesystem};

    return {};
  }

  sub check_result { return 1; }

  package Local::EC2;

  sub describe_subnets {
    return [
      { SubnetId => 'subnet-a', VpcId => 'vpc-test', AvailabilityZone => 'us-east-1a' },
      { SubnetId => 'subnet-a2', VpcId => 'vpc-test', AvailabilityZone => 'us-east-1a' },
      { SubnetId => 'subnet-b', VpcId => 'vpc-test', AvailabilityZone => 'us-east-1b' },
    ];
  }

  sub describe_security_group { return shift->{group}; }

  sub create_security_group {
    my ( $self, $name, $description, $tags ) = @_;

    push @{ $self->{calls} }, [ group => $name, $tags ];
    $self->{group} = {
      GroupId => 'sg-efs', GroupName => $name, VpcId => 'vpc-test',
      OwnerId => '123456789012', Tags => $tags,
    };

    return 'sg-efs';
  }

  sub delete_security_group {
    my ( $self, $id ) = @_;

    push @{ $self->{calls} }, [ delete_group => $id ];
    delete $self->{group};

    return {};
  }

  sub check_result { return 1; }

  package Local::Builder;

  use parent -norequire, 'App::FargateStack::Builder::EFS';

  sub new {
    my ($class) = @_;

    my $calls = [];

    return bless {
      calls => $calls,
      config => {
        app => { name => 'example' }, region => 'us-east-1', account => '123456789012',
        vpc_id => 'vpc-test', efs => { name => 'site-data' },
      },
      ec2 => bless({ calls => $calls }, 'Local::EC2'),
      efs => bless({ calls => $calls, targets => {} }, 'Local::EFS'),
    }, $class;
  }

  sub get_config { return shift->{config}; }
  sub get_dryrun { return shift->{dryrun} // 0; }
  sub get_subnets { return { private => [qw(subnet-a subnet-a2)], public => ['subnet-b'] }; }
  sub fetch_efs { return shift->{efs}; }
  sub get_ec2 { return shift->{ec2}; }
  sub inc_required_resources { push @{ $_[0]->{required} }, [ $_[1], $_[2] ]; return; }
  sub inc_existing_resources { return; }
  sub log_info { return; }
  sub log_warn { return; }

  sub efs_wait {
    my ( $self, $description, $ready ) = @_;

    die "not ready: $description"
      if !$ready->();

    return 1;
  }
}

subtest 'plan and apply' => sub {
  my $builder = Local::Builder->new;
  my $config  = $builder->get_config;

  $builder->{dryrun} = 1;
  $builder->build_efs;

  is_deeply $builder->{calls}, [], 'plan does not modify AWS resources';
  ok !exists $config->{efs}->{id}, 'no fictitious filesystem ID';

  is_deeply [ map { $_->[1]->[0] } grep { $_->[0] eq 'efs_mount_targets' } @{ $builder->{required} } ],
    [qw(subnet-a subnet-b)], 'one mount target per configured AZ';

  $builder->{dryrun} = 0;
  $builder->build_efs;

  is $config->{efs}->{id}, 'fs-test', 'resolved filesystem ID';
  is_deeply [ map { $_->[0] } @{ $builder->{calls} } ], [qw(filesystem group mount mount)], 'creation sequence';

  my $params = $builder->{calls}->[0]->[1];
  ok $params->{Encrypted}, 'encrypted at rest';
  is $params->{PerformanceMode}, 'generalPurpose', 'performance mode';
  is $params->{ThroughputMode}, 'bursting', 'throughput mode';
  is $params->{CreationToken}, $builder->efs_creation_token, 'stable creation token';
  is_deeply $params->{Tags}, [
    { Key => 'Name', Value => 'site-data' },
    { Key => 'CreatedBy', Value => 'App::FargateStack:example' },
  ], 'filesystem ownership tag';

  is_deeply $builder->{calls}->[1]->[2], [
    { Key => 'CreatedBy', Value => 'App::FargateStack:example' },
  ], 'security group ownership tag';

  is_deeply $builder->{calls}->[2], [mount => 'fs-test', 'subnet-a', 'sg-efs'], 'private subnet preferred';
  is_deeply $builder->{calls}->[3], [mount => 'fs-test', 'subnet-b', 'sg-efs'], 'remaining AZ covered';

  @{ $builder->{calls} } = ();
  $builder->build_efs;
  is_deeply $builder->{calls}, [], 'repeat apply reuses resources';

  delete $builder->fetch_efs->{targets}->{'mt-subnet-b'};
  $builder->build_efs;

  is_deeply $builder->{calls}, [[mount => 'fs-test', 'subnet-b', 'sg-efs']], 'missing target restored';
};

subtest 'ownership' => sub {
  my $builder = Local::Builder->new;
  $builder->build_efs;

  @{ $builder->{calls} } = ();
  $builder->fetch_efs->{filesystem}->{Tags} = [];

  eval { $builder->build_efs; };
  like $EVAL_ERROR, qr/ownership not established/sm, 'unowned filesystem rejected';
  is_deeply $builder->{calls}, [], 'no mutations on ownership failure';

  $builder->get_config->{efs}->{retain} = JSON::false;
  App::FargateStack::Builder::_delete_efs( $builder, 0 );
  is_deeply $builder->{calls}, [], 'unowned filesystem retained even with retain false';

  $builder->fetch_efs->{unrelated} = delete $builder->fetch_efs->{filesystem};

  eval { $builder->build_efs; };
  like $EVAL_ERROR, qr/saved EFS ID does not match/sm, 'unrelated saved ID cannot be silently replaced';
  is_deeply $builder->{calls}, [], 'unrelated saved ID not adopted';
};

subtest 'unowned security group' => sub {
  my $builder = Local::Builder->new;
  $builder->build_efs;

  $builder->get_ec2->{group}->{Tags} = [];
  @{ $builder->{calls} } = ();

  eval { $builder->build_efs; };
  like $EVAL_ERROR, qr/security group ownership not established/sm, 'unowned group rejected on apply';
  is_deeply $builder->{calls}, [], 'unowned group left unchanged';

  $builder->get_config->{efs}->{retain} = JSON::false;
  App::FargateStack::Builder::_delete_efs( $builder, 0 );

  is_deeply [ map { $_->[0] } @{ $builder->{calls} } ],
    [qw(delete_mount delete_mount delete_filesystem)], 'owned filesystem deleted without deleting unowned security group';
  ok $builder->get_ec2->{group}, 'unowned group retained';
};

subtest 'retention and deletion' => sub {
  my $builder = Local::Builder->new;
  $builder->build_efs;

  my $config = $builder->get_config;
  @{ $builder->{calls} } = ();

  App::FargateStack::Builder::_delete_efs( $builder, 0 );
  is_deeply $builder->{calls}, [], 'retention default leaves all EFS resources';

  $config->{efs}->{retain} = JSON::false;
  $builder->{dryrun} = 1;
  App::FargateStack::Builder::_delete_efs( $builder, 0 );
  is_deeply $builder->{calls}, [], 'dryrun does not delete';
  is $config->{efs}->{id}, 'fs-test', 'dryrun preserves state';

  $builder->{dryrun} = 0;
  App::FargateStack::Builder::_delete_efs( $builder, 0 );

  my @operations = map { $_->[0] } @{ $builder->{calls} };

  is_deeply \@operations, [qw(delete_mount delete_mount delete_filesystem delete_group)], 'mount targets precede filesystem and group';
  ok !exists $config->{efs}->{id}, 'deleted filesystem ID cleared';

  @{ $builder->{calls} } = ();
  App::FargateStack::Builder::_delete_efs( $builder, 0 );
  is_deeply $builder->{calls}, [], 'repeat destroy is a no-op';
};

done_testing;

1;
