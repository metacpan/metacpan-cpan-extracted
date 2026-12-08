package Benchmark::Timer;

use 5.008001;
use strict;
use warnings;

use Carp;
use Time::HiRes qw( gettimeofday tv_interval );

our $VERSION = '0.7300';

use constant BEFORE     => 0;
use constant ELAPSED    => 1;
use constant LASTTAG    => 2;
use constant TAGS       => 3;
use constant SKIP       => 4;
use constant MINIMUM    => 5;
use constant SKIPCOUNT  => 6;
use constant CONFIDENCE => 7;
use constant ERROR      => 8;
use constant STAT       => 9;
use constant MEASURE    => 10;
use constant TRIM       => 11;
use constant CHECKED    => 12;
use constant BATCH      => 13;

# Check the trials of a tag against the clock's resolution after this many
use constant RESOLUTION_SAMPLES => 10;

# Warn if the median trial is shorter than this many clock ticks, since
# rounding to the clock's resolution then distorts it by more than about 1%
use constant RESOLUTION_TICKS => 100;

# ------------------------------------------------------------------------
# Constructor

sub new {
    my $class = shift;
    my $self = [];
    bless $self, $class;
    return $self->reset(@_);
}


# ------------------------------------------------------------------------
# Public methods

sub reset {
    my $self = shift;
    my %args = @_;

    $self->[BEFORE] = {};          # start time storage
    $self->[ELAPSED] = {};         # elapsed fractional seconds
    $self->[LASTTAG] = undef;      # what the last tag was
    $self->[TAGS] = [];            # keep list of tags in order seen
    $self->[SKIP] = 0;             # how many samples to skip
    $self->[MINIMUM] = 1;          # the minimum number of trails to run
    $self->[SKIPCOUNT] = {};       # trial skip storage
    delete $self->[CONFIDENCE];    # confidence factor
    delete $self->[ERROR];         # allowable error
    delete $self->[STAT];          # stat objects for each tag
    $self->[MEASURE] = 'wall';     # what to measure: 'wall' or 'cpu'
    $self->[TRIM] = 0;             # fraction trimmed from each end
    $self->[CHECKED] = {};         # tags checked against the resolution
    $self->[BATCH] = 1;            # iterations timed by each trial

    if(exists $args{skip}) {
        croak 'argument skip must be a non-negative integer'
            unless defined $args{skip}
               and $args{skip} !~ /\D/
               and int $args{skip} == $args{skip};
        $self->[SKIP] = $args{skip};
        delete $args{skip};
    }

    if(exists $args{minimum}) {
        croak 'argument minimum must be a non-negative integer'
            unless defined $args{minimum}
               and $args{minimum} !~ /\D/
               and int $args{minimum} == $args{minimum};
        croak 'argument minimum must greater than or equal to skip'
            unless defined $args{minimum}
               and $args{minimum} >= $self->[SKIP];
        $self->[MINIMUM] = $args{minimum};
        delete $args{minimum};
    }

    if(exists $args{measure}) {
        croak q{argument measure must be 'wall' or 'cpu'}
            unless defined $args{measure}
               and $args{measure} =~ /^(?:wall|cpu)$/;
        $self->[MEASURE] = $args{measure};
        delete $args{measure};
    }

    if(exists $args{batch_size}) {
        croak 'argument batch_size must be a positive integer'
            unless defined $args{batch_size}
               and $args{batch_size} =~ /^\d+$/
               and $args{batch_size} > 0;
        $self->[BATCH] = $args{batch_size};
        delete $args{batch_size};
    }

    if(exists $args{trim}) {
        croak 'argument trim must be a number from 0 up to (but not including) 0.5'
            unless defined $args{trim}
               and $args{trim} =~ /^(?:\d+\.?\d*|\.\d+)$/
               and $args{trim} < 0.5;
        $self->[TRIM] = $args{trim};
        delete $args{trim};
    }

    my $confidence_is_valid = 
        (defined $args{confidence}
           and $args{confidence} =~ /^\d*\.?\d*$/
           and $args{confidence} > 0
           and $args{confidence} < 100);

    my $error_is_valid = 
        (defined $args{error}
           and $args{error} =~ /^\d*\.?\d*$/
           and $args{error} > 0
           and $args{error} < 100);

    if ($confidence_is_valid && !$error_is_valid ||
        !$confidence_is_valid && $error_is_valid)
    {
        carp 'you must specify both confidence and error'
    }
    elsif ($confidence_is_valid && $error_is_valid)
    {
        $self->[CONFIDENCE] = $args{confidence};
        delete $args{confidence};

        $self->[ERROR] = $args{error};
        delete $args{error};

        # Demand load the module we need. We could just
        # require people to install it...
        croak 'Could not load the Statistics::PointEstimation module'
          unless eval {require Statistics::PointEstimation};

        # Statistics::PointEstimation depends on it, so it is there too
        croak 'Could not load the Statistics::Distributions module'
          if $self->[TRIM] && !eval {require Statistics::Distributions};
    }

    if(%args) {
        carp 'skipping unknown arguments';
    }

    return $self;
}


# In this routine we try hard to make the [ gettimeofday ] take place
# as late as possible to minimize Heisenberg problems. :)

sub start {
    my $self = shift;
    my $tag = shift || $self->[LASTTAG] || '_default';
    $self->[LASTTAG] = $tag;
    if(exists $self->[SKIPCOUNT]->{$tag}) {
        if($self->[SKIPCOUNT]->{$tag} > 1) {
            $self->[SKIPCOUNT]->{$tag}--;
        } else {
            $self->[SKIPCOUNT]->{$tag} = 0;
            push @{$self->[BEFORE]->{$tag}},
              $self->[MEASURE] eq 'cpu' ? _cpu_time() : [ gettimeofday ];
        }
    } else {
        push @{$self->[TAGS]}, $tag;
        $self->[SKIPCOUNT]->{$tag} = $self->[SKIP] + 1;
        if($self->[SKIPCOUNT]->{$tag} > 1) {
            $self->[SKIPCOUNT]->{$tag}--;
        } else {
            $self->[SKIPCOUNT]->{$tag} = 0;
            $self->[BEFORE]->{$tag} =
              [ $self->[MEASURE] eq 'cpu' ? _cpu_time() : [ gettimeofday ] ];
        }
    }
}


sub stop {
    my $self = shift;
    my $after = $self->[MEASURE] eq 'cpu' ?    # minimize overhead
      _cpu_time() : [ gettimeofday ];
    my $tag = shift || $self->[LASTTAG] || '_default';

    croak 'must call $t->start($tag) before $t->stop($tag)'
        unless exists $self->[SKIPCOUNT]->{$tag};

    return if $self->[SKIPCOUNT]->{$tag} > 0;

    my $i = exists $self->[ELAPSED]->{$tag} ?
        scalar @{$self->[ELAPSED]->{$tag}} : 0;
    my $before = $self->[BEFORE]->{$tag}->[$i];
    croak 'timer out of sync' unless defined $before;

    # Create a stats object if we need to
    if (defined $self->[CONFIDENCE] && !defined $self->[STAT]->{$tag})
    {
      $self->[STAT]->{$tag} = Statistics::PointEstimation->new;
      $self->[STAT]->{$tag}->set_significance($self->[CONFIDENCE]);
    }

    my $elapsed = ref $before ? tv_interval($before, $after) : $after - $before;
    $elapsed /= $self->[BATCH] if $self->[BATCH] > 1;

    if($i > 0) {
        push @{$self->[ELAPSED]->{$tag}}, $elapsed;
    } else {
        $self->[ELAPSED]->{$tag} = [ $elapsed ];
    }

    $self->[STAT]->{$tag}->add_data($elapsed)
      if defined $self->[STAT]->{$tag};

    $self->_check_resolution($tag) if $i + 1 == RESOLUTION_SAMPLES;

    return $elapsed;
}


sub need_more_samples {
    my $self = shift;
    my $tag = shift || $self->[LASTTAG] || '_default';

    carp 'You must set the confidence and error in order to use need_more_samples'
      unless defined $self->[CONFIDENCE];

    # In case this function is called before any trials are run
    return 1
      if !defined $self->[STAT]->{$tag} ||
      $self->[STAT]->{$tag}->count < $self->[MINIMUM];

    my ($mean, $delta) = $self->_estimate($tag);

    # Too few samples (after trimming) to estimate the error
    return 1 unless defined $delta;

    # Every sample was the same, e.g. below the clock's resolution
    return 0 if $delta == 0;

    return 1 if $mean <= 0;

    return $delta / $mean * 100 > $self->[ERROR];
}


sub any_need_more_samples {
    my $self = shift;
    my @tags = @_ ? @_ : @{$self->[TAGS]};

    return 1 unless @tags;

    foreach my $tag (@tags) {
        return 1 if $self->need_more_samples($tag);
    }

    return 0;
}


sub report {
    my $self = shift;
    my $tag = shift || $self->[LASTTAG] || '_default';

    unless(exists $self->[ELAPSED]->{$tag}) {
        carp join ' ', 'tag', $tag, 'still running';
        return;
    }

    return $self->_report($tag);
}



sub reports {
    my $self = shift;

    if (wantarray)
    {
      my @reports;

      foreach my $tag (@{$self->[TAGS]}) {
          push @reports, $tag;
          push @reports, $self->report($tag);
      }

      return @reports;
    }
    else
    {
      my $report = '';

      foreach my $tag (@{$self->[TAGS]}) {
        $report .= $self->report($tag);
      }

      return $report;
    }
}


sub _report {
    my $self = shift;
    my $tag = shift;

    unless(exists $self->[ELAPSED]->{$tag}) {
      return "Tag $tag is still running or has not completed its skipped runs, skipping\n";
    }

    $self->_check_resolution($tag);

    my $report = '';

    my @times = @{$self->[ELAPSED]->{$tag}};
    my $n = scalar @times;
    my $total = 0; $total += $_ foreach @times;

    my $batch = $self->[BATCH];

    $report .= sprintf '%s of %s (%s total)',
      $n == 1 ? '1 trial' : "$n trials",
      $batch > 1 ? "$batch iterations of $tag" : $tag,
      _timestr($total * $batch);

    if ($n > 1 || $batch > 1)
    {
      $report .= sprintf ', %s/%s', _timestr($self->result($tag)),
        $batch > 1 ? 'iteration' : 'trial';

      $report .= sprintf ' (%s%% trimmed mean)', $self->[TRIM] * 100
        if $self->[TRIM] && $n > 1;
    }

    $report .= "\n";

    if (defined $self->[STAT]->{$tag})
    {
      my (undef, $delta) = $self->_estimate($tag);
      $delta = 0 unless defined $delta;

      $report .= sprintf "Error: +/- \%.5f with \%s confidence\n",
        $delta, $self->[CONFIDENCE];
    }

    return $report;
}



sub result {
    my $self = shift;
    my $tag = shift || $self->[LASTTAG] || '_default';
    unless(exists $self->[ELAPSED]->{$tag}) {
        carp join ' ', 'tag', $tag, 'still running';
        return;
    }
    return (_trimmed_stats($self->[ELAPSED]->{$tag}, $self->[TRIM]))[0];
}


sub results {
    my $self = shift;
    my @results;
    foreach my $tag (@{$self->[TAGS]}) {
        push @results, $tag;
        push @results, $self->result($tag);
    }
    return wantarray ? @results : \@results;
}



sub data {
    my $self = shift;
    my $tag = shift;
    my @results;
    if($tag) {
        if(exists $self->[ELAPSED]->{$tag}) {
            @results = @{$self->[ELAPSED]->{$tag}};
        } else {
            @results = ();
        }
    } else {
        @results = map { ( $_ => $self->[ELAPSED]->{$_} || [] ) }
                          @{$self->[TAGS]};
    }
    return wantarray ? @results : \@results;
}


# ------------------------------------------------------------------------
# Internal utility subroutines

# _cpu_time() returns the CPU time (user and system) used so far by this
# process and by the child processes it has waited for.

sub _cpu_time {
    return _cpu_seconds();
}

# The clock itself, kept apart from _cpu_time() so that the tests can replace
# _cpu_time() without affecting _clock_resolution().

sub _cpu_seconds {
    my ($user, $system, $child_user, $child_system) = times;
    return $user + $system + $child_user + $child_system;
}


# _clock_resolution($measure) returns the smallest step, in seconds, of the
# clock used for $measure ('wall' or 'cpu'), found by reading the clock until
# it changes. The answer is cached, so the clock is read only once per
# process.

{
    my %resolution;

    sub _clock_resolution {
        my $measure = shift;

        return $resolution{$measure} if exists $resolution{$measure};

        # Don't spin forever on a clock that never moves
        my $deadline = time + 2;
        my $step = 0;

        if ($measure eq 'cpu') {
            my $start = _cpu_seconds();
            my $next;
            do { $next = _cpu_seconds() }
              while $next == $start && time < $deadline;
            $step = $next - $start;
        } else {
            # A fine clock can move more than one step while it is read, so
            # take the smallest of several steps
            foreach (1 .. 10) {
                my $start = [ gettimeofday ];
                my $next;
                do { $next = [ gettimeofday ] }
                  while $next->[0] == $start->[0] && $next->[1] == $start->[1]
                    && time < $deadline;
                my $this_step = tv_interval($start, $next);
                $step = $this_step if $this_step > 0
                  && ($step == 0 || $this_step < $step);
            }
        }

        return $step unless $step > 0;

        return $resolution{$measure} = $step;
    }
}


# _check_resolution($tag) warns, once per tag, if the median trial of $tag is
# only a few ticks of the clock long, since rounding to the clock's
# resolution then distorts the results.

sub _check_resolution {
    my $self = shift;
    my $tag = shift;

    return if $self->[CHECKED]->{$tag};
    $self->[CHECKED]->{$tag} = 1;

    my @sorted = sort { $a <=> $b } @{$self->[ELAPSED]->{$tag}};
    my $median = $sorted[$#sorted / 2];

    my $resolution = _clock_resolution($self->[MEASURE]);
    return unless $resolution > 0;

    # Compare the whole trial, not the time per iteration, with the clock
    my $ticks = $median * $self->[BATCH] / $resolution;
    # Allow for floating point error in the division
    return if $ticks >= RESOLUTION_TICKS * (1 - 1e-9);

    my $tick = $resolution >= 0.001 ?
      sprintf('%gms', $resolution * 1_000) :
      sprintf('%gus', $resolution * 1_000_000);

    carp sprintf 'Trials of %s are shorter than %d ticks of the %s clock '
      . '(%s per tick), so rounding can distort the results. Run the code '
      . 'several times between start() and stop(), and pass the number of '
      . 'times as batch_size to new()',
      $tag, RESOLUTION_TICKS, $self->[MEASURE], $tick;
}


# _estimate($tag) returns the mean of the samples for $tag and the half-width
# of its confidence interval. The half-width is undef if there are too few
# samples to compute it.

sub _estimate {
    my $self = shift;
    my $tag = shift;

    unless ($self->[TRIM]) {
        my $stat = $self->[STAT]->{$tag};
        return ($stat->mean, $stat->delta);
    }

    my ($mean, $standard_error, $df) =
      _trimmed_stats($self->[ELAPSED]->{$tag}, $self->[TRIM]);

    return ($mean, undef) unless defined $standard_error;

    my $alpha = (100 - $self->[CONFIDENCE]) / 200;
    my $t_value = abs Statistics::Distributions::tdistr($df, $alpha);

    return ($mean, $t_value * $standard_error);
}


# _trimmed_stats(\@samples, $trim) drops the fraction $trim of the samples
# from each end and returns the mean of the rest, the standard error of that
# trimmed mean and its degrees of freedom (Tukey and McLaughlin's estimate,
# from the winsorized variance). The standard error and degrees of freedom
# are undef if fewer than two samples remain.

sub _trimmed_stats {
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
    my @winsorized = (($sorted[$g]) x $g, @sorted[$g .. $n - $g - 1],
      ($sorted[$n - $g - 1]) x $g);

    my $winsorized_mean = 0;
    $winsorized_mean += $_ / $n foreach @winsorized;

    my $sum_of_squares = 0;
    $sum_of_squares += ($_ - $winsorized_mean) ** 2 foreach @winsorized;

    my $standard_error = sqrt($sum_of_squares / ($h * ($h - 1)));

    return ($mean, $standard_error, $h - 1);
}

# _timestr($sec) takes a floating-point number of seconds and formats
# it in a sensible way, commifying large numbers of seconds, and
# converting to milliseconds if it makes sense. Since Time::HiRes has
# at most microsecond resolution, no attempt is made to convert into
# anything below that. A unit string is appended to the number.

sub _timestr {
    my $sec = shift;
    my $retstr;
    if($sec >= 1_000) {
        $retstr = _commify(int $sec) . 's';
    } elsif($sec >= 1) {
        $retstr = sprintf $sec == int $sec ? '%ds' : '%0.3fs', $sec;
    } elsif($sec >= 0.001) {
        my $ms = $sec * 1_000;
        $retstr = sprintf $ms == int $ms ? '%dms' : '%0.3fms', $ms;
    } elsif($sec >= 0.000001) {
        $retstr = sprintf '%dus', $sec * 1_000_000;
    } else {
        # I'll have whatever real-time OS she's having
        $retstr = $sec . 's';
    }
    $retstr;
}


# _commify($num) inserts a grouping comma according to en-US standards
# for numbers larger than 1000. For example, the integer 123456 would
# be written 123,456. Any fractional part is left untouched.

sub _commify {
    my $num = shift;
    return unless $num =~ /\d/;
    return $num if $num < 1_000;

    my $ip  = int $num;
    my($fp) = ($num =~ /\.(\d+)/);

    $ip =~ s/(\d\d\d)$/,$1/;
    1 while $ip =~ s/(\d)(\d\d\d),/$1,$2,/;

    return $fp ? join '.', $ip, $fp : $ip;
}

# ------------------------------------------------------------------------
# Return true for a valid Perl include

1;

# ---------------------------------------------------------------------------

=head1 NAME

Benchmark::Timer - Benchmarking with statistical confidence


=head1 SYNOPSIS

  # Non-statistical usage
  use Benchmark::Timer;
  $t = Benchmark::Timer->new(skip => 1);

  for(1 .. 1000) {
      $t->start('tag');
      &long_running_operation();
      $t->stop('tag');
  }
  print $t->report;

  # --------------------------------------------------------------------

  # Statistical usage
  use Benchmark::Timer;
  $t = Benchmark::Timer->new(skip => 1, confidence => 97.5, error => 2);

  while($t->need_more_samples('tag')) {
      $t->start('tag');
      &long_running_operation();
      $t->stop('tag');
  }
  print $t->report;

  # --------------------------------------------------------------------

  # Comparing two programs on a busy machine: measure CPU time (including
  # child processes), ignore the slowest and fastest 10% of the trials,
  # and alternate the trials until both averages are known well enough
  use Benchmark::Timer;
  $t = Benchmark::Timer->new(measure => 'cpu', trim => 0.1,
    minimum => 10, confidence => 95, error => 2);

  while($t->any_need_more_samples('old', 'new')) {
      foreach my $tag ('old', 'new') {
          $t->start($tag);
          system "./$tag-program";
          $t->stop($tag);
      }
  }
  print $t->reports;

=head1 DESCRIPTION

The Benchmark::Timer class allows you to time portions of code
conveniently, as well as benchmark code by allowing timings of repeated
trials. It is perfect for when you need more precise information about the
running time of portions of your code than the Benchmark module will give
you, but don't want to go all out and profile your code.

The methodology is simple; create a Benchmark::Timer object, and wrap portions
of code that you want to benchmark with C<start()> and C<stop()> method calls.
You can supply a tag to those methods if you plan to time multiple portions of
code.  If you provide error and confidence values, you can also use
C<need_more_samples()> to determine, statistically, whether you need to
collect more data.

After you have run your code, you can obtain information about the running
time by calling the C<results()> method, or get a descriptive benchmark report
by calling C<report()>.  If you run your code over multiple trials, the
average time is reported.  This is wonderful for benchmarking time-critical
portions of code in a rigorous way. You can also optionally choose to skip any
number of initial trials to cut down on initial case irregularities.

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

=item batch_size

The number of times your code runs between each C<start()> and C<stop()>,
1 by default. Each trial's elapsed time is divided by it, so that
C<stop()>, C<result()>, C<results()>, C<data()>, C<need_more_samples()> and
the per-iteration time in C<report()> are all per run of your code.

Use it when your code is too quick to time once: if one run is near the
clock's resolution, run it 100 or 1000 times per trial and set batch_size to
match. Benchmark::Timer warns when the trials are too short for the clock.

=item measure

What to measure: C<'wall'> (the default) for elapsed real time, from
L<Time::HiRes>, or C<'cpu'> for the CPU time (user plus system) used by this
process and by the child processes it has waited for, from Perl's C<times>.

CPU time is not affected by other programs competing for the machine or by
time spent waiting, so it is more stable than wall time on a busy machine.
But it counts nothing while your code waits for disk or network, and its
resolution is coarse (often 1/100 of a second), so the trials you time
should take much longer than that: if the thing you are timing is quick,
run it many times per trial and set batch_size. A child's CPU time is counted only once
the child has been waited for (as C<system> and backticks do). Perl on
Windows doesn't report the CPU time of child processes.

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
call. 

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
error information.  C<report()> will complain (via a warning) if a tag is
still active.

=item $t->reports;

In a scalar context, returns a string containing a simple report on the
collected timings for all tags. The report is a concatenation of the
individual tag reports, in the original tag order. In an list context, returns
a hash keyed by tag and containing reports for each tag. The return value is
actually an array, so that the original tag order is preserved if you assign
to an array instead of a hash. C<reports()> will complain (via a warning) if a
tag is still active.

=item $t->result($tag);

Return the time it took for $tag to elapse, or the mean time it took for $tag
to elapse once, if $tag was used to time code more than once. With the trim
option, the mean is the trimmed mean. C<result()> will
complain (via a warning) if a tag is still active.

=item $t->results;

Returns the timing data as a hash keyed on tags where each value is
the time it took to run that code, or the average time it took,
if that code ran more than once. In scalar context it returns a reference
to that hash. The return value is actually an array, so that the original
tag order is preserved if you assign to an array instead of a hash.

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

=head1 SEE ALSO

L<Benchmark>, L<Time::HiRes>, L<Time::Stopwatch>, L<Statistics::Descriptive>

=cut
