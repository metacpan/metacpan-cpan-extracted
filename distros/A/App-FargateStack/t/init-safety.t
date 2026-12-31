#!/usr/bin/env perl

use strict;
use warnings;

use App::FargateStack;
use English qw(-no_match_vars);
use File::Temp qw(tempdir);
use Test::More;

{
  package Local::STS;

  sub get_caller_identity {
    my ($self) = @_;

    ++$self->{calls};

    return { Account => $self->{account} };
  }

  sub check_result {
    my ($self) = @_;

    die 'simulated STS failure'
      if $self->{fail};

    return 1;
  }
}

{
  package Local::Init;

  use parent qw(App::FargateStack);

  sub new {
    my ( $class, %args ) = @_;

    return bless {
      config => {},
      sts => bless( { account => '123456789012', calls => 0 }, 'Local::STS' ),
      %args,
    }, $class;
  }

  sub get_version { return 0; }
  sub get_config { return shift->{config}; }
  sub set_config { $_[0]->{config} = $_[1]; return; }
  sub set_config_name { return; }
  sub get_history { return 0; }
  sub get_dryrun { return shift->{dryrun}; }
  sub set_dryrun { $_[0]->{dryrun} = $_[1]; return; }
  sub command { return shift->{command}; }
  sub commands { return shift->{commands}; }
  sub get_cache { return shift->{cache}; }
  sub fetch_sts { return shift->{sts}; }
  sub get_profile { return 'sandbox'; }
  sub set_account { $_[0]->{account} = $_[1]; return; }
  sub log_info { return; }
  sub _init_config { return shift->{config}; }
  sub _init_defaults { return; }
  sub _init_ec2 { die 'unexpected infrastructure discovery'; }
}

subtest 'live account validation' => sub {
  foreach my $cache ( 0, 1 ) {
    my $stack = Local::Init->new( cache => $cache, config => { account => '123456789012' } );

    $stack->_init_account;

    is $stack->{sts}->{calls}, 1, 'STS called even with cache enabled';
    is $stack->{account}, '123456789012', 'matching account accepted';

    $stack->{config}->{account} = '999999999999';

    eval { $stack->_init_account; };

    like $EVAL_ERROR, qr/account.*999999999999.*123456789012/xsm, 'mismatched account rejected';
    is $stack->{config}->{account}, '999999999999', 'configured account not overwritten';
    is $stack->{sts}->{calls}, 2, 'checked live identity again';
  }

  my $stack = Local::Init->new;

  $stack->_init_account;

  is $stack->{config}->{account}, '123456789012', 'fresh stack records account';

  $stack->{sts}->{fail} = 1;
  eval { $stack->_init_account; };

  like $EVAL_ERROR, qr/simulated\sSTS\sfailure/xsm, 'STS failure propagated';
};

subtest 'dry-run command manifest' => sub {
  no warnings qw(redefine once);

  my %options;

  local *App::FargateStack::new = sub {
    my ( $class, %args ) = @_;
    %options = %args;
    return bless {}, 'Local::Dispatch';
  };
  local *Local::Dispatch::run = sub { return 0; };

  is( App::FargateStack->main, 0, 'dispatcher initialized' );
  is $options{default_options}->{dryrun}, 0, 'dry-run disabled by default';

  my $commands = $options{commands};

  foreach my $command (qw(apply start-service stop-service stop-task update-service redeploy add-scaling-policy)) {
    my $stack = Local::Init->new( commands => $commands, command => $command, dryrun => 1 );

    eval { $stack->init; };

    like $EVAL_ERROR, qr/--dry-run\sis\snot\ssupported/xsm, "$command rejects dry-run";
    is $stack->{sts}->{calls}, 0, 'rejected before STS or infrastructure discovery';
  }

  foreach my $command (qw(plan run-task destroy deploy-image register-task update-target)) {
    ok $commands->{$command}->[2]->{dryrun}, "$command opts in";
  }

  my $stack = Local::Init->new(
    commands => { plan => [ undef, 'info', { dryrun => 1, skip_init => 1, skip_config => 1 } ] },
    command => 'plan',
    dryrun => 0,
  );

  $stack->init;

  ok $stack->{dryrun}, 'plan selects dry-run before dispatch';

  $stack = Local::Init->new(
    commands => { 'update-service' => [ undef, 'error', { skip_init => 1 } ] },
    command => 'update-service',
    config => { account => '999999999999' },
  );

  eval { $stack->init; };

  like $EVAL_ERROR, qr/account.*does\snot\smatch/xsm, 'skip_init does not bypass account validation';
};

subtest 'dry-run aliases' => sub {
  my $dir = tempdir( CLEANUP => 1 );

  local $ENV{HOME} = $dir;

  my @inc = map { ( '-I', $_ ) } grep { !ref $_ } @INC;
  my $source = <<'PERL';
use App::FargateStack;
no warnings qw(redefine once);
local *App::FargateStack::_init_config = sub { die 'unexpected config read'; };
local *App::FargateStack::_init_account = sub { die 'unexpected STS call'; };
open STDERR, '>&', STDOUT or die $!;
exit App::FargateStack->main;
PERL

  foreach my $option (qw(--dry-run --dryrun -d)) {
    open my $fh, '-|', $EXECUTABLE_NAME, @inc, '-e', $source, '--', $option, 'apply'
      or die $OS_ERROR;

    my $output = join q{}, <$fh>;
    close $fh;

    isnt $CHILD_ERROR >> 8, 0, "$option apply fails";
    like $output, qr/use\splan\sinstead/xsm, 'plan guidance';
    unlike $output, qr/unexpected/xsm, 'no initialization';
  }
};

done_testing;

1;
