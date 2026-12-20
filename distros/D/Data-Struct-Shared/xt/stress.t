use strict;
use warnings;
use List::Util qw(shuffle sum);
use POSIX ();
use Test::More;
use Time::HiRes qw(clock_gettime CLOCK_MONOTONIC);
use Data::Struct::Shared;

plan skip_all => 'author test (set AUTHOR_TESTING=1)' unless $ENV{AUTHOR_TESTING};
my $duration = $ENV{STRUCT_STRESS_SECONDS} // 20;
die 'STRUCT_STRESS_SECONDS must be between 1 and 25'
    unless $duration =~ /\A[0-9]+\z/ && $duration >= 1 && $duration <= 25;

my $s = Data::Struct::Shared->new_memfd('stress', [
    serial => 'u64', inverse => 'i64', scaled => 'f64', label => 'str[4096]',
    adds => 'u64', completed => 'u64[3]', checked => 'u64[3]',
]);
$s->set_many(serial => 0, inverse => 0, scaled => 0, label => '0:0:');
pipe my $gate, my $go or die $!;
my @pids;
local $SIG{ALRM} = sub { kill 'KILL', @pids if @pids; die "stress timed out\n" };
alarm($duration + 8);

for my $worker (0 .. 5) {
    my $pid = fork();
    die "fork: $!" unless defined $pid;
    if (!$pid) {
        close $go;
        POSIX::_exit(1) unless sysread($gate, my $start, 1) == 1;
        my $peer = Data::Struct::Shared->new_from_fd($s->memfd);
        srand(29 + $worker);
        my $end = clock_gettime(CLOCK_MONOTONIC) + $duration;
        my $n = 0;
        if ($worker < 3) {
            while (clock_gettime(CLOCK_MONOTONIC) < $end) {
                for (1 .. 32) {
                    my $token = 1 + int rand(0xffffffff);
                    my $len = int rand(4000);
                    my $label = "$token:$len:" . chr(65 + $token % 26) x $len;
                    my %values = (serial => $token, inverse => -$token, scaled => $token / 8, label => $label);
                    $peer->set_many(map { $_ => $values{$_} } shuffle keys %values);
                    $peer->add(adds => 1);
                    $n++;
                }
            }
            $peer->set_at('completed', $worker, $n);
        } else {
            while (clock_gettime(CLOCK_MONOTONIC) < $end) {
                for (1 .. 32) {
                    my ($token, $inverse, $scaled, $label);
                    if (rand() < 0.5) {
                        ($token, $inverse, $scaled, $label) = $peer->snapshot(qw(serial inverse scaled label));
                    } else {
                        my $snap = $peer->snapshot;
                        ($token, $inverse, $scaled, $label) = @$snap{qw(serial inverse scaled label)};
                    }
                    my ($id, $len, $payload) = split /:/, $label, 3;
                    if ($inverse != -$token || $scaled != $token / 8 || !defined($payload) ||
                        $id ne "$token" || $len != length($payload) ||
                        $payload ne chr(65 + $token % 26) x $len) {
                        warn "torn snapshot in reader $worker at token $token\n";
                        POSIX::_exit(2);
                    }
                    $n++;
                }
            }
            $peer->set_at('checked', $worker - 3, $n);
        }
        POSIX::_exit(0);
    }
    push @pids, $pid;
}
close $gate;
is syswrite($go, 'x' x @pids), scalar @pids, 'started all workers';
close $go;

while (@pids) {
    my $pid = shift @pids;
    my $reaped = waitpid($pid, 0);
    my $status = $?;
    is $reaped, $pid, 'reaped stress worker';
    is $status, 0, 'worker completed without a torn snapshot';
}
my @updates = map { $s->get_at('completed', $_) } 0 .. 2;
my @reads = map { $s->get_at('checked', $_) } 0 .. 2;
cmp_ok $_, '>', 0, 'worker made progress' for @updates, @reads;
is $s->get('adds'), sum(@updates), 'no atomic increments lost across writers';
diag sprintf '%d committed updates and %d snapshots in %d seconds', sum(@updates), sum(@reads), $duration;
alarm 0;
done_testing;
