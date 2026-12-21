#!/usr/bin/perl

# yagg generates the trees that bison's parser builds, so it honors %left, %right, %nonassoc and %prec and bison's
# default choices in unresolved conflicts. t/grammars/precedence.yg must give the same strings as
# t/grammars/precedence_levels.yg, which has the levels written out by hand, with no string twice. The counts are those
# of the strings that a bison parser built from precedence.yg accepts with a value that isn't negative, found by trying
# every string of that length. precedence_low.yg has a low-precedence prefix operator, which can't be written as levels
# by hand, so it's only compared with bison's counts. parser_choices.yg has conflicts outside operator productions:
# %prec on a production without an operator, a prefix operator in another nonterminal's operand, the dangling else, a
# shift/reduce and a reduce/reduce conflict left to bison's defaults. Its counts are those of the distinct strings that
# bison's parser accepts, among all the trees of the grammar without its precedence. precedence_strings.yg writes its
# operators as strings that no %token declares.

use strict;
use warnings;

use Test::More;
use lib 't';
use Test::Utils;
use File::Spec::Functions qw( :ALL );

# yagg needs rsync only for a remote output directory
local $ENV{'YAGG_RSYNC'} = '';

my %bison_counts = (5 => 243, 7 => 3357);

# The same for precedence_low.yg, which has no .lg file
my %low_counts = (3 => 5, 5 => 31, 7 => 224);

my %choices_counts = (3 => 10, 4 => 45, 5 => 191, 6 => 824, 7 => 3576);

# precedence_strings.yg: each sequence of operators once
my %strings_counts = (3 => 2, 5 => 4, 7 => 8);

# examples/arithmetic, whose numbers are 0 and up to the most a string of the length can hold, (length + 1) / 2: every
# string is one that bison's parser accepts (yagg -b), and yagg -c gives the same ones
my %arithmetic_counts = (3 => 48, 5 => 1924);

plan tests => 4 * scalar(keys %bison_counts) + 1 +
  2 * scalar(keys %low_counts) +
  2 * scalar(keys %choices_counts) + 2 + 1 +
  2 * scalar(keys %strings_counts) +
  1 + 2 * scalar(keys %arithmetic_counts) + 4;

diag "Generating, compiling, and running test generators. Please be patient...";

my $precedence = Build('t/grammars/precedence.yg', 'precedence');
my $levels = Build('t/grammars/precedence_levels.yg', 'levels');

is(Warnings('precedence'), '', 'No ambiguity warning once precedence is applied');

foreach my $length (sort keys %bison_counts)
{
SKIP:
  {
    skip("Couldn't build the generators", 4) unless defined $precedence && defined $levels;

    my @strings = Strings($precedence, $length);
    my @expected = Strings($levels, $length);

    is(scalar @strings,
      $bison_counts{$length}, "precedence.yg gives bison's $bison_counts{$length} strings at length $length");

    my %seen;
    my @twice = grep { $seen{$_}++ } @strings;
    is(scalar @twice, 0, "No string twice at length $length");

    is_deeply([sort @strings], [sort @expected], "Same strings as the hand-written levels at length $length");

    is(scalar @expected,
      $bison_counts{$length}, "precedence_levels.yg gives $bison_counts{$length} strings at length $length");
  }
}

my $low = Build('t/grammars/precedence_low.yg', 'low', '');

foreach my $length (sort keys %low_counts)
{
SKIP:
  {
    skip("Couldn't build the generator", 2) unless defined $low;

    my @strings = Strings($low, $length);

    is(scalar @strings,
      $low_counts{$length}, "precedence_low.yg gives bison's $low_counts{$length} strings at length $length");

    my %seen;
    my @twice = grep { $seen{$_}++ } @strings;
    is(scalar @twice, 0, "No string twice at length $length");
  }
}

# Bison's search for counterexamples to this grammar's conflicts reaches its time limit, six seconds, for several of
# them, so leave out the ambiguity check, which t/generate.t tests
my $choices;
{
  local $ENV{'YAGG_BISON'} = '';
  $choices = Build('t/grammars/parser_choices.yg', 'choices', 't/grammars/parser_choices.lg');
}

foreach my $length (sort keys %choices_counts)
{
SKIP:
  {
    skip("Couldn't build the generator", 2) unless defined $choices;

    my @strings = Strings($choices, $length);

    is(
      scalar @strings,
      $choices_counts{$length},
      "parser_choices.yg gives bison's $choices_counts{$length} strings at length $length"
    );

    my %seen;
    my @twice = grep { $seen{$_}++ } @strings;
    is(scalar @twice, 0, "No string twice at length $length");
  }
}

SKIP:
{
  skip("Couldn't build the generator", 2) unless defined $choices;

  # Bison shifts x after n, so r is never reduced, and reduces q to u, not v
  my %strings = map { $_ => 1 } Strings($choices, 3);
  ok(!$strings{'n x y'}, 'n x y is not generated: bison shifts x instead of reducing n to r');
  ok(!$strings{'q z w'}, 'q z w is not generated: bison reduces q to u, the earlier rule');
}

my $literals = Build('t/grammars/precedence_strings.yg', 'strings', '');

unlike(
  Warnings('strings'),
  qr/Parse::Yapp couldn't build/,
  'Parse::Yapp builds the tables for undeclared string literals'
);

foreach my $length (sort keys %strings_counts)
{
SKIP:
  {
    skip("Couldn't build the generator", 2) unless defined $literals;

    my @strings = Strings($literals, $length);

    is(
      scalar @strings,
      $strings_counts{$length},
      "precedence_strings.yg gives $strings_counts{$length} strings at length $length"
    );

    my %seen;
    my @twice = grep { $seen{$_}++ } @strings;
    is(scalar @twice, 0, "No string twice at length $length");
  }
}

my $arithmetic = Build('examples/arithmetic/arithmetic.yg', 'arithmetic', '');

is(Warnings('arithmetic'), '', 'No ambiguity warning for examples/arithmetic');

foreach my $length (sort keys %arithmetic_counts)
{
SKIP:
  {
    skip("Couldn't build the generator", 2) unless defined $arithmetic;

    my @strings = Strings($arithmetic, $length);

    is(
      scalar @strings,
      $arithmetic_counts{$length},
      "examples/arithmetic gives $arithmetic_counts{$length} strings at length $length"
    );

    my %seen;
    my @twice = grep { $seen{$_}++ } @strings;
    is(scalar @twice, 0, "No string twice at length $length");
  }
}

SKIP:
{
  skip("Couldn't build the generator", 4) unless defined $arithmetic;

  my %strings = map { $_ => 1 } Strings($arithmetic, 3);
  ok(!$strings{'1 / 0'}, '1 / 0 is not generated: it divides by zero');

  # Read without precedence, as bison's default shifts would, 1 / 2 - 2 is 1 / (2 - 2) and is rejected
  %strings = map { $_ => 1 } Strings($arithmetic, 5);
  ok($strings{'1 / 2 - 2'}, '1 / 2 - 2 is generated: it is (1 / 2) - 2');

  %strings = map { $_ => 1 } Strings($arithmetic, 7);
  ok(!$strings{'1 / ( 2 - 2 )'}, '1 / ( 2 - 2 ) is not generated: it divides by zero');

  # NUMBER ( 0 | "#" ) in %token is 0 to 3 at length 5, in any order, with a numeric type
  %strings = map { $_ => 1 } Strings($arithmetic, 5);
  ok($strings{'3 + 2 + 1'} && !grep({ /4/ } keys %strings), '3 + 2 + 1 is generated, and no 4');
}

#-----------------------------------------------------------------------------------------------------------------------

# Generate and build the generator for the grammar, returning its directory
sub Build
{
  my ($grammar, $name, $terminals) = @_;
  $terminals = 't/grammars/precedence.lg' unless defined $terminals;

  my $output_dir = Output_Dir($name);

  my $command = Yagg_Command() . ' ' . Make_Option() . " -m -o $output_dir $grammar $terminals";

  print "Running test:\n  $command\n";

  my $stdout_file = catfile($TEMPDIR, "$name.stdout");
  my $stderr_file = catfile($TEMPDIR, "$name.stderr");

  system "$command 1>$stdout_file 2>$stderr_file";

  if ($?)
  {
    diag( "Encountered an error running $command\nSTDOUT:\n"
        . read_text($stdout_file)
        . "\nSTDERR:\n"
        . read_text($stderr_file));
    return undef;
  }

  return $output_dir;
}

#-----------------------------------------------------------------------------------------------------------------------

sub Warnings
{
  my $name = shift;

  my $stderr = read_text(catfile($TEMPDIR, "$name.stderr"));
  $stderr = '' unless defined $stderr;

  return join '', grep { /warning/ } split /^/, $stderr;
}

#-----------------------------------------------------------------------------------------------------------------------

sub Strings
{
  my ($output_dir, $length) = @_;

  my $generate = catfile($output_dir, 'progs', 'generate');
  my $output = `$generate $length 2>&1`;

  return grep { $_ ne '--' && !/^(Initializing|Generating)/ } split /\n/, $output;
}
