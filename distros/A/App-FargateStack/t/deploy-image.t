#!/usr/bin/env perl

use strict;
use warnings;

use App::ECR;
use App::FargateStack;
use English qw(-no_match_vars);
use File::Temp qw(tempdir);
use IPC::Open3 qw(open3);
use MIME::Base64 qw(encode_base64);
use Symbol qw(gensym);
use Test::More;

{
  package Local::Image;

  use parent qw(App::FargateStack);

  sub new {
    my ( $class, %options ) = @_;

    return bless { args => ['team/web:v2'], region => 'us-east-1', %options }, $class;
  }

  sub get_args            { return @{ shift->{args} }; }
  sub get_region          { return shift->{region}; }
  sub get_dryrun          { return shift->{dryrun}; }
  sub fetch_sts           { return shift; }
  sub get_caller_identity { return '123456789012'; }
  sub check_result        { return 1; }
  sub fetch_ecr           { return shift->{ecr}; }
  sub log_info            { return; }

  sub _docker {
    my ( $self, $input, @args ) = @_;

    push @{ $self->{docker} }, [ $input, @args ];

    die 'simulated docker failure' if ( $self->{docker_failure} // q{} ) eq $args[0];

    return;
  }
}

########################################################################
sub invoke {
########################################################################
  my ($image) = @_;

  my ( $status, $error, $output );
  {
    local *STDOUT;
    open STDOUT, '>', \$output or die $OS_ERROR;
    $status = eval { return $image->cmd_deploy_image; };
    $error = $EVAL_ERROR;
  }

  return ( $status, $error, $output // q{} );
}

local $ENV{AFS_CONTAINER} = 0;
local $ENV{AFS_DOCKER} = 0;

my $registry = '123456789012.dkr.ecr.us-east-1.amazonaws.com';
my $repo = { registryId => '123456789012', repositoryName => 'team/web', repositoryUri => "$registry/team/web" };
my $digest = 'sha256:' . ( 'a' x 64 );
my $password = 'test:password';
my $auth = [ { proxyEndpoint => "https://$registry", authorizationToken => encode_base64( "AWS:$password", q{} ) } ];
my ( @calls, @clients, $repo_error, $auth_response, $image_digest );

{
  no warnings qw(redefine once);

  local *Amazon::Credentials::new = sub { return bless {}, shift; };
  local *Amazon::API::ECR::new = sub {
    my ( $class, %options ) = @_;

    push @clients, \%options;

    return bless {}, $class;
  };
  local *Amazon::API::ECR::DescribeRepositories = sub {
    my ( $self, $params ) = @_;

    push @calls, [ DescribeRepositories => $params ];
    die $repo_error if $repo_error;

    return { repositories => [$repo] };
  };
  local *Amazon::API::ECR::CreateRepository = sub {
    my ( $self, $params ) = @_;

    push @calls, [ CreateRepository => $params ];

    return { repository => $repo };
  };
  local *Amazon::API::ECR::GetAuthorizationToken = sub {
    push @calls, ['GetAuthorizationToken'];

    return { authorizationData => $auth_response };
  };
  local *Amazon::API::ECR::DescribeImages = sub {
    my ( $self, $params ) = @_;

    push @calls, [ DescribeImages => $params ];

    return { imageDetails => [ { imageDigest => $image_digest } ] };
  };

  my $ecr = App::ECR->new( profile => 'sandbox', region => 'us-east-1', log_level => 'trace' );
  $auth_response = $auth;
  $image_digest = $digest;

  subtest 'existing repository and tagged image' => sub {
    my $image = Local::Image->new( ecr => $ecr );
    my ( $status, $error, $output ) = invoke($image);

    is $error, q{}, 'no error';
    is $status, 0, 'success';
    is $output, "$digest\n", 'only digest on stdout';
    is_deeply \@calls, [
      [ DescribeRepositories => { repositoryNames => ['team/web'] } ],
      ['GetAuthorizationToken'],
      [ DescribeImages => { repositoryName => 'team/web', imageIds => [ { imageTag => 'v2' } ] } ],
    ], 'native calls scoped to exact repository and tag';
    is_deeply $image->{docker}, [
      [ undef, 'image', 'inspect', '--format', '{{.Id}}', 'team/web:v2' ],
      [ "$password\n", 'login', '--username', 'AWS', '--password-stdin', $registry ],
      [ undef, 'tag', 'team/web:v2', "$registry/team/web:v2" ],
      [ undef, 'push', "$registry/team/web:v2" ],
    ], 'Docker receives separate arguments and password only on stdin';
    ok +( grep { $_->{log_level} eq 'error' } @clients ), 'authorization API uses restricted logging';
    is $ecr->get_log_level, 'trace', 'requested logging restored';
    is $clients[-1]->{use_paginator}, 0, 'tag-specific request disables pagination';
  };

  subtest 'missing and inaccessible repositories' => sub {
    @calls = ();
    $repo_error = 'RepositoryNotFoundException';
    my ( $status, $error, $output ) = invoke( Local::Image->new( ecr => $ecr, args => ['team/web'] ) );

    is $status, 0, 'missing repository created';
    is_deeply $calls[1], [ CreateRepository => { repositoryName => 'team/web' } ], 'create exact repository';
    is_deeply $calls[-1]->[1]->{imageIds}, [ { imageTag => 'latest' } ], 'default tag';

    @calls = ();
    $repo_error = 'AccessDeniedException';
    ( $status, $error, $output ) = invoke( Local::Image->new( ecr => $ecr ) );

    like $error, qr/AccessDeniedException/xsm, 'other errors propagate';
    is $output, q{}, 'no digest on failure';
    is scalar @calls, 1, 'no creation or login on access denied';
    $repo_error = undef;
  };

  subtest 'invalid input, token, Docker failure and digest' => sub {
    foreach my $name ( 'https://example.com:latest', 'registry.example/team/web:v2', '--help', 'x@sha256:aaa', 'team/web:' ) {
      @calls = ();
      my ( undef, $error, $output ) = invoke( Local::Image->new( ecr => $ecr, args => [$name] ) );

      like $error, qr/local\simage\sname/xsm, 'invalid image rejected';
      is $output, q{}, 'no digest';
      is scalar @calls, 0, 'no ECR call';
    }

    @calls = ();
    $auth_response = [ { proxyEndpoint => 'https://wrong.example', authorizationToken => 'invalid' } ];
    my $image = Local::Image->new( ecr => $ecr );
    my ( undef, $error, $output ) = invoke($image);
    like $error, qr/no\sauthorization\sdata/xsm, 'reject token for another registry';
    is scalar @{ $image->{docker} }, 1, 'no Docker login';
    is $ecr->get_last_result, q{}, 'authorization data not retained';
    $auth_response = $auth;

    foreach my $command (qw(image login tag push)) {
      @calls = ();
      ( undef, $error, $output ) = invoke( Local::Image->new( ecr => $ecr, docker_failure => $command ) );
      like $error, qr/simulated\sdocker\sfailure/xsm, "$command failure propagates";
      is $output, q{}, 'no digest';
      ok !( grep { $_->[0] eq 'DescribeImages' } @calls ), 'no digest lookup';
    }

    $image_digest = 'invalid';
    ( undef, $error, $output ) = invoke( Local::Image->new( ecr => $ecr ) );
    like $error, qr/invalid\spublished\simage\sdigest/xsm, 'invalid digest rejected';
    is $output, q{}, 'no invalid digest printed';
    $image_digest = $digest;
  };

  subtest 'container Docker opt-in' => sub {
    local $ENV{AFS_CONTAINER} = 1;
    local $ENV{AFS_DOCKER} = 0;
    @calls = ();
    my $image = Local::Image->new( ecr => $ecr );

    {
      local *Local::Image::fetch_sts = sub { die 'unexpected STS call' };
      my ( undef, $error, $output ) = invoke($image);

      like $error, qr/AFS_DOCKER=1/xsm, 'explicit authorization required';
      is $output, q{}, 'no digest';
      is scalar @calls, 0, 'no ECR calls';
      ok !exists $image->{docker}, 'no Docker calls';
    }

    local $ENV{AFS_DOCKER} = 1;
    my ( $status, $error, $output ) = invoke($image);

    is $error, q{}, 'opt-in permits publication';
    is $status, 0, 'success';
    is $output, "$digest\n", 'digest returned';
  };

  subtest 'dry run' => sub {
    local $ENV{AFS_CONTAINER} = 1;
    local $ENV{AFS_DOCKER} = 0;
    @calls = ();
    my $image = Local::Image->new( ecr => $ecr, dryrun => 1 );
    my ( $status, $error, $output ) = invoke($image);

    is $status, 0, 'dry run succeeds';
    is $error, q{}, 'no error';
    is $output, q{}, 'no digest';
    is scalar @calls, 0, 'no ECR calls';
    ok !exists $image->{docker}, 'no Docker calls';
  };
}

subtest 'Docker subprocess' => sub {
  my $dir = tempdir( CLEANUP => 1 );
  my $path = "$dir/docker";

  open my $fh, '>', $path or die $OS_ERROR;
  print {$fh} <<'DOCKER';
#!/bin/sh
read password
[ "$password" = 'test:password' ] || exit 3
printf 'docker output\n'
printf 'docker diagnostic\n' >&2
exit "$DOCKER_EXIT"
DOCKER
  close $fh or die $OS_ERROR;
  chmod oct '0700', $path or die $OS_ERROR;
  local $ENV{PATH} = "$dir:$ENV{PATH}";

  foreach my $exit ( 0, 7 ) {
    local $ENV{DOCKER_EXIT} = $exit;
    my $stderr = gensym;
    my @inc = map { ( '-I', $_ ) } grep { !ref $_ } @INC;
    my $pid = open3( my $stdin, my $stdout, $stderr, $EXECUTABLE_NAME, @inc, '-MApp::FargateStack::Image', '-e',
      'App::FargateStack::Image->_docker("test:password\n", "login"); print "digest\n";' );

    close $stdin or die $OS_ERROR;
    my $out = do { local $INPUT_RECORD_SEPARATOR; <$stdout>; };
    my $err = do { local $INPUT_RECORD_SEPARATOR; <$stderr>; };
    waitpid $pid, 0;
    my $status = $CHILD_ERROR;

    is $out // q{}, $exit ? q{} : "digest\n", 'Docker stdout kept out of command stdout';
    like $err, qr/docker\soutput.*docker\sdiagnostic/xsm, 'Docker output redirected to stderr';
    unlike $err, qr/test:password/xsm, 'password not logged';
    is !!$status, !!$exit, 'nonzero Docker status propagated';
  }
};

{
  package Local::ImageInit;

  use parent qw(App::FargateStack);

  sub new { return bless {}, shift; }
  sub get_version { return; }
  sub get_dryrun { return 0; }
  sub set_dryrun { return; }
  sub command { return 'deploy-image'; }
  sub get_config { return; }
  sub get_history { return 1; }
  sub commands { return { 'deploy-image' => [ undef, 'info', { skip_init => 1, skip_config => 1, skip_history => 1 } ] }; }
  sub fetch_option_defaults { die 'unexpected stack history'; }
  sub _init_config { die 'unexpected stack config'; }
  sub _init_ec2 { die 'unexpected VPC discovery'; }
  sub set_config { $_[0]->{config} = $_[1]; return; }
  sub get_region { return shift->{region}; }
  sub set_region { $_[0]->{region} = $_[1]; return; }
  sub _init_defaults { $_[0]->{defaults} = 1; return; }
}

subtest 'configuration-independent command' => sub {
  no warnings qw(redefine once);

  my $commands;
  local *App::FargateStack::new = sub {
    my ( $class, %args ) = @_;

    $commands = $args{commands};

    return bless {}, 'Local::Dispatch';
  };
  local *Local::Dispatch::run = sub { return 0; };

  is( App::FargateStack->main, 0, 'dispatcher configured' );
  is_deeply $commands->{'deploy-image'}->[2], { dryrun => 1, skip_init => 1, skip_config => 1, skip_history => 1 }, 'no stack initialization, config or history';
  is $commands->{'deploy-image'}->[0], App::FargateStack->can('cmd_deploy_image'), 'command dispatched to image role';

  local $ENV{AWS_REGION} = 'us-west-2';
  my $init = Local::ImageInit->new;
  $init->init;
  is_deeply $init->{config}, {}, 'no stack configuration loaded';
  is $init->get_region, 'us-west-2', 'AWS_REGION honored';
  ok $init->{defaults}, 'shared defaults initialized';

  $init->set_region('us-east-2');
  $init->init;
  is $init->get_region, 'us-east-2', 'explicit region wins';
};

done_testing;

1;
