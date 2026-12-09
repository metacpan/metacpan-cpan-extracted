#!/usr/bin/perl

use strict;
use warnings;

use lib 't';
use Test::Utils;
use Test::More;
use File::Find;
use File::Spec::Functions qw( :ALL );

plan tests => 5;

my $output_dir = catdir($TEMPDIR, 'output');

# yagg needs rsync only for a remote output directory
local $ENV{'YAGG_RSYNC'} = '';

# Generate code for another grammar first, so that the next run has to
# remove the generated files left over from it
Run_Yagg("-f -o $output_dir t/grammars/pure.yg")
  and ok(-e catfile($output_dir, 'src', 'model', 'nonterminal_rules',
    'letters.cc'), 'Generated code for t/grammars/pure.yg');

# A file that yagg didn't generate, outside src
my $other_file = catfile($output_dir, 'notes.txt');
open my $fh, '>', $other_file or die "Can't write $other_file: $!";
close $fh;

Run_Yagg("-o $output_dir " .
  'examples/logical_expressions_simple/logical_expression.yg ' .
  'examples/logical_expressions_simple/logical_expression.lg')
  and Check_Files('without -f');

ok(-e $other_file, 'Files outside src that yagg did not generate are kept');

Run_Yagg("-f -o $output_dir " .
  'examples/logical_expressions_simple/logical_expression.yg ' .
  'examples/logical_expressions_simple/logical_expression.lg')
  and Check_Files('with -f');

ok(!-e $other_file, '-f removes files that yagg did not generate');

# ---------------------------------------------------------------------------

sub Run_Yagg
{
  my $arguments = shift;

  my $test = Yagg_Command() . " $arguments";

  print "Running test:\n  $test\n";

  my $test_stdout = catfile($TEMPDIR, 'generate.stdout');
  my $test_stderr = catfile($TEMPDIR, 'generate.stderr');

  system "$test 1>$test_stdout 2>$test_stderr";

  return 1 unless $?;

  my $stdout = read_text($test_stdout);
  my $stderr = read_text($test_stderr);

  ok(0, "Encountered an error executing the test.\nSTDOUT:\n$stdout\nSTDERR:\n$stderr\n");

  return 0;
}

# ---------------------------------------------------------------------------

# Compare the generated files, leaving out build products, with the list of
# files that yagg should write
sub Check_Files
{
  my $description = shift;

  my @generated;
  find({ no_chdir => 1, wanted => sub {
    my $relative = abs2rel($File::Find::name, $output_dir);
    return if $relative eq '.' || $relative eq 'notes.txt';
    $relative = join '/', splitdir($relative);
    push @generated, $relative
      unless $relative =~ /\b(CVS|build|lib|tests|progs)\b/;
  }}, $output_dir);

  my @expected =
    split /\n/, read_text(catfile('t', 'results', 'logical_expressions_simple_files'));

  is_deeply([sort @generated], [sort @expected],
    "Files generated for logical_expressions_simple in $output_dir, $description");
}
