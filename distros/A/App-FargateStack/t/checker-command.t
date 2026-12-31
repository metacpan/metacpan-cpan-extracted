#!/usr/bin/env perl

use strict;
use warnings;

use English qw(-no_match_vars);
use File::Temp qw(tempdir);
use JSON::PP qw(decode_json);
use Test::More;

subtest 'main CLI and compatibility entry point' => sub {
  my $dir = tempdir( CLEANUP => 1 );
  local $ENV{HOME} = $dir;
  local $ENV{AWS_PROFILE} = 'environment';
  local $ENV{AWS_REGION} = 'us-west-2';

  my @inc = map { ( '-I', $_ ) } grep { !ref $_ } @INC;
  my $source = <<'PERL';
use App::FargateStack;
use JSON::PP qw(encode_json);
no warnings 'redefine';
local *App::FargateStack::Checker::check_fargate_env = sub {
  my ($self) = @_;
  print encode_json({
    profile => $self->get_profile,
    region => $self->get_region,
    dns => !!$self->get_dns ? 1 : 0,
    https => !!$self->get_https ? 1 : 0,
    secrets => !!$self->get_check_secrets ? 1 : 0,
    builder_secrets => $self->get_secrets,
    args => [$self->get_args],
  }), "\n";
  return 2;
};
my $legacy = shift @ARGV;
exit( $legacy ? App::FargateStack::Checker->main : App::FargateStack->main );
PERL

  foreach my $legacy ( 0, 1 ) {
    my @command = $legacy
      ? qw(--profile sandbox --no-dns --no-https --no-secrets FargateExampleRole)
      : qw(--profile sandbox --no-dns --no-https --no-check-secrets check-permissions FargateExampleRole);

    open my $fh, '-|', $EXECUTABLE_NAME, @inc, '-e', $source, '--', $legacy, @command
      or die $OS_ERROR;

    my @output = <$fh>;
    close $fh;
    is $CHILD_ERROR >> 8, 2, 'checker exit status propagated';
    my ($json) = grep { /^\{/xsm } @output;
    ok $json, 'checker invoked without stack configuration';
    if ($json) {
      my $result = decode_json($json);
      is_deeply $result, {
        profile => 'sandbox',
        region => 'us-west-2',
        dns => 0, https => 0, secrets => 0,
        builder_secrets => undef,
        args => ['FargateExampleRole'],
      }, 'shared options and separate builder secret data';
    }
  }
};

done_testing;

1;
