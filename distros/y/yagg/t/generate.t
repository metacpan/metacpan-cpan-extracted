#!/usr/bin/perl

use strict;
use warnings;

use lib 't';
use Test::Utils;
use Test::More;
use File::Find;
use File::Spec::Functions qw( :ALL );
use yagg::Config;

plan tests => 13;

my $output_dir = catdir($TEMPDIR, 'output');

# yagg needs rsync only for a remote output directory
local $ENV{'YAGG_RSYNC'} = '';

# Generate code for another grammar first, so that the next run has to remove the generated files left over from it
Run_Yagg("-f -o $output_dir t/grammars/pure.yg")
  and ok(-e catfile($output_dir, 'src', 'model', 'nonterminal_rules', 'letters.h'),
         'Generated code for t/grammars/pure.yg');

is(read_text(catfile($TEMPDIR, 'generate.stderr')), '', 'No warnings for t/grammars/pure.yg');

# A grammar where a nonterminal derives itself without using up any input. The conflicts that this causes are resolved
# as bison's parser resolves them, which leaves no cycle.
Run_Yagg("-f -o $output_dir t/grammars/same_length_cycle.yg")
  and unlike(read_text(catfile($TEMPDIR, 'generate.stderr')), qr/can derive itself/,
             'No same-length cycle once the grammar follows the parser');

# An ambiguous grammar, which bison can prove ambiguous
SKIP:
{
  skip('bison is not installed', 2)
    unless defined $yagg::Config{'programs'}{'bison'};

  # Bison 3.7 and later print a string with two parse trees. Older ones, such as macOS's bison 2.3, only report the
  # conflict.
  my ($major, $minor) = `$yagg::Config{'programs'}{'bison'} --version` =~ /(\d+)\.(\d+)/;
  my $counterexamples = $major > 3 || ($major == 3 && $minor >= 7);

  my $expected = $counterexamples
    ? qr/warning: bison reports 1 shift\/reduce conflict .*\n  expression '\+' expression '\+' expression\n/
    : qr/warning: bison reports 1 shift\/reduce conflict/;

  Run_Yagg("-f -o $output_dir t/grammars/ambiguous.yg")
    and like(read_text(catfile($TEMPDIR, 'generate.stderr')), $expected, 'Warning for an ambiguous grammar');

  local $ENV{'YAGG_BISON'} = '';

  Run_Yagg("-f -o $output_dir t/grammars/ambiguous.yg")
    and is(read_text(catfile($TEMPDIR, 'generate.stderr')), '', 'YAGG_BISON set to empty turns off the ambiguity check');
}

# A terminal can't get values from both the .yg and the .lg file
{
  my $lg = catfile($TEMPDIR, 'twice.lg');
  open my $lg_fh, '>', $lg or die "Can't write $lg: $!";
  print $lg_fh "%%\n\"-\" return OP;\n";
  close $lg_fh;

  my $stderr = catfile($TEMPDIR, 'generate.stderr');
  system Yagg_Command() . " -f -o $output_dir t/grammars/grammar_values.yg $lg 2>$stderr >/dev/null";
  like(
    read_text($stderr),
    qr/Terminal OP has values in both the \.yg and the \.lg file/,
    'Error for values given in both files'
  );
}

# Rules whose names differ only in case get their own headers. On a case-insensitive file system, every header name in
# the directory is escaped.
my @plain_headers = sort qw( expr.h Expr.h EXPR.h _E_X_P_R.h );
my @escaped_headers = sort qw( expr.h _Expr.h _E_X_P_R.h ___E___X___P___R.h );
my $case_names = 't/grammars/case_names.yg t/grammars/case_names.lg';

Run_Yagg("-f -o $output_dir $case_names") and do
{
  my $case_insensitive = Case_Insensitive($TEMPDIR);

  is_deeply(
    [Nonterminal_Headers($output_dir)],
    $case_insensitive ? \@escaped_headers : \@plain_headers,
    'Headers of nonterminals whose names differ only in case, on a case-'
      . ($case_insensitive ? 'insensitive' : 'sensitive') . ' file system'
  );
};

# A remote output directory is checked through the remote shell. These fake ones run the commands here, and the second
# makes the check's uppercase probe name find the lowercase file, as a case-insensitive file system would.
SKIP:
{
  skip('rsync is not installed', 2) unless defined $yagg::Config{'programs'}{'rsync'};
  skip('The fake remote shells need a Unix shell', 2) if $^O eq 'MSWin32';
  skip("$TEMPDIR is case-insensitive", 2) if Case_Insensitive($TEMPDIR);

  local $ENV{'YAGG_RSYNC'} = $yagg::Config{'programs'}{'rsync'};

  my %shells = (
    'sensitive' => qq{#!/bin/sh\nshift\nexec sh -c "\$*"\n},
    'insensitive' => qq{#!/bin/sh\nshift\nexec sh -c "\$(echo "\$*" | sed 's/YAGG-CASE-PROBE/yagg-case-probe/')"\n},
  );

  foreach my $kind (sort keys %shells)
  {
    my $shell = catfile($TEMPDIR, "${kind}_rsh");
    open my $shell_fh, '>', $shell or die "Can't write $shell: $!";
    print $shell_fh $shells{$kind};
    close $shell_fh;
    chmod 0755, $shell;

    local $ENV{'RSYNC_RSH'} = $shell;

    my $remote_dir = catdir($TEMPDIR, "remote_$kind");
    mkdir $remote_dir;

    Run_Yagg("-o localhost:$remote_dir $case_names")
      and is_deeply(
        [Nonterminal_Headers($remote_dir)],
        $kind eq 'insensitive' ? \@escaped_headers : \@plain_headers,
        "Headers of nonterminals whose names differ only in case, on a case-$kind remote file system"
      );
  }
}

# A file that yagg didn't generate, outside src
my $other_file = catfile($output_dir, 'notes.txt');
open my $fh, '>', $other_file or die "Can't write $other_file: $!";
close $fh;

my $logical_expressions =
  'examples/logical_expressions_simple/logical_expression.yg examples/logical_expressions_simple/logical_expression.lg';

Run_Yagg("-o $output_dir $logical_expressions") and Check_Files('without -f');

ok(-e $other_file, 'Files outside src that yagg did not generate are kept');

Run_Yagg("-f -o $output_dir $logical_expressions") and Check_Files('with -f');

ok(!-e $other_file, '-f removes files that yagg did not generate');

#-----------------------------------------------------------------------------------------------------------------------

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

#-----------------------------------------------------------------------------------------------------------------------

sub Nonterminal_Headers
{
  my $directory = catdir(shift, 'src', 'model', 'nonterminal_rules');

  opendir my $dir_fh, $directory or die "Can't read $directory: $!";
  my @headers = sort grep { /\.h$/ } readdir $dir_fh;
  closedir $dir_fh;

  return @headers;
}

#-----------------------------------------------------------------------------------------------------------------------

sub Case_Insensitive
{
  my $directory = shift;

  my $probe = catfile($directory, 'case-probe');
  open my $probe_fh, '>', $probe or die "Can't write $probe: $!";
  close $probe_fh;

  my $case_insensitive = -e catfile($directory, 'CASE-PROBE');
  unlink $probe;

  return $case_insensitive;
}

#-----------------------------------------------------------------------------------------------------------------------

# Compare the generated files, leaving out build products, with the list of files that yagg should write
sub Check_Files
{
  my $description = shift;

  my @generated;
  find({
      no_chdir => 1,
      wanted => sub
      {
        my $relative = abs2rel($File::Find::name, $output_dir);
        return if $relative eq '.' || $relative eq 'notes.txt';
        $relative = join '/', splitdir($relative);
        push @generated, $relative
          unless $relative =~ /\b(CVS|build|lib|tests|progs)\b/;
      }
    },
    $output_dir
  );

  my @expected =
    split /\n/, read_text(catfile('t', 'results', 'logical_expressions_simple_files'));

  is_deeply(
    [sort @generated],
    [sort @expected],
    "Files generated for logical_expressions_simple in $output_dir, $description"
  );
}
