package App::FargateStack::CreateStack;

use strict;
use warnings;

use App::FargateStack::Constants;
use Carp;
use CLI::Simple::Constants qw(:booleans :chars);
use English qw(-no_match_vars);
use Fcntl qw(O_CREAT O_EXCL O_TRUNC O_WRONLY);
use YAML qw(Dump);

use Role::Tiny;

########################################################################
sub cmd_create_stack {
########################################################################
  my ($self) = @_;

  my ( $app_name, @args ) = $self->get_args;

  croak 'ERROR: application name or task clause required'
    if !defined $app_name || !length $app_name;

  # Retain the shorthand used by the website and existing scripts.
  if ( $app_name =~ /\A(?:daemon|https?|scheduled|task):(.+)\z/xsm ) {
    unshift @args, $app_name;
    $app_name = $1;
    carp sprintf 'WARNING: no app name provided...using the task name: [%s]', $app_name;
  }

  croak 'ERROR: app names should only have a-z_-0-9 characters'
    if lc $app_name !~ /\A[[:lower:]\d_-]+\z/xsm;

  my $config = { app => { name => $app_name }, tasks => {} };

  my ( $profile, $region, $dns_profile ) = ( $self->get_profile, $self->get_region, $self->get_route53_profile );

  $config->{profile} = $profile
    if defined $profile;

  $config->{region} = $region
    if defined $region;

  $config->{route53}->{profile} = $dns_profile
    if defined $dns_profile;

  while (@args) {
    my ( $type, $name ) = split /:/xsm, shift @args, 2;

    croak 'ERROR: start your task definition with daemon|task|scheduled|http|https'
      if !defined $type || $type !~ /\A(?:daemon|https?|scheduled|task)\z/xsm;

    croak sprintf 'ERROR: %s task name required', $type
      if !defined $name || !length $name;

    croak sprintf 'ERROR: duplicate task name [%s]', $name
      if exists $config->{tasks}->{$name};

    my $task = { type => $type eq 'scheduled' ? 'task' : $type };

    my %options;
    while ( @args && $args[0] !~ /\A(?:daemon|task|scheduled|https?):/xsm ) {
      my $argument = shift @args;
      my ( $key, $value ) = split /:/xsm, $argument, 2;

      croak sprintf 'ERROR: expected key:value for task [%s]: [%s]', $name, $argument
        if !defined $value;

      if ( $key eq 'env' || $key eq 'environment' ) {
        $self->parse_environment_option( task => $task, tag => [$argument] );
        next;
      }

      croak sprintf 'ERROR: unrecognized option [%s] for task [%s]', $key, $name
        if $key !~ /\A(?:image|schedule|domain|waf|autoscaling|efs|queue|bucket)\z/xsm;

      croak sprintf 'ERROR: duplicate option [%s] for task [%s]', $key, $name
        if exists $options{$key};

      $options{$key} = $value;
    }

    croak sprintf 'ERROR: task [%s] does not have an image', $name
      if !length( $options{image} // q{} );

    $task->{image} = $options{image};

    croak 'ERROR: scheduled tasks must have a schedule'
      if $type eq 'scheduled' && !length( $options{schedule} // q{} );

    if ( exists $options{schedule} ) {
      croak 'ERROR: schedule is only available for task or scheduled clauses'
        if $task->{type} ne 'task';

      croak 'ERROR: schedule requires a value'
        if !length $options{schedule};

      $task->{schedule} = $options{schedule};
    }

    if ( $type =~ /\Ahttps?\z/xsm ) {
      croak 'ERROR: HTTP and HTTPS services must have a domain'
        if !length( $options{domain} // q{} );

      # The stack model has one domain. Multiple web services are
      # validated downstream, not by this translator.
      $config->{domain} = $options{domain};
    }
    elsif ( exists $options{domain} ) {
      croak 'ERROR: domain is only available for HTTP and HTTPS clauses';
    }

    if ( exists $options{waf} ) {
      croak 'ERROR: waf option is only available for https services'
        if $type ne 'https';

      croak 'ERROR: waf requires a value'
        if !length $options{waf};

      $self->parse_waf_option( task => $task, config => $config, tag => 'waf:' . $options{waf} );
    }

    if ( exists $options{autoscaling} ) {
      croak 'ERROR: autoscaling option is only available for http and daemon services'
        if $type !~ /\A(?:https?|daemon)\z/xsm;

      $self->parse_autoscaling_option( task => $task, config => $config, tag => 'autoscaling:' . $options{autoscaling} );
    }

    $self->parse_efs_option( task => $task, config => $config, value => $options{efs} )
      if exists $options{efs};

    foreach my $resource ( grep { exists $options{$_} } qw(queue bucket) ) {
      $self->parse_resource_option( resource => $resource, config => $config, value => $options{$resource} );
    }

    $config->{tasks}->{$name} = $task;
  }

  croak 'ERROR: at least one task clause required'
    if !keys %{ $config->{tasks} };

  my $config_name = $self->get_config_name // "$app_name.yml";
  my $yaml        = Dump($config);

  if ( $self->get_update ) {
    my $flags = O_WRONLY | O_CREAT | ( $self->get_force ? O_TRUNC : O_EXCL );

    if ( !sysopen my $fh, $config_name, $flags ) {
      croak sprintf 'ERROR: %s already exists. Use --force to overwrite', $config_name
        if $OS_ERROR{EEXIST};

      croak sprintf 'ERROR: cannot write [%s]: %s', $config_name, $OS_ERROR;
    }
    else {
      print {$fh} $yaml
        or croak sprintf 'ERROR: cannot write [%s]: %s', $config_name, $OS_ERROR;

      close $fh
        or croak sprintf 'ERROR: cannot close [%s]: %s', $config_name, $OS_ERROR;
    }

    # The stub is complete at this point, so a failure here is not fatal.
    if ( $self->get_history && !eval { $self->remember_stack($config_name); $TRUE; } ) {
      carp sprintf 'WARNING: could not save [%s] as the default configuration: %s', $config_name, $EVAL_ERROR;
    }
  }

  print {*STDOUT} $yaml;

  return $SUCCESS;
}

########################################################################
# efs:[filesystem-id:]mount-point[,readonly][,authorize_ingress]
#
# Without an id the filesystem belongs to the stack, and is shared by all
# of the tasks that mount it.
########################################################################
sub parse_efs_option {
########################################################################
  my ( $self, %args ) = @_;

  my ( $task, $config, $value ) = @args{qw(task config value)};

  my ( $mount, @flags ) = split /,/xsm, $value, -1;

  my ( $id, $mount_point ) = ( $mount // q{} ) =~ m{\A(?:(fs-[[:xdigit:]]+):)?(/[^:\s]+)\z}xsm;

  croak sprintf 'ERROR: efs should be efs:/mount-point or efs:filesystem-id:/mount-point, not [efs:%s]', $value
    if !$mount_point;

  my $efs = { mount_point => $mount_point };

  foreach my $flag (@flags) {
    croak sprintf 'ERROR: unrecognized efs option [%s], use readonly or authorize_ingress', $flag
      if $flag !~ /\A(?:readonly|authorize_ingress)\z/xsm;

    croak 'ERROR: authorize_ingress is only for an existing filesystem'
      if $flag eq 'authorize_ingress' && !$id;

    $efs->{$flag} = 'true';
  }

  if ($id) {
    $efs->{id} = $id;
  }
  else {
    $config->{efs} //= { name => sprintf '%s-data', $config->{app}->{name} };
  }

  $task->{efs} = $efs;

  return;
}

########################################################################
# queue:name and bucket:name[,readonly]
#
# A stack has one of each. Tasks may repeat it, but not change it.
########################################################################
sub parse_resource_option {
########################################################################
  my ( $self, %args ) = @_;

  my ( $resource, $config, $value ) = @args{qw(resource config value)};

  my ( $name, @flags ) = split /,/xsm, $value, -1;

  my %is_valid = (
    queue  => qr/\A[[:alnum:]_-]{1,80}(?:[.]fifo)?\z/xsm,
    bucket => qr/\A[[:lower:]\d][[:lower:]\d.-]{1,61}[[:lower:]\d]\z/xsm,
  );

  croak sprintf 'ERROR: invalid %s name [%s]', $resource, $name // q{}
    if ( $name // q{} ) !~ $is_valid{$resource};

  my $settings = { name => $name };

  foreach my $flag (@flags) {
    croak sprintf 'ERROR: unrecognized %s option [%s]', $resource, $flag
      if $resource ne 'bucket' || $flag ne 'readonly';

    $settings->{readonly} = 'true';
  }

  my $current = $config->{$resource} // $settings;

  croak sprintf 'ERROR: a stack has one %s, but there are two: [%s] and [%s]', $resource, $current->{name}, $name
    if $current->{name} ne $name;

  croak sprintf 'ERROR: %s [%s] should be readonly for all tasks or none, they share a role', $resource, $name
    if ( $current->{readonly} // q{} ) ne ( $settings->{readonly} // q{} );

  $config->{$resource} = $settings;

  return;
}

########################################################################
sub remember_stack {
########################################################################
  my ( $self, $config_name ) = @_;

  if ( !-d '.fargatestack' ) {
    mkdir '.fargatestack'
      or croak sprintf 'could not create .fargatestack: %s', $OS_ERROR;
  }

  $self->write_json_file( '.fargatestack/defaults.json', { config => $config_name } );

  return;
}

########################################################################
sub parse_environment_option {
########################################################################
  my ( $self, %args ) = @_;

  my ( $task, $environment ) = @args{qw(task tag)};

  foreach my $tag ( @{$environment} ) {
    my ( undef, $assignment ) = split /:/xsm, $tag,        2;
    my ( $key,  $value )      = split /=/xsm, $assignment, 2;

    croak sprintf 'ERROR: malformed environment declaration [%s]', $tag
      if !defined $key || !defined $value || $key !~ /\A[A-Za-z_][A-Za-z_0-9]*\z/xsm;

    $task->{environment}->{$key} = $value;
  }

  return;
}

########################################################################
sub parse_autoscaling_option {
########################################################################
  my ( $self, %args ) = @_;

  my ( $config, $task, $autoscaling ) = @args{qw(config task tag)};

  my $autoscaling_config = $task->{autoscaling} = {
    min_capacity       => $DEFAULT_AUTOSCALING_MIN_CAPACITY,
    max_capacity       => $DEFAULT_AUTOSCALING_MAX_CAPACITY,
    scale_out_cooldown => $DEFAULT_AUTOSCALING_SCALE_OUT_COOLDOWN,
    scale_in_cooldown  => $DEFAULT_AUTOSCALING_SCALE_IN_COOLDOWN,
  };

  my ( undef,   $expression )   = split /:/xsm, $autoscaling, 2;
  my ( $metric, $metric_value ) = split /=/xsm, $expression,  2;

  croak 'ERROR: metric must be cpu or requests'
    if !defined $metric || $metric !~ /\A(?:cpu|requests)\z/xsm;

  croak "ERROR: requests can only be used with http services\n"
    if $metric eq 'requests' && $task->{type} !~ /^http/xsm;

  croak 'ERROR: autoscaling metric value is empty'
    if defined $metric_value && !length $metric_value;

  if ( !defined $metric_value ) {
    $metric_value = $metric eq 'cpu' ? $DEFAULT_CPU_SCALING_LEVEL : $DEFAULT_REQUESTS_SCALING_LEVEL;
  }

  # TBD: check for sane values
  $autoscaling_config->{$metric} = $metric_value;

  return;
}

########################################################################
sub parse_waf_option {
########################################################################
  my ( $self, %args ) = @_;

  my ( $config, $task, $waf ) = @args{qw(config task tag)};

  $config->{alb}->{waf} = { enabled => 'true' };

  my ( undef, $rule_list ) = split /:/xsm, $waf, 2;

  my @rules;

  if ( $rule_list =~ /^(?:enabled|true|default)$/xsm ) {
    push @rules, 'default';
  }
  else {
    @rules = split /,/xsm, $rule_list;
  }

  if (@rules) {
    $config->{alb}->{waf}->{managed_rules} = \@rules;
  }

  return;
}

########################################################################
sub resolve_image_name {
########################################################################
  my ( $self, $image_name ) = @_;

  return $image_name
    if $image_name =~ m{/}xsm;

  # ECR shorthand (repo[:tag]) in current account
  my ( $repo, $tag ) = split /:/xsm, $image_name, 2;
  $tag //= 'latest';

  my $ecr    = $self->fetch_ecr;
  my $images = $ecr->describe_images( $repo, 'imageDetails' );

  return $image_name
    if !$images || !@{$images};

  return sprintf '%s.dkr.ecr.%s.amazonaws.com/%s:%s', $self->get_account, $self->get_region, $repo, $tag;
}

1;
