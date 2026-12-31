package App::FargateStack::Builder::TaskDefinition;

use strict;
use warnings;

use App::FargateStack::Constants;
use App::FargateStack::Builder::Utils qw(log_die backend_port is_ecr_image);
use CLI::Simple::Utils qw(choose);
use Carp;
use Data::Dumper;
use English qw(-no_match_vars);
use File::Basename qw(basename fileparse);
use Data::Compare;
use List::Util qw(any uniq);
use JSON;
use Text::ParseWords qw(shellwords);

use Role::Tiny;

########################################################################
# Task definition families and EventBridge rules are named after the
# task, and are shared by all stacks in the account and region. The
# execution role identifies the stack that registered a definition.
########################################################################
sub owns_task_definition {
########################################################################
  my ( $self, $taskdef ) = @_;

  my $role_name = ( $self->get_config->{role} // {} )->{name} // $self->create_default( 'role-name', 'ecs' );

  return basename( $taskdef->{executionRoleArn} // q{} ) eq $role_name;
}

########################################################################
sub check_name_conflicts {
########################################################################
  my ( $self, @task_names ) = @_;

  my $tasks = $self->get_config->{tasks};
  my $ecs   = $self->fetch_ecs;
  my @conflicts;

  foreach my $task_name ( @task_names ? @task_names : sort keys %{$tasks} ) {
    my $task   = $tasks->{$task_name};
    my $family = $task->{family} // $task_name;

    # An error here usually means that the family does not exist.
    my $taskdef = $ecs->describe_task_definition( $family, 'taskDefinition' );

    push @conflicts,
      sprintf 'task definition family [%s] is used by another stack (role [%s]); rename the task or set its family',
      $family, basename( $taskdef->{executionRoleArn} // q{-} )
      if $taskdef && !$self->owns_task_definition($taskdef);

    next
      if !$task->{schedule};

    my $cluster = $self->rule_cluster_conflict($task_name);

    push @conflicts, sprintf 'schedule of task [%s] is used by another stack (cluster [%s]); rename the task', $task_name,
      $cluster
      if $cluster;
  }

  return $TRUE
    if !@conflicts;

  my $message = join "\n", map {"ERROR: $_"} @conflicts;

  croak "$message\nUse --force to continue anyway"
    if !$self->get_dryrun && !$self->get_force;

  $self->log_error($message);

  return $FALSE;
}

########################################################################
sub register_task_definition {
########################################################################
  my ( $self, $task_name ) = @_;

  my ( $config, $tasks, $dryrun ) = $self->common_args(qw(config tasks dryrun));

  my $ecs = $self->get_ecs;

  my $family = $tasks->{$task_name}->{family};

  my $definitions = $ecs->list_task_definitions( $family, 'taskDefinitionArns' );
  $ecs->check_result( message => 'ERROR: could not list task definitions for: [%s]', $family );

  my @task_definitions = map { $_->[0] }
    sort { $a->[1] <=> $b->[1] }
    map { [ $_, /:(\d+)$/ ? $1 : 0 ] } grep {m{/\Q$family\E:\d+\z}xsm} @{ $definitions // [] };

  my $registered = $FALSE;

  if ( $self->taskdef_has_changed($task_name) || !@task_definitions ) {
    my $taskdef = @task_definitions ? $task_definitions[-1] : "arn:???/$task_name";

    if ( $taskdef =~ /:(\d+)$/xsm ) {
      my $version = $1 + 1;

      $taskdef =~ s/\d+$/$version/xsm;
    }

    $self->inc_required_resources(
      task => [
        sub {
          my ($dryrun) = @_;

          return $taskdef
            if $taskdef !~ /[?]/xsm;

          return $dryrun ? $taskdef : $tasks->{$task_name}->{arn};
        }
      ]
    );

    my $task_definition = sprintf 'taskdef-%s.json', $task_name;

    $self->log_warn(
      'register-task-definition: task definition for [%s] has changed or is not registered...will be registered...%s',
      $task_name, $dryrun );

    if ( !$dryrun ) {
      $self->log_warn( 'register-task-definition: registering task definition [%s]...', $task_name );

      my $result = $ecs->register_task_definition($task_definition);

      log_die( $self, "ERROR: unable to register task definition: [%s]\n%s", $task_definition, $ecs->get_error )
        if !$result;

      $tasks->{$task_name}->{arn} = $result->{taskDefinition}->{taskDefinitionArn};
      $registered = $TRUE;

    }
  }
  else {
    $self->log_info( 'register-task-definition: task definition for: [%s] has not changed...skipping', $task_name );

    $tasks->{$task_name}->{arn} = $task_definitions[-1];

    $self->inc_existing_resources( task => [ $task_definitions[-1] ] );
  }

  if ( !is_ecr_image( $tasks->{$task_name}->{image} ) ) {
    # A digest recorded for a previous ECR image does not apply.
    delete $tasks->{$task_name}->{image_digest};
  }
  elsif ( $registered || !$tasks->{$task_name}->{image_digest} ) {
    # update image digest in configuration
    my $latest_image  = $self->get_latest_image($task_name);
    my $latest_digest = $latest_image->{imageDigest};

    if ( !$latest_digest ) {
      $self->log_error('register-task-definition: unable to retrieve image digest...did you push it to ECR?');
    }
    else {
      $self->log_warn( 'register-task-definition: updating image digest in config: [%s]', $latest_digest );
      $tasks->{$task_name}->{image_digest} = $latest_digest;
    }
  }

  return;
}

########################################################################
sub taskdef_has_changed { goto &taskdef_status; }
########################################################################

########################################################################
sub taskdef_status {
########################################################################
  my ( $self, $task, $action ) = @_;

  $action //= 'status';

  my $taskdef = "taskdef-$task.json";

  my ( $name, $path, $ext ) = fileparse( $taskdef, qr/[.][^.]+$/xsm );

  return !$self->get_taskdef_status->{$task};
}

########################################################################
sub create_role_arn {
########################################################################
  my ( $self, $role_name ) = @_;

  return sprintf 'arn:aws:iam::%s:role/%s', $self->get_account, $role_name;
}

########################################################################
sub define_port_mapping {
########################################################################
  my ( $task, $type ) = @_;

  return
    if !$type || $type !~ /^http/xsm;

  my $port = backend_port($task);

  return [
    { protocol      => 'tcp',
      containerPort => $port,
      hostPort      => $port,
    }
  ];
}

########################################################################
sub define_task_size {
########################################################################
  my ( $task, $type ) = @_;

  my ( $cpu, $memory, $size ) = @{$task}{qw(cpu memory size)};

  croak sprintf 'ERROR: unknown profile: [%s], valid profiles: [%s]', $size, join q{,}, sort keys %ECS_TASK_PROFILES
    if defined $size && !$ECS_TASK_PROFILES{$size};

  # An explicit CPU and memory setting does not need a profile.
  if ( !defined $size && !( defined $cpu && defined $memory ) ) {
    my $logical_type = choose {
      return 'web'    if $type =~ /http/xsm;
      return 'daemon' if $type eq 'daemon';
      return 'job'    if $type eq 'task' && $task->{schedule};
      return 'task';
    };

    $size = $ECS_TASK_PROFILE_TYPES{$logical_type};
    $task->{size} = $size;
  }

  return ( $cpu, $memory )
    if !defined $size;

  my $profile = $ECS_TASK_PROFILES{$size};

  if ( defined $cpu && defined $memory ) {
    croak sprintf
      "ERROR: size [%s] is cpu: %s, memory: %s, but the task specifies cpu: %s, memory: %s\nRemove size to use cpu and memory, or remove cpu and memory to use size",
      $size, @{$profile}{qw(cpu memory)}, $cpu, $memory
      if $cpu ne $profile->{cpu} || $memory ne $profile->{memory};

    # Earlier versions saved the values of the profile. Remove them, so
    # that changing size is effective.
    delete @{$task}{qw(cpu memory)};
  }

  return ( $cpu // $profile->{cpu}, $memory // $profile->{memory}, $size );
}

########################################################################
sub create_taskdef_files {
########################################################################
  my ($self) = @_;

  my ( $config, $services ) = $self->common_args(qw(config tasks));

  my @resolved_secrets;

  foreach my $task_name ( keys %{$services} ) {
    my $task = $services->{$task_name};

    $task->{type} //= 'task';

    my $type = $task->{type};

    # -- port mappings --
    my $portMapping = define_port_mapping( $task, $type );

    if ($portMapping) {
      $task->{container_port} = $portMapping->[0]->{containerPort};

      # The ports agree, so container_port is sufficient. Earlier versions
      # saved host_port. Remove it, so that changing container_port is effective.
      delete @{$task}{qw(port host_port)};
    }

    # -- log group/stream prefix --
    #
    # Note: the default log group name was set earlier...and task will
    # be updated when (and if) we create the log group...
    my $log_group = $config->{log_group}->{name};

    my $stream_prefix = $config->{app}->{name};

    # -- image name --
    my $image = $self->resolve_image_name( $task->{image} );

    # -- environment --
    my @environment
      = map { { name => $_, value => $task->{environment}->{$_} } } keys %{ $task->{environment} // {} };

    # -- task name/family  --
    my ( $name, $family ) = @{$task}{qw(name family)};
    $task->{name}   //= $task_name;
    $task->{family} //= $task_name;

    # -- task size --
    my ( $cpu, $memory ) = define_task_size( $task, $type );

    # -- secrets (from App::Fargate::Builder::Secrets)
    my $secrets = $self->add_secrets($task) // [];
    push @resolved_secrets, @{$secrets};

    # A planned filesystem has no ID until apply. Do not emit an invalid
    # task definition or lose this task's resolved secrets.
    if ( $task->{efs}
      && !$task->{efs}->{id}
      && $config->{efs}
      && !$config->{efs}->{id}
      && $self->get_dryrun ) {
      my $status = $self->get_taskdef_status // {};
      $status->{$task_name} = $FALSE;
      $self->set_taskdef_status($status);
      $self->log_info( 'task: [%s] task definition deferred until EFS is provisioned', $task_name );
      next;
    }

    # -- efs mounts --
    my ( $volumes, $mount_points ) = $self->add_volumes($task);

    my $role_name      = $config->{role}->{name}      // $self->create_default( 'role-name', 'ecs' );
    my $task_role_name = $config->{task_role}->{name} // $self->create_default( 'role-name', 'task' );

    # Note that we create the role ARNs rather than taking them from
    # the config. This is because we create the task definition before
    # we actually create the roles. The role ARN is determistic...so
    # why not?

    my $command = task_command( $self, $task_name );

    my $taskdef = {
      executionRoleArn     => $self->create_role_arn($role_name),
      taskRoleArn          => $self->create_role_arn($task_role_name),
      memory               => "$memory",
      containerDefinitions => [
        { logConfiguration => {
            options => {
              'awslogs-region'        => $config->{region},
              'awslogs-stream-prefix' => $stream_prefix,
              'awslogs-group'         => $log_group
            },
            logDriver => q{awslogs}
          },
          environment  => \@environment,
          secrets      => $secrets,
          portMappings => $portMapping // [],
          essential    => JSON::true,
          name         => $task->{name},
          $command ? ( command => $command ) : (),
          image       => $image,
          mountPoints => $mount_points // [],
        }
      ],
      cpu                     => "$cpu",
      requiresCompatibilities => [q{FARGATE}],
      networkMode             => q{awsvpc},
      family                  => $task->{family},
      volumes                 => $volumes // [],

    };

    $self->log_trace( sub { return Dumper( [ taskdef => $taskdef ] ); } );

    $self->write_taskdef( $task_name, $taskdef );
  }

  # Rebuild the shared IAM input from all task definitions on every pass.
  $self->set_secrets( \@resolved_secrets );

  return $TRUE;
}

########################################################################
# ECS takes a list of arguments. A string is split into one, following a
# shell's rules for quotes, but no shell runs. A list is used as it is.
########################################################################
sub task_command {
########################################################################
  my ( $self, $task_name ) = @_;

  my $command = $self->get_config->{tasks}->{$task_name}->{command};

  return
    if !defined $command || $command eq q{};

  my @args = choose {
    return shellwords($command)
      if !ref $command;

    return @{$command}
      if ref $command eq 'ARRAY';

    return;
  };

  # shellwords returns nothing if a quote is not closed
  log_die( $self, 'ERROR: invalid command for task [%s]: use a string with matching quotes or a list of strings', $task_name )
    if !@args || any { !defined || ref } @args;

  # ECS rejects numbers
  return [ map {"$_"} @args ];
}

########################################################################
sub write_taskdef {
########################################################################
  my ( $self, $task_name, $taskdef ) = @_;

  my $config = $self->get_config;

  my $taskdef_file = sprintf 'taskdef-%s.json', $task_name;

  $self->compare_task_definition( $task_name, $taskdef );

  $self->log_info( 'task: [%s] saving task definition file...[%s]', $task_name, $taskdef_file );

  open my $fh, '>', $taskdef_file
    or croak "could not open $taskdef_file for writing\n";

  print {$fh} JSON->new->pretty->encode($taskdef);

  close $fh;

  return;
}

########################################################################
# The definition registered in AWS decides if there is a change. The
# local taskdef file is only the input for the next registration.
########################################################################
sub compare_task_definition {
########################################################################
  my ( $self, $task_name, $taskdef ) = @_;

  my $config = $self->get_config;

  my $ecs            = $self->get_ecs;
  my $task           = $config->{tasks}->{$task_name};
  my $taskdef_status = $self->get_taskdef_status // {};

  my $current_taskdef = $ecs->describe_task_definition( $task->{family} // $task_name, 'taskDefinition' );

  if ( !$current_taskdef ) {
    $taskdef_status->{$task_name} = $FALSE;
    $self->set_taskdef_status($taskdef_status);
    return;
  }

  $config->{tasks}->{$task_name}->{arn} = $current_taskdef->{taskDefinitionArn};

  my $status = $TRUE;

  foreach my $k ( keys %{$taskdef} ) {
    next if $k eq 'containerDefinitions';

    if ( ref( $current_taskdef->{$k} ) eq 'ARRAY' ) {
      next if array_compare( $taskdef->{$k}, $current_taskdef->{$k} );
    }
    else {
      next if Compare( $taskdef->{$k}, $current_taskdef->{$k} );
    }

    $self->log_warn( 'task: [%s] %s changed...forces new task definition', $task_name, $k );

    $self->log_trace(
      sub {
        return Dumper(
          [ taskdef      => $taskdef->{$k},
            "current_$k" => $current_taskdef->{$k},
            current      => $current_taskdef
          ]
        );
      }
    );

    $self->display_diffs( $current_taskdef->{$k}, $taskdef->{$k}, { title => $k } );

    $status = $FALSE;
  }

  my $containerDefinitions = $taskdef->{containerDefinitions}->[0];

  my @keys_to_check = (
    qw(
      mountPoints
      portMappings
      command
      environment
      image
      name
      secrets), keys %{$containerDefinitions}
  );

  foreach my $k ( uniq @keys_to_check ) {
    my $current_elem = $current_taskdef->{containerDefinitions}->[0]->{$k};
    if ( ref($current_elem) eq 'ARRAY' ) {
      next if array_compare( $current_elem, $containerDefinitions->{$k} );
    }
    else {
      next if Compare( $containerDefinitions->{$k}, $current_elem );
    }

    $self->log_warn( 'task: [%s] %s changed...forces new task definition', $task_name, $k );

    $self->display_diffs( $current_elem, $containerDefinitions->{$k}, { title => $k } );

    $status = $FALSE;
  }

  $taskdef_status->{$task_name} = $status;

  $self->set_taskdef_status($taskdef_status);

  return;
}

########################################################################
sub array_compare {
########################################################################
  my ( $array1, $array2 ) = @_;

  return $FALSE
    if $array1 && !$array2;

  return $FALSE
    if !$array1 && $array2;

  return $FALSE
    if @{$array1} != @{$array2};

  my $json = JSON->new->canonical;

  my $array1_sorted = join q{}, sort map { ref $_ ? $json->encode($_) : $_ } @{$array1};

  my $array2_sorted = join q{}, sort map { ref $_ ? $json->encode($_) : $_ } @{$array2};

  return $array1_sorted eq $array2_sorted;
}

1;
