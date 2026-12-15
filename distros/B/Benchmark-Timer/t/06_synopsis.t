use strict;
use warnings;

use File::Spec;
use File::Temp qw(tempdir);
use Test::More;

use Benchmark::Timer;

#-----------------------------------------------------------------------------------------------------------------------

# Run the SYNOPSIS of the documentation as it is written, so that it keeps working

plan skip_all => 'The SYNOPSIS runs ./old-program and ./new-program, which needs a Unix shell' if $^O eq 'MSWin32';
plan skip_all => 'The SYNOPSIS needs Statistics::Distributions' unless eval { require Statistics::Distributions };

my $module = File::Spec->catfile('lib', 'Benchmark', 'Timer.pm');

open my $fh, '<', $module or die "Can't read $module: $!";
my $pod = do { local $/; <$fh> };
close $fh;

my ($synopsis) = $pod =~ /^=head1 SYNOPSIS\n(.*?)^=head1/ms;
ok(defined $synopsis, 'Found the SYNOPSIS');

# Its code is the indented lines
my $code = join '', map { /^  (.*)/ ? "$1\n" : "\n" } split /\n/, $synopsis;

# The programs that the last example compares
my $dir = tempdir(CLEANUP => 1);

foreach my $name ('old', 'new')
{
  my $program = File::Spec->catfile($dir, "$name-program");

  open my $out, '>', $program or die "Can't write $program: $!";
  print $out "#!$^X\nexit 0;\n";
  close $out;

  chmod 0755, $program or die "Can't make $program executable: $!";
}

# The code that the first two examples time
sub long_running_operation
{
  my $total = 0;
  $total += $_ foreach 1 .. 10_000;

  return $total;
}

# The CPU time of starting a program varies too much on a busy test machine to reach the last example's 2% error in
# reasonable time, so its trials take a scripted 0.1s, plus or minus 1%
my $cpu_time = 0;
my $trial = 0;

{
  no warnings 'redefine';
  *Benchmark::Timer::_cpu_time = sub { return $cpu_time += ($trial++ % 2) ? 0.1 * (1 + (rand() - 0.5) / 50) : 0 };
}

my $output = '';
my @warnings;

{
  open my $stdout, '>', \$output or die "Can't capture STDOUT: $!";
  my $old_stdout = select $stdout;

  local $SIG{__WARN__} = sub { push @warnings, shift };

  my $cwd = File::Spec->rel2abs(File::Spec->curdir);
  chdir $dir or die "Can't change to $dir: $!";

  eval "package main; no strict 'vars'; $code; 1" or fail("The SYNOPSIS died: $@");

  chdir $cwd or die "Can't change back to $cwd: $!";
  select $old_stdout;
}

like($output, qr/^999 trials of tag \(.* total\), .*\/trial\n/, 'First example reports 999 trials, after skipping one');
like($output, qr/^\d+ trials of tag .*\nError: \+\/- [\d.]+ with 97\.5 confidence\n/m,
     'Second example reports its error');
like($output, qr/^\d+ trials of old .*\(10% trimmed mean\)\nError: .*\n\d+ trials of new .*\(10% trimmed mean\)\nError: /m,
     'Third example reports both programs');
is_deeply([grep { !/^Trials of / } @warnings], [], 'No warnings other than the clock resolution one');

done_testing();
