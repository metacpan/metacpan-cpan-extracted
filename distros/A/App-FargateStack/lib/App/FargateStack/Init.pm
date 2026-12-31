package App::FargateStack::Init;

use strict;
use warnings;

use App::FargateStack::Constants;
use App::FargateStack::Builder::Utils qw(log_die dmp backend_ingress_ports is_ecr_image);

use Carp;
use Data::Dumper;
use English qw(no_match_vars);
use File::Basename qw(basename);
use List::Util qw(any none);
use Scalar::Util qw(reftype);
use YAML qw(LoadFile);

use Readonly;
use Role::Tiny;

Readonly::Scalar our $NO_PROFILES => 'environment credentials, no profiles here';

Readonly::Scalar our $ROUTE53_ENVIRONMENT => 'AWS_ROUTE53_* environment variables';

our $VERSION = '1.1.2';

########################################################################
sub init {
########################################################################
  my ($self) = @_;

  if ( $self->get_version ) {
    $self->set__command('version');
    return $TRUE;
  }

  my $command = $self->command;

  if ( $self->get_config ) {
    $self->set_config_name( $self->get_config );
  }

  my $cmd_spec = $self->commands->{$command};

  my $cmd_options = reftype($cmd_spec) eq 'ARRAY' ? $cmd_spec->[2] // {} : {};

  my $dryrun = $self->get_dryrun;

  croak sprintf 'ERROR: --dry-run is not supported by %s%s', $command, $command eq 'apply' ? '; use plan instead' : $EMPTY
    if $dryrun && !$cmd_options->{dryrun};

  $dryrun = $TRUE
    if $command eq 'plan';

  $self->set_dryrun( $dryrun ? '(dryrun)' : $EMPTY );

  if ( $self->get_history && !$cmd_options->{skip_history} ) {
    $self->fetch_option_defaults;
  }

  my ( $skip_init, $skip_config ) = @{$cmd_options}{qw(skip_init skip_config)};

  my $config = $skip_config ? {} : $self->_init_config;

  $self->set_config($config);

  # A configuration stub records only explicitly supplied CLI options.
  return
    if $command eq 'create-stack';

  # Standalone commands are independent of stack history and honor AWS_REGION.
  if ( ( any { $command eq $_ } qw(deploy-image check-permissions check-vpcs) ) && !$self->get_region && $ENV{AWS_REGION} ) {
    $self->set_region( $ENV{AWS_REGION} );
  }

  $self->_init_defaults($config);

  $self->_init_account
    if !$skip_config;

  return
    if $skip_init;

  log_die( $self, 'ERROR: when applying changes --no-update is not allowed' )
    if !$dryrun && !$self->get_update && $command eq 'apply';

  $self->section_break;

  $self->log_info( '%s %s (c) Copyright %d TBC Development Group, LLC', ref $self, $VERSION, 1900 + (localtime)[5] );
  $self->section_break;

  my $vpc_id = $config->{vpc_id};

  my $ec2 = $self->_init_ec2( $vpc_id, %{ $self->get_global_options } );

  if ( !$vpc_id ) {
    $vpc_id = $ec2->get_vpc_id;
    $config->{vpc_id} = $vpc_id;
  }

  $config->{subnets} = $ec2->get_subnets;

  $self->fetch_ecs->set_ec2($ec2);

  my $elb = $self->fetch_elbv2( vpc_id => $vpc_id, ec2 => $ec2 );

  # this will determine if we have an http service defined, configure
  # the ALB if it is not set explicitly and check on required parameters
  $self->_init_tasks();

  $self->_init_route53();

  $self->get_logger->trace( sub { return Dumper( [ config => $config ] ); } );

  $self->show_config;

  # record provisioned resources when a mutating command fails
  if ( !$dryrun && $self->command =~ /^(?:apply|destroy|delete-.*)$/xsmi ) {
    $SIG{__DIE__} = sub {
      my $msg = shift;

      return
        if !defined $EXCEPTIONS_BEING_CAUGHT || $EXCEPTIONS_BEING_CAUGHT;

      # if config exists...we have removed last_updated and id
      if ( $config && $config->{config_name} ) {
        warn sprintf "Unclean shutdown - writing config file to [%s]\n", $config->{config_name};

        my $saved = eval { $self->save_config_file( $config->{config_name}, $config ); $TRUE; };
        warn sprintf "ERROR: could not save config file [%s]: %s\n", $config->{config_name}, $EVAL_ERROR
          if !$saved;
      }

      die $msg;
    };
  }

  return $TRUE;
}

########################################################################
# What a VPC has to be able to run for this stack
########################################################################
sub _vpc_requirements {
########################################################################
  my ($config) = @_;

  my @tasks = values %{ $config->{tasks} // {} };

  my %workloads;

  foreach my $task (@tasks) {
    my $type = $task->{type} // 'task';

    if ( $type =~ /\Ahttps?\z/xsm ) {
      my $alb_type = ( $config->{alb} // {} )->{type} // ( $type eq 'https' ? 'public' : 'private' );
      $type = $alb_type eq 'public' ? 'https' : 'http';
    }
    elsif ( $type eq 'task' ) {
      $type = $task->{schedule} ? 'scheduled' : 'one-shot';
    }

    $workloads{$type} = 1;
  }

  return (
    workloads => %workloads                                             ? [ sort keys %workloads ] : ['one-shot'],
    ecr_only  => ( any { !is_ecr_image( $_->{image} // q{} ) } @tasks ) ? $FALSE                   : $TRUE,
  );
}

########################################################################
sub _init_ec2 {
########################################################################
  my ($self) = @_;

  my $config = $self->get_config;

  my $subnets = $config->{subnets};

  my %options = (
    vpc_id => $config->{vpc_id},
    ( $subnets && ( any { @{ $_ // [] } } values %{$subnets} ) ) ? ( subnets => $subnets )    : (),
    !$config->{vpc_id}                                           ? _vpc_requirements($config) : (),
    %{ $self->get_global_options },
  );

  $self->log_trace( sub { return Dumper( [ options => \%options ] ) } );

  if ( $options{subnets} ) {
    $self->log_debug('init-ec2: using configured subnets');
  }
  else {
    $self->log_debug('init-ec2: configuring VPC and discovering subnets...');
  }

  my $ec2 = $self->fetch_ec2(%options);

  $subnets = $ec2->get_subnets;

  $self->set_subnets($subnets);

  $config->{vpc_id}  = $ec2->get_vpc_id;
  $config->{subnets} = $subnets;

  $self->log_info('init-ec2: validating subnets...');
  $ec2->validate_subnets($subnets);

  $self->log_debug( sub { return Dumper( [ subnets => $subnets ] ) } );

  return $ec2;
}

########################################################################
sub _init_config {
########################################################################
  my ($self) = @_;

  my $config_file = $self->get_config_name // $ENV{FARGATE_STACK_CONFIG} // 'fargate-stack.yml';

  die $self->_config_error($config_file)
    if !-s $config_file || !-r $config_file;

  my $config = LoadFile($config_file);

  $config->{config_name} = $config_file;

  $self->set_config($config);

  return $config;
}

########################################################################
# Say why this file was expected, if it was not named on the command line
########################################################################
sub _config_error {
########################################################################
  my ( $self, $config_file ) = @_;

  my $error = sprintf "ERROR: configuration file [%s] not found, empty or unreadable\n", $config_file;

  return $error
    if $self->get_config;

  return $error . "It is the last one used in this directory. Use --config to select another, or reset-history to forget it.\n"
    if $self->get_config_name;

  return $error . "It is set by FARGATE_STACK_CONFIG. Use --config to select another.\n"
    if $ENV{FARGATE_STACK_CONFIG};

  return $error . "Use --config to select one, or create-stack to create one.\n";
}

########################################################################
sub _init_tasks {
########################################################################
  my ($self) = @_;

  my $config = $self->get_config;

  my $tasks = $config->{tasks};

  ######################################################################
  # check: must have at least 1 task defined
  ######################################################################
  log_die( $self, "ERROR: no tasks defined in config\n" )
    if !$tasks;

  ######################################################################
  # check: can only have 1 http service
  ######################################################################
  my ( $http_service, $error )
    = grep { $tasks->{$_}->{type} && $tasks->{$_}->{type} =~ /^http/xsm } keys %{$tasks};

  log_die( $self, 'ERROR: only one http service is permitted' )
    if $error;

  $self->set_http($http_service);

  # Provisioning a scheduled task or service requires private placement.
  # A stack containing only one-shot tasks may use explicitly selected public
  # subnets at launch time.
  if ( $self->command =~ /\A(?:plan|apply)\z/xsm ) {
    $self->validate_task_subnets($tasks);
  }

  if ($http_service) {
    $self->configure_alb();

    backend_ingress_ports( $tasks->{$http_service} )
      if $self->command =~ /\A(?:plan|apply)\z/xsm;

    log_die( $self, "ERROR: when provisioning an http task, domain is required\n" )
      if !$config->{domain};
  }

  ######################################################################
  # check: must have a valid image defined for each task
  ######################################################################
  my @images = map { $tasks->{$_}->{image} // () } keys %{$tasks};

  if ( @images != scalar keys %{$tasks} ) {
    $self->log_error( 'ERROR: every task must have an image. You have %d task but only %d images',
      scalar(@images), scalar keys %{$tasks} );
  }

  if ( $self->get_cache ) {
    $self->log_info( 'init-tasks: skipping images validation...%s', $self->get_cache );
    return;
  }

  $self->log_info('init-tasks: validating images...');

  my $ecr = $self->fetch_ecr();

  $ecr->validate_images( grep { is_ecr_image($_) } @images );

  return;
}

########################################################################
sub validate_task_subnets {
########################################################################
  my ( $self, $tasks ) = @_;

  my $subnets = $self->get_subnets;

  return
    if @{ $subnets->{private} // [] };

  croak 'ERROR: scheduled tasks and services require at least one private subnet'
    if any { ( $_->{type} // 'task' ) ne 'task' || $_->{schedule} } values %{$tasks};

  croak 'ERROR: configure at least one private or public subnet for one-shot tasks'
    if !@{ $subnets->{public} // [] };

  $self->log_warn('init-tasks: no private subnets; run-task requires an explicit public --subnet-id');

  return;
}

########################################################################
sub _init_account {
########################################################################
  my ($self) = @_;

  my $config = $self->get_config;

  my $sts = $self->fetch_sts();

  $self->log_info('init-account: determining AWS account value...');

  my $credentials = $self->get_profile // $self->get_profile_source;

  my $result = $sts->get_caller_identity;
  $sts->check_result( message => 'ERROR: could not determine account for profile:[%s]', params => [$credentials] );

  my $account = $result->{Account};

  croak 'ERROR: STS did not return an AWS account'
    if !$account;

  croak sprintf 'ERROR: configured AWS account [%s] does not match caller account [%s] for profile [%s]',
    $config->{account}, $account, $credentials
    if $config->{account} && $config->{account} ne $account;

  $config->{account} = $account;
  $self->log_info( 'init-account: AWS account: [%s]...', $config->{account} );

  $self->set_account( $config->{account} );

  return;
}

########################################################################
sub default_region {
########################################################################
  my ( $self, $region ) = @_;

  $region //= $self->get_region // $ENV{AWS_DEFAULT_REGION} // 'us-east-1';
  $self->set_region($region);

  return $region;
}

########################################################################
sub _init_defaults {
########################################################################
  my ( $self, $config ) = @_;

  my $last_updated = delete $config->{last_updated};
  delete $config->{id};

  $config->{region} = $self->default_region( $config->{region} );

  my ( $profile, $profile_source ) = $self->_select_profile($config);

  $self->set_profile($profile);
  $self->set_profile_source($profile_source);

  # Without a profile, credentials come from the environment or a role.
  # Do not record one, the next run may be somewhere else.
  if ( defined $profile ) {
    $config->{profile} = $profile;
    $self->_check_profile( $profile, $profile_source );
  }
  else {
    $self->set_no_profile($TRUE);
  }

  my %global_options = (
    profile    => $self->get_profile,
    region     => $self->get_region,
    logger     => $self->get_logger,
    log_level  => $self->get_log_level,
    unlink     => $self->get_unlink,
    no_profile => $self->get_no_profile,
  );

  $self->set_global_options( \%global_options );

  my $cache = $self->get_cache;
  $self->set_cache( $cache && $last_updated ? '(cached)' : $EMPTY );

  return;
}

########################################################################
# Returns the profile and where it came from. The profile is undefined if
# credentials do not come from a profile. Amazon::Credentials only looks at
# profiles when it is given one, so do not name one that nobody selected.
########################################################################
sub _select_profile {
########################################################################
  my ( $self, $config ) = @_;

  return ( undef, '--no-profile' )
    if $self->get_no_profile;

  return ( $self->get_profile, 'command line' )
    if $self->get_profile;

  if ( $config->{profile} ) {
    return ( $config->{profile}, 'config' )
      if !_has_environment_credentials() || _aws_profile_files();

    # For example, in a container. There are no profiles at all, so this is
    # not a misspelled one.
    $self->log_warn( 'init-defaults: profile [%s] is not available here, using the credentials in the environment',
      $config->{profile} );

    return ( undef, $NO_PROFILES );
  }

  return ( $ENV{AWS_PROFILE}, 'environment' )
    if $ENV{AWS_PROFILE};

  return ( undef, 'environment credentials' )
    if _has_environment_credentials();

  return ( 'default', 'default' )
    if _has_default_profile();

  return ( undef, 'container or instance role' );
}

########################################################################
sub _has_environment_credentials {
########################################################################
  return $ENV{AWS_ACCESS_KEY_ID} && $ENV{AWS_SECRET_ACCESS_KEY} ? $TRUE : $FALSE;
}

########################################################################
sub _aws_profile_files {
########################################################################
  my $home = $ENV{HOME} // q{};

  return grep { -e $_ } map {"$home/.aws/$_"} qw(config credentials);
}

########################################################################
sub _has_default_profile {
########################################################################
  foreach my $file ( grep { -r $_ } _aws_profile_files() ) {
    open my $fh, '<', $file
      or next;

    my $found = any {/\A\s*\[\s*(?:profile\s+)?default\s*\]/xsm} <$fh>;

    close $fh
      or croak sprintf 'ERROR: could not read [%s]: %s', $file, $OS_ERROR;

    return $TRUE
      if $found;
  }

  return $FALSE;
}

########################################################################
# Returns the DNS profile and where it came from. The profile is undefined
# if the credentials do not come from a profile.
########################################################################
sub select_route53_profile {
########################################################################
  my ($self) = @_;

  my $profile = $self->get_route53_profile;

  return ( $profile, 'command line' )
    if $profile;

  return ( undef, $ROUTE53_ENVIRONMENT )
    if _has_route53_credentials();

  my $config = $self->get_config // {};

  my $config_profile = ( $config->{route53} // {} )->{profile};

  return ( $config_profile, 'config' )
    if $config_profile;

  return ( $self->get_profile, 'same as the stack' );
}

########################################################################
sub _has_route53_credentials {
########################################################################
  my @names = qw(AWS_ROUTE53_ACCESS_KEY_ID AWS_ROUTE53_SECRET_ACCESS_KEY);

  my @missing = grep { !$ENV{$_} } @names;

  # do not use other credentials, they may be for another account
  die sprintf "ERROR: %s is not set, but %s is\n", $missing[0], ( grep { $_ ne $missing[0] } @names )[0]
    if @missing == 1;

  return @missing ? $FALSE : $TRUE;
}

########################################################################
# Options for the Route 53 client
########################################################################
sub route53_credentials {
########################################################################
  my ($self) = @_;

  my ( $profile, $source ) = $self->select_route53_profile;

  my $environment = $source eq $ROUTE53_ENVIRONMENT;

  return (
    profile            => $profile,
    no_profile         => $environment ? $TRUE          : $self->route53_no_profile($profile),
    credentials_prefix => $environment ? 'AWS_ROUTE53_' : $EMPTY,
  );
}

########################################################################
# A DNS profile that was named is used even if the other credentials were
# found in the environment. --no-profile means no profiles at all.
########################################################################
sub route53_no_profile {
########################################################################
  my ( $self, $dns_profile ) = @_;

  return $FALSE
    if !$self->get_no_profile;

  my $source = $self->get_profile_source;

  # the same profile for DNS is replaced by the same credentials
  return $TRUE
    if !$dns_profile || $source eq '--no-profile';

  return $source eq $NO_PROFILES && $dns_profile eq ( $self->get_config->{profile} // q{} ) ? $TRUE : $FALSE;
}

########################################################################
# Resources are created in this profile's account, so don't use one that
# may be a surprise without saying so.
########################################################################
sub _check_profile {
########################################################################
  my ( $self, $profile, $source ) = @_;

  return
    if $self->get_no_profile;

  if ( $source eq 'default' ) {
    $self->log_warn( 'init-defaults: no profile was selected, using [%s]. Use --profile or AWS_PROFILE to select one.',
      $profile );
  }
  elsif ( $source eq 'config' && $ENV{AWS_PROFILE} && $ENV{AWS_PROFILE} ne $profile ) {
    $self->log_warn( 'init-defaults: using profile [%s] from the configuration file, not [%s] from AWS_PROFILE.',
      $profile, $ENV{AWS_PROFILE} );
  }

  return;
}

########################################################################
sub _init_route53 {
########################################################################
  my ($self) = @_;

  my $command = $self->command;

  my @route53_commands = qw(apply plan list-zones delete-http-service destroy);

  return
    if none { $command eq $_ } @route53_commands;

  my $config = $self->get_config;

  $self->log_trace( sub { return Dumper( [ alb => $config->{alb}, $self->get_http ] ) } );

  my ( $route53_config, $domain ) = @{$config}{qw(route53 domain)};

  if ( !$route53_config ) {
    $route53_config = {};
    $config->{route53} = $route53_config;
  }

  my ( $profile, $source ) = $self->select_route53_profile;

  my %credentials = $self->route53_credentials;

  $self->set_route53_source($source);

  # like the main profile, a profile is only recorded if it was used
  if ( defined $profile && !$credentials{no_profile} ) {
    $route53_config->{profile} = $profile;
  }

  my $zone_id = $route53_config->{zone_id};

  $self->log_debug(
    sub {
      return Dumper(
        [ route53_profile => $profile,
          source          => $source,
        ]
      );
    }
  );

  my $route53 = $self->fetch_route53(
    hosted_zone_id => $zone_id,
    elb            => $self->get_elbv2,
    %credentials,
  );

  return
    if !$self->get_http && $command =~ /apply|plan|list-zones|destroy/xsm;

  my $alb_type     = $config->{alb}->{type} // ( $self->is_https ? 'public' : 'private' );
  my $provisioning = $command eq 'apply' || $command eq 'plan';

  if ( !$zone_id ) {
    my $zone_type = $alb_type;

    $self->log_warn( 'init-route53: zone_id is required for a [%s] ALB', $zone_type );

    $self->log_warn( 'init-route53: ...attempting to find a [%s] hosted zone', $zone_type );

    my $hosted_zone = $route53->find_hosted_zone( $domain, $zone_type );
    $route53->check_result( message => 'ERROR: could not list hosted zones' );
    $self->benchmark('route53');

    log_die( $self, 'init-route53: ERROR: no hosted zone of type [%s] found in this account for domain: [%s]',
      $zone_type, $domain )
      if !$hosted_zone || !@{$hosted_zone};

    $zone_id = basename( $hosted_zone->[0]->{Id} );
    $route53_config->{zone_id} = $zone_id;
    $route53->set_hosted_zone_id($zone_id);

    return
      if !$provisioning || $alb_type ne 'private';
  }

  # Validate explicit zones on every plan/apply, including cached configurations.
  return
    if $self->get_cache && !$provisioning;

  $self->log_info( 'init-route53: validating hosted zone id: [%s]...', $zone_id );

  my $zone = eval {
    return $route53->validate_hosted_zone(
      zone_id  => $zone_id,
      domain   => $domain,
      alb_type => $alb_type,
      $provisioning ? ( vpc_id => $config->{vpc_id} ) : (),
    );
  };

  my $err = $EVAL_ERROR;

  if ( $zone && !$err ) {
    $self->log_info( 'init-route53: hosted zone id: [%s/%s]', $zone->{Id}, $zone->{Name} );
    return;
  }

  # output a helpful table of hosted zones for this domain
  $self->log_warn( "\n" . $self->display_hosted_zones($domain) );

  ($err) = split /\n/, $err;

  log_die( $self, $err );

  return;
}

1;
