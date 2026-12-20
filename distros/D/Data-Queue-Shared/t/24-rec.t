use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use POSIX qw(_exit);
use Time::HiRes qw(clock_gettime CLOCK_MONOTONIC);
use Data::Queue::Shared::Rec;

sub parked_waiter {
    my ($queue, $pid, $kind) = @_;
    open my $proc, '<', "/proc/$pid/stat" or die $!;
    my $deadline = clock_gettime(CLOCK_MONOTONIC) + 1;
    while (clock_gettime(CLOCK_MONOTONIC) < $deadline) {
        next unless $queue->stats->{$kind};
        sysseek($proc, 0, 0) // die $!;
        my $stat;
        return 1 if sysread($proc, $stat, 4096) && $stat =~ /\) S /;
    }
    return 0;
}

my $class = 'Data::Queue::Shared::Rec';
my $dir = tempdir(CLEANUP => 1);
my $path = "$dir/rec";
my ($a, $b, $c, $d, $e) = map { pack('Q>C', $_, 255 - $_) } 0 .. 4;
my $q = $class->new($path, 3, 9, 0640);
is((stat $path)[2] & 0777, 0640, 'file mode');
is $q->capacity, 4, 'capacity rounded up';
is $q->record_size, 9, 'record size';
ok $q->is_empty, 'starts empty';
is $q->pop, undef, 'empty pop';
is $q->peek, undef, 'empty peek';
is $q->pop_wait(0), undef, 'zero timeout pop';
is_deeply [$q->pop_wait_multi(0)], [], 'zero-count wait does not block';

my $before = clock_gettime(CLOCK_MONOTONIC);
is $q->pop_wait(0.02), undef, 'positive pop timeout';
cmp_ok clock_gettime(CLOCK_MONOTONIC) - $before, '>=', 0.01, 'pop waits for its timeout';

for my $bad ('a' x 8, 'a' x 10) {
    eval { $q->push($bad) };
    like $@, qr/invalid record length.*9 bytes/, 'push rejects incorrect length';
    eval { $q->push_wait($bad, 0) };
    like $@, qr/invalid record length/, 'waiting push rejects incorrect length';
}
eval { $q->push_multi($a, 'bad') };
like $@, qr/invalid record length/, 'batch push rejects a short record';
eval { $q->push_wait_multi(0, $a, 'bad') };
like $@, qr/invalid record length/, 'waiting batch push rejects a short record';
is $q->size, 0, 'invalid inputs publish no records';

ok $q->push($a), 'push first record';
is $q->peek, $a, 'peek returns bytes';
ok $q->push_wait($b, 0), 'zero-timeout push on available slot';
is $q->push_multi($c, $d, $e), 2, 'batch inserts until full';
ok $q->is_full, 'queue becomes full';
ok !$q->push($e), 'full push fails';
$before = clock_gettime(CLOCK_MONOTONIC);
ok !$q->push_wait($e, 0.02), 'full push times out';
cmp_ok clock_gettime(CLOCK_MONOTONIC) - $before, '>=', 0.01, 'push waits for its timeout';
is_deeply [$q->pop_multi(2)], [$a, $b], 'batch pop returns FIFO bytes';
is $q->push_wait_multi(0, $e, $a, $b), 2, 'waiting batch starts wrapping and stops when full';
is_deeply [$q->pop_wait_multi(3, 0.1)], [$c, $d, $e], 'waiting batch pops across wrap';
is_deeply [$q->drain(1)], [$a], 'bounded drain returns remaining record';
is_deeply [$q->drain], [], 'empty drain';

$q->push_multi($b, $c);
$q->sync;
my $reopen = $class->new($path, 8, 9);
is $reopen->capacity, 4, 'reopen uses stored capacity';
is $reopen->peek, $b, 'reopened queue sees bytes';
eval { $class->new($path, 4, 10) };
like $@, qr/record_size does not match/, 'path reopen rejects a different record size';
eval { Data::Queue::Shared::Int->new($path, 4) };
like $@, qr/invalid or incompatible/, 'Int rejects record file';
eval { $class->new(undef, 2, 0) };
like $@, qr/invalid record_size/, 'zero-sized records rejected';
eval { $class->new_memfd('oversize', 2, 4294967296) };
like $@, qr/invalid record_size/, 'record size does not truncate';
eval { $class->new(undef, 4294967296, 1) };
like $@, qr/invalid capacity/, 'capacity does not truncate';

my $ro = $class->new_readonly($path);
is $ro->peek, $b, 'read-only peek sees first record';
is $ro->stats->{size}, 2, 'read-only stats';
for my $call (
    [push => $a], [push_wait => $a, 0], [push_multi => $a],
    [push_wait_multi => 0, $a], ['pop'], [pop_wait => 0],
    [pop_multi => 1], [pop_wait_multi => 1, 0], ['drain'], ['clear'], ['sync'], ['unlink'],
) {
    my ($method, @args) = @$call;
    eval { $ro->$method(@args) };
    like $@, qr/read-only/, "$method rejects read-only handle";
}

open my $raw, '+<:raw', $path or die $!;
sysseek($raw, 12, 0) // die $!;
syswrite($raw, pack('L', 0)) == 4 or die $!;
sysseek($raw, 60, 0) // die $!;
syswrite($raw, pack('L', 0xffffffff)) == 4 or die $!;
is $ro->record_size, 9, 'attached record size is cached';
is $ro->capacity, 4, 'attached capacity is cached';
is $ro->peek, $b, 'peek uses validated geometry';
eval { $class->new_readonly($path) };
like $@, qr/invalid or incompatible/, 'new attachments reject corrupted geometry';
close $raw or die $!;
is_deeply [$q->drain], [$b, $c], 'pop uses validated geometry';
ok $q->push($d) && !$q->is_empty, 'push uses validated geometry';
$q->clear;
ok $q->is_empty, 'clear discards record';
$q->unlink;

my $legacy = "$dir/legacy";
open my $old, '>:raw', $legacy or die $!;
print {$old} pack('L4 Q5 x8 Q x56 Q x120 QqQq',
    0x51554531, 2, 0, 2, 288, 256, 0, 0, 0, 0, 1, 1, -17, 1, 0);
close $old or die $!;
my $int = Data::Queue::Shared::Int->new($legacy, 9);
is $int->pop, -17, 'released v2 queue data opens';
ok $int->push(29) && $int->push(31), 'released v2 queue remains writable';
is_deeply [$int->drain], [29, 31], 'new integer values survive slot reuse';

my $mem = $class->new_memfd('rec', 2, 9);
my $fd = $mem->eventfd;
my $dup = $class->new_from_fd($mem->memfd);
$dup->eventfd_set($fd);
undef $dup;
my $pid = fork // die $!;
unless ($pid) {
    my $peer = $class->new_from_fd($mem->memfd);
    $peer->eventfd_set($fd);
    _exit(1) unless $peer->record_size == 9 && $peer->push($a);
    $peer->notify;
    _exit(0);
}
waitpid $pid, 0;
is $?, 0, 'memfd child produced a record';
is $mem->eventfd_consume, 1, 'borrowed eventfd survives attachment destruction and notifies across fork';
is $mem->pop, $a, 'parent receives the memfd record';
$dup = $class->new_from_fd($mem->memfd);
cmp_ok $dup->memfd, '!=', $mem->memfd, 'memfd attachment duplicates descriptor';
undef $mem;
ok $class->new_from_fd($dup->memfd)->push($b), 'descriptor survives original handle destruction';
is $dup->pop, $b, 'attachments share records';

my $anon = $class->new(undef, 2, 9);
$pid = fork // die $!;
unless ($pid) {
    my @got = $anon->pop_wait_multi(2, 4);
    _exit(@got && $got[0] eq $c ? 0 : 1);
}
ok parked_waiter($anon, $pid, 'pop_waiters'), 'child parked as a consumer';
$before = clock_gettime(CLOCK_MONOTONIC);
ok $anon->push($c), 'parent publishes an anonymous record to wake child';
waitpid $pid, 0;
is $?, 0, 'blocked consumer receives the record';
cmp_ok clock_gettime(CLOCK_MONOTONIC) - $before, '<', 0.5, 'consumer wake beat the recheck interval';

is $anon->push_multi($a, $b), 2, 'full queue for producer wait';
$pid = fork // die $!;
unless ($pid) {
    _exit($anon->push_wait_multi(4, $d) == 1 ? 0 : 1);
}
ok parked_waiter($anon, $pid, 'push_waiters'), 'child parked as a producer';
$before = clock_gettime(CLOCK_MONOTONIC);
is $anon->pop, $a, 'parent frees a slot to wake child';
waitpid $pid, 0;
is $?, 0, 'blocked producer completes';
cmp_ok clock_gettime(CLOCK_MONOTONIC) - $before, '<', 0.5, 'producer wake beat the recheck interval';
is_deeply [$anon->drain], [$b, $d], 'producer wraps into freed slot without reordering';

my $wide = $class->new(undef, 4, 73);
my $rounds = 2_000;
pipe(my $go, my $start) or die $!;
my @kids;
for my $writer (1, 2) {
    my $child = fork // die $!;
    if (!$child) {
        close $start;
        sysread($go, my $signal, 1) == 1 or _exit(2);
        for my $seq (1 .. $rounds) {
            my $record = pack('LLC', $writer, $seq, 255) . (chr($seq % 251) x 64);
            $wide->push_wait($record, 2) or _exit(3);
        }
        _exit(0);
    }
    push @kids, $child;
}
close $go;
syswrite($start, 'xx') == 2 or die $!;
close $start;
my @seen = (0, 0, 0);
my $bad = 0;
for (1 .. 2 * $rounds) {
    my $record = $wide->pop_wait(2);
    last unless defined $record;
    my ($writer, $seq, $flag) = unpack('LLC', $record);
    if ($writer != 1 && $writer != 2) {
        ++$bad;
        next;
    }
    ++$bad unless length($record) == 73 && $seq == ++$seen[$writer]
        && $flag == 255 && substr($record, 9) eq chr($seq % 251) x 64;
}
for my $child (@kids) {
    waitpid $child, 0;
    is $?, 0, 'record producer finished';
}
is $bad, 0, 'all received records are intact and ordered per producer';
is_deeply [@seen[1, 2]], [$rounds, $rounds], 'both producers delivered every record';

done_testing;
