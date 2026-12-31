#!/usr/bin/env perl

use strict;
use warnings;

use App::FargateStack;
use English qw(-no_match_vars);
use Test::More;

my $arn = 'arn:aws:ecs:us-east-1:123456789012';

{
  package Local::Stack;

  use parent -norequire, qw(App::FargateStack);

  sub new {
    my ( $class, %options ) = @_;

    return bless {
      config => {
        app   => { name => 'nightly' },
        tasks => { report => { type => 'task', schedule => 'rate(5 minutes)' } },
      },
      families => {},
      puts     => [],
      errors   => [],
      %options,
    }, $class;
  }

  sub get_config   { return $_[0]->{config}; }
  sub get_dryrun   { return $_[0]->{dryrun} // q{}; }
  sub get_force    { return $_[0]->{force}; }
  sub get_args     { return 'report'; }
  sub common_args  { my ($self) = @_; return ( $self->{config}, $self->get_dryrun, {}, $self->{config}->{tasks} ); }
  sub log_error    { push @{ $_[0]->{errors} }, $_[1]; return; }
  sub log_info     { return; }
  sub log_warn     { my ( $self, @args ) = @_; push @{ $self->{warnings} }, sprintf shift @args, @args; return; }
  sub fetch_ecs    { return $_[0]; }
  sub fetch_events { return $_[0]; }
  sub check_result { return 1; }

  sub describe_task_definition { return $_[0]->{families}->{ $_[1] }; }
  sub set_event_bus_name       { return; }
  sub target_exists            { return $_[0]->{target}; }
  sub validate_schedule        { return $_[1]; }
  sub rule_exists              { return $_[0]->{exists}; }
  sub describe_rule            { return { State => $_[0]->{state} }; }
  sub put_rule                 { my ( $self, %args ) = @_; push @{ $self->{puts} }, \%args; return {}; }
  sub taskdef_has_changed      { return 0; }
  sub build_events_iam_role    { return; }
  sub create_event_target      { return; }
  sub inc_required_resources   { return; }
  sub inc_existing_resources   { return; }
}

########################################################################
sub definition {
########################################################################
  my ($role) = @_;

  return { executionRoleArn => "arn:aws:iam::123456789012:role/$role" };
}

subtest 'no conflict' => sub {
  my $stack = Local::Stack->new;
  ok $stack->check_name_conflicts, 'new names';

  $stack->{families}->{report} = definition('FargateNightlyRole');
  $stack->{target} = { Arn => "$arn:cluster/nightly-cluster" };
  ok $stack->check_name_conflicts, 'definition and rule of this stack';

  $stack->{config}->{role}->{name}    = 'custom-role';
  $stack->{config}->{cluster}->{name} = 'custom-cluster';
  $stack->{families}->{report} = definition('custom-role');
  $stack->{target} = { Arn => "$arn:cluster/custom-cluster" };
  ok $stack->check_name_conflicts, 'configured names';
};

subtest 'conflicts' => sub {
  my %other = (
    families => { report => definition('FargateOtherRole') },
    target   => { Arn => "$arn:cluster/other-cluster" },
  );

  my $stack = Local::Stack->new(%other);
  ok !eval { $stack->check_name_conflicts; 1; }, 'apply stops';
  like $EVAL_ERROR, qr/family\s\[report\].*FargateOtherRole.*schedule\sof\stask\s\[report\].*other-cluster/xsm, 'both conflicts reported';

  $stack = Local::Stack->new( %other, dryrun => '(dryrun)' );
  ok !$stack->check_name_conflicts, 'plan continues';
  is scalar @{ $stack->{errors} }, 1, 'plan reports the conflict';

  $stack = Local::Stack->new( %other, force => 1 );
  ok !$stack->check_name_conflicts, 'force continues';

  $stack = Local::Stack->new(%other);
  $stack->{config}->{tasks}->{report}->{family} = 'nightly-report';
  delete $stack->{target};
  ok $stack->check_name_conflicts, 'a different family avoids the conflict';

  $stack = Local::Stack->new(%other);
  ok !eval { $stack->update_rule_state(0); 1; }, 'cannot disable the schedule of another stack';
  like $EVAL_ERROR, qr/used\sby\sanother\sstack/xsm, 'diagnostic';

  # Nothing may be created before the check.
  no warnings qw(redefine once);
  $stack = Local::Stack->new(%other);
  local *Local::Stack::benchmark       = sub { return; };
  local *Local::Stack::get_http        = sub { return; };
  local *Local::Stack::get_subnets     = sub { return {}; };
  local *Local::Stack::section_break   = sub { return; };
  local *Local::Stack::build_log_group = sub { die 'unexpected resource creation'; };
  local *App::FargateStack::Builder::confirm = sub { return 1; };
  ok !eval { $stack->build; 1; }, 'build stops';
  like $EVAL_ERROR, qr/used\sby\sanother\sstack/xsm, 'before creating resources';

  $stack = Local::Stack->new;
  local *Local::Stack::get_http              = sub { return 'web'; };
  local *Local::Stack::check_elb_names       = sub { return 1; };
  local *Local::Stack::check_domain_conflict = sub { die 'domain in use'; };
  ok !eval { $stack->build; 1; }, 'build stops';
  like $EVAL_ERROR, qr/domain\sin\suse/xsm, 'domain checked before creating resources';
};

subtest 'schedule state' => sub {
  my @cases = (
    [ 0,  undef,      1, 'new rule is enabled' ],
    [ -1, 'ENABLED',  1, 'changed rule stays enabled' ],
    [ -1, 'DISABLED', 0, 'changed rule stays disabled' ],
  );

  foreach my $case (@cases) {
    my ( $exists, $state, $expected, $name ) = @{$case};
    my $stack = Local::Stack->new( exists => $exists, state => $state );
    $stack->build_events;
    is $stack->{puts}->[0]->{state} ? 1 : 0, $expected, $name;
  }

  my $stack = Local::Stack->new( exists => 1, state => 'DISABLED' );
  $stack->build_events;
  is_deeply $stack->{puts}, [], 'unchanged rule not written';

  $stack = Local::Stack->new( exists => 0, dryrun => '(dryrun)' );
  $stack->build_events;
  is_deeply $stack->{puts}, [], 'plan does not write';
  unlike join( "\n", @{ $stack->{warnings} } ), qr/successfully/xsm, 'plan does not report success';
};

done_testing;

1;
