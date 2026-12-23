use Test2::V0;
use Atomic::Pipe;
use Time::HiRes qw/sleep/;

skip_all "partial_timeout needs select() on pipes" if $^O eq 'MSWin32';

# A reader that is slow to read again after a message's deadline passed must
# still take the rest of the message if it is already in the pipe. The parts
# are written by hand, so the reader sees the first part alone.
my ($r, $w) = Atomic::Pipe->pair(read_blocking => 0, partial_timeout => 0.05);

sub part {
    my ($id, $data, $cont) = @_;
    my $frame = pack('l2L2', $$, 0, $id, length($data) | ($cont ? 0x20000000 : 0)) . $data;
    syswrite($w->wh, $frame) == length($frame) or die "Could not write: $!";
}

part(1, "first half, ");
is($r->read_message, undef, "the first part alone is not a message, and the pipe is now empty");

part(0, "second half", 1);
sleep 0.2;
is($r->read_message, "first half, second half", "the message arrives after the deadline");

done_testing;
