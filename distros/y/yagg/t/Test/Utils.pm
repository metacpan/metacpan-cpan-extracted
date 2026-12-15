package Test::Utils;

# Small helpers shared by the tests, so that they need only core modules.

use strict;
use warnings;

use Exporter 'import';
use File::Temp ();
use File::Path ();
use File::Spec::Functions qw( catdir );
use Test::More;

our @EXPORT = qw( Do_Diff read_text Yagg_Command Make_Jobs Make_Option
  Output_Dir $TEMPDIR );

our $TEMPDIR = File::Temp::tempdir(CLEANUP => 1);

#-----------------------------------------------------------------------------------------------------------------------

# Read a whole file, normalizing Windows line endings
sub read_text
{
  my $filename = shift;

  open my $fh, '<', $filename or die "Can't open $filename: $!";
  local $/;
  my $text = <$fh>;
  close $fh;

  $text = '' unless defined $text;
  $text =~ s/\r\n/\n/g;
  return $text;
}

#-----------------------------------------------------------------------------------------------------------------------

# Compare a file the test wrote with the expected output, after removing any text matching $exclude_pattern from the
# former
sub Do_Diff
{
  my $filename = shift;
  my $expected_filename = shift;
  my $exclude_pattern = shift;

  local $Test::Builder::Level = $Test::Builder::Level + 1;

  my $got = read_text($filename);
  $got =~ s/$exclude_pattern//g if defined $exclude_pattern && $exclude_pattern ne '';

  my $expected = read_text($expected_filename);

  return is($got, $expected, "$filename compared to $expected_filename");
}

#-----------------------------------------------------------------------------------------------------------------------

# The command that runs the yagg in blib with the same perl and library directories as the test, for example
# "/usr/bin/perl -I'lib' blib/script/yagg"
sub Yagg_Command
{
  my @standard_inc = split /###/, `$^X -e '\$" = "###";print "\@INC"'`;

  my @extra_inc;
  foreach my $inc (@INC)
  {
    push @extra_inc, "-I'$inc'" unless grep { $_ eq $inc } @standard_inc;
  }

  return join ' ', $^X, @extra_inc, 'blib/script/yagg';
}

#-----------------------------------------------------------------------------------------------------------------------

# Make_Jobs's answer, once it's known
my $make_jobs;

# How many jobs to give make: the number of CPUs, as getconf reports it on Linux and macOS, or 1 if it can't tell.
# Compiling the generated C++ code takes most of the time the tests run, and make compiles one file at a time unless it
# is given -j.
sub Make_Jobs
{
  return $make_jobs if defined $make_jobs;

  my $cpus = `getconf _NPROCESSORS_ONLN 2>/dev/null`;
  $make_jobs = defined $cpus && $cpus =~ /^\s*([1-9]\d*)\s*$/ ? $1 : 1;

  return $make_jobs;
}

#-----------------------------------------------------------------------------------------------------------------------

# yagg's -M option for the tests: build with all the CPUs, and without optimizing, which compiles about a third faster.
# -Wall and -pedantic stay, since the tests check that the build prints no warnings. Any arguments are more arguments
# for make, such as YAGG_GMP=no.
sub Make_Option
{
  my @arguments = @_;

  my $make_arguments = join ' ', '-j' . Make_Jobs(), 'CFLAGS="-Wall -pedantic -O0"', @arguments;

  return "-M '$make_arguments'";
}

#-----------------------------------------------------------------------------------------------------------------------

# The last directory Output_Dir made for each set of make arguments
my %last_output_dir;

# A new output directory for yagg, named $name in $TEMPDIR. It starts as a copy of the last one made with the same make
# arguments, with their timestamps, so that make reuses the objects of the generator's library, which is the same for
# every grammar, and compiles only the code for the new grammar. yagg copies in what changed and removes the rest.
# Asking for the last directory again keeps it as it is.
sub Output_Dir
{
  my $name = shift;
  my $make_arguments = shift;
  $make_arguments = '' unless defined $make_arguments;

  my $dir = catdir($TEMPDIR, $name);
  my $last = $last_output_dir{$make_arguments};

  return $dir if defined $last && $last eq $dir;

  File::Path::rmtree($dir);

  if (defined $last && -d $last)
  {
    system('cp', '-pR', $last, $dir) == 0 or die "Couldn't copy $last to $dir\n";
  }

  $last_output_dir{$make_arguments} = $dir;

  return $dir;
}

#-----------------------------------------------------------------------------------------------------------------------

1;
