use strict;
use warnings;
use IO::Select;
use POSIX ();
use Test::More;
use Time::HiRes qw(clock_gettime CLOCK_MONOTONIC);
use Data::Struct::Shared;

local $SIG{ALRM} = sub { die "notification test timed out\n" };
alarm 10;

my $s = Data::Struct::Shared->new_memfd('notify', [a => 'i64', b => 'i64', raw => 'u8[3]']);
is $s->fileno, -1, 'no configured eventfd by default';
ok !$s->notify, 'manual notify reports a missing descriptor';
is $s->eventfd_consume, undef, 'no count without a descriptor';
my $fd = $s->eventfd;
cmp_ok $fd, '>=', 0, 'allocate eventfd';
is $s->eventfd, $fd, 'eventfd allocation is idempotent';
is $s->fileno, $fd, 'fileno returns eventfd';
is $s->eventfd_consume, undef, 'empty eventfd is nonblocking';

$s->set_many(a => 23, b => 46);
is $s->eventfd_consume, undef, 'set_many defaults to manual eventfd notification';
is $s->wait_for_change(0, 0), 1, 'wait immediately sees an existing change';
is $s->wait_for_change(1, 0), undef, 'unchanged generation polls as undef';
my $wait_start = clock_gettime(CLOCK_MONOTONIC);
is $s->wait_for_change(1, 0.015), undef, 'finite futex wait expires';
cmp_ok clock_gettime(CLOCK_MONOTONIC) - $wait_start, '>=', 0.014, 'finite wait lasts its timeout';
is $s->touch, 2, 'touch returns the advanced generation';
is $s->eventfd_consume, undef, 'touch defaults to manual notification';
ok $s->notify, 'manual signal succeeds';
ok $s->notify, 'second manual signal succeeds';
is $s->eventfd_consume, 2, 'eventfd accumulates both signals';
is $s->eventfd_consume, undef, 'consume drains the counter';
is $s->generation, 2, 'manual signal leaves generation alone';

for my $args ([-1, 0], [4294967296, 0], [2, -2], [2, 'Inf'], [2, 'bad']) {
    eval { $s->wait_for_change(@$args) };
    like $@, qr/invalid (generation|timeout)/, 'wait rejects an invalid argument';
}
eval { $s->eventfd_set($s->memfd) };
like $@, qr/invalid file descriptor/, 'backing fd cannot become the eventfd';
pipe my $blocking, my $blocking_write or die $!;
eval { $s->eventfd_set(fileno $blocking_write) };
like $@, qr/must be nonblocking/, 'blocking descriptor cannot become the eventfd';
is $s->fileno, $fd, 'rejected descriptors leave the owned eventfd alone';
close $blocking_write;
close $blocking;

open my $signal, '<&', $fd or die "dup eventfd: $!";
my $select = IO::Select->new($signal);
pipe my $ready, my $ready_write or die $!;
pipe my $gate, my $go or die $!;
my $pid = fork();
die "fork: $!" unless defined $pid;
if (!$pid) {
    close $ready;
    close $go;
    my $ok = eval {
        my $w = Data::Struct::Shared->new_from_fd($s->memfd, notify => 1);
        my $dup = POSIX::dup($fd);
        die "dup eventfd: $!" unless defined($dup) && $dup >= 0;
        $w->eventfd_set($dup);
        die "fileno mismatch" unless $w->fileno == $dup;
        die "ready pipe" unless syswrite($ready_write, 'r') == 1;
        die "start pipe" unless sysread($gate, my $start, 1) == 1;
        $w->set_many(a => 91, b => 182);
        $w->set_bytes('raw', 'xyz');
        $w->eventfd_set(-1);
        die "still attached" unless $w->fileno == -1;
        my $closed = POSIX::dup($dup);
        die "owned eventfd stayed open" if defined($closed) && $closed >= 0;
        1;
    };
    warn $@ if !$ok;
    POSIX::_exit($ok ? 0 : 1);
}
close $ready_write;
close $gate;
is sysread($ready, my $token, 1), 1, 'fd-attached child ready';
my $gen = $s->generation;
is syswrite($go, 'g'), 1, 'start publishing';
my $changed = $s->wait_for_change($gen, 2);
ok defined($changed) && $changed > $gen, 'cross-process generation wait observes a change';
ok $select->can_read(2), 'event loop sees eventfd readable after child update';
my $reaped = waitpid($pid, 0);
my $status = $?;
is $reaped, $pid, 'wait for publishing child';
is $status, 0, 'publishing child checked eventfd ownership';
is $s->eventfd_consume, 2, 'auto-notify signaled exactly once for each update';
is $s->eventfd_consume, undef, 'shared eventfd is drained';
is_deeply [$s->snapshot(qw(a b))], [91, 182], 'child published both scalar fields';
is $s->get_bytes('raw'), 'xyz', 'child published array bytes';
is $s->generation, $gen + 2, 'both child updates advanced generation';

pipe my $answer, my $send or die $!;
my $before = $s->generation;
my $waiter = fork();
die "fork: $!" unless defined $waiter;
if (!$waiter) {
    close $answer;
    my $new = $s->wait_for_change($before);
    syswrite($send, pack('L', $new));
    POSIX::_exit(0);
}
close $send;
my $parked;
my $end = clock_gettime(CLOCK_MONOTONIC) + 2;
while (clock_gettime(CLOCK_MONOTONIC) < $end) {
    open my $wchan, '<', "/proc/$waiter/wchan" or last;
    my $where = <$wchan> // '';
    if ($where =~ /futex/) { $parked = 1; last }
    last if $where eq '0' && !kill 0, $waiter;
}
is $s->touch, $before + 1, 'publish to the indefinitely waiting child';
SKIP: {
    skip 'kernel wait channel not visible', 1 unless $parked;
    ok(scalar(IO::Select->new($answer)->can_read(0.8)), 'futex wake reaches a parked waiter before fallback polling');
}
is sysread($answer, my $result, 4), 4, 'indefinite waiter returned a generation';
is unpack('L', $result), $before + 1, 'indefinite waiter sees the published generation';
is waitpid($waiter, 0), $waiter, 'reap waiting child';

my $auto = Data::Struct::Shared->new(undef, [x => 'u8'], notify => 1);
$auto->eventfd;
$auto->set(x => 7);
$auto->add(x => 1);
ok !$auto->cas(x => 7, 9), 'failed CAS on auto-notifying handle';
ok $auto->cas(x => 8, 9), 'successful CAS on auto-notifying handle';
$auto->touch;
is $auto->eventfd_consume, 4, 'constructor opt-in covers scalar updates and touch, not a failed CAS';

alarm 0;
done_testing;
