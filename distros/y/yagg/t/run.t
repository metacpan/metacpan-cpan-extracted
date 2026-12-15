#!/usr/bin/perl

use strict;
use warnings;

use Test::More;
use lib 't';
use Test::Utils;
use File::Spec::Functions qw( :ALL );

my %tests = (
  "yagg -r 2 -o '$TEMPDIR/output dir%' t/grammars/infinite_loop.yg" => ['infinite_loop', 'none'],
  "yagg -r 3 -o '$TEMPDIR/output dir%' t/grammars/left_recursion.yg" => ['left_recursion', 'none'],
  "yagg -r 3 -n 2 -S 1 -o '$TEMPDIR/output dir%' t/grammars/left_recursion.yg" => ['left_recursion_limited', 'none'],
  "yagg -r 2 -o '$TEMPDIR/output dir%' t/grammars/error_rule.yg" => ['error_rule', 'none'],
  "yagg -r 1 -o '$TEMPDIR/output dir%' t/grammars/empty_action.yg" => ['empty_action', 'none'],
  "yagg -r 3 -o '$TEMPDIR/output dir%' t/grammars/equivalence_reset.yg t/grammars/equivalence_reset.lg" =>
    ['equivalence_reset', 'none'],
  "yagg -r 3 -o '$TEMPDIR/output dir%' t/grammars/skip_after_success.yg t/grammars/skip_after_success.lg" =>
    ['skip_after_success', 'none'],
  "yagg -r 3 -o '$TEMPDIR/output dir%' t/grammars/skipped_unaction.yg" => ['skipped_unaction', 'none'],
  "yagg -r 4 -o '$TEMPDIR/output dir%' t/grammars/skip_releases_claims.yg t/grammars/skip_releases_claims.lg" =>
    ['skip_releases_claims', 'none'],
  "yagg -r 3 -o '$TEMPDIR/output dir%' t/grammars/side_effects.yg" => ['side_effects', 'none'],
  "yagg -r 3 -n 2 -S 1 -o '$TEMPDIR/output dir%' t/grammars/side_effects.yg" => ['side_effects_limited', 'none'],
  "yagg -r 3 -o '$TEMPDIR/output dir%' t/grammars/cached_reset.yg" => ['cached_reset', 'none'],
  "yagg -r 2 -o '$TEMPDIR/output dir%' t/grammars/cached_value.yg" => ['cached_value', 'none'],
  "yagg -r 3 -o '$TEMPDIR/output dir%' t/grammars/default_action.yg" => ['default_action', 'none'],
  "yagg -r 8 -o '$TEMPDIR/output dir%' t/grammars/class_terminal.yg t/grammars/class_terminal.lg" =>
    ['class_terminal', 'none'],
  "yagg -r 1 -o '$TEMPDIR/output dir%' t/grammars/ranges.yg t/grammars/ranges.lg" => ['ranges', 'none'],
  "yagg -r 3 -o '$TEMPDIR/output dir%' t/grammars/unquoted_words.yg t/grammars/unquoted_words.lg" =>
    ['unquoted_words', 'none'],
  "yagg -r 6 -o '$TEMPDIR/output dir%' t/grammars/bare_values.yg t/grammars/bare_values.lg" => ['bare_values', 'none'],
  "yagg -r 3 -o '$TEMPDIR/output dir%' t/grammars/grammar_values.yg" => ['grammar_values', 'none'],
  "yagg -r 3 -o '$TEMPDIR/output dir%' t/grammars/std_names.yg" => ['std_names', 'none'],
  "yagg -r 2 -o '$TEMPDIR/output dir%' t/grammars/cpp_names.yg t/grammars/cpp_names.lg" => ['cpp_names', 'none'],
  "yagg -r 2 -o '$TEMPDIR/output dir%' t/grammars/case_names.yg t/grammars/case_names.lg" => ['case_names', 'none'],
  "yagg -r 5 -o '$TEMPDIR/output dir%' t/grammars/precedence_alias.yg t/grammars/precedence_alias.lg" =>
    ['precedence_alias', 'none'],
  "yagg -r 3 -o '$TEMPDIR/output dir%' t/grammars/precedence_token_value.yg t/grammars/precedence_token_value.lg" =>
    ['precedence_token_value', 'none'],
  "yagg -r 3 -o '$TEMPDIR/output dir%' t/grammars/trigraphs.yg t/grammars/trigraphs.lg" => ['trigraphs', 'none'],
  "yagg -r 3 -o '$TEMPDIR/output dir%' t/grammars/bison_syntax.yg t/grammars/bison_syntax.lg" => ['bison_syntax', 'none'],
  "yagg -r 3 -o '$TEMPDIR/output dir%' t/grammars/bison3.yg t/grammars/bison3.lg" => ['bison3', 'none'],
  "yagg -r 3 -o '$TEMPDIR/output dir%' t/grammars/multiple_starts.yg" => ['multiple_starts', 'multiple_starts_stderr'],
  "yagg -r 5 -o '$TEMPDIR/output dir%' t/grammars/nullable.yg t/grammars/nullable.lg" => ['nullable', 'none'],
  "yagg -c -r 5 -o '$TEMPDIR/output dir%' t/grammars/nullable.yg t/grammars/nullable.lg" => ['nullable', 'none'],
  # A yacc grammar: no %union, YYSTYPE double, a %prec-only token, main()
  "yagg -r 4 -o '$TEMPDIR/output dir%' t/grammars/yacc_calc.yg t/grammars/yacc_calc.lg" => ['yacc_calc', 'none'],
  "yagg -r 2 -o '$TEMPDIR/output dir%' t/grammars/yystype_int.yg" => ['yystype_int', 'none'],
  "yagg -r 5 -o '$TEMPDIR/output dir%' t/grammars/mid_rule_values.yg" => ['mid_rule_values', 'none'],
  "yagg -c -r 5 -o '$TEMPDIR/output dir%' t/grammars/mid_rule_values.yg" => ['mid_rule_values', 'none'],
  "yagg -r 2 -o '$TEMPDIR/output dir%' t/grammars/yyerror_macro.yg" => ['yyerror_macro', 'none'],
  "yagg -r 3 -o '$TEMPDIR/output dir%' t/grammars/yyabort_macro.yg" => ['yyabort_macro', 'none'],
  "yagg -r 3 -o '$TEMPDIR/output dir%' t/grammars/pure.yg" => ['pure', 'none'],
  # -F ignores YAGG_PURE and YAGG_UNDO blocks, so the result must not change when they are correct, and must change to
  # the right one when YAGG_PURE is wrong.
  "yagg -F -r 3 -o '$TEMPDIR/output dir%' t/grammars/pure.yg" => ['side_effects', 'none'],
  "yagg -F -r 3 -o '$TEMPDIR/output dir%' t/grammars/skipped_unaction.yg" => ['skipped_unaction', 'none'],
);

my %expected_errors = ();

plan tests => scalar(keys %tests) * 2;

diag "Generating, compiling, and running test generators. Please be patient...";

my %skip = SetSkip(\%tests);

foreach my $test (sort keys %tests)
{
  print "Running test:\n  $test\n";

SKIP:
  {
    skip("$skip{$test}", 2) if exists $skip{$test};

    # Every test reuses the same output directory, so that make compiles the generator's library, which is the same for
    # every grammar, only once. This also tests that yagg replaces an earlier grammar's code.
    TestIt($test, $tests{$test}, $expected_errors{$test});
  }
}

#-----------------------------------------------------------------------------------------------------------------------

sub TestIt
{
  my $test = shift;
  my ($stdout_file, $stderr_file) = @{shift @_};
  my $error_expected = shift;

  my $testname = [splitdir($0)]->[-1];
  $testname =~ s#\.t##;

  my $yagg = Yagg_Command() . ' ' . Make_Option();
  $test =~ s#\byagg\s#$yagg #g;

  my $test_stdout = catfile($TEMPDIR, "${testname}_$stdout_file.stdout");
  my $test_stderr = catfile($TEMPDIR, "${testname}_$stderr_file.stderr");

  system "$test 1>$test_stdout 2>$test_stderr";

  if (!$? && defined $error_expected)
  {
    ok(0, "Did not encounter an error executing the test when one was expected.\n\n");

  SKIP: skip("Error running previous test", 1);

    return;
  }

  if ($? && !defined $error_expected)
  {
    my $stdout = read_text($test_stdout);
    my $stderr = read_text($test_stderr);

    ok(0, "Encountered an error executing the test when one was not expected.\nSTDOUT:\n$stdout\nSTDERR:\n$stderr\n");

  SKIP: skip("Error running previous test", 1);

    return;
  }

  my $real_stdout = catfile('t', 'results', $stdout_file);
  my $real_stderr = catfile('t', 'results', $stderr_file);

  Do_Diff($test_stdout, $real_stdout, quotemeta("$TEMPDIR/output dir%"));
  Do_Diff($test_stderr, $real_stderr, ".*ranlib.*has no symbols\n");
}

#-----------------------------------------------------------------------------------------------------------------------

sub SetSkip
{
  my %tests = %{shift @_};

  my %skip;

  return %skip;
}

#-----------------------------------------------------------------------------------------------------------------------

