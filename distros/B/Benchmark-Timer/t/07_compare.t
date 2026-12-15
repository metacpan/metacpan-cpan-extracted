use strict;
use warnings;

use Test::More;

use Benchmark::Timer::Compare qw(compare);

plan skip_all => 'Benchmark::Timer::Compare needs Statistics::Distributions'
  unless eval { require Statistics::Distributions };

# The scripted timings below are often short enough to set off the clock resolution warning
$SIG{__WARN__} = sub { warn @_ unless $_[0] =~ /^Trials of / };

#-----------------------------------------------------------------------------------------------------------------------
# A scripted CPU clock, which the code being compared advances, and a scripted clock for max_time

my $clock = 0;

{
  no warnings 'redefine';
  *Benchmark::Timer::_cpu_time = sub { $clock };
  *Benchmark::Timer::Compare::_now = sub { $clock };
}

# Each label has its own random number generator (Park and Miller's, which is exact in a double), so that its times
# don't depend on the order in which the labels run
my %seed;

sub random
{
  my $label = shift;

  $seed{$label} = ($seed{$label} * 16807) % 2147483647;

  return $seed{$label} / 2147483647;
}

# Advances the clock by about $mean seconds, with noise of about $cv times the mean
sub run_noisy
{
  my ($label, $mean, $cv) = @_;

  my $z = -6;
  $z += random($label) foreach 1 .. 12;

  $clock += $mean * (1 + $cv * $z);

  return;
}

sub run_compare
{
  my ($means, $cvs, %args) = @_;

  my $n = 1;
  %seed = map { $_ => 1000 * $n++ } sort keys %$means;

  my %code = map { my $label = $_; ($label => sub { run_noisy($label, $means->{$label}, $cvs->{$label}) }) }
    keys %$means;

  return compare(\%code, measure => 'cpu', max_time => undef, %args);
}

sub state_of
{
  my ($compare, $variant) = @_;

  my %result = $compare->result($variant);

  return $result{'state'};
}

sub count
{
  my ($compare, $label) = @_;

  my @times = $compare->timer($label)->data($label);

  return scalar @times;
}

#-----------------------------------------------------------------------------------------------------------------------
# Argument checking

{
  my @good = (labels => ['old', 'new'], baseline => 'old');

  my @bad = (
    [[labels => ['old'], baseline => 'old'], qr/argument labels/, 'one label'],
    [[labels => ['old', 'old'], baseline => 'old'], qr/more than once/, 'repeated label'],
    [[labels => ['old', ''], baseline => 'old'], qr/non-empty/, 'empty label'],
    [[labels => ['old', 'new'], baseline => 'other'], qr/argument baseline/, 'unknown baseline'],
    [[@good, precision => 0], qr/argument precision/, 'precision 0'],
    [[@good, precision => '100%'], qr/argument precision/, 'precision 100%'],
    [[@good, confidence => 'high'], qr/argument confidence/, 'confidence not a number'],
    [[@good, same_within => -1], qr/argument same_within/, 'negative same_within'],
    [[@good, minimum => 0], qr/argument minimum/, 'minimum 0'],
    [[@good, max_time => 0], qr/argument max_time/, 'max_time 0'],
    [[@good, max_trials => 1.5], qr/argument max_trials/, 'fractional max_trials'],
    [[@good, on_update => 'print'], qr/argument on_update/, 'on_update not code'],
    [[@good, measure => 'cpu time'], qr/argument measure/, 'bad measure, checked by the timer'],
  );

  foreach my $case (@bad)
  {
    my ($args, $error, $name) = @$case;

    eval { Benchmark::Timer::Compare->new(@$args) };
    like($@, $error, "Rejects $name");
  }

  my $compare = eval { Benchmark::Timer::Compare->new(@good, precision => '10%', same_within => 0, max_time => undef) };
  ok(defined $compare && !$@, 'Takes percentages with a % sign, same_within 0 and no max_time');

  eval { $compare->start('other') };
  like($@, qr/unknown label/, 'start() rejects an unknown label');

  eval { compare([sub { 1 }]) };
  like($@, qr/hash of labels/, 'compare() needs a hash');

  eval { compare({old => sub { 1 }, new => 'code'}, baseline => 'old') };
  like($@, qr/must be a code reference/, 'compare() needs code references');
}

#-----------------------------------------------------------------------------------------------------------------------
# A big difference settles quickly, and a smaller one takes more trials

{
  my $big = run_compare({old => 1, new => 0.7}, {old => 0.1, new => 0.1}, baseline => 'old');
  my %big = $big->result('new');

  is($big{'state'}, 'different', 'A 30% difference settles as different');
  ok($big{'low'} < 0.7 && 0.7 < $big{'high'}, 'Its range contains the true ratio');
  ok($big->finished, 'The comparison finished');
  ok(!defined $big->next_label, 'next_label() returns undef once finished');
  like($big->describe('new'), qr/^new is \d+% faster than old \(\d+-\d+%\)$/,
    'It is described as faster, with its range');

  my $small = run_compare({old => 1, new => 0.9}, {old => 0.1, new => 0.1}, baseline => 'old');
  my %small = $small->result('new');

  is($small{'state'}, 'different', 'A 10% difference settles as different');
  cmp_ok($small{'trials'}, '>', 2 * $big{'trials'}, 'A 10% difference needs more trials than a 30% one');
}

#-----------------------------------------------------------------------------------------------------------------------
# The same times settle as the same, within same_within

{
  my $compare = run_compare({old => 1, new => 1}, {old => 0.1, new => 0.1}, baseline => 'old', same_within => 3);
  my %result = $compare->result('new');

  is($result{'state'}, 'same', 'Equal times settle as the same');
  ok($result{'low'} > 1 / 1.03 && $result{'high'} < 1.03, 'Their range is within 3%');
  like($compare->describe('new'), qr/^new is the same as old, within 3% \(\d\.\d% faster to \d\.\d% slower\)$/,
    'They are described as the same');
}

#-----------------------------------------------------------------------------------------------------------------------
# A comparison that can't settle gives up at max_trials or max_time

{
  my $compare = run_compare({old => 1, new => 1.002}, {old => 0.1, new => 0.1}, baseline => 'old',
                            same_within => 0, max_trials => 100);
  my %result = $compare->result('new');

  is($result{'state'}, 'inconclusive', 'A tiny difference with same_within 0 is inconclusive at max_trials');
  is($compare->{'trials'}, 100, 'It stopped at max_trials');
  like($compare->describe('new'), qr/^new may be .* than old \(gave up after \d+:\d\d\)$/,
    'It is described as undecided');
  like($compare->summary, qr/^Ranges are 95% confidence intervals\.$/m, 'An undecided result explains its range');

  $compare = run_compare({old => 1, new => 1.002}, {old => 0.1, new => 0.1}, baseline => 'old',
                         same_within => 0, max_time => 50);
  %result = $compare->result('new');

  is($result{'state'}, 'inconclusive', 'It is inconclusive at max_time too');
  cmp_ok($compare->{'trials'}, '<=', 52, 'It stopped at about max_time');
}

#-----------------------------------------------------------------------------------------------------------------------
# A steady version gets only the trials it needs

{
  my $compare = run_compare({old => 2.5, new => 2.7}, {old => 0, new => 0.37}, baseline => 'old', same_within => 3);

  is(count($compare, 'old'), 10, 'A version with constant times runs only the minimum number of trials');
  cmp_ok(count($compare, 'new'), '>', 100, 'The noisy one runs the rest');
  is(state_of($compare, 'new'), 'different', 'They still settle as different');
}

#-----------------------------------------------------------------------------------------------------------------------
# Paired trials

{
  my $compare = run_compare({old => 1, new => 0.8}, {old => 0.1, new => 0.1}, baseline => 'old', paired => 1);

  is(state_of($compare, 'new'), 'different', 'Paired trials settle a difference');
  is(count($compare, 'old'), count($compare, 'new'), 'Paired trials run every version equally');
}

#-----------------------------------------------------------------------------------------------------------------------
# Several versions, each compared with the baseline, and big factors

{
  my $compare = run_compare({base => 1, fast => 0.3, slow => 2.5, same => 1},
                            {base => 0.05, fast => 0.05, slow => 0.05, same => 0.05},
                            baseline => 'base', same_within => 5);

  my %state = map { $_ => state_of($compare, $_) } 'fast', 'slow', 'same';
  is_deeply(\%state, {fast => 'different', slow => 'different', same => 'same'}, 'Each version settles on its own');

  like($compare->describe('fast'), qr/^fast is 3\.\dx faster than base \(3\.\d-3\.\dx\)$/,
    'A big speedup is a factor');
  like($compare->describe('slow'), qr/^slow is 2\.\dx slower than base \(2\.\d-2\.\dx\)$/,
    'A big slowdown is a factor');

  my $summary = $compare->summary;
  is(scalar(() = $summary =~ /\n/g), 4, 'The summary has a line per version, and one about ranges');

  my $chart = $compare->chart(width => 40);
  like($chart, qr/^base \(base\) +.*\*.*s n=\d+\n/m, 'The chart has a bar for the baseline');
  is(scalar(() = $chart =~ /\n/g), 4, 'The chart has a bar per version');
}

#-----------------------------------------------------------------------------------------------------------------------
# Callbacks and the object interface

{
  %seed = (old => 1, new => 2);

  my ($updates, @changes) = (0);

  my $compare = Benchmark::Timer::Compare->new(
    labels    => ['old', 'new'],
    baseline  => 'old',
    measure   => 'cpu',
    skip      => 1,
    on_update => sub { $updates++ },
    on_change => sub { push @changes, $_[2] },
  );

  my %mean = (old => 1, new => 0.5);

  while (defined(my $label = $compare->next_label))
  {
    $compare->start($label);
    run_noisy($label, $mean{$label}, 0.1);
    $compare->stop($label);
  }

  is($updates, $compare->{'trials'}, 'on_update is called after every trial');
  is($changes[-1], 'different', 'on_change reports the final state');
  is(count($compare, 'old') + count($compare, 'new') + 2, $compare->{'trials'}, 'skip drops the first trials');
}

#-----------------------------------------------------------------------------------------------------------------------
# Wording

{
  my @cases = (
    [0.7, 0.65, 0.75, 'new is 30% faster than old (25-35%)'],
    [0.95, 0.94, 0.96, 'new is 5.0% faster than old (4.0-6.0%)'],
    [1.12, 1.1, 1.14, 'new is 12% slower than old (10-14%)'],
    [0.3, 0.28, 0.32, 'new is 3.3x faster than old (3.1-3.6x)'],
    [2.3, 2.2, 2.4, 'new is 2.3x slower than old (2.2-2.4x)'],
  );

  foreach my $case (@cases)
  {
    my ($ratio, $low, $high, $expected) = @$case;
    is(Benchmark::Timer::Compare::_difference_sentence('new', 'is', 'old', $ratio, $low, $high), $expected, $expected);
  }

  my @ranges = (
    [0.996, 1.008, 'new seems 0.4% faster to 0.8% slower than old'],
    [0.59, 0.88, 'new seems 12-41% faster than old'],
    [1.05, 1.2, 'new seems 5.0-20% slower than old'],
    [0.28, 0.32, 'new seems 3.1-3.6x faster than old'],
    [2.2, 2.4, 'new seems 2.2-2.4x slower than old'],
  );

  foreach my $case (@ranges)
  {
    my ($low, $high, $expected) = @$case;
    is(Benchmark::Timer::Compare::_range_sentence('new', 'seems', 'old', $low, $high), $expected, $expected);
  }
}

#-----------------------------------------------------------------------------------------------------------------------
# Huge differences settle at the minimum, and their numbers stay readable

{
  my $compare = run_compare({quick => 1, slow => 10_000_000}, {quick => 0.3, slow => 0.3}, baseline => 'quick');

  is(state_of($compare, 'slow'), 'different', 'A 10,000,000x difference settles');
  is(count($compare, 'slow'), 10, 'It settles at the minimum number of trials');
  like($compare->describe('slow'), qr/^slow is \d{1,2},\d{3},000x slower than quick \([\d,]+-[\d,]+x\)$/,
    'Its factor is given to three figures, with commas');

  is(Benchmark::Timer::Compare::_significant(20_368_628), '20,400,000', 'Big numbers keep three figures');
  is(Benchmark::Timer::Compare::_significant(12.34), '12.3', 'Small numbers keep three figures');
}

#-----------------------------------------------------------------------------------------------------------------------
# A slow version gets fewer trials than an equally noisy quick one

{
  my $compare = run_compare({quick => 1, slow => 1.5}, {quick => 0.3, slow => 0.3}, baseline => 'quick');

  cmp_ok(count($compare, 'quick'), '>', count($compare, 'slow'), 'The quicker version runs more trials');
}

#-----------------------------------------------------------------------------------------------------------------------
# With a minimum of 1, the statistics decide: a big difference settles after a few trials, and a small one still
# takes many

{
  my $compare = run_compare({old => 1, new => 0.5}, {old => 0.05, new => 0.05}, baseline => 'old', minimum => 1);
  is(state_of($compare, 'new'), 'different', 'Minimum 1: a 2x difference settles');
  my $trials = count($compare, 'new');
  ok($trials >= 2 && $trials < 10, "Minimum 1: it takes fewer trials than the default minimum ($trials)");

  $compare = run_compare({old => 1, new => 0.95}, {old => 0.1, new => 0.1}, baseline => 'old', minimum => 1);
  is(state_of($compare, 'new'), 'different', 'Minimum 1: a 5% difference settles');
  $trials = count($compare, 'new');
  ok($trials >= 10, "Minimum 1: it still takes many trials ($trials)");
}

#-----------------------------------------------------------------------------------------------------------------------
# Batch sizes

{
  my $compare = Benchmark::Timer::Compare->new(labels => ['old', 'new'], baseline => 'old',
    batch_size => {old => 1, new => 50});
  is($compare->batch_size('old'), 1, 'Batch size by label: old');
  is($compare->batch_size('new'), 50, 'Batch size by label: new');

  eval { Benchmark::Timer::Compare->new(labels => ['old', 'new'], baseline => 'old', batch_size => {other => 2}) };
  like($@, qr/isn't one of the labels/, 'Batch size for an unknown label');

  eval { Benchmark::Timer::Compare->new(labels => ['old', 'new'], baseline => 'old', batch_size => 'auto') };
  like($@, qr/only with compare/, 'Automatic batch size needs compare()');
}

# With a clock that ticks every millisecond, a run of 0.1 ms gets a batch of 0.1 s or more, and a run of 1 s gets 1
{
  no warnings 'redefine';
  local *Benchmark::Timer::_clock_resolution = sub { 0.001 };

  my $compare = run_compare({slow => 1, quick => 0.0001}, {slow => 0.05, quick => 0.05}, baseline => 'slow',
    batch_size => 'auto');

  is($compare->batch_size('slow'), 1, 'Automatic batch size of a slow version');
  my $quick = $compare->batch_size('quick');
  ok($quick >= 1000 && $quick <= 1500, "Automatic batch size of a quick version ($quick)");
  is(state_of($compare, 'quick'), 'different', 'Automatic batch sizes still compare per run');
  my %result = $compare->result('quick');
  ok($result{'ratio'} > 0.00008 && $result{'ratio'} < 0.00012, "Ratio per run, not per batch ($result{'ratio'})");
}

done_testing();
