use Test2::V0;
use Atomic::Pipe;

# What a reader returns when messages are cut short, damaged or not complete.
# Raw bytes go straight onto the pipe, so both backends see the same. The alarm
# ends a call that never returns.
alarm 60;

my @warnings;
local $SIG{__WARN__} = sub { push @warnings => @_ };

# The bytes of one message part, for both modes. The writer $pid still has $left
# more parts to send. cont says that it is not the first part, and cut removes
# bytes from its end.
sub part {
    my ($pid, $left, $data, %params) = @_;
    my $header = pack('l2L2', $pid, 0, $left, length($data) | ($params{cont} ? Atomic::Pipe::SIZE_CONT_FLAG() : 0));
    substr($data, -$params{cut}) = '' if $params{cut};
    return [$header . $data, Atomic::Pipe::_message_head($header) . $data];
}

sub burst_head { my ($size) = @_; return "\x0E\x11" . pack('nN', $size, $size ^ Atomic::Pipe::FRAME_CHECK()) }

sub pipe_with {
    my ($mixed, @bytes) = @_;
    my ($r,     $w)     = Atomic::Pipe->pair(mixed_data_mode => $mixed, read_blocking => 1);
    for my $bytes (map { ref($_) ? $_->[$mixed] : $_ } @bytes) {
        syswrite($w->wh, $bytes) == length($bytes) or die "Could not write: $!";
    }
    return ($r, $w);
}

# Everything up to the end of the pipe, as [$type => $data]
sub read_all {
    my ($mixed, @bytes) = @_;
    my ($r,     $w)     = pipe_with($mixed, @bytes);
    $w->close;
    my @got;
    while (1) {
        my $eof  = $r->eof;
        my @item = $mixed ? $r->get_line_burst_or_data : eval {
            map { (message => $_) } grep { defined } $r->read_message;
        };
        @item = (error => $@) if !$mixed && $@;
        push @got => 'eof() is wrong' if $eof != !@item;
        return \@got unless @item;
        push @got => \@item;
    }
}

my %lost = (
    closed  => 'the pipe closed before the message finished',
    cut     => 'the pipe closed partway through a message part',
    first   => 'the first part never arrived',
    missing => 'a part of the message is missing or repeated',
    restart => 'the writer started another message before finishing this one',
);

# What is tested, the bytes, and then the messages and errors that arrive
for my $case (
    ['a writer stops, and others go on', [part(111, 2, 'dead-0'), part(222, 0, 'alive'), part(111, 1, 'dead-1', cont => 1), part(333, 0, 'also alive')], 'alive', 'also alive', [closed => 'got 2 of 3 parts']],
    ['a writer starts over',              [part(111, 1, 'abandoned'), part(111, 0, 'fresh')], 'fresh', [restart => 'got 1 of 2 parts']],
    ['the first part is missing',         [part(111, 1, 'tail-1', cont => 1), part(111, 0, 'tail-0', cont => 1), part(222, 0, 'ok')], [first => 'got 12 bytes'], 'ok'],
    ['a middle part is missing',          [part(111, 2, 'aa'),    part(111, 0, 'cc', cont => 1), part(111, 0, 'next')], [missing => 'got 1 of 3 parts'], [first => 'got 2 bytes'], 'next'],
    ['a part comes twice',                [part(111, 2, 'aa'),    (part(111, 1, 'bb', cont => 1)) x 2, part(111, 0, 'cc', cont => 1)], [missing => 'got 2 of 3 parts'], [first => 'got 4 bytes']],
    ['a message is cut short',            [part(111, 0, 'whole'), part(111, 0, 'cut short', cut => 4)], 'whole', [cut => 'got 5 bytes']],
    ['only the header of a part arrives', [part(111, 0, 'cut short', cut => 9)], [cut => 'got 0 bytes']],
    ['the last part is cut short',        [part(111, 1, 'abc'), part(111, 0, 'def', cont => 1, cut => 1)], [cut => 'got 1 of 2 parts']],
    ['another first part is cut short',   [part(111, 1, 'abc'), part(111, 0, 'new', cut  => 1)], [cut => 'got 2 bytes'], [closed => 'got 1 of 2 parts']],
    )
{
    my ($name, $bytes, @want) = @$case;
    @want = map { ref($_) ? "Lost a message from pid 111 tid 0: $lost{$_->[0]} ($_->[1])" : $_ } @want;
    for my $mixed (0, 1) {
        my @got = map { !ref($_) ? $_ : ref($_->[1]) ? Atomic::Pipe->_error_string($_->[1]) : $_->[1] =~ s/\) at .*/)/sr } @{read_all($mixed, @$bytes)};
        is(\@got, \@want, "$name, mixed_data_mode => $mixed");
    }
}

# The same with lines and bursts between the messages. A frame that no writer can
# have sent is line text.
my $long_burst   = burst_head(0xFFFF) . "text\n";
my $long_message = Atomic::Pipe::_message_head(pack('l2L2', 111, 0, 0, Atomic::Pipe::PIPE_BUF())) . "\n";
my $bad_burst    = "\x0E\x11" . pack('nN',    5,   0) . "text\n";
my $bad_message  = "\x0E\x10" . pack('l2L2N', 111, 0, 0, 5, 0) . "text\n";
my $cut_burst    = {pid => undef, tid => undef, reason => 'the pipe closed partway through a burst', parts_expected => undef, parts_received => 0};

for my $case (
    ['a line between two parts', [part(111, 1, 'two '), "line\n", part(111, 0, 'parts', cont => 1)], [line => "line\n"], [message => 'two parts']],
    [
        'errors keep their place', ["before\n", part(111, 1, 'abandoned'), part(111, 0, 'fresh'), part(222, 0, 'orphan', cont => 1), "after\n"],
        [line    => "before\n"],
        [message => 'fresh'],
        [error   => {pid => 111, tid => 0, reason => $lost{restart}, parts_expected => 2,     parts_received => 1, bytes_received => 9, partial => 'abandoned'}],
        [error   => {pid => 222, tid => 0, reason => $lost{first},   parts_expected => undef, parts_received => 1, bytes_received => 6, partial => 'orphan'}],
        [line    => "after\n"]
    ],
    ['a burst is cut short',                         ["line\n", burst_head(100) . 'part'], [line => "line\n"], [error => {%$cut_burst, bytes_received => 4, partial => 'part'}]],
    ['an unfinished line, and a burst is cut short', ["ab",     burst_head(9) . 'xy'],     [line => 'ab'],     [error => {%$cut_burst, bytes_received => 2, partial => 'xy'}]],
    ['a frame head is cut short',                    ["ab\x0E\x11\x00"], [line => "ab\x0E\x11\x00"]],
    ['a length is impossible',                       [$long_burst, $long_message, part(111, 0, 'still works')], [line => $long_burst], [line => $long_message], [message => 'still works']],
    ['a check is wrong',                             [$bad_burst,  $bad_message,  part(111, 0, 'still works')], [line => $bad_burst],  [line => $bad_message],  [message => 'still works']],
    )
{
    my ($name, $bytes, @want) = @$case;
    is(read_all(1, @$bytes), \@want, "$name, with lines and bursts");
}

subtest 'an impossible part size is fatal in plain mode' => sub {
    my ($r, $w) = pipe_with(0, pack('l2L2', 111, 0, 0, Atomic::Pipe::PIPE_BUF()) . 'x');
    like(dies { $r->read_message }, qr/Impossible message part size/, 'the reader does not wait for the end of the pipe');
    like(dies { $r->$_() }, qr/invalid state/, "after that, $_() croaks") for qw/read_message fill_buffer eof/;
};

subtest 'a header is cut short in plain mode' => sub {
    is(read_all(0, 'x' x 8), [[error => match qr/^Lost a message from an unknown writer: $lost{cut} \(got 8 bytes\)/]], 'the writer is not known');
};

subtest 'the rest of a frame is still on its way' => sub {
    for my $case ([0, @{part(111, 0, 'whole')}[0]], [1, @{part(111, 0, 'whole')}[1]], [1, burst_head(5) . 'whole']) {
        my ($mixed, $frame) = @$case;
        my ($r,     $w)     = pipe_with($mixed, substr($frame, 0, -1));
        $r->blocking(0);
        my $read = $mixed ? sub { ($r->get_line_burst_or_data)[1] } : sub { scalar $r->read_message };
        is($read->(), undef, 'nothing arrives yet');
        syswrite($w->wh, substr($frame, -1));
        is($read->(), 'whole', 'then all of it');
    }
};

is(\@warnings, [], 'no warnings');

done_testing;
