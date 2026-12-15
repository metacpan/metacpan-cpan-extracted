#!/usr/bin/perl

use strict;
use warnings;

use lib 't';
use Test::Utils;
use Test::More;
use yagg::Config;
use File::Spec::Functions qw( :ALL );
use Cwd qw( getcwd );

plan tests => 4;

# Like yagg, keep the variables of a make running these tests (such as LD=cc from "make disttest") out of the C++ build
delete @ENV{qw( MAKEFLAGS MFLAGS MAKELEVEL MAKEOVERRIDES )};

# Generate the sample code in a temporary directory, then build it there
my $build_dir = catdir($TEMPDIR, 'logical_expressions_simple');

{
  my $test =
      Yagg_Command()
    . " -f -o $build_dir "
    . 'examples/logical_expressions_simple/logical_expression.yg '
    . 'examples/logical_expressions_simple/logical_expression.lg';

  my $stdout_file = catfile($TEMPDIR, 'compile_generate.stdout');
  my $stderr_file = catfile($TEMPDIR, 'compile_generate.stderr');

  system "$test 1>$stdout_file 2>$stderr_file";

  if ($?)
  {
    my $stdout = read_text($stdout_file);
    my $stderr = read_text($stderr_file);

    ok(0, "Encountered an error generating the sample code.\nSTDOUT:\n$stdout\nSTDERR:\n$stderr\n");
  SKIP: { skip("Generating the sample code failed", 3) }
    exit;
  }

  ok(1, "Generating the sample code");
}

my $original_dir = getcwd();
chdir $build_dir or die "Can't chdir to $build_dir: $!";
END { chdir $original_dir if defined $original_dir }

diag "Running \"make\" on some C++ code. Please be patient...";

my $testname = [splitdir($0)]->[-1];
$testname =~ s#\.t##;

my $test_stdout = catfile($TEMPDIR, "${testname}.stdout");
my $test_stderr = catfile($TEMPDIR, "${testname}.stderr");

#-----------------------------------------------------------------------------------------------------------------------

{
  system "$yagg::Config{'programs'}{'make'} clean 1>$test_stdout 2>$test_stderr";

  if ($?)
  {
    my $stdout = read_text($test_stdout);
    my $stderr = read_text($test_stderr);

    ok(0, "Encountered an error cleaning up.\nSTDOUT:\n$stdout\nSTDERR:\n$stderr\n");
  }
  else
  {
    ok(1, "Running make clean (first time)");
  }
}

#-----------------------------------------------------------------------------------------------------------------------

SKIP:
{
  skip("Make failed earlier", 1) if $?;

  system "$yagg::Config{'programs'}{'make'} -j" . Make_Jobs() . " 1>$test_stdout 2>$test_stderr";

  if ($?)
  {
    my $stdout = read_text($test_stdout);
    my $stderr = read_text($test_stderr);

    ok(0, "Encountered an error building the sample code.\nSTDOUT:\n$stdout\nSTDERR:\n$stderr\n");
  }
  elsif (!-e 'progs/generate')
  {
    my $stdout = read_text($test_stdout);
    my $stderr = read_text($test_stderr);

    ok(0, "Build succeeded, but there is no \"progs/generate\".\nSTDOUT:\n$stdout\nSTDERR:\n$stderr\n");
  }
  else
  {
    ok(1, "Running make");
  }
}

#-----------------------------------------------------------------------------------------------------------------------

SKIP:
{
  skip("Make failed earlier", 1) if $?;

  system "$yagg::Config{'programs'}{'make'} clean 1>$test_stdout 2>$test_stderr";

  if ($?)
  {
    my $stdout = read_text($test_stdout);
    my $stderr = read_text($test_stderr);

    ok(0, "Encountered an error cleaning up.\nSTDOUT:\n$stdout\nSTDERR:\n$stderr\n");
  }
  else
  {
    ok(1, "Running make clean");
  }
}
