#!/usr/bin/env perl

use strict;
use warnings;

use English qw(-no_match_vars);
use Test::Exit;
use Test::More;
use File::Temp qw(tempfile);
use YAML::Tiny qw(DumpFile);
use CLI::Simple;

{
  package Local::Help::App;

  use parent qw(CLI::Simple);
}

{
  package Local::Help::Create;

  use Role::Tiny;

  sub cmd_create {
    my ($self) = @_;

    return $self->get_name;
  }
}

########################################################################
sub capture_help {
########################################################################
  my (@args) = @_;

  local @ARGV = @args;

  my $output = q{};

  open my $stdout, '>', \$output
    or die $OS_ERROR;

  {
    local *STDOUT = $stdout;

    exits_ok {
      Local::Help::App->main;
    }
    'help exits';
  }

  close $stdout
    or die $OS_ERROR;

  return $output;
}

my ( $fh, $file ) = tempfile( UNLINK => 1 );
close $fh or die $OS_ERROR;

DumpFile(
  $file,
  {
    options => [
      'help|h',
      'profile=s',
      { spec => 'name|n=s', description => 'Resource name' },
    ],
    roles => {
      create => {
        role        => 'Local::Help::Create',
        description => 'Create a resource',
        options     => ['name'],
        required    => ['name'],
      },
      list => {
        role        => 'Local::Help::Unloaded',
        description => 'List resources',
      },
    },
    alias => { commands => { add => 'create' } },
  },
);

CLI::Simple->_load_manifest( 'Local::Help::App', $file );

########################################################################
subtest 'root help' => sub {
########################################################################
  my $output = capture_help('-h');

  like( $output, qr/Create\ a\ resource/xsm, 'create description displayed' );
  like( $output, qr/List\ resources/xsm, 'list description displayed' );
  like( $output, qr/--profile/xsm, 'global option displayed' );
  unlike( $output, qr/--name/xsm, 'scoped option omitted' );
  ok( !Local::Help::App->can('cmd_create'), 'role not composed' );

  return;
};

########################################################################
subtest 'command help' => sub {
########################################################################
  foreach my $args ( [qw(create -h)], [qw(-h add)], [qw(help create)] ) {
    my $output = capture_help( @{$args} );

    like( $output, qr/--profile/xsm, 'global option displayed' );
    like( $output, qr/--name/xsm, 'scoped option displayed' );
    like( $output, qr/Resource\ name.*required/xsm, 'description and requirement displayed' );
  }

  ok( !Local::Help::App->can('cmd_create'), 'role not composed' );

  return;
};

########################################################################
subtest 'scoped parsing' => sub {
########################################################################
  {
    local @ARGV = qw(--profile sandbox --name create create);

    is( Local::Help::App->main, 'create', 'option value is not mistaken for command' );
  }

  {
    local @ARGV = qw(add -n example);

    is( Local::Help::App->main, 'example', 'command and option aliases work' );
  }

  {
    local @ARGV = qw(list --name rejected);
    local $CLI::Simple::GETOPT_EXIT_ON_ERROR = 1;

    exits_ok {
      Local::Help::App->main;
    }
    'unrelated option rejected without loading the role';
  }

  return;
};

done_testing;

1;
