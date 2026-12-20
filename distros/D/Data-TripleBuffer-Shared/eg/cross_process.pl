use strict;
use warnings;
use POSIX qw(_exit);
use Time::HiRes qw(time);
use Data::TripleBuffer::Shared;

my $tb = Data::TripleBuffer::Shared->new(undef, 'f32', [32768, 3]);
my $pid = fork // die "fork: $!";
if (!$pid) {
    my $slot = $tb->writer_slot;
    die "no writable slot" unless defined $slot;
    $tb->write($slot, pack('f*', (1, 2, 3) x 32768));
    $tb->publish($slot, time);
    _exit(0);
}

defined($tb->wait_for_publish(0, 2)) or die "worker did not publish";
my ($slot, $seq, $stamp) = $tb->acquire_latest;
my $address = $tb->ptr($slot);
printf "frame %d at %.6f: %d bytes at 0x%x\n", $seq, $stamp, $tb->frame_bytes, $address;
$tb->release($slot);
waitpid($pid, 0);
die "worker failed" if $?;
