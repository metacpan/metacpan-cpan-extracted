use strict;
use warnings;
use feature 'state';
use Test::More;
use Data::NDArray::Shared;
use File::Temp qw(tempdir);
use IO::Select;
use POSIX qw(_exit SIGUSR1);
use Time::HiRes qw(time);

use constant WLOCK_OFFSET => 192;
use constant GENERATION_OFFSET => 220;
use constant WAITER_COUNT_OFFSET => 224;

my $a = Data::NDArray::Shared->new(undef, 'u8', 2, 2);
my $b = Data::NDArray::Shared->new(undef, 'u8', 2, 2);
my $gen = 0;
is $a->generation, $gen, 'generation starts at zero';
is $a->wait_for_change($gen, 0), undef, 'zero timeout polls for changes';
for my $case ([ set => 0, 1, 7 ], [ set_flat => 0, 3 ], [ fill => 1 ], [ 'zero' ],
              [ reshape => 4 ], [ add_scalar => 1 ], [ mul_scalar => 2 ],
              [ add => $b ], [ subtract => $a ], [ multiply => $b ],
              [ update_from_bytes => 'data' ], [ 'touch' ]) {
    my ($method, @args) = @$case;
    $a->$method(@args);
    is $a->generation, ++$gen, "$method bumps the generation exactly once";
    is $a->wait_for_change($gen - 1, 0), $gen, "$method is visible in a poll";
}
is $b->generation, 0, 'read operand is unchanged by pair operations';
is $a->get(0), ord('d'), 'read returns the published bytes';
is $a->generation, $gen, 'read leaves the generation unchanged';
eval { $a->set(10, 3) };
like $@, qr/out of range/, 'invalid set fails after taking the write lock';
is $a->generation, $gen, 'failed set does not publish a change';

$a->eventfd;
$a->touch;
is $a->eventfd_consume, undef, 'touch leaves the eventfd unsignalled';
ok $a->notify, 'explicit notify signals the eventfd';
is $a->generation, ++$gen, 'notify does not bump the generation';

my $start = time;
is $a->wait_for_change($gen, 0.025), undef, 'finite timeout returns undef without a change';
cmp_ok time - $start, '>=', 0.015, 'finite timeout actually waits';

my @waiters = map { spawn_waiter($a, $gen, $_) } (undef, -1);
ok parked_in_futex($_->[0]), 'child has parked in a futex' for @waiters;
my ($interrupted, $signal_pipe) = @{ $waiters[0] };
kill 'USR1', $interrupted or die "signal waiter: $!";
my $signal = '';
sysread($signal_pipe, $signal, 1) if IO::Select->new($signal_pipe)->can_read(2);
is $signal, 'S', 'an interrupted wait runs the Perl signal handler';
ok parked_in_futex($interrupted), 'wait resumes after the signal';
$a->set_flat(0, 91);
++$gen;
check_waiter($_, $gen, 91) for @waiters;

my $dir = tempdir(CLEANUP => 1);
my $path = "$dir/array";
my $writer = Data::NDArray::Shared->new($path, 'u8', 1)->fill(5);
open my $file, '+<', $path or die "open: $!";
my $reopened = Data::NDArray::Shared->new($path, 'u8', 1);
is $reopened->generation, 1, 'reopen sees the published generation';
write_at($file, 80, pack('Q<', 0));
my $repaired = Data::NDArray::Shared->new($path, 'u8', 1);
is $repaired->generation, 2, 'repairing torn strides publishes a change';
is_deeply [$repaired->strides], [1], 'the reopened handle sees repaired strides';
my $dead_writer = fork // die "fork: $!";
_exit(0) unless $dead_writer;
waitpid($dead_writer, 0);
sysseek($file, -1, 2) >= 0 or die "seek to data: $!";
syswrite($file, pack('C', 6)) == 1 or die "write data: $!";
write_at($file, WLOCK_OFFSET, pack('L<', 0x80000000 | $dead_writer));
is $repaired->get(0), 6, 'a reader recovers the lock of a killed writer';
is $repaired->generation, 3, 'recovering a killed writer publishes its writes';
write_at($file, GENERATION_OFFSET, pack('L<', 0xffffffff));
is $reopened->generation, 0xffffffff, 'reopened handle sees a shared 32-bit value';

my $waiter = spawn_waiter($reopened, 0xffffffff, undef);
ok parked_in_futex($waiter->[0]), 'writable child has parked in a futex';
is waiter_count($file), 1, 'a parked child is registered in the waiter count';
sysseek($file, -1, 2) >= 0 or die "seek to data: $!";
syswrite($file, pack('C', 73)) == 1 or die "write data: $!";
is $reopened->generation, 0xffffffff, 'unlocked write leaves the generation alone';
$writer->touch;
is $reopened->generation, 0, 'touch wraps the generation to zero';
check_waiter($waiter, 0, 73);
is waiter_count($file), 0, 'a woken child unregisters';
is $reopened->wait_for_change(0, 0.01), undef, 'writable wait can time out';
is waiter_count($file), 0, 'a timed-out waiter unregisters';

my @orphaned_wake = map { spawn_waiter($reopened, 0, $_) } (undef, 600);
ok parked_in_futex($_->[0]), 'child parked before an interrupted publication' for @orphaned_wake;
write_at($file, WAITER_COUNT_OFFSET, pack('L<', 0));
write_at($file, GENERATION_OFFSET, pack('L<', 1));
check_waiter($_, 1, 73, 4) for @orphaned_wake;
is waiter_count($file), 0, 'unregistering from a zeroed hint cannot underflow';

{
    local $SIG{ALRM} = sub { die "finite wait hung\n" };
    alarm 5;
    my $start = time;
    my $next = eval { $reopened->wait_for_change(1, 2.2) };
    alarm 0;
    is $@, '', 'finite wait across slices completes before the alarm';
    is $next, undef, 'finite wait across slices times out without a change';
    cmp_ok time - $start, '>=', 2.15, 'finite wait continues past the first slice';
}

write_at($file, WAITER_COUNT_OFFSET, pack('L<', 0xfffffffe));
my $saturated = spawn_waiter($reopened, 1, undef);
ok parked_in_futex($saturated->[0]), 'child can park with a saturated hint';
is waiter_count($file), 0xffffffff, 'the count saturates at the maximum';
$writer->touch;
check_waiter($saturated, 2, 73);
is waiter_count($file), 0xffffffff, 'saturation preserves the wake hint';
write_at($file, WAITER_COUNT_OFFSET, pack('L<', 0));

my $dead = spawn_waiter($reopened, 2, undef);
ok parked_in_futex($dead->[0]), 'child is registered before it is killed';
kill 'KILL', $dead->[0] or die "kill: $!";
waitpid($dead->[0], 0);
is waiter_count($file), 1, 'killing a waiter leaves an overcount';
my $before_freeze = spawn_waiter($reopened, 2, undef);
ok parked_in_futex($before_freeze->[0]), 'child is waiting when its array freezes';
is waiter_count($file), 2, 'a new waiter registers despite the stale count';

$writer->freeze;
check_waiter($before_freeze, 3, 73);
is waiter_count($file), 1, 'freeze wakes the live waiter despite the stale count';
my $ro = Data::NDArray::Shared->new_readonly($path);
for my $frozen ($writer, $reopened, $ro) {
    eval { $frozen->touch };
    like $@, qr/touch: array is frozen \(read-only\)/, 'touch rejects a sealed array';
    is $frozen->generation, 3, 'the final generation includes the freeze';
    is $frozen->wait_for_change(2), 3, 'frozen handle returns the final generation immediately';
    local $SIG{ALRM} = sub { die "frozen wait blocked\n" };
    alarm 1;
    my $next = eval { $frozen->wait_for_change(3) };
    alarm 0;
    is $@, '', 'frozen handle returns before the alarm';
    is $next, undef, 'frozen handle returns undef for its final generation';
}
is waiter_count($file), 1, 'frozen waits leave the waiter count alone';

done_testing;

sub spawn_waiter {
    my ($array, $expected, $timeout) = @_;
    pipe(my $reader, my $sender) or die "pipe: $!";
    my $pid = fork // die "fork: $!";
    if (!$pid) {
        close $reader;
        my $action = POSIX::SigAction->new(sub { syswrite($sender, 'S') }, POSIX::SigSet->new, 0);
        POSIX::sigaction(SIGUSR1, $action) or _exit(4);
        alarm 5;
        my $next = $array->wait_for_change($expected, $timeout);
        _exit(2) unless defined $next;
        my $byte = unpack('P1', pack('J', $array->ptr));
        my $result = pack('L<', $next) . $byte;
        _exit(syswrite($sender, $result) == length($result) ? 0 : 3);
    }
    close $sender;
    return [$pid, $reader];
}

sub parked_in_futex {
    my ($pid) = @_;
    state $named = wchan_names_symbols();
    my $deadline = time + 1;
    do {
        if ($named) {
            return 1 if proc_field($pid, 'wchan') =~ /futex/;
        } elsif (proc_field($pid, 'stat') =~ /.*\)\s+S\s/s) {
            select undef, undef, undef, 0.2;
            return 1;
        }
    } while time < $deadline;
    return 0;
}

sub wchan_names_symbols {
    pipe(my $reader, my $sender) or die "pipe: $!";
    my $pid = fork // die "fork: $!";
    if (!$pid) { close $sender; sysread($reader, my $byte, 1); _exit(0) }
    close $reader;
    my $deadline = time + 1;
    my $where = '';
    $where = proc_field($pid, 'wchan') until $where =~ /[a-z]/ || time > $deadline;
    close $sender;
    waitpid($pid, 0);
    return $where =~ /[a-z]/;
}

sub proc_field {
    my ($pid, $name) = @_;
    open my $fh, '<', "/proc/$pid/$name" or return '';
    return scalar(<$fh>) // '';
}

sub check_waiter {
    my ($waiter, $expected, $byte, $timeout) = @_;
    my ($pid, $reader) = @$waiter;
    my $result = '';
    if (IO::Select->new($reader)->can_read($timeout // 1)) {
        sysread($reader, $result, 5);
    } else {
        kill 'KILL', $pid;
    }
    waitpid($pid, 0);
    is $?, 0, 'waiting child completed';
    is $result, pack('L<C', $expected, $byte), 'wait returns the new generation and data is visible';
}

sub write_at {
    my ($file, $offset, $bytes) = @_;
    sysseek($file, $offset, 0) == $offset or die "seek: $!";
    syswrite($file, $bytes) == length($bytes) or die "write: $!";
}

sub waiter_count {
    my ($file) = @_;
    sysseek($file, WAITER_COUNT_OFFSET, 0) == WAITER_COUNT_OFFSET or die "seek: $!";
    sysread($file, my $bytes, 4) == 4 or die "read waiter count: $!";
    return unpack('L<', $bytes);
}
