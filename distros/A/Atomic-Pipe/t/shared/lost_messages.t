use Test2::V0;
use Atomic::Pipe;

# The first 8 bytes of a mixed data mode burst holding $size bytes of data:
# frame start, type, length and check.
sub burst_head { my ($size) = @_; "\x0E\x11" . pack('nN', $size, $size ^ Atomic::Pipe::FRAME_CHECK()) }
BEGIN { *PIPE_BUF = Atomic::Pipe->can('PIPE_BUF') }

# A writer that stops partway through a message costs that message only: the
# reader reports it once and keeps reading everyone else's. Raw parts are
# written straight onto the pipe so both backends see the same bytes.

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

subtest plain => sub {
    subtest 'other writers keep going, the lost message is reported at EOF' => sub {
        my ($r, $w) = Atomic::Pipe->pair;
        send_raw(
            $w,
            part(0, 111, 2, "dead-0"),
            part(0, 222, 0, "alive"),
            part(0, 111, 1, "dead-1", cont => 1),
            part(0, 333, 0, "also alive"),
        );
        $w->close;

        is($r->read_message, "alive",      "a message from another writer");
        is($r->read_message, "also alive", "and another");
        ok(!$r->eof, "not EOF while the lost message is unreported");
        like(
            dies { $r->read_message },
            qr/^Lost a message from pid 111 tid 0: the pipe closed before the message finished \(got 2 of 3 parts\)/,
            "the lost message croaks once"
        );
        is($r->read_message, undef, "then a clean EOF");
        ok($r->eof, "EOF");
    };

    subtest 'a writer that starts over' => sub {
        my ($r, $w) = Atomic::Pipe->pair;
        send_raw($w, part(0, 111, 1, "abandoned"), part(0, 111, 0, "fresh"));
        $w->close;

        is($r->read_message, "fresh", "the new message arrives");
        like(
            dies { $r->read_message },
            qr/^Lost a message from pid 111 tid 0: the writer started another message before finishing this one \(got 1 of 2 parts\)/,
            "the abandoned one is reported"
        );
        is($r->read_message, undef, "then EOF");
    };

    subtest 'parts without their first part' => sub {
        my ($r, $w) = Atomic::Pipe->pair;
        send_raw($w, part(0, 111, 1, "tail-1", cont => 1), part(0, 111, 0, "tail-0", cont => 1), part(0, 222, 0, "ok"));
        $w->close;

        like(
            dies { $r->read_message },
            qr/^Lost a message from pid 111 tid 0: the first part never arrived \(got 12 bytes\)/,
            "the orphaned tail is reported, not returned as a message"
        );
        is($r->read_message, "ok",  "the next message is fine");
        is($r->read_message, undef, "then EOF");
    };

    subtest 'an impossible part size is fatal' => sub {
        my ($r, $w) = Atomic::Pipe->pair;
        send_raw($w, pack('l2L2', 111, 0, 0, PIPE_BUF()) . "x");
        $w->close;

        like(dies { $r->read_message }, qr/Impossible message part size/, "the misaligned stream croaks");
        like(dies { $r->read_message }, qr/invalid state/,                "and stays invalid");
    };
};

subtest mixed => sub {
    subtest 'errors come back as data, in order' => sub {
        my ($r, $w) = Atomic::Pipe->pair(mixed_data_mode => 1);
        send_raw(
            $w,
            "before\n",
            part(1, 111, 1, "abandoned"),
            part(1, 111, 0, "fresh"),
            part(1, 222, 0, "orphan", cont => 1),
            "after\n",
        );
        $w->close;
        $r->blocking(1);

        my @got;
        while (my ($type, $data) = $r->get_line_burst_or_data) {
            push @got => [$type, $data];
        }

        is(
            \@got,
            [
                [line    => "before\n"],
                [message => "fresh"],
                [error   => {pid => 111, tid => 0, reason => 'the writer started another message before finishing this one', parts_expected => 2, parts_received => 1, bytes_received => 9, partial => "abandoned"}],
                [error   => {pid => 222, tid => 0, reason => 'the first part never arrived', parts_expected => undef, parts_received => 1, bytes_received => 6, partial => "orphan"}],
                [line    => "after\n"],
            ],
            "everything arrives, and nothing dies"
        );
        ok($r->eof, "EOF");
    };

    subtest 'a frame with an impossible length is line text' => sub {
        my $burst = burst_head(0xFFFF) . "text\n";
        my ($r, $w) = Atomic::Pipe->pair(mixed_data_mode => 1);
        send_raw($w, $burst, part(1, 111, 0, "still works"));
        $w->close;
        $r->blocking(1);

        is([$r->get_line_burst_or_data], [line    => $burst],        "an impossible burst length is text");
        is([$r->get_line_burst_or_data], [message => "still works"], "the stream resyncs");

        my $message = Atomic::Pipe::_message_head(pack('l2L2', 111, 0, 0, PIPE_BUF())) . "\n";
        ($r, $w) = Atomic::Pipe->pair(mixed_data_mode => 1);
        send_raw($w, $message);
        $w->close;
        $r->blocking(1);
        is([$r->get_line_burst_or_data], [line => $message], "an impossible message length is text");
    };

    subtest 'a frame whose check does not match is line text' => sub {
        my $burst   = "\x0E\x11" . pack('nN', 5, 0) . "text\n";
        my $message = "\x0E\x10" . pack('l2L2N', 111, 0, 0, 5, 0) . "text\n";
        my ($r, $w) = Atomic::Pipe->pair(mixed_data_mode => 1);
        send_raw($w, $burst, $message, part(1, 111, 0, "still works"));
        $w->close;
        $r->blocking(1);

        is([$r->get_line_burst_or_data], [line    => $burst],        "a burst with a bad check is text");
        is([$r->get_line_burst_or_data], [line    => $message],      "a message part with a bad check is text");
        is([$r->get_line_burst_or_data], [message => "still works"], "the stream resyncs");
    };
};

subtest 'multi-part messages still work' => sub {
    for my $mixed (0, 1) {
        my ($r, $w) = Atomic::Pipe->pair(mixed_data_mode => $mixed);
        my $big = join '', map { chr(65 + $_ % 26) } 1 .. PIPE_BUF() * 5;

        # One process writes and reads, and the message may not fit in the
        # pipe (it holds little more than PIPE_BUF on some systems), so the
        # writer queues what does not fit and each pass sends more.
        $w->blocking(0);
        $r->blocking(0);
        $w->write_message($big);

        my @got;
        my $until = time + 10;
        until (@got || time > $until) {
            $w->flush;
            @got = $mixed ? $r->get_line_burst_or_data : grep { defined } $r->read_message;
        }

        if ($mixed) { is(\@got, [message => $big], "mixed") }
        else        { is(\@got, [$big], "plain") }
    }
};

done_testing;
