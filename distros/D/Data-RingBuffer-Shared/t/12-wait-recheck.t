use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use POSIX qw(_exit);
use Time::HiRes qw(clock_gettime CLOCK_MONOTONIC);
use Data::RingBuffer::Shared;

sub now { clock_gettime(CLOCK_MONOTONIC) }

sub put_word {
    my ($fh, $offset, $bytes) = @_;
    sysseek($fh, $offset, 0) // die $!;
    syswrite($fh, $bytes) == length($bytes) or die $!;
}

my $dir = tempdir(CLEANUP => 1);
my $bytes = pack('Q', 123);
for my $case (['wake', 5], ['untimed', -1], ['long timeout', 5]) {
    my ($name, $timeout) = @$case;
    my $path = "$dir/$name";
    my $ring = Data::RingBuffer::Shared::Rec->new($path, 1, 8);
    open my $raw, '+<:raw', $path or die $!;
    my $pid = fork // die $!;
    unless ($pid) {
        alarm 6;
        _exit($ring->wait_for(0, $timeout) && ($ring->read_seq(0) // '') eq $bytes ? 0 : 1);
    }

    open my $proc, '<', "/proc/$pid/stat" or die $!;
    my $deadline = now() + 1;
    my $parked;
    until (now() >= $deadline) {
        sysseek($raw, 80, 0) // die $!;
        sysread($raw, my $waiters, 4) == 4 or die $!;
        next unless unpack('L', $waiters);
        sysseek($proc, 0, 0) // die $!;
        my $stat;
        if (sysread($proc, $stat, 4096) && $stat =~ /\) S /) {
            $parked = 1;
            last;
        }
    }
    ok $parked, "$name waiter parked before publication";

    my $published = now();
    if ($name eq 'wake') {
        $ring->write($bytes);
    } else {
        # Commit the record and futex word without issuing FUTEX_WAKE.
        put_word($raw, 136, $bytes);
        put_word($raw, 128, pack('Q', 2));
        put_word($raw, 64, pack('Q2', 1, 1));
        put_word($raw, 84, pack('L', 1));
    }
    waitpid $pid, 0;
    my $status = $?;
    my $elapsed = now() - $published;
    is $status, 0, "$name waiter saw the published record";
    if ($name eq 'wake') {
        cmp_ok $elapsed, '<', 1.5, 'futex wake beat the recheck interval';
    } else {
        cmp_ok $elapsed, '>', 0.5, "$name waiter was not woken by publication";
        cmp_ok $elapsed, '<', 3.5, "$name waiter observed publication on recheck";
    }
}

my $empty = Data::RingBuffer::Shared::Int->new(undef, 1);
my $start = now();
ok !$empty->wait_for(0, 2.15), 'long wait times out without publication';
my $elapsed = now() - $start;
cmp_ok $elapsed, '>=', 2.1, 'first slice does not shorten the overall timeout';
cmp_ok $elapsed, '<', 3.5, 'last slice honours the remaining timeout';

done_testing;
