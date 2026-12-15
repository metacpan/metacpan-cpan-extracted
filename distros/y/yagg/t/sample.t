#!/usr/bin/perl

# generate -n samples the strings of a length uniformly at random, by counting derivations and checking the actions on
# the ones it picks (see generator/sampler/sampler.h). It tries each derivation once, so asking for more strings than
# there are must print every string the full search prints, no more and no fewer, whatever order they come in. The
# grammars here have actions that reject strings, values passed up through $$, cached nonterminals, empty productions
# and equivalence terminals, whose values depend on the values before them.

use strict;
use warnings;

use Test::More;
use lib 't';
use Test::Utils;
use File::Spec::Functions qw( :ALL );

# yagg needs rsync only for a remote output directory
local $ENV{'YAGG_RSYNC'} = '';

my @tests = (
  ['examples/hexadecimal/hexadecimal.yg examples/hexadecimal/hexadecimal.lg', [2, 3]],
  # Its action rejects 57 of the 64 strings of length 6
  ['examples/ab/ab_check_constrained.yg', [6]], ['t/grammars/yacc_calc.yg t/grammars/yacc_calc.lg', [4, 6]],
  ['t/grammars/side_effects.yg', [2, 3]], ['t/grammars/mid_rule_values.yg', [5]],
  ['t/grammars/nullable.yg t/grammars/nullable.lg', [5]],
  # Equivalence terminals, and actions that reject most strings
  ['-u examples/fault_trees/user_code examples/fault_trees/fault_tree.yg examples/fault_trees/fault_tree.lg', [11, 12]],
  ['t/grammars/bare_values.yg t/grammars/bare_values.lg', [6]],
  ['t/grammars/class_terminal.yg t/grammars/class_terminal.lg', [8]],
  ['t/grammars/skip_releases_claims.yg t/grammars/skip_releases_claims.lg', [4]],
  # The checks below use its generator, so keep it last
  ['t/grammars/caching.yg', [7]],
);

my $cases = 0;
$cases += @{$_->[1]} foreach @tests;

plan tests => 3 * $cases + 17;

diag "Generating, compiling, and running test generators. Please be patient...";

my $output_dir = catdir($TEMPDIR, 'output');
my $generate = catfile($output_dir, 'progs', 'generate');

foreach my $test (@tests)
{
  my ($grammar, $lengths) = @$test;

  my $built = Build($grammar);

  foreach my $length (@$lengths)
  {
  SKIP:
    {
      skip("Couldn't build the generator for $grammar", 3) unless $built;

      my @all = Strings(Run("$generate $length"));
      my @sampled = Strings(Run("$generate -n 1000000 -S 1 $length"));

      ok(@all > 0, "$grammar has strings at length $length");

      is(
        join("\n", sort @sampled),
        join("\n", sort @all),
        "Sampling all of $grammar at length $length gives every string once"
      );

      my @shuffled = Strings(Run("$generate -R -S 2 $length"));
      is(join("\n", sort @shuffled), join("\n", sort @all),
        "-R prints every string of $grammar at length $length once");
    }
  }
}

# The last generator built is caching.yg's
SKIP:
{
  skip("Couldn't build the generator", 5) unless -x $generate;

  my @first = Strings(Run("$generate -n 5 -S 42 7"));
  my @again = Strings(Run("$generate -n 5 -S 42 7"));
  my @other = Strings(Run("$generate -n 5 -S 43 7"));

  is(scalar(@first), 5, "-n 5 prints 5 strings");
  is(join("\n", @again), join("\n", @first), "The same seed gives the same strings");
  isnt(join("\n", @other), join("\n", @first), "Another seed gives others");

  my %seen = map { $_ => 1 } @first;
  is(scalar(keys %seen), 5, "No string is printed twice");

  # A negative number must not wrap around to a huge one, which made "generate -5" print nothing and succeed
  my @rejected = grep { system("$generate $_ >/dev/null 2>&1") == 0 } ('-5', '7x', '-n -2 7', '-n 5 -R 7', '-S x 7');
  is("@rejected", '', 'Bad lengths, counts and seeds, and -n with -R, are rejected');
}

# A length with more than 2^128 derivations needs GMP's counts. Without GMP, -n says so and exits with an error.
SKIP:
{
  skip("Couldn't build the generator for hexadecimal.yg", 3)
    unless Build('examples/hexadecimal/hexadecimal.yg examples/hexadecimal/hexadecimal.lg', 'YAGG_GMP=no');

  system "$generate -n 2 -S 1 40 1>" . catfile($TEMPDIR, 'sample.stdout') . " 2>" . catfile($TEMPDIR, 'sample.stderr');
  my $status = $? >> 8;
  my $stderr = read_text(catfile($TEMPDIR, 'sample.stderr'));

  is($status, 1, "-n fails without GMP at a length past 2^128");
  like($stderr, qr/more than 2\^128 derivations at length 40, and this generator was built without GMP/,
    "and says why");

  my @all = Strings(Run("$generate 3"));
  my @shuffled = Strings(Run("$generate -R -S 1 3"));
  isnt(join("\n", @shuffled), join("\n", @all), "-R prints the strings in another order");
}

# With GMP, it samples there, with 128-bit counts where they fit
SKIP:
{
  skip("Couldn't build the generator for hexadecimal.yg", 4)
    unless Build('examples/hexadecimal/hexadecimal.yg examples/hexadecimal/hexadecimal.lg');

  skip("GMP isn't installed", 4) unless read_text(catfile($output_dir, 'make.stdout')) =~ /-DYAGG_GMP/;

  my @first = Strings(Run("$generate -n 3 -S 1 200"));
  my @again = Strings(Run("$generate -n 3 -S 1 200"));
  my $stderr = read_text(catfile($TEMPDIR, 'sample.stderr'));

  is(scalar(@first), 3, "-n 3 samples 3 strings at a length past 2^128");
  is(scalar(grep { /^\S+( \S+){199}$/ } @first), 3, "of that length");
  is(join("\n", @again), join("\n", @first), "The same seed gives the same strings");
  unlike($stderr, qr/Can't choose strings at random/, "No fallback to the first strings");
}

# Counting only what derivations can use: at length 128, s has 2^127 derivations, but b alone has 2^128, more than a
# count holds. A derivation must not count b at that length, for an a of length 0, which would stop all counting and
# fail an assertion (dtc and kconfig at lengths 46 and 59).
SKIP:
{
  skip("Couldn't build the generator for sample_overflow.yg", 3) unless Build('t/grammars/sample_overflow.yg');

  my @strings = Strings(Run("$generate -n 3 -S 1 128"));
  my $stderr = read_text(catfile($TEMPDIR, 'sample.stderr'));

  is(scalar(@strings), 3, "-n 3 samples 3 strings at a length near 2^128");
  is(scalar(grep { /^x( [yz]){127}$/ } @strings), 3, "They are strings of s");
  unlike($stderr, qr/Can't choose strings at random/, "No fallback to the first strings");
}

# With several start symbols, -n samples their strings as one set: at length 4, a and c have one string each and b none
SKIP:
{
  skip("Couldn't build the generator for multiple_starts.yg", 2) unless Build('t/grammars/multiple_starts.yg');

  my $all = Run("$generate -n 100 -S 1 4");
  my $one = Run("$generate -n 1 -S 1 4");

  is(join(' ', sort map { /(\w) \1 \1 \1/ } Strings($all)),
    'x z', "Sampling all the start symbols' strings gives each once");
  is(scalar(Strings($one)), 1, "-n 1 prints one string for all start symbols");
}

#-----------------------------------------------------------------------------------------------------------------------

sub Build
{
  my $grammar = shift;
  # Arguments for make, such as YAGG_GMP=no
  my $make_arguments = shift;
  $make_arguments = defined $make_arguments ? " $make_arguments" : '';

  # Reuse the library built for another grammar, but not one built with other make arguments, since make doesn't know
  # they changed
  (my $name = "output$make_arguments") =~ s/\W+/_/g;
  $output_dir = Output_Dir($name, $make_arguments);
  $generate = catfile($output_dir, 'progs', 'generate');

  my $command = Yagg_Command() . ' ' . Make_Option($make_arguments) . " -m -o $output_dir $grammar";

  print "Running test:\n  $command\n";

  my $log = catfile($TEMPDIR, 'sample.build');
  system "$command 1>$log 2>&1";

  if ($?)
  {
    diag("Encountered an error running $command\n" . read_text($log));
    return 0;
  }

  return 1;
}

#-----------------------------------------------------------------------------------------------------------------------

sub Run
{
  my $command = shift;

  my $stdout_file = catfile($TEMPDIR, 'sample.stdout');
  my $stderr_file = catfile($TEMPDIR, 'sample.stderr');

  system "$command 1>$stdout_file 2>$stderr_file";

  if ($?)
  {
    diag("Encountered an error running $command\n" . read_text($stderr_file));
    return '';
  }

  return read_text($stdout_file);
}

#-----------------------------------------------------------------------------------------------------------------------

# The strings in a generator's output, which separates them with "--" lines
sub Strings
{
  my $output = shift;

  my @strings = split /^--\n/m, $output;

  # Before the first separator are the generator's messages
  shift @strings;

  chomp @strings;

  return @strings;
}
