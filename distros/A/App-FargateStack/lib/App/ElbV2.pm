package App::ElbV2;

use strict;
use warnings;

use Amazon::API::ELBv2;
use Carp;
use List::Util qw(any);
use JSON;
use Scalar::Util qw(reftype);

use parent 'App::Command';

use Role::Tiny::With;
with 'App::AWS';
with 'App::AWS::Native';

__PACKAGE__->follow_best_practice;
__PACKAGE__->mk_accessors(
  qw(
    alb
    certificate_arn
    ec2
    name
    subnets
    tags
    vpc_id
  )
);

########################################################################
sub _api_class { return 'Amazon::API::ELBv2'; }
########################################################################

########################################################################
sub _legacy_empty_response_allowed {
########################################################################
  my ( $self, $operation ) = @_;

  # Amazon::API::ELBv2 is a legacy client without Botocore output metadata.
  return any { $operation eq $_ } qw(DeleteLoadBalancer DeleteTargetGroup DeleteRule RemoveListenerCertificates);
}

########################################################################
sub add_listener_certificate {
########################################################################
  my ( $self, $listener_arn, $certificate_arn ) = @_;

  croak 'usage: add_listener_certificate(listener-arn, certificate-arn)'
    if !$listener_arn || !$certificate_arn;

  return $self->_request( 'AddListenerCertificates',
    { ListenerArn => $listener_arn, Certificates => [ { CertificateArn => $certificate_arn } ] },
  );
}

########################################################################
sub remove_listener_certificates {
########################################################################
  my ( $self, $listener_arn, $certificate_arn ) = @_;

  croak 'usage: remove_listener_certificates(listener-arn, certificate-arn)'
    if !$listener_arn || !$certificate_arn;

  return $self->_request( 'RemoveListenerCertificates',
    { ListenerArn => $listener_arn, Certificates => [ { CertificateArn => $certificate_arn } ] },
  );
}

########################################################################
sub modify_listener_certificate {
########################################################################
  my ( $self, $listener_arn, $certificate_arn, $default_action ) = @_;

  croak 'usage: modify_listener_certificate(listener-arn, certificate-arn, [default-action])'
    if !$listener_arn || !$certificate_arn;

  if ( !$default_action ) {
    my $listeners = $self->_request( 'DescribeListeners', { ListenerArns => [$listener_arn] }, 'Listeners' );

    $self->check_result( message => 'ERROR: could not describe listener [%s]', $listener_arn );

    my ($listener) = @{ $listeners // [] };

    croak sprintf 'Unable to retrieve existing default actions for listener [%s]', $listener_arn
      if !$listener || !$listener->{DefaultActions};

    $default_action = $listener->{DefaultActions};
  }

  return $self->_request(
    'ModifyListener',
    { ListenerArn    => $listener_arn,
      Certificates   => [ { CertificateArn => $certificate_arn } ],
      DefaultActions => $default_action,
    },
  );
}

########################################################################
sub list_certificates {
########################################################################
  my ( $self, $listener_arn, $query ) = @_;

  croak 'usage: list_certificates(listener-arn, [query])'
    if !$listener_arn;

  return $self->_request( 'DescribeListenerCertificates', { ListenerArn => $listener_arn }, $query )
    if defined $query;

  my $certificates = $self->_request( 'DescribeListenerCertificates', { ListenerArn => $listener_arn }, 'Certificates' );

  return
    if !$certificates;

  return [ map { $_->{CertificateArn} } @{$certificates} ];
}

########################################################################
sub create_load_balancer {
########################################################################
  my ( $self, %args ) = @_;

  my ( $lb_name, $type, $scheme, $subnets, $security_groups, $tags ) = @args{qw(name type scheme subnets security_groups tags)};

  $type    //= 'application';
  $scheme  //= 'internet-facing';
  $lb_name //= $self->get_name;

  croak 'ERROR: subnets must be an array ref'
    if !ref $subnets || reftype($subnets) ne 'ARRAY';

  croak 'ERROR: security_groups must be an array ref'
    if !ref $security_groups || reftype($security_groups) ne 'ARRAY';

  $tags = $self->format_tags($tags);

  return $self->_request(
    'CreateLoadBalancer',
    { Name           => $lb_name,
      Type           => $type,
      Scheme         => $scheme,
      Subnets        => $subnets,
      SecurityGroups => $security_groups,
      @{$tags} ? ( Tags => $tags ) : (),
    },
  );
}

########################################################################
sub describe_target_groups {
########################################################################
  my ( $self, $arn, $query ) = @_;

  croak 'usage: describe_target_groups(alb-arn, [query])'
    if !$arn;

  return $self->_request( 'DescribeTargetGroups', { LoadBalancerArn => $arn }, $query );
}

########################################################################
sub modify_listener_actions {
########################################################################
  my ( $self, $arn, $actions ) = @_;

  croak 'usage: modify_listener_actions(listener-arn, actions)'
    if !$arn || !$actions;

  return $self->_request( 'ModifyListener', { ListenerArn => $arn, DefaultActions => $actions } );
}

########################################################################
sub describe_listeners {
########################################################################
  my ( $self, $alb_arn, $query ) = @_;

  croak 'usage: describe_listeners(alb-arn, [query])'
    if !$alb_arn;

  return $self->_request( 'DescribeListeners', { LoadBalancerArn => $alb_arn }, $query );
}

########################################################################
sub describe_rules {
########################################################################
  my ( $self, $listener_arn, $query ) = @_;

  croak 'usage: describe_rules(listener-arn, [query])'
    if !$listener_arn;

  return $self->_request( 'DescribeRules', { ListenerArn => $listener_arn }, $query );
}

########################################################################
sub describe_load_balancers {
########################################################################
  my ( $self, %args ) = @_;

  my ( $query, $arn ) = @args{qw(query arn)};

  return $self->_request( 'DescribeLoadBalancers', { $arn ? ( LoadBalancerArns => [$arn] ) : () }, $query );
}

########################################################################
sub delete_load_balancer {
########################################################################
  my ( $self, $alb_arn, $query ) = @_;

  croak 'usage: delete_load_balancer(alb-arn, [query])'
    if !$alb_arn;

  return $self->_request( 'DeleteLoadBalancer', { LoadBalancerArn => $alb_arn }, $query );
}

########################################################################
sub delete_target_group {
########################################################################
  my ( $self, $target_group_arn, $query ) = @_;

  croak 'usage: delete_target_group(target-group-arn, [query])'
    if !$target_group_arn;

  return $self->_request( 'DeleteTargetGroup', { TargetGroupArn => $target_group_arn }, $query );
}

########################################################################
sub delete_rule {
########################################################################
  my ( $self, $rule_arn, $query ) = @_;

  croak 'usage: delete_rule(rule-arn, [query])'
    if !$rule_arn;

  return $self->_request( 'DeleteRule', { RuleArn => $rule_arn }, $query );
}

########################################################################
sub set_security_groups {
########################################################################
  my ( $self, $arn, @security_groups ) = @_;

  croak 'usage: set_security_groups(arn, security-groups)'
    if !$arn || !@security_groups;

  return $self->_request( 'SetSecurityGroups', { LoadBalancerArn => $arn, SecurityGroups => \@security_groups } );
}

########################################################################
sub describe_load_balancer {
########################################################################
  my ( $self, $arn ) = @_;

  croak 'usage: describe_load_balancer(arn)'
    if !$arn;

  my $albs = $self->describe_load_balancers( arn => $arn, query => 'LoadBalancers' );

  return ( $albs // [] )->[0];
}

########################################################################
sub describe_tags {
########################################################################
  my ( $self, $arn, $query ) = @_;

  croak 'usage: describe_tags(arn, [query])'
    if !$arn;

  return $self->_request( 'DescribeTags', { ResourceArns => [$arn] }, $query );
}

########################################################################
sub find_public_alb {
########################################################################
  my ($self) = @_;

  return $self->_find_alb_of_type('internet-facing');
}

########################################################################
sub find_alb {
########################################################################
  my ( $self, $type ) = @_;

  return $type eq 'private' ? $self->find_private_alb : $self->find_public_alb;
}

########################################################################
sub find_private_alb {
########################################################################
  my ($self) = @_;

  return $self->_find_alb_of_type('internal');
}

########################################################################
sub _find_alb_of_type {
########################################################################
  my ( $self, $type, $no_error ) = @_;

  croak 'usage: find_alb(internal|internet-facing)'
    if !$type || $type !~ /\A(?:internal|internet-facing)\z/xsm;

  my $ec2    = $self->get_ec2;
  my $vpc_id = $self->get_vpc_id // ( $ec2 ? $ec2->get_vpc_id : undef );

  croak 'no vpc_id found'
    if !$vpc_id;

  my $albs = $self->describe_load_balancers( query => 'LoadBalancers' );

  $self->check_result( message => 'ERROR: could not describe load balancers' );

  my @albs = grep { $_->{Scheme} eq $type && $_->{VpcId} eq $vpc_id && $_->{Type} eq 'application' } @{ $albs // [] };

  if ( !@albs ) {
    return
      if $no_error;

    croak sprintf 'ERROR: No ALBs of type: %s', $type;
  }

  croak sprintf "ERROR: More than one ALBs of type: %s\n%s", $type, join "\n", map { $_->{LoadBalancerName} } @albs
    if !$no_error && @albs > 1;

  my $alb = $albs[0];

  $self->set_alb($alb);

  return ( $alb->{LoadBalancerArn}, $alb->{SecurityGroups}->[0] );
}

########################################################################
sub get_listener_by_port {
########################################################################
  my ( $self, $alb_arn, $port ) = @_;

  croak 'usage: get_listener_by_port(alb-arn, port)'
    if !$alb_arn || !$port;

  my $listeners = $self->describe_listeners( $alb_arn, 'Listeners' );

  $self->check_result( message => 'ERROR: could not describe listeners for [%s]', $alb_arn );

  return grep { $_->{Port} == $port } @{ $listeners // [] };
}

########################################################################
sub create_rule {
########################################################################
  my ( $self, %args ) = @_;

  my ( $listener_arn, $priority, $conditions, $default_action ) = @args{qw(listener_arn priority conditions default_action)};

  croak
    'usage: create_rule(listener_arn => listener-arn, priority => priority, conditions => conditions, default_action => actions)'
    if !$listener_arn || !defined $priority || !$conditions || !$default_action;

  return $self->_request( 'CreateRule',
    { ListenerArn => $listener_arn, Priority => 0 + $priority, Conditions => $conditions, Actions => $default_action },
  );
}

########################################################################
sub validate_alb {
########################################################################
  my ( $self, %args ) = @_;

  my ( $alb_arn, $scheme ) = @args{qw(arn scheme)};

  my $alb = $self->describe_load_balancer($alb_arn);

  $self->check_result( message => 'ERROR: unable to find ALB [%s]', $alb_arn );

  return
    if !$alb || $alb->{Type} ne 'application' || ( defined $scheme && $alb->{Scheme} ne $scheme );

  return $alb;
}

########################################################################
sub find_alb_subnets {
########################################################################
  my ( $self, $alb_arn ) = @_;

  my $alb = $self->describe_load_balancer($alb_arn);

  return
    if !$alb;

  return [ map { $_->{SubnetId} } @{ $alb->{AvailabilityZones} // [] } ];
}

########################################################################
sub target_group_exists {
########################################################################
  my ( $self, $target_group_name ) = @_;

  my $groups = $self->_request( 'DescribeTargetGroups', { Names => [$target_group_name] }, 'TargetGroups' );

  $self->check_result(
    message => 'ERROR: could not describe target group [%s]',
    params  => [$target_group_name],
    regexp  => qr/\bTargetGroupNotFound(?:Exception)?\b/xsm,
  );

  return ( $groups // [] )->[0];
}

########################################################################
sub create_target_group {
########################################################################
  my ( $self, %args ) = @_;

  my ( $port, $protocol, $name, $vpc_id, $target_type, $health_check, $tags )
    = @args{qw(port protocol name vpc_id target_type health_check tags)};

  $port        //= 80;
  $protocol    //= 'HTTP';
  $target_type //= 'ip';
  $vpc_id      //= $self->get_vpc_id;

  $tags = $self->format_tags($tags);

  my $groups = $self->_request(
    'CreateTargetGroup',
    { Name       => $name,
      Protocol   => $protocol,
      Port       => 0 + $port,
      VpcId      => $vpc_id,
      TargetType => $target_type,
      @{$tags} ? ( Tags => $tags ) : (),
      _create_health_check_options($health_check),
    },
    'TargetGroups',
  );

  return
    if !$groups;

  my ($group) = @{$groups};
  my $arn = $group ? $group->{TargetGroupArn} : undef;

  croak 'ERROR: no ARN returned for created target group'
    if !$arn;

  return $arn;
}

########################################################################
sub _create_health_check_options {
########################################################################
  my ($health_check) = @_;

  return
    if !$health_check || !keys %{$health_check};

  my %options = ( HealthCheckEnabled => $health_check->{enabled} ? JSON::true : JSON::false );

  return %options
    if !$health_check->{enabled};

  my %integer_options = (
    interval_seconds          => 'HealthCheckIntervalSeconds',
    timeout_seconds           => 'HealthCheckTimeoutSeconds',
    healthy_threshold_count   => 'HealthyThresholdCount',
    unhealthy_threshold_count => 'UnhealthyThresholdCount',
  );

  foreach my $key ( keys %integer_options ) {
    $options{ $integer_options{$key} } = 0 + $health_check->{$key}
      if defined $health_check->{$key};
  }

  $options{HealthCheckPort} = sprintf '%s', $health_check->{port}
    if defined $health_check->{port};

  $options{HealthCheckPath} = $health_check->{path}
    if defined $health_check->{path};

  $options{Matcher} = { HttpCode => sprintf '%s', $health_check->{matcher} }
    if defined $health_check->{matcher};

  return %options;
}

########################################################################
sub create_listener {
########################################################################
  my ( $self, %args ) = @_;

  my ( $alb_arn, $tg_arn, $port, $default_actions, $certificate_arn, $protocol )
    = @args{qw(alb_arn target_group_arn port default_actions certificate_arn protocol)};

  croak 'usage: create_listener(alb_arn => alb-arn, port => port, default_actions => actions or target_group_arn => arn)'
    if !$alb_arn || !$port || ( !$default_actions && !$tg_arn );

  $default_actions //= [ { Type => 'forward', TargetGroupArn => $tg_arn } ];

  $certificate_arn //= $self->get_certificate_arn;
  $protocol        //= $certificate_arn ? 'HTTPS' : 'HTTP';

  my $listeners = $self->_request(
    'CreateListener',
    { LoadBalancerArn => $alb_arn,
      Protocol        => $protocol,
      Port            => 0 + $port,
      DefaultActions  => $default_actions,
      $protocol eq 'HTTPS' && $certificate_arn ? ( Certificates => [ { CertificateArn => $certificate_arn } ] ) : (),
    },
    'Listeners',
  );

  return
    if !$listeners;

  my ($listener) = @{$listeners};

  croak 'ERROR: no ARN returned for created listener'
    if !$listener || !$listener->{ListenerArn};

  return $listener;
}

########################################################################
sub fetch_rules_by_domain {
########################################################################
  my ( $self, $domain, $listener_arn ) = @_;

  croak 'usage: fetch_rules_by_domain(domain, listener_arn)'
    if !$domain || !$listener_arn;

  my $rules = $self->describe_rules( $listener_arn, 'Rules' );

  $self->check_result( message => 'ERROR: could not describe rules for [%s]', $listener_arn );

  my @matching = grep {
    any {
      my $condition = $_;
      my $config    = $condition->{HostHeaderConfig} // {};

      $condition->{Field} eq 'host-header'
        && any { $_ eq $domain }
        @{ $config->{Values} // $condition->{Values} // [] }
    } @{ $_->{Conditions} // [] }
  } @{ $rules // [] };

  return \@matching;
}

########################################################################
sub fetch_rule_arns_by_domain {
########################################################################
  my ( $self, @args ) = @_;

  my $rules = $self->fetch_rules_by_domain(@args);

  return
    if !$rules || !@{$rules};

  return [ map { $_->{RuleArn} } @{$rules} ];
}

########################################################################
sub format_tags {
########################################################################
  my ( $self, $tags ) = @_;

  $tags //= $self->get_tags // {};

  return [ map { { Key => $_, Value => sprintf '%s', $tags->{$_} } } sort keys %{$tags} ];
}

1;
