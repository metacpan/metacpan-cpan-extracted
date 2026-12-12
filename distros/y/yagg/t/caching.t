#!/usr/bin/perl

# Caching a nonterminal's strings must not change them: each grammar here
# has cached nonterminals, and its generator must print the same strings
# with caching turned off by -c. The lengths are a little longer than the
# number of rules, so that every rule is used at several lengths, but short
# enough to run quickly.

use strict;
use warnings;

use Test::More;
use lib 't';
use Test::Utils;
use File::Spec::Functions qw( :ALL );
use File::Path qw( rmtree );

# yagg needs rsync only for a remote output directory
local $ENV{'YAGG_RSYNC'} = '';

my @tests = (
  # Its strings all have odd lengths
  [ 't/grammars/caching.yg', 7 ],
  [ 't/grammars/cached_reset.yg', 4 ],
  [ 't/grammars/left_recursion.yg', 4 ],
  # Values from a user's class in a cached nonterminal
  [ 't/grammars/class_terminal.yg t/grammars/class_terminal.lg', 8, 48 ],
  [ 'examples/hexadecimal/hexadecimal.yg ' .
    'examples/hexadecimal/hexadecimal.lg', 4, 16**4 ],
);

plan tests => scalar(@tests) * 3 + scalar(grep { defined $_->[2] } @tests);

diag "Generating, compiling, and running test generators. Please be patient...";

foreach my $test (@tests)
{
  my ($grammar, $length, $count) = @$test;

  my ($cached, $cached_rules) = Generate($grammar, $length, '');
  my ($uncached, $uncached_rules) = Generate($grammar, $length, '-c');

  ok($cached_rules > 0 && $uncached_rules == 0,
    "$grammar has cached nonterminals, and none with -c");

  SKIP:
  {
    skip("Couldn't generate the strings for $grammar", 2)
      unless defined $cached && defined $uncached;

    my $strings = () = $cached =~ /^--$/mg;
    ok($strings > 0, "$grammar generates strings at length $length");

    is($cached, $uncached,
      "$grammar gives the same strings with and without -c");
  }

  if (defined $count)
  {
    my $strings = defined $cached ? () = $cached =~ /^--$/mg : 0;
    is($strings, $count, "$grammar generates $count strings");
  }
}

# ---------------------------------------------------------------------------

# Build and run the generator. Returns what it printed after the build, and
# how many of the nonterminals cache their strings.
sub Generate
{
  my ($grammar, $length, $flags) = @_;

  my $output_dir = catdir($TEMPDIR, 'output');

  # Start with an empty output directory, so that make can't keep objects
  # built for the other run
  rmtree($output_dir);

  my $command = Yagg_Command() . ' -M -j' . Make_Jobs() .
    " $flags -r $length -o $output_dir $grammar";

  print "Running test:\n  $command\n";

  my $stdout_file = catfile($TEMPDIR, 'caching.stdout');
  my $stderr_file = catfile($TEMPDIR, 'caching.stderr');

  system "$command 1>$stdout_file 2>$stderr_file";

  my $stdout = read_text($stdout_file);

  if ($?)
  {
    my $stderr = read_text($stderr_file);
    diag("Encountered an error running $command\nSTDOUT:\n$stdout\n" .
      "STDERR:\n$stderr\n");
    return (undef, 0);
  }

  my $cached_rules = 0;
  foreach my $file (glob catfile($output_dir, 'src', 'model',
    'nonterminal_rules', '*.h'))
  {
    $cached_rules++ if read_text($file) =~ /Forest_Cursor m_cursor/;
  }

  # Leave out yagg's messages before the generator's own output
  $stdout =~ s/\A.*?^(?=Initializing grammar\.\.\.$)//ms;

  return ($stdout, $cached_rules);
}
