#!/usr/bin/env perl

#
# Regression tests for the defects CPAN testers found in 0.1961.
#
# Block 1: an interrupt that reached parallel() just after it forked a task
# reached no task. parallel() passes an interrupt on to the pids in its
# %running, and a pid went into %running only after fork() returned in the
# parent; one that arrived in between found nothing to send to. The forked
# child had a window of its own, from the fork until task() held these
# signals back: one passed on to it then went to the caller's handler, which
# the child had restored, and not to the command. Either way the step ran on
# to its end. t/07.coverage.t's "parallel: a TERM to this process ends the
# running step" failed so on a loaded smoker (perl 5.30.3, x86_64-linux-
# quadmath, report 74c4e99c-e463-11f1-984e-4e472ddb44bb): the step ran its
# full 30 s and parallel() returned with no failure.
#
# A test cannot lose that race on demand by timing; 60 tries here with every
# core busy never lost it. So the signal is sent from inside the window, by
# an override of CORE::GLOBAL::fork, which must be in place before the
# module is compiled. In the test's own process only -- the parent's side of
# parallel()'s fork -- it sends TERM to itself once fork() has returned and
# before parallel() can have recorded the pid. The task's own fork() runs in
# another process, where it does nothing. The block uses only arguments
# 0.1961 accepted, and was confirmed to fail against 0.1961's
# lib/SimpleFlow.pm, and against it with only the parent's window closed.
#

use strict;
use warnings FATAL => 'all';
require 5.010;
use feature 'say';
use Test::More;
use File::Spec;
use FindBin ();
use lib File::Spec->catdir($FindBin::Bin, 'lib'); # t/lib: CaptureStd, the tests' capture {}
use CaptureStd 'capture';
use Time::HiRes ();

my $test_pid = $$;
our $fork_signal = 0; # 1 = the next fork() in this process sends it TERM
our $fired = 0;       # how many times the override has sent it
BEGIN {
	*CORE::GLOBAL::fork = sub {
		my $pid = CORE::fork();
		if ((defined $pid) && ($pid > 0) && ($$ == $test_pid) && $fork_signal) {
			$fork_signal = 0;
			$fired++;
			kill 'TERM', $$;
		}
		return $pid;
	};
}
use SimpleFlow qw(parallel);

# --- 1. an interrupt just after parallel() forks a task ------------------------
# Unkilled, the command sleeps for 10 s, which is what 0.1961 waited out;
# killed, it ends in about 0.1 s here, so a bound of 5 s tells the two apart
# with room for a loaded machine.
SKIP: {
	skip 'needs POSIX signals and a real fork()', 1 if $^O eq 'MSWin32';
	subtest 'parallel: a TERM just after a task is forked still ends its command (0.1961 let it run on as done)' => sub {
		my $caught = 0;
		local $SIG{TERM} = sub { $caught++ };
		local $fork_signal = 1;
		local $fired = 0;
		my $sent = Time::HiRes::time();
		my $error;
		capture {
			eval { parallel(jobs => 2, tasks => [{ cmd => [$^X, '-e', 'sleep 10'], quiet => 1 }]) };
			$error = $@;
		};
		my $took = Time::HiRes::time() - $sent;
		# the sentinel: without it, what follows would pass if no signal were sent
		is($fired, 1, 'the signal was sent from inside the window');
		cmp_ok($took, '<', 5, 'the step was ended, not waited out (0.1961: it ran its 10 s)');
		like($error, qr/1 of 1 tasks failed/, 'parallel() died with the failure (0.1961: it returned the record)');
		like($error, qr/was killed when task\(\) received SIGTERM/, 'which says what happened');
		is($caught, 1, "and the signal went on to the caller's own handler, once");
	};
}

done_testing();
