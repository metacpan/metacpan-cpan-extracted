#!/usr/bin/env perl

use strict;
use warnings;

use App::FargateStack::Builder;
use App::FargateStack::Builder::HTTPService;
use App::FargateStack::Builder::Utils;
use English qw(-no_match_vars);
use Test::More;

{
  package Local::Stack;

  sub new {
    my ( $class, $app, $alb, $task ) = @_;

    return bless {
      config  => { app => { name => $app }, alb => $alb // {}, tasks => { web => { type => 'http', %{ $task // {} } } } },
      created => 0,
    }, $class;
  }

  sub get_config         { return $_[0]->{config}; }
  sub get_http           { return 'web'; }
  sub get_create_alb     { return; }
  sub is_https           { return; }
  sub fetch_elbv2        { return $_[0]; }
  sub fetch_ec2          { return $_[0]; }
  sub find_alb           { die "ERROR: No ALBs of type: internal\n"; }
  sub log_error          { return; }
  sub log_warn           { return; }
  sub log_trace          { return; }
  sub select_alb_subnets { return [qw(subnet-a subnet-b)]; }

  sub common_args {
    my ( $self, @keys ) = @_;
    my %args = ( %{ $self->{config} }, config => $self->{config}, dryrun => q{} );
    return @args{@keys};
  }

  sub create_alb_security_group { $_[0]->{created}++; die "created\n"; }
  sub create_default            { goto &App::FargateStack::Builder::Utils::create_default; }
}

########################################################################
sub names_error {
########################################################################
  my @args = @_;

  return eval { App::FargateStack::Builder::HTTPService::check_elb_names( Local::Stack->new(@args) ); 1; } ? q{} : $EVAL_ERROR;
}

my $create = { create => 'true' };

subtest 'valid names' => sub {
  foreach my $case (
    [ 'website', $create ],
    [ 'my-internal', $create ],
    [ 'internal', { %{$create}, name => 'my-alb' } ],
    [ 'internal', { arn => 'arn:alb' } ],
    [ 'internal' ],
    [ 'x' x 40, { arn => 'arn:alb' }, { target_group_arn => 'arn:tg' } ],
  ) {
    is names_error( @{$case} ), q{}, $case->[0];
  }
};

subtest 'invalid names' => sub {
  my @cases = (
    [ qr/load\sbalancer\sname\s\[internal-alb\].*begin\swith\s"internal-".*alb[.]name/xsm, 'internal', $create ],
    [ qr/load\sbalancer\sname\s\[bad_name\].*letters,\sdigits/xsm, 'website', { %{$create}, name => 'bad_name' } ],
    [ qr/load\sbalancer\sname\s\[bad-\].*hyphen/xsm,               'website', { %{$create}, name => 'bad-' } ],
    [ qr/target\sgroup\sname\s\[x+-tg\].*43\scharacters.*target_group_name/xsm, 'x' x 40, $create ],
    [ qr/target\sgroup\sname\s\[my_app-tg\]/xsm, 'my_app' ],
  );

  foreach my $case (@cases) {
    my ( $expected, @args ) = @{$case};
    like names_error(@args), $expected, $args[0];
  }
};

subtest 'no existing load balancer' => sub {
  # The name is only needed if no existing ALB is found.
  my $stack = Local::Stack->new( 'internal', { type => 'private' } );
  ok !eval { App::FargateStack::Builder::HTTPService::create_alb($stack); 1; }, 'stops';
  like $EVAL_ERROR, qr/begin\swith\s"internal-"/xsm, 'diagnostic';
  is $stack->{created}, 0, 'security group not created';

  $stack = Local::Stack->new( 'website', { type => 'private' } );
  ok !eval { App::FargateStack::Builder::HTTPService::create_alb($stack); 1; }, 'valid name';
  is $EVAL_ERROR, "created\n", 'security group created';
};

done_testing;

1;
