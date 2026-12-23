use Test2::V0;
use Test2::Util qw/CAN_REALLY_FORK/;
use Atomic::Pipe;
use Time::HiRes qw/sleep alarm time/;
use POSIX ();

skip_all "Needs a real fork() and alarm()" unless CAN_REALLY_FORK && $^O ne 'MSWin32';

# A signal handler that dies while a blocking write_message() waits on a full
# pipe must leave the rest of the message queued, so later writes send it
# intact instead of merging it with the next message.
my ($r, $w) = Atomic::Pipe->pair;
# size() is undef where the OS cannot report the pipe size (F_GETPIPE_SZ).
my $big = 'x' x (8 * ($r->size || 65536));

my $pid = fork // die "Could not fork: $!";
unless ($pid) {
    $r->close;
    my $start = time;
    my $ok    = eval {
        local $SIG{ALRM} = sub { die "timeout\n" };
        alarm 0.3;
        $w->write_message($big);
        alarm 0;
        1;
    };

    # The timeout must fire while the reader is still asleep and part of the
    # message is still waiting to be written.
    my $interrupted = !$ok && time - $start < 1.5 && $w->pending_output;

    $w->write_message("second");
    $w->close;
    POSIX::_exit($interrupted ? 0 : 1);
}

$w->close;

# Let the writer block on the full pipe and time out.
sleep 2;

is($r->read_message, $big,     "interrupted message arrives intact");
is($r->read_message, "second", "next message arrives on its own");
is($r->read_message, undef,    "nothing else");

waitpid($pid, 0);
is($? >> 8, 0, "the alarm interrupted the blocked write promptly");

done_testing;
