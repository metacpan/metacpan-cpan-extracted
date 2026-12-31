#!/usr/bin/env perl

use strict;
use warnings;

# Commands wait for ECS to update its status.
BEGIN { *CORE::GLOBAL::sleep = sub { return 0; }; }

use App::FargateStack;
use English qw(-no_match_vars);
use Test::More;

{
  package Local::ECS;

  sub new            { return bless { updates => [] }, shift; }
  sub check_result   { return 1; }
  sub get_error      { return 'simulated error'; }
  sub list_services  { return [ map {"arn:service/demo-cluster/$_"} qw(alpha beta) ]; }
  sub update_service {
    my ( $self, %args ) = @_;
    push @{ $self->{updates} }, \%args;
    return { map { $_ => 1 } qw(status runningCount desiredCount pendingCount taskDefinition) };
  }
}

{
  package Local::Stack;

  use parent -norequire, qw(App::FargateStack);

  sub new {
    my ( $class, $services, $command, @args ) = @_;

    my %tasks = ( job => { type => 'task' } );
    @tasks{ keys %{$services} } = values %{$services};

    return bless {
      ecs     => Local::ECS->new,
      command => $command,
      args    => \@args,
      config  => { cluster => { name => 'demo-cluster' }, tasks => \%tasks },
    }, $class;
  }

  sub get_config                 { return $_[0]->{config}; }
  sub get_cache                  { return q{}; }
  sub get_dryrun                 { return q{}; }
  sub get_color                  { return 0; }
  sub get_force                  { return 1; }
  sub get_args                   { return @{ $_[0]->{args} }; }
  sub command                    { return $_[0]->{command}; }
  sub fetch_ecs                  { return $_[0]->{ecs}; }
  sub get_ecs                    { return $_[0]->{ecs}; }
  sub check_name_conflicts       { return; }
  sub check_latest_image         { return 1; }
  sub get_latest_task_definition { return 'arn:task-definition/alpha:2'; }
  sub cmd_service_status         { return 0; }
  sub build_service              { my ( $self, @args ) = @_; $self->{built} = \@args; return; }
  sub log_info                   { return; }
  sub log_debug                  { return; }
  sub log_error                  { return; }
}

my %handler = (
  'start-service'             => \&App::FargateStack::cmd_start_stop_service,
  'stop-service'              => \&App::FargateStack::cmd_start_stop_service,
  'update-service'            => \&App::FargateStack::cmd_update_service,
  'redeploy'                  => \&App::FargateStack::cmd_redeploy,
  'deploy-service'            => \&App::FargateStack::cmd_deploy_service,
  'delete-autoscaling-policy' => \&App::FargateStack::Autoscaling::cmd_delete_autoscaling_policy,
);

########################################################################
sub run_command {
########################################################################
  my ( $services, $command, @args ) = @_;

  my $stack  = Local::Stack->new( $services, $command, @args );
  my $output = q{};

  open my $fh, '>', \$output or die "could not capture output: $OS_ERROR";
  local *STDOUT = $fh;

  my $ok    = eval { $handler{$command}->($stack); 1; };
  my $error = $ok ? q{} : $EVAL_ERROR;

  return ( $stack, $error, $output );
}

my %one = ( alpha => { type => 'daemon' } );
my %two = ( %one, beta => { type => 'https' } );

subtest 'service names' => sub {
  foreach my $command ( sort keys %handler ) {
    foreach my $case (
      [ 'mistyped',     \%one, qr/no\sservice\snamed\s\[alpah\].*\[alpha\]/xsm,  'alpah' ],
      [ 'mistyped',     \%two, qr/no\sservice\snamed\s\[alpah\].*alpha,\sbeta/xsm, 'alpah' ],
      [ 'not service',  \%one, qr/no\sservice\snamed\s\[job\]/xsm,               'job' ],
      [ 'missing name', \%two, qr/more\sthan\sone\sservice.*alpha,\sbeta/xsm ],
      [ 'no services',  {},    qr/no\sservices\sdefined/xsm ],
    ) {
      my ( $name, $services, $expected, @args ) = @{$case};
      my ( $stack, $error ) = run_command( $services, $command, @args );

      like $error, $expected, "$command: $name";
      ok !@{ $stack->{ecs}->{updates} } && !$stack->{built}, "$command: nothing changed";
    }
  }
};

subtest 'counts' => sub {
  my %three = ( alpha => { type => 'daemon', desired_count => 3 } );

  foreach my $case (
    [ \%one,   1, 'start-service' ],
    [ \%one,   2, 'start-service', 2 ],
    [ \%two,   2, 'start-service', 'alpha', 2 ],
    [ \%three, 3, 'start-service', 'alpha' ],
    [ \%three, 1, 'start-service', 'alpha', 1 ],
    [ \%three, 0, 'stop-service' ],
  ) {
    my ( $services, $expected, @command ) = @{$case};
    my ( $stack, $error ) = run_command( $services, @command );

    is $error, q{}, "@command";
    is_deeply [ map { [ @{$_}{qw(service_name desired_count)} ] } @{ $stack->{ecs}->{updates} } ], [ [ 'alpha', $expected ] ],
      "count is $expected";
  }

  my ($stack) = run_command( \%three, 'deploy-service' );
  is_deeply $stack->{built}, [ 'alpha', 3 ], 'deploy-service uses desired_count';

  ($stack) = run_command( \%three, 'deploy-service', 2 );
  is_deeply $stack->{built}, [ 'alpha', 2 ], 'deploy-service count without name';
};

subtest 'update-service note' => sub {
  my ( $stack, $error, $output ) = run_command( \%two, 'update-service', 'alpha' );

  is $error, q{}, 'updated';
  is $stack->{ecs}->{updates}->[0]->{service_name}, 'alpha', 'requested service';
  like $output, qr/only\sif\sthe\stask\sdefinition\shas\schanged.*redeploy\salpha/xsm, 'note';
};

done_testing;

1;
