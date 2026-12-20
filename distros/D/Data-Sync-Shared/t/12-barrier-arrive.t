use strict;
use warnings;
use Test::More;
use File::Temp qw(tempfile);
use POSIX qw(_exit dup SIGKILL WTERMSIG);
use Time::HiRes qw(time);
use Data::Sync::Shared;

local $SIG{ALRM} = sub { die "Barrier arrival test timed out\n" };
alarm 30;

my %children;
END {
    kill 'KILL', keys %children if %children;
    waitpid($_, 0) for keys %children;
}

sub readable {
    my ($fd, $timeout) = @_;
    vec(my $fds = '', $fd, 1) = 1;
    return select $fds, undef, undef, $timeout;
}

sub waiter_parked {
    my ($bar, $pid) = @_;
    my $deadline = time + 2;
    while (time < $deadline) {
        next unless $bar->stats->{waiters};
        open my $stat, '<', "/proc/$pid/stat" or return 1;
        my $line = <$stat>;
        return 1 if defined $line && $line =~ /\) S /;
    }
    return 0;
}

subtest 'arrive registers immediately and reports the joined generation' => sub {
    my $bar = Data::Sync::Shared::Barrier->new(undef, 2);
    my $fd = $bar->eventfd;
    is $bar->fileno, $fd, 'fileno is the eventfd';

    is scalar($bar->arrive), 0, 'scalar arrival returns generation zero';
    is $bar->arrived, 1, 'arrival is registered';
    is $bar->generation, 0, 'incomplete round stays in the same generation';
    is readable($fd, 0), 0, 'partial arrival does not signal';

    is_deeply [$bar->arrive], [0, 1], 'last arrival reports the old generation and leadership';
    is $bar->generation, 1, 'last arrival advances the generation';
    is $bar->arrived, 0, 'last arrival clears the count';
    is $bar->eventfd_consume, 1, 'one notification for the completed round';
    is_deeply [$bar->arrive], [1, 0], 'first arrival in the next round is not the leader';
    is $bar->eventfd_consume, undef, 'next partial arrival does not signal';
};

subtest 'wait completes an arrived round and signals another process' => sub {
    my $bar = Data::Sync::Shared::Barrier->new_memfd('barrier-arrive', 2);
    my $fd = $bar->eventfd;
    my ($gen, $leader) = $bar->arrive;
    is_deeply [$gen, $leader], [0, 0], 'watcher joins the incomplete round';

    my $pid = fork // die "fork: $!";
    if (!$pid) {
        my $worker = Data::Sync::Shared::Barrier->new_from_fd($bar->memfd);
        my $worker_fd = dup($fd);
        _exit(2) unless defined $worker_fd && $worker_fd >= 0;
        $worker->eventfd_set($worker_fd);
        _exit($worker->wait(3) == 1 ? 0 : 1);
    }

    is readable($bar->fileno, 2), 1, 'worker completion makes eventfd readable';
    is $bar->eventfd_consume, 1, 'watcher drains one completion';
    isnt $bar->generation, $gen, 'watcher observes its round has advanced';
    waitpid($pid, 0);
    is $?, 0, 'worker was the last to arrive';
    is $bar->eventfd_consume, undef, 'counter is drained';
};

subtest 'arrive completes the round and wakes a blocked wait' => sub {
    my $bar = Data::Sync::Shared::Barrier->new(undef, 2);
    my $fd = $bar->eventfd;
    pipe my $read, my $write or die "pipe: $!";
    my $pid = fork // die "fork: $!";
    if (!$pid) {
        close $read;
        my $result = $bar->wait(5);
        syswrite $write, '1';
        _exit($result == 0 ? 0 : 1);
    }
    close $write;

    ok waiter_parked($bar, $pid), 'child is sleeping in wait';
    is_deeply [$bar->arrive], [0, 1], 'arrive is the last arrival';
    is readable(fileno($read), 1), 1, 'blocked waiter returns before its timeout';
    waitpid($pid, 0);
    is $?, 0, 'child passed as a non-leader';
    is readable($fd, 0), 1, 'arrive completion also makes eventfd readable';
    is $bar->eventfd_consume, 1, 'arrive emits exactly one completion';
    is $bar->stats->{waiters}, 0, 'no blocked waiters remain';
};

subtest 'an untimed waiter recovers after publication without a futex wake' => sub {
    my ($fh, $path) = tempfile(UNLINK => 1);
    my $bar = Data::Sync::Shared::Barrier->new($path, 2);
    pipe my $read, my $write or die "pipe: $!";
    my $pid = fork // die "fork: $!";
    if (!$pid) {
        close $read;
        _exit($bar->wait == 0 ? 0 : 1);
    }
    $children{$pid} = 1;
    close $write;

    ok waiter_parked($bar, $pid), 'untimed waiter is parked before publication';
    # Publish the leader's post-CAS state without a futex wake.
    sysseek($fh, 72, 0) or die "seek to barrier state: $!";
    syswrite($fh, pack('L2', 1, 1)) == 8 or die "write barrier state: $!";
    is $bar->generation, 1, 'new generation is visible';

    my $exited = readable(fileno($read), 3);
    is $exited, 1, 'untimed waiter returns without another wake';
    kill 'KILL', $pid unless $exited == 1;
    waitpid($pid, 0);
    is $?, 0, 'untimed waiter passed as a non-leader';
    delete $children{$pid};
    ok !$bar->is_broken, 'rechecking the generation did not break the barrier';
};

subtest 'a timed waiter recovers after publication without a futex wake' => sub {
    my ($fh, $path) = tempfile(UNLINK => 1);
    my $bar = Data::Sync::Shared::Barrier->new($path, 2);
    pipe my $read, my $write or die "pipe: $!";
    my $pid = fork // die "fork: $!";
    if (!$pid) {
        close $read;
        _exit($bar->wait(60) == 0 ? 0 : 1);
    }
    $children{$pid} = 1;
    close $write;

    ok waiter_parked($bar, $pid), 'timed waiter is parked before publication';
    sysseek($fh, 72, 0) or die "seek to barrier state: $!";
    syswrite($fh, pack('L2', 1, 1)) == 8 or die "write barrier state: $!";

    my $exited = readable(fileno($read), 3);
    is $exited, 1, 'timed waiter returns long before its deadline';
    kill 'KILL', $pid unless $exited == 1;
    waitpid($pid, 0);
    is $?, 0, 'timed waiter passed as a non-leader';
    delete $children{$pid};
    ok !$bar->is_broken, 'rechecking the generation did not break the barrier';
};

subtest 'a killed party counts in its current round and is missing from the next' => sub {
    my $bar = Data::Sync::Shared::Barrier->new(undef, 2);
    $bar->eventfd;
    my $pid = fork // die "fork: $!";
    _exit($bar->wait == 0 ? 0 : 1) if !$pid;
    $children{$pid} = 1;
    ok waiter_parked($bar, $pid), 'party is parked in an untimed wait';
    kill 'KILL', $pid or die "SIGKILL: $!";
    waitpid($pid, 0);
    is WTERMSIG($?), SIGKILL, 'parked party was killed';
    delete $children{$pid};

    is $bar->arrived, 1, 'dead party retains its registered arrival';
    is $bar->wait(0), -1, 'zero timeout leaves the round alone';
    is $bar->arrived, 1, 'zero timeout did not add an arrival';
    is $bar->wait(1), 1, 'surviving party completes the round that the dead party joined';
    is $bar->eventfd_consume, 1, 'completed round produces one signal';

    is $bar->wait(0.02), -1, 'next round times out without the dead party';
    ok $bar->is_broken, 'timeout breaks the barrier';
    is $bar->generation, 1, 'timeout does not advance the generation';
    is scalar($bar->arrive), -1, 'scalar arrival fails on a broken barrier';
    is_deeply [$bar->arrive], [-1, 0], 'list arrival reports failure without leadership';
    is $bar->arrived, 1, 'broken arrivals do not change the count';
    is $bar->eventfd_consume, undef, 'timeout does not signal completion';

    $bar->reset;
    ok !$bar->is_broken, 'reset clears broken state';
    is $bar->generation, 2, 'reset advances the generation';
    is $bar->arrived, 0, 'reset clears registrations';
    is $bar->eventfd_consume, undef, 'reset does not signal completion';
    is scalar($bar->arrive), 2, 'surviving party can join after reset';

    my $replacement = fork // die "fork: $!";
    _exit($bar->wait(1) == 1 ? 0 : 1) if !$replacement;
    waitpid($replacement, 0);
    is $?, 0, 'replacement party completes the round after reset';
    is $bar->eventfd_consume, 1, 'completion notifications resume after reset';
};

subtest 'released barrier files retain their state on reopen' => sub {
    my ($fh, $path) = tempfile(UNLINK => 1);
    my $header = pack 'L4 Q2 x32 L4 x48', 0x53594e31, 3, 1, 2, 128, 0, 1, 0, 9, 0;
    syswrite($fh, $header) == length($header) or die "write header: $!";

    my $bar = Data::Sync::Shared::Barrier->new($path, 3);
    is $bar->arrived, 1, 'legacy count is visible';
    is $bar->generation, 9, 'legacy generation is visible';
    is $bar->parties, 2, 'reopen uses the stored geometry';

    sysseek($fh, 12, 0) or die "seek to party count: $!";
    syswrite($fh, pack('L', 3)) == 4 or die "write party count: $!";
    is $bar->stats->{parties}, 2, 'attached geometry is cached';
    is_deeply [$bar->arrive], [9, 1], 'legacy arrival counts toward completion';
    is $bar->generation, 10, 'old round completed';
    is $bar->arrived, 0, 'old count does not leak into the next round';
    sysseek($fh, 64, 0) or die "seek to legacy count: $!";
    sysread($fh, my $legacy, 4) == 4 or die "read legacy count: $!";
    is unpack('L', $legacy), 0, 'legacy count word is cleared once the new word takes over';
};

alarm 0;
done_testing;
