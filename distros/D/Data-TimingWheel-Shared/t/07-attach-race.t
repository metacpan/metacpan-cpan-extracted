use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use Fcntl qw(O_RDWR SEEK_SET);
use POSIX ();
use Time::HiRes qw(time);
use Data::TimingWheel::Shared;

my $dir = tempdir(CLEANUP => 1);
my $path = "$dir/wheel";
my $w = Data::TimingWheel::Shared->new($path, 8, 4);
sysopen my $fh, $path, O_RDWR or die "open: $!";

my $pid = fork;
die "fork: $!" unless defined $pid;
if (!$pid) {
    my $rw;
    sysopen $rw, $path, O_RDWR or POSIX::_exit(1);
    for (1 .. 5_000_000) {
        for my $slots (1 << 24, 8) {
            sysseek $rw, 8, SEEK_SET;
            syswrite $rw, pack('L<', $slots);
        }
    }
    POSIX::_exit(0);
}

my ($opened, $bad) = (0, 0);
my $deadline = time + 2;
while (time < $deadline) {
    my $peer = eval { Data::TimingWheel::Shared->new_from_fd(fileno $fh) } or next;
    $opened++;
    $bad++ if $peer->num_slots != 8;
}
kill 'KILL', $pid;
waitpid $pid, 0;
sysseek $fh, 8, SEEK_SET;
syswrite $fh, pack('L<', 8);

cmp_ok $opened, '>', 0, 'attach succeeds while a peer rewrites the header';
is $bad, 0, 'attach never caches geometry it did not validate';
is $w->num_slots, 8, 'creator keeps its validated geometry';

done_testing;
