#!/usr/bin/env perl

use strict;
use warnings;

use App::Events;
use App::FargateStack::Builder::Events;
use English qw(-no_match_vars);
use Test::More;

my $year   = 1901 + (localtime)[5];
my $events = bless {}, 'App::Events';

subtest 'valid expressions' => sub {
  my %expressions = (
    'rate(5 minutes)'          => 'rate(5 minutes)',
    'rate(1 minute)'           => 'rate(1 minute)',
    'rate(1 hour)'             => 'rate(1 hour)',
    'rate(1 day)'              => 'rate(1 day)',
    'rate(90 minutes)'         => 'rate(90 minutes)',
    'rate(1 days)'             => 'rate(1 day)',
    'rate(5 minute)'           => 'rate(5 minutes)',
    'rate(5  minutes)'         => 'rate(5 minutes)',
    'cron(0 10 * * ? *)'       => 'cron(0 10 * * ? *)',
    'cron(0 10 * * * *)'       => 'cron(0 10 * * ? *)',
    'cron(0 10 1 * * *)'       => 'cron(0 10 1 * ? *)',
    'cron(0 10 * * MON *)'     => 'cron(0 10 ? * MON *)',
    'cron(0/5 * * * ? *)'      => 'cron(0/5 * * * ? *)',
    'cron(0 10 ? * MON-FRI *)' => 'cron(0 10 ? * MON-FRI *)',
  );

  foreach my $schedule ( sort keys %expressions ) {
    my $result = $events->validate_schedule($schedule);
    is $result, $expressions{$schedule}, $schedule;
    is $events->validate_schedule($result), $result, 'result is stable';
  }
};

subtest 'invalid expressions' => sub {
  my @expressions = (
    1, q{}, undef, 'nonsense', 'rate()', 'rate(5)', 'rate(0 minutes)', 'rate(-1 minutes)', 'rate(5 weeks)', 'rate(five minutes)',
    'cron(0 10 * * ?)', 'cron(0 10 ? * ? *)', 'cron(0 10 1 * MON *)', 'cron(0 25 * * ? *)', "at($year-01-01T00:00:00)",
  );

  ok !$events->validate_schedule($_), sprintf '[%s] rejected', $_ // 'undef' foreach @expressions;
};

{
  package Local::Builder;

  our $AUTOLOAD;

  sub new               { my ( $class, $schedule ) = @_; return bless { tasks => { job => { type => 'task', schedule => $schedule } } }, $class; }
  sub common_args       { my ($self) = @_; return ( {}, 1, {}, $self->{tasks} ); }
  sub get_logger        { return $_[0]; }
  sub fetch_events      { return $_[0]; }
  sub validate_schedule { my ( $self, @args ) = @_; return $events->validate_schedule(@args); }
  sub rule_exists       { my ( $self, $name, $schedule ) = @_; $self->{rule} = $schedule; return 0; }
  sub AUTOLOAD          { return; }
  sub DESTROY           { return; }
}

subtest 'configuration during plan' => sub {
  my %expected = (
    'rate(5 minutes)'    => 'rate(5 minutes)',
    'cron(0 10 * * ? *)' => 'cron(0 10 * * ? *)',
    'cron(0 10 * * * *)' => 'cron(0 10 * * ? *)',
  );

  foreach my $schedule ( sort keys %expected ) {
    my $builder = Local::Builder->new($schedule);
    App::FargateStack::Builder::Events::build_events($builder);
    is $builder->{tasks}->{job}->{schedule}, $expected{$schedule}, 'schedule saved in configuration';
    is $builder->{rule}, $expected{$schedule}, 'schedule of the rule';
  }

  my $builder = Local::Builder->new('at(2099-01-01T00:00:00)');
  ok !eval { App::FargateStack::Builder::Events::build_events($builder); 1; }, 'one-time schedule rejected';
  like $EVAL_ERROR, qr/invalid\sschedule\sexpression/xsm, 'diagnostic';
};

{
  package Local::Role;

  our @ISA = ('Local::Builder');

  sub new             { my ( $class, %config ) = @_; return bless { config => {%config} }, $class; }
  sub common_args     { my ($self) = @_; return ( $self->{config}, $self->{dryrun} // q{} ); }
  sub get_config      { return $_[0]->{config}; }
  sub create_events_role { return ( 'EventsRole', $_[0]->{dryrun} ? undef : 'arn:role/EventsRole' ); }
  sub create_default     { return 'EventsPolicy'; }
  sub add_events_policy  { return; }
  sub fetch_iam          { return $_[0]; }
}

subtest 'events role is saved' => sub {
  # Without a plan there is no events_role in the configuration.
  foreach my $config ( {}, { events_role => {} } ) {
    my $builder = Local::Role->new( %{$config} );
    App::FargateStack::Builder::Events::build_events_iam_role($builder);
    is_deeply $builder->{config}->{events_role},
      { name => 'EventsRole', arn => 'arn:role/EventsRole', policy_name => 'EventsPolicy' },
      $config->{events_role} ? 'apply after plan' : 'apply without plan';
  }
};

done_testing;

1;
