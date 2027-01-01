use Test2::V0;
use Atomic::Pipe;
use Time::HiRes qw/time usleep/;

skip_all "needs fork and signals" if $^O eq 'MSWin32';

# A signal handler that dies while a message is being written must not make
# the writer send a part twice, or leave only some of a message's parts
# queued.
our $in   = 0;
my  $died = 0;

# The handler reports each signal through this pipe, and the next one is only
# sent after that. FreeBSD queues every signal. After a pause, perl would get
# them all at once, and at 120 waiting signals it dies in the middle of a
# statement.
pipe(my $seen_r, my $seen_w) or die "Could not create a pipe: $!";
$SIG{USR1} = sub { syswrite($seen_w, '.'); return unless $in; $in = 0; $died++; die "signal\n" };

for my $size (5, 10_000) {
    my ($r, $w) = Atomic::Pipe->pair;

    my $rpid = fork // die "Could not fork: $!";
    unless ($rpid) {
        $w->close;
        my ($n, $bad, $lost, %seen) = (0, 0, 0);
        while (1) {
            my $msg = eval { $r->read_message };
            unless (defined $msg) { $@ ? $lost++ : last; next }
            my ($seq, $body) = split /:/, $msg, 2;
            $bad++ if $seen{$seq}++ || length($body) != $size;
            $n++;
        }
        print STDERR "# read $n messages: $bad repeated or wrong length, $lost lost\n" if $bad || $lost;
        exit($bad || $lost ? 1 : 0);
    }
    $r->close;

    my $ppid = $$;
    my $kpid = fork // die "Could not fork: $!";
    unless ($kpid) {
        while (kill USR1 => $ppid) {
            sysread($seen_r, my $seen, 1);
            usleep(50 + int rand 200);
        }
        exit 0;
    }

    $died = 0;
    my ($seq, $body, $end) = (0, 'x' x $size, time + 1);
    while (time < $end) {
        $seq++;
        eval { $in = 1; $w->write_message("$seq:$body"); $in = 0; 1 };
        $in = 0;
    }
    kill KILL => $kpid;
    waitpid($kpid, 0);
    $w->close;
    waitpid($rpid, 0);
    my $status = $?;

    ok($died, "$size-byte messages: handlers died during writes");
    is($status >> 8, 0, "$size-byte messages: none repeated, cut short or lost");
}

done_testing;
