#!/usr/bin/perl

use strict;
use warnings;

use lib 't';
use Test::Utils;
use Test::More;
use File::Spec::Functions qw( :ALL );
use File::Temp ();
use yagg::Config;

my @missing = yagg::Config::Missing_Programs(@yagg::Config::BUILD_PROGRAMS, 'bison');
plan skip_all => "Missing programs: @missing" if @missing;

plan tests => 10;

# yagg needs rsync only for a remote output directory
local $ENV{'YAGG_RSYNC'} = '';

(my $command = Yagg_Command()) =~ s/yagg$/yagg_check/;
$command .= ' -j' . Make_Jobs();

#-----------------------------------------------------------------------------------------------------------------------

sub Run_Check
{
  my $arguments = shift;

  my $output = `$command $arguments 2>&1`;
  return ($? >> 8, $output);
}

# Ranges, whose values the checker gets from the generator's own classes. Two terminals have the values 1 and 2, so each
# is printed twice, and neither is a duplicate.
my $ranges_dir = Output_Dir('ranges');
my ($status, $output) = Run_Check("-o $ranges_dir t/grammars/ranges.yg t/grammars/ranges.lg 2");
is($status, 0, 'yagg_check passes the ranges grammar') or diag $output;
like($output, qr/^Length 1: 125 strings, 0 rejected, 0 duplicates/m, 'Every value of the ranges is checked');

# A second run with nothing changed doesn't build again
($status, $output) = Run_Check("-o $ranges_dir t/grammars/ranges.yg t/grammars/ranges.lg 1");
like($output, qr/^Generator and parser are up to date/m, 'A second run skips the build');

# A change to one of yagg's modules builds again. A copy of blib keeps the change away from the other tests.
my $copy = File::Temp::tempdir(CLEANUP => 1);
system('cp', '-R', 'blib', $copy) == 0 or die "Can't copy blib: $!\n";
my $copied_check = "$^X -I'$copy/blib/lib' '$copy/blib/script/yagg_check' -j" . Make_Jobs();
my $copy_dir = Output_Dir('ranges_copy');
`$copied_check -o $copy_dir t/grammars/ranges.yg t/grammars/ranges.lg 1 2>&1`;
# make installs blib's files read-only
chmod 0644, "$copy/blib/lib/yagg/Grammar.pm";
open my $module_fh, '>>', "$copy/blib/lib/yagg/Grammar.pm" or die "Can't write $copy/blib/lib/yagg/Grammar.pm: $!\n";
print $module_fh "\n";
close $module_fh;
$output = `$copied_check -o $copy_dir t/grammars/ranges.yg t/grammars/ranges.lg 1 2>&1`;
like($output, qr/^Building: /m, "A change to yagg's modules builds again");

# The checker rejects a string that isn't in the language
my $check = catfile($ranges_dir, 'progs', 'check');
$output = `printf -- '--\\n1 2\\n--\\n3\\n' | '$check'`;
is($? >> 8, 1, 'The checker fails for a string that bison rejects');
like(
  $output,
  qr/^REJECTED \(syntax error\): 1 2\nChecked 2 strings, 1 rejected$/m,
  'The checker names the string that bison rejects'
);

# Values from the user's classes, in the .lg file and in the .yg file, where two terminals share theirs
($status, $output) =
  Run_Check('-o ' . Output_Dir('class_terminal') . ' t/grammars/class_terminal.yg t/grammars/class_terminal.lg 5');
is($status, 0, "yagg_check passes the user's classes") or diag $output;

($status, $output) = Run_Check('-o ' . Output_Dir('grammar_values') . ' t/grammars/grammar_values.yg 3');
is($status, 0, 'yagg_check passes terminals that share values') or diag $output;
like($output, qr/^In all: 11 strings, 0 rejected, 0 duplicates$/m, 'Every string of the shared values is checked');

# Several start symbols: the strings of the first
($status, $output) = Run_Check('-o ' . Output_Dir('multiple_starts') . ' t/grammars/multiple_starts.yg 3');
is($status, 0, 'yagg_check checks the first of several start symbols') or diag $output;
