package App::FargateStack;

########################################################################
# Copyright (C) 2026, TBC Development Group, LLC All rights reserved.  #
# This is free software and may be modified or redistributed under the #
# same terms as Perl itself.                                           #
#                                                                      #
# Repository: https://github.com/rlauer6/App-FargateStack                   #
########################################################################

use strict;
use warnings;

use App::FargateStack::Builder::Utils qw(format_ecs_timestamp dmp confirm is_ecr_image);
use App::FargateStack::Constants;
use App::FargateStack::Checker ();
use App::FargateStack::Pod;
use Carp;
use CLI::Simple;
use CLI::Simple::Utils qw(choose slurp slurp_json);
use CLI::Simple::Constants qw(:booleans :chars %LOG_LEVELS);
use Cwd qw(realpath);
use Data::Dumper;
use Date::Parse qw(str2time);
use English qw(no_match_vars);
use File::Basename qw(basename fileparse);
use List::Util qw(none any);
use Log::Log4perl;
use Pod::Usage;
use Scalar::Util qw(reftype looks_like_number);
use JSON ();
use Text::ASCIITable::EasyTable;
use Term::ANSIColor;
use YAML qw(LoadFile);

use Role::Tiny::With;

# command methods
with 'App::FargateStack::Init';
with 'App::FargateStack::Logs';
with 'App::FargateStack::Image';
with 'App::FargateStack::Route53';
with 'App::FargateStack::CloudTrail';
with 'App::FargateStack::CreateStack';
with 'App::FargateStack::Autoscaling';

with 'App::BenchmarkRole';

# builder methods
with 'App::FargateStack::Builder';
with 'App::FargateStack::Builder::Autoscaling';
with 'App::FargateStack::Builder::IAM';
with 'App::FargateStack::Builder::Certificate';
with 'App::FargateStack::Builder::Events';
with 'App::FargateStack::Builder::EFS';
with 'App::FargateStack::Builder::HTTPService';
with 'App::FargateStack::Builder::Cluster';
with 'App::FargateStack::Builder::LogGroup';
with 'App::FargateStack::Builder::SecurityGroup';
with 'App::FargateStack::Builder::Secrets';
with 'App::FargateStack::Builder::Service';
with 'App::FargateStack::Builder::S3Bucket';
with 'App::FargateStack::Builder::SQSQueue';
with 'App::FargateStack::Builder::TaskDefinition';
with 'App::FargateStack::Builder::Utils';
with 'App::FargateStack::Builder::WafV2';

our $VERSION = '1.1.2';

use parent qw(CLI::Simple);

__PACKAGE__->use_log4perl( config => $LOG4PERL_CONF, log_level => 'info' );

caller or exit __PACKAGE__->main;

########################################################################
sub init_logger {
########################################################################
  my ($self) = @_;

  my $color = $self->get_color // $TRUE;
  $self->set_color($color);

  return $self->SUPER::init_logger;
}

########################################################################
sub show_config {
########################################################################
  my ($self) = @_;

  my $config = $self->get_config;

  my $subnets = $self->get_subnets;

  my $dryrun = $self->command eq 'plan' ? '(dryrun)' : $self->get_dryrun;

  $self->section_break;

  $self->log_info( '           account: [%s]', $self->get_account );
  $self->log_info( '           profile: [%s]', $self->get_profile // q{-} );
  $self->log_info( '    profile source: [%s]', $self->get_profile_source );
  $self->log_info( '            region: [%s]', $self->get_region );
  $self->section_break;

  my $route53_source = $self->get_route53_source // q{-};

  # the profile in the configuration file is not used with these
  my $route53_profile = $route53_source =~ /\AAWS_ROUTE53_/xsm ? undef : $config->{route53}->{profile};

  $self->log_info( '   route53 profile: [%s]', $route53_profile // q{-} );
  $self->log_info( '    route53 source: [%s]', $route53_source );
  $self->log_info( '   route53 zone_id: [%s]', $config->{route53}->{zone_id} // q{-} );
  $self->section_break;

  $self->log_info( '          app name: [%s]', $config->{app}->{name} );
  $self->log_info( '       app version: [%s]', $config->{app}->{version} // q{-} );
  $self->log_info( '     https service: [%s]', $self->get_http           // q{-} );
  $self->log_info( '  scheduled events: [%s]', $self->has_events ? 'yes' : 'no' );
  $self->section_break;

  $self->log_info( '    subnets in VPC: [%s]', $config->{vpc_id} );
  $self->log_info( '            public: [%s]', join q{,}, @{ $subnets->{public}  || [] } );
  $self->log_info( '           private: [%s]', join q{,}, @{ $subnets->{private} || [] } );
  $self->section_break;

  $self->log_info( '            config: [%s]', $self->get_config_name );
  $self->log_info( '         log level: [%s]', $self->get_log_level // 'info' );
  $self->log_info( '             cache: [%s]', $self->get_cache ? 'enabled' : 'disabled' );
  $self->log_warn( '     update config: [%s]', $self->get_update ? 'yes' : 'no' );
  $self->log_warn( '            dryrun: [%s]', $dryrun           ? 'yes' : 'no' );

  return;
}

########################################################################
sub check_service_name {
########################################################################
  my ( $self, $service_name ) = @_;

  my $tasks = $self->common_args('tasks');

  my @services = sort grep { ( $tasks->{$_}->{type} // q{} ) =~ /\A(?:daemon|https?)\z/xsm } keys %{$tasks};

  die "ERROR: no services defined in configuration\n"
    if !@services;

  # Never fall back to a different service when a name was given.
  if ( defined $service_name && length $service_name ) {
    return $service_name
      if any { $_ eq $service_name } @services;

    die sprintf "ERROR: no service named [%s] in configuration; services: [%s]\n", $service_name, join q{, }, @services;
  }

  die sprintf "ERROR: more than one service in configuration; specify one of: [%s]\n", join q{, }, @services
    if @services > 1;

  return $services[0];
}

########################################################################
sub cmd_state {
########################################################################
  my ( $self, @args ) = @_;

  my ($config_name) = $self->get_args;

  my $options = $self->fetch_option_defaults;

  my $defaults_file = '.fargatestack/defaults.json';

  if ($config_name) {
    my ( $name, $path, $ext ) = fileparse( $config_name, qr/[.][^.]+$/xsm );

    $path = realpath($path);

    my $fqp = sprintf '%s/%s%s', $path, $name, $ext || '.yml';

    die sprintf "ERROR: file not found: [%s]\n", $fqp
      if !-s $fqp;

    $options->{config} = $fqp;

    $self->write_json_file( $defaults_file, $options );
    $config_name = $name;
  }
  elsif ( defined $options->{config} ) {
    ($config_name) = fileparse( $options->{config}, qr/[.][^.]+$/xsm );
  }

  # the file may have been removed since it was used
  my $config = defined $options->{config} && -s $options->{config} ? LoadFile( $options->{config} ) : {};

  my $data = [
    { Config        => $options->{config},
      Profile       => $config->{profile},
      'DNS Profile' => ( $config->{route53} // {} )->{profile},
      Region        => $config->{region},
    }
  ];

  my @columns = ( 'Config', 'Profile', 'DNS Profile', 'Region' );

  print {*STDOUT} easy_table(
    table_options => { headingText => sprintf 'Current Defaults: %s', $config_name // q{-} },
    columns       => \@columns,
    data          => $data,
  );

  return $SUCCESS;
}

########################################################################
sub cmd_show {
########################################################################
  my ( $self, @args ) = @_;

  my ($command) = $self->get_args;

  my %sub_commands = ( 'cloudtrail-events' => \&cmd_cloudtrail_events, );

  die sprintf "ERROR: not a valid command. Must be one of: \n\t%s\n", join "\n\t", keys %sub_commands
    if !$sub_commands{$command};

  return $sub_commands{$command}->($self);
}

########################################################################
sub cmd_service_status {
########################################################################
  my ( $self, @args ) = @_;

  my $service_name = $self->check_service_name( @args, $self->get_args );

  my ( $cluster, $tasks ) = $self->common_args(qw(cluster tasks));

  my $cluster_name = $cluster->{name};

  $self->verify_service($service_name);

  require Text::Wrap;
  Text::Wrap->import('wrap');

  {
    ## no critic
    no warnings 'once';
    $Text::Wrap::columns = 100;
  }

  my $ecs = $self->fetch_ecs;

  my $services = $ecs->describe_services(
    cluster_name => $cluster_name,
    service_name => $service_name,
    query        => 'services',
  );

  my ($result) = @{ $services // [] };

  log_die( $self, "ERROR: could not describe service [%s]\n%s", $service_name, $self->get_ecs->get_error )
    if !$result;

  my ( $running_count, $desired_count, $status, $pending_count, $events, $task_definition_arn )
    = @{$result}{qw(runningCount desiredCount status pendingCount events taskDefinition)};

  $pending_count //= q{-};

  $status = $self->maybe_color( $status eq 'ACTIVE' ? $BRIGHT_GREEN : $BRIGHT_YELLOW => $status );

  my $title = sprintf "Service:[%s]\n", $self->maybe_color( $BRIGHT_WHITE => $service_name );

  $title .= sprintf "Status:[%s] Running:[%s] Pending:[%s] Desired:[%s]\n",
    $status,
    $self->maybe_color( $GREEN        => $running_count ),
    $self->maybe_color( $YELLOW       => $pending_count ),
    $self->maybe_color( $BRIGHT_WHITE => $desired_count );

  $title .= sprintf 'Task Definition: [%s]', $self->maybe_color( $BRIGHT_WHITE => $task_definition_arn );

  my @events = grep {defined} @{ $result->{events} }[ 0 .. ( $self->get_max_events - 1 ) ];

  my @data = map { { 'Time' => format_ecs_timestamp( $_->{createdAt} ), Event => wrap( q{}, q{}, $_->{message} ) } } @events;

  print {*STDOUT} easy_table(
    table_options => { headingText => $title, allowANSI => $TRUE },
    data          => \@data,
    columns       => [qw(Time Event)],
  );

  $self->display_task_status($service_name);

  return $SUCCESS;
}

########################################################################
sub display_task_status {
########################################################################
  my ( $self, $service_name ) = @_;

  my $ecs = $self->fetch_ecs;

  my $cluster_name = $self->get_config->{cluster}->{name};

  my $task_arns = $ecs->list_tasks( $cluster_name, 'taskArns' );
  $ecs->check_result( message => 'ERROR: could not list tasks for cluster: [%s]', $cluster_name );

  return
    if !@{$task_arns};

  $task_arns = [ map { basename($_) } @{$task_arns} ];

  my $service_tasks = $ecs->describe_tasks( $cluster_name, $task_arns, 'tasks' );
  $ecs->check_result( message => 'ERROR: Could not describe tasks: [%s]', join q{,}, @{$task_arns} );

  my $group         = sprintf 'service:%s', $service_name;
  my @service_tasks = grep { ( $_->{group} // q{} ) eq $group } @{ $service_tasks // [] };

  $self->log_debug( sub { return Dumper( [ service_tasks => \@service_tasks ] ) } );

  my @data;

  foreach my $task (@service_tasks) {
    my ( $task_definition_arn, $started_at, $last_status ) = @{$task}{qw(taskDefinitionArn startedAt lastStatus)};
    my $image_digest = $task->{containers}->[0]->{imageDigest} // q{};

    my $short_image_digest        = abbrev( $image_digest, 16 );
    my $short_task_definition_arn = ( split m{/}xsm, $task_definition_arn )[-1];

    my $latest_task_definition_arn = $self->get_latest_task_definition($service_name);

    my $latest_image_digest;
    $latest_image_digest = ( $self->get_latest_image($service_name) // {} )->{imageDigest}
      if is_ecr_image( $self->get_config->{tasks}->{$service_name}->{image} );

    $last_status = $self->maybe_color( $last_status eq 'RUNNING' ? $GREEN : $YELLOW => $last_status );

    $self->log_debug(
      sub {
        return Dumper(
          [ task                => $task,
            latest_image_digest => $latest_image_digest
          ]
        );
      }
    );

    my $task_definition_status = choose {
      return $self->maybe_color( $GREEN => 'Current' )
        if $task_definition_arn eq $latest_task_definition_arn;

      return $self->maybe_color( $RED => ( split m{/}xsm, $latest_task_definition_arn )[-1] );
    };

    $image_digest //= q{};

    my $image_digest_status = choose {
      return q{-}
        if !defined $latest_image_digest;

      return $self->maybe_color( $GREEN => 'Current' )
        if $image_digest eq $latest_image_digest;

      return $self->maybe_color( $RED => abbrev( $latest_image_digest, 16 ) );
    };

    push @data,
      {
      'Started At'             => format_ecs_timestamp($started_at),
      'Status'                 => $last_status,
      'Task Definition'        => $short_task_definition_arn,
      'Task Definition Status' => $task_definition_status,
      'Image Digest'           => $short_image_digest,
      'Image Status'           => $image_digest_status,
      };
  }

  print {*STDOUT} "\n\n",
    easy_table(
    table_options => { headingText => 'Task Status', allowANSI => $TRUE },
    data          => \@data,
    columns       => [ 'Started At', 'Status', 'Task Definition', 'Task Definition Status', 'Image Digest', 'Image Status' ],
    );

  return;
}

########################################################################
sub get_default_task_name {
########################################################################
  my ( $self, $type, $filter ) = @_;

  $type //= $EMPTY;

  my $tasks = $self->common_args('tasks');

  my ($task_name) = $self->get_args;
  $task_name //= $EMPTY;

  if ($task_name) {
    return $task_name
      if !$type && $tasks->{$task_name};

    return $task_name
      if $tasks->{$task_name} && $tasks->{$task_name}->{type} eq $type;
  }

  my @task_names = keys %{$tasks};

  if ($type) {
    @task_names = grep { $tasks->{$_}->{type} eq $type } @task_names;
  }

  return
    if @task_names != 1;

  return $task_names[0]
    if !$filter;

  @task_names = grep { defined $tasks->{$_}->{$filter} } @task_names;

  return $task_names[1] ? $EMPTY : $task_name;
}

########################################################################
sub cmd_run_task {
########################################################################
  my ($self) = @_;

  my ( $config, $tasks, $dryrun, $cluster, $security_groups )
    = $self->common_args(qw(config tasks dryrun cluster security_groups));

  my $task_name = $self->get_default_task_name('task');

  die sprintf "usage: %s run-task task-name\n", $ENV{SCRIPT_NAME}
    if !$task_name;

  my $task = $tasks->{$task_name};

  log_die( $self, "ERROR: no such task [%s] defined in config\n", $task_name )
    if !$task;

  log_die( $self, "ERROR: [%s] is not a task\n", $task_name )
    if $task->{type} ne 'task';

  my $subnet_id = $self->get_subnet_id;
  my $is_public = $FALSE;

  if ( !$subnet_id ) {
    my @subnets = @{ $self->get_subnets->{private} // [] };

    croak 'ERROR: no private subnet available; specify a public --subnet-id to opt in to public IP assignment'
      if !@subnets;

    $subnet_id = $subnets[0];
  }
  elsif ( any { $subnet_id eq $_ } @{ $self->get_subnets->{public} // [] } ) {
    $self->log_warn( 'run-task: subnet-id: [%s] is in a public subnet...consider running your jobs in a private subnet',
      $subnet_id );
    $is_public = $TRUE;
  }
  elsif ( none { $subnet_id eq $_ } @{ $self->get_subnets->{private} // [] } ) {
    log_die( $self, 'subnet: [%s] is not in a public or private subnet in this VPC.', $subnet_id );
  }

  my $network_configuration = {
    awsvpcConfiguration => {
      subnets        => [$subnet_id],
      securityGroups => [ $security_groups->{fargate}->{group_id} ],
      assignPublicIp => $is_public ? 'ENABLED' : 'DISABLED',
    }
  };

  $self->check_name_conflicts($task_name);

  # check for latest image...
  $self->check_latest_image($task_name);

  # this may be null if we are in dryrun mode and the config has not been updated
  my $cluster_name
    = $dryrun && !$cluster->{name}
    ? sprintf '%s-cluster', $config->{app}->{name}
    : $cluster->{name};

  $self->log_warn( 'run-task: cluster: [%s] launching task: [%s] in subnet: [%s]...%s',
    $cluster_name, $task_name, $subnet_id, $dryrun );

  $self->log_trace( sub { return Dumper( [ awsvpcConfiguration => $network_configuration ] ); } );

  return $SUCCESS
    if $dryrun;

  log_die( $self, 'run-task: cluster has not been created yet...run "apply" first' )
    if !$cluster_name;

  my $ecs = $self->fetch_ecs;

  my $result = $self->get_ecs->run_task(
    cluster               => $cluster->{name},
    task_definition       => $task->{family} // $task_name,
    network_configuration => $network_configuration,
  );

  log_die( $self, "ERROR: could not run task [%s]\n%s\n", $task_name, $self->get_ecs->get_error )
    if !$result;

  my @failures = @{ $result->{failures} // [] };

  log_die( $self, 'ERROR: task failed to launch: %s', Dumper( \@failures ) )
    if @failures;

  ($tasks) = @{ $result->{tasks} // [] };

  my $task_arn = $tasks && $tasks->{taskArn};

  log_die( $self, 'ERROR: run-task did not return a task ARN' )
    if !$task_arn;

  my $should_wait = $self->get_wait ? '(waiting)' : $EMPTY;

  $self->log_warn( 'run-task: task [%s] launched. ARN: [%s]...%s', $task_name, $task_arn, $should_wait );

  if ($should_wait) {
    my $poll_limit = $self->get_task_timeout / $DEFAULT_ECS_POLL_TIME;
    my $poll_count = 0;
    my ( $status, $stopped_reason, $exit_code );

    while ( $poll_count++ < $poll_limit ) {

      ( $status, $stopped_reason, $exit_code ) = $self->get_task_status( $cluster_name, $task_arn );

      $self->log_warn( 'run-task: task [%s] status: [%s], exit code:[%s], reason: [%s]',
        $task_name, map { $_ // q{-} } ( $status, $exit_code, $stopped_reason ) );

      last if $status eq 'STOPPED';

      sleep $DEFAULT_ECS_POLL_TIME;
    }

    if ( ( $status // $EMPTY ) ne 'STOPPED' ) {
      $self->log_error( 'run-task: timed out waiting for task [%s] to stop', $task_arn );

      return $FAILURE;
    }

    if ( !defined $exit_code ) {
      $self->log_error( 'run-task: task [%s] stopped without a container exit code', $task_arn );

      return $FAILURE;
    }

    my $log_group = $config->{log_group}->{name};

    # by convention our log groups are named after our app
    my $log_stream = sprintf '%s/%s/%s', $config->{app}->{name}, $task_name, ( split /\//xsm, $task_arn )[-1];

    require App::Logs;

    my $logs = App::Logs->new(
      %{ $self->get_global_options },
      log_group_name  => $log_group,
      log_stream_name => $log_stream
    );

    my $events = $logs->get_log_events();

    if ( !$events ) {
      $self->log_error( "run-task: unable to get logs from log group: [%s], stream: [%s]\n%s",
        $log_group, $log_stream, $logs->get_error );

      return $exit_code || $FAILURE;
    }

    my $token;

    while ($events) {

      foreach my $e ( @{ $events->{events} } ) {

        my ( $timestamp, $message ) = @{$e}{qw(timestamp message)};
        $timestamp = scalar localtime $timestamp / 1000;

        print {*STDOUT} sprintf "%s - %s\n", $timestamp, $message;
      }

      my $next_token = $events->{nextForwardToken};

      last if !$next_token || ( defined $token && $token eq $next_token );

      $token  = $next_token;
      $events = $logs->get_next_log_events($token);
      if ( !$events ) {
        $self->log_error( 'ERROR: could not read next log events for [%s]: %s', $log_stream, $logs->get_error );

        return $exit_code || $FAILURE;
      }
    }

    return $exit_code;
  }

  return $SUCCESS;
}

########################################################################
sub check_latest_image {
########################################################################
  my ( $self, $task_name ) = @_;

  my $tasks = $self->common_args('tasks');

  # There is no recorded digest to compare for images outside of ECR.
  return $TRUE
    if !is_ecr_image( $tasks->{$task_name}->{image} );

  my $latest_image   = $self->get_latest_image($task_name);
  my $latest_digest  = $latest_image->{imageDigest}         // $EMPTY;
  my $current_digest = $tasks->{$task_name}->{image_digest} // $EMPTY;

  if ( $current_digest && $current_digest ne $latest_digest ) {
    $self->log_error('run-task: Recorded digest does not match the configured image!');
    $self->log_error( 'run-task: [%s] != [%s]', $latest_digest, $current_digest );
    $self->log_error('run-task: run "app-fargatestack register-task" to align the configured image with your task');

    log_die( $self, 'run-task: use --force to force service creation or align your task with new image' )
      if !$self->get_force;
  }

  return $TRUE;
}

########################################################################
sub get_task_status {
########################################################################
  my ( $self, $cluster_name, $task_arn ) = @_;

  my $ecs = $self->fetch_ecs;

  my $tasks = $ecs->describe_tasks( $cluster_name, $task_arn, 'tasks' );
  $ecs->check_result( message => 'ERROR: unable to describe task: [%s]', $task_arn );

  my ($task) = @{ $tasks // [] };

  return ('UNKNOWN')
    if !$task;

  my ( $status, $stopped_reason, $containers ) = @{$task}{qw(lastStatus stoppedReason containers)};
  my ($container) = @{ $containers // [] };

  return ( $status, $stopped_reason, $container ? $container->{exitCode} : undef );
}

########################################################################
sub get_default_service_name {
########################################################################
  my ($self) = @_;

  my ($service_name) = $self->get_args;

  return $service_name
    if $service_name;

  my $tasks = $self->get_config->{tasks};

  return grep { $tasks->{$_}->{type} =~ /^(https?|daemon)/xsm } keys %{$tasks};
}

########################################################################
sub cmd_deploy_service {
########################################################################
  my ($self) = @_;

  my $tasks = $self->common_args('tasks');

  my ( $task_name, $desired_count ) = $self->get_args;

  if ( $task_name && looks_like_number $task_name ) {
    $desired_count = $task_name;
    $task_name     = $EMPTY;
  }

  $task_name = $self->check_service_name($task_name);

  if ( !$desired_count || !looks_like_number $desired_count ) {
    $desired_count = $tasks->{$task_name}->{desired_count} // 1;
  }

  $self->check_name_conflicts($task_name);

  $self->log_info('service: checking to see if task and configured image are aligned...');

  $self->check_latest_image($task_name);

  $self->build_service( $task_name, $desired_count );

  return $SUCCESS;
}

########################################################################
sub check_task {
########################################################################
  my ( $self, $task_name, $warn ) = @_;

  my $level = $warn ? 'warn' : 'die';

  my $config = $self->get_config;

  return $TRUE
    if $task_name && $config->{tasks}->{$task_name};

  log_die( $self, 'ERROR:  no such task [%s] defined in config', $task_name )
    if $level eq 'die';

  $self->get_logger->warn( 'WARNING: no such task [%s] defined in config...trying anyway  ¯\_(ツ)_/¯', $task_name );

  return;
}

########################################################################
sub cmd_remove_service {
########################################################################
  my ($self) = @_;

  my ( $task_name, $err ) = $self->get_default_service_name();

  die sprintf "usage: %s remove-service task-name\n", $ENV{SCRIPT_NAME}
    if !$task_name || $err;

  my ( $config, $cluster, $dryrun ) = $self->common_args(qw(config cluster dryrun));

  my $cluster_name = $cluster->{name};

  $self->verify_service($task_name);

  $self->check_task( $task_name, 'warn' );

  $self->log_warn( 'remove-service: task [%s] will be deleted...%s', $task_name, $dryrun );

  return $SUCCESS
    if $dryrun;

  my $ecs = $self->fetch_ecs;

  my $result = $ecs->delete_service( $cluster->{name}, $task_name );
  $ecs->check_result( message => 'ERROR: could not stop service %s', $task_name );

  return $SUCCESS;
}

########################################################################
sub verify_service {
########################################################################
  my ( $self, $service_name ) = @_;

  my ( $cluster, $config ) = $self->common_args(qw(cluster config));

  my $cluster_name //= $cluster->{name};

  my $ecs = $self->fetch_ecs;

  my $services = $ecs->list_services( $cluster_name, 'serviceArns' );

  die sprintf "ERROR: could not list services for cluster: [%s]\n%s", $cluster_name, $ecs->get_error
    if !$services;

  die sprintf "ERROR: no services running in cluster: [%s]\n", $cluster_name
    if !@{$services};

  die sprintf "ERROR: service [%s] is not running in cluster: [%s]\n", $service_name, $cluster_name
    if none { ( split m{/}xsm, $_ )[-1] eq $service_name } @{$services};

  return;
}

########################################################################
sub get_task_image_digests {
########################################################################
  my ( $self, $task_name ) = @_;
  my $ecs = $self->fetch_ecs;

  my $cluster_name = $self->get_config->{cluster}->{name};

  my $task_arns = $ecs->list_tasks( $cluster_name, 'taskArns' );
  $ecs->check_result( message => 'ERROR: Could not list tasks for cluster: [%s]', $cluster_name );

  my $group = sprintf 'service:%s', $task_name;

  return []
    if !@{$task_arns};

  my $tasks = $ecs->describe_tasks( $cluster_name, $task_arns, 'tasks' );
  $ecs->check_result( message => 'ERROR: could not describe tasks for task arns: [%s]', join q{,}, @{$task_arns} );

  my @containers = map { @{ $_->{containers} // [] } } grep { ( $_->{group} // q{} ) eq $group } @{ $tasks // [] };

  return [ map { $_->{imageDigest} } grep { defined $_->{imageDigest} } @containers ];
}

########################################################################
sub get_latest_task_definition {
########################################################################
  my ( $self, $task_name ) = @_;

  my $tasks = $self->get_config->{tasks};

  my $family = $tasks->{$task_name}->{family} // $task_name;

  my $ecs = $self->fetch_ecs;

  my $task_definitions = $ecs->list_task_definitions( $family, 'taskDefinitionArns', 'ACTIVE' );
  $ecs->check_result( message => 'ERROR: could not list task definitions for [%s]', $task_name );

  my ($latest_task_definition) = sort {
    my ($num_a) = $a =~ /:(\d+)$/xsm;
    my ($num_b) = $b =~ /:(\d+)$/xsm;
    $num_b <=> $num_a
  } grep {m{/\Q$family\E:\d+\z}xsm} @{ $task_definitions // [] };

  return $latest_task_definition;
}

########################################################################
sub cmd_update_service {
########################################################################
  my ( $self, @args ) = @_;

  my $service_name = $self->check_service_name( @args, $self->get_args );

  my ($cluster) = $self->common_args(qw(cluster));

  my $cluster_name = $cluster->{name};

  $self->verify_service($service_name);

  my $ecs = $self->fetch_ecs;

  $self->check_name_conflicts($service_name);

  my $task_definition_arn = $self->get_latest_task_definition($service_name);

  my $result = $ecs->update_service(
    cluster_name    => $cluster_name,
    service_name    => $service_name,
    task_definition => basename($task_definition_arn),
    query           => 'service',
  );

  $ecs->check_result( message => 'ERROR: could not update service: [%s]', $service_name );

  $self->log_debug( sub { return Dumper( [ result => $result ] ) } );

  my @data = {
    'Status'        => $self->maybe_color( $BRIGHT_WHITE => $result->{status} ),
    'Running Count' => $self->maybe_color( $GREEN        => $result->{runningCount} ),
    'Desired Count' => $self->maybe_color( $BRIGHT_WHITE => $result->{desiredCount} ),
    'Pending Count' => $self->maybe_color( $YELLOW       => $result->{pendingCount} ),
  };

  print {*STDOUT} easy_table(
    table_options => {
      allowANSI   => $TRUE,
      headingText => sprintf "Service Status\nTask Definition: %s",
      $result->{taskDefinition}
    },
    data    => \@data,
    columns => [ 'Status', 'Running Count', 'Pending Count', 'Desired Count' ]
  );

  print {*STDOUT} sprintf <<'END_OF_NOTE', $service_name;
Containers are replaced only if the task definition has changed. To
replace them anyway, for example to use a new image with the same tag:

 app-fargatestack redeploy %s

END_OF_NOTE

  return $SUCCESS;
}

########################################################################
sub update_task_count {
########################################################################
  my ( $self, $task_name, $desired_count ) = @_;

  my ( $config, $cluster ) = $self->common_args(qw(config cluster));

  my $cluster_name = $cluster->{name};

  $self->verify_service($task_name);

  my $ecs = $self->get_ecs;

  my $result = $ecs->update_service(
    cluster_name  => $cluster_name,
    desired_count => $desired_count,
    service_name  => $task_name,
  );

  log_die( $self, "ERROR: could not update service: [%s]\n%s", $task_name, $ecs->get_error )
    if !$result;

  return $result;
}

########################################################################
sub cmd_start_stop_service {
########################################################################
  my ($self) = @_;

  my ( $task_name, $count ) = $self->get_args;

  if ( looks_like_number $task_name ) {
    $count     = $task_name;
    $task_name = $EMPTY;
  }

  $task_name = $self->check_service_name($task_name);
  my $command = $self->command;

  $count
    = $command eq 'start-service'
    ? $count || $self->common_args('tasks')->{$task_name}->{desired_count} || 1
    : 0;

  $self->update_task_count( $task_name, $count );

  sleep 2;  # wait a few seconds for status to be updated

  return $self->cmd_service_status($task_name);
}

########################################################################
sub cmd_register_task_definition {
########################################################################
  my ($self) = @_;

  return $self->cmd_update_target
    if $self->get_skip_register;

  my ( $tasks, $dryrun ) = $self->common_args(qw(tasks dryrun));

  my $task_name = $self->get_default_task_name;

  log_die( $self, 'usage: %s register-task task-name', $ENV{SCRIPT_NAME} )
    if !$task_name;

  my $task_definition_file = sprintf 'taskdef-%s.json', $task_name;

  $self->check_task($task_name);

  log_die( $self, "ERROR: no task definition file found for %s\n", $task_name )
    if !-s $task_definition_file;

  $self->check_name_conflicts($task_name);

  my $task_definition_arn;

  my $ecs = $self->fetch_ecs;

  $self->log_warn( 'register: registering task definition for: [%s]...%s', $task_name, $dryrun );

  if ( !$dryrun ) {
    my $task_definition = $ecs->register_task_definition($task_definition_file);
    $ecs->check_result( message => 'ERROR: register: could not register [%s]', $task_definition_file );
    $self->log_trace( sub { return Dumper( [ task_definition => $task_definition ] ) } );

    $task_definition_arn = $task_definition->{taskDefinition}->{taskDefinitionArn};

    log_die( $self, 'register: no taskDefinitionArn found? %s', Dumper( [ task_definition => $task_definition ] ) )
      if !$task_definition_arn;

    $self->log_warn( 'register: registered...[%s]', $task_definition_arn );

    $tasks->{$task_name}->{arn} = $task_definition_arn;

    if ( is_ecr_image( $tasks->{$task_name}->{image} ) ) {
      my $latest_image = $self->get_latest_image($task_name);

      $self->log_info( 'register: updating image digest: [%s]', $latest_image->{imageDigest} );
      $tasks->{$task_name}->{image_digest} = $latest_image->{imageDigest};
    }
    else {
      delete $tasks->{$task_name}->{image_digest};
    }

    $self->update_config;  # record new task definition arn
  }

  ## - events -
  if ( $tasks->{$task_name}->{type} eq 'task' && $tasks->{$task_name}->{schedule} ) {
    my $event = $self->fetch_events;
    $event->set_event_bus_name( $tasks->{$task_name}->{event_bus_name} // 'default' );

    my $rule_name = sprintf '%s-schedule', $task_name;

    my $target = $event->list_targets_by_rule( $rule_name, 'Targets' );
    $event->check_result( message => 'ERROR: could not list targets for: [%s]', $rule_name );

    if ( $target && @{$target} ) {
      $self->create_event_target($task_name);
    }
  }

  return $SUCCESS;
}

########################################################################
sub get_latest_image {
########################################################################
  my ( $self, $task_name ) = @_;

  my $tasks = $self->common_args('tasks');

  my $ecr = $self->fetch_ecr;

  my ($latest) = $ecr->get_latest_image( $tasks->{$task_name}->{image} );

  return $latest;
}

########################################################################
sub cmd_explain {
########################################################################
  my ($self) = @_;

  my $config = $self->get_config;

  return $SUCCESS;
}

########################################################################
sub cmd_version {
########################################################################
  my $year = 1900 + (localtime)[5];

  print <<"END_OF_TEXT";
App::FargateStack $VERSION

Copyright $year (c) TBC Development Group, LLC.

This module is free software; you can redistribute it and/or modify it
under the same terms as Perl itself.  See
https://dev.perl.org/licenses/ for more information.

Repository: https://github.com/rlauer6/App-FargateStack
Report bugs at: https://github.com/rlauer6/App-FargateStack/issues
END_OF_TEXT

  return $SUCCESS;
}

########################################################################
sub cmd_plan {
########################################################################
  my ( $self, @args ) = @_;

  $self->set_dryrun('(dryrun)');

  return $self->build(@args);
}

########################################################################
sub cmd_apply {
########################################################################
  my ( $self, @args ) = @_;

  $self->set_dryrun($EMPTY);

  return $self->build(@args);
}

########################################################################
sub cmd_update_target {
########################################################################
  my ($self) = @_;

  my ( $tasks, $dryrun ) = $self->common_args(qw(tasks dryrun));

  my ($task_name) = $self->get_args;
  if ( !$task_name ) {
    my @scheduled = grep { $tasks->{$_}->{type} eq 'task' && $tasks->{$_}->{schedule} } keys %{$tasks};
    $task_name = $scheduled[0]
      if @scheduled == 1;
  }

  my $task = $task_name ? $tasks->{$task_name} : undef;

  croak 'ERROR: specify a configured scheduled task'
    if !$task || $task->{type} ne 'task' || !$task->{schedule};

  $self->check_name_conflicts($task_name);

  my $arn = $self->get_latest_task_definition($task_name);

  croak sprintf 'ERROR: no active task definition for [%s]', $task_name
    if !$arn;

  my $event = $self->fetch_events;
  $event->set_event_bus_name( $task->{event_bus_name} // 'default' );

  my $rule_name = $self->create_default( 'rule-name', $task_name );
  my $target_id = $self->create_default( 'rule-id',   $task_name );
  my $target    = $event->target_exists( $rule_name, $target_id );

  croak sprintf 'ERROR: no ECS target [%s] for rule [%s]; run plan and apply first', $target_id, $rule_name
    if !$target || !$target->{EcsParameters};

  $self->log_info( 'update-target: [%s] => [%s] %s', $task_name, $arn, $dryrun );

  return $SUCCESS
    if $dryrun;

  if ( ( $target->{EcsParameters}->{TaskDefinitionArn} // $EMPTY ) ne $arn ) {
    $target->{EcsParameters}->{TaskDefinitionArn} = $arn;

    $event->put_targets( $rule_name, [$target] );
    $event->check_result( message => 'ERROR: could not update target for [%s]', $rule_name );
  }

  if ( ( $task->{arn} // $EMPTY ) ne $arn ) {
    $task->{arn} = $arn;
    $self->update_config;
  }

  return $SUCCESS;
}

########################################################################
sub cmd_stop_task {
########################################################################
  my ( $self, @args ) = @_;

  my ( $config, $tasks ) = $self->common_args(qw(config tasks));

  my ($target) = $self->get_args;

  # A configured task name takes precedence; anything else must be the ARN
  # or ID of a running task. Never fall back to a different task.
  my $task_name = $target;

  if ( !defined $target ) {
    $task_name = $self->get_default_task_name('task');

    croak 'ERROR: specify a task ARN, task ID or task name'
      if !$task_name;
  }

  my $by_name = exists $tasks->{$task_name} && ( $tasks->{$task_name}->{type} // 'task' ) eq 'task';

  my $cluster_name = $config->{cluster}->{name};

  my $ecs = $self->fetch_ecs;

  my $task_arns = $ecs->list_tasks( $cluster_name, 'taskArns' );
  $ecs->check_result( message => 'ERROR: could not list tasks for cluster: [%s]', $cluster_name );

  my @candidates = @{ $task_arns // [] };

  croak sprintf 'ERROR: no running tasks in cluster: [%s]', $cluster_name
    if !@candidates;

  if ($by_name) {
    my $running = $ecs->describe_tasks( $cluster_name, \@candidates, 'tasks' );
    $ecs->check_result( message => 'ERROR: could not describe tasks for: [%s]', join q{,}, @candidates );

    my $group = sprintf 'family:%s', $tasks->{$task_name}->{family} // $task_name;
    @candidates = map { $_->{taskArn} } grep { ( $_->{group} // q{} ) eq $group } @{ $running // [] };

    croak sprintf 'ERROR: no running task for: [%s]', $task_name
      if !@candidates;

    croak sprintf "ERROR: [%s] has %d running tasks; specify a task ID:\n%s\n", $task_name, scalar(@candidates),
      join "\n", map { '  ' . basename($_) } @candidates
      if @candidates > 1;
  }
  else {
    @candidates = grep { $_ eq $target || basename($_) eq $target } @candidates;

    croak sprintf 'ERROR: [%s] is not a configured task or a running task in cluster: [%s]', $target, $cluster_name
      if @candidates != 1;
  }

  my ($task_arn) = @candidates;

  my $result = $ecs->stop_task( $cluster_name, $task_arn );

  log_die( $self, "ERROR: could not stop task: [%s]\n%s", $task_arn, $ecs->get_error )
    if !$result;

  $self->log_warn( 'stop-task: stopping task [%s]', $task_arn );

  return $SUCCESS;
}

########################################################################
sub cmd_list_tasks {
########################################################################
  my ( $self, @args ) = @_;

  my $config = $self->get_config;

  my ($desired_status) = map {uc} $self->get_args;
  $desired_status //= $EMPTY;

  my $cluster_name = $config->{cluster}->{name};

  my $ecs = $self->get_ecs;

  my $result = $ecs->list_tasks(
    { cluster_name   => $cluster_name,
      query          => 'taskArns',
      desired_status => $desired_status
    }
  );
  $ecs->check_result( message => 'ERROR: could not list tasks for cluster: [%s]', $cluster_name );

  if ( !@{$result} ) {
    print {*STDERR} sprintf "No tasks currently running in cluster: [%s]\n", $cluster_name;

    return $SUCCESS;
  }

  my $task_list = [ map { basename $_ } @{$result} ];

  require Text::Wrap;
  Text::Wrap->import('wrap');

  {
    ## no critic
    no warnings 'once';
    $Text::Wrap::columns = 100;
  }

  $result = $ecs->describe_tasks( $cluster_name, $task_list, 'tasks' );

  croak sprintf "ERROR: could not list describe tasks: [%s]\n%s", $cluster_name, $ecs->get_error
    if !$result;

  my $title = sprintf 'Tasks (cluster: %s)', $cluster_name;

  my @data;

  foreach ( @{$result} ) {
    my ( $status, $last_status, $start_time, $memory, $cpu, $arn, $stopped_reason )
      = @{$_}{qw(status lastStatus startedAt memory cpu taskArn stoppedReason)};

    $stopped_reason = wrap( q{}, q{}, $stopped_reason // q{} );

    my $task_name = basename( $_->{taskDefinitionArn} );
    $task_name =~ s/:\d+$//;

    $status //= $last_status;
    $status = $self->maybe_color( $status =~ /running/xsmi ? 'green' : 'red' => $status );

    push @data,
      {
      'Start Time'     => format_ecs_timestamp($start_time),
      Status           => $status // $last_status,
      Memory           => $memory,
      CPU              => $cpu,
      'Task Id'        => basename($arn),
      'Task Name'      => $task_name,
      'Elapsed Time'   => elapsed_time($start_time),
      'Stopped Reason' => $stopped_reason,
      };
  }

  print {*STDOUT} easy_table(
    table_options => { headingText => $title, allowANSI => $TRUE },
    data          => \@data,
    columns       => [
      'Task Name', 'Task Id', 'Status', 'Memory', 'CPU',
      ( $desired_status ne 'STOPPED' ) ? ( 'Start Time', 'Elapsed Time' ) : ('Stopped Reason')
    ],
  );

  return $SUCCESS;
}

########################################################################
sub cmd_enable_scheduled_task {
########################################################################
  my ($self) = @_;

  $self->update_rule_state($TRUE);

  return $SUCCESS;
}

########################################################################
sub cmd_disable_scheduled_task {
########################################################################
  my ( $self, @args ) = @_;

  $self->update_rule_state($FALSE);

  return $SUCCESS;
}

########################################################################
sub cmd_update_policy {
########################################################################
  print {*STDERR} <<'END_OF_TEXT';
update-policy is deprecated. No changes were applied.
Use --no-cache with plan and apply instead:

  app-fargatestack --no-cache --log-level trace plan
  app-fargatestack --no-cache apply
END_OF_TEXT

  return $FAILURE;
}

########################################################################
sub cmd_destroy {
########################################################################
  my ( $self, @args ) = @_;

  $self->set_dryrun( $self->get_dryrun ? '(dryrun)' : $EMPTY );

  if ( !$self->get_force ) {
    my $warning = <<'END_OF_WARNING';
+-------------------------------------------------------+
|                   ** WARNING **                       |
+-------------------------------------------------------+
| This command will remove most resources provisioned   |
| for the cluster by App::FargateStack.                 |
+-------------------------------------------------------+
|        Resources that will not be removed             |
+-------------------------------------------------------+
|        - Bucket unless owned, empty and               |
|          bucket.retain is false                       |
|        - Queues unless owned, unused and empty        |
|          and queue.retain is false                    |
|        - EFS unless owned and efs.retain is false     |
|          (deletion destroys all filesystem contents)  |
|        - Shared, external or retained ALBs            |
|        - Retained or in-use certificates              |
+-------------------------------------------------------+
END_OF_WARNING

    print {*STDOUT} $self->maybe_color( $BRIGHT_RED, $warning );

    log_die( $self, 'Aborting...' )
      if !confirm( sprintf 'Are you sure you want to delete the entire stack?' );
  }

  return $self->destroy_stack;
}

########################################################################
sub cmd_ {
########################################################################
  my ( $self, @args ) = @_;

  print {*STDERR} "TBD\n";

  return $SUCCESS;
}

########################################################################
sub cmd_tasks {
########################################################################
  my ( $self, @args ) = @_;

  my $config = $self->get_config;

  my $tasks = $config->{tasks};

  my $roles = sprintf 'Execution Role: [%s] Task Role: [%s]', $config->{role}->{name}, $config->{task_role}->{name};

  my $title = <<'END_OF_TITLE';
Stack Summary

Cluster: [%s] VPC: [%s] Region: [%s] Tasks: [%s]
%s

END_OF_TITLE
  $title = sprintf $title, $config->{cluster}->{name}, $config->{vpc_id}, $config->{region}, scalar keys %{$tasks}, $roles;

  my @data;

  foreach my $task_name ( keys %{$tasks} ) {
    my $task = $tasks->{$task_name};

    my $environment = join "\n", map { sprintf '%s: %s', $_, $task->{environment}->{$_} } keys %{ $task->{environment} // {} };

    push @data,
      {
      Task        => $task_name,
      Type        => $task->{type},
      Size        => $task->{size} // sprintf( '%s/%s', map { $task->{$_} // q{-} } qw(cpu memory) ),
      Environment => $environment
      };
  }

  print {*STDOUT} easy_table(
    table_options => { headingText => $title },
    data          => \@data,
    columns       => [qw(Task Type Size Environment)],
  );

  return $SUCCESS;
}

########################################################################
sub _select_teardown_task {
########################################################################
  my ( $self, $type, $scheduled ) = @_;

  my $tasks = $self->get_config->{tasks};
  my ($name) = $self->get_args;

  my @matches = grep { $tasks->{$_}->{type} =~ $type && ( !defined $scheduled || !!$tasks->{$_}->{schedule} == $scheduled ) }
    keys %{$tasks};

  if ( defined $name ) {
    croak sprintf 'ERROR: invalid task [%s] for %s', $name, $self->command
      if !any { $_ eq $name } @matches;

    return $name;
  }

  croak sprintf 'Usage: %s %s task-name', $ENV{SCRIPT_NAME}, $self->command
    if @matches != 1;

  return $matches[0];
}

########################################################################
sub cmd_delete_schedule {
########################################################################
  my ($self) = @_;

  return $self->delete_task_resources( $self->_select_teardown_task( qr/\Atask\z/xsm, $TRUE ) );
}

########################################################################
sub cmd_delete_task {
########################################################################
  my ($self) = @_;

  return $self->delete_task_resources( $self->_select_teardown_task( qr/\Atask\z/xsm, $FALSE ) );
}

########################################################################
sub cmd_delete_daemon {
########################################################################
  my ($self) = @_;

  return $self->delete_task_resources( $self->_select_teardown_task(qr/\Adaemon\z/xsm) );
}

########################################################################
sub cmd_delete_http_service {
########################################################################
  my ($self) = @_;

  return $self->delete_task_resources( $self->_select_teardown_task(qr/\Ahttps?\z/xsm) );
}

########################################################################
sub cmd_redeploy {
########################################################################
  my ( $self, @args ) = @_;

  my $cluster = $self->common_args('cluster');

  my $cluster_name = $cluster->{name};

  my $service_name = $self->check_service_name( $self->get_args );

  my $ecs = $self->get_ecs;

  my $result = $ecs->update_service(
    cluster_name => $cluster_name,
    service_name => $service_name,
    force        => $TRUE
  );

  log_die( $self, "ERROR: could not update service: [%s]\n%s", $service_name, $ecs->get_error )
    if !$result;

  $self->log_info( 'redeploy: successfully updated service: [%s]', $service_name );

  return $SUCCESS;
}

########################################################################
sub cmd_reset_history {
########################################################################
  my ( $self, @args ) = @_;

  $self->fetch_option_defaults($TRUE);

  return $SUCCESS;
}

########################################################################
sub fetch_option_defaults {
########################################################################
  my ( $self, $reset ) = @_;

  my $options = {};

  my $defaults_file = '.fargatestack/defaults.json';

  if ( -s $defaults_file ) {
    $options = slurp_json( $defaults_file, $TRUE );
  }
  else {
    mkdir '.fargatestack';
  }

  return $self->write_json_file( $defaults_file, {} )
    if $reset;

  # Only remember which stack was used. Its profile, DNS profile and region
  # are in the configuration file. Those saved by earlier versions are
  # discarded, they may belong to another stack.
  $options = { config => $self->get_config_name // $options->{config} };

  $self->set_config_name( $options->{config} );

  $self->write_json_file( $defaults_file, $options );

  return $options;
}

########################################################################
sub build_section_paths {
########################################################################
  my @items = @_;  # list of strings like '1:Title'

  my %paths;
  my @stack;

  foreach my $line (@items) {
    next if $line !~ /^(\d+):(.*)$/xsm;

    my ( $level, $title ) = ( $1, $2 );
    $level = int $level;  # Normalize level

    # Adjust the stack to this level
    $#stack = $level - 2;  # level 1 means index 0, so -2 to truncate above
    $stack[ $level - 1 ] = $title;

    # Join the stack up to this level
    my $path = join '/', @stack[ 0 .. $level - 1 ];
    $paths{$title} = $path;
  }

  return %paths;
}

########################################################################
sub parse_pod_sections {
########################################################################
  my $pod = slurp( $INC{'App/FargateStack/Pod.pm'} );
  my @sections;

  while ( $pod =~ /=head(\d+)\s+(.*?)$/gxsm ) {
    push @sections, "$1:$2";
  }

  return build_section_paths(@sections);
}

########################################################################
sub help {
########################################################################
  my ($self) = @_;

  my $subject = lc join $SPACE, @ARGV;
  $subject =~ s/\s+$//xsm;

  my %pod_sections = parse_pod_sections();
  my $section;

  if ( $subject && $subject ne 'help' ) {
    my ( $pod_section, $err ) = grep {/^$subject/smi} keys %pod_sections;

    if ($pod_section) {
      $section = $pod_sections{$pod_section};
      $section =~ s/[?]/\\?/gxsm;
    }
  }

  if ( !$section ) {
    $section = $HELP_SUBJECTS{$subject} // $EMPTY;

    if ( $subject && !$section && $subject ne 'help' ) {
      my @possible_subjects = grep {/$subject/xsmi} keys %HELP_SUBJECTS;

      if ( @possible_subjects == 1 ) {
        $section = $HELP_SUBJECTS{ $possible_subjects[0] };
      }
      elsif (@possible_subjects) {
        print {*STDERR} sprintf "'%s' was not found in the help index.\n\nPossible matches:\n\t* %s\n",
          $subject,
          join "\n\t* ",
          @possible_subjects;
        exit 1;
      }
    }

    if ( $section && ref $section ) {
      $section = uc $section->[0];
    }
    elsif ($section) {  # a help subject alias
      my $reference = $HELP_SUBJECTS{$section};
      $section = uc $reference->[0];
    }
  }

  eval {
    require IO::Pager;
    IO::Pager::open( *STDOUT, '|-:utf8', 'Unbuffered' );
  };

  if ( $subject && !$section ) {
    if ( $subject ne 'help' ) {
      print {*STDERR} sprintf "'%s' is not a valid subject\n", $subject;
    }

    my @data;

    foreach my $keyword ( sort keys %HELP_SUBJECTS ) {
      my $description = $HELP_SUBJECTS{$keyword};
      if ( ref $description ) {
        $description = $description->[1];
      }
      push @data, { Keyword => $keyword, Description => $description };
    }

    my $table = easy_table(
      columns       => [qw(Keyword Description)],
      data          => \@data,
      table_options => { headingText => 'Help Subjects' },
    );

    print {*STDOUT} $table;

    exit $SUCCESS;
  }

  return pod2usage(
    -input   => $INC{'App/FargateStack/Pod.pm'},
    -exitval => 1,
    -verbose => 99,
    -width   => 80,
    $section ? ( -sections => $section // 'USAGE' ) : ()
  );
}

########################################################################
sub cmd_check_permissions {
########################################################################
  my ($self) = @_;

  return App::FargateStack::Checker::check_fargate_env($self);
}

########################################################################
sub cmd_check_vpcs {
########################################################################
  my ($self) = @_;

  my $ec2 = $self->fetch_ec2( skip_discovery => $TRUE );

  my @vpcs = $ec2->inventory_vpcs;

  if ( $self->get_output eq 'json' ) {
    my @data = map {
      { vpc_id            => $_->{vpc_id},
        name              => $_->{name},
        nat_subnets       => $_->{nat},
        endpoint_subnets  => $_->{private},
        public_subnets    => $_->{public},
        isolated_subnets  => $_->{isolated},
        endpoints         => $_->{endpoints},
        missing_endpoints => $_->{missing_endpoints},
        can_run           => [ $ec2->vpc_workloads($_) ],
        to_run_more       => scalar $ec2->vpc_next_step($_),
      }
    } @vpcs;

    print {*STDOUT} JSON->new->canonical->pretty->encode( \@data );

    return $SUCCESS;
  }

  my @data;

  foreach my $vpc (@vpcs) {
    my @private = App::EC2::VPC::private_subnets($vpc);
    my $route   = @{ $vpc->{nat} } ? q{ (NAT)} : q{ (endpoints)};

    push @data,
      {
      'VPC'              => $vpc->{vpc_id},
      'Name'             => $vpc->{name},
      'Private'          => @private . ( @private ? $route : q{} ),
      'Public'           => scalar @{ $vpc->{public} },
      'Can run'          => _workload_summary( $vpc, $ec2->vpc_workloads($vpc) ),
      'To run more, add' => $ec2->vpc_next_step($vpc) // q{},
      };
  }

  my @columns = ( 'VPC', 'Name', 'Private', 'Public', 'Can run', 'To run more, add' );

  my $table = easy_table(
    table_options => {
      headingText => join q{, },
      'VPCs in ' . $self->get_region, $self->get_no_profile ? () : 'profile ' . $self->get_profile
    },
    data    => \@data,
    columns => \@columns,
  );

  $table->alignCol( 'Private', 'left' );

  print {*STDOUT} $table, _check_vpcs_notes( map { join q{ }, @{$_}{@columns} } @data );

  return $SUCCESS;
}

########################################################################
# Only the notes that the table needs
########################################################################
sub _check_vpcs_notes {
########################################################################
  my (@rows) = @_;

  my $notes = <<'END_OF_TEXT';

Private  subnets that can reach AWS through a NAT gateway or endpoints
Public   subnets with a route to an internet gateway
END_OF_TEXT

  if ( any {/endpoints?\b/xsm} @rows ) {
    $notes .= <<'END_OF_TEXT';

Endpoints can replace a NAT gateway if your images are in ECR. The ones that
are needed are ecr.api, ecr.dkr, logs and s3.
END_OF_TEXT
  }

  if ( any {/[*]/xsm} @rows ) {
    $notes .= <<'END_OF_TEXT';

* AWS allows services and scheduled tasks in public subnets, but
  App::FargateStack runs them only in private subnets.
END_OF_TEXT
  }

  return $notes;
}

########################################################################
sub _workload_summary {
########################################################################
  my ( $vpc, @workloads ) = @_;

  no warnings 'once'; ## no critic

  my @all = @App::EC2::VPC::WORKLOADS;

  return 'none'
    if !@workloads;

  return 'all'
    if @workloads == @all;

  # Only here is it our rule, not one of AWS's, that sets the limit
  return join( q{, }, @workloads ) . q{ *}
    if !App::EC2::VPC::private_subnets($vpc);

  my %can_run = map  { $_ => 1 } @workloads;
  my @cannot  = grep { !$can_run{$_} } @all;

  return @cannot == 1 ? "all but $cannot[0]" : join q{, }, @workloads;
}

########################################################################
sub main {
########################################################################

  my @extra_options = qw(
    account
    alb
    config_name
    cloudtrail
    ec2
    ecs
    ecr
    efs
    elbv2
    events
    existing_resources
    http
    iam
    global_options
    logs
    log_groups
    logger
    profile_source
    required_resources
    route53
    route53_source
    sts
    secrets
    subnets
    taskdef_status
  );

  my @option_specs = qw(
    help|h
    config|c=s
    color!
    confirm-all!
    create-alb|C
    dryrun|dry-run|d
    dns!
    https!
    check-secrets!
    force|f
    history|H!
    log-level|log_level=s
    log-time!
    log-wait!
    log-poll-time=s
    max-events|m=i
    output=s
    profile|p=s
    no-profile
    purge-config|purge_config
    region|r=s
    route53-profile|R=s
    skip-register|s
    subnet-id=s
    task-timeout|t=i
    update|u!
    unlink|U!
    cache!
    version|v
    wait|w!
  );

  my %default_options = (
    dryrun        => $FALSE,
    dns           => $TRUE,
    https         => $TRUE,
    check_secrets => $TRUE,
    wait          => $TRUE,
    unlink        => $TRUE,
    color         => $TRUE,
    cache         => $TRUE,
    log_time      => $TRUE,
    log_wait      => $TRUE,
    log_poll_time => $DEFAULT_LOG_POLL_TIME,
    task_timeout  => $DEFAULT_ECS_POLL_LIMIT,
    history       => $TRUE,
    update        => $TRUE,
    max_events    => $DEFAULT_MAX_EVENTS,
    output        => 'text',
  );

  my %commands = (
    'add-scaling-policy'   => [ \&cmd_add_scaling_policy,   'error', { skip_init => $TRUE, skip_config => $FALSE } ],
    'add-scheduled-action' => [ \&cmd_add_scheduled_action, 'error', { skip_init => $TRUE, skip_config => $FALSE } ],
    'check-permissions'    =>
      [ \&cmd_check_permissions, 'info', { skip_init => $TRUE, skip_config => $TRUE, skip_history => $TRUE } ],
    'check-vpcs'   => [ \&cmd_check_vpcs,   'error', { skip_init => $TRUE, skip_config => $TRUE, skip_history => $TRUE } ],
    'create-stack' => [ \&cmd_create_stack, 'error', { skip_init => $TRUE, skip_config => $TRUE, skip_history => $TRUE } ],
    'delete-daemon'           => [ \&cmd_delete_daemon,             'info',  { dryrun    => $TRUE } ],
    'delete-http-service'     => [ \&cmd_delete_http_service,       'info',  { dryrun    => $TRUE } ],
    'delete-scaling-policy'   => [ \&cmd_delete_autoscaling_policy, 'error', { skip_init => $TRUE, skip_config => $FALSE } ],
    'delete-schedule'         => [ \&cmd_delete_schedule,           'info',  { dryrun    => $TRUE } ],
    'delete-scheduled-action' => [ \&cmd_delete_scheduled_action,   'error', { skip_init => $TRUE, skip_config => $FALSE } ],
    'delete-service'          => [ \&cmd_remove_service,            'info',  { dryrun    => $TRUE } ],
    'delete-task'             => [ \&cmd_delete_task,               'info',  { dryrun    => $TRUE } ],
    'deploy-image'            =>
      [ \&cmd_deploy_image, 'info', { dryrun => $TRUE, skip_init => $TRUE, skip_config => $TRUE, skip_history => $TRUE } ],
    'deploy-service'         => [ \&cmd_deploy_service,           'info', { dryrun => $TRUE } ],
    'disable-scheduled-task' => [ \&cmd_disable_scheduled_task,   'info', { dryrun => $TRUE } ],
    'enable-scheduled-task'  => [ \&cmd_enable_scheduled_task,    'info', { dryrun => $TRUE } ],
    'list-tasks'             => [ \&cmd_list_tasks,               'error' ],
    'list-zones'             => [ \&cmd_list_zones,               'error' ],
    'register-task'          => [ \&cmd_register_task_definition, 'info', { dryrun    => $TRUE } ],
    'remove-service'         => [ \&cmd_remove_service,           'info', { dryrun    => $TRUE } ],
    'reset-history'          => [ \&cmd_reset_history,            'info', { skip_init => $TRUE, skip_config => $TRUE } ],
    'run-task'               => [ \&cmd_run_task,                 'info', { dryrun    => $TRUE } ],
    'start-service'          => [ \&cmd_start_stop_service,       'info' ],
    'stop-service'           => [ \&cmd_start_stop_service,       'error', { skip_init => $TRUE, skip_config => $FALSE } ],
    'stop-task'              => [ \&cmd_stop_task,                'error', { skip_init => $TRUE, skip_config => $FALSE } ],
    'update-policy'  => [ \&cmd_update_policy,  'error', { skip_init => $TRUE, skip_config => $TRUE, skip_history => $TRUE } ],
    'update-service' => [ \&cmd_update_service, 'error', { skip_init => $TRUE } ],
    'update-target'  => [ \&cmd_update_target,  'info',  { dryrun    => $TRUE } ],
    apply            => \&cmd_apply,
    default          => [ \&cmd_explain, 'error' ],
    destroy          => [ \&cmd_destroy, 'info',  { dryrun    => $TRUE } ],
    help             => [ \&help,        'error', { skip_init => $TRUE, skip_config => $TRUE } ],
    logs             => [ \&cmd_logs,    'error' ],
    plan             => [ \&cmd_plan,    'info', { dryrun => $TRUE } ],
    redeploy         => \&cmd_redeploy,
    show             => [ \&cmd_show,           'error', { skip_init => $TRUE, skip_config => $FALSE } ],
    state            => [ \&cmd_state,          'error', { skip_init => $TRUE, skip_config => $TRUE } ],
    status           => [ \&cmd_service_status, 'error' ],
    tasks            => [ \&cmd_tasks,          'error', { skip_init => $TRUE, skip_config => $FALSE } ],
    version          => [ \&cmd_version,        'error', { skip_init => $TRUE, skip_config => $TRUE } ],
  );

  my $fargate_stack = App::FargateStack->new(
    commands        => \%commands,
    default_options => \%default_options,
    extra_options   => \@extra_options,
    option_specs    => \@option_specs,
    abbreviations   => $TRUE,
    error_handler   => sub {
      print {*STDERR} shift;
      return $FALSE;
    },
    alias => {
      options  => { 'dns-profile' => 'route53-profile' },
      commands => {
        'create-service'            => 'deploy-service',
        'delete-autoscaling-policy' => 'delete-scaling-policy',
      },
    },
  );

  return $fargate_stack->run();
}

1;

__END__
