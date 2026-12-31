#!/usr/bin/env perl

use strict;
use warnings;

use App::FargateStack::Init;
use English qw(-no_match_vars);
use Test::More;

{

  package Local::Stack;

  use Role::Tiny::With;

  with 'App::FargateStack::Init';

  sub get_config      { return shift->{config}; }
  sub get_config_name { return shift->{config_name}; }
}

########################################################################
sub config_error {
########################################################################
  my (%options) = @_;

  eval { bless( {%options}, 'Local::Stack' )->_init_config; };

  return $EVAL_ERROR;
}

local $ENV{FARGATE_STACK_CONFIG} = q{};
delete $ENV{FARGATE_STACK_CONFIG};

my $not_found = "ERROR: configuration file [missing.yml] not found, empty or unreadable\n";

is config_error( config => 'missing.yml', config_name => 'missing.yml' ), $not_found, 'named with --config';

my $error = config_error( config_name => 'missing.yml' );
like $error,   qr/\A\Q$not_found\E.*last\sone\sused.*reset-history/xsm, 'from the history';
unlike $error, qr/line\s\d+/xsm,                                        'no line number';

$error = config_error();
like $error, qr/fargate-stack[.]yml.*--config.*create-stack/xsm, 'default name';

$ENV{FARGATE_STACK_CONFIG} = 'missing.yml';
like config_error(), qr/\A\Q$not_found\E.*FARGATE_STACK_CONFIG/xsm, 'from the environment';

done_testing;

1;
