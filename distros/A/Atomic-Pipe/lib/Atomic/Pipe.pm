package Atomic::Pipe;
use strict;
use warnings;

our $VERSION = '0.035';

use IO::Handle();
use Fcntl();

BEGIN {
    if (eval { require IO::Select; 1 }) {
        *HAVE_IO_SELECT = sub() { 1 };
    }
    else {
        *HAVE_IO_SELECT = sub() { 0 };
    }
}

use Carp qw/croak confess/;
use Config qw/%Config/;
use List::Util qw/min/;
use Scalar::Util();

use Errno qw/EINTR EAGAIN EPIPE ENOTSOCK/;
my (%RETRY_ERRNO, %NONBLOCK_ERRNO);
BEGIN {
    %RETRY_ERRNO = (EINTR() => 1);
    $RETRY_ERRNO{Errno->ERESTART} = 1 if Errno->can('ERESTART');

    # EWOULDBLOCK == EAGAIN on most platforms, but POSIX allows them to differ.
    %NONBLOCK_ERRNO = (EAGAIN() => 1);
    $NONBLOCK_ERRNO{Errno->EWOULDBLOCK} = 1 if Errno->can('EWOULDBLOCK');
}

BEGIN {
    # POSIX says writes of 512 or less are atomic, but some platforms allow for
    # larger ones.
    require POSIX;
    if (POSIX->can('PIPE_BUF') && eval { POSIX::PIPE_BUF() }) {
        *PIPE_BUF = \&POSIX::PIPE_BUF;
    }
    else {
        *PIPE_BUF = sub() { 512 };
    }

    if (POSIX->can('SSIZE_MAX') && eval { POSIX::SSIZE_MAX() }) {
        *SSIZE_MAX = \&POSIX::SSIZE_MAX;
    }
    else {
        # POSIX guarantees SSIZE_MAX is at least 32767 (_POSIX_SSIZE_MAX).
        *SSIZE_MAX = sub() { 32767 };
    }

    {
        # Using the default pipe size as a read size is significantly faster
        # than a larger value on my test machine.
        my $read_size = min(SSIZE_MAX(), 65_536);
        *DEFAULT_READ_SIZE = sub() { $read_size };
    }

    my $can_thread = $Config{'useithreads'};

    $can_thread &&= !$INC{'Devel/Cover.pm'};

    if (!$can_thread) {
        *_get_tid = sub() { 0 };
    }
    elsif ($INC{'threads.pm'}) {
        *_get_tid = sub() { threads->tid() };
    }
    else {
        *_get_tid = sub() { $INC{'threads.pm'} ? threads->tid() : 0 };
    }

    if ($^O eq 'MSWin32') {
        local $@;
        eval { require Win32::API;     1 } or die "Atomic::Pipe on Windows requires Win32::API, please install it.\n$@";
        eval { require Win32API::File; 1 } or die "Atomic::Pipe on Windows requires Win32API::File, please install it.\n$@";
        *IS_WIN32 = sub() { 1 };
    }
    else {
        *IS_WIN32 = sub() { 0 };
    }

    # GNU/Hurd's blocking pipe writes are not atomic once the pipe is nearly
    # full, but a non-blocking send() is. See _write_burst().
    if ($^O eq 'gnu') {
        require Socket;
        my $flag = Socket::MSG_DONTWAIT();
        *IS_HURD      = sub() { 1 };
        *MSG_DONTWAIT = sub() { $flag };
    }
    else {
        *IS_HURD      = sub() { 0 };
        *MSG_DONTWAIT = sub() { 0 };
    }
}

use constant READ_SIZE      => 'read_size';
use constant MAX_READ       => 'max_read';
use constant RH             => 'rh';
use constant WH             => 'wh';
use constant EOF            => 'eof';
use constant STATE          => 'state';
use constant OUT_BUFFER     => 'out_buffer';
use constant OUT_OWNER      => 'out_owner';
use constant IN_BUFFER      => 'in_buffer';
use constant IN_BUFFER_SIZE => 'in_buffer_size';
use constant READ_BLOCKING  => 'read_blocking';
use constant WRITE_BLOCKING => 'write_blocking';
use constant MIXED_DATA_MODE => 'mixed_data_mode';
use constant MIXED_BUFFER   => 'mixed_buffer';
use constant INVALID_STATE  => 'invalid_state';
use constant HIT_EPIPE      => 'hit_epipe';
use constant USE_IO_SELECT  => 'use_io_select';
use constant PARTIAL_TIMEOUT => 'partial_timeout';
# Bit 30 of the 32-bit part size in a message header marks a message whose
# string was stored as UTF-8, so the reader can mark it again. Bit 29 marks
# every part of a message but the first, so the reader can tell a writer that
# stopped partway through one message and started another. Part sizes never
# exceed PIPE_BUF, so the high bits are free.
use constant SIZE_UTF8_FLAG => 0x40000000;
use constant SIZE_CONT_FLAG => 0x20000000;
use constant SIZE_MASK      => 0x1FFFFFFF;

# Mixed data mode frames. Each burst and message part starts with
# FRAME_START and a type byte. A burst follows that with a 2-byte length,
# so it holds at most MAX_BURST bytes. A message part follows it with its
# 16-byte header. Both then carry a 4-byte check of that length or header, so
# printed binary that happens to hold FRAME_START and a type byte is not
# taken for a frame. Neither has an end marker.
use constant FRAME_START   => "\x0E";    # Shift out
use constant FRAME_MESSAGE => "\x10";    # Data link escape
use constant FRAME_BURST   => "\x11";    # Device control 1
use constant MAX_BURST     => 0xFFFF;
use constant FRAME_CHECK   => 0xA55A3CC3;
use constant BURST_HEAD    => 8;     # FRAME_START, type, length, check
use constant MESSAGE_HEAD  => 22;    # FRAME_START, type, header, check

# Four times 32 KiB, the largest PIPE_BUF of any known platform.
use constant DEFAULT_MAX_READ => 131_072;

my $psize = 16;    # pack('l2L2'): pid, tid, part id, size
my $dsize = PIPE_BUF - $psize;

sub wh  { shift->{+WH} }
sub rh  { shift->{+RH} }

sub throw_invalid {
    my $self = shift;
    $self->{+INVALID_STATE} //= @_ ? shift : 'Unknown Error';
    confess "Pipe is in an invalid state '$self->{+INVALID_STATE}'";
}

sub read_size {
    my $self = shift;
    ($self->{+READ_SIZE}) = @_ if @_;
    return $self->{+READ_SIZE} ||= DEFAULT_READ_SIZE();
}

sub max_read {
    my $self = shift;
    $self->{+MAX_READ} = $_[0] // DEFAULT_MAX_READ if @_;
    return $self->{+MAX_READ};
}

sub use_io_select {
    my $self = shift;
    if (@_) {
        croak "IO::Select is not installed, cannot enable use_io_select" if $_[0] && !HAVE_IO_SELECT;
        croak "Cannot turn off use_io_select while partial_timeout is set"
            if !$_[0] && $self->{+PARTIAL_TIMEOUT} && $self->{+RH};
        $self->{+USE_IO_SELECT} = $_[0] ? 1 : 0;
        delete $self->{_select} unless $_[0];
    }
    return 0 unless HAVE_IO_SELECT;
    my $val = $self->{+USE_IO_SELECT};
    return defined($val) ? ($val ? 1 : 0) : IS_WIN32 ? 0 : 1;
}

sub partial_timeout {
    my $self = shift;

    croak "Not a reader" unless $self->{+RH};

    if (@_) {
        my ($seconds) = @_;
        if (defined $seconds) {
            croak "partial_timeout must be a positive number of seconds"
                unless Scalar::Util::looks_like_number($seconds) && $seconds > 0;
            croak "partial_timeout is not supported on Windows" if IS_WIN32;
            croak "partial_timeout requires use_io_select" unless $self->use_io_select;
        }
        $self->{+PARTIAL_TIMEOUT} = $seconds;
        delete $self->{+STATE}->{watch} if $self->{+STATE};    # clocks restart
    }

    return $self->{+PARTIAL_TIMEOUT};
}

# Seconds for partial_timeout, from the monotonic clock where the system has
# one. The first call loads Time::HiRes, picks the clock and replaces _now()
# with it, so later calls skip the choice and a sub call.
sub _now {
    require Time::HiRes;
    my $mono = eval { Time::HiRes::CLOCK_MONOTONIC() };
    my $clock = (defined($mono) && eval { Time::HiRes::clock_gettime($mono); 1 })
        ? sub { Time::HiRes::clock_gettime($mono) }
        : \&Time::HiRes::time;

    no warnings 'redefine';
    *_now = $clock;
    return $clock->();
}

# With partial_timeout, give up on messages whose writer had room to send the
# rest and did not within the timeout. The clock for a message starts once
# its writer had room: the reader found the pipe empty ($drained), or read a
# pipe's worth since the message's last part. Returns how many messages were
# given up on, and the seconds until the next deadline (undef with none
# pending).
sub _check_partials {
    my ($self, $drained) = @_;

    my $state   = $self->{+STATE};
    my $buffers = $state && $state->{buffers};
    unless ($buffers && %$buffers) {
        delete $state->{watch} if $state;
        return (0, undef);
    }

    my $timeout = $self->{+PARTIAL_TIMEOUT};
    my $read    = $self->{_bytes_read} // 0;
    my $cycle   = $self->size || DEFAULT_READ_SIZE();
    my $now     = _now();
    my $watch   = $state->{watch} //= {};

    delete $watch->{$_} for grep { !exists $buffers->{$_} } keys %$watch;

    my ($expired, $wait) = (0, undef);
    for my $tag (sort keys %$buffers) {
        my $parts = @{$state->{parts}->{$tag}};
        my $rec   = $watch->{$tag};
        $rec = $watch->{$tag} = {parts => $parts, read => $read} unless $rec && $rec->{parts} == $parts;
        $rec->{start} //= $now if $drained || $read - $rec->{read} >= $cycle;

        my $left = defined($rec->{start}) ? $rec->{start} + $timeout - $now : $timeout;
        if ($left <= 0) {
            # The deadline passed, but the rest of the message may already be
            # in the pipe. Give up only once the pipe is empty, or after
            # another pipe's worth has been read.
            $rec->{due} //= $read;
            if ($drained || $read - $rec->{due} >= $cycle) {
                delete $watch->{$tag};
                $self->_lose_partial($tag, 'timed out waiting for the rest of the message');
                $expired++;
                next;
            }
            $left = 0;
        }

        $wait = $left if !defined($wait) || $left < $wait;
    }

    return ($expired, $wait);
}

sub fill_buffer {
    my $self = shift;

    $self->throw_invalid() if $self->{+INVALID_STATE};

    my $rh = $self->{+RH} or die "Not a read handle";

    return 0 if $self->{+EOF};

    $self->{+IN_BUFFER_SIZE} //= 0;

    my $to_read = $self->{+READ_SIZE} || DEFAULT_READ_SIZE();

    my $use_select = $self->use_io_select;

    if ($use_select) {
        my $sel      = $self->{_select} //= IO::Select->new($rh);
        my $blocking = $self->{+READ_BLOCKING} // 1;
        my $timeout  = $self->{+PARTIAL_TIMEOUT};

        while (1) {
            my ($expired, $wait) = $timeout ? $self->_check_partials(0) : (0, undef);
            return 0 if $expired;

            # Look without waiting first, so an empty pipe is seen as empty
            # even when other writers keep a blocking wait short.
            if ($timeout || !$blocking) {
                local $! = 0;
                last if $sel->can_read(0);

                # A select error is left for the sysread below to report.
                last if $! && !$RETRY_ERRNO{0 + $!};

                # Nothing to read: the pipe is empty, so every writer had room.
                if ($timeout && !$RETRY_ERRNO{0 + $!}) {
                    ($expired, $wait) = $self->_check_partials(1);
                    return 0 if $expired;
                }
                return 0 unless $blocking;
            }

            # A blocking reader waits no longer than the next deadline.
            local $! = 0;
            last if $sel->can_read($wait);

            # A signal or the deadline ended the wait, so wait again. A
            # select error is left for the sysread below to report.
            next if !$! || $RETRY_ERRNO{0 + $!};
            last;
        }
    }
    elsif (IS_WIN32 && defined($self->{+READ_BLOCKING}) && !$self->{+READ_BLOCKING}) {
        $to_read = min($self->_win32_pipe_ready(), $to_read);
    }

    return 0 unless $to_read;

    while (1) {
        my $rbuff = '';
        my $got = sysread($rh, $rbuff, $to_read);
        unless(defined $got) {
            return 0 if $NONBLOCK_ERRNO{0 + $!};    # Non-blocking, nothing to read
            next if $RETRY_ERRNO{0 + $!};           # A signal interrupted the read
            croak "Could not read from the pipe: $!";
        }

        if ($got) {
            $self->{+IN_BUFFER} .= $rbuff;
            $self->{+IN_BUFFER_SIZE} += $got;
            $self->{_bytes_read} += $got if $self->{+PARTIAL_TIMEOUT};
            return $got;
        }
        else {
            $self->{+EOF} = 1;
            return 0;
        }
    }
}

sub eof {
    my $self = shift;

    $self->throw_invalid() if $self->{+INVALID_STATE};

    # Anything buffered means not EOF, and reading first would make a blocking
    # reader wait for more data while it already has some.
    return 0 if $self->_buffered;
    return 0 if $self->fill_buffer;
    return $self->{+EOF} ? 1 : 0;
}

# True when data, a message being assembled, or an unreported error is
# waiting in the buffers.
sub _buffered {
    my $self = shift;

    return 1 if $self->{+IN_BUFFER_SIZE};

    if (my $state = $self->{+STATE}) {
        return 1 if $state->{errors};
        return 1 if $state->{buffers} && %{$state->{buffers}};
    }

    my $buffer = $self->{+MIXED_BUFFER};
    return 1 if $buffer && length($buffer->{lines});

    return 0;
}

sub _fh_mode {
    my $self = shift;
    my ($fh) = @_;

    my $mode = fcntl($fh, Fcntl::F_GETFL(), 0) // return undef;

    # Only the access mode counts. Other flags, such as O_NONBLOCK, may be set.
    $mode &= eval { Fcntl::O_ACCMODE() } // 3;
    return '<&' if $mode == Fcntl::O_RDONLY();
    return '>&' if $mode == Fcntl::O_WRONLY();
    return undef;
}

my %MODE_TO_DIR = (
    '<&'  => RH(),
    '<&=' => RH(),
    '>&'  => WH(),
    '>&=' => WH(),
);

# Options the constructors accept.
my %PARAMS = map { $_ => 1 } qw/max_read mixed_data_mode partial_timeout read_blocking read_size use_io_select write_blocking/;

sub _check_params {
    my ($class, $params) = @_;

    for my $key (sort keys %$params) {
        croak "Unknown option '$key'. Valid options: " . join(', ', sort keys %PARAMS) unless $PARAMS{$key};
    }

    croak "IO::Select is not installed, cannot enable use_io_select"
        if $params->{+USE_IO_SELECT} && !HAVE_IO_SELECT;
}

sub read_fifo {
    my $class = shift;
    my ($fifo, %params) = @_;

    $class->_check_params(\%params);
    croak "File '$fifo' is not a pipe (-p check)" unless -p $fifo;

    open(my $fh, '+<', $fifo) or die "Could not open fifo ($fifo) for reading: $!";
    binmode($fh);

    return $class->_new_from_params(\%params, RH() => $fh);
}

sub write_fifo {
    my $class = shift;
    my ($fifo, %params) = @_;

    $class->_check_params(\%params);
    croak "File '$fifo' is not a pipe (-p check)" unless -p $fifo;

    open(my $fh, '>', $fifo) or die "Could not open fifo ($fifo) for writing: $!";
    binmode($fh);

    return $class->_new_from_params(\%params, WH() => $fh);
}

sub from_fh {
    my $class = shift;

    # Mode is optional: from_fh($fh, %params) or from_fh($mode, $fh, %params).
    my $mode;
    $mode = shift if @_ && !ref($_[0]) && $_[0] =~ /^[<>+]/;
    my $ifh = shift;
    my %params = @_;

    $class->_check_params(\%params);

    croak "Filehandle is not a pipe (-p check)" unless -p $ifh;

    $mode //= $class->_fh_mode($ifh) // croak "Could not determine filehandle mode, please specify '>&' or '<&'";
    my $dir = $MODE_TO_DIR{$mode} // croak "Invalid mode: $mode";

    open(my $fh, $mode, $ifh) or croak "Could not clone ($mode) filehandle: $!";
    binmode($fh);

    return $class->_new_from_params(\%params, $dir => $fh);
}

sub from_fd {
    my $class = shift;
    my ($mode, $fd, %params) = @_;

    $class->_check_params(\%params);

    my $dir = $MODE_TO_DIR{$mode} // croak "Invalid mode: $mode";
    open(my $fh, $mode, $fd) or croak "Could not open ($mode) fd$fd: $!";

    croak "Filehandle is not a pipe (-p check)" unless -p $fh;

    binmode($fh);
    return $class->_new_from_params(\%params, $dir => $fh);
}

sub _new_from_params {
    my ($class, $params, @handles) = @_;

    my $mixed = delete $params->{mixed_data_mode};
    my $rb    = delete $params->{+READ_BLOCKING};
    my $wb    = delete $params->{+WRITE_BLOCKING};
    my $pt    = delete $params->{+PARTIAL_TIMEOUT};

    my $self = bless({%$params, @handles}, $class);
    $self->{+MAX_READ} //= DEFAULT_MAX_READ;
    $self->set_mixed_data_mode() if $mixed;

    # Each end takes its own option and ignores the other, so pair() can pass
    # both to both. After mixed mode, which makes a reader non-blocking.
    $self->read_blocking($rb)  if defined($rb) && $self->{+RH};
    $self->write_blocking($wb) if defined($wb) && $self->{+WH};
    $self->partial_timeout($pt) if defined($pt) && $self->{+RH};

    return $self;
}

sub new {
    my $class = shift;
    my (%params) = @_;

    $class->_check_params(\%params);

    my ($rh, $wh);
    pipe($rh, $wh) or die "Could not create pipe: $!";

    binmode($wh);
    binmode($rh);

    return $class->_new_from_params(\%params, RH() => $rh, WH() => $wh);
}

sub pair {
    my $class = shift;
    my (%params) = @_;

    $class->_check_params(\%params);

    my ($rh, $wh);
    pipe($rh, $wh) or die "Could not create pipe: $!";

    binmode($wh);
    binmode($rh);

    my $r = $class->_new_from_params({%params}, RH() => $rh);
    my $w = $class->_new_from_params({%params}, WH() => $wh);

    return ($r, $w);
}

sub set_mixed_data_mode {
    my $self = shift;

    $self->throw_invalid() if $self->{+INVALID_STATE};

    $self->read_blocking(0) if $self->{+RH};

    $self->{+MIXED_DATA_MODE} = 1;
}

# Turn the bytes of a message sent with SIZE_UTF8_FLAG back into the string the
# writer had, stored as UTF-8 just as it was sent. Modifies the argument.
sub _mark_utf8 {
    utf8::decode($_[1]);
    utf8::upgrade($_[1]);
    return;
}

sub get_line_burst_or_data {
    my $self = shift;
    my %params = @_;

    $self->{+RH} // croak "Not a read handle";
    croak "Not in mixed_data_mode" unless $self->{+MIXED_DATA_MODE};

    my $buffer = $self->{+MIXED_BUFFER} //= {lines => ''};

    # An empty list tells a blocking caller the pipe is at EOF, so only a
    # non-blocking read may stop early.
    my $limit = $self->read_blocking ? 0 : $self->{+MAX_READ};
    my $read  = 0;

    while (1) {
        # An error is queued as soon as its frame is taken, so it is next in
        # the stream. The one exception is unfinished line text before a
        # frame cut off at EOF, which came first.
        if ($self->{+STATE} && $self->{+STATE}->{errors}) {
            return (line => substr($buffer->{lines}, 0, length($buffer->{lines}), ''))
                if $self->{+EOF} && !$self->{+IN_BUFFER_SIZE} && length($buffer->{lines});
            return (error => $self->_next_error);
        }

        # Everything before the next frame is line data.
        if ($self->{+IN_BUFFER_SIZE}) {
            my $at = index($self->{+IN_BUFFER}, FRAME_START);
            $at = $self->{+IN_BUFFER_SIZE} if $at < 0;
            if ($at) {
                $buffer->{lines} .= substr($self->{+IN_BUFFER}, 0, $at, '');
                $self->{+IN_BUFFER_SIZE} -= $at;
            }
        }

        if (length($buffer->{lines})) {
            # A line ends at \n, \r\n, or a lone \r. index and 4-arg substr
            # keep this linear: split or a regex match would copy the rest of
            # the buffer for every line.
            my $nl  = index($buffer->{lines}, "\n");
            my $cr  = index($nl < 0 ? $buffer->{lines} : substr($buffer->{lines}, 0, $nl), "\r");
            my $end = ($cr >= 0 && $cr != $nl - 1) ? $cr + 1 : $nl + 1;

            # A lone \r at the very end may be the first half of a \r\n split
            # across reads, so wait for the next byte. Do not wait when a frame
            # already follows it or no more data is coming.
            $end = 0
                if $cr + 1 == $end && $end == length($buffer->{lines})
                && !$self->{+IN_BUFFER_SIZE} && !$self->{+EOF};

            return (line => substr($buffer->{lines}, 0, $end, '')) if $end;

            return (line => substr($buffer->{lines}, 0, length($buffer->{lines}), ''))
                if $self->{+EOF} && !$self->{+IN_BUFFER_SIZE};
        }

        if ($self->{+IN_BUFFER_SIZE}) {
            my $got = $self->_take_frame($buffer);
            return @$got if ref $got;
            next if $got;
        }

        if ($limit <= 0 || $read < $limit) {
            my $got = $self->fill_buffer;
            $read += $got;
            next if $got;
        }
        next if $self->{+STATE} && $self->{+STATE}->{errors};    # a timeout

        # At EOF, _take_frame and the line code above always make progress.
        next if $self->{+EOF} && ($self->{+IN_BUFFER_SIZE} || length($buffer->{lines}));
        next if $self->{+EOF} && $self->_report_eof;

        return (peek => $buffer->{lines}) if $params{peek_line} && length($buffer->{lines});
        return;
    }
}

# Take the frame at the front of the input buffer, which starts with
# FRAME_START. Returns [burst => $data] or [message => $data] for a burst or
# a finished message, 1 for other progress, and 0 when the rest of the frame
# has not arrived. At EOF it never returns 0: a frame cut short is reported
# as an error. A FRAME_START that starts no frame, or whose header fails
# _frame_ok(), is line data.
sub _take_frame {
    my ($self, $buffer) = @_;

    my $have = $self->{+IN_BUFFER_SIZE};
    my $type = $have > 1 ? substr($self->{+IN_BUFFER}, 1, 1) : '';
    my $head = $type eq FRAME_BURST ? BURST_HEAD : $type eq FRAME_MESSAGE ? MESSAGE_HEAD : 0;

    if ($head) {
        # A real frame is one atomic write, so a header cut short at EOF was
        # printed text.
        return 0 if $have < $head && !$self->{+EOF};
        $type = 'not a frame' unless $have >= $head && _frame_ok($self->{+IN_BUFFER}, $type);
    }

    if ($type eq FRAME_BURST) {
        my $size = unpack('x2 n', $self->{+IN_BUFFER});
        if ($have >= BURST_HEAD + $size) {
            substr($self->{+IN_BUFFER}, 0, BURST_HEAD, '');
            $self->{+IN_BUFFER_SIZE} -= BURST_HEAD + $size;
            return [burst => substr($self->{+IN_BUFFER}, 0, $size, '')];
        }
        return 0 unless $self->{+EOF};
        my $bytes = $self->_take_rest;
        $self->_queue_error(reason => 'the pipe closed partway through a burst', partial => substr($bytes, BURST_HEAD));
        return 1;
    }

    if ($type eq FRAME_MESSAGE) {
        my @part = $self->_take_part(2, MESSAGE_HEAD);
        unless (@part) {
            return 0 unless $self->{+EOF};
            $self->_truncated(2, MESSAGE_HEAD);
            return 1;
        }
        my ($message, $flags) = $self->_assemble(@part);
        return 1 unless defined $message;
        $self->_mark_utf8($message) if $flags & SIZE_UTF8_FLAG;
        return [message => $message];
    }

    # Not a frame, or the type byte has not arrived yet.
    return 0 unless length($type) || $self->{+EOF};
    $buffer->{lines} .= substr($self->{+IN_BUFFER}, 0, 1, '');
    $self->{+IN_BUFFER_SIZE}--;
    return 1;
}

# True when the $type frame header at the start of the buffer could have come
# from a writer: its length fits in one atomic write, and its check matches.
sub _frame_ok {
    my $type = $_[1];

    if ($type eq FRAME_BURST) {
        my ($size, $check) = unpack('x2 n N', $_[0]);
        return $size + BURST_HEAD <= PIPE_BUF && $check == ($size ^ FRAME_CHECK);
    }

    my ($sum, $size, $check) = unpack('x2 %32N4 X4 L N', $_[0]);
    return ($size & SIZE_MASK) <= PIPE_BUF - MESSAGE_HEAD && $check == ($sum ^ FRAME_CHECK);
}

# The start of a mixed data mode message part: FRAME_START, the type, the
# 16-byte $header, and the check of that header.
sub _message_head {
    my ($header) = @_;
    return FRAME_START . FRAME_MESSAGE . $header . pack('N', unpack('%32N4', $header) ^ FRAME_CHECK);
}

# This is a heavily modified version of a pattern suggested on Stack Overflow
# and also used in Win32::PowerShell::IPC.
my $peek_named_pipe;
sub _win32_pipe_ready {
    my $self = shift;
    my $wh = Win32API::File::FdGetOsFHandle(fileno($self->{+RH}));

    my $buf = "";
    my $buflen = 0;

    $peek_named_pipe //= Win32::API->new("kernel32", 'PeekNamedPipe', 'NPIPPP', 'N')
        || die "Can't load PeekNamedPipe from kernel32.dll";

    my $got    = pack('L', 0);
    my $avail  = pack('L', 0);
    my $remain = pack('L', 0);

    my $ret = $peek_named_pipe->Call($wh, $buf, $buflen, $got, $avail, $remain);

    $self->{+EOF} = 1 if $ret == 0;

    return unpack('L', $avail);
}

my $set_named_pipe_handle_state;
sub _win32_set_pipe_state {
    my $self = shift;
    my ($state) = @_;
    my $wh = Win32API::File::FdGetOsFHandle(fileno($self->{+WH}));

    $set_named_pipe_handle_state //= Win32::API->new("kernel32", 'SetNamedPipeHandleState', 'NPPP', 'N')
        || die "Can't load SetNamedPipeHandleState from kernel32.dll";

    # PIPE_WAIT is 0, PIPE_NOWAIT is 1.
    my $lpmode = $state ? pack('L', 0x00000000) : pack('L', 0x00000001);

    my $ret = $set_named_pipe_handle_state->Call($wh, $lpmode, +0, +0);

    return $ret;
}

sub read_blocking {
    my $self = shift;
    my $rh   = $self->{+RH} or croak "Not a reader";

    return $self->{+READ_BLOCKING} // 1 unless @_;

    # Store what the handle is set to, so a false value such as undef cannot
    # make a non-blocking handle report itself as blocking.
    my $val = $_[0] ? 1 : 0;
    $self->{+READ_BLOCKING} = $val;
    $rh->blocking($val) unless IS_WIN32;

    return $val;
}

sub write_blocking {
    my $self = shift;
    my $wh   = $self->{+WH} or croak "Not a writer";

    return $self->{+WRITE_BLOCKING} // 1 unless @_;

    my $val = $_[0] ? 1 : 0;
    $self->{+WRITE_BLOCKING} = $val;

    if (IS_WIN32) {
        $self->_win32_set_pipe_state($val);
    }
    else {
        my $flags = fcntl($wh, &Fcntl::F_GETFL, 0);
        die $! unless defined $flags;
        if   ($val) { $flags &= ~&Fcntl::O_NONBLOCK }
        else        { $flags |= &Fcntl::O_NONBLOCK }
        fcntl($wh, &Fcntl::F_SETFL, $flags) || die $!;
    }

    return $self->{+WRITE_BLOCKING};
}

sub blocking {
    my $self = shift;

    if ($self->{+RH} && !$self->{+WH}) {
        return $self->read_blocking(@_);
    }
    elsif ($self->{+WH} && !$self->{+RH}) {
        return $self->write_blocking(@_);
    }

    my $r = $self->read_blocking(@_);
    my $w = $self->write_blocking(@_);

    return 1 if $r && $w;
    return 0 if !$r && !$w;
    return undef;
}

sub size {
    my $self = shift;
    return unless defined &Fcntl::F_GETPIPE_SZ;
    my $fh = $self->{+WH} // $self->{+RH};
    fcntl($fh, Fcntl::F_GETPIPE_SZ(), 0);
}

sub resize {
    my $self = shift;
    my ($size) = @_;

    # The kernel takes an int, so a larger value would wrap and shrink the
    # pipe while reporting success.
    croak "Invalid pipe size: " . ($size // 'undef')
        unless defined($size) && $size =~ m/\A[0-9]+\z/ && $size > 0 && $size <= 2**31 - 1;

    return unless defined &Fcntl::F_SETPIPE_SZ;
    my $fh = $self->{+WH} // $self->{+RH};

    # Force numeric. fcntl(F_SETPIPE_SZ) takes a string as a buffer and fails
    # with EINVAL.
    fcntl($fh, Fcntl::F_SETPIPE_SZ(), $size + 0);
}

my $ONE_MB = 1 * 1024 * 1024;

sub max_size {
    return $ONE_MB unless -e '/proc/sys/fs/pipe-max-size';

    open(my $max, '<', '/proc/sys/fs/pipe-max-size') or return $ONE_MB;
    chomp(my $val = <$max>);
    close($max);
    # Force numeric. Callers may pass this to fcntl(F_SETPIPE_SZ), which takes
    # a string as a buffer and fails with EINVAL.
    return ($val + 0) || $ONE_MB;
}

sub resize_or_max {
    my $self = shift;
    my ($size) = @_;
    $size = min($size, $self->max_size);
    $self->resize($size);
}

sub is_reader {
    my $self = shift;
    return 1 if $self->{+RH} && !$self->{+WH};
    return undef;
}

sub is_writer {
    my $self = shift;
    return 1 if $self->{+WH} && !$self->{+RH};
    return undef;
}

sub clone_writer {
    my $self = shift;
    open(my $fh, '>&:raw', $self->{+WH}) or die "Could not clone filehandle: $!";
    return $self->_clone(WH() => $fh);
}

sub clone_reader {
    my $self = shift;
    open(my $fh, '<&:raw', $self->{+RH}) or die "Could not clone filehandle: $!";
    return $self->_clone(RH() => $fh);
}

# A new object on the cloned handle, with this object's settings. The handles
# share their blocking flag, so the clone copies the blocking setting rather
# than changing it.
sub _clone {
    my $self = shift;
    my @keys = (READ_SIZE(), MAX_READ(), USE_IO_SELECT(), MIXED_DATA_MODE(), READ_BLOCKING(), WRITE_BLOCKING(), PARTIAL_TIMEOUT());
    return bless({@_, map { exists($self->{$_}) ? ($_ => $self->{$_}) : () } @keys}, ref($self));
}

sub writer {
    my $self = shift;

    croak "pipe was set to reader, cannot set to writer" unless $self->{+WH};

    return 1 unless $self->{+RH};

    close(delete $self->{+RH});
    return 1;
}

sub reader {
    my $self = shift;

    croak "pipe was set to writer, cannot set to reader" unless $self->{+RH};

    return 1 unless $self->{+WH};

    $self->_flush_before_close;
    close(delete $self->{+WH});
    return 1;
}

# Buffered bursts from non-blocking writes must not be silently dropped when
# the write handle goes away (DESTROY would also croak trying to flush them
# without a handle).
sub _flush_before_close {
    my $self = shift;
    return if $self->{+HIT_EPIPE} || $self->{+INVALID_STATE};
    $self->flush(blocking => 1) if $self->pending_output;
}

sub close {
    my $self = shift;

    # Close both handles even if the final flush croaks, then rethrow.
    my $err;
    if ($self->{+WH}) {
        eval { $self->_flush_before_close; 1 } or $err = $@;
        close(delete $self->{+WH});
    }
    close(delete $self->{+RH}) if $self->{+RH};
    die $err if defined $err;
    return;
}

# The bytes write_burst() sends for $data, or undef when they do not fit in
# one atomic write.
sub _burst_frame {
    my ($self, $data) = @_;

    # Send the bytes the string is stored as. There is no header to mark a
    # UTF-8 string, so the reader gets the bytes.
    $data = "$data" if ref $data;
    utf8::encode($data) if utf8::is_utf8($data);

    my $size = length($data);
    return $size <= PIPE_BUF ? $data : undef unless $self->{+MIXED_DATA_MODE};

    return undef if $size > MAX_BURST || $size + BURST_HEAD > PIPE_BUF;
    return FRAME_START . FRAME_BURST . pack('nN', $size, $size ^ FRAME_CHECK) . $data;
}

sub fits_in_burst {
    my $self = shift;
    my $frame = $self->_burst_frame(@_) // return undef;
    return length($frame);
}

sub write_burst {
    my $self = shift;
    croak "write_burst requires defined data" unless defined $_[0];
    my $frame = $self->_burst_frame(@_) // return undef;

    $self->_check_writable;
    return 1 unless length($frame);    # an empty plain burst sends nothing

    push @{$self->_out_queue(_get_tid())} => $frame;
    $self->flush();

    return 1;
}

sub DESTROY {
    my $self = shift;
    local ($., $@, $!, $^E, $?);
    return if $self->{+HIT_EPIPE} || $self->{+INVALID_STATE};
    $self->flush(blocking => 1) if $self->{+WH} && $self->pending_output;
}

sub pending_output {
    my $self = shift;
    my $buffer = $self->{+OUT_BUFFER} or return 0;
    return @$buffer ? 1 : 0;
}

sub flush {
    my $self = shift;
    my %params = @_;
    my $blocking = $params{blocking} // $self->{+WRITE_BLOCKING} // 1;

    my $buffer = $self->{+OUT_BUFFER} // return;
    $buffer = $self->_out_queue(_get_tid()) if @$buffer;

    # A signal handler that writes to this pipe while a flush is blocked would
    # otherwise send the head entry a second time and drop the next one. Its
    # parts stay queued, and this loop sends them in order.
    return if $self->{_flushing};
    local $self->{_flushing} = 1;

    while (@$buffer) {
        # A frame that went out has already left the queue, see _write_burst().
        next if defined $self->_write_burst($buffer);
        return unless $blocking;

        # The pipe is full, and this writer is set to block but its handle is
        # non-blocking (always the case on Hurd, where every part goes out
        # with a non-blocking send()), so wait for the reader to make room
        # instead of spinning.
        require Time::HiRes;
        Time::HiRes::sleep(0.001);
    }

    return;
}

# Write the frame at the head of $queue, and remove it from $queue once it is
# sent. Returns the bytes written, or undef when the pipe is full and the
# handle does not block.
sub _write_burst {
    my $self = shift;
    my ($queue) = @_;
    my $data = $queue->[0];
    my $size = length($data);

    my $wh = $self->{+WH} or croak "Cannot call write on a pipe reader";

    croak "Disconnected pipe" if $self->{+HIT_EPIPE};

    # Remove the frame in the same statement as the write that sent it, with no
    # logical operator in between. Perl runs a deferred signal handler only between
    # statements and at logical operators, so a handler that dies cannot leave
    # a sent frame queued for flush() to send again. A frame that was only
    # partly sent is removed too, since sending it again would only add bytes
    # the reader cannot use. A failed write returns undef, which compares as 0
    # here.
    no warnings 'uninitialized';
    my $wrote;
    SWRITE: {
        if (IS_HURD) {
            # A named FIFO is not a socket, so it gets a plain write.
            splice(@$queue, 0, ($wrote = send($wh, $data, MSG_DONTWAIT)) > 0);
            splice(@$queue, 0, ($wrote = syswrite($wh, $data, $size)) > 0) if !defined($wrote) && $! == ENOTSOCK;
        }
        else {
            splice(@$queue, 0, ($wrote = syswrite($wh, $data, $size)) > 0);
        }

        # $! is only meaningful when syswrite fails.
        unless (defined $wrote) {
            if ($! == EPIPE || (IS_WIN32 && $! == 22)) {
                $self->{+HIT_EPIPE} = 1;
                delete $self->{+OUT_BUFFER};
                croak "Disconnected pipe";
            }
            return undef if $NONBLOCK_ERRNO{0 + $!} || (IS_WIN32 && $! == 28);    # Non-blocking, pipe full
            redo SWRITE if $RETRY_ERRNO{0 + $!};
            $self->throw_invalid("syswrite failed: $!");
        }

        # If nothing was written, the pipe has no room yet. If only part of the
        # frame was written, the reader is misaligned for good.
        return undef unless $wrote;
        last SWRITE if $wrote == $size;
        $self->throw_invalid("partial write: $wrote of $size bytes");
    }

    return $wrote;
}

# Croak before anything is queued, so a write that cannot happen leaves no
# output behind.
sub _check_writable {
    my $self = shift;
    my $wh = $self->{+WH} or croak "Cannot call write on a pipe reader";
    croak "Cannot call write on a closed pipe" unless defined fileno($wh);
    croak "Disconnected pipe" if $self->{+HIT_EPIPE};
}

# The output queue, for the caller to add to. Queued output belongs to the
# process and thread that queued it: a forked child or a cloned thread drops
# what it inherited, because the original still holds those frames and sends
# them itself.
sub _out_queue {
    my ($self, $tid) = @_;
    my $owner = "$$:$tid";
    my $queue = $self->{+OUT_BUFFER} //= [];

    @$queue = () if @$queue && ($self->{+OUT_OWNER} // $owner) ne $owner;
    $self->{+OUT_OWNER} = $owner unless @$queue;

    return $queue;
}

sub write_message {
    my $self = shift;
    my ($data) = @_;

    croak "write_message requires a defined message" unless defined $data;
    $self->_check_writable;

    # Stringify an object first, because the UTF-8 check must look at its
    # string, not the reference.
    $data = "$data" if ref $data;

    # Send the bytes the string is stored as, and flag a UTF-8 string so the
    # reader can hand back the same string.
    my $flag = 0;
    if (utf8::is_utf8($data)) {
        utf8::encode($data);
        $flag = SIZE_UTF8_FLAG;
    }

    # $data is a byte string from here on (encoded above if it was UTF-8), so
    # core length and substr count bytes.
    my $tid    = _get_tid();
    my $mixed  = $self->{+MIXED_DATA_MODE};
    my $chunk  = $mixed ? PIPE_BUF - MESSAGE_HEAD : $dsize;
    my $queue  = $self->_out_queue($tid);
    my $dtotal = length($data);

    # An empty message still needs one part, or it would never be sent.
    my $parts = int($dtotal / $chunk);
    $parts++ if $dtotal % $chunk || !$parts;

    # Most messages are one part, so skip the loop for them. The frame head is
    # written out here, not built by _message_head(), to save a sub call.
    if ($parts == 1) {
        my $header = pack("l2L2", $$, $tid, 0, $dtotal | $flag);
        push @$queue => $mixed
            ? FRAME_START . FRAME_MESSAGE . $header . pack('N', unpack('%32N4', $header) ^ FRAME_CHECK) . $data
            : $header . $data;
    }
    else {
        # Queue all the parts at once, so a signal handler cannot queue a
        # message between them, or die with only some of this message's parts
        # queued.
        my @frames;
        my $id = $parts - 1;
        for (my $part = 0; $part < $parts; $part++) {
            my $bytes = substr($data, $part * $chunk, $chunk);
            my $cont  = $part ? SIZE_CONT_FLAG : 0;
            my $header = pack("l2L2", $$, $tid, $id--, length($bytes) | $flag | $cont);
            push @frames => ($mixed ? _message_head($header) : $header) . $bytes;
        }
        push @$queue => @frames;
    }

    $self->flush();
    return $parts;
}

# Take one whole message part off the front of the buffer, but only if all of
# it is already there: $lead bytes (the frame start and type in mixed mode),
# the 16 byte header, the check in mixed mode, then the payload. $skip is the
# number of bytes before the payload. Returns ($pid, $tid, $id, $flags,
# $data), or nothing (buffer untouched) when the part is incomplete.
sub _take_part {
    my ($self, $lead, $skip) = @_;

    my $have = $self->{+IN_BUFFER_SIZE} or return;
    return if $have < $skip;

    my ($pid, $tid, $id, $size) = $lead
        ? unpack("x$lead l2L2", $self->{+IN_BUFFER})
        : unpack('l2L2', $self->{+IN_BUFFER});
    my $flags = $size & (SIZE_UTF8_FLAG | SIZE_CONT_FLAG);
    $size &= SIZE_MASK;

    # Plain mode has no frame marker to find the next part by, so a size no
    # writer could have sent means the stream is misaligned for good.
    $self->throw_invalid("Impossible message part size $size, the stream is misaligned")
        if $size > PIPE_BUF - $skip;

    my $total = $skip + $size;
    return if $have < $total;

    substr($self->{+IN_BUFFER}, 0, $skip, '');
    my $data = substr($self->{+IN_BUFFER}, 0, $size, '');
    $self->{+IN_BUFFER_SIZE} = $have - $total;

    return ($pid, $tid, $id, $flags, $data);
}

# Add one part to the reassembly state. Returns ($message, $flags, $parts)
# once the final part (id 0) arrives, nothing before that. $parts lists the
# part ids received, and is undef for a single-part message with no earlier
# parts pending, which skips the bookkeeping entirely. A message that cannot
# be completed is queued as an error instead.
sub _assemble {
    my ($self, $pid, $tid, $id, $flags, $data) = @_;

    my $state   = $self->{+STATE} //= {};
    my $buffers = $state->{buffers};
    return ($data, $flags) if $id == 0 && !($flags & SIZE_CONT_FLAG) && !($buffers && %$buffers);

    my $tag     = "$pid:$tid";
    my $pending = $buffers && exists $buffers->{$tag};

    if ($flags & SIZE_CONT_FLAG) {
        # Part ids count down by one. Any other id means a part is missing or
        # came twice, so the message so far is lost, and its later parts are
        # reported as "the first part never arrived".
        if ($pending && $id != $state->{parts}->{$tag}->[-1] - 1) {
            $self->_lose_partial($tag, 'a part of the message is missing or repeated');
            $pending = 0;
        }
        $state->{orphans}->{$tag} = 1 unless $pending;
    }
    elsif ($pending) {
        $self->_lose_partial($tag, 'the writer started another message before finishing this one');
    }

    push @{$state->{parts}->{$tag} //= []} => $id;
    # Append in place. Rebuilding the string per part is quadratic in message
    # size.
    $state->{buffers}->{$tag} .= $data;
    return unless $id == 0;

    if ($state->{orphans} && $state->{orphans}->{$tag}) {
        $self->_lose_partial($tag, 'the first part never arrived');
        return;
    }

    my $parts = delete $state->{parts}->{$tag};
    return (delete($state->{buffers}->{$tag}), $flags, $parts);
}

# Queue an error for get_line_burst_or_data() to return or read_message() to
# throw. Fields not given are unknown.
sub _queue_error {
    my ($self, %info) = @_;
    push @{($self->{+STATE} //= {})->{errors}} => {
        pid            => undef,
        tid            => undef,
        parts_expected => undef,
        parts_received => 0,
        bytes_received => length($info{partial}),
        %info,
    };
    return;
}

# Give up on the message being assembled for $tag and queue it as an error.
sub _lose_partial {
    my ($self, $tag, $reason) = @_;

    my $state  = $self->{+STATE};
    my $parts  = delete $state->{parts}->{$tag};
    my $data   = delete $state->{buffers}->{$tag};
    my $orphan = $state->{orphans} && delete $state->{orphans}->{$tag};
    my ($pid, $tid) = split /:/, $tag;

    $self->_queue_error(
        pid            => $pid,
        tid            => $tid,
        reason         => $reason,
        parts_expected => $orphan ? undef : $parts->[0] + 1,
        parts_received => scalar(@$parts),
        partial        => $data,
    );
}

# Remove and return everything in the input buffer.
sub _take_rest {
    my $self  = shift;
    my $bytes = substr($self->{+IN_BUFFER}, 0, $self->{+IN_BUFFER_SIZE}, '');
    $self->{+IN_BUFFER_SIZE} = 0;
    return $bytes;
}

# At EOF the rest of the buffer is a message part that was cut short. $lead
# is the number of frame bytes before its header, and $skip the number before
# its payload.
sub _truncated {
    my ($self, $lead, $skip) = @_;

    my $bytes  = $self->_take_rest;
    my $reason = 'the pipe closed partway through a message part';

    return $self->_queue_error(reason => $reason, partial => substr($bytes, $lead))
        if length($bytes) < $lead + $psize;

    my ($pid, $tid, undef, $size) = unpack("x$lead l2L2", $bytes);

    # If the cut-off part continues a message already being assembled, report
    # that message once, with this part's bytes added.
    my $state = $self->{+STATE};
    my $tag   = "$pid:$tid";
    if (($size & SIZE_CONT_FLAG) && $state && $state->{buffers} && exists $state->{buffers}->{$tag}) {
        $state->{buffers}->{$tag} .= substr($bytes, $skip);
        return $self->_lose_partial($tag, $reason);
    }

    $self->_queue_error(pid => $pid, tid => $tid, reason => $reason, partial => substr($bytes, $skip));
}

# At EOF, every message still being assembled will never finish. Queues an
# error for each and returns how many errors are waiting.
sub _report_eof {
    my $self  = shift;
    my $state = $self->{+STATE} or return 0;

    $self->_lose_partial($_, 'the pipe closed before the message finished') for sort keys %{$state->{buffers} // {}};

    return $state->{errors} ? scalar(@{$state->{errors}}) : 0;
}

# Remove and return the oldest queued error.
sub _next_error {
    my $self   = shift;
    my $state  = $self->{+STATE} or return;
    my $errors = $state->{errors} or return;

    my $info = shift @$errors;
    delete $state->{errors} unless @$errors;
    return $info;
}

sub _error_string {
    my ($self, $info) = @_;

    my $from = defined($info->{pid}) ? "pid $info->{pid} tid $info->{tid}" : "an unknown writer";
    my $got  = defined($info->{parts_expected})
        ? "got $info->{parts_received} of $info->{parts_expected} parts"
        : "got $info->{bytes_received} bytes";

    return "Lost a message from $from: $info->{reason} ($got)";
}

sub read_message {
    my $self = shift;
    my %params = @_;

    # Frames would be parsed as plain message headers.
    croak "read_message cannot be used in mixed_data_mode" if $self->{+MIXED_DATA_MODE};

    my ($id, $out, $flags) = $self->_extract_message(%params);

    return unless defined $id;

    if ($flags && $flags & SIZE_UTF8_FLAG) {
        if ($params{debug}) { $self->_mark_utf8($out->{message}) }
        else                 { $self->_mark_utf8($out) }
    }

    return $out;
}

sub _extract_message {
    my $self   = shift;
    my %params = @_;

    while (1) {
        croak $self->_error_string($self->_next_error) if $self->{+STATE} && $self->{+STATE}->{errors};

        # Take a part only once all of it is buffered. Until then its header
        # stays in the buffer, so nothing is held in state between calls.
        # When the part is incomplete, one read usually brings the rest.
        my @part = $self->_take_part(0, $psize);
        unless (@part) {
            next if $self->fill_buffer;
            next if $self->{+STATE} && $self->{+STATE}->{errors};    # a timeout

            # Nothing more came: EOF, or a non-blocking read found nothing. At
            # EOF, leftover bytes are a part that was cut short, and messages
            # still being assembled will never finish. Report them rather than
            # look like a clean EOF.
            return unless $self->{+EOF};
            $self->_truncated(0, $psize) if $self->{+IN_BUFFER_SIZE};
            next if $self->_report_eof;
            return;
        }

        my ($pid, $tid, $id) = @part;
        my ($message, $flags, $parts) = $self->_assemble(@part);

        next unless defined $message;

        return ($id, $message, $flags) unless $params{debug};
        return ($id, {message => $message, parts => $parts // [$id], pid => $pid, tid => $tid}, $flags);
    }
}

# Use the optional XS backend when it is installed. This runs after every
# sub above is compiled, so the pure-Perl versions stay reachable as
# _pp_<name> for the XS code to call on debug reads.
my $BACKEND = 'PP';
unless (IS_WIN32 || $ENV{ATOMIC_PIPE_NO_XS}) {
    local $@;
    if (eval { require Atomic::Pipe::XS; 1 } && ($Atomic::Pipe::XS::ABI_VERSION // 0) == 2) {
        no strict 'refs';
        no warnings 'redefine';
        for my $name (qw/write_message write_burst flush read_message get_line_burst_or_data/) {
            *{"_pp_$name"} = \&{$name};
            *{$name} = \&{"Atomic::Pipe::XS::$name"};
        }
        $BACKEND = 'XS';
    }
}

sub BACKEND { $BACKEND }

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Atomic::Pipe - Send atomic messages from multiple writers across a POSIX pipe.

=head1 DESCRIPTION

If several processes or threads write to one pipe, their writes can arrive
mixed together, with one message cut into pieces by another. Atomic::Pipe
lets many writers send messages of any size down one pipe, and the reader
gets each message whole.

POSIX makes a write to a pipe atomic when it is no larger than C<PIPE_BUF>
bytes. Atomic::Pipe splits each message into parts that fit, sends each part
in one write, and reassembles the parts on the reader. L</"WIRE FORMAT">
shows the bytes it sends. From
L<https://man7.org/linux/man-pages/man7/pipe.7.html>:

    POSIX.1 says that write(2)s of less than PIPE_BUF bytes must be
    atomic: the output data is written to the pipe as a contiguous
    sequence.  Writes of more than PIPE_BUF bytes may be nonatomic: the
    kernel may interleave the data with data written by other processes.
    POSIX.1 requires PIPE_BUF to be at least 512 bytes.  (On Linux,
    PIPE_BUF is 4096 bytes.) [...]

Messages from one process or thread arrive in the order they were sent.
Messages from different writers can arrive in any order.

B<NOTES:>

=over 4

=item 1.

Atomic::Pipe relies on POSIX pipe semantics, and some features are missing on
older systems and some platforms.

=item 2.

On Windows, Atomic::Pipe needs L<Win32::API> and L<Win32API::File>.

=item 3.

Atomic::Pipe sends the bytes Perl stores for a string, so wide characters
need no encoding first.

=item 4.

If a message's string is stored as UTF-8, the reader returns an equal string,
also stored as UTF-8.

=item 5.

Encoding layers such as C<:utf8> work for plain prints and line reads, but
not for messages or bursts.

=item 6.

Both ends of a pipe must run the same version of Atomic::Pipe. Mixing
versions is not supported and can lose messages.

=item 7.

On GNU/Hurd, messages and bursts from several writers to one named FIFO can
arrive mixed together when the FIFO is nearly full. Unnamed pipes keep them
whole. Each time an unnamed pipe fills, a blocking writer waits about 20 ms
before it tries again. A writer that outpaces its reader is therefore slower
on Hurd than on other systems.

=back

=head1 XS ENHANCEMENTS

If you need more speed, install L<Atomic::Pipe::XS>. When it is installed,
Atomic::Pipe uses it automatically, with the same API and the same bytes on
the pipe. Windows always uses the pure-Perl code. Other platforms use it when
the installed Atomic::Pipe::XS is older than 0.002, or when the
C<ATOMIC_PIPE_NO_XS> environment variable is true.
C<< Atomic::Pipe->BACKEND >> returns C<'XS'> or C<'PP'> to say which one is in
use.

These numbers come from one writer process and one reader on Linux, perl
5.44, with a 64 KB pipe. Each number is the median of three runs.

    Operation             Pure Perl         XS                Speedup
    message, 100 bytes    444,000/s         3,410,000/s       7.7x
    message, 16 KB        141,000/s         384,000/s         2.7x
    message, 1.6 MB       1,210/s           4,480/s           3.7x
    mixed, 100 B message  441,000/s         3,380,000/s       7.7x
    mixed, 100 B burst    480,000/s         4,400,000/s       9.2x
    mixed, 80 B line      2,100,000/s       5,780,000/s       2.7x

=head1 SYNOPSIS

=for highlighter language=perl

    use Atomic::Pipe;

    my ($r, $w) = Atomic::Pipe->pair;

    # $parts is the number of atomic parts the message was split into,
    # always 1 or more. You can ignore it.
    my $parts = $w->write_message("Hello");

    # $msg is "Hello"
    my $msg = $r->read_message;

    # Make the reader non-blocking:
    $r->blocking(0);

    # A non-blocking writer uses a queue. Later writes and flush() send what
    # is queued. Destroying the writer blocks until the queue is sent.
    $w->blocking(0);

    # Nothing was sent and the reader does not block, so $msg2 is undef.
    my $msg2 = $r->read_message;

Several writers in forked processes:

=for highlighter language=perl

    use Test2::V0;
    use Test2::Require::RealFork;
    use Test2::IPC;
    use Atomic::Pipe;

    my ($r, $w) = Atomic::Pipe->pair;

    # Forks and runs your coderef, then exits.
    sub worker(&) {
        my ($code) = @_;
        my $pid = fork // die "Could not fork: $!";
        return $pid if $pid;
        $code->();
        exit 0;
    }

    my $size = Atomic::Pipe->PIPE_BUF;

    my @pids;
    push @pids => worker { is($w->write_message("aa" x $size), 3, "$$ Wrote 3 chunks") };
    push @pids => worker { is($w->write_message("bb" x $size), 3, "$$ Wrote 3 chunks") };
    push @pids => worker { is($w->write_message("cc" x $size), 3, "$$ Wrote 3 chunks") };

    my @messages = ();
    push @messages => $r->read_message for 1 .. 3;

    is(
        [sort @messages],
        [sort(('aa' x $size), ('bb' x $size), ('cc' x $size))],
        "Got all 3 long messages, not mangled or mixed, order not guaranteed"
    );

    waitpid($_, 0) for @pids;

    done_testing;

=head1 MIXED DATA MODE

In mixed data mode the writer's pipe also serves as STDOUT or STDERR, so
ordinary prints share the pipe with messages and bursts.
C<get_line_burst_or_data()> on the reader separates them, returning each
printed line, burst, and message in turn. This works because each burst and
message part is one atomic write, framed as described in L</"WIRE FORMAT">.

=for highlighter language=perl

    my $data = "some message data";

    # Create a pair in mixed data mode
    my ($r, $w) = Atomic::Pipe->pair(mixed_data_mode => 1);

    # Send STDOUT to the write handle
    open(STDOUT, '>&', $w->wh) or die "Could not clone write handle: $!";

    # Send each print at once, so it stays in order with the messages
    STDOUT->autoflush(1);

    print "A line!\n";

    print "Start a line ..."; # Note no "\n"

    # A burst may hold any bytes, including newlines. The reader gets it whole.
    $w->write_burst("This is a burst message\n\n\n");

    # Sent in atomic parts
    $w->write_message($data);

    print "... Finish the line we started earlier\n";

    my ($type, $got) = $r->get_line_burst_or_data;
    # Type: 'line'
    # Got:  "A line!\n"

    ($type, $got) = $r->get_line_burst_or_data;
    # Type: 'burst'
    # Got:  "This is a burst message\n\n\n"

    ($type, $got) = $r->get_line_burst_or_data;
    # Type: 'message'
    # Got:  "some message data"

    ($type, $got) = $r->get_line_burst_or_data;
    # Type: 'line'
    # Got:  "Start a line ...... Finish the line we started earlier\n"

    # The reader is non-blocking, so this returns an empty list.
    ($type, $got) = $r->get_line_burst_or_data;
    # Type: undef
    # Got:  undef

To turn on mixed data mode after construction, call C<set_mixed_data_mode()>
on both ends:

    $r->set_mixed_data_mode();
    $w->set_mixed_data_mode();

C<set_mixed_data_mode()> makes the reader non-blocking. The writer keeps its
blocking mode and sends every burst and message as a frame.

B<NOTES:>

=over 4

=item 1.

A C<\x0E> in printed text is read as line text. The reader takes it for a
frame only if a type byte and a frame header with a matching 4-byte check
follow it (see L</"WIRE FORMAT">), and printed binary data is very unlikely to
contain that.

=back

=head1 LOST MESSAGES

If a writer stops partway through a message, only that message is lost. What
the reader sees depends on how it reads:

=over 4

=item * If you use C<read_message()>, it croaks once for the lost message. Catch it with C<eval> to keep reading the other writers.

=item * If you use C<get_line_burst_or_data()>, it returns C<('error', \%info)> instead of croaking.

=back

C<eof()> stays false until every lost message has been reported.

C<%info> holds:

=over 4

=item * pid, tid - The writer's process and thread ids, from the part headers. They are undef if no header arrived.

=item * reason - One of the reasons below.

=item * parts_expected - How many parts the message has. It is undef if the first part never arrived.

=item * parts_received - How many parts arrived.

=item * bytes_received - How many data bytes arrived.

=item * partial - The data bytes that arrived, as bytes.

=back

The reasons:

=over 4

=item * C<"the pipe closed before the message finished"> - Every writer closed while the message was incomplete.

=item * C<"the writer started another message before finishing this one"> - The same process and thread sent the first part of a new message.

=item * C<"the first part never arrived"> - Later parts arrived without the first.

=item * C<"a part of the message is missing or repeated"> - A part of the message was skipped or sent twice. Later parts of that message are then reported with C<"the first part never arrived">.

=item * C<"the pipe closed partway through a message part"> - The pipe reached EOF in the middle of a part. Only a broken writer causes this.

=item * C<"the pipe closed partway through a burst"> - The pipe reached EOF after a burst's header arrived but before all of its data, in mixed data mode.

=item * C<"timed out waiting for the rest of the message"> - The timeout set with C<partial_timeout()> passed.

=back

If a writer dies while other writers keep the pipe open, the reader notices
when that writer writes again or when the pipe closes. If
C<partial_timeout()> is set, the reader also notices once the timeout passes.

=head1 COMPRESSION

Atomic::Pipe does not compress data. The constructors croak if given the zstd
options of versions before 0.034. To shrink large payloads, compress them
yourself and send the result with C<write_message()>:

=for highlighter language=perl

    use Compress::Zstd qw/compress decompress/;

    $w->write_message(compress($data));
    my $data = decompress($r->read_message);

On a local pipe compression does not make a stream faster. It helps only when
writers must not wait for a slow reader, because compressed messages take less
room in the pipe buffer.

=head1 WIRE FORMAT

The format may change between versions, so both ends must run the same
version.

A message is split into parts. Each part goes out in one write(2) of at most
C<PIPE_BUF> bytes, so it arrives whole. A part is a 16-byte header and then
the data:

    pack('l2L2', $pid, $tid, $part_id, $size) . $data

=over 4

=item * $pid - The writer's process id (signed 32-bit).

=item * $tid - The writer's thread id, or 0 if threads are not loaded (signed 32-bit).

=item * $part_id - Counts down to 0, so a message in 3 parts sends ids 2, 1, and 0. Part 0 is always last, so the reader knows the message is complete.

=item * $size - The low 29 bits are the length of C<$data>. Bit 30 (C<0x40000000>) is set on every part of a message whose string was stored as UTF-8, and the reader then returns the message as a UTF-8 string. Bit 29 (C<0x20000000>) is set on every part except the first, so the reader can tell when a writer stopped partway through a message.

=back

The fields use the machine's native byte order. A part holds at most
C<PIPE_BUF - 16> bytes of data (C<PIPE_BUF - 22> in mixed data mode). An empty
message is one part with no data. Parts from different writers can arrive
interleaved. The reader puts them back together by process and thread id.

When you use a plain pipe instead of mixed data mode, a burst is sent as raw
bytes with no header, and it may not be longer than C<PIPE_BUF>.

In mixed data mode every burst and message part is a frame. A frame starts
with the shift-out byte (C<\x0E>) and a type byte, and a 4-byte check follows
the burst's length or the part's header:

    burst:        "\x0E\x11" . pack('nN', $size, $size ^ 0xA55A3CC3) . $data
    message part: "\x0E\x10" . $header . pack('N', unpack('%32N4', $header) ^ 0xA55A3CC3) . $data

C<$size> is the length of C<$data>. The check is always big-endian, and the
sum is taken over the header's four 32-bit words read as big-endian. Frames
carry their length and have no end marker, so bursts and messages may hold any
bytes. A burst frame must fit in C<PIPE_BUF>, and its data is at most 65535
bytes.

The reader takes bytes for a frame only when the check matches and the length
fits in one atomic write, so printed binary data is very unlikely to be
mistaken for a frame. Bytes outside a frame are line text, and so is a
C<\x0E> that does not start a frame.

=head1 ATTRIBUTES AND METHODS

=head2 CLASS METHODS

=over 4

=item $bytes = Atomic::Pipe->PIPE_BUF

Returns the most bytes one write to a pipe can send atomically, or 512 if
POSIX does not report it.

=item $name = Atomic::Pipe->BACKEND

Returns C<'XS'> when the L<Atomic::Pipe::XS> backend is in use, and C<'PP'>
otherwise.

L</"XS ENHANCEMENTS"> says when the XS backend is used. Set
C<ATOMIC_PIPE_NO_XS> before loading Atomic::Pipe, because the backend is
chosen at load time.

B<NOTES:>

=over 4

=item 1.

The XS backend replaces C<write_message()>, C<write_burst()>, C<flush()>,
C<read_message()>, and C<get_line_burst_or_data()>.

=item 2.

While XS is in use, overriding private helpers such as C<_write_burst()> or
C<_extract_message()> in a subclass has no effect, except on
C<< read_message(debug => 1) >>.

=back

=item $bool = Atomic::Pipe->HAVE_IO_SELECT

Returns 1 if L<IO::Select> is installed, and 0 otherwise. When IO::Select
is installed, C<fill_buffer()> uses it by default to wait for the pipe to
become readable, except on Windows.

=item ($r, $w) = Atomic::Pipe->pair

=item ($r, $w) = Atomic::Pipe->pair(%params)

Creates a pipe and returns a reader and a writer for it.

B<Arguments:>

=over 4

=item * max_read => $bytes - Optional: Sets C<max_read()>.

=item * mixed_data_mode => $bool - Optional: Turns on mixed data mode, see L</"MIXED DATA MODE">.

=item * partial_timeout => $seconds - Optional: Sets C<partial_timeout()> on a reader. A writer ignores it.

=item * read_blocking => $bool - Optional: Sets C<read_blocking()> on a reader. A writer ignores it.

=item * read_size => $bytes - Optional: Sets C<read_size()>.

=item * use_io_select => $bool - Optional: Sets C<use_io_select()>. Croaks if true and IO::Select is not installed.

=item * write_blocking => $bool - Optional: Sets C<write_blocking()> on a writer. A reader ignores it.

=back

Every constructor takes these options and croaks on any other, naming the
valid ones. To change the blocking mode later, call C<blocking()>.

=item $p = Atomic::Pipe->new

=item $p = Atomic::Pipe->new(%params)

Returns one object that holds both ends of a new pipe. Most code wants
C<pair()> instead. To split the object into a reader and a writer, see
L</"SPLITTING THE PIPE INTO READER AND WRITER">.

B<NOTES:>

=over 4

=item 1.

Close every handle you do not need, or the reader never sees EOF.

=back

=item $r = Atomic::Pipe->read_fifo($FIFO_PATH, %params)

=item $w = Atomic::Pipe->write_fifo($FIFO_PATH, %params)

Open the FIFO at C<$FIFO_PATH> and return a reader or a writer.

These are separate constructors because the mode a FIFO reader needs is not
obvious. C<read_fifo()> opens the FIFO with C<< '+<' >>, for reading and
writing.

B<NOTES:>

=over 4

=item 1.

A reader from C<read_fifo()> never sees EOF, because it holds a write end
itself.

=item 2.

Blocking reads wait forever once all writers are gone. Send your own "done"
message, or use a non-blocking reader with your own exit condition.

=item 3.

C<write_fifo()> blocks until some process has the FIFO open for reading.

=back

=item $p = Atomic::Pipe->from_fh($fh, %params)

=item $p = Atomic::Pipe->from_fh($mode, $fh, %params)

Returns a reader or a writer for C<$fh>. Croaks if C<$fh> is not a pipe.
Without C<$mode>, it works out from C<$fh> whether to make a reader or a
writer, and duplicates the handle.

Valid modes:

=over 4

=item '>&'

Write-only. Duplicates the handle.

=item '>&='

Write-only. Reuses the same file descriptor instead of duplicating it.

=item '<&'

Read-only. Duplicates the handle.

=item '<&='

Read-only. Reuses the same file descriptor instead of duplicating it.

=back

B<NOTES:>

=over 4

=item 1.

Working out the mode from the handle works on Linux but not on BSD or
Solaris. Pass C<$mode> on other platforms.

=item 2.

Working out the mode also fails if the handle has extra flags set, such as
C<O_NONBLOCK>.

=back

=item $p = Atomic::Pipe->from_fd($mode, $fd, %params)

Returns a reader or a writer for file descriptor number C<$fd>. Croaks if
C<$fd> is not a pipe. C<$mode> is required and takes the same values as for
C<from_fh()>.

=back

=head2 OBJECT METHODS

=head3 PRIMARY INTERFACE

=over 4

=item $parts = $w->write_message($msg)

Sends C<$msg> as one or more atomic parts and returns the number of parts. An
empty string is sent as one part. It croaks before queueing anything if
C<$msg> is undefined, if this object has no write handle, if the handle was
closed, or if the pipe is disconnected.

On a non-blocking writer some parts may still be queued when this returns.
Call C<flush()> to send them, or call C<pending_output()> to see whether any
are left.

B<NOTES:>

=over 4

=item 1.

If the reader is gone, the write raises C<SIGPIPE>, which kills the process
by default.

=item 2.

If C<SIGPIPE> is ignored (C<< $SIG{PIPE} = 'IGNORE' >>), the write croaks
with C<"Disconnected pipe">. Every later C<write_message()> and non-empty
C<write_burst()> on this object croaks the same way.

=back

=item $msg = $r->read_message

=item $info = $r->read_message(debug => 1)

Returns the next message. A blocking reader waits for one. A non-blocking
reader returns undef when no whole message is ready. At EOF it returns undef.

B<Arguments:>

=over 4

=item * debug => $bool - Optional: Return a hashref instead: C<< {message => $msg, parts => [...], pid => $pid, tid => $tid} >>. C<parts> lists the part ids received, in order, such as C<[2, 1, 0]>. C<pid> and C<tid> are the writer's process and thread ids (C<tid> is 0 if threads are not loaded).

=back

B<NOTES:>

=over 4

=item 1.

In mixed data mode this croaks with C<"read_message cannot be used in
mixed_data_mode">. Use C<get_line_burst_or_data()> instead.

=item 2.

If a message cannot be completed, this croaks once. The next call carries on
with the other writers' messages. To keep reading, wrap the call in C<eval>:

    while (1) {
        my $msg = eval { $r->read_message } // do { last unless $@; warn $@; next };
        ...
    }

The error reads C<"Lost a message from pid PID tid TID: REASON (got N of M
parts)">. If the number of parts is unknown, it ends with C<"(got N bytes)">
instead. If no header arrived, it names C<"an unknown writer"> in place of the
pid and tid. The reasons are listed under L</"LOST MESSAGES">.

=item 3.

If a part has a size no writer could have sent, the stream is out of step,
and plain mode cannot find the next part. The read throws
C<"Pipe is in an invalid state '...'">. After that, every read throws the same
error, and so do C<eof()> and C<fill_buffer()>.

=item 4.

If reading fails with an error such as C<"Bad file descriptor">, this croaks
with C<"Could not read from the pipe: ...">.

=back

=item $bool = $p->blocking

=item $p->blocking($bool)

Returns the blocking value last set, or 1 if it was never set. When given a
value, it sets the blocking mode first. It works on readers and writers. A
pipe blocks until you turn blocking off.

A non-blocking writer sends what the pipe takes and queues the rest. Later
writes and C<flush()> send what is queued. Destroying the writer blocks until
the queue is sent.

B<NOTES:>

=over 4

=item 1.

On an object with both handles, setting the blocking mode changes both
ends. If the read and write ends differ, the getter returns undef.

=item 2.

Queued output belongs to the process and thread that queued it. A forked
child or a new thread inherits the queue but never sends it. The child drops
the queue on its first write or C<flush()>, or when the object is destroyed.
The original process or thread sends it.

=back

=item $bool = $r->read_blocking

=item $r->read_blocking($bool)

Returns 1 if the reader blocks and 0 if it does not. Blocking is the default.
When given a value, it sets the mode first, treating any true value as 1. Croaks with C<"Not a reader"> if the object is only a
writer.

=item $bool = $w->write_blocking

=item $w->write_blocking($bool)

Returns 1 if the writer blocks and 0 if it does not. Blocking is the default.
When given a value, it sets the mode first, treating any true value as 1. Croaks with C<"Not a writer"> if the object is only a
reader.

=item $bool = $p->pending_output

Returns 1 if output is queued and not yet written, and 0 otherwise. In a
forked child or new thread this counts the inherited queue until the child's
first write or C<flush()> drops it.

=item $w->flush()

=item $w->flush(blocking => 1)

Sends queued output. A non-blocking writer sends what fits and leaves the
rest queued. If nothing is queued, it does nothing.

B<Arguments:>

=over 4

=item * blocking => $bool - Optional: If true, wait until everything is sent. The writer's blocking mode does not change.

=back

=item $bool = $r->eof()

Returns 1 once every writer has closed and the buffers hold nothing left to
read, and 0 otherwise. Data left to read includes bytes not yet processed and
whole messages or bursts that C<read_message()> or C<get_line_burst_or_data()>
can still return.

If anything is buffered, it returns 0 at once. Otherwise it tries to read
more data, and a blocking reader waits until data arrives or every writer
closes. A lost message that has not been reported counts as data, so
C<eof()> returns 0 until it is reported. It throws if the pipe is in an
invalid state.

=item $p->close()

Closes this end of the pipe, or both ends if the object has not been split.
Before closing the write handle, it sends any output queued by non-blocking
writes and blocks until that is sent. It skips that step if the pipe already
hit C<EPIPE> or is in an invalid state.

=item $undef_or_bytes = $p->fits_in_burst($data)

Returns undef if C<$data> does not fit in one burst. Otherwise it returns the
number of bytes the burst would write. In mixed data mode, that number
includes the 8 bytes of framing. On a plain pipe, an empty string returns 0,
so test the result with C<defined()>.

=item $undef_or_true = $w->write_burst($data)

Sends C<$data> in one atomic write and returns 1, even if a non-blocking
writer only queued it. If C<$data> does not fit (see C<fits_in_burst()>), it
sends nothing and returns undef.

Use bursts when several writers send short messages, each small enough for
one atomic write, and the reader is not Atomic::Pipe. Mixed data mode uses
bursts too.

B<NOTES:>

=over 4

=item 1.

On a plain pipe the bytes are sent as they are, with no header. Do not call
C<read_message()> on a plain pipe that carries bursts.

=item 2.

On a plain pipe, writing an empty string sends nothing.

=item 3.

In mixed data mode a burst is sent as a frame. On the reader,
C<get_line_burst_or_data()> returns it with the type C<'burst'>.

=item 4.

A plain burst holds at most C<PIPE_BUF> bytes. A mixed data mode burst holds
at most C<PIPE_BUF - 8> bytes, and never more than 65535.

=item 5.

Bursts carry no UTF-8 flag. The reader gets the stored bytes, which are UTF-8
if the string was stored as UTF-8 and one byte per character otherwise.

=item 6.

Decode bursts on the reading side. If the reader expects UTF-8, call
C<utf8::upgrade()> on the string before C<write_burst()>.

=back

=item $fh = $p->rh

Returns the read handle, or undef if this object is only a writer.

=item $fh = $p->wh

Returns the write handle, or undef if this object is only a reader.

=item $bytes = $p->read_size()

=item $p->read_size($bytes)

Returns how many bytes C<fill_buffer()> tries to read at a time. When given
a value, it sets the size first. The default is 65536, the default pipe size
on Linux, or C<SSIZE_MAX> if that is smaller. Setting 0 or undef restores the
default.

=item $bytes = $p->max_read

=item $p->max_read($bytes)

Limits how much one C<get_line_burst_or_data()> call reads, so a fast writer
cannot keep a non-blocking reader in the call. When given a value, it sets the
limit first. The default is 131072. Setting undef restores the default, and
setting 0 removes the limit.

B<NOTES:>

=over 4

=item 1.

A blocking reader ignores the limit.

=item 2.

A call can go over the limit by up to C<read_size()> bytes.

=back

=item $bool = $p->use_io_select

=item $p->use_io_select($bool)

Returns 1 if C<fill_buffer()> waits for data with L<IO::Select>, and 0 if it
uses a plain C<sysread()>. Either way, a blocking read keeps waiting when a
signal handler returns. When given a value, it sets the value first. It
croaks if asked to turn it on when IO::Select is not installed, or to turn it
off while C<partial_timeout()> is set.

The default is 1 when IO::Select is installed, except on Windows. A
non-blocking reader on Windows checks the pipe with C<PeekNamedPipe()>
instead. A constructor can set it too:
C<< Atomic::Pipe->pair(use_io_select => 0) >>.

=item $seconds = $r->partial_timeout

=item $r->partial_timeout($seconds)

Returns the timeout, or undef when none is set, which is the default. When
given a value, it sets the timeout. When given undef, it turns the timeout
off.

A timeout lets the reader detect an incomplete message earlier than EOF (see
L</"LOST MESSAGES">). The timeout only applies when the writer has had plenty
of time and buffer room to send the rest of the message. The clock for a
message starts once the reader has found the pipe empty, or has read a pipe's
worth of data, since the message's last part. Once the timeout has passed, the
reader still reads what is already in the pipe, and reports the message lost
only when the pipe is empty or another pipe's worth has been read without the
rest of it. Blocking readers stop waiting when the timeout passes.

B<NOTES:>

=over 4

=item 1.

A timeout needs C<use_io_select()>. Setting a timeout croaks if
C<use_io_select()> is off, and C<use_io_select(0)> croaks while a timeout is
set. Timeouts are not available on Windows.

=item 2.

A non-blocking writer leaves parts queued until it next writes or calls
C<flush()>. If that can take longer than the timeout, the reader reports the
message as lost, and its remaining parts as lost when they arrive.

=back

=item $bytes = $p->fill_buffer

Reads once from the pipe into the internal buffer and returns the number of
bytes read, or 0 if it read nothing. Use it to drain the pipe, so writers do
not block, without processing the data yet. Other methods call it as needed,
so most code never calls it.

On a blocking reader it waits for data. It returns 0 only at EOF, or when the
timeout set with C<partial_timeout()> passes for a pending message.

=back

=head3 RESIZING THE PIPE BUFFER

On Linux these get and set the size of the pipe buffer. Where that is not
supported, C<size()>, C<resize()> and C<resize_or_max()> do nothing and
return undef (an empty list in list context). C<max_size()> still returns a
number there.

B<NOTES:>

=over 4

=item 1.

The pipe buffer size is not C<PIPE_BUF>, which cannot change. It limits how
much data can wait in the pipe before writers block, not the size of an
atomic write.

=back

=over 4

=item $bytes = $p->size

Returns the size of the pipe buffer in bytes.

=item $bytes = $p->max_size

Returns the largest size the pipe buffer can be set to. On Linux it reads
C</proc/sys/fs/pipe-max-size>. Where that cannot be read, it returns 1MB.

=item $bytes = $p->resize($bytes)

Asks to set the pipe buffer to C<$bytes>. Returns the new size, which the
kernel may round up, or undef if the kernel refuses. Call C<size()> afterward
to check. Croaks unless C<$bytes> is a whole number from 1 to 2**31-1.

=item $bytes = $p->resize_or_max($bytes)

Like C<resize()>, but uses C<max_size()> instead when C<$bytes> is larger.

=back

=head3 SPLITTING THE PIPE INTO READER AND WRITER

An object from C<new()> holds both ends of the pipe. These methods split it
into a reader and a writer.

=over 4

=item $bool = $p->is_reader

Returns 1 if this object has only the read handle, and undef otherwise.

=item $bool = $p->is_writer

Returns 1 if this object has only the write handle, and undef otherwise.

=item $r = $p->clone_reader

Returns a new reader on a copy of the read handle. The clone keeps mixed data
mode, C<read_size()>, C<max_read()>, C<use_io_select()>,
C<partial_timeout()>, and the blocking setting. The two handles share one
O_NONBLOCK flag, so setting the blocking mode on one object changes the
other's handle too. Each object still keeps its own setting, which decides
whether it waits for data, so set the mode on both.

=item $w = $p->clone_writer

Returns a new writer on a copy of the write handle. The clone keeps mixed data
mode, C<read_size()>, C<max_read()>, C<use_io_select()>, and the blocking
setting. The two handles share one O_NONBLOCK flag, so setting the blocking
mode on one object changes the other's handle too. Each object still keeps its
own setting, which decides whether it waits for room, so set the mode on both.

B<NOTES:>

=over 4

=item 1.

Messages from the clone and the original carry the same process and thread
id, so the reader cannot tell them apart. If one object still has queued
output (see C<pending_output()>) and you write a message with the other in
the same thread, the reader reports the unfinished message as lost. Call
C<flush()> on the first object before writing with the second. This applies
to any two objects that write to one pipe from one thread.

=back

=item $p->reader

Closes the write handle, leaving this object a reader only. It first sends any
output queued by non-blocking writes, blocking until that is sent. Croaks if
this object is already only a writer.

B<NOTES:>

=over 4

=item 1.

If no other object holds the write handle, nothing can write to the pipe
after this.

=back

=item $p->writer

Closes the read handle, leaving this object a writer only. Croaks if this
object is already only a reader.

B<NOTES:>

=over 4

=item 1.

If no other object holds the read handle, nothing can read from the pipe
after this.

=back

=back

=head3 MIXED DATA MODE METHODS

=over 4

=item $p->set_mixed_data_mode

Turns on mixed data mode. On a reader it also turns off blocking. A writer
keeps its blocking mode.

=item ($type, $data) = $r->get_line_burst_or_data()

=item ($type, $data) = $r->get_line_burst_or_data(peek_line => 1)

Returns the next printed line, burst, or message from the pipe. The reader is
non-blocking in mixed data mode, so this returns an empty list when nothing
whole is ready. If you set the reader back to blocking, it waits instead.

A non-blocking reader also returns an empty list, or C<'peek'> if you asked
for it, once it has read C<max_read()> bytes and still has nothing whole. The
data read so far stays buffered, and the next call continues from there. The
pipe may still hold data, so call again or wait with C<select()> instead of
sleeping.

C<$type> is C<'line'>, C<'burst'>, C<'message'>, C<'peek'>, or C<'error'>.
C<$data> is the line, burst, or message. For C<'error'>, it is a hashref
that describes a message that cannot be completed (see L</"LOST MESSAGES">).

A line ends at C<\n>, C<\r\n>, or a lone C<\r>. If the buffer ends with
C<\r>, the reader waits for the next byte, in case it is C<\n>. At EOF, any
unfinished line is returned as a line.

B<Arguments:>

=over 4

=item * peek_line => $bool - Optional: When nothing whole is ready but part of a line is buffered, return C<'peek'> and that partial line. Later calls return the same line plus anything added since, until the line ends or the pipe reaches EOF.

=back

B<NOTES:>

=over 4

=item 1.

Croaks with C<"Not in mixed_data_mode"> on a plain pipe.

=item 2.

C<get_line_burst_or_data()> never dies for a lost message or a frame cut off
at EOF. It returns C<'error'> once for each, and the next call carries on.

=back

=back

=head1 SOURCE

The source code repository for Atomic-Pipe can be found at
L<https://github.com/exodist/Atomic-Pipe>.

=head1 MAINTAINERS

=over 4

=item Chad Granum E<lt>exodist7@gmail.comE<gt>

=back

=head1 AUTHORS

=over 4

=item Chad Granum E<lt>exodist7@gmail.comE<gt>

=back

=head1 COPYRIGHT

Copyright Chad Granum E<lt>exodist7@gmail.comE<gt>.

This program is free software; you can redistribute it and/or
modify it under the same terms as Perl itself.

See L<https://dev.perl.org/licenses/>

=cut
