#!/usr/bin/env perl

use strict;
use warnings;

use English qw(-no_match_vars);
use File::Temp qw(tempdir);
use Test::More;

subtest 'deprecated command' => sub {
  my $dir = tempdir( CLEANUP => 1 );

  local $ENV{HOME} = $dir;
  local $ENV{AWS_REGION} = 'us-east-1';

  my @inc = map { ( '-I', $_ ) } grep { !ref $_ } @INC;
  my $source = <<'PERL';
use App::FargateStack;

no warnings qw(redefine once);

local *App::FargateStack::_init_config = sub { die 'unexpected configuration read'; };
local *App::FargateStack::fetch_option_defaults = sub { die 'unexpected history read'; };
local *App::FargateStack::_init_account = sub { die 'unexpected AWS initialization'; };
local *App::FargateStack::build = sub { die 'unexpected stack build'; };

open STDERR, '>&', STDOUT or die $!;

exit App::FargateStack->main;
PERL

  open my $fh, '-|', $EXECUTABLE_NAME, @inc, '-e', $source, '--', '--config', "$dir/missing.yml", 'update-policy'
    or die $OS_ERROR;

  my $output = join q{}, <$fh>;

  close $fh;

  is $CHILD_ERROR >> 8, 1, 'no policy update reported as successful';
  like $output, qr/update-policy\s+is\s+deprecated/xms, 'deprecation diagnostic';
  like $output, qr/--no-cache\s+--log-level\s+trace\s+plan/xms, 'plan guidance';
  like $output, qr/--no-cache\s+apply/xms, 'apply guidance';
  unlike $output, qr/unexpected/xms, 'no configuration, history, AWS initialization or build';
};

done_testing;

1;
