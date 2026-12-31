#!/usr/bin/env perl

use strict;
use warnings;

use App::FargateStack::Checker;
use English qw(-no_match_vars);
use Test::More;

{
  package Local::Checker;

  sub new {
    my ($class) = @_;

    return bless {
      profile => 'sandbox',
      region => 'us-east-1',
      dns => 1,
      https => 1,
      check_secrets => 1,
      args => [],
      calls => [],
      subnets => [
        { VpcId => 'vpc-one', AvailabilityZone => 'us-east-1a' },
        { VpcId => 'vpc-one', AvailabilityZone => 'us-east-1b' },
      ],
      vpcs => [{ VpcId => 'vpc-one' }, { VpcId => 'vpc-two' }],
      nat => [{ VpcId => 'vpc-one', State => 'available' }],
      endpoints => [],
      decisions => [ 'allowed' ],
    }, $class;
  }

  sub get_profile { return shift->{profile}; }
  sub get_region { return shift->{region}; }
  sub get_no_profile { return shift->{no_profile}; }
  sub route53_credentials {
    my ($self) = @_;

    return (
      profile            => $self->{dns_profile} // $self->{profile},
      no_profile         => $self->{no_profile} ? 1 : 0,
      credentials_prefix => $self->{dns_prefix} // q{},
    );
  }
  sub get_log_level { return 'info'; }
  sub get_logger { return shift; }
  sub info { return; }
  sub get_dns { return shift->{dns}; }
  sub get_https { return shift->{https}; }
  sub get_check_secrets { return shift->{check_secrets}; }
  sub get_account { return shift->{account}; }
  sub set_account { $_[0]->{account} = $_[1]; return; }
  sub get_args { return @{ shift->{args} }; }
  sub fetch_api {
    my ( $self, $service, %options ) = @_;

    push @{ $self->{calls} }, [ $service, { %options, logger => undef } ];

    return $self;
  }

  sub get_caller_identity {
    my ($self) = @_;

    return
      if $self->{no_identity};

    return { Account => '123456789012', Arn => 'arn:aws:iam::123456789012:user/deployer' };
  }

  # Like the real adapters: record the error and return undef.
  sub get_error { return shift->{error}; }
  sub result {
    my ( $self, $operation, $value ) = @_;

    $self->{error} = ( $self->{errors} // {} )->{$operation};

    return $self->{error} ? undef : $value;
  }

  sub role_exists { my ( $self, $role ) = @_; return $self->result( $role, {} ); }
  sub describe_vpcs { my ($self) = @_; return $self->result( vpcs => $self->{vpcs} ); }
  sub describe_subnets { return shift->{subnets}; }
  sub describe_nat_gateways { my ($self) = @_; return $self->result( nat => $self->{nat} ); }
  sub describe_vpc_endpoints { return shift->{endpoints}; }
  sub describe_internet_gateways { my ($self) = @_; return $self->result( gateways => $self->{gateways} ); }
  sub list_clusters { return []; }
  sub list_task_definitions { return []; }
  sub describe_load_balancers { return []; }
  sub describe_log_groups { return shift->{logs_denied} ? undef : []; }
  sub describe_repositories { return []; }
  sub list_event_buses { return []; }
  sub list_hosted_zones { return []; }
  sub list_certificates { return shift->result( acm => [] ); }

  sub simulate_passrole {
    my ( $self, @args ) = @_;

    push @{ $self->{simulations} }, \@args;

    return $self->result( simulate => $self->{decisions} );
  }
}

subtest 'check command with no target roles' => sub {
  my $app = Local::Checker->new;
  $app->{dns_profile} = 'dns';

  my @tables;
  {
    no warnings 'redefine';
    local *App::FargateStack::Checker::easy_table = sub {
      my %args = @_;

      push @tables, $args{data};

      return q{};
    };

    is App::FargateStack::Checker::check_fargate_env($app), 1, 'warning when PassRole not assessed';
  }

  my %rows = map { $_->{Check} => $_ } @{ $tables[0] };
  is $rows{'Credentials'}->{Status}, 'PASS', 'credentials visible';
  is $rows{'Egress'}->{Status}, 'PASS', 'NAT in candidate VPC';
  is $rows{'Secrets Manager'}->{Status}, 'PASS', 'NAT accepted for secrets';
  is $rows{'iam:PassRole'}->{Status}, 'WARN', 'no invented role names';
  ok !exists $app->{simulations}, 'no simulation requested';

  my ($dns) = grep { $_->[0] eq 'Route53' } @{ $app->{calls} };
  is $dns->[1]->{profile}, 'dns', 'Route53 profile honored';

  my ($ec2) = grep { $_->[0] eq 'EC2' } @{ $app->{calls} };
  ok $ec2->[1]->{skip_discovery}, 'no stack VPC discovery';
  is $ec2->[1]->{profile}, 'sandbox', 'main profile honored';

  $app->{profile} = 'other';
  $app->{region} = 'us-west-2';
  $app->{no_profile} = 1;
  App::FargateStack::Checker::new_client( $app, 'ECS' );

  is $app->{calls}->[-1]->[1]->{profile}, 'other', 'current profile supplied to adapter';
  is $app->{calls}->[-1]->[1]->{region}, 'us-west-2', 'current region supplied to adapter';
  is $app->{calls}->[-1]->[1]->{no_profile}, 1, 'ambient credentials respected';
};

subtest 'DNS credentials in the title' => sub {
  my $app = Local::Checker->new;

  is App::FargateStack::Checker::dns_profile($app), 'sandbox', 'same as the stack';

  $app->{dns_profile} = 'dns';
  is App::FargateStack::Checker::dns_profile($app), 'dns', 'DNS profile';

  $app->{no_profile} = 1;
  is App::FargateStack::Checker::dns_profile($app), 'ambient', 'no profile';

  $app->{dns_prefix} = 'AWS_ROUTE53_';
  is App::FargateStack::Checker::dns_profile($app), 'AWS_ROUTE53_*', 'environment';

  App::FargateStack::Checker::check_route53($app);
  is $app->{calls}->[-1]->[1]->{credentials_prefix}, 'AWS_ROUTE53_', 'supplied to adapter';
};

subtest 'network evidence is scoped to candidate VPCs' => sub {
  my $app = Local::Checker->new;
  my %network;

  $app->{subnets}->[1]->{VpcId} = 'vpc-two';
  is App::FargateStack::Checker::check_vpc_and_subnets( $app, \%network )->{Status}, 'PASS', 'one AZ is sufficient for task candidates';
  is App::FargateStack::Checker::check_alb_subnets( $app, \%network )->{Status}, 'WARN', 'ALB AZs cannot span VPCs';

  $app->{subnets}->[1]->{VpcId} = 'vpc-one';
  is App::FargateStack::Checker::check_vpc_and_subnets( $app, \%network )->{Status}, 'PASS', 'two AZs in one VPC';
  is App::FargateStack::Checker::check_alb_subnets( $app, \%network )->{Status}, 'PASS', 'ALB candidate found';

  $app->{nat}->[0]->{VpcId} = 'vpc-two';
  is App::FargateStack::Checker::check_egress( $app, \%network )->{Status}, 'FAIL', 'NAT in other VPC does not pass';

  $app->{endpoints} = [
    map { { VpcId => 'vpc-one', ServiceName => "com.amazonaws.us-east-1.$_", State => 'available' } }
    qw(ecr.api ecr.dkr logs s3 sqs secretsmanager)
  ];

  my $egress = App::FargateStack::Checker::check_egress( $app, \%network );

  is $egress->{Status}, 'PASS', 'common endpoints in one candidate VPC';
  like $egress->{Detail}, qr/No\savailable\sNAT\sgateway.*vpc-one/xsm, 'no NAT diagnostic';
  like $egress->{Detail}, qr/available\sVPC\sendpoints:.*sqs/xsm, 'optional SQS endpoint reported';
  like $egress->{Detail}, qr/Access\sto\sother\sservices\smay\sbe\sunavailable/xsm, 'connectivity not guaranteed';
  is App::FargateStack::Checker::check_secrets_hint( $app, \%network )->{Status}, 'PASS', 'secret endpoint observed';

  $app->{endpoints}->[-1]->{VpcId} = 'vpc-two';
  is App::FargateStack::Checker::check_egress( $app, \%network )->{Status}, 'FAIL', 'secret endpoint in other VPC does not pass';
  $app->{check_secrets} = 0;
  is App::FargateStack::Checker::check_egress( $app, \%network )->{Status}, 'PASS', 'secrets check disabled';
};

subtest 'PassRole uses real argument names and actual decisions' => sub {
  my $app = Local::Checker->new;
  $app->{args} = ['FargateExampleRole'];

  is App::FargateStack::Checker::check_passrole($app)->{Status}, 'PASS', 'allowed decisions';
  is_deeply $app->{simulations}->[0]->[1], ['arn:aws:iam::123456789012:role/FargateExampleRole'], 'exact role name';

  $app->{decisions} = ['explicitDeny'];
  is App::FargateStack::Checker::check_passrole($app)->{Status}, 'FAIL', 'explicit deny';
  $app->{decisions} = ['implicitDeny'];
  is App::FargateStack::Checker::check_passrole($app)->{Status}, 'WARN', 'implicit deny';
  $app->{decisions} = [];
  is App::FargateStack::Checker::check_passrole($app)->{Status}, 'WARN', 'incomplete simulation';
  $app->{no_identity} = 1;
  is App::FargateStack::Checker::check_passrole($app)->{Status}, 'FAIL', 'identity unavailable';
};

subtest 'exit statuses and skipped checks' => sub {
  my $app = Local::Checker->new;
  $app->{args} = ['FargateExampleRole'];
  $app->{dns} = 0;
  $app->{https} = 0;
  $app->{check_secrets} = 0;

  my @tables;
  no warnings 'redefine';
  local *App::FargateStack::Checker::easy_table = sub {
    my %args = @_;

    push @tables, $args{data};

    return q{};
  };

  is App::FargateStack::Checker::check_fargate_env($app), 0, 'all performed checks pass';
  my %caps = map { $_->{'Service Type'} => $_->{Available} } @{ $tables[1] };
  is $caps{'HTTPS service'}, 'MAYBE', 'ACM not assessed';
  is $caps{'HTTP services'}, 'YES', 'explicitly skipped DNS is not a required check';

  $app->{logs_denied} = 1;
  is App::FargateStack::Checker::check_fargate_env($app), 2, 'failed read returns exit two';
};

subtest 'one-shot tasks in a public subnet' => sub {
  my @workloads = ( 'HTTP services', 'HTTPS service', 'Scheduled tasks', 'Daemon services' );

  my $assess = sub {
    my (%options) = @_;

    my $app = Local::Checker->new;
    @{$app}{ keys %options } = values %options;

    my %network;
    App::FargateStack::Checker::check_vpc_and_subnets( $app, \%network );
    my $egress = App::FargateStack::Checker::check_egress( $app, \%network );

    my @checks = (
      'Credentials', 'VPC/Subnets', 'ECS perms', 'CloudWatch Logs perms', 'iam:PassRole',
      'ALB subnet AZs', 'ELBv2 perms', 'Route 53', 'ACM', 'Events perms'
    );
    my @rows = ( $egress, map { { Check => $_, Status => 'PASS' } } @checks );
    my ($caps) = App::FargateStack::Checker::summarize_capabilities( \@rows, 1, \%network );

    return ( $egress, $caps );
  };

  my $attached = [ { Attachments => [ { VpcId => 'vpc-one' } ] } ];

  my ( $egress, $caps ) = $assess->( nat => [], gateways => $attached );
  is $egress->{Status}, 'FAIL', 'no private egress';
  like $egress->{Detail}, qr/public\ssubnet\sof\svpc-one.*--subnet-id/xsm, 'how to run a one-shot task';
  is $caps->{'One-shot tasks'}, 'MAYBE', 'one-shot task possible';
  is $caps->{$_}, 'NO', "$_ require private egress" foreach @workloads;

  foreach my $gateways ( [], undef, [ { Attachments => [ { VpcId => 'vpc-other' } ] } ] ) {
    ( $egress, $caps ) = $assess->( nat => [], gateways => $gateways );
    is $caps->{'One-shot tasks'}, 'NO', 'no usable internet gateway';
    unlike $egress->{Detail}, qr/subnet-id/xsm, 'no public subnet advice';
  }

  ( $egress, $caps ) = $assess->( gateways => $attached );
  is $caps->{$_}, 'YES', "$_ ready with NAT" foreach 'One-shot tasks', @workloads;
  unlike $egress->{Detail}, qr/subnet-id/xsm, 'no public subnet advice with NAT';
};

subtest 'errors are reduced to one line' => sub {
  my $json = <<'END_OF_ERROR';
API ERROR(400): Amazon::API::ACM->ListCertificates
{
  "__type":"com.amazon.coral.service#AccessDeniedException",
  "Message":"User: \"dev\" is not authorized to perform: acm:ListCertificates"
}
END_OF_ERROR

  my $xml = <<'END_OF_ERROR';
API ERROR(404): Amazon::API::IAM->GetRole
{
  "Error":{
    "Type":"Sender",
    "Message":"The role cannot be found.",
    "Code":"NoSuchEntity"
  }
}
END_OF_ERROR

  my %expected = (
    $json => 'AccessDeniedException: User: "dev" is not authorized to perform: acm:ListCertificates',
    $xml  => 'NoSuchEntity: The role cannot be found.',
    "API ERROR(503): Amazon::API::ACM->ListCertificates\n[ undef ]\n" => 'HTTP status 503',
    "endpoint parameter 'ServiceType' is required at /opt/lib/Amazon/API.pm line 2332.\n" => q{endpoint parameter 'ServiceType' is required},
    "first\nsecond\n" => 'first second',
  );

  is App::FargateStack::Checker::format_error($_), $expected{$_}, $expected{$_} foreach sort keys %expected;

  is length App::FargateStack::Checker::format_error( 'x' x 1_000 ), 303, 'long error truncated';
};

subtest 'checks report the AWS error' => sub {
  my $app = Local::Checker->new;
  my $denied = 'AccessDenied: not authorized';

  $app->{errors} = { acm => q{endpoint parameter 'ServiceType' is required at API.pm line 1.}, vpcs => $denied };

  my $acm = App::FargateStack::Checker::check_acm($app);
  is $acm->{Status}, 'FAIL', 'ACM failed';
  is $acm->{Detail}, q{Cannot list certificates in region: endpoint parameter 'ServiceType' is required}, 'reason reported';

  my $vpc = App::FargateStack::Checker::check_vpc_and_subnets( $app, {} );
  is $vpc->{Detail}, "Cannot describe VPCs: $denied", 'denied is not an empty region';

  $app->{errors} = {};
  $app->{vpcs} = [];
  is App::FargateStack::Checker::check_vpc_and_subnets( $app, {} )->{Detail}, 'No VPCs accessible in this region', 'empty region';

  $app->{errors} = { nat => $denied };
  my $egress = App::FargateStack::Checker::check_egress( $app, { candidates => ['vpc-one'] } );
  is $egress->{Status}, 'WARN', 'egress not known';
  like $egress->{Detail}, qr/Cannot\sdescribe\sNAT\sgateways:\s\Q$denied\E/xsm, 'NAT error reported';

  $app->{args} = ['FargateExampleRole'];
  $app->{errors} = { simulate => $denied };
  my $passrole = App::FargateStack::Checker::check_passrole($app);
  is $passrole->{Status}, 'WARN', 'simulation blocked';
  like $passrole->{Detail}, qr/\ASimulation\sunavailable.*\Q$denied\E\z/xsm, 'simulation error reported';
};

subtest 'a role is missing only if AWS says so' => sub {
  my $app = Local::Checker->new;
  my $check = sub { return App::FargateStack::Checker::check_service_linked_roles($app); };

  is $check->()->{Status}, 'PASS', 'roles visible';

  $app->{errors} = { AWSServiceRoleForECS => 'NoSuchEntity: cannot be found' };
  is $check->()->{Detail}, 'Missing required: AWSServiceRoleForECS', 'required role missing';

  $app->{errors} = { AWSServiceRoleForElasticLoadBalancing => 'NoSuchEntity: cannot be found' };
  is $check->()->{Detail}, 'Advisory missing: AWSServiceRoleForElasticLoadBalancing', 'advisory role missing';

  $app->{errors} = { AWSServiceRoleForECS => 'AccessDenied: iam:GetRole' };
  my $row = $check->();
  is $row->{Status}, 'WARN', 'role not known';
  is $row->{Detail}, 'Could not check AWSServiceRoleForECS: AccessDenied: iam:GetRole', 'not reported as missing';
};

subtest 'capabilities have a reason' => sub {
  my @checks = (
    'Credentials', 'VPC/Subnets', 'Egress', 'ECS perms', 'CloudWatch Logs perms',
    'ALB subnet AZs', 'ELBv2 perms', 'Route 53', 'Events perms'
  );
  my @rows = map { { Check => $_, Status => 'PASS' } } @checks;

  my $reasons = sub {
    my (%status) = @_;

    return ( App::FargateStack::Checker::summarize_capabilities(
      [ @rows, map { { Check => $_, Status => $status{$_} } } keys %status ], 1, {} ) )[2];
  };

  my $result = $reasons->( 'iam:PassRole' => 'WARN', ACM => 'FAIL' );
  is $result->{'HTTPS service'}, 'Failed: ACM', 'NO explained by the failure alone';
  is $result->{'One-shot tasks'}, 'Not confirmed: iam:PassRole', 'MAYBE explained';

  $result = $reasons->( 'iam:PassRole' => 'PASS', ACM => 'PASS' );
  is $result->{'HTTPS service'}, q{}, 'YES needs no reason';

  $result = $reasons->( 'iam:PassRole' => 'PASS' );
  is $result->{'HTTPS service'}, 'Not confirmed: ACM', 'skipped check';
};

done_testing;

1;
