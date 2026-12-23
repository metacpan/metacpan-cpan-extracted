use Test2::V0;
use Atomic::Pipe;
use Test2::Util qw/CAN_REALLY_FORK/;
use POSIX ();

skip_all "Needs a real fork" unless CAN_REALLY_FORK;

# A forked child inherits the writer's queued output. It must not send it:
# the parent still holds those frames and sends them itself.

my ($r, $w) = Atomic::Pipe->pair;
$w->write_blocking(0);
$r->read_blocking(0);

my $n = 0;
until ($w->pending_output) {
    $w->write_message("parent " . $n++);
    die "pipe never filled" if $n > 1_000_000;
}

my $pid = fork // die "Could not fork: $!";
unless ($pid) {
    alarm 10;    # the old code blocked here flushing the parent's queue
    $w->write_message("child");
    $w = undef;    # DESTROY
    POSIX::_exit(0);
}

my (%seen, @dups);
my $read = sub {
    while (defined(my $msg = $r->read_message)) {
        push @dups => $msg if $seen{$msg}++;
    }
};

my $deadline = time + 20;
until (waitpid($pid, POSIX::WNOHANG()) == $pid) {
    die "child did not finish" if time > $deadline;
    $read->();
    $w->flush;
}
is($?, 0, "child exited cleanly");

while ($w->pending_output) { $read->(); $w->flush }
$w->close;
$r->read_blocking(1);
$read->();

is(\@dups, [], "no message arrived twice");
ok($seen{child}, "the child's own message arrived");
is([grep { !$seen{"parent $_"} } 0 .. $n - 1], [], "every parent message arrived");

done_testing;
