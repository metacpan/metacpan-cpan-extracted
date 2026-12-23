use Test2::V0;
use Atomic::Pipe;

# The first 8 bytes of a mixed data mode burst holding $size bytes of data:
# frame start, type, length and check.
sub burst_head { my ($size) = @_; "\x0E\x11" . pack('nN', $size, $size ^ Atomic::Pipe::FRAME_CHECK()) }

# In mixed data mode, a line ends at \n, \r\n, or a lone \r, and keeps its
# terminator. A tail with no terminator arrives as a line at EOF.
subtest terminators => sub {
    my ($r, $w) = Atomic::Pipe->pair(mixed_data_mode => 1);
    syswrite($w->wh, "unix\ndos\r\nold mac\rmid\r line\n0\nlast\n\ntail") or die "Could not write: $!";
    $w->close;
    $r->read_blocking(1);

    my @got;
    while (my ($type, $text) = $r->get_line_burst_or_data) { push @got => [$type, $text] }

    is(
        \@got,
        [
            [line => "unix\n"],
            [line => "dos\r\n"],
            [line => "old mac\r"],
            [line => "mid\r"],
            [line => " line\n"],
            [line => "0\n"],
            [line => "last\n"],
            [line => "\n"],
            [line => "tail"],
        ],
        "every terminator ends a line and stays with it",
    );
};

subtest crlf_split_across_reads => sub {
    my ($r, $w) = Atomic::Pipe->pair(mixed_data_mode => 1);
    $r->blocking(0);

    syswrite($w->wh, "line one\r") or die "Could not write: $!";
    is([$r->get_line_burst_or_data], [], "a trailing \\r waits for the next byte");

    syswrite($w->wh, "\nline two\n") or die "Could not write: $!";
    is([$r->get_line_burst_or_data], [line => "line one\r\n"], "the \\r\\n arrives as one terminator");
    is([$r->get_line_burst_or_data], [line => "line two\n"],   "next line");

    syswrite($w->wh, "last\r") or die "Could not write: $!";
    $w->close;
    $r->blocking(1);
    is([$r->get_line_burst_or_data], [line => "last\r"], "a trailing \\r at EOF ends the line");
};

subtest cr_before_split_frame => sub {
    my ($r, $w) = Atomic::Pipe->pair(mixed_data_mode => 1);
    $r->blocking(0);

    # The read ends after a lone \r and the frame start byte, before the type.
    syswrite($w->wh, "a\r\x0E") or die "Could not write: $!";
    is([$r->get_line_burst_or_data], [line => "a\r"], "the \\r is not followed by \\n, so the line ends");
    is([$r->get_line_burst_or_data], [], "the frame type has not arrived");

    syswrite($w->wh, substr(burst_head(1), 1) . "B") or die "Could not write: $!";
    is([$r->get_line_burst_or_data], [burst => "B"], "then the burst");

    # Here the held byte turns out not to start a frame.
    syswrite($w->wh, "b\r\x0E") or die "Could not write: $!";
    is([$r->get_line_burst_or_data], [line => "b\r"], "the line ends at the \\r");
    is([$r->get_line_burst_or_data], [], "nothing is known yet");

    syswrite($w->wh, "z\n") or die "Could not write: $!";
    is([$r->get_line_burst_or_data], [line => "\x0Ez\n"], "the held byte is line text");
};

subtest cr_before_burst_or_message => sub {
    my ($r, $w) = Atomic::Pipe->pair(mixed_data_mode => 1);
    $r->blocking(0);

    # A burst or message after a lone \r ends the line: it is not held back.
    syswrite($w->wh, "progress\r") or die "Could not write: $!";
    $w->write_burst("EVENT");
    syswrite($w->wh, "more\r") or die "Could not write: $!";
    $w->write_message("MSG");

    my @got;
    for (1 .. 10) {
        my @item = $r->get_line_burst_or_data or next;
        push @got => \@item;
    }

    is(
        \@got,
        [
            [line    => "progress\r"],
            [burst   => "EVENT"],
            [line    => "more\r"],
            [message => "MSG"],
        ],
        "lines ending in \\r keep their place before a burst and a message",
    );
};

subtest lines_around_bursts => sub {
    my ($r, $w) = Atomic::Pipe->pair(mixed_data_mode => 1);
    syswrite($w->wh, "before ") or die "Could not write: $!";
    $w->write_burst("a burst");
    syswrite($w->wh, "after\nnext\n") or die "Could not write: $!";
    $w->close;
    $r->read_blocking(1);

    my @got;
    while (my ($type, $text) = $r->get_line_burst_or_data) { push @got => [$type, $text] }

    is(
        \@got,
        [
            [burst => "a burst"],
            [line  => "before after\n"],
            [line  => "next\n"],
        ],
        "a burst inside a line does not split the line",
    );
};

subtest peek_partial_line => sub {
    my ($r, $w) = Atomic::Pipe->pair(mixed_data_mode => 1);
    syswrite($w->wh, "first\npartial") or die "Could not write: $!";

    is([$r->get_line_burst_or_data(peek_line => 1)], [line => "first\n"], "complete line first");
    is([$r->get_line_burst_or_data(peek_line => 1)], [peek => "partial"], "partial line offered as a peek");
    is([$r->get_line_burst_or_data], [], "nothing without peek_line");

    syswrite($w->wh, " done\n") or die "Could not write: $!";
    is([$r->get_line_burst_or_data(peek_line => 1)], [line => "partial done\n"], "line completes");
};

done_testing;
