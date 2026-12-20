use strict;
use warnings;
use Test::More;
use POSIX ();
use Data::HierTimingWheel::Shared;

alarm 10;

my $class = 'Data::HierTimingWheel::Shared';
my $w = $class->new_memfd('event-loop', 8, 3, 8);
is $w->fileno, -1, 'no eventfd initially';
ok !$w->notify, 'notify without an eventfd returns false';
is $w->eventfd_consume, undef, 'consume without an eventfd returns undef';
is $w->next_due, undef, 'empty wheel has no deadline';

my $fd = $w->eventfd;
cmp_ok $fd, '>=', 0, 'creates an eventfd';
is $w->eventfd, $fd, 'eventfd creation is idempotent';
is $w->fileno, $fd, 'fileno reports the eventfd';
is $w->eventfd_consume, undef, 'empty eventfd is nonblocking';
ok $w->notify, 'manual notification writes the descriptor';
ok $w->notify, 'multiple notifications accumulate';
is $w->eventfd_consume, 2, 'consume drains the counter';

$w->add(60, 60);
is $w->eventfd_consume, 1, 'first timer wakes the event loop';
is $w->next_due, 60, 'first deadline is absolute';
my $later = $w->add(90, 90);
$w->add(60, 61);
is $w->eventfd_consume, undef, 'later and equal deadlines do not wake';

my $replacement = POSIX::dup($fd);
die "dup: $!" unless defined $replacement && $replacement >= 0;
$w->eventfd_set($replacement);
ok !defined(POSIX::dup($fd)), 'replacing the eventfd closes the old descriptor';
$w->eventfd_set($replacement);
is $w->fileno, $replacement, 'reattaching the same descriptor keeps it open';
my $peer = $class->new_from_fd($w->memfd);
is $peer->fileno, -1, 'descriptor is local to each handle';

pipe my $added, my $producer or die "pipe: $!";
pipe my $resume, my $consumer or die "pipe: $!";
my $pid = fork;
die "fork: $!" unless defined $pid;
if (!$pid) {
    close $added;
    close $consumer;
    my $ok = eval {
        my $fd = POSIX::dup($w->fileno);
        die "dup: $!" unless defined $fd && $fd >= 0;
        $peer->eventfd_set($fd);
        for my $delay (35, 70, 20) {
            my $handle = $delay == 35 ? $w : $peer;
            $handle->schedule($delay, $delay);
            syswrite($producer, '1') == 1 or die "signal consumer: $!";
            sysread($resume, my $ack, 1) == 1 or die "wait for consumer: $!";
        }
        $peer->DESTROY;
        $w->DESTROY;
        1;
    };
    warn $@ unless $ok;
    POSIX::_exit($ok ? 0 : 1);
}
close $producer;
close $resume;
for my $step ([35, 1], [70, undef], [20, 1]) {
    my ($delay, $expected) = @$step;
    sysread($added, my $ready, 1) == 1 or die "wait for producer: $!";
    my $readable = '';
    vec($readable, $replacement, 1) = 1;
    is select($readable, undef, undef, 0), $expected // 0, "consumer readiness after add($delay)";
    is $w->eventfd_consume, $expected, "consumer counter after add($delay)";
    syswrite($consumer, '1') == 1 or die "resume producer: $!";
}
close $added;
close $consumer;
is waitpid($pid, 0), $pid, 'reaped producer';
is $?, 0, 'producer used inherited and explicitly attached eventfds';
ok $w->cancel($later), 'can cancel a later timer';
is $w->next_due, 20, 'producer deadline is visible on the shared wheel';
is $peer->next_due, 20, 'a handle without a descriptor sees the same deadline';
is_deeply [$w->advance_to(20)], [20], 'event loop can advance to the re-armed tick';
is $w->next_due, 35, 'firing earliest exposes the next deadline';
is $w->eventfd_consume, undef, 'advancing does not write the eventfd';

my $early = $w->add(5, 25);
is $w->eventfd_consume, 1, 'add after an advance wakes while the deadline is uncached';
is $w->next_due, 25, 'next_due includes the current tick';
ok $peer->cancel($early), 'can cancel the earliest from another handle';
is $w->next_due, 35, 'cancellation invalidates the earliest deadline';
$w->add(50, 70);
is $w->eventfd_consume, 1, 'an invalid cached deadline permits a conservative wake';
is $w->next_due, 35, 'conservative wake leaves the true earliest deadline intact';

$w->eventfd_set(-1);
is $w->fileno, -1, 'detach clears the descriptor';
ok !defined(POSIX::dup($replacement)), 'detach closes the owned descriptor';
$w->clear;
is $w->next_due, undef, 'clear resets earliest to empty';
my $last_fd = $w->eventfd;
$w->add(1, 1);
is $w->eventfd_consume, 1, 'first add wakes again after clear';
$w->clear;
my $first = $w->add(2, 2);
$w->add(3, 3);
ok $peer->cancel($first), 'cancel the cached earliest deadline';
is $w->next_due, 3, 'cancellation invalidates a cached earliest deadline';
undef $w;
ok !defined(POSIX::dup($last_fd)), 'destroy closes the descriptor';

alarm 0;
done_testing;
