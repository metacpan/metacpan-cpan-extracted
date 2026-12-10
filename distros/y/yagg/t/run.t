#!/usr/bin/perl

use strict;
use warnings;

use Test::More;
use lib 't';
use Test::Utils;
use File::Spec::Functions qw( :ALL );
use File::Path qw( rmtree );

my %tests = (
  "yagg -r 2 -o $TEMPDIR/output t/grammars/infinite_loop.yg" =>
    ['infinite_loop','none'],
  "yagg -r 3 -o $TEMPDIR/output t/grammars/left_recursion.yg" =>
    ['left_recursion','none'],
  "yagg -r 3 -n 2 -o $TEMPDIR/output t/grammars/left_recursion.yg" =>
    ['left_recursion_limited','none'],
  "yagg -r 2 -o $TEMPDIR/output t/grammars/error_rule.yg" =>
    ['error_rule','none'],
  "yagg -r 1 -o $TEMPDIR/output t/grammars/empty_action.yg" =>
    ['empty_action','none'],
  "yagg -r 3 -o $TEMPDIR/output t/grammars/equivalence_reset.yg t/grammars/equivalence_reset.lg" =>
    ['equivalence_reset','none'],
  "yagg -r 3 -o $TEMPDIR/output t/grammars/skip_after_success.yg t/grammars/skip_after_success.lg" =>
    ['skip_after_success','none'],
  "yagg -r 3 -o $TEMPDIR/output t/grammars/skipped_unaction.yg" =>
    ['skipped_unaction','none'],
  "yagg -r 3 -o $TEMPDIR/output t/grammars/side_effects.yg" =>
    ['side_effects','none'],
  "yagg -r 3 -n 2 -o $TEMPDIR/output t/grammars/side_effects.yg" =>
    ['side_effects_limited','none'],
  "yagg -r 3 -o $TEMPDIR/output t/grammars/cached_reset.yg" =>
    ['cached_reset','none'],
  "yagg -r 2 -o $TEMPDIR/output t/grammars/cached_value.yg" =>
    ['cached_value','none'],
  "yagg -r 3 -o $TEMPDIR/output t/grammars/pure.yg" =>
    ['pure','none'],
  # -F ignores %pure and unaction blocks, so the result must not change when
  # they are correct, and must change to the right one when %pure is wrong.
  "yagg -F -r 3 -o $TEMPDIR/output t/grammars/pure.yg" =>
    ['side_effects','none'],
  "yagg -F -r 3 -o $TEMPDIR/output t/grammars/skipped_unaction.yg" =>
    ['skipped_unaction','none'],
);

my %expected_errors = (
);

plan tests => scalar (keys %tests) * 2;

diag "Generating, compiling, and running test generators. Please be patient...";

my %skip = SetSkip(\%tests);

foreach my $test (sort keys %tests) 
{
  print "Running test:\n  $test\n";

  SKIP:
  {
    skip("$skip{$test}",2) if exists $skip{$test};

    # Start each test with an empty output directory. Otherwise make can
    # keep objects built for the previous grammar when they share a
    # timestamp second with the newly copied sources.
    rmtree(catdir($TEMPDIR,'output'));

    TestIt($test, $tests{$test}, $expected_errors{$test});
  }
}

# ---------------------------------------------------------------------------

sub TestIt
{
  my $test = shift;
  my ($stdout_file,$stderr_file) = @{ shift @_ };
  my $error_expected = shift;

  my $testname = [splitdir($0)]->[-1];
  $testname =~ s#\.t##;

  my $yagg = Yagg_Command();
  $test =~ s#\byagg\s#$yagg #g;

  my $test_stdout = catfile($TEMPDIR,"${testname}_$stdout_file.stdout");
  my $test_stderr = catfile($TEMPDIR,"${testname}_$stderr_file.stderr");

  system "$test 1>$test_stdout 2>$test_stderr";

  if (!$? && defined $error_expected)
  {
    ok(0,"Did not encounter an error executing the test when one was expected.\n\n");

    SKIP: skip("Error running previous test",1);

    return;
  }

  if ($? && !defined $error_expected)
  {
    my $stdout = read_text($test_stdout);
    my $stderr = read_text($test_stderr);

    ok(0, "Encountered an error executing the test when one was not expected.\n" .
      "STDOUT:\n$stdout\nSTDERR:\n$stderr\n");

    SKIP: skip("Error running previous test",1);

    return;
  }

  my $real_stdout = catfile('t','results',$stdout_file);
  my $real_stderr = catfile('t','results',$stderr_file);

  Do_Diff($test_stdout,$real_stdout,quotemeta($TEMPDIR));
  Do_Diff($test_stderr,$real_stderr,".*ranlib.*has no symbols\n");
}

# ---------------------------------------------------------------------------

sub SetSkip
{
  my %tests = %{ shift @_ };

  my %skip;

  return %skip;
}

# ---------------------------------------------------------------------------

