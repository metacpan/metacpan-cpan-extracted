#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;
BEGIN { plan skip_all => 'needs fork and a process table' if $^O eq 'MSWin32' }
use lib 't/lib';
use POSIX ();
use TestProc qw( proc_state proc_running );

# k354: a process that was killed and not yet reaped is a zombie, and kill 0
# says it is there. In a container whose PID 1 is no init, a killed group's
# orphans stay zombies for good -- the liveness checks of the foundation tests
# count a zombie as gone, a process that really runs as running.

my $victim = fork // die "fork: $!";
if ( !$victim ) { sleep 60; POSIX::_exit(0) }
ok proc_running($victim), 'a sleeping process is running';
ok kill( 0, $victim ), 'kill 0 agrees';

kill 'KILL', $victim;
# The state flips to Z once the kernel has torn it down: wait for that, not
# for a guessed time. It stays a zombie because this test does not reap it yet.
my $end = time + 10;
my $s;
while ( time < $end ) {
    $s = proc_state($victim);
    last if !defined $s || $s eq 'Z';
    select undef, undef, undef, 0.02;
}
is $s, 'Z', 'killed and not reaped: a zombie';
ok kill( 0, $victim ), 'kill 0 still says it is there (the reason for the helper)';
ok !proc_running($victim), 'proc_running counts the zombie as gone';

waitpid $victim, 0;
is proc_state($victim), undef, 'reaped: no state at all';
ok !proc_running($victim), 'and not running';

ok proc_running($$), 'this very process is running';

done_testing;
