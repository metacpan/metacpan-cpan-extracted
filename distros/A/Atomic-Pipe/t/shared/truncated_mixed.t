use Test2::V0;
use Atomic::Pipe;

# The first 8 bytes of a mixed data mode burst holding $size bytes of data:
# frame start, type, length and check.
sub burst_head { my ($size) = @_; "\x0E\x11" . pack('nN', $size, $size ^ Atomic::Pipe::FRAME_CHECK()) }

# get_line_burst_or_data must never spin inside a single call. A message
# truncated by EOF is returned as an error, and a message still in flight
# on a non-blocking pipe must return empty so the caller can select() and
# retry. Both cases used to loop forever inside one call.

# Capture the real wire bytes of one mixed-mode message so the replays below
# use genuine framing.
my $wire = do {
    my ($r, $w) = Atomic::Pipe->pair(mixed_data_mode => 1);
    $w->write_message('A' x 100);
    $w->close;
    my ($bytes, $buf) = ('', '');
    $bytes .= $buf while sysread($r->rh, $buf, 1024);
    $bytes;
};
ok(length($wire) > 100, "captured the on-wire form of a 100-byte message");

# Cut mid-payload: past the frame start, type, header and check (22 bytes)
# but well short of the end.
my $cut = 30;

# A single call that used to hang; the alarm turns a regression into a test
# failure instead of a stuck suite.
sub one_call {
    my ($pipe) = @_;
    local $SIG{ALRM} = sub { die "SINGLE CALL DEADLINE EXCEEDED\n" };
    alarm 10;
    my @got = eval { $pipe->get_line_burst_or_data };
    my $err = $@;
    alarm 0;
    return ($err, @got);
}

subtest truncated_message_at_eof_is_an_error => sub {
    my ($r, $w) = Atomic::Pipe->pair(mixed_data_mode => 1);
    syswrite($w->wh, substr($wire, 0, $cut)) or die "syswrite: $!";
    $w->close;
    $r->blocking(0);

    my ($err, $type, $info) = one_call($r);
    unlike($err, qr/DEADLINE/, "the call returned instead of spinning");
    is($err,  '',      "no exception");
    is($type, 'error', "a message truncated by EOF is returned as an error");
    like(
        $info,
        {pid => $$, tid => 0, reason => 'the pipe closed partway through a message part', partial => 'A' x ($cut - 22)},
        "the error carries what arrived"
    );
    ($err, $type) = one_call($r);
    is($type, undef, "then EOF");
};

subtest truncated_burst_at_eof_is_an_error => sub {
    my ($r, $w) = Atomic::Pipe->pair(mixed_data_mode => 1);
    syswrite($w->wh, "line\n" . burst_head(100) . "partial burst") or die "syswrite: $!";
    $w->close;

    my ($err, @got) = one_call($r);
    is(\@got, [line => "line\n"], "the line before the burst comes first");
    my ($type, $info);
    ($err, $type, $info) = one_call($r);
    is($type, 'error', "a burst truncated by EOF is returned as an error");
    like($info, {pid => undef, reason => 'the pipe closed partway through a burst', partial => 'partial burst'}, "with what arrived");
};

subtest 'unfinished line before a cut-off frame comes first' => sub {
    my ($r, $w) = Atomic::Pipe->pair(mixed_data_mode => 1);
    syswrite($w->wh, "ab" . burst_head(9) . "xy") or die "syswrite: $!";
    $w->close;

    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings => @_ };
    my (undef, @line)  = one_call($r);
    my (undef, @error) = one_call($r);
    is(\@line, [line => "ab"], "the line text first");
    like(\@error, [error => {partial => 'xy', bytes_received => 2}], "then the cut-off burst, with what arrived");
    is(\@warnings, [], "no warnings");
};

subtest 'a frame head cut off at EOF is line text' => sub {
    my ($r, $w) = Atomic::Pipe->pair(mixed_data_mode => 1);
    syswrite($w->wh, "ab\x0E\x11\x00") or die "syswrite: $!";
    $w->close;

    my (undef, @line) = one_call($r);
    is(\@line, [line => "ab\x0E\x11\x00"], "a real frame head is never cut short, so this is text");
    my (undef, @rest) = one_call($r);
    is(\@rest, [], "then EOF");
};

subtest partial_message_pre_eof_returns_empty => sub {
    my ($r, $w) = Atomic::Pipe->pair(mixed_data_mode => 1);
    syswrite($w->wh, substr($wire, 0, $cut)) or die "syswrite: $!";
    $r->blocking(0);

    my ($err, @got) = one_call($r);
    unlike($err, qr/DEADLINE/, "the call returned instead of spinning");
    is($err, '', "no exception while the writer is still alive");
    ok(!@got, "returned empty: nothing complete yet, caller may retry");

    # Deliver the rest; the reassembled message must come through intact.
    syswrite($w->wh, substr($wire, $cut)) or die "syswrite: $!";
    ($err, @got) = one_call($r);
    is($err, '', "no exception once the message completed");
    my %got = @got;
    is($got{message}, 'A' x 100, "the completed message arrived intact");
};

subtest partial_burst_pre_eof_returns_empty => sub {
    my ($r, $w) = Atomic::Pipe->pair(mixed_data_mode => 1);
    syswrite($w->wh, burst_head(100) . "partial burst") or die "syswrite: $!";
    $r->blocking(0);

    my ($err, @got) = one_call($r);
    is($err, '', "no exception");
    ok(!@got, "a burst still in flight returns empty");
};

done_testing;
