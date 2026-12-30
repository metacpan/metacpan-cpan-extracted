#!/usr/bin/env perl
use strict;
use warnings;

# Ticket k350. Foundation::Runner::_run_command stops a run at max_runtime
# with two clocks at once: SIGALRM, whose handler sets $timed_out, and the
# read loop's own can_read budget, counted in whole seconds of time(). The
# alarm took the timeout path: a "TIMEOUT after Ns" line in .karr.log, then
# the group kill. The wall clock ended the loop with $timed_out still 0; the
# alarm was disarmed, and the reap after the loop found the deadline passed
# and killed the agent itself -- without the TIMEOUT line, so the log said
# "END ... exit=143" and nothing said why. Because the can_read budget is
# whole seconds, its wakeup can land up to a second before the alarm, so for
# an agent still printing output this was a coin toss. A FreeBSD smoker
# caught it in the lost-log test (now in t/122-foundation-runner-errors.t),
# whose "cannot write"
# warning for the TIMEOUT line never came.
#
# This file takes the alarm out of the race: CORE::GLOBAL::alarm is replaced
# before the Runner is compiled (an override binds only ops compiled after
# it -- hence its own file, like t/122),
# so the read loop's wall-clock deadline is the only thing that can end the
# run below.
our @ALARMS;
BEGIN {
  *CORE::GLOBAL::alarm = sub (;$) {
    push @ALARMS, $_[0];
    return 0;
  };
}

use Test::More;
# k328: karr-foundation refuses a drain on MSWin32 -- no fork, process groups or /bin/sh there.
BEGIN { plan skip_all => 'karr-foundation cannot run agents on MSWin32' if $^O eq 'MSWin32' }
use POSIX qw( WNOHANG );
use Path::Tiny qw( tempdir );

use App::karr::Foundation;

subtest 'a deadline the wall clock reaches is logged as a TIMEOUT' => sub {
  my $f    = App::karr::Foundation->new( _config_data => {} );
  my $repo = tempdir( CLEANUP => 1 );

  my $start = time;
  my ( $code ) = $f->_run_command( $repo, { max_runtime => 1 }, 'exec sleep 30' );
  my $elapsed = time - $start;

  ok scalar( grep { defined && $_ == 1 } @ALARMS ),
    'the runner armed its alarm through the override: no SIGALRM ended this run'
    or diag 'alarm calls seen: ' . join( ',', map { $_ // 'undef' } @ALARMS );
  ok $elapsed < 10, "the run still ended at its deadline (took ${elapsed}s)"
    or diag 'nothing but the alarm enforces max_runtime while output is open';
  is $code, 143, 'reported as 128+SIGTERM, the timeout convention';

  my $log = $repo->child('.karr.log')->slurp_utf8;
  like $log, qr/TIMEOUT after \d+s -- sending SIGTERM/,
    'the log says why the agent was stopped'
    or diag "log was:\n$log";
  like $log, qr/END elapsed=\d+s exit=143/, 'and the END line follows as before';

  is waitpid( -1, WNOHANG ), -1, 'no child of this process is left over'
    or diag 'the timed-out run left a child behind';
};

done_testing;
