use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use POSIX qw(_exit WNOHANG);
use Time::HiRes qw(clock_gettime CLOCK_MONOTONIC sleep);
use Data::RingBuffer::Shared;

my $pidns = (stat '/proc/self/ns/pid')[1]
    or plan skip_all => 'needs /proc/self/ns/pid';

sub now { clock_gettime(CLOCK_MONOTONIC) }

my $dir = tempdir(CLEANUP => 1);
my $class = 'Data::RingBuffer::Shared::Rec';
my $record = "\1\2\3\4\5\6\7\x08";
my $writers_off = 144;

sub hold_slot {
    my ($path, $ns, $pid) = @_;
    open my $raw, '+<:raw', $path or die $!;
    sysseek($raw, $writers_off, 0) // die $!;
    syswrite($raw, pack('QL', ($ns << 32) | $pid, $pid)) == 12 or die $!;
    close $raw;
}

sub sleeper {
    my $pid = fork // die $!;
    unless ($pid) { sleep 60; _exit(0) }
    $pid;
}

sub reap {
    my ($pid, $limit) = @_;
    my $deadline = now() + $limit;
    while (now() < $deadline) {
        return $? if waitpid($pid, WNOHANG) == $pid;
        sleep 0.02;
    }
    kill 'KILL', $pid;
    waitpid $pid, 0;
    undef;
}

{
    my $path = "$dir/unknown-dead";
    my $ring = $class->new($path, 1, 8);
    my $dead = fork // die $!;
    _exit(0) unless $dead;
    waitpid $dead, 0;
    hold_slot($path, 0, $dead);
    my $start = now();
    my $pid = fork // die $!;
    unless ($pid) { alarm 8; _exit($ring->write($record) == 0 ? 0 : 1) }
    is reap($pid, 8), 0, 'a dead owner of unknown PID namespace is reclaimed';
    cmp_ok now() - $start, '<', 5, 'reclaimed after the recovery delay';
    is $ring->read_seq(0), $record, 'record written after the takeover';
}

{
    my $path = "$dir/unknown-live";
    my $ring = $class->new($path, 1, 8);
    my $owner = sleeper();
    hold_slot($path, 0, $owner);
    my $pid = fork // die $!;
    unless ($pid) { alarm 12; _exit($ring->write($record) == 0 ? 0 : 1) }
    sleep 3;
    is waitpid($pid, WNOHANG), 0, 'a live owner of unknown PID namespace keeps its slot';
    kill 'KILL', $owner;
    waitpid $owner, 0;
    is reap($pid, 6), 0, 'the slot is reclaimed once that owner dies';
}

{
    my $path = "$dir/signal";
    my $ring = $class->new($path, 1, 8);
    my $owner = sleeper();
    hold_slot($path, $pidns, $owner);
    my $pid = fork // die $!;
    unless ($pid) {
        local $SIG{ALRM} = sub { die "alarm\n" };
        alarm 1;
        my $ok = eval { $ring->write($record); 1 };
        _exit(!$ok && $@ eq "alarm\n" ? 0 : 1);
    }
    is reap($pid, 5), 0, 'a Perl signal handler runs while write waits for a slot';
    kill 'KILL', $owner;
    waitpid $owner, 0;
    is $ring->head, 1, 'the interrupted write claimed its sequence';
    is $ring->count, 0, 'the interrupted write published nothing';
}

done_testing;
