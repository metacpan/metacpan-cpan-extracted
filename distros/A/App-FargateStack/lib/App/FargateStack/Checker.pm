package App::FargateStack::Checker;

use strict;
use warnings;

use English qw(-no_match_vars);
use List::Util qw(any);
use Text::ASCIITable::EasyTable;
use Readonly;
use Sub::Util qw(subname);

Readonly::Scalar our $MAX_ERROR_LENGTH => 300;

########################################################################
sub check_fargate_env {
########################################################################
  my ($self) = @_;

  my @rows;
  my %network;

  push @rows, check( $self, \&check_credentials );
  push @rows, check( $self, \&check_service_linked_roles );
  push @rows, check( $self, \&check_vpc_and_subnets, \%network );
  push @rows, check( $self, \&check_alb_subnets,     \%network );
  push @rows, check( $self, \&check_egress,          \%network );
  push @rows, check( $self, \&check_ecs_permissions );
  push @rows, check( $self, \&check_elbv2_permissions );
  push @rows, check( $self, \&check_logs_permissions );
  push @rows, check( $self, \&check_ecr_access );
  push @rows, check( $self, \&check_events_permissions );
  push @rows, check( $self, \&check_passrole );

  if ( $self->get_dns )           { push @rows, check_route53($self); }
  if ( $self->get_https )         { push @rows, check_acm($self); }
  if ( $self->get_check_secrets ) { push @rows, check_secrets_hint( $self, \%network ); }

  my $exit = render_table( $self, \@rows );

  my ( $caps, undef, $reasons ) = summarize_capabilities( \@rows, $self->get_dns, \%network );

  render_capabilities( $caps, $self->get_account, $self->get_region, $reasons );

  return $exit;
}

########################################################################
sub check {
########################################################################
  my ( $self, $sub, @args ) = @_;

  my $name = subname($sub);
  $name =~ s/.*::check_//xsm;

  $self->get_logger->info( sprintf 'checking %s...', $name );

  return $sub->( $self, @args );
}

########################################################################
sub new_client {
########################################################################
  my ( $self, $service, %overrides ) = @_;

  # Use the application's per-instance adapter cache and credential selection.
  # Supply the current options explicitly so a reused adapter cannot retain a
  # previous profile, region or ambient-credential setting.
  my %options = (
    no_profile => $self->get_no_profile // 0,
    profile    => $self->get_profile,
    region     => $self->get_region,
    log_level  => $self->get_log_level,
    logger     => $self->get_logger,
    %overrides,
  );

  $options{skip_discovery} = 1
    if $service eq 'EC2';

  return $self->fetch_api( $service, %options );
}

########################################################################
sub dns_profile {
########################################################################
  my ($self) = @_;

  my %credentials = $self->route53_credentials;

  return
      $credentials{credentials_prefix} ? "$credentials{credentials_prefix}*"
    : $credentials{no_profile}         ? 'ambient'
    :                                    $credentials{profile};
}

########################################################################
sub try_aws {
########################################################################
  my ( $code_ref, $adapter ) = @_;

  my $out;
  my $ok  = eval { $out = $code_ref->(); 1; };
  my $err = $EVAL_ERROR;

  return ( 1, $out, undef )
    if $ok && defined $out;

  # The adapters do not throw, they record the error and return undef.
  if ( !$err && $adapter && $adapter->can('get_error') ) {
    $err = $adapter->get_error;
  }

  return ( 0, undef, format_error( $err || 'AWS request returned no result' ) );
}

########################################################################
# Reduce an error to one line. The string form of an Amazon::API error is
# a heading followed by the dumped response.
########################################################################
sub format_error {
########################################################################
  my ($err) = @_;

  $err = "$err";

  if ( $err =~ /\AAPI\sERROR[(](.*?)[)]/xsm ) {
    my $http_status = $1;

    my ($code)    = $err =~ /"(?:__type|Code|code)"\s*:\s*"(?:[^"]*[#])?([^"#]+)"/xsm;
    my ($message) = $err =~ /"[Mm]essage"\s*:\s*"((?:[^"\\]|\\.)*)"/xsm;

    if ( $code || $message ) {
      $err = join ': ', grep {$_} $code, $message;
      $err =~ s/\\([^n])/$1/gxsm;
      $err =~ s/\\n/ /gxsm;
    }
    else {
      $err = "HTTP status $http_status";
    }
  }

  $err =~ s/\s+at\s\S+\sline\s\d+[.]?.*\z//xsm;
  $err =~ s/\s+/ /gxsm;
  $err =~ s/\A\s|\s\z//gxsm;

  return length $err > $MAX_ERROR_LENGTH ? substr( $err, 0, $MAX_ERROR_LENGTH ) . '...' : $err;
}

########################################################################
sub render_table {
########################################################################
  my ( $self, $rows ) = @_;

  my $title = sprintf 'Fargate environment preflight (profile: [%s] region: [%s], Route53 profile: [%s])',
    $self->get_no_profile ? 'ambient' : $self->get_profile,
    $self->get_region, dns_profile($self);

  my $exit_code = 0;

  foreach my $r ( @{$rows} ) {
    if ( $r->{Status} eq 'FAIL' ) {
      $exit_code = 2;
    }
    if ( $r->{Status} eq 'WARN' && $exit_code == 0 ) {
      $exit_code = 1;
    }
  }

  print {*STDOUT} easy_table(
    table_options => { headingText => $title },
    columns       => [qw(Check Status Detail)],
    data          => $rows,
  );

  return $exit_code;
}

########################################################################
sub row_ok   { return { Check => $_[0], Status => 'PASS', Detail => $_[1] // q{} }; }
sub row_warn { return { Check => $_[0], Status => 'WARN', Detail => $_[1] // q{} }; }
sub row_fail { return { Check => $_[0], Status => 'FAIL', Detail => $_[1] // q{} }; }
########################################################################

########################################################################
sub check_events_permissions {
########################################################################
  my ($opt) = @_;

  my $events = new_client( $opt, 'Events' );

  # Read-only probe; no mutation. Either of these is fine:
  # list-event-buses  => broad, minimal perms
  # list-rules        => stricter, proves rule visibility
  my ( $ok, $buses, $err ) = try_aws( sub { $events->list_event_buses }, $events );

  if ( !$ok ) {
    return row_fail( 'Events perms', "Cannot list event buses: $err" );
  }

  return row_ok( 'Events perms', 'ListEventBuses OK' );
}

########################################################################
sub check_credentials {
########################################################################
  my ($opt) = @_;

  $opt->set_account(undef);
  my $sts = new_client( $opt, 'STS' );

  my ( $ok, $out, $err ) = try_aws( sub { $sts->get_caller_identity() }, $sts );

  if ( !$ok ) {
    return row_fail( 'Credentials', "Cannot call STS GetCallerIdentity: $err" );
  }

  if ( ref $out ne 'HASH' ) {
    return row_fail( 'Credentials', 'Invalid response from STS GetCallerIdentity' );
  }

  my $acct = $out->{Account} || q{};
  my $arn  = $out->{Arn}     || q{};

  $opt->set_account($acct);

  if ( !$acct ) {
    return row_fail( 'Credentials', 'Missing account in STS response' );
  }

  return row_ok( 'Credentials', "Account $acct, Principal $arn" );
}

########################################################################
sub check_service_linked_roles {
########################################################################
  my ($opt) = @_;

  my $iam = new_client( $opt, 'IAM' );

  my @required = ('AWSServiceRoleForECS');  # core ECS control plane
  my @advisory = ('AWSServiceRoleForElasticLoadBalancing');  # only if you use ALB/NLB

  # If you intend to use service autoscaling, include this:

  my ( @missing_req, @missing_adv, @unknown );

  foreach my $r ( @required, @advisory ) {
    my ( $ok, $role, $err ) = try_aws( sub { $iam->role_exists($r) }, $iam );

    next if $ok;

    # Only NoSuchEntity means that the role is missing. Any other error,
    # such as AccessDenied, says nothing about the role.
    if ( $err !~ /\bNoSuchEntity\b/xsm ) {
      push @unknown, "$r: $err";
    }
    elsif ( any { $_ eq $r } @required ) {
      push @missing_req, $r;
    }
    else {
      push @missing_adv, $r;
    }
  }

  my @details;

  push @details, 'Missing required: ' . join ', ', @missing_req
    if @missing_req;

  push @details, 'Advisory missing: ' . join ', ', @missing_adv
    if @missing_adv;

  push @details, map {"Could not check $_"} @unknown;

  return row_warn( 'Service-linked roles', join "\n", @details )
    if @details;

  return row_ok( 'Service-linked roles', 'Required and advisory roles visible' );
}

########################################################################
sub check_vpc_and_subnets {
########################################################################
  my ( $opt, $network ) = @_;

  my $ec2 = new_client( $opt, 'EC2' );

  my ( $ok_vpc, $vpcs, $err_vpc ) = try_aws(
    sub {
      $ec2->describe_vpcs('Vpcs');
    },
    $ec2
  );

  return row_fail( 'VPC/Subnets', "Cannot describe VPCs: $err_vpc" )
    if !$ok_vpc;

  if ( !$vpcs || !@{$vpcs} ) {
    return row_fail( 'VPC/Subnets', 'No VPCs accessible in this region' );
  }

  my ( $ok_sub, $subs, $err_sub ) = try_aws(
    sub {
      $ec2->describe_subnets( undef, 'Subnets' );
    },
    $ec2
  );

  return row_fail( 'VPC/Subnets', "Cannot describe subnets: $err_sub" )
    if !$ok_sub;

  if ( !$subs || !@{$subs} ) {
    return row_fail( 'VPC/Subnets', 'No subnets found' );
  }

  my %accessible = map { $_->{VpcId} => 1 } @{$vpcs};
  my $candidates = [ grep { $accessible{$_} } @{ candidate_vpcs($subs) } ];
  $network->{candidates}     = $candidates;
  $network->{alb_candidates} = [ grep { $accessible{$_} } @{ candidate_vpcs( $subs, 2 ) } ];

  if ( !@{$candidates} ) {
    return row_fail( 'VPC/Subnets', 'No accessible VPC has subnets' );
  }

  return row_ok( 'VPC/Subnets', sprintf '%d accessible VPC(s) with subnets', scalar @{$candidates} );
}

########################################################################
sub candidate_vpcs {
########################################################################
  my ( $subnets, $minimum ) = @_;

  $minimum //= 1;

  my %zones;

  foreach my $subnet ( @{$subnets} ) {
    next if !$subnet->{VpcId} || !$subnet->{AvailabilityZone};
    $zones{ $subnet->{VpcId} }->{ $subnet->{AvailabilityZone} } = 1;
  }

  return [ sort grep { scalar keys %{ $zones{$_} } >= $minimum } keys %zones ];
}

########################################################################
sub check_alb_subnets {
########################################################################
  my ( $opt, $network ) = @_;

  return row_warn( 'ALB subnet AZs', 'No accessible VPC has subnets in two Availability Zones' )
    if !@{ $network->{alb_candidates} // [] };

  return row_ok( 'ALB subnet AZs', 'At least one VPC has subnets in two AZs; verify subnet types and routes' );
}

########################################################################
sub check_egress {
########################################################################
  my ( $opt, $network ) = @_;

  my $candidates = $network->{candidates} // [];

  return row_warn( 'Egress', 'No candidate VPC to assess' )
    if !@{$candidates};

  my $ec2 = new_client( $opt, 'EC2' );

  my ( $ok_nat, $nat, $err_nat )
    = try_aws( sub { return $ec2->describe_nat_gateways( state => 'available', query => 'NatGateways' ); }, $ec2 );

  my ( $ok_ep, $eps, $err_ep ) = try_aws( sub { return $ec2->describe_vpc_endpoints('VpcEndpoints'); }, $ec2 );

  my %nat = map { $_->{VpcId} => 1 } grep { $_->{VpcId} && ( $_->{State} // q{} ) eq 'available' } @{ $nat // [] };
  my %endpoints;

  foreach my $endpoint ( @{ $eps // [] } ) {
    next if !$endpoint->{VpcId} || !$endpoint->{ServiceName} || ( $endpoint->{State} // q{} ) ne 'available';
    $endpoints{ $endpoint->{VpcId} }->{ $endpoint->{ServiceName} } = 1;
  }

  $network->{nat}       = \%nat;
  $network->{endpoints} = \%endpoints;

  my @services = qw(ecr.api ecr.dkr logs s3);
  push @services, 'secretsmanager'
    if $opt->get_check_secrets;

  my @required = map { sprintf 'com.amazonaws.%s.%s', $opt->get_region, $_ } @services;

  my @details;
  my $ready = 0;

  push @details, "Cannot describe NAT gateways: $err_nat"
    if !$ok_nat;

  push @details, "Cannot describe VPC endpoints: $err_ep"
    if !$ok_ep;

  foreach my $vpc ( @{$candidates} ) {
    if ( $nat{$vpc} ) {
      $ready = 1;
      push @details, "NAT available in $vpc; verify subnet routes";
      next;
    }

    my $inventory = $endpoints{$vpc} // {};
    my @names     = sort keys %{$inventory};
    my $prefix    = sprintf 'com.amazonaws.%s.', $opt->get_region;
    foreach my $name (@names) {
      $name =~ s/\A\Q$prefix\E//xsm;
    }

    my $nat_status      = $ok_nat ? 'No available NAT gateway found' : 'NAT gateway inventory unavailable';
    my $endpoint_status = !$ok_ep ? 'endpoint inventory unavailable' : @names ? join( ', ', @names ) : 'none';

    push @details,
      sprintf
      'WARNING: %s in %s; available VPC endpoints: %s. Access to other services may be unavailable; verify routes, endpoint policies and security groups.',
      $nat_status, $vpc, $endpoint_status;

    if ($ok_ep) {
      my @missing = grep { !$inventory->{$_} } @required;

      if (@missing) {
        push @details, 'Common endpoints not confirmed: ' . join( ', ', @missing );
      }
      else {
        $ready = 1;
      }
    }
  }

  # run-task assigns a public IP when a public subnet is selected
  # explicitly, so a one-shot task needs only an internet gateway.
  if ( !$ready ) {
    my ( $ok_igw, $gateways, $err_igw )
      = try_aws( sub { return $ec2->describe_internet_gateways('InternetGateways'); }, $ec2 );

    push @details, "Cannot describe internet gateways: $err_igw"
      if !$ok_igw;

    my %igw    = map  { $_->{VpcId} => 1 } grep { $_->{VpcId} } map { @{ $_->{Attachments} // [] } } @{ $gateways // [] };
    my @public = grep { $igw{$_} } @{$candidates};

    if (@public) {
      $network->{public_only} = 1;
      push @details, sprintf 'One-shot tasks can run in a public subnet of %s; use run-task --subnet-id', join ', ', @public;
    }
  }

  my $detail = join "\n", @details;

  return row_ok( 'Egress', $detail )
    if $ready;

  return row_warn( 'Egress', $detail )
    if !$ok_nat || !$ok_ep;

  return row_fail( 'Egress', $detail );

}

########################################################################
sub check_ecs_permissions {
########################################################################
  my ($opt) = @_;

  my $ecs = new_client( $opt, 'ECS' );

  my ( $ok1, $clusters, $err1 ) = try_aws( sub { $ecs->list_clusters('clusterArns') },                         $ecs );
  my ( $ok2, $tds,      $err2 ) = try_aws( sub { $ecs->list_task_definitions( undef, 'taskDefinitionArns' ) }, $ecs );

  if ( !$ok1 || !$ok2 ) {
    my @details;

    push @details, "Cannot list clusters: $err1"
      if !$ok1;

    push @details, "Cannot list task definitions: $err2"
      if !$ok2;

    return row_fail( 'ECS perms', join "\n", @details );
  }

  return row_ok( 'ECS perms', 'ListClusters/ListTaskDefinitions OK; write permissions not checked' );
}

########################################################################
sub check_elbv2_permissions {
########################################################################
  my ($opt) = @_;

  my $elbv2 = new_client( $opt, 'ElbV2' );

  my ( $ok, $lbs, $err )
    = try_aws( sub { $elbv2->describe_load_balancers( query => 'LoadBalancers' ) }, $elbv2 );

  if ( !$ok ) {
    return row_fail( 'ELBv2 perms', "Cannot describe load balancers: $err" );
  }

  return row_ok( 'ELBv2 perms', 'Describe OK' );
}

########################################################################
sub check_logs_permissions {
########################################################################
  my ($opt) = @_;

  my $logs = new_client( $opt, 'Logs' );

  my ( $ok, $lgs, $err ) = try_aws( sub { $logs->describe_log_groups }, $logs );

  if ( !$ok ) {
    return row_fail( 'CloudWatch Logs perms', "Cannot describe log groups: $err" );
  }

  return row_ok( 'CloudWatch Logs perms', 'Describe OK' );
}

########################################################################
sub check_route53 {
########################################################################
  my ($self) = @_;

  my $r53 = new_client( $self, 'Route53', $self->route53_credentials );

  my ( $ok, $hzs, $err ) = try_aws( sub { $r53->list_hosted_zones }, $r53 );

  if ( !$ok ) {
    return row_fail( 'Route 53', "Cannot list hosted zones: $err" );
  }

  return row_ok( 'Route 53' => 'List OK' );
}

########################################################################
sub check_acm {
########################################################################
  my ($opt) = @_;

  my $acm = new_client( $opt, 'ACM' );

  my ( $ok, $certs, $err )
    = try_aws( sub { $acm->list_certificates }, $acm );

  if ( !$ok ) {
    return row_fail( 'ACM', "Cannot list certificates in region: $err" );
  }

  return row_ok( ACM => 'List OK' );
}

########################################################################
sub check_ecr_access {
########################################################################
  my ($opt) = @_;

  my $ecr = new_client( $opt, 'ECR' );

  my ( $ok, $repos, $err ) = try_aws( sub { $ecr->describe_repositories }, $ecr );

  if ( !$ok ) {
    return row_warn( 'ECR', "Cannot describe repositories, image validation may fail: $err" );
  }

  return row_ok( 'ECR', 'Describe OK' );
}

########################################################################
sub check_secrets_hint {
########################################################################
  my ( $opt, $network ) = @_;

  # Only assess network prerequisites, never fetch secret values.
  my $svc       = sprintf 'com.amazonaws.%s.secretsmanager', $opt->get_region;
  my $nat       = $network->{nat}       // {};
  my $endpoints = $network->{endpoints} // {};

  foreach my $vpc ( @{ $network->{candidates} // [] } ) {
    if ( $nat->{$vpc} || ( $endpoints->{$vpc} // {} )->{$svc} ) {
      return row_ok( 'Secrets Manager', "NAT or endpoint available in $vpc; verify routes and task role" );
    }
  }

  return row_warn( 'Secrets Manager', 'NAT or endpoint not confirmed in a candidate VPC' );
}

########################################################################
sub check_passrole {
########################################################################
  my ($opt) = @_;
  my @role_names = $opt->get_args;

  return row_warn( 'iam:PassRole', 'No target roles specified; skipping simulation' )
    if !@role_names;

  my $sts = new_client( $opt, 'STS' );
  my $iam = new_client( $opt, 'IAM' );

  my ( $ok, $id, $err ) = try_aws( sub { return $sts->get_caller_identity(); }, $sts );
  return row_fail( 'iam:PassRole', "Cannot resolve caller identity: $err" )
    if !$ok;

  return row_fail( 'iam:PassRole', 'Cannot resolve caller identity' )
    if ref $id ne 'HASH';

  my $acct       = $id->{Account} || q{};
  my $caller_arn = $id->{Arn}     || q{};

  if ( !$acct || !$caller_arn ) {
    return row_fail( 'iam:PassRole', 'Cannot resolve caller identity' );
  }

  my $policy_source_arn = _principal_to_policy_source_arn( $caller_arn, $acct );
  if ( !$policy_source_arn ) {
    return row_warn( 'iam:PassRole', 'Cannot derive policy-source ARN for simulation' );
  }

  if ( any { !m{\A(?:[[:graph:]]+/)?[A-Za-z0-9_+=,.@-]+\z}xsm || m{\Aarn:}xsm } @role_names ) {
    return row_fail( 'iam:PassRole', 'Specify IAM role names or paths, not ARNs' );
  }

  my $role_arns = _role_arns_from_names( $acct, \@role_names );
  if ( !$role_arns || !@{$role_arns} ) {
    return row_warn( 'iam:PassRole', 'No target roles specified; skipping simulation' );
  }

  my @services = qw(ecs-tasks.amazonaws.com events.amazonaws.com);

  my %decisions_by_service;

  foreach my $svc (@services) {
    my ( $simulated, $result, $error )
      = try_aws( sub { return _simulate_passrole_once( $iam, $policy_source_arn, $role_arns, $svc ); }, $iam );

    # If org blocks simulation, warn rather than fail
    return row_warn( 'iam:PassRole', "Simulation unavailable, verify PassRole manually: $error" )
      if !$simulated;

    if ( ref $result ne 'ARRAY'
      || @{$result} != @{$role_arns}
      || any { !defined $_ || !/\A(?:allowed|explicitDeny|implicitDeny)\z/xsm } @{$result} ) {
      return row_warn( 'iam:PassRole', 'Simulation incomplete; verify PassRole manually' );
    }

    # result is an arrayref of EvalDecision strings: allowed | explicitDeny | implicitDeny
    my @dec = @{ $result || [] };
    $decisions_by_service{$svc} = \@dec;
  }

  # Aggregate decisions: any explicitDeny -> FAIL
  # otherwise any implicitDeny -> WARN
  # otherwise all allowed -> PASS
  my $detail = q{};
  my $status = 'PASS';

  foreach my $svc (@services) {
    my $dec         = $decisions_by_service{$svc} || [];
    my $svc_summary = sprintf '%s: %s', $svc, ( join q{,}, @{$dec} );

    if ( any { $_ eq 'explicitDeny' } @{$dec} ) {
      $status = 'FAIL';
    }
    elsif ( $status ne 'FAIL' && any { $_ eq 'implicitDeny' } @{$dec} ) {
      $status = 'WARN';
    }

    $detail .= $svc_summary . q{ };
  }

  $detail =~ s/\s+\z//;

  if ( $status eq 'FAIL' ) { return row_fail( 'iam:PassRole', $detail ); }
  if ( $status eq 'WARN' ) { return row_warn( 'iam:PassRole', $detail ); }
  return row_ok( 'iam:PassRole', $detail || 'allowed' );
}

########################################################################
sub _principal_to_policy_source_arn {
########################################################################
  my ( $sts_arn, $account_id ) = @_;

  # Examples:
  # arn:aws:sts::123456789012:assumed-role/DeployerRole/SESSION -> arn:aws:iam::123456789012:role/DeployerRole
  # arn:aws:iam::123456789012:user/someuser                     -> arn:aws:iam::123456789012:user/someuser

  return q{} if !$sts_arn || !$account_id;

  if ( $sts_arn =~ m{\A arn:aws:sts::\Q$account_id\E:assumed-role/([^/]+)/}xsm ) {
    my $role = $1;
    return sprintf 'arn:aws:iam::%s:role/%s', $account_id, $role;
  }

  if ( $sts_arn =~ m{\A arn:aws:iam::\Q$account_id\E:(user|role)/}xsm ) {
    return $sts_arn;
  }

  return q{};
}

########################################################################
sub _role_arns_from_names {
########################################################################
  my ( $account_id, $role_names ) = @_;

  $role_names ||= [];
  my @arns;

  foreach my $name ( @{$role_names} ) {
    next if !$name;
    push @arns, sprintf 'arn:aws:iam::%s:role/%s', $account_id, $name;
  }

  return \@arns;
}

########################################################################
sub _simulate_passrole_once {
########################################################################
  my ( $iam, $policy_source_arn, $resource_arns, $passed_to_service ) = @_;

  return $iam->simulate_passrole( $policy_source_arn, $resource_arns, $passed_to_service );
}

########################################################################
sub _gate {
########################################################################
  my ( $need, $caps ) = @_;

  my $result = 'YES';

  foreach my $check ( @{$need} ) {
    my $status = $caps->{$check} // 'WARN';
    next        if $status eq 'PASS';
    return 'NO' if $status eq 'FAIL';

    $result = 'MAYBE';
  }

  return $result;
}

########################################################################
# the checks that explain why a capability is not YES
########################################################################
sub _reason {
########################################################################
  my ( $need, $caps ) = @_;

  my @failed = grep { ( $caps->{$_} // q{} ) eq 'FAIL' } @{$need};

  return 'Failed: ' . join ', ', @failed
    if @failed;

  my @unconfirmed = grep { ( $caps->{$_} // 'WARN' ) ne 'PASS' } @{$need};

  return @unconfirmed ? 'Not confirmed: ' . join( ', ', @unconfirmed ) : q{};
}

########################################################################
sub summarize_capabilities {
########################################################################
  my ( $rows, $dns, $network ) = @_;

  my $m = { map { ( $_->{Check} => $_->{Status} ) } @{$rows} };

  # Only one-shot tasks can be placed in a public subnet.
  my %oneshot = %{$m};
  $oneshot{Egress} = 'WARN'
    if ( $oneshot{Egress} // q{} ) eq 'FAIL' && ( $network // {} )->{public_only};

  my @default_needs = ( 'Credentials', 'VPC/Subnets', 'Egress', 'ECS perms', 'CloudWatch Logs perms', 'iam:PassRole' );
  my @need_http     = ( @default_needs, 'ALB subnet AZs', 'ELBv2 perms', $dns ? ('Route 53') : () );
  my @need_https    = ( @need_http,     'ACM' );
  my @need_sched    = ( @default_needs, 'Events perms' );
  my @need_oneshot  = @default_needs;
  my @need_daemon   = @default_needs;

  my %needs = (
    'HTTP services'   => [ \@need_http,    $m ],
    'HTTPS service'   => [ \@need_https,   $m ],
    'Scheduled tasks' => [ \@need_sched,   $m ],
    'One-shot tasks'  => [ \@need_oneshot, \%oneshot ],
    'Daemon services' => [ \@need_daemon,  $m ],
  );

  my %caps    = map { ( $_ => _gate( @{ $needs{$_} } ) ) } keys %needs;
  my %reasons = map { ( $_ => _reason( @{ $needs{$_} } ) ) } keys %needs;

  return ( \%caps, $m, \%reasons );
}

########################################################################
sub render_capabilities {
########################################################################
  my ( $caps, $account, $region, $reasons ) = @_;

  my $title = sprintf "Capabilities Summary\nAccount [%s] Region: [%s]", $account // q{unknown}, $region;

  my @data;

  foreach my $k ( sort keys %{$caps} ) {
    push @data, { 'Service Type' => $k, 'Available' => $caps->{$k}, 'Reason' => $reasons->{$k} // q{} };
  }

  print easy_table(
    table_options => { headingText => $title },
    columns       => [ 'Service Type', 'Available', 'Reason' ],
    data          => \@data

  );

  return;
}

########################################################################
sub main {
########################################################################
  # Compatibility for the old Perl and Docker entry points. Only the main
  # application parses options and initializes logging and credentials.
  my $module = 'App/FargateStack.pm';
  require $module;

  my %legacy = (
    '--secrets'    => '--check-secrets',
    '--no-secrets' => '--no-check-secrets',
    '--nosecrets'  => '--no-check-secrets',
  );

  local @ARGV = ( 'check-permissions', map { $legacy{$_} // $_ } @ARGV );

  return App::FargateStack->main;
}

1;

__END__

=pod

=head1 NAME

App::FargateStack::Checker - Read-only Fargate environment checks

=head1 DESCRIPTION

Implements the checks and capability summary for the
C<app-fargatestack check-permissions> command. The main application handles
option parsing, logging and credentials. See L<App::FargateStack::Pod> for
command options, examples and exit status.

The former Perl entry point remains available for compatibility:

  perl -MApp::FargateStack::Checker -e 'exit App::FargateStack::Checker->main' -- --profile sandbox

It delegates to the main application.

=head1 SEE ALSO

L<App::FargateStack>, L<App::FargateStack::Pod>

=cut
