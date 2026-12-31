#!/usr/bin/env perl

use strict;
use warnings;

use App::FargateStack;
use English qw(-no_match_vars);
use Test::More;

{
  package Local::Network;

  use parent qw(App::FargateStack);

  sub new {
    my ( $class, %args ) = @_;

    return bless {
      config => { vpc_id => 'vpc-test' },
      discovered => { private => ['subnet-a'] },
      %args,
    }, $class;
  }

  sub get_config { return shift->{config}; }
  sub get_cache { return shift->{cache}; }
  sub get_global_options { return {}; }
  sub get_vpc_id { return 'vpc-test'; }
  sub get_subnets { return shift->{subnets}; }
  sub set_subnets { $_[0]->{subnets} = $_[1]; return; }
  sub get_region { return 'us-east-1'; }
  sub get_account { return '123456789012'; }
  sub log_debug { return; }
  sub log_trace { return; }
  sub log_info { return; }
  sub log_warn { return; }
  sub check_result { return; }

  sub fetch_ec2 {
    my ( $self, %args ) = @_;

    if (%args) {
      $self->{ec2_options} = \%args;
      $self->{subnets} = $args{subnets} // $self->{discovered};
    }

    return $self;
  }

  sub validate_subnets {
    my ( $self, $subnets ) = @_;

    $self->{validated} = $subnets;

    return;
  }

  sub describe_subnets {
    my ( $self, $args ) = @_;

    return [ map { { SubnetId => $_, AvailabilityZone => $self->{zones}->{$_} } } @{ $args->{subnets} } ];
  }

  sub common_args {
    my ( $self, @keys ) = @_;

    my %values = ( config => $self->{config}, tasks => $self->{config}->{tasks}, dryrun => 1 );

    return @values{@keys};
  }
}

subtest 'explicit selections independent of cache' => sub {
  foreach my $cache ( 0, 1 ) {
    my $selected = { private => ['subnet-selected'] };
    my $stack = Local::Network->new( cache => $cache, config => { subnets => $selected } );

    $stack->_init_ec2;

    is_deeply $stack->{ec2_options}->{subnets}, $selected, 'configured selection passed to EC2';
    is_deeply $stack->{validated}, $selected, 'selected subnet validated';
  }

  my $stack = Local::Network->new;

  $stack->_init_ec2;

  ok !exists $stack->{ec2_options}->{subnets}, 'discover when not configured';
  is_deeply $stack->{config}->{subnets}, { private => ['subnet-a'] }, 'discovered selection retained';
};

subtest 'deployment minima' => sub {
  my $stack = Local::Network->new( subnets => { private => ['subnet-a'] } );

  foreach my $type (qw(task daemon http https)) {
    ok eval { $stack->validate_task_subnets( { example => { type => $type } } ); 1; },
      "$type has sufficient private task placement";
  }

  is_deeply [ $stack->get_service_subnets('daemon') ], ['subnet-a'], 'one subnet daemon supported';

  $stack->{subnets} = { public => ['subnet-public'] };

  ok eval { $stack->validate_task_subnets( { example => { type => 'task' } } ); 1; },
    'public-only stack supports explicit one-shot selection';

  foreach my $task ( { type => 'task', schedule => 'rate(1 minute)' }, { type => 'daemon' }, { type => 'http' } ) {
    eval { $stack->validate_task_subnets( { example => $task } ); };

    like $EVAL_ERROR, qr/require\sat\sleast\sone\sprivate\ssubnet/xsm, 'provisioning rejects missing private placement';
  }

  eval { $stack->get_service_subnets('daemon'); };

  like $EVAL_ERROR, qr/private\ssubnet/xsm, 'daemon does not fall back to public subnet';

  $stack->{config}->{tasks} = { example => { type => 'task', schedule => 'rate(1 minute)' } };

  eval { $stack->create_event_target('example'); };

  like $EVAL_ERROR, qr/scheduled\stasks\srequire/xsm, 'scheduled target does not fall back to public subnet';
};

subtest 'ALB subnets occupy different zones' => sub {
  my $stack = Local::Network->new(
    subnets => { private => [qw(subnet-a subnet-a2 subnet-b)], public => [qw(subnet-c subnet-pub-a subnet-pub-b)] },
    zones => {
      'subnet-a' => 'a', 'subnet-a2' => 'a', 'subnet-b' => 'b',
      'subnet-c' => 'c', 'subnet-pub-a' => 'a', 'subnet-pub-b' => 'b',
    },
  );

  is_deeply $stack->select_alb_subnets('private'), [qw(subnet-a subnet-b)], 'internal ALB chooses distinct zones';
  is_deeply $stack->select_alb_subnets('public'), [qw(subnet-pub-a subnet-pub-b)], 'public ALB prefers task zones';

  $stack->{subnets}->{private} = [qw(subnet-a subnet-a2)];
  eval { $stack->select_alb_subnets('private'); };

  like $EVAL_ERROR, qr/different\sAvailability\sZones/xsm, 'two IDs in one zone insufficient';

  $stack->{subnets}->{public} = [qw(subnet-c)];
  eval { $stack->select_alb_subnets('public'); };

  like $EVAL_ERROR, qr/two\spublic\ssubnets/xsm, 'new public ALB requires two subnets';
};

done_testing;

1;
