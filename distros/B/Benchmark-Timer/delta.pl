#!/usr/bin/perl

use strict;
use warnings;

use Benchmark::Timer;
use Time::HiRes;

#-----------------------------------------------------------------------------------------------------------------------

=head1 NAME

delta.pl - Measure the overhead of timing code with Benchmark::Timer

=head1 SYNOPSIS

  perl delta.pl [trials]

=head1 DESCRIPTION

Times an empty block over many trials (10,000 by default), first with Benchmark::Timer and then by reading
Time::HiRes's clock directly, and prints the mean time of each. The difference is the overhead that Benchmark::Timer
adds to each trial.

=cut

#-----------------------------------------------------------------------------------------------------------------------

my $trials = shift || 10_000;

# The empty trials are far below the clock's resolution, which is the point here
local $SIG{__WARN__} = sub { warn @_ unless $_[0] =~ /^Trials of / };

my $t = Benchmark::Timer->new;

foreach (1 .. $trials)
{
  $t->start('noop');
  $t->stop('noop');
}

printf "Benchmark::Timer => %s\n", Benchmark::Timer::_timestr($t->result('noop'));

my $total = 0;

foreach (1 .. $trials)
{
  my $before = Time::HiRes::time();
  $total += Time::HiRes::time() - $before;
}

printf "Time::HiRes      => %s\n", Benchmark::Timer::_timestr($total / $trials);
