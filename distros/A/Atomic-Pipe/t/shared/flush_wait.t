use Test2::V0;
use Atomic::Pipe;
use Time::HiRes qw/time sleep/;

skip_all "needs fork" if $^O eq 'MSWin32';

# If a writer set to block has a non-blocking handle, flush() must wait for
# the reader to make room, not spin on a full pipe.
my ($r, $w) = Atomic::Pipe->pair;
$w->write_blocking(0);
$w->write_message("x" x 1000) until $w->pending_output;

my $pid = fork // die "Could not fork: $!";
unless ($pid) {
    $w->close;
    sleep 1;
    1 while defined $r->read_message;
    exit 0;
}
$r->close;

my ($user, $sys) = times;
my $start = time;
$w->flush(blocking => 1);
my $waited = time - $start;
my ($user2, $sys2) = times;
my $cpu = ($user2 - $user) + ($sys2 - $sys);

ok(!$w->pending_output, "everything was sent");
ok($waited > 0.5, "the flush waited for the reader");
ok($cpu < $waited / 2, "the flush did not spin while it waited") or diag "cpu $cpu of $waited seconds";

$w->close;
waitpid($pid, 0);

done_testing;
