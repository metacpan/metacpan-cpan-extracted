#!/usr/bin/perl

use strict;
use warnings;

use lib 't';
use Test::Utils;
use Test::More;
use File::Find;
use File::Spec::Functions qw( :ALL );

plan tests => 1;

my $output_dir = catdir($TEMPDIR, 'output');
my $test = Yagg_Command() . " -f -o $output_dir " .
  'examples/logical_expressions_simple/logical_expression.yg ' .
  'examples/logical_expressions_simple/logical_expression.lg';

print "Running test:\n  $test\n";

my $test_stdout = catfile($TEMPDIR, 'generate.stdout');
my $test_stderr = catfile($TEMPDIR, 'generate.stderr');

system "$test 1>$test_stdout 2>$test_stderr";

if ($?)
{
  my $stdout = read_text($test_stdout);
  my $stderr = read_text($test_stderr);

  ok(0, "Encountered an error executing the test.\nSTDOUT:\n$stdout\nSTDERR:\n$stderr\n");
}
else
{
  # Compare the generated files, leaving out build products, with the list
  # of files that yagg should write
  my @generated;
  find({ no_chdir => 1, wanted => sub {
    my $relative = abs2rel($File::Find::name, $output_dir);
    return if $relative eq '.';
    $relative = join '/', splitdir($relative);
    push @generated, $relative
      unless $relative =~ /\b(CVS|build|lib|tests|progs)\b/;
  }}, $output_dir);

  my @expected =
    split /\n/, read_text(catfile('t', 'results', 'logical_expressions_simple_files'));

  is_deeply([sort @generated], [sort @expected],
    "Files generated for logical_expressions_simple in $output_dir");
}
