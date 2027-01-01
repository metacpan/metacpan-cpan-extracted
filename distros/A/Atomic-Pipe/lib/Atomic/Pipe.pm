package Atomic::Pipe;
use strict;
use warnings;

our $VERSION = '0.039';

use IO::Handle();
use Fcntl();

use Carp qw/croak confess/;
use Config qw/%Config/;
use List::Util qw/min/;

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
    # A __DIE__ hook of the program must not report what an eval in this file
    # catches while the module loads.
    local $SIG{__DIE__};

    # POSIX says writes of 512 or less are atomic, but some platforms allow for
    # larger ones.
    require POSIX;
    if (POSIX->can('PIPE_BUF') && eval { POSIX::PIPE_BUF() }) {
        *PIPE_BUF = \&POSIX::PIPE_BUF;
    }
    else {
        *PIPE_BUF = sub() { 512 };
    }

    *_get_tid = $Config{useithreads} && !$INC{'Devel/Cover.pm'}
        ? sub() { $INC{'threads.pm'} ? threads->tid() : 0 }
        : sub() { 0 };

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
use constant READ_BLOCKING  => 'read_blocking';
use constant WRITE_BLOCKING => 'write_blocking';
use constant MIXED_DATA_MODE => 'mixed_data_mode';
use constant LINES          => 'lines';
use constant SEARCHED       => 'searched';
use constant INVALID_STATE  => 'invalid_state';
use constant HIT_EPIPE      => 'hit_epipe';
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

# The default pipe size on Linux. Larger reads were slower when measured.
use constant DEFAULT_READ_SIZE => 65_536;

# The same as on Linux.
use constant WIN32_PIPE_SIZE => 65_536;

# Four times 32 KiB, the largest PIPE_BUF of any known platform.
use constant DEFAULT_MAX_READ => 131_072;

my $psize = 16;    # pack('l2L2'): pid, tid, part id, size
my $dsize = PIPE_BUF - $psize;

# Never opened, so a write to it always fails. See _write_burst().
my $NOT_OPEN = \*NOT_OPEN;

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
    return $self->{+READ_SIZE} ||= DEFAULT_READ_SIZE;
}

sub max_read {
    my $self = shift;
    $self->{+MAX_READ} = $_[0] // DEFAULT_MAX_READ if @_;
    return $self->{+MAX_READ};
}

sub fill_buffer {
    my $self = shift;

    $self->throw_invalid() if $self->{+INVALID_STATE};

    my $rh = $self->{+RH} or croak "Not a read handle";

    return 0 if $self->{+EOF};

    # Nothing may delete the buffer, because a signal handler that reads can run
    # in the middle of a statement that uses it.
    $self->{+IN_BUFFER} //= '';

    my $to_read  = $self->{+READ_SIZE} || DEFAULT_READ_SIZE;
    my $blocking = $self->{+READ_BLOCKING} // 1;

    # The sysread below reports a closed handle.
    if (IS_WIN32 && defined(fileno($rh))) {
        $to_read = min($self->_win32_pipe_ready(), $to_read) unless $blocking;
        return 0 unless $to_read;
    }

    # select() does the waiting, because other handles can share the blocking
    # mode of this one. If a signal handler closed the handle, a new file can
    # have its descriptor, so look that up each time.
    while (!IS_WIN32 && defined(my $fd = fileno($rh))) {
        vec(my $fds = '', $fd, 1) = 1;

        my $ready = select($fds, undef, undef, $blocking ? undef : 0);

        # A select error is left for the sysread below to report.
        last if $ready > 0 || ($ready < 0 && !$RETRY_ERRNO{0 + $!});

        # A blocking reader waits again if a signal ended the wait.
        return 0 unless $blocking;
    }

    while (1) {
        # A signal handler can die between two statements or at a logical
        # operator. So one statement without such an operator takes data from
        # the pipe or a buffer and stores it, here and in the methods below.
        my $got = sysread($rh, $self->{+IN_BUFFER}, $to_read, length($self->{+IN_BUFFER}));
        unless(defined $got) {
            return 0 if $NONBLOCK_ERRNO{0 + $!};    # Non-blocking, nothing to read
            next if $RETRY_ERRNO{0 + $!};           # A signal interrupted the read
            croak "Could not read from the pipe: $!";
        }

        $self->{+EOF} = 1 unless $got;
        return $got;
    }
}

sub eof {
    my ($self, %params) = @_;

    $self->throw_invalid() if $self->{+INVALID_STATE};

    # Anything buffered means not EOF, and reading first would make a blocking
    # reader wait for more data while it already has some.
    return 0 if $self->_buffered;
    return 0 if !$params{no_read} && $self->fill_buffer;
    return $self->{+EOF} ? 1 : 0;
}

# True when data, a message being assembled, or an unreported error is
# waiting in the buffers.
sub _buffered {
    my $self = shift;

    return 1 if length($self->{+IN_BUFFER}) || length($self->{+LINES});

    if (my $state = $self->{+STATE}) {
        return 1 if $state->{errors};
        return 1 if $state->{buffers} && %{$state->{buffers}};
    }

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
my %PARAMS = map { $_ => 1 } qw/max_read mixed_data_mode read_blocking read_size write_blocking/;

sub _check_params {
    my ($class, $params) = @_;

    for my $key (sort keys %$params) {
        croak "Unknown option '$key'. Valid options: " . join(', ', sort keys %PARAMS) unless $PARAMS{$key};
    }
}

sub read_fifo {
    my $class = shift;
    my ($fifo, %params) = @_;

    $class->_check_params(\%params);
    croak "File '$fifo' is not a pipe (-p check)" unless -p $fifo;

    open(my $fh, '+<', $fifo) or croak "Could not open fifo ($fifo) for reading: $!";
    binmode($fh);

    return $class->_new_from_params(\%params, RH() => $fh);
}

sub write_fifo {
    my $class = shift;
    my ($fifo, %params) = @_;

    $class->_check_params(\%params);
    croak "File '$fifo' is not a pipe (-p check)" unless -p $fifo;

    # This waits for a reader, and a signal can interrupt it. Without O_CREAT,
    # a FIFO that was removed after the check above is an error, and no regular
    # file takes its place.
    my $fh;
    until (sysopen($fh, $fifo, Fcntl::O_WRONLY())) {
        croak "Could not open fifo ($fifo) for writing: $!" unless $RETRY_ERRNO{0 + $!};
    }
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

    # Check a copy first. With '&=' the new handle takes over $fd, and closes it
    # if this method dies.
    open(my $copy, substr($mode, 0, 2), $fd) or croak "Could not open ($mode) fd$fd: $!";
    croak "Filehandle is not a pipe (-p check)" unless -p $copy;

    open(my $fh, $mode, $fd) or croak "Could not open ($mode) fd$fd: $!";
    binmode($fh);
    return $class->_new_from_params(\%params, $dir => $fh);
}

sub _new_from_params {
    my ($class, $params, @handles) = @_;

    my $mixed = delete $params->{mixed_data_mode};
    my $rb    = delete $params->{+READ_BLOCKING};
    my $wb    = delete $params->{+WRITE_BLOCKING};

    my $self = bless({%$params, @handles}, $class);
    $self->{+MAX_READ} //= DEFAULT_MAX_READ;
    $self->set_mixed_data_mode() if $mixed;

    # Each end takes its own option and ignores the other, so pair() can pass
    # both to both. After mixed mode, which makes a reader non-blocking.
    $self->read_blocking($rb)  if defined($rb) && $self->{+RH};
    $self->write_blocking($wb) if defined($wb) && $self->{+WH};

    return $self;
}

my $create_pipe;
sub _make_pipe {
    my ($rh, $wh);

    if (IS_WIN32) {
        # A pipe from perl's pipe() holds only 512 bytes on Windows, so the
        # writer and the reader would wait for each other all the time.
        $create_pipe //= Win32::API->new("kernel32", 'CreatePipe', 'PPNN', 'N')
            || die "Can't load CreatePipe from kernel32.dll";

        my ($rhandle, $whandle) = (pack('J', 0)) x 2;
        $create_pipe->Call($rhandle, $whandle, 0, WIN32_PIPE_SIZE) or croak "Could not create pipe: $^E";

        # open() with a mode and a descriptor takes over the descriptor.
        my $rfd = Win32API::File::OsFHandleOpenFd(unpack('J', $rhandle), Fcntl::O_RDONLY());
        my $wfd = Win32API::File::OsFHandleOpenFd(unpack('J', $whandle), Fcntl::O_WRONLY());
        open($rh, '<&=', $rfd + 0) && open($wh, '>&=', $wfd + 0) or croak "Could not create pipe: $!";
    }
    else {
        pipe($rh, $wh) or croak "Could not create pipe: $!";
    }

    binmode($wh);
    binmode($rh);

    return ($rh, $wh);
}

sub new {
    my $class = shift;
    my (%params) = @_;

    $class->_check_params(\%params);

    my ($rh, $wh) = _make_pipe();

    return $class->_new_from_params(\%params, RH() => $rh, WH() => $wh);
}

sub pair {
    my $class = shift;
    my (%params) = @_;

    $class->_check_params(\%params);

    my ($rh, $wh) = _make_pipe();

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

    $self->{+RH} // croak "Not a read handle";
    croak "Not in mixed_data_mode, use read_message() instead" unless $self->{+MIXED_DATA_MODE};

    $self->{+LINES} //= '';
    my $read = 0;

    while (1) {
        # An error is queued as soon as its frame is taken, so it is next in
        # the stream. The one exception is unfinished line text before a
        # frame cut off at EOF, which came first.
        return (error => $self->_next_error)
            if $self->{+STATE} && $self->{+STATE}->{errors}
            && !($self->{+EOF} && !length($self->{+IN_BUFFER}) && length($self->{+LINES}));

        # Everything before the next frame is line data.
        if (my $size = length($self->{+IN_BUFFER})) {
            my $at = index($self->{+IN_BUFFER}, FRAME_START);
            $at = $size if $at < 0;
            $self->{+LINES} .= substr($self->{+IN_BUFFER}, 0, $at, '') if $at;
        }

        if (length($self->{+LINES})) {
            # A line ends at \n, \r\n, or a lone \r. index and 4-arg substr
            # keep this linear: split or a regex match would copy the rest of
            # the buffer for every line. An unfinished line can be long, so
            # start where the last search ended. The object holds that position,
            # because a signal handler can read from it during fill_buffer().
            my $from = delete($self->{+SEARCHED}) // 0;
            my $nl   = index($self->{+LINES}, "\n", $from);
            my $cr   = index($nl < 0 ? $self->{+LINES} : substr($self->{+LINES}, 0, $nl), "\r", $from);
            my $end  = ($cr >= 0 && $cr != $nl - 1) ? $cr + 1 : $nl + 1;

            # A lone \r at the very end may be the first half of a \r\n split
            # across reads, so wait for the next byte. Do not wait when a frame
            # already follows it or no more data is coming.
            $end = 0
                if $cr + 1 == $end && $end == length($self->{+LINES})
                && !length($self->{+IN_BUFFER}) && !$self->{+EOF};

            return (line => substr($self->{+LINES}, 0, $end, '')) if $end;

            return (line => substr($self->{+LINES}, 0, length($self->{+LINES}), ''))
                if $self->{+EOF} && !length($self->{+IN_BUFFER});

            $self->{+SEARCHED} = $cr < 0 ? length($self->{+LINES}) : $cr;
        }

        if (length($self->{+IN_BUFFER})) {
            my ($type, $data) = $self->_take_frame;
            return ($type, $data) if defined $data;
            next if $type;
        }

        my %params = @_;    # only here, because most calls return before this

        # An empty list tells a blocking caller the pipe is at EOF, so only a
        # non-blocking read may stop early.
        if (!$params{no_read} && ($read < $self->{+MAX_READ} || $self->{+MAX_READ} <= 0 || ($self->{+READ_BLOCKING} // 1))) {
            my $got = $self->fill_buffer;
            $read += $got;
            next if $got;
        }

        # At EOF, _take_frame and the line code above always make progress.
        next if $self->{+EOF} && (length($self->{+IN_BUFFER}) || length($self->{+LINES}));
        next if $self->{+EOF} && $self->_report_eof;

        return (peek => $self->{+LINES}) if $params{peek_line} && length($self->{+LINES});
        return;
    }
}

# Take the frame at the front of the input buffer, which starts with
# FRAME_START. Returns (burst => $data) or (message => $data) for a burst or
# a finished message, 1 for other progress, and 0 when the rest of the frame
# has not arrived. At EOF it never returns 0: a frame cut short is reported
# as an error. A FRAME_START that starts no frame, or whose header fails
# _frame_ok(), is line data.
sub _take_frame {
    my $self = shift;

    my $have = length($self->{+IN_BUFFER});
    my $type = $have > 1 ? substr($self->{+IN_BUFFER}, 1, 1) : '';
    my $head = $type eq FRAME_BURST ? BURST_HEAD : $type eq FRAME_MESSAGE ? MESSAGE_HEAD : 0;

    if ($head) {
        # A real frame is one atomic write, so a header cut short at EOF was
        # printed text.
        return 0 if $have < $head && !$self->{+EOF};
        $type = 'not a frame' unless $have >= $head && _frame_ok($self->{+IN_BUFFER}, $type);
    }

    if ($type eq FRAME_BURST) {
        my $size = BURST_HEAD + unpack('x2 n', $self->{+IN_BUFFER});
        return (burst => substr(substr($self->{+IN_BUFFER}, 0, $size, ''), BURST_HEAD)) if $have >= $size;
        return 0 unless $self->{+EOF};
        my $bytes = substr($self->{+IN_BUFFER}, 0, $have, '');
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
        return (message => $message);
    }

    # Not a frame, or the type byte has not arrived yet.
    return 0 unless length($type) || $self->{+EOF};
    $self->{+LINES} .= substr($self->{+IN_BUFFER}, 0, 1, '');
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

    if (IS_WIN32) { $self->_win32_set_pipe_state($val) }
    else          { $wh->blocking($val) // croak "Could not read the blocking mode: $!" }

    return $val;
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
    my $fh = $self->{+WH} // $self->{+RH} // croak "The pipe is closed";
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
    my $fh = $self->{+WH} // $self->{+RH} // croak "The pipe is closed";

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
    my $wh = $self->{+WH} or croak "Not a writer";
    open(my $fh, '>&:raw', $wh) or croak "Could not clone filehandle: $!";
    return $self->_clone(WH() => $fh);
}

sub clone_reader {
    my $self = shift;
    my $rh = $self->{+RH} or croak "Not a reader";
    open(my $fh, '<&:raw', $rh) or croak "Could not clone filehandle: $!";
    return $self->_clone(RH() => $fh);
}

# A new object on the cloned handle, with this object's settings. The handles
# share their blocking flag, so the clone copies the blocking setting rather
# than changing it.
sub _clone {
    my $self = shift;
    my @keys = (READ_SIZE(), MAX_READ(), MIXED_DATA_MODE(), READ_BLOCKING(), WRITE_BLOCKING());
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

# Send queued output now. It cannot be sent once the write handle is closed.
sub _flush_before_close {
    my $self = shift;
    return if $self->{+HIT_EPIPE} || $self->{+INVALID_STATE};
    $self->flush(blocking => 1) if $self->pending_output;
}

sub close {
    my $self   = shift;
    my %params = @_;

    # Empty the array itself, because a write may still use it if a signal
    # handler calls this.
    @{$self->{+OUT_BUFFER}} = () if $params{discard} && $self->{+OUT_BUFFER};

    # Close both handles even if the final flush croaks, then rethrow. A signal
    # handler may already have closed them.
    my $err;
    if ($self->{+WH}) {
        local $@;    # keep the caller's error
        eval { $self->_flush_before_close; 1 } or $err = $@;
    }
    close($_) for grep { $_ } delete @$self{+WH, +RH};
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
    $self->_flush_before_close if $self->{+WH};
}

sub pending_output {
    my $self = shift;
    my $buffer = $self->{+OUT_BUFFER} or return 0;
    return @$buffer && !$self->{+HIT_EPIPE} ? 1 : 0;    # a disconnected pipe sends nothing
}

sub flush {
    my $self = shift;
    my %params = @_;
    my $blocking = $params{blocking} // $self->{+WRITE_BLOCKING} // 1;

    my $buffer = $self->{+OUT_BUFFER} // return;

    # A signal handler that writes to this pipe while a flush is blocked would
    # otherwise send the head entry a second time and drop the next one. Its
    # parts stay queued, and this loop sends them in order. If the handler
    # forked, _out_queue() drops the frames of the parent in the child.
    my $tid = _get_tid();
    $self->_out_queue($tid) if $self->{_flushing};
    return if $self->{_flushing};

    # The process that queued the output, or 0 if that was another process or
    # thread.
    my $pid = $$;
    $pid = 0 if ($self->{+OUT_OWNER} // "$pid:$tid") ne "$pid:$tid";

    # Look at the queue again once the flag is gone, because a handler may have
    # queued more after the inner loop ended.
    while (@$buffer) {
        local $self->{_flushing} = 1;

        while (@$buffer) {
            # A frame that went out has already left the queue, see _write_burst().
            my $wrote = $self->_write_burst($buffer, $pid);
            next if $wrote;

            # _write_burst() sends nothing that another process or thread
            # queued, for example the parent of a child that a signal handler
            # forked. This drops it.
            $self->_out_queue($tid);

            next if defined $wrote;    # a signal interrupted the write
            return unless $blocking;

            # The pipe is full, and this writer is set to block but its handle
            # is non-blocking (always the case on Hurd, where every part goes
            # out with a non-blocking send()), so wait for the reader to make
            # room instead of spinning.
            require Time::HiRes;
            Time::HiRes::sleep(0.001);
        }
    }

    return;
}

# Write the frame at the head of $queue, which process $pid queued, and remove it
# from $queue once it is sent. Returns the bytes written, 0 when a signal
# interrupted the write, or undef when nothing was written: the pipe is full and
# the handle does not block, or this process is not $pid.
sub _write_burst {
    my $self = shift;
    my ($queue, $pid) = @_;
    my $data = $queue->[0];
    my $size = length($data);
    my $wh   = $self->{+WH} || $NOT_OPEN;    # a signal handler may have closed the pipe

    croak "Disconnected pipe" if $self->{+HIT_EPIPE};

    # Remove the frame in the same statement as the write that sent it, with no
    # logical operator in between. Perl runs a deferred signal handler only between
    # statements and at logical operators, so a handler that dies cannot leave
    # a sent frame queued for flush() to send again. A frame that was only
    # partly sent is removed too, since sending it again would only add bytes
    # the reader cannot use. A failed write returns undef, which compares as 0
    # here.
    #
    # The same statement records a disconnected pipe, because a SIGPIPE handler
    # can die. DESTROY would otherwise send the frame again and raise SIGPIPE
    # once more.
    #
    # Only $pid may send the frame. The same statement checks that, because a
    # handler can fork. In the child it writes to $NOT_OPEN, which fails.
    no warnings qw/uninitialized unopened closed/;
    my $wrote;
    if (IS_HURD) {
        # A named FIFO is not a socket, so it gets a plain write.
        splice(@$queue, 0, ($wrote = send(($wh, $NOT_OPEN)[$$ != $pid], $data, MSG_DONTWAIT)) > 0), $self->{+HIT_EPIPE} |= (!defined($wrote)) & ($! == EPIPE);
        splice(@$queue, 0, ($wrote = syswrite(($wh, $NOT_OPEN)[$$ != $pid], $data, $size)) > 0), $self->{+HIT_EPIPE} |= (!defined($wrote)) & ($! == EPIPE) if !defined($wrote) && $! == ENOTSOCK;
    }
    else {
        splice(@$queue, 0, ($wrote = syswrite(($wh, $NOT_OPEN)[$$ != $pid], $data, $size)) > 0), $self->{+HIT_EPIPE} |= (!defined($wrote)) & ($! == EPIPE);
    }

    return $wrote if $wrote == $size;

    my $error;
    if (defined $wrote) {
        # If nothing was written, the pipe has no room yet. If only part of the
        # frame was written, the reader is misaligned for good.
        return undef unless $wrote;
        $error = "partial write: $wrote of $size bytes";
    }
    else {
        return undef if $NONBLOCK_ERRNO{0 + $!} || (IS_WIN32 && $! == 28);    # Non-blocking, pipe full
        return 0 if $RETRY_ERRNO{0 + $!};
        return undef if $$ != $pid;
        return 0 unless @$queue;    # a signal handler has called close(discard => 1)
        $error = "syswrite failed: $!" unless $! == EPIPE || (IS_WIN32 && $! == 22);
        croak "Cannot call write on a pipe reader or a closed pipe" if $error && !$self->{+WH};
    }

    # No later write or flush() may send anything.
    $self->{+HIT_EPIPE} = 1;
    delete $self->{+OUT_BUFFER};
    $self->throw_invalid($error) if defined $error;
    croak "Disconnected pipe";
}

# Croak before anything is queued, so a write that cannot happen leaves no
# output behind.
sub _check_writable {
    my $self = shift;
    my $wh = $self->{+WH} or croak "Cannot call write on a pipe reader or a closed pipe";
    croak "Cannot call write on a closed pipe" unless defined fileno($wh);
    return unless $self->{+HIT_EPIPE};
    $self->throw_invalid() if $self->{+INVALID_STATE};
    croak "Disconnected pipe";
}

# The output queue, for the caller to add to. Queued output belongs to the
# process and thread that queued it: a forked child or a cloned thread drops
# what it inherited, because the original still holds those frames and sends
# them itself.
sub _out_queue {
    my ($self, $tid) = @_;

    # A signal handler can fork at any point here, and the child can queue output
    # of its own in that handler. So do not keep the process id in a variable.
    if (($self->{+OUT_OWNER} //= "$$:$tid") ne "$$:$tid") {
        # A child that a signal handler forked can return into the write of its
        # parent, which still uses this array. So empty it and take a new one.
        @{$self->{+OUT_BUFFER}} = ();
        $self->{+OUT_BUFFER} = [];
        delete $self->{_flushing};
        $self->{+OUT_OWNER} = "$$:$tid";
    }

    return $self->{+OUT_BUFFER} //= [];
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
        my $pid = $$;
        my $id  = $parts - 1;
        for (my $part = 0; $part < $parts; $part++) {
            my $bytes = substr($data, $part * $chunk, $chunk);
            my $cont  = $part ? SIZE_CONT_FLAG : 0;
            my $header = pack("l2L2", $pid, $tid, $id--, length($bytes) | $flag | $cont);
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

    my $have = length($self->{+IN_BUFFER}) or return;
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

    return ($pid, $tid, $id, $flags, substr(substr($self->{+IN_BUFFER}, 0, $total, ''), $skip));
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
    elsif ($state->{orphans}) {
        # A signal handler that died just after a mark was set left it behind.
        # This message has its first part, so the mark does not apply to it.
        delete $state->{orphans}->{$tag};
    }

    # Append in place. Rebuilding the string per part is quadratic in message
    # size. For the single statement, see fill_buffer().
    push(@{$state->{parts}->{$tag}} => $id), $state->{buffers}->{$tag} .= $data;
    return unless $id == 0;

    if ($state->{orphans} && $state->{orphans}->{$tag}) {
        $self->_lose_partial($tag, 'the first part never arrived');
        return;
    }

    return (delete($state->{buffers}->{$tag}), $flags, delete($state->{parts}->{$tag}));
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

    my $state = $self->{+STATE};
    my ($parts, $data, $orphan) = (
        delete $state->{parts}->{$tag},
        delete $state->{buffers}->{$tag},
        delete $state->{orphans}->{$tag},
    );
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

# At EOF the rest of the buffer is a message part that was cut short. $lead
# is the number of frame bytes before its header, and $skip the number before
# its payload.
sub _truncated {
    my ($self, $lead, $skip) = @_;

    my $bytes  = substr($self->{+IN_BUFFER}, 0, length($self->{+IN_BUFFER}), '');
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

    return @$errors > 1 ? shift(@$errors) : delete($state->{errors})->[0];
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
    croak "read_message cannot be used in mixed_data_mode, use get_line_burst_or_data() instead" if $self->{+MIXED_DATA_MODE};

    while (1) {
        croak $self->_error_string($self->_next_error) if $self->{+STATE} && $self->{+STATE}->{errors};

        # Take a part only once all of it is buffered. Until then its header
        # stays in the buffer, so nothing is held in state between calls.
        # When the part is incomplete, one read usually brings the rest.
        my @part = $self->_take_part(0, $psize);
        unless (@part) {
            next if $self->fill_buffer;

            # Nothing more came: EOF, or a non-blocking read found nothing. At
            # EOF, leftover bytes are a part that was cut short, and messages
            # still being assembled will never finish. Report them rather than
            # look like a clean EOF.
            return unless $self->{+EOF};
            $self->_truncated(0, $psize) if length($self->{+IN_BUFFER});
            next if $self->_report_eof;
            return;
        }

        my ($pid, $tid, $id) = @part;
        my ($message, $flags, $parts) = $self->_assemble(@part);

        next unless defined $message;

        $self->_mark_utf8($message) if $flags & SIZE_UTF8_FLAG;
        return $message unless $params{debug};
        return {message => $message, parts => $parts // [$id], pid => $pid, tid => $tid};
    }
}

# Use the optional XS backend when it is installed. This runs after every
# sub above is compiled, so the pure-Perl versions stay reachable as
# _pp_<name>. The XS code calls them for the rare cases.
my $BACKEND = 'PP';
unless ($ENV{ATOMIC_PIPE_NO_XS}) {
    local ($@, $SIG{__DIE__});
    if (eval { require Atomic::Pipe::XS; 1 } && ($Atomic::Pipe::XS::ABI_VERSION // 0) == 3) {
        no strict 'refs';
        no warnings 'redefine';
        for my $name (qw/write_message write_burst fill_buffer read_message get_line_burst_or_data/) {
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

Normally if you write to a pipe from multiple processes/threads, the messages
will come mixed together unpredictably. Some messages may be interrupted by
parts of messages from other writers. This module takes advantage of some POSIX
specifications to allow multiple writers to send arbitrary data down a pipe in
atomic chunks to avoid the issue.

B<NOTE:> This only works for POSIX compliant pipes on POSIX compliant systems,
and on Windows with L<Win32::API> and L<Win32API::File>. Also some features may
not be available on older systems, or some platforms.

Also: L<https://man7.org/linux/man-pages/man7/pipe.7.html>

    POSIX.1 says that write(2)s of less than PIPE_BUF bytes must be
    atomic: the output data is written to the pipe as a contiguous
    sequence.  Writes of more than PIPE_BUF bytes may be nonatomic: the
    kernel may interleave the data with data written by other processes.
    POSIX.1 requires PIPE_BUF to be at least 512 bytes.  (On Linux,
    PIPE_BUF is 4096 bytes.) [...]

Under the hood this module will split your message into small sections of
slightly smaller than the PIPE_BUF limit. Each section is sent as 1 atomic
chunk with a 16 byte header consisting of four 32-bit fields: the process id it
came from, the thread id it came from, a chunk ID (in descending order, so if
there are 3 chunks the first will have id 2, the second 1, and the final chunk
is always 0 allowing a flush as it knows it is done) and the length of the data
section to follow. L</"WIRE FORMAT"> has the details. It calls the chunks
parts, and so do the error messages.

B<NOTE:> Bursts and printed lines are byte strings. If you have a
wide-character (unicode) string, encode it (e.g. with L<Encode/encode>) before
passing it to C<write_burst()>; decode on the read side. You do not need to
encode what you pass to C<write_message()>, the reader returns an equal string.

On the receiving end this module will read chunks and re-assemble them based on
the header data. So the reader will always get complete messages. Note that
message order is not guaranteed when messages are sent from multiple processes
or threads. Though all messages from any given thread/process should be in
order.

B<NOTES:>

=over 4

=item 1.

After a fork, call C<close()> on the unused end in each process. The reader
reaches EOF only once every copy of the write handle is closed, including the
copy in the reading process. A writer finds out that the reader is gone only
once every copy of the read handle is closed.

=item 2.

Use only one reader for each pipe. If two objects or two processes read from
the same pipe, each of them gets only part of the data, and messages can be
lost or damaged.

=item 3.

To encode everything that you print in L</"MIXED DATA MODE">, put a layer such
as C<:utf8> on the handle that you print to. Do not put a layer on the handles
returned by C<rh()> and C<wh()>. From perl 5.30 on, reads and writes on such a
handle can die.

=item 4.

Both ends of a pipe must run the same version of Atomic::Pipe. Mixing
versions is not supported and can lose messages.

=item 5.

On GNU/Hurd, messages and bursts from several writers to one named FIFO can
arrive mixed together when the FIFO is nearly full. Unnamed pipes keep them
whole. Each time an unnamed pipe fills, a blocking writer waits about 20 ms
before it tries again. A writer that outpaces its reader is therefore slower
on Hurd than on other systems.

=back

=head1 SYNOPSIS

=for highlighter language=perl

    use Atomic::Pipe;

    my ($r, $w) = Atomic::Pipe->pair;

    # Chunks will be set to the number of atomic chunks the message was split
    # into. It is fine to ignore the value returned, it will always be an
    # integer 1 or larger.
    my $chunks = $w->write_message("Hello");

    # $msg now contains "Hello";
    my $msg = $r->read_message;

    # Note, you can set the reader to be non-blocking:
    $r->blocking(0);

    # Writer too (but buffers unwritten items until your next write_burst(),
    # write_message(), or flush(), or will do a writing block when the pipe
    # instance is destroyed.
    $w->blocking(0);

    # $msg2 will be undef as no messages were sent, and blocking is turned off.
    my $msg2 = $r->read_message;

Several writers, and a loop that ends when all of them are done:

    use Atomic::Pipe;

    my ($r, $w) = Atomic::Pipe->pair;

    # Start three writers.
    for my $n (1 .. 3) {
        my $pid = fork // die "Could not fork: $!";
        next if $pid;

        $r->close;
        $w->write_message("Hello from writer $n");
        exit 0;
    }

    # Close this copy of the writer, or the loop below never ends.
    $w->close;

    # Each read waits for a message. Once every writer has closed the pipe,
    # it returns undef.
    while (defined(my $msg = $r->read_message)) {
        print "$msg\n";
    }

Fork example from tests:

    use Test2::V0;
    use Test2::Require::RealFork;
    use Test2::IPC;
    use Atomic::Pipe;

    my ($r, $w) = Atomic::Pipe->pair;

    # For simplicity
    $SIG{CHLD} = 'IGNORE';

    # Forks and runs your coderef, then exits.
    sub worker(&) { ... }

    worker { is($w->write_message("aa" x $w->PIPE_BUF), 3, "$$ Wrote 3 chunks") };
    worker { is($w->write_message("bb" x $w->PIPE_BUF), 3, "$$ Wrote 3 chunks") };
    worker { is($w->write_message("cc" x $w->PIPE_BUF), 3, "$$ Wrote 3 chunks") };

    my @messages = ();
    push @messages => $r->read_message for 1 .. 3;

    is(
        [sort @messages],
        [sort(('aa' x $w->PIPE_BUF), ('bb' x $w->PIPE_BUF), ('cc' x $w->PIPE_BUF))],
        "Got all 3 long messages, not mangled or mixed, order not guaranteed"
    );

    # Wait until all workers are done
    1 while wait != -1;

    done_testing;

To read what a process prints as well as its messages, see
L</"MIXED DATA MODE">. To wait for several pipes at once, see C<rh()>.

=head1 XS ENHANCEMENTS

If you need more speed, install L<Atomic::Pipe::XS>. Atomic::Pipe then uses it
automatically, with the same API and the same bytes on the pipe.
C<< Atomic::Pipe->BACKEND >> returns C<'XS'> if it is in use, and C<'PP'> if
not.

In these cases Atomic::Pipe uses its pure-Perl code instead, without a
warning:

=over 4

=item * The C<ATOMIC_PIPE_NO_XS> environment variable was true when Atomic::Pipe was loaded.

=item * Atomic::Pipe::XS fails to load, or its version does not fit this version of Atomic::Pipe. To fix that, install the latest version of both.

=back

=for highlighter language=text

These numbers come from one writer process and one reader on Linux, perl
5.44, with a 64 KB pipe. Each number is the median of three runs.

    Operation             Pure Perl         XS                Speedup
    message, 100 bytes    438,000/s         3,140,000/s       7.2x
    message, 16 KB        117,000/s         402,000/s         3.4x
    message, 1.6 MB       1,370/s           4,490/s           3.3x
    mixed, 100 B message  412,000/s         3,270,000/s       8.0x
    mixed, 100 B burst    469,000/s         4,130,000/s       8.8x
    mixed, 80 B line      1,970,000/s       5,370,000/s       2.7x

=head1 MIXED DATA MODE

Mixed data mode is a special use-case for Atomic::Pipe. In this mode the
assumption is that the writer end of the pipe uses the pipe as STDOUT or
STDERR, and as such a lot of random non-atomic prints can happen on the writer
end of the pipe. The special case is when you want to send atomic-chunks of
data inline with the random prints, and in the end extract the data from the
noise. The atomic nature of messages and bursts makes this possible.

Please note that mixed data mode makes use of 3 ASCII control characters:

=over 4

=item SHIFT OUT (^N or \x0E)

Used to start a burst

=item DEVICE CONTROL 1 (^Q or \x11)

If this directly follows a SHIFT-OUT it marks a burst that is not part of a
data-message.

=item DATA LINK ESCAPE (^P or \x10)

If this directly follows a SHIFT-OUT it marks the burst as being part of a
data-message.

=back

If the random prints include SHIFT OUT followed by what looks like a valid
header (see L</"WIRE FORMAT">) then they will confuse the read-side parser and
some data can be lost. In practice this is unlikely to cause issues, even when
printing a binary file or random noise.

Bursts and data-messages may contain any data/characters/bytes as they include
a length.

=for highlighter language=perl

    my $data = "some message data";

    # Create a pair in mixed-data mode
    my ($r, $w) = Atomic::Pipe->pair(mixed_data_mode => 1);

    # Open STDOUT to the write handle
    open(STDOUT, '>&', $w->wh) or die "Could not clone write handle: $!";

    # For sanity
    STDOUT->autoflush(1);

    print "A line!\n";

    print "Start a line ..."; # Note no "\n"

    # Any number of newlines is fine the message will send/receive as a whole.
    $w->write_burst("This is a burst message\n\n\n");

    # Data will be broken into atomic chunks and sent
    $w->write_message($data);

    print "... Finish the line we started earlier\n";

    my ($type, $got) = $r->get_line_burst_or_data;
    # Type: 'line'
    # Data: "A line!\n"

    ($type, $got) = $r->get_line_burst_or_data;
    # Type: 'burst'
    # Data: "This is a burst message\n\n\n"

    ($type, $got) = $r->get_line_burst_or_data;
    # Type: 'message'
    # Data: $data

    ($type, $got) = $r->get_line_burst_or_data;
    # Type: 'line'
    # Data: "Start a line ...... Finish the line we started earlier\n"

    # mixed-data mode is non-blocking by default
    ($type, $got) = $r->get_line_burst_or_data;
    # Type: undef
    # Data: undef

You can also turn on mixed-data mode after construction, but you must do so on both ends:

    $r->set_mixed_data_mode();
    $w->set_mixed_data_mode();

Doing so will make the reader non-blocking, and will make all bursts/messages
include the necessary control characters.

To read everything that another process prints, and its messages, use a reader
that blocks:

    use Atomic::Pipe;

    my ($r, $w) = Atomic::Pipe->pair(
        mixed_data_mode => 1,
        read_blocking   => 1,
    );

    my $pid = fork // die "Could not fork: $!";
    if (!$pid) {
        $r->close;

        # Everything that this process prints now goes to the pipe.
        open(STDOUT, '>&', $w->wh) or die "Could not redirect STDOUT: $!";

        # Send each print at once, so it stays in order with the messages.
        STDOUT->autoflush(1);

        print "A line\n";
        $w->write_message("A message");
        system('echo', 'A line from another program');
        exit 0;
    }

    # Close this copy of the writer, or the loop below never ends.
    $w->close;

    while (my ($type, $got) = $r->get_line_burst_or_data) {
        print "Printed: $got"   if $type eq 'line';
        print "Message: $got\n" if $type eq 'message';
        warn "Lost a message: $got->{reason}\n" if $type eq 'error';
    }

B<NOTE:> Only messages and bursts are protected from mixing. If several
processes print to the pipe, turn on autoflush and print each line with a
single C<print>. Lines that are longer than C<PIPE_BUF> bytes can still mix.

=head1 LOST MESSAGES

If a writer stops partway through a message, only that message is lost. What
the reader sees depends on how it reads:

=over 4

=item * If you use C<read_message()>, it croaks once for the lost message. Catch that error to keep reading the other writers (see the loop under C<read_message()>).

=item * If you use C<get_line_burst_or_data()>, it returns C<('error', \%info)> instead of croaking.

=back

C<eof()> stays false until every lost message has been reported.

C<%info> holds:

=over 4

=item * pid, tid - The writer's process and thread ids. They are undef for a burst.

=item * reason - One of the reasons below.

=item * parts_expected - How many parts the message has. It is undef for a burst, or if the first part of the message did not arrive whole.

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

=back

While other writers keep the pipe open, the reader does not notice a lost
message at once. It reports the message when the pipe closes, or when the same
process and thread sends another message.

=head1 SIGNAL HANDLERS

When a signal handler returns, the interrupted read or write goes on.

=over 4

=item * A handler can write through the same object as the main program, and every message arrives whole. Do not write through a second object for the same pipe, such as a clone, because messages can be lost. A message that a handler writes while C<close()> runs can be lost if the writer is non-blocking.

=item * Do not read through one object in both a handler and the main program, because messages can be lost or damaged. Set a flag in the handler instead, and read in the main program.

=item * Do not use C<die> in a handler to stop a read, for example with C<alarm()>, because messages can be lost. Make the reader non-blocking instead, and wait with C<can_read()> from L<IO::Select> (see C<rh()>). C<can_read()> returns when a signal arrives, and you can give it a timeout.

=item * Do not use C<die> in a handler to stop a write. The message can be lost, or a later write or C<flush()> can still send it, and you cannot tell which. If you then write it again, the reader can get it twice. Make the writer non-blocking instead (see C<blocking()>), so that a write does not wait.

=back

=head1 ATTRIBUTES AND METHODS

=head2 CLASS METHODS

=over 4

=item $bytes = Atomic::Pipe->PIPE_BUF

Get the maximum number of bytes for an atomic write to a pipe. This is 512 if
POSIX does not report it.

=item $name = Atomic::Pipe->BACKEND

Returns C<'XS'> if L<Atomic::Pipe::XS> is in use, and C<'PP'> if not.
L</"XS ENHANCEMENTS"> lists the cases where the pure-Perl code is used.

=item ($r, $w) = Atomic::Pipe->pair

=item ($r, $w) = Atomic::Pipe->pair(%params)

Create a pipe, returns a list consisting of a reader and a writer.

All constructors accept the same optional C<%params>, and croak if given any
other option:

=over 4

=item * max_read => $bytes - Optional: Limits how much one C<get_line_burst_or_data()> call reads on a non-blocking reader, see C<max_read()>. The default is 131072.

=item * mixed_data_mode => $bool - Optional: When true, printed lines can share the pipe with messages and bursts, see L</"MIXED DATA MODE">. The default is off.

=item * read_blocking => $bool - Optional: When true, reading waits for data. When false, reading returns at once. The default is 1, or 0 in mixed data mode.

=item * read_size => $bytes - Optional: Sets how many bytes the reader tries to read at a time. The default is 65536 on most systems.

=item * write_blocking => $bool - Optional: When true, writing waits until the pipe has room. When false, writing queues what does not fit. The default is 1.

=back

A writer ignores C<read_blocking>, and a reader ignores C<write_blocking>. To
change an option later, call the method with the same name. To turn on mixed
data mode later, call C<set_mixed_data_mode()>.

=item $p = Atomic::Pipe->new

=item $p = Atomic::Pipe->new(%params)

If you really must have a C<new()> method it is here for you to abuse. The
returned pipe has both handles, it is your job to then turn it into 2 clones
one with the reader and one with the writer. It is also your job to make sure
you do not have too many handles floating around preventing an EOF. See
L</"SPLITTING THE PIPE INTO READER AND WRITER">.

B<NOTES:>

=over 4

=item 1.

Until you split the object, reading from it never reaches EOF, because the
object holds a write handle itself.

=item 2.

Split the object before you write more than the pipe holds. While the object is
the only reader, nothing makes room in the pipe. The program then waits
forever, in the write, in C<close()>, or when it ends.

=back

=item $r = Atomic::Pipe->read_fifo($FIFO_PATH, %params)

=item $w = Atomic::Pipe->write_fifo($FIFO_PATH, %params)

These 2 constructors let you connect to a FIFO by filesystem path.

The interface difference (read_fifo and write_fifo vs specifying a mode) is
because the modes to use for fifo's are not obvious (C<< '+<' >> for reading).

B<NOTE:> THERE IS NO EOF for the read-end in the process that opened the fifo
with C<read_fifo()>, because it holds a write handle itself. You need to figure
out when the last message is received on your own somehow. If you use blocking
reads in a loop with no loop exit condition then the loop will never end even
after all writers are gone.

Both croak if C<$FIFO_PATH> is not a FIFO. To create a FIFO, call C<mkfifo()>
from L<POSIX>. C<write_fifo()> blocks until some process has the FIFO open for
reading. To limit the wait, use C<alarm()> with a handler that dies.

=item $p = Atomic::Pipe->from_fh($fh, %params)

=item $p = Atomic::Pipe->from_fh($mode, $fh, %params)

Create an instance around an existing filehandle (A clone of the handle will be
made and kept internally). Closing the instance does not close C<$fh>, so close
both when you are done.

This will fail if the handle is not a pipe.

If no mode is provided this constructor will determine the mode (reader or
writer) for you from the given handle. B<Note:> This works on linux, but not
BSD or Solaris, on most platforms you must provide a mode.

Valid modes:

=over 4

=item '>&'

Write-only.

=item '>&='

Write-only and reuse fileno.

=item '<&'

Read-only.

=item '<&='

Read-only and reuse fileno.

=back

=item $p = Atomic::Pipe->from_fd($mode, $fd, %params)

C<$fd> must be a file descriptor number.

This will fail if the fd is not a pipe.

You must specify one of these modes (as a string):

=over 4

=item '>&'

Write-only.

=item '>&='

Write-only and reuse fileno.

=item '<&'

Read-only.

=item '<&='

Read-only and reuse fileno.

=back

=back

=head2 OBJECT METHODS

=head3 PRIMARY INTERFACE

=over 4

=item $chunks = $p->write_message($msg)

Send a message in atomic chunks. Returns the number of chunks, which is always
1 or more.

C<$msg> is a string of any length. An empty string is a valid message. To send
a data structure, serialize it first, for example with L<JSON::PP>.

A non-blocking writer can return before everything is sent. Later writes and
C<flush()> send the rest, and C<pending_output()> tells you whether anything
is left.

Croaks if C<$msg> is undefined, if this object has no open write handle, or if
the reader is gone (see the notes).

B<NOTES:>

=over 4

=item 1.

If the reader is gone, sending raises C<SIGPIPE>, which kills the process by
default. Sending includes C<flush()>, C<close()>, and destroying a writer that
still has queued output.

=item 2.

To get an error instead, set C<< $SIG{PIPE} = 'IGNORE' >>. The call then croaks
with C<"Disconnected pipe">, and so does every later C<write_message()> and
C<write_burst()> on this object. When a writer is destroyed, you get a warning
instead of an error.

=back

=item $msg = $p->read_message

=item $info = $p->read_message(debug => 1)

Get the next message. This will block until a message is received unless you
set C<< $p->blocking(0) >>. If blocking is turned off, and no message is ready,
this will return undef. This will also return undef when the pipe is closed
(EOF). Call C<eof()> to find out which of the two it is.

A message can be an empty string or C<"0">, so test the result with
C<defined()>. In list context you get an empty list instead of undef.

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
with the other writers' messages. To keep reading, catch that error. Rethrow
any other error, because every later call can throw it again. For a blocking
reader, the loop looks like this:

    while (1) {
        my $msg = eval { $r->read_message };

        if (my $error = $@) {
            die $error unless $error =~ m/^Lost a message/;
            warn $error;
            next;
        }

        # Every writer has closed the pipe.
        last unless defined $msg;

        ...
    }

The error reads C<"Lost a message from pid PID tid TID: REASON (got N of M
parts)">. If the number of parts is unknown, it ends with C<"(got N bytes)">
instead. If the writer is unknown, it starts with C<"Lost a message from an
unknown writer">. The reasons are listed under L</"LOST MESSAGES">.

=item 3.

Send only messages through a plain pipe. After a print or a burst, the reader
cannot tell where the next message starts. Reads then usually throw
C<"Pipe is in an invalid state '...'">. Once that happens, every later read
throws the same error, and so do C<eof()> and C<fill_buffer()>. To print to
the pipe as well, use L</"MIXED DATA MODE">.

=item 4.

If reading fails with an error such as C<"Bad file descriptor">, this croaks
with C<"Could not read from the pipe: ...">.

=back

=item $p->blocking($bool)

=item $bool = $p->blocking

Get/Set blocking status. This works on read and write handles. On non-blocking
writers this will write as many chunks/bursts as it can, then buffer any
remaining until your next write_message(), write_burst(), or flush(), at which
point it will write as much as it can again. If the instance is garbage
collected with chunks/bursts in the buffer it will block until all can be
written.

The default is to block, except for a reader in mixed data mode. If a signal
handler returns, the wait goes on (see L</"SIGNAL HANDLERS">).

B<NOTES:>

=over 4

=item 1.

On an object with both handles, setting the blocking mode changes both ends.
To change one end, call C<read_blocking()> or C<write_blocking()>. If the two
ends differ, C<blocking()> returns undef.

=item 2.

Queued output belongs to the process and thread that queued it. A forked
child or a new thread inherits the queue but never sends it. The child drops
the queue on its first write or C<flush()>, or when the object is destroyed.
The original process or thread sends it.

=back

=item $bool = $r->read_blocking

=item $r->read_blocking($bool)

Returns 1 if reading waits for data, and 0 if it does not. When given a value,
it sets the mode first. The default is 1, or 0 in mixed data mode. Croaks with
C<"Not a reader"> if the object is only a writer.

=item $bool = $w->write_blocking

=item $w->write_blocking($bool)

Returns 1 if writing waits until the pipe has room, and 0 if it queues what
does not fit. When given a value, it sets the mode first. The default is 1.
Croaks with C<"Not a writer"> if the object is only a reader.

=item $bool = $p->pending_output

True if the pipe is a non-blocking writer and there is pending output waiting
for a flush (and for the pipe to have room for the new data).

=item $w->flush()

=item $w->flush(blocking => 1)

Write any buffered items. This is only useful on writers that are in
non-blocking mode, it is a no-op everywhere else. It writes what fits, and
leaves the rest in the buffer.

B<Arguments:>

=over 4

=item * blocking => $bool - Optional: If true, wait until everything is sent. The writer's blocking mode does not change.

=back

=item $bool = $r->eof()

=item $bool = $r->eof(no_read => 1)

True if all writers are closed, and the buffers do not contain any usable data.

Usable data means raw data that has yet to be processed, complete messages, or
complete data bursts. Any of these can still be retrieved using
C<read_message()>, or C<get_line_burst_or_data()>.

On a blocking reader, C<eof()> waits until data arrives or every writer closes
the pipe. If the reader already has data that you have not read, C<eof()>
returns 0 at once.

C<eof()> also returns 0 until every lost message has been reported (see
L</"LOST MESSAGES">). It throws if the pipe is in an invalid state (see
C<read_message()>).

With C<< no_read => 1 >>, C<eof()> does not read from the pipe. It returns 1
only if an earlier read has found that every writer closed.

=item $p->close()

=item $p->close(discard => 1)

Close this end of the pipe (or both ends if this is not yet split into
reader/writer pairs).

If the writer has output buffered by non-blocking writes, it is flushed
(blocking) before the write handle is closed so the data is not lost. The
flush is skipped if the pipe already hit C<EPIPE> or is in an invalid state.

If the reader is gone, the flush fails (see C<write_message()>). The handles are
closed even if C<close()> croaks.

If a signal handler dies during a write, the unsent parts of that message stay
queued. Use C<discard> if you do not want to wait until the reader makes room
for them. A signal handler can also call C<< close(discard => 1) >> to end a
write or a C<close()> that waits. The write then returns as if it had sent the
whole message.

B<Arguments:>

=over 4

=item * discard => $bool - Optional: When true, drops queued output instead of sending it. If the reader already has some parts of a dropped message, it reports that message as lost (see L</"LOST MESSAGES">). The default is off.

=back

=item $undef_or_bytes = $p->fits_in_burst($data)

This will return C<undef> if the data DOES NOT fit in a burst. This will return
the size of the data in bytes if it will fit in a burst. In mixed data mode the
size includes 8 bytes of framing. The size of an empty string is 0 on a plain
pipe, so test the result with C<defined()>.

=item $undef_or_true = $p->write_burst($data)

Attempt to write C<$data> in a single atomic burst. If the data is too big to
write atomically this method will not write any data and will return C<undef>.
If the data does fit in an atomic write then a true value will be returned.

B<Note:> YOU MUST NOT USE C<read_message()> when writing bursts. Outside of
mixed data mode this method sends the data as-is with no data-header or
modification. There, this method should be used when the other side is reading
the pipe directly without an Atomic::Pipe on the receiving end. In mixed data
mode, C<get_line_burst_or_data()> returns the burst.

The primary use case of this is if you have multiple writers sending short
plain-text messages that will not exceed the atomic pipe buffer limit (minimum
of 512 bytes on systems that support atomic pipes according to POSIX).

The limit is C<PIPE_BUF> bytes. In mixed data mode it is C<PIPE_BUF - 8> bytes,
and never more than 65535.

Croaks if C<$data> is undefined, if this object has no open write handle, or
if the reader is gone (see C<write_message()>).

=item $fh = $p->rh

=item $fh = $p->wh

Get the read or write handles. You get undef if this object does not have that
handle.

Use the read handle to wait for data with C<select()>, on one pipe or on
several:

    use IO::Select;

    $r->blocking(0);
    my $select = IO::Select->new($r->rh);

    until ($r->eof) {
        # One read can take several messages out of the pipe, and select()
        # reports only data that is still in it. Read until nothing is left,
        # then wait.
        while (defined(my $msg = $r->read_message)) {
            ...
        }

        $select->can_read;
    }

On Windows C<select()> works only on sockets, so it cannot wait for a pipe.

=item $read_size = $p->read_size()

=item $p->read_size($read_size)

Get/set the read size. This is how much data to ATTEMPT to read each time
C<fill_buffer()> is called. The default is 65,536 which is the default pipe
size on linux, though the value is hardcoded currently. Setting 0 or undef
restores the default.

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

=item $bytes = $p->fill_buffer

Read a chunk of data from the pipe and store it in the internal buffer. Bytes
read are returned. This is only useful if you want to pull data out of the pipe
(maybe to unblock the writer?) but do not want to process any of the data yet.

This is automatically called as needed by other methods, usually you do not
need to use it directly.

On a blocking reader it waits for data, and returns 0 only at EOF.

=back

=head3 RESIZING THE PIPE BUFFER

On some newer linux systems it is possible to get/set the pipe size. On
supported systems these allow you to do that, on other systems they are no-ops,
and any that return a value will return undef, except for C<max_size()>. This
needs perl 5.22 or later.

B<Note:> This has nothing to do with the similarly named C<PIPE_BUF> which
cannot be changed. This simply affects how much data can sit in a pipe before
the writers block, it does not affect the max size of atomic writes.

To let writers send as much as possible before they have to wait for the
reader:

    $w->resize($w->max_size);

=over 4

=item $bytes = $p->size

Current size of the pipe buffer.

=item $bytes = $p->max_size

Maximum size the pipe buffer can be resized to. On Linux this is read from
C</proc/sys/fs/pipe-max-size>; on systems where it cannot be determined this
falls back to a conservative 1MB.

=item $bytes = $p->resize($bytes)

Attempt to set the pipe size in bytes. It may not work, so check
C<< $p->size >>.

Returns the new size, which the kernel may round up, or undef if it did not
work. Croaks unless C<$bytes> is a whole number from 1 to 2**31-1.

=item $bytes = $p->resize_or_max($bytes)

Attempt to set the pipe to the specified size, but if the size is larger than
the maximum fall back to the maximum size instead.

=back

=head3 SPLITTING THE PIPE INTO READER AND WRITER

If you used C<< Atomic::Pipe->new() >> you need to now split the one object
into readers and writers. These help you do that.

For example, call C<writer()> in one process and C<reader()> in the other, so
that each keeps only one end:

    my $p = Atomic::Pipe->new;

    my $pid = fork // die "Could not fork: $!";
    if (!$pid) {
        $p->writer;
        $p->write_message("Hello from the child");
        exit 0;
    }

    $p->reader;
    my $msg = $p->read_message;

=over 4

=item $bool = $p->is_reader

This returns true if this instance is ONLY a reader.

=item $bool = $p->is_writer

This returns true if this instance is ONLY a writer.

=item $r = $p->clone_reader

This copies the object into a reader-only copy.

=item $w = $p->clone_writer

This copies the object into a writer-only copy.

Both die if the object does not have that handle.

B<NOTES:>

=over 4

=item 1.

Read with only one of the two readers. If you read with both, messages can be
lost or damaged. A clone does not get data that the original has already taken
out of the pipe.

=item 2.

Set the same blocking mode on the original and the clone, because their handles
share one mode. Otherwise a writer that you set not to block can still block.

=item 3.

Messages from the clone and the original carry the same process and thread
id, so the reader cannot tell them apart. If one object still has queued
output (see C<pending_output()>) and you write a message with the other in
the same thread, the reader reports the unfinished message as lost. Call
C<< flush(blocking => 1) >> on the first object before writing with the
second. This applies to any two objects that write to one pipe from one
thread.

=back

=item $p->reader

This turns the object into a reader-only. Note that if you have no
writer-copies then effectively makes it impossible to write to the pipe as you
cannot get a writer anymore.

Any output buffered by non-blocking writes is flushed (blocking) before the
write handle is closed.

=item $p->writer

This turns the object into a writer-only. Note that if you have no
reader-copies then effectively makes it impossible to read from the pipe as you
cannot get a reader anymore.

=back

=head3 MIXED DATA MODE METHODS

=over 4

=item $p->set_mixed_data_mode

Enable mixed-data mode. Also makes read-side non-blocking. Call it on both ends
of the pipe.

=item ($type, $data) = $r->get_line_burst_or_data()

=item ($type, $data) = $r->get_line_burst_or_data(peek_line => 1)

=item ($type, $data) = $r->get_line_burst_or_data(no_read => 1)

Get a line, a burst, or a message from the pipe. Non-blocking by default, will
return an empty list if no complete line/burst/message is ready. If you set the
reader to block, you get an empty list only at EOF.

$type will be one of: C<undef>, C<'line'>, C<'burst'>, C<'message'>, C<'peek'>, or C<'error'>.

$data will either be C<undef>, or a complete line, burst, message, or a buffered line that has no newline termination.
For C<'error'> it is a hashref that describes a lost message (see L</"LOST MESSAGES">).

The C<peek_line> option, when true, will cause this to return C<'peek'> and a
buffered line not terminated by a newline, if such a line has been read and is
pending in the buffer. Calling this multiple times will return the same peek
line (and anything added to the buffer since the last read) until the buffer
reads a newline or hits EOF. A blocking reader waits for the whole line instead.

The C<no_read> option, when true, will cause this to return only what is already
buffered. The call does not read from the pipe, and a blocking reader does not
wait. An event loop can then do all reads with C<fill_buffer()>, which returns
how much it read:

    my $bytes = $r->fill_buffer;
    while (my ($type, $data) = $r->get_line_burst_or_data(no_read => 1)) {
        ...
    }
    my $done = $r->eof(no_read => 1);

Do this after each C<fill_buffer()>, even after one that returned 0, because at
EOF there can still be an unfinished line or a lost message.

B<NOTES:>

=over 4

=item 1.

A line ends at C<\n>, C<\r\n>, or a lone C<\r>. If the buffer ends with
C<\r>, the reader waits for the next byte, in case it is C<\n>. At EOF, any
unfinished line is returned as a line.

=item 2.

A non-blocking reader also returns an empty list, or C<'peek'>, once it has read
C<max_read()> bytes and still has nothing complete. The data read so far stays
buffered. The pipe may still hold data, so call again or wait with C<select()>
instead of sleeping.

=item 3.

Croaks with C<"Not in mixed_data_mode"> on a plain pipe.

=back

=back

=head1 COMPRESSION

Atomic::Pipe does not compress data. To shrink large payloads, compress them
yourself and send the result with C<write_message()>:

=for highlighter language=perl

    use Compress::Zstd qw/compress decompress/;

    # In the writer
    $w->write_message(compress($data));

    # In the reader
    my $copy = decompress($r->read_message);

On a local pipe compression does not make a stream faster. It helps only when
writers must not wait for a slow reader, because compressed messages take less
room in the pipe buffer.

=head1 WIRE FORMAT

The format can change in any release.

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
