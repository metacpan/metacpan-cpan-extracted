use Test2::V0;
use Test2::Util qw/CAN_REALLY_FORK/;
use Atomic::Pipe;

# The first 8 bytes of a mixed data mode burst holding $size bytes of data:
# frame start, type, length and check.
sub burst_head { my ($size) = @_; "\x0E\x11" . pack('nN', $size, $size ^ Atomic::Pipe::FRAME_CHECK()) }

# The writer runs in a forked child. Where fork is emulated with threads
# (MSWin32) Test2 refuses it; the thread-based tests cover the reader there.
skip_all "This test needs a real fork()" unless CAN_REALLY_FORK;
use Time::HiRes qw/time/;

# Bursts, messages and lines must come out intact no matter where read
# boundaries fall: inside a frame header or a burst, and with burst data that
# holds the frame bytes themselves.

# A burst must fit in one atomic write (write_burst refuses bigger ones), and
# PIPE_BUF is only 512 on some platforms. Leave room for the 8-byte frame head.
my $MAX_BURST = Atomic::Pipe::PIPE_BUF() - 8;

my @ITEMS;
for my $i (1 .. 60) {
    # Burst data includes the frame bytes (\x0E, \x0F, \x10, \x11) at varied
    # offsets: bursts are binary safe.
    my $len = 50 + ($i * 131) % ($MAX_BURST - 50);
    push @ITEMS => [burst => join '' => map { $_ % 37 ? chr(65 + $_ % 26) : chr(0x0E + $_ % 4) } 1 .. $len];
    push @ITEMS => [line  => "line $i\n"];
    push @ITEMS => [message => "message $i " x (1 + ($i * 71) % 700)] unless $i % 5;
}

sub write_items {
    my ($w) = @_;
    for my $item (@ITEMS) {
        my ($type, $data) = @$item;
        if    ($type eq 'burst')   { $w->write_burst($data) // die "burst of " . length($data) . " bytes did not fit\n" }
        elsif ($type eq 'message') { $w->write_message($data) }
        else                       { syswrite($w->wh, $data) }
    }
}

sub run_case {
    my ($name, $read_size, %params) = @_;
    my ($r, $w) = Atomic::Pipe->pair(mixed_data_mode => 1, %params);
    $r->read_size($read_size);

    my $pid = fork // die "fork: $!";
    unless ($pid) {
        $r->close;
        write_items($w);
        $w->close;
        exit 0;
    }
    $w->close;

    my @got;
    while (1) {
        my %m = $r->get_line_burst_or_data;
        last if !%m && $r->eof;
        next unless %m;
        my ($k) = keys %m;
        push @got => [$k => $m{$k}];
    }
    waitpid($pid, 0);

    is(\@got, \@ITEMS, "$name, read_size $read_size");
}

for my $rs (1, 2, 3, 7, 64, 1000, 4096, 65536) {
    run_case('mixed', $rs);
}

subtest no_spin_on_partial_burst => sub {
    skip_all "non-blocking pipes behave differently on $^O" if $^O eq 'MSWin32';

    my ($r, $w) = Atomic::Pipe->pair(mixed_data_mode => 1);
    syswrite($w->wh, burst_head(6) . "abc");

    my $start   = time;
    my %m       = $r->get_line_burst_or_data;
    my $elapsed = time - $start;
    is(\%m, {}, 'returns empty while the burst is incomplete');
    ok($elapsed < 1, 'returned promptly instead of spinning');

    syswrite($w->wh, "def");
    %m = $r->get_line_burst_or_data;
    is(\%m, {burst => 'abcdef'}, 'burst completes once the rest arrives');
};

subtest frame_bytes_in_line_text => sub {
    my ($r, $w) = Atomic::Pipe->pair(mixed_data_mode => 1);
    syswrite($w->wh, "a\x0Fb\x0Ec\n");
    $w->write_burst("x\x0E\x0Fy");
    $w->close;
    $r->blocking(1);

    is({$r->get_line_burst_or_data}, {line => "a\x0Fb\x0Ec\n"}, 'a frame start byte not followed by a frame type is line text');
    is({$r->get_line_burst_or_data}, {burst => "x\x0E\x0Fy"}, 'a burst may hold any bytes');
};

subtest burst_size_limit => sub {
    my ($r, $w) = Atomic::Pipe->pair(mixed_data_mode => 1);
    my $max = Atomic::Pipe::PIPE_BUF() - 8;
    $max = 0xFFFF if $max > 0xFFFF;
    is($w->fits_in_burst('x' x $max), $max + 8, 'the largest burst fits, frame included');
    is($w->fits_in_burst('x' x ($max + 1)), undef, 'one byte more does not');
    is($w->write_burst('x' x ($max + 1)), undef, 'and is not written');
    is($w->write_burst('x' x $max), 1, 'the largest one is written');
    is([$r->get_line_burst_or_data], [burst => 'x' x $max], 'and arrives as a burst');
};

done_testing;
