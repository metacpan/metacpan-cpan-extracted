#!/usr/bin/env perl

use strict;
use warnings;

use App::FargateStack::Builder::TaskDefinition;
use Cwd qw(getcwd);
use File::Temp qw(tempdir);
use JSON;
use Test::More;

{

  package Local::Builder;

  use Role::Tiny::With;

  with 'App::FargateStack::Builder::TaskDefinition';

  sub get_config         { return shift->{config}; }
  sub get_ecs            { return shift->{ecs}; }
  sub get_taskdef_status { return shift->{status}; }
  sub set_taskdef_status { return $_[0]->{status} = $_[1]; }
  sub display_diffs      { return; }
  sub log_info           { return; }
  sub log_trace          { return; }
  sub log_warn           { my ( $self, $format, @args ) = @_; push @{ $self->{warnings} }, sprintf $format, @args; return; }

  package Local::ECS;

  # what AWS has registered
  sub describe_task_definition { return shift->{registered}; }
}

my $dir = tempdir( CLEANUP => 1 );
my $cwd = getcwd;
chdir $dir or die "could not change to $dir\n";

########################################################################
sub definition {
########################################################################
  my (%container) = @_;

  return {
    family               => 'nightly',
    cpu                  => '256',
    memory               => '512',
    containerDefinitions => [ { name => 'nightly', image => 'reports:latest', environment => [], %container } ],
  };
}

########################################################################
sub is_changed {
########################################################################
  my ( $registered, $taskdef ) = @_;

  my $builder = bless {
    config   => { tasks => { nightly => {} } },
    ecs      => bless( { registered => $registered }, 'Local::ECS' ),
    warnings => [],
    },
    'Local::Builder';

  $builder->write_taskdef( 'nightly', $taskdef );

  return ( $builder->taskdef_has_changed('nightly') ? 1 : 0, "@{ $builder->{warnings} }" );
}

my $file       = 'taskdef-nightly.json';
my $registered = { %{ definition() }, taskDefinitionArn => 'arn:aws:ecs:us-east-1:1:task-definition/nightly:1' };

foreach my $state ( 'no local file', 'local file' ) {
  my $prepare = sub { $state eq 'no local file' ? unlink $file : 1 };

  $prepare->();
  my ( $changed, $warnings ) = is_changed( $registered, definition() );
  is( $changed,  0,   "$state: same definition" );
  is( $warnings, q{}, "$state: no warning" );
  ok( -s $file, "$state: file is written" );

  $prepare->();
  ( $changed, $warnings ) = is_changed( $registered, definition( image => 'reports:v2' ) );
  is( $changed, 1, "$state: image changed" );
  like( $warnings, qr/image\schanged/xsm, "$state: says what changed" );

  $prepare->();
  ($changed) = is_changed( undef, definition() );
  is( $changed, 1, "$state: nothing is registered" );
}

# the file is what gets registered, so it has to be the new definition
is_changed( $registered, definition( image => 'reports:v3' ) );
open my $fh, '<', $file or die "could not open $file\n";
my $saved = decode_json( do { local $/ = undef; <$fh> } );
close $fh;
is( $saved->{containerDefinitions}->[0]->{image}, 'reports:v3', 'file has the new definition' );

chdir $cwd or die "could not change to $cwd\n";

done_testing;

1;
