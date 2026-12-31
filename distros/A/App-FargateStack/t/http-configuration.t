#!/usr/bin/env perl

use strict;
use warnings;

use App::FargateStack::Builder;
use App::FargateStack::Builder::HTTPService;
use App::FargateStack::Builder::TaskDefinition;
use App::FargateStack::Builder::Utils qw(backend_ingress_ports);
use English qw(-no_match_vars);
use Test::More;

{
  package Local::HTTP;

  sub new {
    my ( $class, $type, $alb ) = @_;

    return bless {
      config => {
        app => { name => 'test' },
        tasks => { web => { type => $type } },
        alb => $alb,
        security_groups => { fargate => { group_id => 'sg-task' } },
      },
    }, $class;
  }

  sub get_config { return shift->{config}; }
  sub get_http { return 'web'; }
  sub has_https_service { return shift->{config}->{tasks}->{web}->{type} eq 'https' ? 'web' : undef; }
  sub is_https { return shift->has_https_service; }
  sub get_create_alb { return !shift->{discover}; }
  sub fetch_ec2 { return shift; }
  sub fetch_elbv2 { return shift; }
  sub create_alb_security_group { return 'sg-alb'; }
  sub create_default { return 'test'; }
  sub log_warn { push @{ $_[0]->{warnings} }, $_[1]; return; }
  sub log_error { return; }
  sub log_trace { return; }
  sub log_info { return; }
  sub log_debug { return; }
  sub check_result { return; }
  sub inc_required_resources { return; }
  sub target_group_exists { return; }
  sub set_alb { return; }
  sub find_security_group_name { return 'test-sg'; }
  sub inc_existing_resources { return; }
  sub get_alb { return shift->{found}; }

  sub find_alb {
    my ( $self, $type ) = @_;

    $self->{discovered_type} = $type;

    return ( 'arn:existing', 'sg-alb' );
  }

  sub describe_load_balancer { return shift->{found}; }

  sub validate_alb {
    my ( $self, %args ) = @_;

    $self->{validated_scheme} = $args{scheme};

    return $self->{found};
  }

  sub common_args {
    my ( $self, @keys ) = @_;

    my %args = ( %{ $self->{config} }, config => $self->{config}, dryrun => 0 );

    return @args{@keys};
  }

  sub select_alb_subnets {
    my ( $self, $type ) = @_;

    $self->{subnet_type} = $type;

    return [qw(subnet-a subnet-b)];
  }

  sub create_load_balancer {
    my ( $self, %args ) = @_;

    $self->{scheme} = $args{scheme};

    return { LoadBalancers => [ { LoadBalancerArn => 'arn:alb' } ] };
  }

  sub create_target_group {
    my ( $self, %args ) = @_;

    $self->{target_group} = \%args;

    return 'arn:target';
  }
}

subtest 'ALB visibility independent of listener protocol' => sub {
  foreach my $type (qw(http https)) {
    foreach my $visibility (qw(public private)) {
      my $stack = Local::HTTP->new( $type, { type => $visibility } );

      App::FargateStack::Builder::configure_alb($stack);
      App::FargateStack::Builder::HTTPService::create_alb($stack);

      is $stack->{subnet_type}, $visibility, "$type $visibility subnet selection";
      is $stack->{scheme}, $visibility eq 'public' ? 'internet-facing' : 'internal', "$type $visibility scheme";
      is $stack->{config}->{alb}->{port}, $type eq 'https' ? 443 : 80, 'listener port derives from protocol';
      ok $stack->{config}->{alb}->{redirect_80}, 'HTTPS redirect defaults before SG creation'
        if $type eq 'https';
      ok scalar(grep { /unencrypted/xsm } @{ $stack->{warnings} // [] }), 'warn about public HTTP'
        if $type eq 'http' && $visibility eq 'public';

      $stack = Local::HTTP->new( $type, { type => $visibility } );
      $stack->{discover} = 1;
      $stack->{found} = {
        LoadBalancerName => 'existing', Type => 'application',
        Scheme => $visibility eq 'public' ? 'internet-facing' : 'internal',
        SecurityGroups => [qw(sg-alb sg-task)],
      };

      App::FargateStack::Builder::configure_alb($stack);
      App::FargateStack::Builder::HTTPService::create_alb($stack);
      is $stack->{discovered_type}, $visibility, 'discover by configured visibility';
      is $stack->{validated_scheme}, $stack->{found}->{Scheme}, 'validate discovered scheme';
      is $stack->{config}->{alb}->{arn}, 'arn:existing', 'existing ALB selected';
      ok !exists $stack->{scheme}, 'no new ALB created';
    }

    my $stack = Local::HTTP->new( $type, {} );
    App::FargateStack::Builder::configure_alb($stack);
    is $stack->{config}->{alb}->{type}, $type eq 'https' ? 'public' : 'private', 'default visibility retained';
  }
};

subtest 'backend port resolution' => sub {
  foreach my $task ( {}, { port => 8080 }, { container_port => 8080 }, { host_port => 8080 },
    { port => 8080, container_port => 8080, host_port => 8080 } ) {
    my $port = keys %{$task} ? 8080 : 80;
    my $mapping = App::FargateStack::Builder::TaskDefinition::define_port_mapping( $task, 'https' );

    is_deeply $mapping, [ { protocol => 'tcp', hostPort => $port, containerPort => $port } ], 'consistent port mapping';
  }

  foreach my $task ( { port => 80, container_port => 8080 }, { container_port => 0 }, { port => 65536 } ) {
    eval { App::FargateStack::Builder::TaskDefinition::define_port_mapping( $task, 'http' ); };
    like $EVAL_ERROR, qr/ERROR:/xsm, 'invalid or conflicting port rejected';
  }

  is_deeply [ backend_ingress_ports({ container_port => 8080, health_check => { port => 8080 } }) ],
    [8080], 'identical health port deduplicated';
  is_deeply [ backend_ingress_ports({ port => 8080, health_check => { port => 'traffic-port' } }) ],
    [8080], 'traffic-port uses backend port';

  my $stack = Local::HTTP->new( 'https', { type => 'private' } );
  $stack->{config}->{tasks}->{web}->{container_port} = 8080;

  App::FargateStack::Builder::HTTPService::create_target_group($stack);

  is $stack->{target_group}->{port}, 8080, 'target group backend port';
  is $stack->{target_group}->{health_check}->{port}, 8080, 'default health check port';
};

subtest 'resolving a port does not change the task' => sub {
  my $task = { type => 'http', container_port => 8080 };

  App::FargateStack::Builder::TaskDefinition::define_port_mapping( $task, 'http' );
  is_deeply $task, { type => 'http', container_port => 8080 }, 'no empty keys added';

  $task->{host_port} = 80;
  eval { App::FargateStack::Builder::TaskDefinition::define_port_mapping( $task, 'http' ); };
  like $EVAL_ERROR, qr/\Qmust agree for Fargate, found [container_port: 8080, host_port: 80]\E/xsm, 'conflicting settings named';
};

subtest 'redirect saved in the wrong section' => sub {
  my $stack = Local::HTTP->new( 'https', { type => 'public' } );
  my $config = $stack->{config};

  $config->{arn} = { redirect_80 => 1 };
  App::FargateStack::Builder::configure_alb($stack);
  ok !exists $config->{arn}, 'obsolete section removed';
  ok $config->{alb}->{redirect_80}, 'redirect enabled';

  $config->{arn} = { redirect_80 => 1, other => 'x' };
  $config->{alb}->{redirect_80} = 0;
  App::FargateStack::Builder::configure_alb($stack);
  is_deeply $config->{arn}, { other => 'x' }, 'other settings kept';
  is $config->{alb}->{redirect_80}, 0, 'explicit setting kept';

  delete $config->{arn};
  App::FargateStack::Builder::configure_alb($stack);
  ok !exists $config->{arn}, 'section not created';
};

subtest 'health checks cannot be disabled' => sub {
  foreach my $enabled ( 'false', 0 ) {
    my $stack = Local::HTTP->new( 'http', { type => 'private' } );
    $stack->{config}->{tasks}->{web}->{health_check} = { enabled => $enabled };

    no warnings qw(once);
    local *Local::HTTP::get_logger = sub { return shift; };
    local *Local::HTTP::error      = sub { return; };

    ok !eval { App::FargateStack::Builder::HTTPService::create_target_group($stack); 1; }, "[$enabled] rejected";
    ok !$stack->{target_group}, 'no target group created';
  }

  my $stack = Local::HTTP->new( 'http', { type => 'private' } );
  $stack->{config}->{tasks}->{web}->{health_check} = { enabled => 'true', path => '/health' };
  App::FargateStack::Builder::HTTPService::create_target_group($stack);
  ok $stack->{target_group}, 'enabled health check accepted';
};

done_testing;

1;
