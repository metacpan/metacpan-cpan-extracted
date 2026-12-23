use Test2::V0;
use Test2::Util qw/CAN_REALLY_FORK/;
use Atomic::Pipe;
use Time::HiRes qw/sleep alarm/;
use POSIX ();

skip_all "Needs a real fork() and alarm()" unless CAN_REALLY_FORK && $^O ne 'MSWin32';

# A signal handler that writes to the same pipe while a write is blocked on a
# full pipe must not resend or drop queued parts. Its message follows the
# interrupted one, and a later message arrives on its own.
my ($r, $w) = Atomic::Pipe->pair;
# size() is undef where the OS cannot report the pipe size (F_GETPIPE_SZ).
my $big = 'x' x (8 * ($r->size || 65536));

my $pid = fork // die "Could not fork: $!";
unless ($pid) {
    $r->close;
    my $fired = 0;
    local $SIG{ALRM} = sub { $fired++; $w->write_message("from the handler") };
    alarm 0.3;
    $w->write_message($big);
    $w->write_message("after");
    $w->close;
    POSIX::_exit($fired ? 0 : 1);
}

$w->close;

# Let the writer block on the full pipe so the alarm interrupts it.
sleep 2;

is($r->read_message, $big,               "interrupted message arrives intact");
is($r->read_message, "from the handler", "handler's message follows it");
is($r->read_message, "after",            "next message is not merged with a stray part");
is($r->read_message, undef,              "nothing else");

waitpid($pid, 0);
is($? >> 8, 0, "the alarm fired during the write");

done_testing;
