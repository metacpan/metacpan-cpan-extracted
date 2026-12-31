#!/usr/bin/env perl

use strict;
use warnings;

use App::EFS;
use App::SecretsManager;
use App::FargateStack::Builder::EFS;
use App::FargateStack::Builder::Secrets;
use App::FargateStack::Builder::IAM;
use App::FargateStack::Builder::TaskDefinition;
use English qw(-no_match_vars);
use JSON;
use Test::More;

my $fs_id = 'fs-example';
my $fs_arn = "arn:aws:elasticfilesystem:us-east-1:123456789012:file-system/$fs_id";
my $secret_name = '/example/password';
my $secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:$secret_name-abcdef";

my $systems = { FileSystems => [ { FileSystemId => $fs_id, FileSystemArn => $fs_arn } ] };
my $targets = { MountTargets => [ { NetworkInterfaceId => 'eni-test' } ] };
my $secrets = {
  SecretList => [
    { Name => "$secret_name-other", ARN => "$secret_arn-other" },
    { Name => $secret_name, ARN => $secret_arn },
  ],
};

my ( @calls, @clients, @credentials );
my %response = (
  DescribeFileSystems  => $systems,
  DescribeMountTargets => $targets,
  ListSecrets          => $secrets,
);

########################################################################
sub respond {
########################################################################
  my ( $operation, $parameters ) = @_;

  push @calls, [ $operation, $parameters ];

  my $result = $response{$operation};

  die $result
    if !ref $result;

  return $result;
}

{
  package Local::Builder;

  sub new {
    my ( $class, $efs, $secrets ) = @_;

    return bless { efs => $efs, secrets_manager => $secrets, cache => 0 }, $class;
  }

  sub fetch_efs { return shift->{efs}; }
  sub fetch_secrets { return shift->{secrets_manager}; }
  sub get_cache { return shift->{cache}; }
  sub get_config { return shift->{config}; }
  sub get_dryrun { return shift->{dryrun} // 0; }
  sub get_taskdef_status { return shift->{taskdef_status}; }
  sub set_taskdef_status { $_[0]->{taskdef_status} = $_[1]; return; }
  sub get_secrets { return shift->{secrets}; }
  sub common_args {
    my ( $self, @keys ) = @_;

    my %args = ( config => $self->{config}, tasks => $self->{config}->{tasks} );

    return @args{@keys};
  }

  sub add_secrets { return App::FargateStack::Builder::Secrets::add_secrets(@_); }
  sub add_secrets_policy { return App::FargateStack::Builder::Secrets::add_secrets_policy(@_); }
  sub resolve_image_name { return $_[1]; }
  sub add_volumes { return; }
  sub create_role_arn { return $_[1]; }
  sub log_trace { return; }
  sub add_ecr_policy { return; }
  sub add_log_group_policy { return; }

  sub write_taskdef {
    my ( $self, $name, $definition ) = @_;

    $self->{definitions}->{$name} = $definition;

    return;
  }

  sub set_secrets { my ( $self, $value ) = @_; $self->{secrets} = $value; return; }
  sub log_info { return; }
  sub log_error { return; }
}

{
  no warnings qw(redefine once);

  local *Amazon::Credentials::new = sub {
    my ( $class, %options ) = @_;

    push @credentials, \%options;

    return bless {}, $class;
  };

  local *Amazon::API::EFS::new = sub {
    my ( $class, %options ) = @_;

    push @clients, [ $class, \%options ];

    return bless {}, $class;
  };

  local *Amazon::API::SecretsManager::new = sub {
    my ( $class, %options ) = @_;

    push @clients, [ $class, \%options ];

    return bless {}, $class;
  };

  local *Amazon::API::EFS::DescribeFileSystems = sub { return respond( 'DescribeFileSystems', $_[1] ); };
  local *Amazon::API::EFS::DescribeMountTargets = sub { return respond( 'DescribeMountTargets', $_[1] ); };
  local *Amazon::API::EFS::CreateFileSystem = sub { return respond( 'CreateFileSystem', $_[1] ); };
  local *Amazon::API::EFS::CreateMountTarget = sub { return respond( 'CreateMountTarget', $_[1] ); };
  local *Amazon::API::EFS::DescribeMountTargetSecurityGroups = sub { return respond( 'DescribeMountTargetSecurityGroups', $_[1] ); };
  local *Amazon::API::EFS::DeleteMountTarget = sub { push @calls, [ DeleteMountTarget => $_[1] ]; return; };
  local *Amazon::API::EFS::DeleteFileSystem = sub { push @calls, [ DeleteFileSystem => $_[1] ]; return; };
  local *Amazon::API::SecretsManager::ListSecrets = sub { return respond( 'ListSecrets', $_[1] ); };
  local *App::EFS::execute = sub { die 'unexpected AWS CLI invocation'; };
  local *App::SecretsManager::execute = sub { die 'unexpected AWS CLI invocation'; };

  local *App::FargateStack::Builder::EFS::log_die = sub {
    my ( $self, $format, @args ) = @_;

    die sprintf $format, @args;
  };

  local *App::FargateStack::Builder::Secrets::log_die = sub {
    my ( $self, $format, @args ) = @_;

    die sprintf $format, @args;
  };

  my $efs = App::EFS->new( profile => 'sandbox', region => 'us-east-1' );
  my $sm = App::SecretsManager->new( profile => 'sandbox', region => 'us-east-1' );
  my $builder = Local::Builder->new( $efs, $sm );

  subtest 'native EFS discovery' => sub {
    is_deeply $efs->describe_file_systems, $systems, 'full file systems response';
    is_deeply $calls[-1], [ DescribeFileSystems => {} ], 'unfiltered request';
    is_deeply $credentials[-1], { profile => 'sandbox', region => 'us-east-1' }, 'credential context';
    is $clients[-1]->[1]->{use_paginator}, 1, 'automatic pagination';

    is_deeply $efs->describe_file_systems( $fs_id, 'FileSystems' ), $systems->{FileSystems}, 'select file systems';
    is_deeply $calls[-1], [ DescribeFileSystems => { FileSystemId => $fs_id } ], 'native ID parameter';

    is_deeply $efs->describe_mount_targets( $fs_id, 'MountTargets' ), $targets->{MountTargets}, 'mount targets';
    is_deeply $calls[-1], [ DescribeMountTargets => { FileSystemId => $fs_id } ], 'native mount targets request';
    is scalar @clients, 1, 'client reused';

    $response{DescribeMountTargets} = "simulated mount target failure\n";
    ok !defined $efs->describe_mount_targets($fs_id), 'API failure';
    like $efs->get_error, qr/simulated mount target failure/sm, 'underlying error retained';
    is $efs->get_last_result, q{}, 'stale response cleared';

    $response{DescribeMountTargets} = { MountTargets => [] };
    is_deeply $efs->describe_mount_targets( $fs_id, 'MountTargets' ), [], 'empty targets';
    ok $efs->check_result, 'empty response is not an error';
    $response{DescribeMountTargets} = $targets;
  };

  subtest 'native EFS provisioning requests' => sub {
    is_deeply $efs->describe_file_system_by_token('token'), $systems->{FileSystems}, 'describe by creation token';
    is_deeply $calls[-1], [ DescribeFileSystems => { CreationToken => 'token' } ], 'native creation token';

    $response{CreateFileSystem} = $systems->{FileSystems}->[0];
    my $params = { CreationToken => 'token', Encrypted => JSON::true };
    is_deeply $efs->create_file_system($params), $response{CreateFileSystem}, 'create filesystem response';
    is_deeply $calls[-1], [ CreateFileSystem => $params ], 'native create filesystem request';

    $response{CreateMountTarget} = { MountTargetId => 'mt-test' };
    is_deeply $efs->create_mount_target( $fs_id, 'subnet-test', 'sg-test' ), $response{CreateMountTarget},
      'create mount target response';
    is_deeply $calls[-1], [ CreateMountTarget => {
      FileSystemId => $fs_id, SubnetId => 'subnet-test', SecurityGroups => ['sg-test'],
    } ], 'native mount target request';

    $response{DescribeMountTargetSecurityGroups} = { SecurityGroups => ['sg-test'] };
    is_deeply $efs->describe_mount_target_security_groups('mt-test'), ['sg-test'], 'mount target security groups';
    is_deeply $calls[-1], [ DescribeMountTargetSecurityGroups => { MountTargetId => 'mt-test' } ],
      'native mount target group request';

    is_deeply $efs->delete_mount_target('mt-test'), {}, 'empty delete mount target response accepted';
    is_deeply $calls[-1], [ DeleteMountTarget => { MountTargetId => 'mt-test' } ], 'native delete target';
    is_deeply $efs->delete_file_system($fs_id), {}, 'empty delete filesystem response accepted';
    is_deeply $calls[-1], [ DeleteFileSystem => { FileSystemId => $fs_id } ], 'native delete filesystem';
  };

  subtest 'EFS volume configuration' => sub {
    my $task = { efs => { id => $fs_id, path => '/data', mount_point => '/mnt/example', readonly => 1 } };
    my ( $volumes, $mounts ) = App::FargateStack::Builder::EFS::add_volumes( $builder, $task );

    is $task->{efs}->{arn}, $fs_arn, 'resolved ARN stored';
    is_deeply $volumes, [
      { name => 'efs-volume', efsVolumeConfiguration => {
          fileSystemId => $fs_id, rootDirectory => '/data', transitEncryption => 'ENABLED',
        },
      },
    ], 'volume configuration';
    is_deeply $mounts, [
      { sourceVolume => 'efs-volume', containerPath => '/mnt/example', readOnly => JSON::true },
    ], 'mount configuration';

    $response{DescribeFileSystems} = { FileSystems => [] };
    eval { App::FargateStack::Builder::EFS::add_volumes( $builder, $task ); };
    like $EVAL_ERROR, qr/no such EFS file system/sm, 'empty result cannot become a volume';

    $response{DescribeFileSystems} = { FileSystems => [ { FileSystemId => $fs_id } ] };
    eval { App::FargateStack::Builder::EFS::add_volumes( $builder, $task ); };
    like $EVAL_ERROR, qr/no ARN returned/sm, 'missing ARN rejected';

    $response{DescribeFileSystems} = "simulated EFS permission failure\n";
    eval { App::FargateStack::Builder::EFS::add_volumes( $builder, $task ); };
    like $EVAL_ERROR, qr/simulated EFS permission failure/sm, 'API error propagated';
    $response{DescribeFileSystems} = $systems;
  };

  subtest 'managed filesystem volume' => sub {
    $builder->{config} = { efs => { id => $fs_id } };

    my $task = { efs => { mount_point => '/mnt/site', readonly => 1 } };
    my ( $volumes, $mounts ) = App::FargateStack::Builder::EFS::add_volumes( $builder, $task );

    is $volumes->[0]->{efsVolumeConfiguration}->{fileSystemId}, $fs_id, 'root filesystem ID inherited';
    is $mounts->[0]->{containerPath}, '/mnt/site', 'task mount path preserved';
    ok $mounts->[0]->{readOnly}, 'task read-only mount preserved';
    ok !exists $task->{efs}->{id}, 'inheritance does not copy resource ID to task';
    is $builder->{config}->{efs}->{arn}, $fs_arn, 'ARN stored with managed filesystem';
  };

  subtest 'EFS readonly normalization' => sub {
    my @cases = (
      [ {}, JSON::false, 'omitted' ],
      [ { readonly => 0 }, JSON::false, 'numeric zero' ],
      [ { readonly => 'false' }, JSON::false, 'YAML false' ],
      [ { readonly => JSON::false }, JSON::false, 'JSON false' ],
      [ { readonly => 1 }, JSON::true, 'numeric one' ],
      [ { readonly => 'true' }, JSON::true, 'YAML true' ],
      [ { readonly => JSON::true }, JSON::true, 'JSON true' ],
    );

    foreach my $case (@cases) {
      my ( $flags, $expected, $label ) = @{$case};

      my $task = { efs => { id => $fs_id, mount_point => '/mnt/site', %{$flags} } };
      my ( $volumes, $mounts ) = App::FargateStack::Builder::EFS::add_volumes( $builder, $task );

      is_deeply $mounts->[0]->{readOnly}, $expected, $label;
    }

    my $task = { efs => { id => $fs_id, mount_point => '/mnt/site', readonly => 'maybe' } };
    eval { App::FargateStack::Builder::EFS::add_volumes( $builder, $task ); };
    like $EVAL_ERROR, qr/readonly must be true or false/sm, 'invalid readonly rejected';
  };

  subtest 'native secret lookup' => sub {
    is $sm->find_secret_arn($secret_name), $secret_arn, 'exact rather than prefix match';
    is_deeply $calls[-1], [
      ListSecrets => { Filters => [ { Key => 'name', Values => [$secret_name] } ] },
    ], 'native name filter';
    is $clients[-1]->[0], 'Amazon::API::SecretsManager', 'native client';
    is $clients[-1]->[1]->{use_paginator}, 1, 'automatic pagination';
    is decode_json( $sm->get_last_result ), $secret_arn, 'selected ARN retained';

    $response{ListSecrets} = { SecretList => [ $secrets->{SecretList}->[0] ] };
    ok !defined $sm->find_secret_arn($secret_name), 'prefix-only match rejected';
    ok $sm->check_result, 'absence is not an API error';
    is $sm->get_last_result, 'null', 'no selected ARN';

    $response{ListSecrets} = "simulated Secrets Manager permission failure\n";
    ok !defined $sm->find_secret_arn($secret_name), 'API error';
    like $sm->get_error, qr/simulated Secrets Manager permission failure/sm, 'underlying error retained';
    is $sm->get_last_result, q{}, 'stale response cleared';

    $response{ListSecrets} = $secrets;
    is $sm->find_secret_arn($secret_name), $secret_arn, 'success after error';
    ok $sm->check_result, 'error cleared';
    is scalar @clients, 2, 'Secrets Manager client reused';
  };

  subtest 'secret injection' => sub {
    my $task = { secrets => ["$secret_name:DB_PASSWORD"] };
    my $definition = [{ name => 'DB_PASSWORD', valueFrom => $secret_arn }];

    is_deeply App::FargateStack::Builder::Secrets::add_secrets( $builder, $task ),
      $definition, 'only ARN placed in task definition';
    ok !defined $builder->{secrets}, 'resolving a task does not replace shared IAM input';

    $response{ListSecrets} = { SecretList => [] };
    eval { App::FargateStack::Builder::Secrets::add_secrets( $builder, $task ); };
    like $EVAL_ERROR, qr/Secret not found/sm, 'missing secret rejected';

    $response{ListSecrets} = "simulated Secrets Manager permission failure\n";
    eval { App::FargateStack::Builder::Secrets::add_secrets( $builder, $task ); };
    like $EVAL_ERROR, qr/simulated Secrets Manager permission failure/sm, 'API failure propagated';

    my $before = scalar @calls;
    $builder->{cache} = 1;
    $task->{secrets} = [{ "$secret_name:DB_PASSWORD" => $secret_arn }];
    is_deeply App::FargateStack::Builder::Secrets::add_secrets( $builder, $task ), $definition, 'cached ARN retained';
    is scalar @calls, $before, 'cached secret does not call AWS';
    is_deeply $task->{secrets}, [{ "$secret_name:DB_PASSWORD" => $secret_arn }],
      'resolved cache entries remain in configuration';
  };

  subtest 'shared secret permissions' => sub {
    my $other_name = '/example/email';
    my $other_arn  = "arn:aws:secretsmanager:us-east-1:123456789012:secret:$other_name-ghijkl";
    my %task = ( type => 'task', image => 'example:latest', size => 'small' );

    $builder->{config} = {
      app       => { name => 'example' },
      log_group => { name => 'example' },
      region    => 'us-east-1',
      role      => { name => 'execution-role' },
      task_role => { name => 'task-role' },
      tasks     => {
        web => { %task, secrets => [{ "$secret_name:DB_PASSWORD" => $secret_arn }] },
        worker => { %task, secrets => [
          { "$other_name:EMAIL_KEY" => $other_arn },
          { "$secret_name:WORKER_PASSWORD" => $secret_arn },
        ] },
        other => { %task },
      },
    };

    $builder->{cache} = 1;
    $builder->set_secrets([{ name => 'STALE', valueFrom => 'arn:stale' }]);

    my $before = scalar @calls;
    App::FargateStack::Builder::TaskDefinition::create_taskdef_files($builder);

    my $definitions = $builder->{definitions};

    is_deeply $definitions->{web}->{containerDefinitions}->[0]->{secrets},
      [{ name => 'DB_PASSWORD', valueFrom => $secret_arn }], 'web task receives only its own secret';
    is_deeply $definitions->{worker}->{containerDefinitions}->[0]->{secrets},
      [{ name => 'EMAIL_KEY', valueFrom => $other_arn }, { name => 'WORKER_PASSWORD', valueFrom => $secret_arn }],
      'worker retains its own environment names';
    is_deeply $definitions->{other}->{containerDefinitions}->[0]->{secrets}, [], 'task without secrets receives none';

    my $statement = {
      Effect   => 'Allow',
      Action   => 'secretsmanager:GetSecretValue',
      Resource => [ sort ($secret_arn, $other_arn) ],
    };

    is_deeply App::FargateStack::Builder::IAM::create_fargate_policy($builder)->{Statement},
      [$statement], 'execution policy includes distinct ARNs across all tasks';
    is_deeply App::FargateStack::Builder::IAM::create_fargate_task_policy($builder)->{Statement},
      [$statement], 'task policy includes same distinct ARNs';

    # Earlier versions saved host_port with container_port.
    my $web = $builder->{config}->{tasks}->{web};
    my $type = $web->{type};
    $web->{type} = 'http';

    foreach my $ports ( { container_port => 80, host_port => 80 }, { port => 80 }, {} ) {
      delete @{$web}{qw(container_port port host_port)};
      @{$web}{ keys %{$ports} } = values %{$ports};

      App::FargateStack::Builder::TaskDefinition::create_taskdef_files($builder);

      is $web->{container_port}, 80, 'container_port saved';
      ok !exists $web->{$_}, "$_ not saved" foreach qw(port host_port);
    }

    $web->{container_port} = 8080;
    App::FargateStack::Builder::TaskDefinition::create_taskdef_files($builder);
    is_deeply $builder->{definitions}->{web}->{containerDefinitions}->[0]->{portMappings},
      [ { protocol => 'tcp', containerPort => 8080, hostPort => 8080 } ], 'container_port can be changed';
    delete $web->{container_port};
    $web->{type} = $type;

    $builder->{config}->{efs} = { name => 'site-data' };
    $builder->{config}->{tasks}->{web}->{efs} = { mount_point => '/mnt/site' };
    $builder->{dryrun} = 1;

    delete $definitions->{web};
    App::FargateStack::Builder::TaskDefinition::create_taskdef_files($builder);

    ok !exists $definitions->{web}, 'plan defers definition without real EFS ID';
    ok !$builder->get_taskdef_status->{web}, 'deferred definition marked for registration';
    is_deeply App::FargateStack::Builder::IAM::create_fargate_policy($builder)->{Statement},
      [$statement], 'deferred task still contributes secret permissions';

    delete $builder->{config}->{efs};
    delete $builder->{config}->{tasks}->{web}->{efs};
    $builder->{dryrun} = 0;

    delete $builder->{config}->{tasks}->{worker}->{secrets};
    App::FargateStack::Builder::TaskDefinition::create_taskdef_files($builder);

    $statement->{Resource} = [$secret_arn];
    is_deeply App::FargateStack::Builder::IAM::create_fargate_policy($builder)->{Statement},
      [$statement], 'removed ARN is not carried forward';

    delete $builder->{config}->{tasks}->{web}->{secrets};
    App::FargateStack::Builder::TaskDefinition::create_taskdef_files($builder);

    is_deeply $builder->get_secrets, [], 'aggregation reset when no tasks have secrets';
    $builder->{config}->{tasks}->{web}->{efs} = { id => $fs_id };

    is_deeply App::FargateStack::Builder::IAM::create_fargate_policy($builder)->{Statement},
      [], 'execution policy has no empty secret statement or unused EFS permissions';
    ok !App::FargateStack::Builder::IAM::create_fargate_task_policy($builder), 'empty task policy can be removed';
    is scalar @calls, $before, 'repeated builds preserve cached ARN lookup';
  };
}

done_testing;

1;
