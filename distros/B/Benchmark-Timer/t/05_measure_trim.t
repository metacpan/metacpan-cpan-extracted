use strict;
use warnings;

use Test::More;

use Benchmark::Timer;
use Time::HiRes qw(sleep);

# The scripted timings below are often short enough to set off the clock
# resolution warning, which is tested on its own at the end
$SIG{__WARN__} = sub { warn @_ unless $_[0] =~ /^Trials of / };

#-----------------------------------------------------------------------------------------------------------------------
# Feed a timer a scripted sequence of durations through the CPU clock, so
# the statistics can be checked exactly.

sub run_samples
{
  my ($t, $tag, @durations) = @_;

  my $clock = 0;
  no warnings 'redefine';
  local *Benchmark::Timer::_cpu_time = sub { $clock };

  foreach my $duration (@durations)
  {
    $t->start($tag);
    $clock += $duration;
    $t->stop($tag);
  }

  return;
}

#-----------------------------------------------------------------------------------------------------------------------
# Argument checking

foreach my $bad (undef, '', 'cpu time', 'WALL')
{
  eval { Benchmark::Timer->new(measure => $bad) };
  like($@, qr/argument measure/,
    'Bad measure ' . (defined $bad ? "'$bad'" : 'undef'));
}

foreach my $bad (undef, '', -0.1, 0.5, 1, 'x')
{
  eval { Benchmark::Timer->new(trim => $bad) };
  like($@, qr/argument trim/,
    'Bad trim ' . (defined $bad ? "'$bad'" : 'undef'));
}

foreach my $good (0, '0.1', '.25', '0.49')
{
  my $t = eval { Benchmark::Timer->new(trim => $good) };
  ok(defined $t && !$@, "Good trim '$good'");
}

#-----------------------------------------------------------------------------------------------------------------------
# CPU time ignores time spent sleeping, and counts child processes

{
  my $t = Benchmark::Timer->new(measure => 'cpu');

  $t->start('sleep');
  sleep 0.5;
  $t->stop('sleep');

  cmp_ok($t->result('sleep'), '<', 0.25, 'CPU time excludes sleeping');

  SKIP:
  {
    # Perl on Windows doesn't report the CPU time of child processes
    skip 'No child CPU times on Windows', 1 if $^O eq 'MSWin32';

    $t->start('child');
    system $^X, '-e', 'my $end = times + 0.3; 1 while times < $end';
    $t->stop('child');

    cmp_ok($t->result('child'), '>=', 0.2, 'CPU time includes children');
  }

  $t->start('busy');
  my $end = (times)[0] + 0.3;
  1 while (times)[0] < $end;
  $t->stop('busy');

  cmp_ok($t->result('busy'), '>=', 0.2, 'CPU time includes this process');
}

#-----------------------------------------------------------------------------------------------------------------------
# Trimmed mean and its standard error

{
  my @samples = (100, 1 .. 9);

  my ($mean, $se, $df) = Benchmark::Timer::_trimmed_stats(\@samples, 0.1);
  is($mean, 5.5, 'Trimmed mean');
  ok(abs($se - sqrt(66.5 / 56)) < 1e-12, 'Standard error of trimmed mean');
  is($df, 7, 'Degrees of freedom of trimmed mean');

  ($mean, $se, $df) = Benchmark::Timer::_trimmed_stats(\@samples, 0);
  is($mean, 14.5, 'Untrimmed mean');

  ($mean, $se) = Benchmark::Timer::_trimmed_stats([1, 2, 3], 0.4);
  is($mean, 2, 'Trimmed down to one sample');
  ok(!defined $se, 'No standard error from one sample');

  my $t = Benchmark::Timer->new(measure => 'cpu', trim => 0.1);
  run_samples($t, 'tag', @samples);
  is($t->result('tag'), 5.5, 'result() uses the trimmed mean');
  like($t->report('tag'),
    qr/^10 trials of tag \(145s total\), 5\.500s\/trial \(10% trimmed mean\)\n$/,
    'report() names the trimmed mean');
  is_deeply(scalar $t->data('tag'), \@samples, 'data() keeps every sample');
}

#-----------------------------------------------------------------------------------------------------------------------
# Stopping rules

SKIP:
{
  skip 'Statistics::Distributions is not installed', 7 unless eval { require Statistics::Distributions };

  # Mostly 1s with jitter, plus an outlier of 50 every 10 samples
  my @samples = map { $_ % 10 == 5 ? 50 : 1 + ($_ % 3) / 100 } 1 .. 40;

  my %args = (measure => 'cpu', minimum => 10, confidence => 95,
    error => 5);

  my $plain = Benchmark::Timer->new(%args);
  run_samples($plain, 'tag', @samples);
  ok($plain->need_more_samples('tag'), 'Outliers keep the mean uncertain');

  my $trimmed = Benchmark::Timer->new(%args, trim => 0.2);
  run_samples($trimmed, 'tag', @samples);
  ok(!$trimmed->need_more_samples('tag'),
    'The trimmed mean ignores the outliers');
  like($trimmed->report('tag'), qr/^Error: \+\/- 0\.0\d+ with 95 confidence$/m,
    'Trimmed error in report');

  # Identical samples, as a coarse clock gives: no division by zero
  my $flat = Benchmark::Timer->new(%args);
  run_samples($flat, 'tag', (0) x 10);
  ok(!$flat->need_more_samples('tag'), 'Identical zero samples are enough');

  # any_need_more_samples
  my $t = Benchmark::Timer->new(%args);
  ok($t->any_need_more_samples('a', 'b'), 'Unstarted tags need samples');
  run_samples($t, 'a', (1) x 10);
  run_samples($t, 'b', (1, 2) x 5);
  ok($t->any_need_more_samples, 'One tag still needs samples');
  run_samples($t, 'b', (1.5) x 200);
  ok(!$t->any_need_more_samples('a', 'b'), 'No tag needs samples');
}

#-----------------------------------------------------------------------------------------------------------------------
# Clock resolution

foreach my $measure ('wall', 'cpu')
{
  my $resolution = Benchmark::Timer::_clock_resolution($measure);
  ok($resolution > 0 && $resolution <= 0.1,
    "Resolution of the $measure clock ($resolution s) is plausible");
}

{
  no warnings 'redefine';
  local *Benchmark::Timer::_clock_resolution = sub { 0.01 };

  my @warnings;
  local $SIG{__WARN__} = sub { push @warnings, shift };

  my $t = Benchmark::Timer->new(measure => 'cpu');
  run_samples($t, 'short', (0, 0.01, 0.02) x 3);
  is(scalar @warnings, 0, 'No resolution warning before 10 trials');
  run_samples($t, 'short', (0.01) x 5);
  is(scalar @warnings, 1, 'One resolution warning for short trials');
  like($warnings[0], qr/^Trials of short are shorter than 100 ticks of the cpu clock \(10ms per tick\)/,
    'Resolution warning text');

  $t->report('short');
  is(scalar @warnings, 1, 'The warning is given once per tag');

  run_samples($t, 'long', (1, 2) x 10);
  $t->report('long');
  is(scalar @warnings, 1, 'No resolution warning for long trials');

  $t = Benchmark::Timer->new(measure => 'cpu');
  run_samples($t, 'few', 0.01, 0.02);
  $t->report('few');
  is(scalar @warnings, 2, 'report() checks tags with fewer than 10 trials');
}

#-----------------------------------------------------------------------------------------------------------------------
# _timestr rounds before choosing a format (GitHub issue 4: perls built
# with long doubles turned 30s into 30.000s)

is(Benchmark::Timer::_timestr(30 + 1e-12), '30s', '_timestr just above 30s');
is(Benchmark::Timer::_timestr(30 - 1e-12), '30s', '_timestr just below 30s');
is(Benchmark::Timer::_timestr(0.03 + 1e-15), '30ms',
  '_timestr just above 30ms');
is(Benchmark::Timer::_timestr(0.03 - 1e-15), '30ms',
  '_timestr just below 30ms');
is(Benchmark::Timer::_timestr(1.5), '1.500s', '_timestr keeps decimals');
is(Benchmark::Timer::_timestr(0.0125), '12.500ms',
  '_timestr keeps decimals for ms');
is(Benchmark::Timer::_timestr((0.000013 + 0.000017) / 2), '15us',
  '_timestr rounds microseconds');

#-----------------------------------------------------------------------------------------------------------------------
# batch_size

foreach my $bad (undef, '', 0, -1, 1.5, 'x')
{
  eval { Benchmark::Timer->new(batch_size => $bad) };
  like($@, qr/argument batch_size/,
    'Bad batch_size ' . (defined $bad ? "'$bad'" : 'undef'));
}

{
  no warnings 'redefine';
  local *Benchmark::Timer::_clock_resolution = sub { 0.01 };

  my @warnings;
  local $SIG{__WARN__} = sub { push @warnings, shift };

  my $t = Benchmark::Timer->new(measure => 'cpu', batch_size => 100);
  run_samples($t, 'tag', (2, 4) x 5);
  is($t->result('tag'), 0.03, 'result() is per iteration');
  is_deeply(scalar $t->data('tag'), [ (0.02, 0.04) x 5 ],
    'data() is per iteration');
  like($t->report('tag'),
    qr/^10 trials of 100 iterations of tag \(30s total\), 30ms\/iteration\n$/,
    'report() with batch_size');
  is(scalar @warnings, 0,
    'Resolution check uses the whole trial, not the time per iteration');

  $t = Benchmark::Timer->new(measure => 'cpu', batch_size => 10);
  run_samples($t, 'short', (0.05) x 10);
  like($warnings[0], qr/pass the number of times as batch_size/,
    'The resolution warning suggests batch_size');

  $t = Benchmark::Timer->new(measure => 'cpu', batch_size => 4);
  run_samples($t, 'one', 2);
  like($t->report('one'),
    qr/^1 trial of 4 iterations of one \(2s total\), 500ms\/iteration\n$/,
    'report() of one trial with batch_size');
}

done_testing();
