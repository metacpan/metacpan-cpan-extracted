use Test2::V0;
use Atomic::Pipe;
use Time::HiRes ();
use POSIX ();

# A non-blocking reader whose handle was closed must report the error, not
# treat the pipe as empty forever.
my ($r, $w) = Atomic::Pipe->pair(read_blocking => 0);
is($r->read_message, undef, "an empty pipe has nothing to read");

close($r->rh);
# Perl warns about reading a closed handle, but only the croak matters here.
local $SIG{__WARN__} = sub { };
like(dies { $r->read_message }, qr/Could not read from the pipe/, "a closed read handle is reported");

for my $blocking (0, 1) {
    ($r, $w) = Atomic::Pipe->pair(read_blocking => $blocking);
    close($r->rh);
    local $SIG{ALRM} = sub { die "still waiting\n" };
    alarm 5;
    like(dies { $r->read_message }, qr/Could not read from the pipe/, "a handle closed before the first read is reported, read_blocking=$blocking");
    alarm 0;
}

if ($^O eq 'MSWin32') {
    done_testing;
    exit 0;    # no signals that interrupt a read
}

# A signal handler closes the reader while a read waits, and another pipe gets
# its descriptor. The read must not wait for that pipe. The timer repeats,
# because a signal that comes just before a system call does not interrupt it.
($r, $w) = Atomic::Pipe->pair;
my $fd = fileno($r->rh);
my ($other_r, $other_w) = Atomic::Pipe->pair;
my $signals = 0;
local $SIG{ALRM} = sub {
    $signals++;
    die "still waiting\n" if $signals > 2;
    return                if $signals > 1;
    $r->close;
    POSIX::dup2(fileno($other_r->rh), $fd);
};
Time::HiRes::alarm(0.2, 2);
like(dies { $r->read_message }, qr/Could not read from the pipe|Not a read handle/, "a handle closed by a signal handler is reported");
Time::HiRes::alarm(0);
POSIX::close($fd);

done_testing;
