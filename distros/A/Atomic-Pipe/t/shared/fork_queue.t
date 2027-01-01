use Test2::V0;
use Atomic::Pipe;
use Test2::Util qw/CAN_REALLY_FORK/;
use POSIX ();

skip_all "Needs a real fork" unless CAN_REALLY_FORK;

# A forked child inherits the writer's queued output. It must not send it:
# the parent still holds those frames and sends them itself.

for my $case ('writes a message', 'writes a burst', 'only drops the writer') {
    subtest "the child $case" => sub {
        my ($r, $w) = Atomic::Pipe->pair(mixed_data_mode => 1);
        $w->write_blocking(0);
        $r->read_blocking(0);

        my @got;
        my $read = sub {
            while (my (undef, $data) = $r->get_line_burst_or_data) { push @got => $data }
        };

        my $n = 0;
        until ($w->pending_output) {
            $w->write_message("parent " . $n++);
            die "pipe never filled" if $n > 1_000_000;
        }
        $read->();    # makes room, so a child that sends the queue does not have to wait

        my $pid = fork // die "Could not fork: $!";
        unless ($pid) {
            alarm 10;
            $w->write_message("child") if $case =~ m/message/;
            $w->write_burst("child")   if $case =~ m/burst/;
            $w = undef;    # DESTROY
            POSIX::_exit(0);
        }
        waitpid($pid, 0);
        is($?, 0, "child exited cleanly");

        $w->close;    # sends the queue
        $read->();
        is(
            \@got,
            [(map { "parent $_" } 0 .. $n - 2), $case =~ m/writes/ ? "child" : (), "parent " . ($n - 1)],
            "each message arrived once"
        );
    };
}

done_testing;
