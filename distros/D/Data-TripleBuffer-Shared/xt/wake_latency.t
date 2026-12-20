use strict;
use warnings;
use IO::Select;
use POSIX qw(_exit);
use Test::More;
use Time::HiRes qw(clock_gettime CLOCK_MONOTONIC usleep);
use Data::TripleBuffer::Shared;

plan skip_all => 'author test (set AUTHOR_TESTING=1)' unless $ENV{AUTHOR_TESTING};
plan skip_all => 'requires procfs in the test PID namespace' unless (readlink('/proc/self') // '') eq "$$";

my $samples = 50;
my $tb = Data::TripleBuffer::Shared->new(undef, 'u8', [1]);
pipe(my $reply_r, my $reply_w) or die "pipe: $!";

my $pid = fork // die "fork: $!";
if (!$pid) {
    close $reply_r;
    alarm 20;
    for my $previous (0 .. $samples - 1) {
        syswrite($reply_w, 'W') == 1 or _exit(2);
        my $seq = $tb->wait_for_publish($previous, 2);
        my $sample = pack('Qd', $seq // 0, monotonic());
        syswrite($reply_w, $sample) == length($sample) or _exit(3);
    }
    _exit(0);
}
close $reply_w;
my $io = IO::Select->new($reply_r);
my @latency;
my @seen;
for my $n (1 .. $samples) {
    die 'waiter did not announce its next wait' unless reply(1) eq 'W';
    unless (parked_in_futex($pid)) {
        kill 9, $pid;
        waitpid($pid, 0);
        plan skip_all => 'cannot observe a parked futex waiter via procfs' if $n == 1;
        BAIL_OUT("waiter did not park for publication $n");
    }
    my $slot = $tb->writer_slot;
    die 'no writable slot' unless defined $slot;
    $tb->write($slot, chr($n));
    my $start = monotonic();
    $tb->publish($slot, $n);
    my ($seq, $end) = unpack('Qd', reply(length(pack('Qd', 0, 0))));
    push @seen, $seq;
    push @latency, 1000 * ($end - $start);
}
waitpid($pid, 0);
is $?, 0, 'waiter exited successfully';
is_deeply \@seen, [1 .. $samples], 'parked waiter observed every publication';
@latency = sort { $a <=> $b } @latency;
my $middle = $samples / 2;
my $median = ($latency[$middle - 1] + $latency[$middle]) / 2;
my $p90 = $latency[int(0.90 * $samples) - 1];
cmp_ok $median, '<', 15, 'median wake latency is under 15 ms';
cmp_ok $p90, '<', 30, 'p90 wake latency is under 30 ms';
diag sprintf 'publish-to-waiter latency over %d samples: median %.3f ms, p90 %.3f ms',
    $samples, $median, $p90;

done_testing;

sub monotonic { clock_gettime(CLOCK_MONOTONIC) }

sub reply {
    my ($length) = @_;
    my $bytes = '';
    while (length($bytes) < $length) {
        die 'waiter response timed out' unless $io->can_read(3);
        my $n = sysread($reply_r, $bytes, $length - length($bytes), length($bytes));
        die 'waiter pipe closed' unless $n;
    }
    return $bytes;
}

sub parked_in_futex {
    my ($child) = @_;
    my $deadline = monotonic() + 0.2;
    while (monotonic() < $deadline) {
        open my $wchan, '<', "/proc/$child/wchan" or return;
        return 1 if (<$wchan> // '') =~ /futex/;
        usleep 250;
    }
    return;
}
