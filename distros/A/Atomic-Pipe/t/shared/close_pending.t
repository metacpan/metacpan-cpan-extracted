use Test2::V0;
use Atomic::Pipe;
use Time::HiRes ();

# Closing the write side with pending (non-blocking) output must flush it,
# not silently drop it and then croak from DESTROY.

my @warnings;
local $SIG{__WARN__} = sub { push @warnings => @_ };

subtest 'close() flushes pending output' => sub {
    my ($r, $w) = Atomic::Pipe->pair;
    $w->write_blocking(0);
    $r->read_blocking(0);

    # Write numbered bursts until one actually hits EAGAIN and gets buffered.
    my $n = 0;
    until ($w->pending_output) {
        $w->write_burst(sprintf("%06d\n", $n++)) or die "burst too big";
        die "pipe never filled" if $n > 1_000_000;
    }

    # Drain the pipe so the flush inside close() can succeed.
    my %seen;
    my $consume = sub {
        while ($r->fill_buffer) { }
        my $buff = delete $r->{in_buffer};
        $seen{$1}++ while defined($buff) && $buff =~ /(\d{6})\n/g;
    };
    $consume->();

    $w->close;
    ok(!$w->pending_output, "no pending output after close()");

    $consume->();

    is([grep { $seen{$_} != 1 } keys %seen], [], "no missing or duplicated bursts");
    is(scalar(keys %seen), $n, "every burst written before close() was received");
};

subtest 'close(discard => 1) drops pending output' => sub {
    my ($r, $w) = Atomic::Pipe->pair;
    $w->write_blocking(0);
    $w->write_message('x' x 1_000_000);    # only some of its parts fit in the pipe
    ok($w->pending_output, "the rest is queued");

    local $SIG{ALRM} = sub { die "close() waited for the reader\n" };
    alarm 10;
    ok(lives { $w->close(discard => 1) }, "close() did not wait for the reader") or diag($@);
    alarm 0;
    ok(!$w->pending_output, "nothing is queued now");

    like(dies { $r->read_message }, qr/the pipe closed before the message finished/, "the reader reports the dropped message");
    is($r->read_message, undef, "nothing else arrives");
};

subtest 'a signal handler ends a close() that waits' => sub {
    skip_all "Needs alarm()" if $^O eq 'MSWin32';

    my ($r, $w) = Atomic::Pipe->pair;
    $w->write_blocking(0);
    $w->write_message('x' x 1_000_000);

    # The timer repeats, because a signal that comes just before a system call
    # does not interrupt it.
    local $SIG{ALRM} = sub { $w->close(discard => 1) };
    Time::HiRes::alarm(0.2, 0.2);
    ok(lives { $w->close }, "close() returned") or diag($@);
    Time::HiRes::alarm(0);
    ok(!$w->wh, "the pipe is closed");
};

subtest 'new output goes behind the pending output' => sub {
    for my $method (qw/write_message write_burst/) {
        my ($r, $w) = Atomic::Pipe->pair(mixed_data_mode => 1);
        $w->write_blocking(0);

        my $sent = 0;
        $w->write_message($sent++) until $w->pending_output;    # only the last one is queued
        $r->fill_buffer;                                        # the pipe has room again
        $w->$method('new');

        my @got;
        while (my ($type, $data) = $r->get_line_burst_or_data) { push @got => $data }
        is([@got[-2, -1]], [$sent - 1, 'new'], "$method() keeps the order");
    }
};

subtest 'reader() flushes pending output before discarding writer' => sub {
    my $p = Atomic::Pipe->new;
    $p->blocking(0);

    my $n = 0;
    until ($p->pending_output) {
        $p->write_burst(sprintf("%06d\n", $n++)) or die "burst too big";
        die "pipe never filled" if $n > 1_000_000;
    }

    # Drain so the flush has room.
    my $bytes = 0;
    while ($p->fill_buffer) { }
    $bytes += length(delete $p->{in_buffer} // '');

    $p->reader;
    ok(!$p->pending_output, "no pending output after reader()");
    ok($p->is_reader, "now a reader");

    while ($p->fill_buffer) { }
    $bytes += length(delete $p->{in_buffer} // '');

    is($bytes, $n * 7, "all written bytes were received");
};

is(\@warnings, [], "no warnings (no croak-in-cleanup from DESTROY)");

done_testing;
