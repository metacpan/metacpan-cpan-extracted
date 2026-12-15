package Benchmark::Timer;

use 5.008001;
use strict;
use warnings;

use Carp;
use Time::HiRes;

our $VERSION = '0.7401';

#-----------------------------------------------------------------------------------------------------------------------

# Check the trials of a tag against the clock's resolution after this many
use constant RESOLUTION_SAMPLES => 10;

# Warn if the median trial is shorter than this many clock ticks, since rounding to the clock's resolution then
# distorts it by more than about 1%
use constant RESOLUTION_TICKS => 100;

#-----------------------------------------------------------------------------------------------------------------------

# A timer is an array, indexed by these fields. reset() describes each one.
use constant {
  BEFORE     => 0,
  ELAPSED    => 1,
  LASTTAG    => 2,
  TAGS       => 3,
  SKIP       => 4,
  MINIMUM    => 5,
  SKIPCOUNT  => 6,
  CONFIDENCE => 7,
  ERROR      => 8,
  MEASURE    => 9,
  TRIM       => 10,
  CHECKED    => 11,
  BATCH      => 12,
};

#-----------------------------------------------------------------------------------------------------------------------

# The wall clock reads CLOCK_MONOTONIC where Time::HiRes has it, since changes to the system time don't affect it
my $MONOTONIC = eval { my $id = Time::HiRes::CLOCK_MONOTONIC(); Time::HiRes::clock_gettime($id); $id };

# Otherwise it reads the time of day, counted from this second so that a double keeps its microseconds
my $EPOCH = time;

#-----------------------------------------------------------------------------------------------------------------------

sub new
{
  my $class = shift;

  my $self = bless [], $class;

  return $self->reset(@_);
}

#-----------------------------------------------------------------------------------------------------------------------

sub reset
{
  my $self = shift;
  my %args = @_;

  $self->[BEFORE] = {};         # Start times of each tag's trials
  $self->[ELAPSED] = {};        # Elapsed seconds of each tag's trials
  $self->[LASTTAG] = undef;     # The tag of the last start()
  $self->[TAGS] = [];           # The tags, in the order first seen
  $self->[SKIP] = 0;            # How many trials of each tag to skip
  $self->[MINIMUM] = 1;         # The minimum number of trials to run
  $self->[SKIPCOUNT] = {};      # How many trials of each tag are left to skip, plus one while skipping
  $self->[CONFIDENCE] = undef;  # Confidence percentage, or undef for no statistics
  $self->[ERROR] = undef;       # Allowable error percentage
  $self->[MEASURE] = 'wall';    # What to measure: 'wall' or 'cpu'
  $self->[TRIM] = 0;            # Fraction of the trials trimmed from each end
  $self->[CHECKED] = {};        # Tags checked against the clock's resolution
  $self->[BATCH] = 1;           # Iterations timed by each trial

  if (exists $args{'skip'})
  {
    croak "argument skip must be a non-negative integer" unless defined $args{'skip'} && $args{'skip'} =~ /^\d+$/;

    $self->[SKIP] = delete $args{'skip'};
  }

  if (exists $args{'minimum'})
  {
    croak "argument minimum must be a non-negative integer"
      unless defined $args{'minimum'} && $args{'minimum'} =~ /^\d+$/;

    $self->[MINIMUM] = delete $args{'minimum'};
  }

  if (exists $args{'measure'})
  {
    croak "argument measure must be 'wall' or 'cpu'"
      unless defined $args{'measure'} && $args{'measure'} =~ /^(?:wall|cpu)$/;

    $self->[MEASURE] = delete $args{'measure'};
  }

  if (exists $args{'batch_size'})
  {
    croak "argument batch_size must be a positive integer"
      unless defined $args{'batch_size'} && $args{'batch_size'} =~ /^\d+$/ && $args{'batch_size'} > 0;

    $self->[BATCH] = delete $args{'batch_size'};
  }

  if (exists $args{'trim'})
  {
    croak "argument trim must be a number from 0 up to (but not including) 0.5"
      unless defined $args{'trim'} && $args{'trim'} =~ /^(?:\d+\.?\d*|\.\d+)$/ && $args{'trim'} < 0.5;

    $self->[TRIM] = delete $args{'trim'};
  }

  foreach my $name ('confidence', 'error')
  {
    croak "argument $name must be a number greater than 0 and less than 100"
      if exists $args{$name} && !_is_percentage($args{$name});
  }

  croak "you must specify both confidence and error" if exists $args{'confidence'} != exists $args{'error'};

  if (exists $args{'confidence'})
  {
    # Load it only here, so that timing without confidence and error doesn't need it
    croak "confidence and error need the Statistics::Distributions module, which isn't installed"
      unless eval { require Statistics::Distributions };

    $self->[CONFIDENCE] = delete $args{'confidence'};
    $self->[ERROR] = delete $args{'error'};
  }

  carp "skipping unknown arguments" if %args;

  return $self;
}

#-----------------------------------------------------------------------------------------------------------------------

# Read the clock as late as possible, so that as little of start() as possible is timed
sub start
{
  my $self = shift;
  my $tag = $self->_tag(shift);

  $self->[LASTTAG] = $tag;

  if (!exists $self->[SKIPCOUNT]{$tag})
  {
    push @{$self->[TAGS]}, $tag;
    $self->[SKIPCOUNT]{$tag} = $self->[SKIP] + 1;
  }

  if ($self->[SKIPCOUNT]{$tag} > 1)
  {
    $self->[SKIPCOUNT]{$tag}--;
    return;
  }

  $self->[SKIPCOUNT]{$tag} = 0;
  push @{$self->[BEFORE]{$tag}}, $self->[MEASURE] eq 'cpu' ? _cpu_time() : _wall_time();

  return;
}

#-----------------------------------------------------------------------------------------------------------------------

sub stop
{
  my $self = shift;

  # Read the clock first, so that as little of stop() as possible is timed
  my $after = $self->[MEASURE] eq 'cpu' ? _cpu_time() : _wall_time();

  my $tag = $self->_tag(shift);

  croak "must call \$t->start(\$tag) before \$t->stop(\$tag)" unless exists $self->[SKIPCOUNT]{$tag};

  return if $self->[SKIPCOUNT]{$tag} > 0;

  my $i = exists $self->[ELAPSED]{$tag} ? scalar @{$self->[ELAPSED]{$tag}} : 0;
  my $before = $self->[BEFORE]{$tag}[$i];

  croak "timer out of sync" unless defined $before;

  my $elapsed = $after - $before;
  $elapsed /= $self->[BATCH] if $self->[BATCH] > 1;

  push @{$self->[ELAPSED]{$tag}}, $elapsed;

  $self->_check_resolution($tag) if $i + 1 == RESOLUTION_SAMPLES;

  return $elapsed;
}

#-----------------------------------------------------------------------------------------------------------------------

sub need_more_samples
{
  my $self = shift;
  my $tag = $self->_tag(shift);

  croak "You must set the confidence and error in order to use need_more_samples" unless defined $self->[CONFIDENCE];

  # In case this function is called before any trials are run
  return 1 if !exists $self->[ELAPSED]{$tag} || @{$self->[ELAPSED]{$tag}} < $self->[MINIMUM];

  my ($mean, $delta) = $self->_estimate($tag);

  # Too few samples (after trimming) to estimate the error
  return 1 unless defined $delta;

  # Every sample was the same, e.g. below the clock's resolution
  return 0 if $delta == 0;

  return 1 if $mean <= 0;

  return $delta / $mean * 100 > $self->[ERROR];
}

#-----------------------------------------------------------------------------------------------------------------------

sub any_need_more_samples
{
  my $self = shift;
  my @tags = @_ ? @_ : @{$self->[TAGS]};

  return 1 unless @tags;

  foreach my $tag (@tags)
  {
    return 1 if $self->need_more_samples($tag);
  }

  return 0;
}

#-----------------------------------------------------------------------------------------------------------------------

sub report
{
  my $self = shift;
  my $tag = $self->_tag(shift);

  if (!exists $self->[ELAPSED]{$tag})
  {
    carp "tag $tag has no finished trials";
    return undef;  ## no critic (ProhibitExplicitReturnUndef)
  }

  return $self->_report($tag);
}

#-----------------------------------------------------------------------------------------------------------------------

sub reports
{
  my $self = shift;

  if (wantarray)
  {
    my @reports;

    foreach my $tag (@{$self->[TAGS]})
    {
      push @reports, $tag;
      push @reports, $self->report($tag);
    }

    return @reports;
  }

  my $report = '';

  foreach my $tag (@{$self->[TAGS]})
  {
    my $tag_report = $self->report($tag);
    $report .= $tag_report if defined $tag_report;
  }

  return $report;
}

#-----------------------------------------------------------------------------------------------------------------------

sub _report
{
  my $self = shift;
  my $tag = shift;

  $self->_check_resolution($tag);

  my @times = @{$self->[ELAPSED]{$tag}};
  my $n = scalar @times;

  my $total = 0;
  $total += $_ foreach @times;

  my $batch = $self->[BATCH];

  my $report = sprintf("%s of %s (%s total)",
                       $n == 1 ? '1 trial' : "$n trials",
                       $batch > 1 ? "$batch iterations of $tag" : $tag,
                       _timestr($total * $batch));

  if ($n > 1 || $batch > 1)
  {
    $report .= sprintf(", %s/%s", _timestr($self->result($tag)), $batch > 1 ? 'iteration' : 'trial');
    $report .= sprintf(" (%s%% trimmed mean)", $self->[TRIM] * 100) if $self->[TRIM] && $n > 1;
  }

  $report .= "\n";

  if (defined $self->[CONFIDENCE])
  {
    my (undef, $delta) = $self->_estimate($tag);
    $delta = 0 unless defined $delta;

    $report .= sprintf("Error: +/- %.5f with %s confidence\n", $delta, $self->[CONFIDENCE]);
  }

  return $report;
}

#-----------------------------------------------------------------------------------------------------------------------

sub result
{
  my $self = shift;
  my $tag = $self->_tag(shift);

  if (!exists $self->[ELAPSED]{$tag})
  {
    carp "tag $tag has no finished trials";
    return undef;  ## no critic (ProhibitExplicitReturnUndef)
  }

  return (_trimmed_stats($self->[ELAPSED]{$tag}, $self->[TRIM]))[0];
}

#-----------------------------------------------------------------------------------------------------------------------

sub results
{
  my $self = shift;

  my @results;

  foreach my $tag (@{$self->[TAGS]})
  {
    push @results, $tag;
    push @results, $self->result($tag);
  }

  return wantarray ? @results : \@results;
}

#-----------------------------------------------------------------------------------------------------------------------

sub data
{
  my $self = shift;
  my $tag = shift;

  my @results;

  if (defined $tag && $tag ne '')
  {
    @results = @{$self->[ELAPSED]{$tag}} if exists $self->[ELAPSED]{$tag};
  }
  else
  {
    @results = map { ($_ => $self->[ELAPSED]{$_} || []) } @{$self->[TAGS]};
  }

  return wantarray ? @results : \@results;
}

#-----------------------------------------------------------------------------------------------------------------------

# The tag to use for a method called with $tag: $tag itself, or else the tag of the last start(), or else '_default'
sub _tag
{
  my $self = shift;
  my $tag = shift;

  return $tag if defined $tag && $tag ne '';
  return $self->[LASTTAG] if defined $self->[LASTTAG];
  return '_default';
}

#-----------------------------------------------------------------------------------------------------------------------

# True if $value is a number greater than 0 and less than 100
sub _is_percentage
{
  my $value = shift;

  return (defined $value && $value =~ /^(?:\d+\.?\d*|\.\d+)$/ && $value > 0 && $value < 100) ? 1 : 0;
}

#-----------------------------------------------------------------------------------------------------------------------

# The elapsed real time in seconds, from an arbitrary starting point. The tests replace this sub to script the clock.
sub _wall_time
{
  return _wall_seconds();
}

#-----------------------------------------------------------------------------------------------------------------------

# The wall clock itself, kept apart from _wall_time() so that the tests can replace _wall_time() without affecting
# _clock_resolution()
sub _wall_seconds
{
  return Time::HiRes::clock_gettime($MONOTONIC) if defined $MONOTONIC;

  my ($seconds, $microseconds) = Time::HiRes::gettimeofday();

  return $seconds - $EPOCH + $microseconds / 1_000_000;
}

#-----------------------------------------------------------------------------------------------------------------------

# The CPU time (user and system) used so far by this process and by the child processes it has waited for. The tests
# replace this sub to script the clock.
sub _cpu_time
{
  return _cpu_seconds();
}

#-----------------------------------------------------------------------------------------------------------------------

# The CPU clock itself, kept apart from _cpu_time() so that the tests can replace _cpu_time() without affecting
# _clock_resolution()
sub _cpu_seconds
{
  my ($user, $system, $child_user, $child_system) = times;

  return $user + $system + $child_user + $child_system;
}

#-----------------------------------------------------------------------------------------------------------------------

{
  # The resolution of each clock, measured once per process
  my %resolution;

  # The smallest step, in seconds, of the clock used for $measure ('wall' or 'cpu'), found by reading the clock until
  # it changes. Returns 0 if the clock doesn't move.
  sub _clock_resolution
  {
    my $measure = shift;

    return $resolution{$measure} if exists $resolution{$measure};

    # Don't spin forever on a clock that never moves
    my $deadline = time + 2;
    my $step = 0;

    if ($measure eq 'cpu')
    {
      my $start = _cpu_seconds();
      my $next;

      do { $next = _cpu_seconds() } while $next == $start && time < $deadline;

      $step = $next - $start;
    }
    else
    {
      # A fine clock can move more than one step while it is read, so take the smallest of several steps
      foreach (1 .. 10)
      {
        my $start = _wall_seconds();
        my $next;

        do { $next = _wall_seconds() } while $next == $start && time < $deadline;

        my $this_step = $next - $start;
        $step = $this_step if $this_step > 0 && ($step == 0 || $this_step < $step);
      }
    }

    return $step unless $step > 0;

    return $resolution{$measure} = $step;
  }
}

#-----------------------------------------------------------------------------------------------------------------------

# Warn, once per tag, if the median trial of $tag is only a few ticks of the clock long, since rounding to the clock's
# resolution then distorts the results
sub _check_resolution
{
  my $self = shift;
  my $tag = shift;

  return if $self->[CHECKED]{$tag};
  $self->[CHECKED]{$tag} = 1;

  my @sorted = sort { $a <=> $b } @{$self->[ELAPSED]{$tag}};
  my $median = $sorted[$#sorted / 2];

  my $resolution = _clock_resolution($self->[MEASURE]);
  return unless $resolution > 0;

  # Compare the whole trial, not the time per iteration, with the clock. Allow for floating point error in the
  # division.
  my $ticks = $median * $self->[BATCH] / $resolution;
  return if $ticks >= RESOLUTION_TICKS * (1 - 1e-9);

  my $tick = $resolution >= 0.001 ? sprintf("%gms", $resolution * 1_000) : sprintf("%gus", $resolution * 1_000_000);

  carp sprintf("Trials of %s are shorter than %d ticks of the %s clock (%s per tick), so rounding can distort the "
                 . "results. Run the code several times between start() and stop(), and pass the number of times as "
                 . "batch_size to new()",
               $tag, RESOLUTION_TICKS, $self->[MEASURE], $tick);

  return;
}

#-----------------------------------------------------------------------------------------------------------------------

# Returns the mean (or trimmed mean) of the samples for $tag and the half-width of its confidence interval, from a t
# distribution. The half-width is undef if there are too few samples to compute it.
sub _estimate
{
  my $self = shift;
  my $tag = shift;

  my ($mean, $standard_error, $df) = _trimmed_stats($self->[ELAPSED]{$tag}, $self->[TRIM]);

  return ($mean, undef) unless defined $standard_error;

  my $alpha = (100 - $self->[CONFIDENCE]) / 200;
  my $t_value = abs Statistics::Distributions::tdistr($df, $alpha);

  return ($mean, $t_value * $standard_error);
}

#-----------------------------------------------------------------------------------------------------------------------

# Drops the fraction $trim of the samples from each end and returns the mean of the rest, the standard error of that
# trimmed mean and its degrees of freedom (Tukey and McLaughlin's estimate, from the winsorized variance). The standard
# error and degrees of freedom are undef if fewer than two samples remain.
sub _trimmed_stats
{
  my ($samples, $trim) = @_;

  my $n = @$samples;
  my $g = int($trim * $n);
  my @sorted = $g ? sort { $a <=> $b } @$samples : @$samples;
  my $h = $n - 2 * $g;

  my $total = 0;
  $total += $_ foreach @sorted[$g .. $n - $g - 1];
  my $mean = $total / $h;

  return ($mean) if $h < 2;

  # Winsorize: replace the trimmed samples with the nearest kept ones
  my @winsorized = (($sorted[$g]) x $g, @sorted[$g .. $n - $g - 1], ($sorted[$n - $g - 1]) x $g);

  my $winsorized_mean = 0;
  $winsorized_mean += $_ / $n foreach @winsorized;

  my $sum_of_squares = 0;
  $sum_of_squares += ($_ - $winsorized_mean) ** 2 foreach @winsorized;

  my $standard_error = sqrt($sum_of_squares / ($h * ($h - 1)));

  return ($mean, $standard_error, $h - 1);
}

#-----------------------------------------------------------------------------------------------------------------------

# Formats a number of seconds sensibly: commified whole seconds from 1000 on, then seconds, milliseconds, microseconds
# or nanoseconds
sub _timestr
{
  my $sec = shift;

  return _commify(int $sec) . 's' if $sec >= 1_000;
  return _round3($sec) . 's' if $sec >= 1;
  return _round3($sec * 1_000) . 'ms' if $sec >= 0.001;
  return sprintf('%.0fus', $sec * 1_000_000) if $sec >= 0.000001;
  return sprintf('%.0fns', $sec * 1_000_000_000) if $sec > 0;

  return $sec . 's';
}

#-----------------------------------------------------------------------------------------------------------------------

# Formats $n with three decimals, dropping them when they are all zero. Rounding first keeps tiny floating-point
# errors, such as the ones a perl built with long doubles makes, from showing as "30.000".
sub _round3
{
  my $str = sprintf('%0.3f', shift);
  $str =~ s/\.000$//;

  return $str;
}

#-----------------------------------------------------------------------------------------------------------------------

# Inserts en-US grouping commas into numbers of 1000 or more, so 123456 becomes 123,456. Any fractional part is left
# untouched.
sub _commify
{
  my $num = shift;

  return unless $num =~ /\d/;
  return $num if $num < 1_000;

  my $ip = int $num;
  my ($fp) = ($num =~ /\.(\d+)/);

  $ip =~ s/(\d\d\d)$/,$1/;
  1 while $ip =~ s/(\d)(\d\d\d),/$1,$2,/;

  return $fp ? join('.', $ip, $fp) : $ip;
}

#-----------------------------------------------------------------------------------------------------------------------

1;

=head1 NAME

Benchmark::Timer - Benchmarking with statistical confidence


=head1 SYNOPSIS

  use Benchmark::Timer;

  # Time some code over 1000 trials, ignoring the first one
  my $t = Benchmark::Timer->new(skip => 1);

  for (1 .. 1000)
  {
    $t->start('tag');
    long_running_operation();
    $t->stop('tag');
  }

  print $t->report;

  # Run trials until the mean is within 2% of the true mean, with 97.5%
  # confidence
  $t = Benchmark::Timer->new(skip => 1, confidence => 97.5, error => 2);

  while ($t->need_more_samples('tag'))
  {
    $t->start('tag');
    long_running_operation();
    $t->stop('tag');
  }

  print $t->report;

  # Compare two programs on a busy machine: measure CPU time (including
  # child processes), ignore the slowest and fastest 10% of the trials,
  # and alternate the trials until both means are known well enough
  $t = Benchmark::Timer->new(measure => 'cpu', trim => 0.1, minimum => 10,
                             confidence => 95, error => 2);

  while ($t->any_need_more_samples('old', 'new'))
  {
    foreach my $tag ('old', 'new')
    {
      $t->start($tag);
      system "./$tag-program";
      $t->stop($tag);
    }
  }

  print scalar $t->reports;

=head1 DESCRIPTION

Benchmark::Timer times parts of a program. Wrap the code you want to time in
C<start()> and C<stop()> calls, with a tag naming it, and ask for a report.
Each start/stop pair is one trial, and a report gives the number of trials,
their total and their mean.

Because you place the calls yourself, you can time code where it runs, in
the middle of a real program and with its real data, rather than handing a
code reference to a benchmarking function. You can time several tags at
once, nest them, and alternate their trials, so that anything that changes
during the run, like the machine's load or CPU speed, affects them all
alike.

Give C<new()> a confidence and an error, and C<need_more_samples()> tells
you when you have run enough trials for the mean to be that accurate, using
a t distribution. Other options skip the first trials while caches warm up,
measure CPU time instead of wall time, drop outliers with a trimmed mean,
and divide by the number of runs when each trial runs the code several
times. The module warns if the trials are too short for the clock to time
well.

=head1 METHODS

In all of the following methods, C<$tag> refers to the user-supplied name of
the code being timed. Unless otherwise specified, $tag defaults to the tag of
the last call to C<start()>, or "_default" if C<start()> was not previously
called with a tag.

=over 4

=item $t = Benchmark::Timer->new( [options] );

Constructor for the Benchmark::Timer object; returns a reference to a
timer object. Takes the following named arguments:

=over 4

=item skip

The number of trials (if any) to skip before recording timing information.

=item minimum

The minimum number of trials to run.

=item error

A percentage between 0 and 100 which indicates how much error you are willing
to tolerate in the average time measured by the benchmark.  For example, a
value of 1 means that you want the reported average time to be within 1% of
the real average time. C<need_more_samples()> will use this value to determine
when it is okay to stop collecting data.

If you specify an error you must also specify a confidence.

=item confidence

A percentage between 0 and 100 which indicates how confident you want to be in
the error measured by the benchmark. For example, a value of 97.5 means that
you want to be 97.5% confident that the real average time is within the error
margin you have specified. C<need_more_samples()> will use this value to
compute the estimated error for the collected data, so that it can determine
when it is okay to stop.

If you specify a confidence you must also specify an error.

Confidence and error need the L<Statistics::Distributions> module. Without
it, C<new()> croaks when you give them, and everything else works.

=item batch_size

The number of times your code runs between each C<start()> and C<stop()>,
1 by default. Each trial's elapsed time is divided by it, so that
C<stop()>, C<result()>, C<results()>, C<data()>, C<need_more_samples()> and
the per-iteration time in C<report()> are all per run of your code.

Use it when your code is too quick to time once: if one run is near the
clock's resolution, run it 100 or 1000 times per trial and set batch_size to
match. Benchmark::Timer warns when the trials are too short for the clock.

=item measure

What to measure: C<'wall'> (the default) for elapsed real time, or
C<'cpu'> for the CPU time (user plus system) used by this
process and by the child processes it has waited for, from Perl's C<times>.

CPU time is not affected by other programs competing for the machine or by
time spent waiting, so it is more stable than wall time on a busy machine.
But it counts nothing while your code waits for disk or network, and its
resolution is coarse (often 1/100 of a second), so the trials you time
should take much longer than that: if the thing you are timing is quick,
run it many times per trial and set batch_size. A child's CPU time is counted only once
the child has been waited for (as C<system> and backticks do). Perl on
Windows doesn't report the CPU time of child processes.

Wall time comes from the system's monotonic clock where L<Time::HiRes>
supports one, so that changes to the system time, such as those made by NTP,
don't distort it.

=item trim

The fraction of trials, from 0 up to (but not including) 0.5, to drop from
each end of the sorted timings before averaging. For example, a value of 0.1
ignores the fastest 10% and the slowest 10% of the trials. The default is 0,
which keeps every trial. If you are not sure what to choose, 0.2 is the
amount most often recommended in the robust statistics literature.

A few slow outliers, such as a trial interrupted by another program, can
pull the plain mean up and widen its error a lot, so that
C<need_more_samples()> asks for many more samples. A trimmed mean is far less
sensitive to them. When trim is set, C<result()>, C<results()> and
C<report()> give the trimmed mean, and C<need_more_samples()> and
C<report()> use its error, estimated from the winsorized variance (Tukey and
McLaughlin) with a t distribution on the remaining trials' degrees of
freedom. C<data()> still returns every trial.

Trimming needs timings that are well above the clock's resolution. If most
trials read as 0 and a few as one tick, the plain mean is still about
right, but trimming drops the ticks and biases the mean low.

=back

=item $t->reset;

Reset the timer object to the pristine state it started in.
Erase all memory of tags and any previously accumulated timings.
Returns a reference to the timer object. It takes the same arguments
the constructor takes.

=item $t->start($tag);

Record the current time so that when C<stop()> is called, we can calculate an
elapsed time. 

=item $t->stop($tag);

Record timing information. If $tag is supplied, it must correspond to one
given to a previously called C<start()> call. It returns the elapsed time in
seconds.  C<stop()> croaks if the timer gets out of sync (e.g. the number
of C<start()>s does not match the number of C<stop()>s.)

At the tenth trial of a tag (or in C<report()>, if there were fewer), it
warns once if the median trial is shorter than 100 ticks of the clock,
since rounding to the clock's resolution then distorts the results by more
than about 1%. Use the batch_size option to avoid that.

With the batch_size option, it returns the time per iteration: the
elapsed time divided by batch_size.

=item $t->need_more_samples($tag);

Compute the estimated error in the average of the data collected thus far, and
return true if that error exceeds the user-specified error. If a $tag is
supplied, it must correspond to one given to a previously called C<start()>
call. It croaks if the timer was created without confidence and error.

This routine assumes that the data are normally distributed. If they have
outliers, consider the trim option of the constructor.

=item $t->any_need_more_samples(@tags);

Returns true if C<need_more_samples()> is true for any of @tags, which is
handy when you alternate trials of several tags in one loop. A tag that has
not been started yet needs samples. With no @tags, it checks every tag
started so far, and returns true if there are none.

=item $t->report($tag);

Returns a string containing a simple report on the collected timings for $tag.
This report contains the number of trials run, the total time taken, and, if
more than one trial was run, the average time needed to run one trial and
error information.  C<report()> will complain (via a warning) and return
undef if the tag has no finished trials.

=item $t->reports;

In a scalar context, returns a string containing a simple report on the
collected timings for all tags. The report is a concatenation of the
individual tag reports, in the original tag order. In list context, returns
a hash keyed by tag and containing reports for each tag. The return value is
actually an array, so that the original tag order is preserved if you assign
to an array instead of a hash. C<reports()> will complain (via a warning) if a
tag has no finished trials, and leave it out of the string or give it an undef
report in the list.

=item $t->result($tag);

Return the time it took for $tag to elapse, or the mean time it took for $tag
to elapse once, if $tag was used to time code more than once. With the trim
option, the mean is the trimmed mean. C<result()> will
complain (via a warning) and return undef if the tag has no finished trials.

=item $t->results;

Returns the timing data as a hash keyed on tags where each value is
the time it took to run that code, or the average time it took,
if that code ran more than once. In scalar context it returns a reference
to that hash. The return value is actually an array, so that the original
tag order is preserved if you assign to an array instead of a hash. A tag
with no finished trials has an undef value.

=item $t->data($tag), $t->data;

These methods are useful if you want to recover the full internal timing
data to roll your own reports.

If called with a $tag, returns the raw timing data for that $tag as
an array (or a reference to an array if called in scalar context). This is
useful for feeding to something like the Statistics::Descriptive package.

If called with no arguments, returns the raw timing data as a hash keyed
on tags, where the values of the hash are lists of timings for that
code. In scalar context, it returns a reference to that hash. As with
C<results()>, the data is internally represented as an array so you can
recover the original tag order by assigning to an array instead of a hash.

=back

=head1 OUTPUT AND WARNINGS

Benchmark::Timer never prints. C<report()>, C<reports()>, C<result()> and
C<results()> return their text or numbers, so you can send them anywhere: to
a log, a web page, or a file. For example, under mod_perl:

  $r->log->info($t->report);

The module's only other output is its warnings (a tag that is still
running, too short a trial for the clock, a bad argument to C<new()>), which
it gives with C<carp>. Catch them with C<$SIG{__WARN__}> to send them to the
same place:

  local $SIG{__WARN__} = sub { $r->log->warn(@_) };

=head1 BUGS

Benchmarking is an inherently futile activity, fraught with uncertainty
not dissimilar to that experienced in quantum mechanics. But things are a
little better if you apply statistics.

Please report bugs and suggestions at
L<https://github.com/coppit/benchmark-timer/issues>.

=head1 LICENSE

This code is distributed under the GNU General Public License (GPL) Version 2.
See the file LICENSE in the distribution for details.

=head1 AUTHOR

The original code (written before April 20, 2001) was written by Andrew Ho
E<lt>andrew@zeuscat.comE<gt>, and is copyright (c) 2000-2001 Andrew Ho.
Versions up to 0.5 are distributed under the same terms as Perl.

Maintenance of this module is now being done by David Coppit
E<lt>david@coppit.orgE<gt>.

=head1 ALTERNATIVES

=over 4

=item L<Benchmark>

Comes with perl. C<timethese()> and C<cmpthese()> run code references a fixed
number of times, or for a given CPU time, and compare their rates. It has no
error estimate, and it times whole code references rather than parts of a
running program. Use it for quick comparisons of small snippets.

=item L<Dumbbench>

Runs code references, Perl code strings or external commands until the
result reaches a target precision, rejects outliers by their distance from
the median, and subtracts the overhead of an empty run. It measures wall
time only, and runs each benchmark in turn rather than alternating them. It
is the closest match on CPAN, and a good choice for benchmarking separate
snippets or commands rigorously.

=item hyperfine

A command line tool, not a Perl module, that times shell commands with
warmup runs, outlier warnings, and wall, user and system times. It is the
usual choice today for comparing whole programs, if you don't need the
comparisons alternated or to stop at a given confidence.

=item L<Time::HiRes>

What you get without a module: read C<Time::HiRes::time()> or
C<clock_gettime()> before and after, and subtract. Enough for timing one
thing once.

=back

Benchmark::Timer remains useful when you want to time code in place, in a
running program, when you want the trials of several tags alternated, or
when you want CPU time including child processes.

=head1 SEE ALSO

L<Benchmark::Timer::Compare>, which runs versions of some code in turn until
the difference between them is clear.

L<Benchmark>, L<Dumbbench>, L<Time::HiRes>, L<Statistics::Descriptive>

=cut
