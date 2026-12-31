#!/usr/bin/env perl

use strict;
use warnings;

use App::FargateStack::Builder::TaskDefinition;
use JSON;
use Test::More;

{
  package Local::Builder;

  use Role::Tiny::With;

  with 'App::FargateStack::Builder::TaskDefinition';

  sub get_config { return shift->{config}; }
  sub common_args {
    my ( $self, @keys ) = @_;

    my %args = ( config => $self->{config}, tasks => $self->{config}->{tasks} );

    return @args{@keys};
  }

  sub get_secrets        { return []; }
  sub set_secrets        { return; }
  sub add_secrets        { return []; }
  sub add_volumes        { return; }
  sub resolve_image_name { return $_[1]; }
  sub create_role_arn    { return $_[1]; }
  sub log_trace          { return; }

  # log_die logs the message, then dies without one
  sub get_logger { return bless {}, 'Local::Logger'; }
}

my @errors;

sub Local::Logger::error { push @errors, $_[1]; return; }

########################################################################
sub command_for {
########################################################################
  my ($command) = @_;

  my $builder = bless { config => { tasks => { nightly => { command => $command } } } }, 'Local::Builder';

  return $builder->task_command('nightly');
}

my %expected = (
  'no arguments'     => [ '/usr/local/bin/worker',              ['/usr/local/bin/worker'] ],
  'arguments'        => [ 'report.pl --days 7',                 [qw(report.pl --days 7)] ],
  'double quotes'    => [ 'report.pl --title "Daily Report"',   [ 'report.pl', '--title', 'Daily Report' ] ],
  'single quotes'    => [ q{report.pl 'a "b" c'},               [ 'report.pl', 'a "b" c' ] ],
  'empty argument'   => [ q{report.pl ""},                      [ 'report.pl', q{} ] ],
  'escaped space'    => [ 'report.pl a\ b',                     [ 'report.pl', 'a b' ] ],
  'several lines'    => [ "report.pl\n  --days 7\n",            [qw(report.pl --days 7)] ],
  'extra spaces'     => [ '  report.pl   -v ',                  [qw(report.pl -v)] ],
  'not a shell'      => [ 'a.pl | b.pl > $OUT',                 [ 'a.pl', q{|}, 'b.pl', q{>}, '$OUT' ] ],
  'list'             => [ [ 'report.pl', '--days', 7 ],         [qw(report.pl --days 7)] ],
  'list is not split' => [ [ '/bin/sh', '-c', 'a.pl | b.pl' ],  [ '/bin/sh', '-c', 'a.pl | b.pl' ] ],
  'list of one'      => [ ['a.pl --x "y'],                      ['a.pl --x "y'] ],
);

foreach my $name ( sort keys %expected ) {
  my ( $command, $args ) = @{ $expected{$name} };
  is_deeply( command_for($command), $args, $name );
}

is( scalar command_for(undef), undef, 'not set' );
is( scalar command_for(q{}),   undef, 'empty' );

is( encode_json( command_for( [ 'report.pl', 7 ] ) ), '["report.pl","7"]', 'numbers are sent as strings' );

my $list = [ 'report.pl', 7 ];
command_for($list);
is_deeply( $list, [ 'report.pl', 7 ], 'the configuration is not changed' );

my %invalid = (
  'quote not closed' => 'report.pl --title "Daily',
  'blank'            => q{  },
  'empty list'       => [],
  'list with a list' => [ 'a.pl', ['b'] ],
  'list with a null' => [ 'a.pl', undef ],
  'mapping'          => { run => 'a.pl' },
);

foreach my $name ( sort keys %invalid ) {
  @errors = ();

  my $ok = eval { command_for( $invalid{$name} ); 1 };
  ok( !$ok, $name );
  like( "@errors", qr/invalid\scommand\sfor\stask\s\[nightly\]/xsm, "$name: names the task" );
}

########################################################################
# The task definition that is sent to ECS
########################################################################
{
  my %definitions;

  no warnings qw(redefine once);
  local *Local::Builder::write_taskdef = sub { $definitions{ $_[1] } = $_[2]; return; };

  my %task = ( image => 'reports', family => 'reports', cpu => 256, memory => 512, log_group => '/ecs/reports' );

  my $config = {
    region => 'us-east-1',
    role   => { name => 'ecs' },
    task_role => { name => 'task' },
    log_group => { name => '/ecs/reports' },
    tasks  => {
      nightly => { %task, name => 'nightly', type => 'task', command => 'report.pl --days 7' },
      default => { %task, name => 'default', type => 'task' },
    },
  };

  my $builder = bless { config => $config }, 'Local::Builder';
  $builder->create_taskdef_files;

  is_deeply( $definitions{nightly}->{containerDefinitions}->[0]->{command}, [qw(report.pl --days 7)], 'task definition' );
  ok( !exists $definitions{default}->{containerDefinitions}->[0]->{command}, 'use the command in the image if there is none' );
  is( $config->{tasks}->{nightly}->{command}, 'report.pl --days 7', 'the command is saved as you wrote it' );
}

done_testing;

1;
