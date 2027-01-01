use Test2::V0;
use Atomic::Pipe;

skip_all "only Windows needs its own way to make a pipe" unless $^O eq 'MSWin32';

# A pipe from perl's pipe() holds only 512 bytes on Windows.
for my $make (qw/pair new/) {
    my ($r, $w) = Atomic::Pipe->$make;
    $w //= $r;    # new() returns one object for both ends
    $w->write_blocking(0);
    $w->write_message('x' x 1000) for 1 .. 50;
    ok(!$w->pending_output, "$make() makes a pipe with room for 50 messages");
    is(length($r->read_message), 1000, 'the reader gets a message') for 1 .. 50;
}

done_testing;
