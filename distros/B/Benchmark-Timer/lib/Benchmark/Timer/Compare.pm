package Benchmark::Timer::Compare;

use 5.008001;
use strict;
use warnings;

use Carp;
use Exporter;
use List::Util qw(shuffle);
use Benchmark::Timer;

our $VERSION = '0.7400';

our @ISA = ('Exporter');
our @EXPORT_OK = ('compare');

#-----------------------------------------------------------------------------------------------------------------------

# Each version's bar in chart() shows this much confidence in its mean. Two such bars that just stop overlapping show
# about 95% confidence that the means differ, when the two are about as noisy as each other.
use constant BAR_CONFIDENCE => 84;

# batch_size => 'auto' makes each trial last at least this many ticks of the clock (as Benchmark::Timer asks), this many
# times the overhead of timing a trial, and this many seconds, up to this many runs. It measures the overhead this many
# times.
use constant {
  CALIBRATION_TICKS     => 100,
  CALIBRATION_OVERHEADS => 100,
  CALIBRATION_FLOOR     => 0.001,
  CALIBRATION_MAXIMUM   => 1_000_000_000,
  CALIBRATION_SAMPLES   => 21,
};

#-----------------------------------------------------------------------------------------------------------------------

sub compare
{
  my $code = shift;
  my %args = @_;

  croak "compare() needs a hash of labels and code references" unless ref $code eq 'HASH';

  foreach my $label (sort keys %$code)
  {
    croak "the code for $label must be a code reference" unless ref $code->{$label} eq 'CODE';
  }

  my $auto = exists $args{'batch_size'} && defined $args{'batch_size'} && $args{'batch_size'} eq 'auto';
  $args{'batch_size'} = {map { $_ => 1 } keys %$code} if $auto;

  my $self = __PACKAGE__->new(labels => [sort keys %$code], %args);

  $self->_calibrate($code) if $auto;

  while (defined(my $label = $self->next_label))
  {
    my $sub = $code->{$label};
    my $batch = $self->{'batch_size'}{$label};

    $self->start($label);
    $sub->() foreach 1 .. $batch;
    $self->stop($label);
  }

  return $self;
}

#-----------------------------------------------------------------------------------------------------------------------

sub new
{
  my $class = shift;
  my %args = @_;

  my $self = bless {
    labels           => [],     # The labels of the versions, the baseline included
    baseline         => undef,  # The label that the others are compared with
    variants         => [],     # The labels other than the baseline
    confidence       => 95,     # Confidence, in percent, of the reported ranges
    looks_confidence => 99.99,  # Confidence, in percent, needed to report that a difference looks real
    precision        => 20,     # Widest allowed range of a real difference, in percent of the difference
    same_within      => 1,      # Largest difference, in percent, that counts as the same
    minimum          => 10,     # Trials of each version kept before any comparison is made
    max_time         => undef,  # Seconds to run before giving up, or undef for no limit
    max_trials       => undef,  # Trials to run before giving up, or undef for no limit
    paired           => 0,      # True to compare the versions' trials round by round
    batch_size       => {},     # Runs of the code in each trial of each label
    trim             => 0,      # Fraction of the trials trimmed from each end
    on_update        => undef,  # Called after every trial
    on_change        => undef,  # Called when a comparison's state changes
    timers           => {},     # The Benchmark::Timer of each label, which takes its measurements
    timer_args       => {},     # The arguments for the timers
    queue            => [],     # The labels to run next, in order
    trials           => 0,      # Trials run, skipped ones included
    start_time       => undef,  # When the first trial was asked for
    elapsed          => 0,      # Seconds since then, as of the last trial
    finished         => 0,      # True once every comparison has an answer
    results          => {},     # Each variant's comparison with the baseline; see result()
  }, $class;

  my $labels = delete $args{'labels'};

  croak "argument labels must be a list of at least two labels" unless ref $labels eq 'ARRAY' && @$labels >= 2;

  my %seen;
  foreach my $label (@$labels)
  {
    croak "every label must be a non-empty string" unless defined $label && !ref $label && $label ne '';
    croak "label $label appears more than once" if $seen{$label}++;
  }

  $self->{'labels'} = [@$labels];

  my $baseline = delete $args{'baseline'};

  croak "argument baseline must be one of the labels" unless defined $baseline && $seen{$baseline};

  $self->{'baseline'} = $baseline;
  $self->{'variants'} = [grep { $_ ne $baseline } @$labels];

  foreach my $name ('confidence', 'looks_confidence', 'precision')
  {
    next unless exists $args{$name};

    my $value = _percentage(delete $args{$name});
    croak "argument $name must be a percentage greater than 0 and less than 100" unless defined $value;

    $self->{$name} = $value;
  }

  if (exists $args{'same_within'})
  {
    my $value = delete $args{'same_within'};
    my $percentage = defined $value && $value =~ /^0+(?:\.0*)?%?$/ ? 0 : _percentage($value);
    croak "argument same_within must be a percentage from 0 up to (but not including) 100"
      unless defined $percentage;

    $self->{'same_within'} = $percentage;
  }

  if (exists $args{'minimum'})
  {
    my $value = delete $args{'minimum'};
    croak "argument minimum must be a positive integer"
      unless defined $value && $value =~ /^\d+$/ && $value >= 1;

    $self->{'minimum'} = $value;
  }

  if (exists $args{'max_time'})
  {
    my $value = delete $args{'max_time'};
    croak "argument max_time must be a positive number of seconds, or undef for no limit"
      if defined $value && !($value =~ /^(?:\d+\.?\d*|\.\d+)$/ && $value > 0);

    $self->{'max_time'} = $value;
  }

  if (exists $args{'max_trials'})
  {
    my $value = delete $args{'max_trials'};
    croak "argument max_trials must be a positive integer, or undef for no limit"
      if defined $value && !($value =~ /^\d+$/ && $value > 0);

    $self->{'max_trials'} = $value;
  }

  $self->{'paired'} = delete $args{'paired'} ? 1 : 0 if exists $args{'paired'};

  foreach my $name ('on_update', 'on_change')
  {
    next unless exists $args{$name};

    my $value = delete $args{$name};
    croak "argument $name must be a code reference" if defined $value && ref $value ne 'CODE';

    $self->{$name} = $value;
  }

  my %batch = map { $_ => 1 } @$labels;

  if (exists $args{'batch_size'})
  {
    my $value = delete $args{'batch_size'};

    croak "batch_size => 'auto' works only with compare(), which runs the code itself"
      if defined $value && $value eq 'auto';

    if (ref $value eq 'HASH')
    {
      foreach my $label (keys %$value)
      {
        croak "batch_size names $label, which isn't one of the labels" unless $seen{$label};
        $batch{$label} = $value->{$label};
      }
    }
    else
    {
      $batch{$_} = $value foreach @$labels;
    }
  }

  # The timers check the arguments that they take themselves
  my %timer_args;
  foreach my $name ('skip', 'measure', 'trim')
  {
    $timer_args{$name} = delete $args{$name} if exists $args{$name};
  }

  $self->{'timer_args'} = \%timer_args;
  $self->{'trim'} = $timer_args{'trim'} if exists $timer_args{'trim'};

  foreach my $label (@$labels)
  {
    $self->{'timers'}{$label} = Benchmark::Timer->new(%timer_args, batch_size => $batch{$label});
    $self->{'batch_size'}{$label} = $batch{$label};
  }

  croak "comparing needs the Statistics::Distributions module, which isn't installed"
    unless eval { require Statistics::Distributions };

  carp "skipping unknown arguments" if %args;

  foreach my $variant (@{$self->{'variants'}})
  {
    $self->{'results'}{$variant} = {
      state  => 'collecting',
      ratio  => undef,
      low    => undef,
      high   => undef,
      trials => 0,
      baseline_trials => 0,
    };
  }

  return $self;
}

#-----------------------------------------------------------------------------------------------------------------------

sub next_label
{
  my $self = shift;

  return undef if $self->{'finished'};  ## no critic (ProhibitExplicitReturnUndef)

  $self->{'start_time'} = _now() unless defined $self->{'start_time'};
  $self->{'elapsed'} = _now() - $self->{'start_time'};

  if ($self->_out_of_budget)
  {
    $self->_give_up;
    return undef;  ## no critic (ProhibitExplicitReturnUndef)
  }

  $self->_plan_next unless @{$self->{'queue'}};

  return shift @{$self->{'queue'}};
}

#-----------------------------------------------------------------------------------------------------------------------

sub start
{
  my $self = shift;
  my $label = shift;

  croak "unknown label " . (defined $label ? $label : 'undef') unless $self->_is_label($label);

  $self->{'timers'}{$label}->start($label);

  return;
}

#-----------------------------------------------------------------------------------------------------------------------

sub stop
{
  my $self = shift;
  my $label = shift;

  croak "unknown label " . (defined $label ? $label : 'undef') unless $self->_is_label($label);

  my $elapsed = $self->{'timers'}{$label}->stop($label);

  $self->{'trials'}++;
  $self->{'elapsed'} = _now() - $self->{'start_time'} if defined $self->{'start_time'};

  if (defined $elapsed)
  {
    my @variants = $label eq $self->{'baseline'} ? @{$self->{'variants'}} : ($label);
    $self->_update($_) foreach @variants;

    $self->{'finished'} = 1 unless grep { !_is_settled($self->{'results'}{$_}{'state'}) } @{$self->{'variants'}};
  }

  $self->{'on_update'}->($self) if $self->{'on_update'};

  return $elapsed;
}

#-----------------------------------------------------------------------------------------------------------------------

sub finished
{
  my $self = shift;

  return $self->{'finished'};
}

#-----------------------------------------------------------------------------------------------------------------------

sub result
{
  my $self = shift;
  my $variant = shift;

  croak "result() needs one of the labels other than the baseline"
    unless defined $variant && exists $self->{'results'}{$variant};

  return %{$self->{'results'}{$variant}};
}

#-----------------------------------------------------------------------------------------------------------------------

sub timer
{
  my $self = shift;
  my $label = shift;

  croak "unknown label " . (defined $label ? $label : 'undef') unless $self->_is_label($label);

  return $self->{'timers'}{$label};
}

#-----------------------------------------------------------------------------------------------------------------------

sub batch_size
{
  my $self = shift;
  my $label = shift;

  croak "unknown label " . (defined $label ? $label : 'undef') unless $self->_is_label($label);

  return $self->{'batch_size'}{$label};
}

#-----------------------------------------------------------------------------------------------------------------------

sub summary
{
  my $self = shift;

  my $summary = '';

  foreach my $variant (@{$self->{'variants'}})
  {
    my %result = $self->result($variant);

    $summary .= sprintf("%s, after %d and %d trials\n", $self->describe($variant),
                        @result{'trials', 'baseline_trials'});
  }

  my $ranges = grep { defined $self->{'results'}{$_}{'ratio'} } @{$self->{'variants'}};

  $summary .= "Ranges are $self->{'confidence'}% confidence intervals.\n" if $ranges;

  return $summary;
}

#-----------------------------------------------------------------------------------------------------------------------

sub describe
{
  my $self = shift;
  my $variant = shift;

  my %result = $self->result($variant);
  my $baseline = $self->{'baseline'};
  my $state = $result{'state'};

  return "$variant vs $baseline: measuring" if !defined $result{'ratio'};

  # A settled result leads with the estimate, and gives its range after it
  return _difference_sentence($variant, 'is', $baseline, @result{'ratio', 'low', 'high'}) if $state eq 'different';

  return sprintf("%s is the same as %s, within %s%% (%s)", $variant, $baseline, $self->{'same_within'},
                 _range_text(@result{'low', 'high'}))
    if $state eq 'same';

  # An open one gives the range so far, with a word for how sure it is
  return _range_sentence($variant, 'seems', $baseline, @result{'low', 'high'}) if $state eq 'looks';

  my $range = _range_sentence($variant, 'may be', $baseline, @result{'low', 'high'});

  return sprintf("%s (gave up after %s)", $range, _clock($self->{'elapsed'})) if $state eq 'inconclusive';
  return $range;
}

#-----------------------------------------------------------------------------------------------------------------------

sub chart
{
  my $self = shift;
  my %args = @_;

  my $width = exists $args{'width'} ? $args{'width'} : 30;
  croak "argument width must be an integer of at least 10" unless defined $width && $width =~ /^\d+$/ && $width >= 10;

  my $alpha = (100 - BAR_CONFIDENCE) / 200;
  my (%bar, $left, $right);

  foreach my $label (@{$self->{'labels'}})
  {
    my @times = $self->_samples($label);
    next unless @times;

    my ($mean, $standard_error, $df) = Benchmark::Timer::_trimmed_stats(\@times, $self->{'trim'});

    my $half_width = 0;
    $half_width = abs(Statistics::Distributions::tdistr($df, $alpha)) * $standard_error if defined $standard_error;

    $bar{$label} = [$mean - $half_width, $mean, $mean + $half_width];

    $left = $bar{$label}[0] if !defined $left || $bar{$label}[0] < $left;
    $right = $bar{$label}[2] if !defined $right || $bar{$label}[2] > $right;
  }

  return '' unless %bar;

  my $name_width = 0;
  foreach my $label (@{$self->{'labels'}})
  {
    my $name = $label eq $self->{'baseline'} ? "$label (base)" : $label;
    $name_width = length $name if length $name > $name_width;
  }

  my $span = $right - $left;
  my $column = sub { $span > 0 ? int(($_[0] - $left) / $span * ($width - 1) + 0.5) : int($width / 2) };

  my $chart = '';

  foreach my $label (@{$self->{'labels'}})
  {
    next unless $bar{$label};

    my ($low, $mean, $high) = map { $column->($_) } @{$bar{$label}};

    # Keep the brackets of a narrow bar visible on either side of its mean, nudging the mean off the edge if need be
    $mean = 1 if $mean == 0;
    $mean = $width - 2 if $mean == $width - 1;
    $low = $mean - 1 if $low >= $mean;
    $high = $mean + 1 if $high <= $mean;

    my @line = (' ') x $width;
    $line[$_] = '-' foreach $low .. $high;
    $line[$low] = '[';
    $line[$high] = ']';
    $line[$mean] = '*';

    my $name = $label eq $self->{'baseline'} ? "$label (base)" : $label;

    $chart .= sprintf("%-*s %s %s n=%d\n", $name_width, $name, join('', @line), _times(@{$bar{$label}}[0, 2]),
                      $self->_count($label));
  }

  return $chart;
}

#-----------------------------------------------------------------------------------------------------------------------

# For batch_size => 'auto': runs the code of each label untimed, more times at each try, until they take at least
# CALIBRATION_TICKS ticks of the clock and CALIBRATION_OVERHEADS times the overhead of timing a trial, and makes that
# the label's batch size. The runs also warm up caches.
sub _calibrate
{
  my $self = shift;
  my $code = shift;

  my $measure = exists $self->{'timer_args'}{'measure'} ? $self->{'timer_args'}{'measure'} : 'wall';
  my $clock = $measure eq 'cpu' ? \&Benchmark::Timer::_cpu_time : \&Benchmark::Timer::_wall_time;

  # The overhead of timing an empty trial, the median of several. Its trials are meant to be too short, so don't warn.
  my @overheads;
  {
    local $SIG{'__WARN__'} = sub { };

    my $timer = Benchmark::Timer->new(measure => $measure);
    foreach (1 .. CALIBRATION_SAMPLES)
    {
      $timer->start('empty');
      $timer->stop('empty');
    }
    @overheads = sort { $a <=> $b } $timer->data('empty');
  }
  my $overhead = $overheads[$#overheads / 2];

  my $resolution = Benchmark::Timer::_clock_resolution($measure);

  my $target = CALIBRATION_TICKS * $resolution;
  $target = CALIBRATION_OVERHEADS * $overhead if CALIBRATION_OVERHEADS * $overhead > $target;
  $target = CALIBRATION_FLOOR if $target < CALIBRATION_FLOOR;

  foreach my $label (@{$self->{'labels'}})
  {
    my $sub = $code->{$label};
    my $runs = 1;

    while (1)
    {
      my $before = $clock->();
      $sub->() foreach 1 .. $runs;
      my $elapsed = $clock->() - $before;

      last if $elapsed >= $target || $runs >= CALIBRATION_MAXIMUM;

      # Jump most of the way when there is a usable measurement, and never more than 100 times
      my $factor = $elapsed > 0 ? 1.2 * $target / $elapsed : 100;
      $factor = 2 if $factor < 2;
      $factor = 100 if $factor > 100;

      $runs = int($runs * $factor + 0.5);
      $runs = CALIBRATION_MAXIMUM if $runs > CALIBRATION_MAXIMUM;
    }

    $self->{'batch_size'}{$label} = $runs;
    $self->{'timers'}{$label} = Benchmark::Timer->new(%{$self->{'timer_args'}}, batch_size => $runs);
  }

  return;
}

#-----------------------------------------------------------------------------------------------------------------------

# True if $label is one of the labels being compared
sub _is_label
{
  my $self = shift;
  my $label = shift;

  return defined $label && grep { $_ eq $label } @{$self->{'labels'}};
}

#-----------------------------------------------------------------------------------------------------------------------

# True if a comparison in $state needs no more trials
sub _is_settled
{
  my $state = shift;

  return $state eq 'different' || $state eq 'same' || $state eq 'inconclusive';
}

#-----------------------------------------------------------------------------------------------------------------------

# The variants whose comparison with the baseline still needs trials
sub _open_variants
{
  my $self = shift;

  return grep { !_is_settled($self->{'results'}{$_}{'state'}) } @{$self->{'variants'}};
}

#-----------------------------------------------------------------------------------------------------------------------

# True if the time or the trials allowed have run out
sub _out_of_budget
{
  my $self = shift;

  return 1 if defined $self->{'max_time'} && $self->{'elapsed'} >= $self->{'max_time'};
  return 1 if defined $self->{'max_trials'} && $self->{'trials'} >= $self->{'max_trials'};
  return 0;
}

#-----------------------------------------------------------------------------------------------------------------------

# Marks every open comparison inconclusive and finishes
sub _give_up
{
  my $self = shift;

  $self->_set_state($_, 'inconclusive') foreach $self->_open_variants;

  $self->{'finished'} = 1;

  return;
}

#-----------------------------------------------------------------------------------------------------------------------

# Fills the queue of labels to run. Until every version has its minimum number of trials (and at least 2), and always
# when the trials are paired, each round runs every version still needed once, in a random order so that the order
# can't favour one. After that it runs the version whose next trial most narrows the open comparisons.
sub _plan_next
{
  my $self = shift;

  my @open = $self->_open_variants;
  my @needed = ($self->{'baseline'}, @open);

  # The spread of a version's times, which the allocation below needs, takes 2 trials
  my $minimum = $self->{'minimum'} < 2 ? 2 : $self->{'minimum'};

  if ($self->{'paired'} || grep { $self->_count($_) < $minimum } @needed)
  {
    @{$self->{'queue'}} = shuffle(@needed);
    return;
  }

  # Neyman's allocation, with the cost of a trial: the trials of each version should be in proportion to the spread
  # of its times (relative to its mean) divided by the square root of the time a trial takes. A version shared by
  # several open comparisons, the baseline, counts once for each. Run the version furthest behind its share.
  #
  # The cost counts relative to the slowest version, and no less than 1% of it, so that a cheap version runs at most
  # 10 times as many trials for being cheap: each trial also costs this module some bookkeeping.
  my (%count, %weight, %mean, %spread);
  foreach my $label (@needed)
  {
    $count{$label} = $self->_count($label);

    my ($mean, $standard_error) = Benchmark::Timer::_trimmed_stats([$self->_samples($label)], $self->{'trim'});

    $mean{$label} = $mean;
    $spread{$label} = defined $standard_error && $mean > 0 ? $standard_error / $mean * sqrt $count{$label} : 0;
  }

  my ($slowest) = sort { $b <=> $a } values %mean;

  foreach my $label (@needed)
  {
    my $cost = $slowest > 0 ? $mean{$label} / $slowest : 1;
    $cost = 0.01 if $cost < 0.01;

    my $comparisons = $label eq $self->{'baseline'} ? scalar @open : 1;

    $weight{$label} = $spread{$label} * sqrt($comparisons / $cost);
  }

  # A version whose times don't vary has a weight of 0, and runs only when every version's does
  my $behind = sub { $weight{$_[0]} > 0 ? $count{$_[0]} / $weight{$_[0]} : 9**9**9 };

  my ($best) = sort { $behind->($a) <=> $behind->($b) || $count{$a} <=> $count{$b} } shuffle(@needed);

  @{$self->{'queue'}} = ($best);

  return;
}

#-----------------------------------------------------------------------------------------------------------------------

# The number of trials of $label kept so far
sub _count
{
  my $self = shift;
  my $label = shift;

  my @times = $self->_samples($label);

  return scalar @times;
}

#-----------------------------------------------------------------------------------------------------------------------

# The kept times of $label's trials, per run of the code
sub _samples
{
  my $self = shift;
  my $label = shift;

  return $self->{'timers'}{$label}->data($label);
}

#-----------------------------------------------------------------------------------------------------------------------

# Recomputes the comparison of $variant with the baseline, unless it has already settled
sub _update
{
  my $self = shift;
  my $variant = shift;

  my $result = $self->{'results'}{$variant};

  return if _is_settled($result->{'state'});

  $result->{'trials'} = $self->_count($variant);
  $result->{'baseline_trials'} = $self->_count($self->{'baseline'});

  my ($difference, $standard_error, $df) = $self->_difference($variant);

  return unless defined $difference;

  # Each comparison is held to a higher confidence when there are several, so that all of them hold together with
  # the confidence asked for (Bonferroni's correction)
  my $comparisons = scalar @{$self->{'variants'}};

  my ($low, $high) = _interval($difference, $standard_error, $df, $self->{'confidence'}, $comparisons);
  my ($looks_low, $looks_high)
    = _interval($difference, $standard_error, $df, $self->{'looks_confidence'}, $comparisons);

  $result->{'ratio'} = exp $difference;
  $result->{'low'} = exp $low;
  $result->{'high'} = exp $high;

  my $same = log(1 + $self->{'same_within'} / 100);

  my $state;

  # The half-width of the log of the ratio may be precision percent of the log of the ratio. For small differences
  # that is about precision percent of the difference; for huge ones it is a fraction of the orders of magnitude, so
  # that they settle quickly
  if (($low > 0 || $high < 0) && ($high - $low) / 2 <= $self->{'precision'} / 100 * abs $difference)
  {
    $state = 'different';
  }
  elsif ($low > -$same && $high < $same)
  {
    $state = 'same';
  }
  elsif ($looks_low > 0 || $looks_high < 0 || $result->{'state'} eq 'looks')
  {
    # Once announced, a difference that looks real stays announced until the comparison settles
    $state = 'looks';
  }
  else
  {
    $state = 'undecided';
  }

  $self->_set_state($variant, $state);

  return;
}

#-----------------------------------------------------------------------------------------------------------------------

# Sets the state of $variant's comparison, and reports a change to on_change
sub _set_state
{
  my $self = shift;
  my $variant = shift;
  my $state = shift;

  my $result = $self->{'results'}{$variant};

  return if $result->{'state'} eq $state;

  $result->{'state'} = $state;

  $self->{'on_change'}->($self, $variant, $state) if $self->{'on_change'};

  return;
}

#-----------------------------------------------------------------------------------------------------------------------

# Returns the log of the ratio of $variant's mean time to the baseline's, its standard error and its degrees of
# freedom, or nothing if there are too few trials to estimate them
sub _difference
{
  my $self = shift;
  my $variant = shift;

  my @base = $self->_samples($self->{'baseline'});
  my @times = $self->_samples($variant);

  my $minimum = $self->{'minimum'};

  return if @base < $minimum || @times < $minimum;

  my $trim = $self->{'trim'};

  if ($self->{'paired'})
  {
    my $n = @base < @times ? scalar @base : scalar @times;

    return if grep { $_ <= 0 } @base[0 .. $n - 1], @times[0 .. $n - 1];

    my @logs = map { log($times[$_] / $base[$_]) } 0 .. $n - 1;
    my ($mean, $standard_error, $df) = Benchmark::Timer::_trimmed_stats(\@logs, $trim);

    return unless defined $standard_error;
    return ($mean, $standard_error, $df);
  }

  my ($base_mean, $base_error, $base_df) = Benchmark::Timer::_trimmed_stats(\@base, $trim);
  my ($mean, $error, $df) = Benchmark::Timer::_trimmed_stats(\@times, $trim);

  return unless defined $base_error && defined $error && $base_mean > 0 && $mean > 0;

  # The variance of the log of each mean is about its squared relative standard error
  my $base_variance = ($base_error / $base_mean) ** 2;
  my $variance = ($error / $mean) ** 2;
  my $total = $base_variance + $variance;

  # Welch and Satterthwaite's degrees of freedom
  my $combined_df = $total > 0 ? $total ** 2 / ($base_variance ** 2 / $base_df + $variance ** 2 / $df) : $base_df + $df;

  return (log($mean / $base_mean), sqrt $total, $combined_df);
}

#-----------------------------------------------------------------------------------------------------------------------

# The two-sided interval around $estimate with $confidence percent confidence, shared among $comparisons comparisons
sub _interval
{
  my ($estimate, $standard_error, $df, $confidence, $comparisons) = @_;

  return ($estimate, $estimate) if $standard_error == 0;

  my $alpha = (100 - $confidence) / 200 / $comparisons;

  # Statistics::Distributions takes whole degrees of freedom; rounding down is the cautious way
  my $whole_df = int $df;
  $whole_df = 1 if $whole_df < 1;

  my $half_width = abs(Statistics::Distributions::tdistr($whole_df, $alpha)) * $standard_error;

  return ($estimate - $half_width, $estimate + $half_width);
}

#-----------------------------------------------------------------------------------------------------------------------

# Describes a ratio of times (variant / baseline) known to differ from 1, and its range, such as "new is 12% faster
# than old (9.5-14%)", with $verb in place of "is"
sub _difference_sentence
{
  my ($variant, $verb, $baseline, $ratio, $low, $high) = @_;

  return sprintf("%s %s %sx faster than %s (%s-%sx)", $variant, $verb, _factor(1 / $ratio), $baseline,
                 _factor(1 / $high), _factor(1 / $low))
    if $ratio <= 0.5;

  return sprintf("%s %s %s%% faster than %s (%s-%s%%)", $variant, $verb, _percent(1 - $ratio), $baseline,
                 _percent(1 - $high), _percent(1 - $low))
    if $ratio < 1;

  return sprintf("%s %s %sx slower than %s (%s-%sx)", $variant, $verb, _factor($ratio), $baseline, _factor($low),
                 _factor($high))
    if $ratio >= 2;

  return sprintf("%s %s %s%% slower than %s (%s-%s%%)", $variant, $verb, _percent($ratio - 1), $baseline,
                 _percent($low - 1), _percent($high - 1));
}

#-----------------------------------------------------------------------------------------------------------------------

# Describes a range of ratios of times (variant / baseline), which may include 1, such as "new seems 6.1-12% slower
# than old", with $verb in place of "seems"
sub _range_sentence
{
  my ($variant, $verb, $baseline, $low, $high) = @_;

  return "$variant $verb " . _range_text($low, $high) . " than $baseline";
}

#-----------------------------------------------------------------------------------------------------------------------

# Describes a range of ratios of times (variant / baseline), such as "6.1-12% slower" or "0.4% faster to 0.8% slower"
sub _range_text
{
  my ($low, $high) = @_;

  return _factor(1 / $high) . '-' . _factor(1 / $low) . 'x faster' if $high <= 0.5;
  return _factor($low) . '-' . _factor($high) . 'x slower' if $low >= 2;
  return _percent(1 - $high) . '-' . _percent(1 - $low) . '% faster' if $high < 1;
  return _percent($low - 1) . '-' . _percent($high - 1) . '% slower' if $low > 1;
  return _percent(1 - $low) . '% faster to ' . _percent($high - 1) . '% slower';
}

#-----------------------------------------------------------------------------------------------------------------------

# Formats a fraction as a percentage: one decimal under 10%, none from there
sub _percent
{
  my $fraction = shift;

  my $percent = $fraction * 100;

  return sprintf($percent < 9.95 ? '%.1f' : '%.0f', $percent);
}

#-----------------------------------------------------------------------------------------------------------------------

# Formats a factor such as 3.1 for "3.1x faster"
sub _factor
{
  my $factor = shift;

  return sprintf('%.1f', $factor) if $factor < 9.95;
  return _significant($factor);
}

#-----------------------------------------------------------------------------------------------------------------------

# Formats a range of times in one unit, to three significant figures, such as "26.2-27.0ms"
sub _times
{
  my ($low, $high) = @_;

  $low = 0 if $low < 0;

  my ($scale, $unit) = $high >= 1 ? (1, 's') : $high >= 0.001 ? (1_000, 'ms') : $high >= 0.000001 ? (1_000_000, 'us')
                     : (1_000_000_000, 'ns');

  return _significant($low * $scale) . '-' . _significant($high * $scale) . $unit;
}

#-----------------------------------------------------------------------------------------------------------------------

# Formats a number to three significant figures, without an exponent, and with commas from 1,000 on
sub _significant
{
  my $number = shift;

  if ($number >= 1000)
  {
    my $unit = 10 ** (int(log($number) / log(10) + 1e-9) - 2);
    return Benchmark::Timer::_commify(sprintf('%.0f', $number / $unit) * $unit);
  }

  return sprintf('%.0f', $number) if $number >= 100;
  return sprintf('%.1f', $number) if $number >= 10;
  return sprintf('%.2f', $number);
}

#-----------------------------------------------------------------------------------------------------------------------

# Formats seconds as minutes and seconds, such as "5:00"
sub _clock
{
  my $seconds = int(shift() + 0.5);

  return sprintf("%d:%02d", int($seconds / 60), $seconds % 60);
}

#-----------------------------------------------------------------------------------------------------------------------

# Returns a percentage given as a number or as a string ending in "%", if it is greater than 0 and less than 100.
# Otherwise returns undef.
sub _percentage
{
  my $value = shift;

  my $number = defined $value && !ref $value ? $value : '';
  $number =~ s/%$//;

  return ($number =~ /^(?:\d+\.?\d*|\.\d+)$/ && $number > 0 && $number < 100) ? $number : undef;
}

#-----------------------------------------------------------------------------------------------------------------------

# The elapsed real time in seconds, used for max_time. The tests replace this sub to script the clock.
sub _now
{
  return Benchmark::Timer::_wall_seconds();
}

#-----------------------------------------------------------------------------------------------------------------------

1;

=head1 NAME

Benchmark::Timer::Compare - Compare the speed of code until the difference is clear

=head1 SYNOPSIS

  use Benchmark::Timer::Compare qw(compare);

  # Let compare() run the code, and watch the comparison as it goes
  my $comparison = compare(
    {
      old => sub { old_version() },
      new => sub { new_version() },
    },
    baseline   => 'old',
    batch_size => 'auto',
    on_update  => sub { print "\e[H\e[J", $_[0]->chart, "\n" },
    on_change  => sub { print $_[0]->describe($_[1]), "\n" },
  );

  print $comparison->summary;

  # Prints, for example:
  #   new is 29% faster than old (24-34%), after 11 and 13 trials
  #   Ranges are 95% confidence intervals.

  # Or run the trials yourself, quietly, in the order next_label() asks for
  my $compare = Benchmark::Timer::Compare->new(
    labels   => ['old', 'new'],
    baseline => 'old',
    measure  => 'cpu',
    max_time => 180,
  );

  while (defined(my $label = $compare->next_label))
  {
    $compare->start($label);
    system "./$label-program";
    $compare->stop($label);
  }

  print $compare->summary;

=head1 DESCRIPTION

Benchmark::Timer::Compare times two or more versions of some code and
compares each with a baseline. Rather than running a fixed number of trials,
or running until each version's own time is known to some precision, it keeps
going only until the I<difference> is clear:

=over 4

=item *

A version that turns out much faster or slower settles quickly: a 30%
difference only needs to be known to about +/- 6%.

=item *

Versions that take about the same time settle once it is clear that they are
within C<same_within> percent (1% by default) of each other.

=item *

A difference close to that line, which is neither clearly real nor clearly
negligible, takes the longest. Set C<max_time> or C<max_trials> to stop it
and report it as undecided, with its range.

=back

It takes the measurements with L<Benchmark::Timer>, so it measures wall or
CPU time, skips warm-up trials, trims outliers and divides by a batch size
the same way.

The versions take turns, so that anything that changes during the run, like
the machine's load or CPU speed, affects them all alike. After each version
has C<minimum> trials, the trials are shared out in proportion to how much
each version's times vary, and inversely to the square root of how long a
trial takes (Neyman's allocation), so that a steady or slow version isn't
run more than it needs. Being quick earns a version at most 10 times the
trials. (With C<paired>, every version runs once per round
instead.)

=head2 Two ways to run a comparison

B<compare() runs the loop.> Give C<compare()> a code reference per version
and it runs them, as many times as it takes, and returns when every
comparison has settled. Its callbacks are how you watch it: C<on_update>
runs after every trial, and C<on_change> whenever a comparison changes
state. To show the progress as it happens, redraw the chart after each
trial and print each change:

  my $comparison = compare(\%code, baseline => 'old', batch_size => 'auto',
    on_update => sub { print "\e[H\e[J", $_[0]->chart, "\n" },
    on_change => sub { print $_[0]->describe($_[1]), "\n" });

While it runs, the screen shows the 84% interval of each version's time
(two bars that don't overlap mean a difference at about 95%), and the
changes scroll by:

  new        [-*--]                         694-751ms n=6
  old (base)                    [----*----] 0.93-1.06s n=6

  new seems 25-36% faster than old
  new is 29% faster than old (24-34%)

To print only the final results as they settle, which is what a script that
makes several comparisons usually wants, keep C<on_change> to the settled
states:

  on_change => sub
  {
    my ($compare, $variant, $state) = @_;
    print $compare->describe($variant), "\n"
      if $state eq 'different' || $state eq 'same' || $state eq 'inconclusive';
  },

B<You run the loop.> Use C<new()> when the code can't be a code reference,
such as timing a program or a request where it already runs, or when you
want to do other work between trials. Ask C<next_label()> which version to
run next, time it with C<start()> and C<stop()>, and stop when it returns
undef. Nothing is printed unless you print it: check C<finished()>,
C<result()> or C<describe()> whenever it suits you, and print C<summary()>
at the end:

  my $compare = Benchmark::Timer::Compare->new(labels => ['old', 'new'],
    baseline => 'old', max_time => 180);

  while (defined(my $label = $compare->next_label))
  {
    $compare->start($label);
    run_program($label);
    $compare->stop($label);
  }

  print $compare->summary;

C<new()> takes the same C<on_update> and C<on_change> callbacks, so the
loop you run can be as chatty as C<compare()>'s, and C<compare()> without
callbacks is as quiet as your own loop. The difference is only who runs the
code. C<< batch_size => 'auto' >> needs C<compare()>, because it runs the
code to calibrate; in your own loop, run the code C<batch_size> times
between C<start()> and C<stop()>.

=head2 How a comparison settles

For each version the module estimates the ratio of its mean time to the
baseline's, with a confidence interval (from the trimmed means, their
standard errors and Welch's t test, or with C<paired> from the trimmed mean
of the per-round ratios). After every trial each open comparison is in one of
these states:

=over 4

=item collecting

Either version has fewer than C<minimum> trials.

=item undecided

The interval still includes "no difference".

=item looks

The difference has shown up at C<looks_confidence> (99.99% by default).
This is an early, tentative report. It needs a high bar because it is
checked after every trial: in simulations of identical versions, a 95% bar
announced a difference at some point in about a third of the runs, 99.9% in
2%, and 99.99% in none of 400.

=item different (settled)

The interval excludes "no difference", and its half-width is at most
C<precision> percent of the difference. With the default of 20%, the
smallest plausible difference is at least two thirds of the largest.

=item same (settled)

The whole interval is within C<same_within> percent.

=item inconclusive (settled)

C<max_time> or C<max_trials> ran out first.

=back

When there are several variants, each interval is widened so that all of them
hold together with the confidence asked for (Bonferroni's correction).

=head1 FUNCTIONS

=over 4

=item $compare = compare(\%code, baseline => $label, [options]);

Runs each code reference in turn, as C<next_label()> chooses, until every
comparison settles, and returns the C<Benchmark::Timer::Compare> object.
Each trial runs the code C<batch_size> times. Takes the options of C<new()>
except C<labels>, and also C<< batch_size => 'auto' >>: before the trials,
it runs each version's code untimed, more times at each try, until the runs
take at least 100 ticks of the clock, 100 times the overhead of timing a
trial, and 1 ms. That becomes the version's batch size, so a quick version
runs many times per trial and a slow one once. Not exported by default.

=back

=head1 METHODS

=over 4

=item $compare = Benchmark::Timer::Compare->new(labels => \@labels, baseline => $label, [options]);

Makes a comparison of the versions named by C<labels>, each compared with
C<baseline>, which must be one of them. The options:

=over 4

=item confidence

The confidence of the reported ranges, as a percentage. Defaults to 95.

=item precision

How wide the range of a real difference may be, as a percentage of the
difference. Defaults to 20: a 30% difference settles once it is known to
+/- 6%.

=item same_within

The largest difference, as a percentage, that counts as no difference.
Defaults to 1. 0 turns it off, so versions that take the same time run until
C<max_time> or C<max_trials>.

=item looks_confidence

The confidence needed to report that a difference looks real before it
settles. Defaults to 99.99.

=item max_time

The seconds to run before giving up on the open comparisons. Defaults to
undef, no limit.

=item max_trials

The trials, of all versions together, to run before giving up. Defaults to
undef, no limit.

=item minimum

The trials of each version kept before comparing. Defaults to 10. It can
be as low as 1, to let the statistics alone decide: a comparison still needs
2 kept trials of each version to estimate their spread, and with so few
trials its interval is wide (Student's t with 1 degree of freedom), so only
a large difference settles that early.

=item paired

If true, every version runs once in each round, and the comparison uses the
ratio of the times within each round. That cancels slow drift in the
machine's speed, but runs a steady version as often as a noisy one.
Defaults to false.

=item batch_size

The runs of the code in each trial, by which the times are divided: a
number for every version, or a hash of numbers by label. Defaults to 1. See
also C<< batch_size => 'auto' >> in C<compare()>.

=item skip, measure, trim

As for L<Benchmark::Timer>. Note that C<trim> defaults to 0 there too; 0.2
makes the comparison robust to occasional slow trials.

=item on_update

A code reference called with the object after every trial, such as to draw
C<chart()>.

=item on_change

A code reference called with the object, a variant's label and its new state
whenever a comparison changes state, such as to print C<describe()> for it.

=back

=item $label = $compare->next_label;

The label of the version to run next, or undef once every comparison has
settled. Time it with C<start()> and C<stop()>.

=item $compare->start($label);

=item $compare->stop($label);

Times one trial of $label, like the methods of L<Benchmark::Timer>.
C<stop()> returns the elapsed time, or undef for a skipped trial.

=item $compare->finished;

True once every comparison has settled.

=item %result = $compare->result($variant);

The comparison of $variant with the baseline: C<state> (see above),
C<ratio> (the variant's time divided by the baseline's), C<low> and C<high>
(the confidence interval of the ratio), and C<trials> and
C<baseline_trials> (the kept trials of the variant and of the baseline).
The ratio and range are undef until there are enough trials.

=item $text = $compare->describe($variant);

A short sentence about the comparison of $variant with the baseline. Its
verb says how sure it is:

  new vs old: measuring                         (before minimum trials)
  new may be 7.2% faster to 39% slower than old  (undecided)
  new seems 6.1-12% slower than old             (looks)
  new is 9.0% slower than old (7.6-10%)         (different)
  new is the same as old, within 1% (0.3% faster to 0.5% slower)   (same)
  new may be 0.3-1.3% faster than old (gave up after 3:00)   (inconclusive)

Percentages are of time: "12% faster" means it takes 12% less time.
Differences of 2x or more are given as "3.1x faster" or "2.3x slower".

=item $text = $compare->summary;

C<describe()> for every variant, one per line, with its trials and the
baseline's, and a line saying how confident the ranges are.

=item $text = $compare->chart( [width => $columns] );

A bar for each version, showing its mean time (C<*>) and an 84% confidence
interval of it (C<[--]>), on a common scale:

  old (base)                  [--*-] 2.48-2.56s n=17
  new        [-*-]                   1.70-1.76s n=11

Each line ends with the interval and the number of trials kept. Bars that
don't overlap mean about 95% confidence that the two differ. The bars are
C<width> columns wide, 30 by default.

=item $timer = $compare->timer($label);

The L<Benchmark::Timer> that takes the measurements of $label, under the tag
$label.

=item $runs = $compare->batch_size($label);

The runs of $label's code in each trial.

=back

=head1 PREREQUISITES

L<Statistics::Distributions>, which L<Benchmark::Timer> itself needs only
for its confidence and error options.

=head1 SEE ALSO

L<Benchmark::Timer>, L<Benchmark>, L<Dumbbench>

=head1 AUTHOR

David Coppit E<lt>david@coppit.orgE<gt>

=head1 LICENSE

This code is distributed under the GNU General Public License (GPL) Version 2.
See the file LICENSE in the distribution for details.

=cut
