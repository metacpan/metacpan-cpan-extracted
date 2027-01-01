use Test2::V0;
use Atomic::Pipe;
use POSIX ();

# A hard, non-retryable syswrite failure (EBADF) must throw, not retry
# forever. Build a pipe object whose write handle is really the read end
# of a pipe so every syswrite fails with EBADF.
pipe(my $rh, my $wh) or die "Could not create pipe: $!";
my $p = bless({wh => $rh}, 'Atomic::Pipe');

my @warnings;
local $SIG{__WARN__} = sub { push @warnings => @_ };

my $err = dies {
    local $SIG{ALRM} = sub { die "TIMEOUT - _write_burst hung in retry loop\n" };
    alarm 10;
    $p->write_burst("hello");
};
alarm 0;

ok($err, "hard syswrite error threw an exception");
unlike($err, qr/TIMEOUT/, "did not hang in the retry loop");
like($err, qr/invalid state/i, "pipe was marked invalid");

like(
    dies { $p->write_burst("again") },
    qr/invalid state/i,
    "pipe stays invalid after a hard write error"
);

# The error stays when the cause of it goes away. The caller knows that the
# first message was not sent, so the reader must not get it later.
for my $method (qw/write_message write_burst/) {
    my ($r, $w) = Atomic::Pipe->pair;
    my $fd = fileno($w->wh);

    my $saved = POSIX::dup($fd);
    POSIX::close($fd);
    like(dies { $w->$method('first') }, qr/invalid state 'syswrite failed: /, "$method dies if the write fails");
    POSIX::dup2($saved, $fd);
    POSIX::close($saved);

    ok(!$w->pending_output, "the message is not queued");
    like(dies { $w->$method('second') }, qr/invalid state 'syswrite failed: /, "$method dies again on a pipe that works again");
    ok(lives { $w->flush; $w->close }, "flush() and close() have nothing to send");
    is($r->read_message, undef, "the reader gets nothing");
}

done_testing;
