use Test2::V0;
use Atomic::Pipe;
BEGIN { *PIPE_BUF = Atomic::Pipe->can('PIPE_BUF') }

skip_all "Needs IO::Select" unless Atomic::Pipe->HAVE_IO_SELECT;
skip_all "Needs select() on pipes" if $^O eq 'MSWin32';

# A writer that stops between the parts of a message, while other writers
# keep the pipe open, is reported once partial_timeout passes.

use constant CONT => 0x20000000;

sub part {
    my ($mixed, $pid, $id, $data, %flags) = @_;
    my $size = length($data) | ($flags{cont} ? CONT : 0);
    my $header = pack('l2L2', $pid, 0, $id, $size);
    return ($mixed ? Atomic::Pipe::_message_head($header) : $header) . $data;
}

sub send_raw {
    my ($w, @parts) = @_;
    for my $p (@parts) { syswrite($w->wh, $p) == length($p) or die "Could not write: $!" }
}

# Run $code, failing instead of hanging if it takes too long.
sub bounded {
    my ($seconds, $code) = @_;
    local $SIG{ALRM} = sub { die "DEADLINE\n" };
    alarm $seconds;
    my @out = eval { $code->() };
    my $err = $@;
    alarm 0;
    return ($err, @out);
}

subtest options => sub {
    my ($r, $w) = Atomic::Pipe->pair(partial_timeout => 2);
    is($r->partial_timeout, 2,     "the reader takes it");
    ok(!exists $w->{partial_timeout}, "the writer ignores it");
    like(dies { $w->partial_timeout(1) }, qr/Not a reader/, "and cannot set it");
    is($r->clone_reader->partial_timeout, 2, "clones keep it");

    my $both = Atomic::Pipe->new(partial_timeout => 1);
    $both->writer;
    ok(lives { $both->use_io_select(0) }, "a writer split off a reader with a timeout can turn select off");

    like(dies { Atomic::Pipe->pair(partial_timeout => 0) },      qr/positive number/, "0 is rejected");
    like(dies { Atomic::Pipe->pair(partial_timeout => 'abc') },  qr/positive number/, "junk is rejected");
    like(dies { Atomic::Pipe->pair(partial_timeout => 1, use_io_select => 0) }, qr/requires use_io_select/, "needs use_io_select");
    like(dies { $r->use_io_select(0) }, qr/Cannot turn off use_io_select while partial_timeout is set/, "use_io_select stays on");

    $r->partial_timeout(undef);
    ok(lives { $r->use_io_select(0) }, "once the timeout is cleared, select can go");
};

subtest 'blocking reader, plain' => sub {
    my ($r, $w) = Atomic::Pipe->pair(partial_timeout => 0.5);
    send_raw($w, part(0, 111, 1, "stuck"), part(0, 222, 0, "fine"));

    is($r->read_message, "fine", "other writers' messages arrive");

    my ($err) = bounded(10, sub { $r->read_message });
    unlike($err, qr/DEADLINE/, "the blocking read did not wait forever");
    like($err, qr/^Lost a message from pid 111 tid 0: timed out waiting for the rest of the message \(got 1 of 2 parts\)/, "the stuck message is reported");

    send_raw($w, part(0, 111, 0, "late", cont => 1), part(0, 222, 0, "next"));
    like(dies { $r->read_message }, qr/the first part never arrived/, "the late tail is reported, not returned");
    is($r->read_message, "next", "and reading carries on");
};

subtest 'non-blocking reader, mixed' => sub {
    my ($r, $w) = Atomic::Pipe->pair(mixed_data_mode => 1, partial_timeout => 0.3);
    send_raw($w, part(1, 111, 1, "stuck"));

    my @got;
    my ($err) = bounded(10, sub {
        until (@got) { @got = $r->get_line_burst_or_data; select(undef, undef, undef, 0.05) }
    });
    is($err, '', "no exception");
    is(
        \@got,
        [error => {pid => 111, tid => 0, reason => 'timed out waiting for the rest of the message', parts_expected => 2, parts_received => 1, bytes_received => 5, partial => "stuck"}],
        "polling reports the stuck message as an error"
    );
};

subtest 'blocking reader, other writers still sending' => sub {
    my ($r, $w) = Atomic::Pipe->pair(partial_timeout => 0.5);
    send_raw($w, part(0, 111, 1, "stuck"));

    # Another writer keeps the pipe busy, so a blocking wait never runs to
    # the deadline. The reader still sees the pipe empty between messages.
    my $pid = fork // die "fork: $!";
    unless ($pid) {
        for (1 .. 50) { $w->write_message("busy"); select(undef, undef, undef, 0.1) }
        exit 0;
    }

    # The busy writer outlasts the bound, so only noticing the empty pipe
    # between its messages reports the stuck one in time.
    my ($err) = bounded(3, sub { 1 while defined $r->read_message });
    kill TERM => $pid;
    waitpid($pid, 0);
    like($err, qr/from pid 111 tid 0: timed out waiting for the rest of the message/, "the stuck message times out anyway");
};

subtest 'no timeout while the pipe stays full' => sub {
    my ($r, $w) = Atomic::Pipe->pair(partial_timeout => 0.3, read_size => 512);
    send_raw($w, part(0, 111, 1, "waiting"));

    # Fill the pipe. A writer blocked behind it has had no room, so the slow
    # reader below must not time it out.
    $w->write_blocking(0);
    my $msg = part(0, 222, 0, 'm' x 100);
    1 while syswrite($w->wh, $msg);

    my ($err, @got) = bounded(10, sub { map { my $m = $r->read_message; select(undef, undef, undef, 0.4); $m } 1 .. 4 });
    is($err, '', "no error while the pipe stayed full");
    is(\@got, [('m' x 100) x 4], "the slow reader got the other messages");
};

subtest 'a writer that keeps sending is not timed out' => sub {
    my ($r, $w) = Atomic::Pipe->pair(partial_timeout => 0.5);
    my $big = 'x' x (PIPE_BUF() * 4);

    # One process writes and reads, and the messages may not fit in the pipe
    # (it holds little more than PIPE_BUF on some systems), so the writer
    # queues what does not fit and each pass sends more.
    $w->blocking(0);
    $r->blocking(0);
    $w->write_message($big) for 1 .. 3;

    my @got;
    my ($err) = bounded(10, sub {
        until (@got == 3) {
            $w->flush;
            push @got => grep { defined } $r->read_message;
        }
    });
    is($err,   '',            "no message was timed out");
    is(\@got, [($big) x 3], "whole messages arrive");
};

subtest 'a handled signal does not end a blocking read' => sub {
    my ($r, $w) = Atomic::Pipe->pair;
    my $pid = fork // die "fork: $!";
    unless ($pid) { sleep 1; $w->write_message("after the signal"); exit 0 }

    my $hits = 0;
    local $SIG{USR1} = sub { $hits++ };
    my $kid = fork // die "fork: $!";
    unless ($kid) { select(undef, undef, undef, 0.3); kill USR1 => getppid(); exit 0 }

    my ($err, $msg) = bounded(10, sub { $r->read_message });
    waitpid($_, 0) for $pid, $kid;
    is($err,  '',                 "no exception");
    is($hits, 1,                  "the signal was handled");
    is($msg,  "after the signal", "the read kept waiting for the message");
};

done_testing;
