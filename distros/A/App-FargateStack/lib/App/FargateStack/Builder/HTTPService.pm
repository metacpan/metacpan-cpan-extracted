package App::FargateStack::Builder::HTTPService;

use strict;
use warnings;

use Carp;
use Data::Dumper;
use English qw(-no_match_vars);
use List::Util qw(none any);

use App::FargateStack::Constants;
use App::FargateStack::Ownership qw(owner_tag certificate_arn resource_boolean retain_resource);
use App::FargateStack::Builder::Utils qw(log_die backend_port backend_ingress_ports);

use Role::Tiny;

########################################################################
sub build_http_service {
########################################################################
  my ($self) = @_;

  my ( $config, $dryrun, $security_groups ) = $self->common_args(qw(config dryrun security_groups));

  $self->create_alb();

  $self->benchmark('http-service:create-alb');

  my $fargate_sg = $security_groups->{fargate}->{group_id};
  my $alb_sg     = $security_groups->{alb}->{group_id};

  my $ec2 = $self->fetch_ec2;

  my $task = $config->{tasks}->{ $self->get_http };

  foreach my $port ( backend_ingress_ports($task) ) {
    if ( $fargate_sg && $alb_sg && $ec2->is_sg_authorized( $fargate_sg, $alb_sg, $port ) ) {
      $self->log_info( 'http-service: ALB ingress on port [%s] already authorized...skipping', $port );
      next;
    }

    $self->log_warn(
      'http-service: security-group-ingress: ALB [%s] to Fargate [%s] on port [%s]...%s',
      $alb_sg     // '???',
      $fargate_sg // '???',
      $port, $dryrun
    );

    if ( !$dryrun ) {
      $ec2->authorize_security_group_ingress( group_id => $fargate_sg, source_group => $alb_sg, port => $port );
      $ec2->check_result(
        message => 'ERROR: could not authorize ingress from ALB security group: [%s]',
        params  => [$alb_sg],
        regexp  => qr/InvalidPermission\.Duplicate|already\sexists/xsmi,
      );
    }
  }

  $self->create_target_group();
  $self->benchmark('http-service:create-target-group');

  $self->create_listeners();
  $self->benchmark('http-service:create-listeners');

  if ( $self->is_https ) {
    $self->attach_certificate();
  }

  return $TRUE;
}

########################################################################
sub attach_certificate {
########################################################################
  my ($self) = @_;

  my ( $config, $dryrun, $alb ) = $self->common_args(qw(config dryrun alb));

  my $domain = $config->{domain};

  my $alb_arn = $alb->{arn};

  my $elb = $self->fetch_elbv2;

  if ( !$alb_arn || $alb_arn =~ /[?]{3}/xsm ) {
    $self->log_warn('http-service: no ALB created yet, cannot attach certificate');
    return;
  }

  my $port = $alb->{port} // 443;
  my ($listener) = $elb->get_listener_by_port( $alb_arn, $port );

  log_die( $self, 'ERROR: could not find listener for ALB [%s] on port [%s]', $alb_arn, $port )
    if !$listener;

  my $listener_arn = $listener->{ListenerArn};

  my $certificates = $elb->list_certificates($listener_arn);

  log_die( $self, 'ERROR: could not list certificates for ALB: [%s]', $alb_arn )
    if !$certificates;

  $self->log_trace( sub { return Dumper( [ certificates => $certificates ] ); } );

  my $certificate_arn = certificate_arn( $config, $config->{tasks}->{ $self->get_http } );

  if ($certificate_arn) {
    if ( any { $_ eq $certificate_arn } @{$certificates} ) {
      $self->log_info( 'http-service: certificate for [%s] already attached to listener...skipping', $domain );
      return;
    }
  }

  $self->log_warn( 'http-service: certificate for [%s] will be added to listener...%s', $domain, $dryrun );

  return
    if $dryrun;

  log_die( $self, 'http-service: no certificate arn' )
    if !$certificate_arn;

  my $result = $elb->add_listener_certificate( $listener_arn, $certificate_arn );

  log_die( $self, "ERROR: could not add certificate [%s] to ALB [%s]\n%s", $certificate_arn, $alb_arn, $elb->get_error )
    if !$result;

  $self->log_warn( 'http-service: successfully added certificate for [%s] to ALB', $domain );

  return;
}

########################################################################
sub fetch_listeners_by_port {
########################################################################
  my ( $self, $alb_arn ) = @_;

  my $elb = $self->get_elbv2;

  my $listeners = $elb->describe_listeners( $alb_arn, q{Listeners} );
  $elb->check_result( message => 'ERROR: could not describe listeners for [%s]', $alb_arn );

  return $listeners ? map { ( $_->{Port} => $_ ) } @{$listeners} : ();
}

########################################################################
sub create_listeners {
########################################################################
  my ($self) = @_;

  my ( $config, $dryrun ) = $self->common_args(qw(config dryrun));

  my $elb = $self->get_elbv2;

  my ( $alb_arn, $alb_type, $alb_port, $alb_redirect ) = @{ $config->{alb} }{qw(arn type port redirect_80)};

  if ( !defined $alb_redirect && $self->is_https ) {
    $config->{alb}->{redirect_80} = $alb_redirect = $TRUE;
  }

  if ( !$alb_arn ) {
    $self->log_info( 'http-service: deferring listener creation, no ALB yet...%s', $dryrun );
    return;
  }

  my $service = $config->{tasks}->{ $self->get_http };

  my $target_group_arn = $service->{target_group_arn};
  my $certificate_arn  = certificate_arn( $config, $service );

  my %listeners_by_port = $self->fetch_listeners_by_port($alb_arn);

  my %default_actions = ( $alb_port => [ { Type => 'forward', 'TargetGroupArn' => $target_group_arn } ] );

  if ( $self->is_https && $alb_redirect ) {
    $default_actions{80} = [
      { Type           => 'redirect',
        RedirectConfig => {
          Protocol   => 'HTTPS',
          Port       => sprintf( '%s', $alb_port ),
          StatusCode => 'HTTP_301'
        }
      }
    ];
  }

  my $domain = $config->{domain};
  my @ports  = keys %default_actions;

  my $needs_cert = $self->has_https_service;

  log_die( $self, 'ERROR: no certificate ARN for HTTPS listener' )
    if $needs_cert && !$dryrun && !$certificate_arn;

  foreach my $port (@ports) {
    my $https = $needs_cert && $port == $alb_port;

    # create listener returns listener configuration
    if ( !$listeners_by_port{$port} ) {
      $self->log_warn( 'http-service: listener for port [%s] will be created...%s', $port, $dryrun );

      $self->inc_required_resources(
        listeners => [
          sub {
            my ($dryrun) = @_;

            return 'arn:???'
              if $dryrun;

            my ($listener) = $elb->get_listener_by_port( $alb_arn, $port );

            return $listener ? $listener->{ListenerArn} : q{};
          }
        ]
      );

      if ( !$dryrun ) {
        $listeners_by_port{$port} = $elb->create_listener(
          alb_arn         => $alb_arn,
          port            => $port,
          default_actions => $default_actions{$port},
          protocol        => $https ? 'HTTPS' : 'HTTP',
          $https ? ( certificate_arn => $certificate_arn ) : (),
        );

        $elb->check_result( message => 'ERROR: could not create listener for port: [%s]', $port );
      }
    }
    else {
      $self->log_info( 'http-service: listener for port [%s] exists...skipping', $port );
      $self->inc_existing_resources( listeners => [ $listeners_by_port{$port}->{ListenerArn} ] );

      # attach_certificate checks existing listener certificates after rule creation.
    }
  }

  foreach my $port (@ports) {

    my $listener = $listeners_by_port{$port};

    $self->log_debug(
      Dumper(
        [ listener => $listener,
          port     => $port
        ]
      )
    );

    my $rules = $listener ? $elb->fetch_rules_by_domain( $domain, $listener->{ListenerArn} ) : [];

    $self->log_trace( sub { return Dumper( [ rules => $rules ] ); } );

    if ( $rules && @{$rules} ) {
      $self->log_info( 'http-service: listener rule for port: [%s] exists...skipping', $port );
      $self->inc_existing_resources( listener_rules => [ map { $_->{RuleArn} } @{$rules} ] );
      next;
    }

    $rules = $listener ? $elb->describe_rules( $listener->{ListenerArn}, 'Rules' ) : [];
    $elb->check_result( message => 'ERROR: could not describe rules on port [%s]', $port )
      if $listener;

    # find next priority
    my @priorities
      = sort { $a <=> $b } map { $_->{Priority} } grep { $_->{Priority} =~ /^\d+$/xsm } @{$rules};

    my $priority = @priorities ? $priorities[-1] + 1 : 100;

    $self->log_warn( 'http-service: listener rule for [%s] on port: [%s] will be created...%s', $domain, $port, $dryrun );

    $self->inc_required_resources(
      listener_rules => [
        sub {
          my ($dryrun) = @_;

          return 'arn:???'
            if $dryrun;

          my $rules = $elb->fetch_rule_arns_by_domain( $domain, $listener->{ListenerArn} );

          return q{}
            if !$rules;

          return join q{, }, @{$rules};
        }
      ]
    );

    if ( !$dryrun ) {
      my $conditions = [ { Field => 'host-header', Values => [$domain] } ];

      $elb->create_rule(
        listener_arn   => $listener->{ListenerArn},
        priority       => $priority,
        conditions     => $conditions,
        default_action => $default_actions{$port}
      );
      $elb->check_result( message => 'ERROR: could not create listener rule on port [%s]', $port );
    }
  }

  return;
}

########################################################################
sub create_target_group {
########################################################################
  my ($self) = @_;

  my ( $config, $tasks, $dryrun ) = $self->common_args(qw(config tasks dryrun));

  my $elb = $self->fetch_elbv2;

  # we would not be here unless we have an HTTP service
  my $task_name = $self->get_http;
  my $task      = $tasks->{$task_name};

  $task->{target_group_name} //= $self->create_default('target-group-name');
  my $target_group_name = $task->{target_group_name};

  if ( my $target_group = $elb->target_group_exists($target_group_name) ) {
    $self->log_info( 'http-service: target group [%s] exists...skipping', $target_group_name );

    $task->{target_group_arn} = $target_group->{TargetGroupArn};

    $self->inc_existing_resources( target_group => $task->{target_group_arn} );
  }
  else {
    $self->log_warn( 'http-service: target group [%s] will be created...%s', $target_group_name, $dryrun );

    $self->inc_required_resources(
      target_group => sub {
        my ($dryrun) = @_;
        return $dryrun ? "arn:???/$target_group_name" : $task->{target_group_arn};
      }
    );

    my $health_check = $task->{health_check} // {};

    if ( !defined $task->{health_check} || resource_boolean( $health_check, 'enabled', $FALSE ) ) {
      $health_check->{enabled} //= 'true';
      $health_check->{port}    //= backend_port($task);
      $health_check->{path}    //= q{/};

      $health_check->{interval_seconds}          //= $DEFAULT_HEALTH_CHECK_INTERVAL;
      $health_check->{timeout_seconds}           //= $DEFAULT_HEALTH_CHECK_TIMEOUT;
      $health_check->{healthy_threshold_count}   //= $DEFAULT_HEALTH_HEALTHY_CHECK_THRESHOLD;
      $health_check->{unhealthy_threshold_count} //= $DEFAULT_HEALTH_UNHEALTHY_CHECK_THRESHOLD;

      $health_check->{matcher} //= '200';
    }
    else {
      log_die( $self, 'ERROR: health checks must be enabled' );
    }

    $task->{health_check} = $health_check;

    $self->log_debug( sub { return Dumper( [ health_check => $health_check ] ); } );

    if ( !$dryrun ) {

      $task->{target_group_arn} = $elb->create_target_group(
        name         => $target_group_name,
        port         => backend_port($task),
        health_check => $health_check,
      );

      $elb->check_result( message => 'ERROR: could not create target group:[%s]', params => [$target_group_name] );

      $self->log_info( "\tarn: %s", $task->{target_group_arn} );
    }
  }

  return;
}

########################################################################
sub is_https { goto &has_https_service; }
########################################################################
sub has_https_service {
########################################################################
  my ($self) = @_;

  my $services = $self->get_config->{tasks};

  my $http_service = $self->get_http;

  return
    if !$http_service;

  return $services->{$http_service}->{type} eq 'https' ? $http_service : $EMPTY;
}

########################################################################
sub create_alb {
########################################################################
  my ($self) = @_;

  my ( $config, $dryrun, $alb, $security_groups ) = $self->common_args(qw(config dryrun alb security_groups));

  if ( !$alb ) {
    $alb = $config->{alb} = {};
    $config->{alb} = $alb;
  }

  if ( !$security_groups ) {
    $security_groups = $config->{security_groups} = {};
    $config->{security_groups} = $security_groups;
  }

  my $elb = $self->fetch_elbv2();
  my $ec2 = $self->fetch_ec2;

  retain_resource( $alb, $FALSE );

  my $alb_type = $alb->{type} // ( $self->is_https ? 'public' : 'private' );
  my $scheme   = $alb_type eq 'public' ? 'internet-facing' : 'internal';

  # if we have defined one in the config, verify
  if ( my $alb_arn = $alb->{arn} ) {

    my $alb_info = $elb->describe_load_balancer($alb_arn);
    $elb->check_result( message => 'ERROR: could not describe load balancer: [%s]', $alb_arn );

    log_die( $self, 'ERROR: load balancer [%s] not found', $alb_arn )
      if !$alb_info;

    log_die( $self, 'ERROR: load balancer [%s] is not an application ALB of scheme [%s]', $alb_arn, $scheme )
      if ( $alb_info->{Type} // q{} ) ne 'application' || ( $alb_info->{Scheme} // q{} ) ne $scheme;

    $self->set_alb($alb_info);

    my ( $alb_name, $alb_security_groups ) = @{$alb_info}{qw(LoadBalancerName SecurityGroups)};

    $self->log_trace( sub { return Dumper( [ alb => $alb_info ] ); } );

    $self->log_info( 'http-service: load balancer [%s] defined in config and verified...skipping', $alb_name );

    $self->inc_existing_resources( alb => $alb_arn );

    my $alb_sg = $security_groups->{alb}->{group_id};

    my $listener_port = $alb->{port} // ( $self->is_https ? 443 : 80 );

    if ( !$alb_sg ) {
      $self->log_info('http-service: no ALB security group in configuration...looking...');

      # Find a security group allowing the configured listener port.

      foreach my $group_id ( @{$alb_security_groups} ) {
        my $rules = $ec2->describe_security_group_rules( group_id => $group_id, query => 'SecurityGroupRules' );
        $ec2->check_result( message => 'ERROR: could not describe security group rules for: [%s]', $group_id );

        my ($rule)
          = grep { defined $_->{IsEgress} && !$_->{IsEgress} && defined $_->{ToPort} && $_->{ToPort} == $listener_port }
          @{ $rules // [] };

        next if !$rule;

        $alb_sg = $rule->{GroupId};
        last;
      }

      if ($alb_sg) {
        $self->log_warn(
          'http-service: found a security group for ALB [%s] with port [%s] ingress, using [%s]',
          $alb_info->{LoadBalancerName},
          $listener_port, $alb_sg
        );
      }
    }

    if ( !$alb_sg ) {
      $alb_sg = $alb_security_groups->[0];

      $self->log_warn( 'http-service: could not find a security group for ALB [%s] with port [%s] ingress, using [%s]',
        $alb_name, $listener_port, $alb_sg );
    }

    $security_groups->{alb}->{group_id}   = $alb_sg;
    $security_groups->{alb}->{group_name} = $ec2->find_security_group_name($alb_sg);

    $self->inc_existing_resources( security_groups => [$alb_sg] );

    return;
  }

  # --create-alb forces creation of a new ALB
  if ( !$self->get_create_alb && !$alb->{create} ) {
    $self->log_error( 'http-service: WARNING - no ALB ARN defined in configuration...looking for %s ALB', $alb_type );

    my ( $alb_arn, $security_group_id ) = eval { return $elb->find_alb($alb_type); };
    my $err = $EVAL_ERROR;

    if ( !$alb_arn || $err ) {
      if ( $err =~ /no\salbs/xsmi ) {
        $self->log_error( 'http-service: no %s ALBs were found in this VPC...a new ALB will be created...%s',
          $alb_type, $dryrun );
      }
      elsif ( $err =~ /more\sthan\sone/xsmi ) {
        $self->log_die(
          'http-service: more than 1 %s ALBs were found...add the ARN to your configuration file or use the --create-alb option.',
          $alb_type
        );
      }
      else {
        die "$err";
      }
    }

    $self->log_trace(
      sub {
        return Dumper(
          [ alb_arn        => $alb_arn,
            security_group => $security_group_id
          ]
        );
      }
    );

    my $security_group_name;
    my $is_valid_alb;

    if ($alb_arn) {
      $security_group_name = $ec2->find_security_group_name($security_group_id);

      $is_valid_alb = $elb->validate_alb(
        arn    => $alb_arn,
        scheme => $scheme
      );
    }

    if ( $alb_arn && $is_valid_alb ) {

      # set this for later
      $self->set_alb( $elb->get_alb );

      $self->log_error( 'http-service: Found an existing ALB (%s)...will be added to configuration.', $alb_arn );

      $security_groups->{alb}->{group_id} = $security_group_id;
      $security_groups->{alb}->{name}     = $security_group_name;

      $alb->{arn}  = $alb_arn;
      $alb->{name} = $self->get_alb->{LoadBalancerName};

      $self->inc_existing_resources( alb => $config->{alb}->{name} );

      # me may still need to attach Fargate's security group to this ALB
      # check to see if fargate's security group is already attached

      my $alb_security_groups = $is_valid_alb->{SecurityGroups};

      my $fargate_sg = $security_groups->{fargate}->{group_id} // 'not-provisioned-yet';

      if ( none { $_ eq $fargate_sg } @{$alb_security_groups} ) {
        $self->log_warn( 'http-service: will add security group %s to load balancer...%s', $fargate_sg, $dryrun );

        if ( !$dryrun ) {
          $elb->set_security_groups( $alb_arn, @{$alb_security_groups}, $fargate_sg );
          $elb->check_result( message => 'ERROR: could not set security groups for [%s]', $alb_arn );
          $alb->{attached_task_sg} = $fargate_sg;
        }
      }
      else {
        $self->log_info( 'http-service: security group %s already attached...skipping', $fargate_sg );
      }

      return;
    }
  }

  # create an alb
  if ( $self->get_create_alb || $alb->{create} ) {
    $self->log_warn( 'http-service: ALB creation forced by configuration or option...will be created...%s', $dryrun );
  }
  else {
    $self->log_error(
      'http-service: no ALB defined in your configuration and no usable ALB found...an ALB will be created...%s', $dryrun );
  }

  my $alb_name = $alb->{name} // $self->create_default('alb-name');
  _validate_elb_name( 'load balancer', $alb_name, 'alb.name' );
  $alb->{name} = $alb_name;

  my $subnets = $self->select_alb_subnets($alb_type);

  my $alb_sg = $self->create_alb_security_group;

  $self->inc_required_resources(
    alb => sub {
      my ($dryrun) = @_;
      return $dryrun ? "arn:???/$alb_name" : $alb->{arn};
    }
  );

  if ( !$dryrun ) {

    my $alb_info = $elb->create_load_balancer(
      name            => $alb_name,
      subnets         => $subnets,
      scheme          => $scheme,
      security_groups => [$alb_sg],
      tags            => { CreatedBy => owner_tag($config) },
    );

    $elb->check_result( message => 'ERROR: could not create load balancer: [%s]', $alb_name );

    my ($created) = @{ $alb_info->{LoadBalancers} // [] };

    log_die( $self, 'ERROR: no ARN returned for load balancer [%s]', $alb_name )
      if !$created || !$created->{LoadBalancerArn};

    $alb->{arn}   = $created->{LoadBalancerArn};
    $alb->{owner} = owner_tag($config);

    $self->set_alb($created);
  }

  return;
}

########################################################################
sub select_alb_subnets {
########################################################################
  my ( $self, $type ) = @_;

  my $configured = $self->get_subnets;
  my @ids        = @{ $configured->{$type} // [] };

  croak sprintf 'ERROR: a new ALB requires two %s subnets in different Availability Zones', $type
    if @ids < 2;

  my @private = @{ $configured->{private} // [] };

  croak 'ERROR: HTTP/HTTPS services require private task subnets'
    if !@private;

  my %requested = map { $_ => 1 } ( @ids, @private );

  my $ec2 = $self->fetch_ec2;

  my $result = $ec2->describe_subnets( { subnets => [ sort keys %requested ], query => 'Subnets' } );
  $ec2->check_result( message => 'ERROR: could not describe ALB and task subnets' );

  my %zones = map { $_->{SubnetId} => $_->{AvailabilityZone} } @{ $result // [] };

  my %private_zones = map { $zones{$_} => 1 } grep { $zones{$_} } @private;

  # Prefer ALB zones that can also host the service. Reuse the configured
  # subnet order within each group.
  my @preferred = grep { $zones{$_} && $private_zones{ $zones{$_} } } @ids;
  my @other     = grep { $zones{$_} && !$private_zones{ $zones{$_} } } @ids;

  croak 'ERROR: no private task subnet matches the proposed ALB Availability Zones'
    if !@preferred;

  my %seen;
  my @selected;

  foreach my $id ( @preferred, @other ) {
    next if $seen{ $zones{$id} }++;

    push @selected, $id;

    last if @selected == 2;
  }

  croak sprintf 'ERROR: a new ALB requires two %s subnets in different Availability Zones', $type
    if @selected < 2;

  return \@selected;
}

########################################################################
sub create_alb_security_group {
########################################################################
  my ($self) = @_;

  my ( $config, $dryrun, $app, $security_groups ) = $self->common_args(qw(config dryrun app security_groups));

  $security_groups //= {};
  $config->{security_groups} = $security_groups;

  # create security groups
  my $ec2 = $self->fetch_ec2;

  my $sg_name = $self->create_default('alb-security-group-name');

  my $result = $ec2->describe_security_group($sg_name);
  $ec2->check_result( message => 'ERROR: could not describe security group: [%s]', $sg_name );

  $self->log_debug( [ result => $result, error => $ec2->get_error ] );

  if ( !$result ) {
    $self->inc_required_resources( security_groups => [$sg_name] );
    $self->log_info( 'http-service: ALB security group [%s] will be created...%s', $sg_name, $dryrun );
  }
  else {
    $self->log_info( 'http-service: ALB security group [%s] exists...skipping', $sg_name );
  }

  my $sg = $result ? $result->{GroupId} : undef;

  my @allow_ports = ( $config->{alb}->{port}, $config->{alb}->{redirect_80} ? 80 : () );

  if ( !$sg && !$dryrun ) {
    my $sg_description = sprintf 'allow in-bound port(s): [%s] to %s-alb', join( q{,}, @allow_ports ), $app->{name};

    $sg = $ec2->create_security_group( $sg_name, $sg_description );
    $ec2->check_result( message => 'ERROR: could not create security group: [%s]', $sg_name );

    log_die( $self, 'ERROR: no ALB security group ID returned for: [%s]', $sg_name )
      if !$sg;
  }

  $sg //= 'sg-????';

  if ( !$dryrun ) {
    $security_groups->{alb}->{group_id} = $sg;
    $security_groups->{alb}->{name}     = $sg_name;
  }

  $self->log_info( 'http-service: authorizing ingress for [%s] on port(s): [%s]...%s',
    $sg, join( q{, }, @allow_ports ), $dryrun );

  if ( !$dryrun ) {
    foreach my $port (@allow_ports) {
      $ec2->authorize_security_group_ingress(
        group_id => $sg,
        port     => $port,
        cidr     => '0.0.0.0/0',
      );
      $ec2->check_result(
        message => 'ERROR: could not authorize ALB security group: [%s]',
        params  => [$sg],
        regexp  => qr/InvalidPermission\.Duplicate|already\sexists/xsmi,
      );
    }
  }

  return $sg;
}

########################################################################
sub check_elb_names {
########################################################################
  my ($self) = @_;

  my $config = $self->get_config;
  my $task   = $config->{tasks}->{ $self->get_http };
  my $alb    = $config->{alb} // {};

  _validate_elb_name( 'target group', $task->{target_group_name} // $self->create_default('target-group-name'),
    'target_group_name' )
    if !$task->{target_group_arn};

  # Without this option an existing ALB may be used, see create_alb.
  _validate_elb_name( 'load balancer', $alb->{name} // $self->create_default('alb-name'), 'alb.name' )
    if !$alb->{arn} && ( $self->get_create_alb || $alb->{create} );

  return $TRUE;
}

########################################################################
sub _validate_elb_name {
########################################################################
  my ( $type, $name, $setting ) = @_;

  my $reason;

  if ( length $name > 32 ) {
    $reason = sprintf 'it has %d characters and the maximum is 32', length $name;
  }
  elsif ( $name !~ /\A[[:alnum:]](?:[[:alnum:]-]*[[:alnum:]])?\z/xsm ) {
    $reason = 'it may only have letters, digits and hyphens, and may not begin or end with a hyphen';
  }
  elsif ( $type eq 'load balancer' && $name =~ /\Ainternal-/xsmi ) {
    $reason = 'AWS does not allow names that begin with "internal-"';
  }

  return $TRUE
    if !$reason;

  croak sprintf 'ERROR: invalid %s name [%s]: %s; change the app name or set %s', $type, $name, $reason, $setting;
}

########################################################################
sub check_domain_conflict {
########################################################################
  my ($self) = @_;

  my ( $config, $dryrun ) = $self->common_args(qw(config dryrun));

  my $domain  = $config->{domain};
  my $route53 = $self->fetch_route53;

  my $records = $route53->find_address_records( $config->{route53}->{zone_id}, $domain );
  $route53->check_result( message => 'ERROR: could not list DNS records for: [%s]', $domain );

  return $TRUE
    if !@{ $records // [] };

  my $alb_dns_name = lc( $self->_find_alb_dns_name // q{} );

  my ( @conflicts, $has_cname );

  foreach my $record ( @{$records} ) {
    my $alias = ( $record->{AliasTarget} // {} )->{DNSName};

    if ( defined $alias ) {
      ( my $target = lc $alias ) =~ s/\A(?:dualstack[.])?(.*?)[.]?\z/$1/xsm;

      next
        if length $alb_dns_name && $target eq $alb_dns_name;
    }

    $has_cname ||= $record->{Type} eq 'CNAME';

    push @conflicts, sprintf '%s %s', $record->{Type}, $alias // join q{,},
      map { $_->{Value} } @{ $record->{ResourceRecords} // [] };
  }

  return $TRUE
    if !@conflicts;

  my $message = sprintf 'ERROR: [%s] already has a DNS record (%s); choose another domain or remove the record', $domain,
    join '; ', @conflicts;

  if ( !$dryrun ) {
    # Route 53 does not permit another record for the same name as a CNAME.
    croak $message
      if $has_cname;

    croak "$message\nUse --force to replace its A record"
      if !$self->get_force;
  }

  $self->log_error($message);

  return $FALSE;
}

########################################################################
sub _find_alb_dns_name {
########################################################################
  my ($self) = @_;

  my $alb = $self->get_config->{alb} // {};
  my $elb = $self->fetch_elbv2;

  if ( $alb->{arn} ) {
    my $alb_info = $elb->describe_load_balancer( $alb->{arn} );
    $elb->check_result( message => 'ERROR: could not describe load balancer [%s]', $alb->{arn} );

    return ( $alb_info // {} )->{DNSName};
  }

  return
    if $self->get_create_alb || $alb->{create};

  # The domain may already point to the ALB that create_alb will select. It
  # reports any problem finding one.
  my ($arn) = eval { return $elb->find_alb( $alb->{type} ); };

  return $arn ? ( $elb->get_alb // {} )->{DNSName} : undef;
}

########################################################################
sub create_alias {
########################################################################
  my ($self) = @_;

  my ( $config, $dryrun ) = $self->common_args(qw(config dryrun));

  my $domain = $config->{domain};

  my $zone_id = $config->{route53}->{zone_id};

  return
    if !$domain;

  my $route53 = $self->fetch_route53;

  my $alb_arn = $config->{alb}->{arn};
  my $elb     = $self->fetch_elbv2;
  my ( $alb_dns_name, $alb_zone_id );

  if ($alb_arn) {

    my $alb = $elb->describe_load_balancer($alb_arn);

    $elb->check_result( message => 'ERROR: could not describe load balancer [%s]', $alb_arn );

    ( $alb_dns_name, $alb_zone_id ) = @{$alb}{qw(DNSName CanonicalHostedZoneId)};

    my $result = $route53->find_alias_record(
      zone_id     => $zone_id,
      dns_name    => $alb_dns_name,
      domain_name => $domain
    );

    $route53->check_result( message => 'ERROR: could not determine if an alias record exists for: [%s]', $domain );

    if ( $result && @{$result} ) {
      $self->log_info( 'http-service: alias record for [%s] exists...skipping', $domain );
      return;
    }
  }

  $self->log_warn( 'route53: alias for [%s] will be created...%s', $domain, $dryrun );
  $self->inc_required_resources( route53 => $domain );

  return
    if $dryrun;

  log_die( $self, 'ERROR: ALB has not been created yet?' )
    if !$alb_dns_name || !$alb_zone_id;

  my $result = $route53->create_alias(
    elb          => $elb,
    domain       => $domain,
    zone_id      => $zone_id,
    alb_dns_name => $alb_dns_name,
    alb_zone_id  => $alb_zone_id,
  );

  $route53->check_result( message => 'ERROR: could not create alias record for [%s]', $domain );

  $self->log_warn( 'http-service: successfully created alias record for [%s]', $domain );

  return;
}

########################################################################
sub get_listeners_by_port {
########################################################################
  my ( $self, $alb_arn ) = @_;

  my $elb = $self->fetch_elbv2;

  my $listeners = $elb->describe_listeners( $alb_arn, 'Listeners' );
  $elb->check_result( message => 'ERROR: could not describe listeners for: [%s]', $alb_arn );

  return map { $_->{Port} => $_->{ListenerArn} } @{$listeners};
}

1;
