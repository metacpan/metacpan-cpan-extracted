use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use Fcntl qw(O_RDWR SEEK_SET);
use POSIX ();
use Time::HiRes qw(time);
use Data::HierTimingWheel::Shared;

my $dir = tempdir(CLEANUP => 1);
my $path = "$dir/wheel";
my $w = Data::HierTimingWheel::Shared->new($path, 2, 4, 4);
sysopen my $fh, $path, O_RDWR or die "open: $!";

my $pid = fork;
die "fork: $!" unless defined $pid;
if (!$pid) {
    my $rw;
    sysopen $rw, $path, O_RDWR or POSIX::_exit(1);
    for (1 .. 5_000_000) {
        for my $levels (16, 4) {
            sysseek $rw, 12, SEEK_SET;
            syswrite $rw, pack('L<', $levels);
        }
    }
    POSIX::_exit(0);
}

my ($opened, $bad) = (0, 0);
my $deadline = time + 2;
while (time < $deadline) {
    my $peer = eval { Data::HierTimingWheel::Shared->new_from_fd(fileno $fh) } or next;
    $opened++;
    $bad++ if $peer->num_levels != 4 || $peer->max_delay != 15;
}
kill 'KILL', $pid;
waitpid $pid, 0;
sysseek $fh, 12, SEEK_SET;
syswrite $fh, pack('L<', 4);

cmp_ok $opened, '>', 0, 'attach succeeds while a peer rewrites the header';
is $bad, 0, 'attach never caches geometry it did not validate';
is $w->num_levels, 4, 'creator keeps its validated geometry';

done_testing;
