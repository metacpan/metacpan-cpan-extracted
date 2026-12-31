#!/usr/bin/env perl

use strict;
use warnings;

use App::FargateStack;
use Cwd qw(getcwd);
use English qw(-no_match_vars);
use File::Basename qw(dirname);
use File::Temp qw(tempdir);
use Test::More;
use YAML qw(Load LoadFile);

{
  package Local::Any;

  our $AUTOLOAD;

  sub new      { return bless {}, shift; }
  sub AUTOLOAD { return Local::Any->new; }
  sub DESTROY  { return; }
}

{
  package Local::Stack;

  use parent -norequire, qw(App::FargateStack);

  sub new {
    my ( $class, %options ) = @_;
    return bless {%options}, $class;
  }

  sub get_config          { return $_[0]->{config}; }
  sub set_config          { return $_[0]->{config} = $_[1]; }
  sub get_config_name     { return $_[0]->{config_name}; }
  sub set_config_name     { return; }
  sub get_update          { return 1; }
  sub get_dryrun          { return $_[0]->{dryrun}; }
  sub set_dryrun          { return; }
  sub get_version         { return; }
  sub get_history         { return; }
  sub get_region          { return 'us-east-1'; }
  sub get_global_options  { return {}; }
  sub get_logger          { return Local::Any->new; }
  sub log_warn            { my ( $self, @args ) = @_; push @{ $self->{warnings} }, sprintf shift @args, @args; return; }
  sub log_info            { return; }
  sub section_break       { return; }
  sub command             { return 'apply'; }
  sub commands            { return { apply => sub { return; } }; }
  sub fetch_ecs           { return Local::Any->new; }
  sub fetch_elbv2         { return Local::Any->new; }
  sub show_config         { return; }
  sub _init_config        { return $_[0]->{config}; }
  sub _init_defaults      { return; }
  sub _init_account       { return; }
  sub _init_ec2           { return bless { subnets => {} }, 'Local::EC2'; }
  sub _init_tasks         { return; }
  sub _init_route53       { return; }
}

{
  package Local::EC2;
  sub get_vpc_id  { return 'vpc-test'; }
  sub get_subnets { return {}; }
}

########################################################################
sub write_file {
########################################################################
  my ( $file, $text ) = @_;

  open my $fh, '>', $file or die $OS_ERROR;
  print {$fh} $text;
  close $fh or die $OS_ERROR;

  return;
}

if ( ( $ARGV[0] // q{} ) eq '--interrupt' ) {
  my ( undef, $file, $fail ) = @ARGV;

  my $config = { app => { name => 'test' }, config_name => $file };
  Local::Stack->new( config => $config, config_name => $file )->init;
  $config->{efs}->{id} = "fs-$fail";

  no warnings qw(redefine once);
  *App::FargateStack::Builder::DumpFile = sub { die "disk full\n"; }
    if $fail;

  die "AWS failure\n";
}

subtest 'inline collections' => sub {
  my $dir  = tempdir( CLEANUP => 1 );
  my $file = "$dir/stack.yml";
  write_file( $file, <<'YAML' );
account: 012345678901
alb:
  waf:
    enabled: false
    managed_rules: [linux-app, admin]
bucket:
  name: test
  paths: [a, b]
tasks: {job: {image: hello}}
YAML

  my $stack  = Local::Stack->new( config_name => $file );
  my $config = App::FargateStack::_init_config($stack);

  is_deeply $config->{alb}->{waf}->{managed_rules}, [qw(linux-app admin)], 'inline list';
  is_deeply $config->{tasks}, { job => { image => 'hello' } }, 'inline mapping';
  is $config->{account}, '012345678901', 'leading zero retained';
  is $config->{alb}->{waf}->{enabled}, 'false', 'booleans are not converted';
  ok eval { $stack->create_rule_list( $config->{alb}->{waf} ); 1; }, 'inline WAF rules accepted'
    or diag $EVAL_ERROR;
  ok eval { $stack->add_bucket_policy; 1; }, 'inline bucket paths accepted'
    or diag $EVAL_ERROR;
};

subtest 'configuration in another directory' => sub {
  my $dir  = tempdir( CLEANUP => 1 );
  my $work = tempdir( CLEANUP => 1 );
  my $cwd  = getcwd;
  my $file = "$dir/stack.yml";
  write_file( $file, "old: 1\n" );

  chdir $work or die $OS_ERROR;
  my $stack = Local::Stack->new( config => { app => { name => 'test' } }, config_name => $file );
  my $temporary;
  my $ok;
  {
    no warnings qw(redefine once);
    my $dump = \&App::FargateStack::Builder::DumpFile;
    local *App::FargateStack::Builder::DumpFile = sub { $temporary = $_[0]; return $dump->(@_); };
    $ok = eval { $stack->update_config; 1; };
  }
  chdir $cwd or die $OS_ERROR;

  ok $ok, 'saved' or diag $EVAL_ERROR;
  is dirname($temporary), $dir, 'temporary file on the same filesystem as the configuration';
  is LoadFile($file)->{app}->{name}, 'test', 'configuration replaced';
  is_deeply LoadFile("$file.bak"), { old => 1 }, 'previous configuration backed up';
  is_deeply [ glob "$work/*" ], [], 'nothing written to the working directory';
  is scalar( () = glob "$dir/*" ), 2, 'no temporary file left behind';
};

subtest 'failed saves' => sub {
  my $dir  = tempdir( CLEANUP => 1 );
  my $file = "$dir/stack.yml";
  write_file( $file, "old: 1\n" );

  my $stack = Local::Stack->new( config => { app => { name => 'test' } }, config_name => $file );

  {
    no warnings qw(redefine once);
    local *App::FargateStack::Builder::DumpFile = sub { die "disk full\n"; };

    ok !eval { $stack->update_config; 1; }, 'write failure reported';
    like $EVAL_ERROR, qr/disk\sfull/xsm, 'cause retained';
  }

  is_deeply LoadFile($file), { old => 1 }, 'original untouched';
  is_deeply [ glob "$dir/*" ], [$file], 'temporary file removed';

  # A directory in place of the backup makes the first rename fail.
  mkdir "$file.bak" or die $OS_ERROR;
  ok !eval { $stack->update_config; 1; }, 'rename failure reported';
  like $EVAL_ERROR, qr/could\snot\sback\sup/xsm, 'rename diagnostic';
  is_deeply LoadFile($file), { old => 1 }, 'original still in place';

  my $saves = 0;
  no warnings qw(redefine once);
  local *Local::Stack::update_config = sub { ++$saves; die "save failed\n"; };
  ok !eval { $stack->_run_teardown( sub { die "teardown failed\n"; } ); 1; }, 'teardown failure propagated';
  is $EVAL_ERROR, "teardown failed\n", 'original exception not masked';
  like join( q{}, @{ $stack->{warnings} } ), qr/save\sfailed/xsm, 'save failure also reported';
  ok !eval { $stack->_run_teardown( sub { return; } ); 1; }, 'save failure alone is fatal';
  is $EVAL_ERROR, "save failed\n", 'save exception';
  is $saves, 2, 'progress saved in both cases';
};

subtest 'interrupted apply' => sub {
  my $dir  = tempdir( CLEANUP => 1 );
  my $file = "$dir/stack.yml";
  write_file( $file, "old: 1\n" );

  # The handler ignores exceptions raised inside an eval, as subtests are,
  # so run it in another process.
  foreach my $fail ( 0, 1 ) {
    my $log = "$dir/stderr";
    my $pid = fork // die $OS_ERROR;

    if ( !$pid ) {
      open STDERR, '>', $log or die $OS_ERROR;
      exec $EXECUTABLE_NAME, ( map { ( '-I', $_ ) } grep { !ref } @INC ), $PROGRAM_NAME, '--interrupt', $file, $fail
        or die $OS_ERROR;
    }

    waitpid $pid, 0;
    isnt $CHILD_ERROR, 0, 'child failed';

    open my $fh, '<', $log or die $OS_ERROR;
    my $error = do { local $INPUT_RECORD_SEPARATOR; <$fh> };
    close $fh;

    like $error, qr/AWS\sfailure/xsm, 'original error reported';
    is LoadFile($file)->{efs}->{id}, 'fs-0', 'provisioned identifier on disk';

    if ($fail) {
      like $error, qr/could\snot\ssave.*disk\sfull/xsm, 'failed save reported';
    }
    else {
      unlike $error, qr/could\snot\ssave/xsm, 'no save error';
    }
  }
};

done_testing;

1;
