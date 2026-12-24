# NAME

Atomic::Pipe - Send atomic messages from multiple writers across a POSIX pipe.

# DESCRIPTION

If several processes or threads write to one pipe, their writes can arrive
mixed together, with one message cut into pieces by another. Atomic::Pipe
lets many writers send messages of any size down one pipe, and the reader
gets each message whole.

POSIX makes a write to a pipe atomic when it is no larger than `PIPE_BUF`
bytes. Atomic::Pipe splits each message into parts that fit, sends each part
in one write, and reassembles the parts on the reader. ["WIRE FORMAT"](#wire-format)
shows the bytes it sends. From
[https://man7.org/linux/man-pages/man7/pipe.7.html](https://man7.org/linux/man-pages/man7/pipe.7.html):

    POSIX.1 says that write(2)s of less than PIPE_BUF bytes must be
    atomic: the output data is written to the pipe as a contiguous
    sequence.  Writes of more than PIPE_BUF bytes may be nonatomic: the
    kernel may interleave the data with data written by other processes.
    POSIX.1 requires PIPE_BUF to be at least 512 bytes.  (On Linux,
    PIPE_BUF is 4096 bytes.) [...]

Messages from one process or thread arrive in the order they were sent.
Messages from different writers can arrive in any order.

**NOTES:**

1. Atomic::Pipe relies on POSIX pipe semantics, and some features are missing on
older systems and some platforms.
2. On Windows, Atomic::Pipe needs [Win32::API](https://metacpan.org/pod/Win32%3A%3AAPI) and [Win32API::File](https://metacpan.org/pod/Win32API%3A%3AFile).
3. Atomic::Pipe sends the bytes Perl stores for a string, so wide characters
need no encoding first.
4. If a message's string is stored as UTF-8, the reader returns an equal string,
also stored as UTF-8.
5. Encoding layers such as `:utf8` work for plain prints and line reads, but
not for messages or bursts.
6. Both ends of a pipe must run the same version of Atomic::Pipe. Mixing
versions is not supported and can lose messages.
7. On GNU/Hurd, messages and bursts from several writers to one named FIFO can
arrive mixed together when the FIFO is nearly full. Unnamed pipes keep them
whole. Each time an unnamed pipe fills, a blocking writer waits about 20 ms
before it tries again. A writer that outpaces its reader is therefore slower
on Hurd than on other systems.

# XS ENHANCEMENTS

If you need more speed, install [Atomic::Pipe::XS](https://metacpan.org/pod/Atomic%3A%3APipe%3A%3AXS). When it is installed,
Atomic::Pipe uses it automatically, with the same API and the same bytes on
the pipe. Windows always uses the pure-Perl code. Other platforms use it when
the installed Atomic::Pipe::XS is older than 0.002, or when the
`ATOMIC_PIPE_NO_XS` environment variable is true.
`Atomic::Pipe->BACKEND` returns `'XS'` or `'PP'` to say which one is in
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

# SYNOPSIS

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

# MIXED DATA MODE

In mixed data mode the writer's pipe also serves as STDOUT or STDERR, so
ordinary prints share the pipe with messages and bursts.
`get_line_burst_or_data()` on the reader separates them, returning each
printed line, burst, and message in turn. This works because each burst and
message part is one atomic write, framed as described in ["WIRE FORMAT"](#wire-format).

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

To turn on mixed data mode after construction, call `set_mixed_data_mode()`
on both ends:

    $r->set_mixed_data_mode();
    $w->set_mixed_data_mode();

`set_mixed_data_mode()` makes the reader non-blocking. The writer keeps its
blocking mode and sends every burst and message as a frame.

**NOTES:**

1. A `\x0E` in printed text is read as line text. The reader takes it for a
frame only if a type byte and a frame header with a matching 4-byte check
follow it (see ["WIRE FORMAT"](#wire-format)), and printed binary data is very unlikely to
contain that.

# LOST MESSAGES

If a writer stops partway through a message, only that message is lost. What
the reader sees depends on how it reads:

- If you use `read_message()`, it croaks once for the lost message. Catch it with `eval` to keep reading the other writers.
- If you use `get_line_burst_or_data()`, it returns `('error', \%info)` instead of croaking.

`eof()` stays false until every lost message has been reported.

`%info` holds:

- pid, tid - The writer's process and thread ids, from the part headers. They are undef if no header arrived.
- reason - One of the reasons below.
- parts\_expected - How many parts the message has. It is undef if the first part never arrived.
- parts\_received - How many parts arrived.
- bytes\_received - How many data bytes arrived.
- partial - The data bytes that arrived, as bytes.

The reasons:

- `"the pipe closed before the message finished"` - Every writer closed while the message was incomplete.
- `"the writer started another message before finishing this one"` - The same process and thread sent the first part of a new message.
- `"the first part never arrived"` - Later parts arrived without the first.
- `"a part of the message is missing or repeated"` - A part of the message was skipped or sent twice. Later parts of that message are then reported with `"the first part never arrived"`.
- `"the pipe closed partway through a message part"` - The pipe reached EOF in the middle of a part. Only a broken writer causes this.
- `"the pipe closed partway through a burst"` - The pipe reached EOF after a burst's header arrived but before all of its data, in mixed data mode.
- `"timed out waiting for the rest of the message"` - The timeout set with `partial_timeout()` passed.

If a writer dies while other writers keep the pipe open, the reader notices
when that writer writes again or when the pipe closes. If
`partial_timeout()` is set, the reader also notices once the timeout passes.

# COMPRESSION

Atomic::Pipe does not compress data. The constructors croak if given the zstd
options of versions before 0.034. To shrink large payloads, compress them
yourself and send the result with `write_message()`:

    use Compress::Zstd qw/compress decompress/;

    $w->write_message(compress($data));
    my $data = decompress($r->read_message);

On a local pipe compression does not make a stream faster. It helps only when
writers must not wait for a slow reader, because compressed messages take less
room in the pipe buffer.

# WIRE FORMAT

The format may change between versions, so both ends must run the same
version.

A message is split into parts. Each part goes out in one write(2) of at most
`PIPE_BUF` bytes, so it arrives whole. A part is a 16-byte header and then
the data:

    pack('l2L2', $pid, $tid, $part_id, $size) . $data

- $pid - The writer's process id (signed 32-bit).
- $tid - The writer's thread id, or 0 if threads are not loaded (signed 32-bit).
- $part\_id - Counts down to 0, so a message in 3 parts sends ids 2, 1, and 0. Part 0 is always last, so the reader knows the message is complete.
- $size - The low 29 bits are the length of `$data`. Bit 30 (`0x40000000`) is set on every part of a message whose string was stored as UTF-8, and the reader then returns the message as a UTF-8 string. Bit 29 (`0x20000000`) is set on every part except the first, so the reader can tell when a writer stopped partway through a message.

The fields use the machine's native byte order. A part holds at most
`PIPE_BUF - 16` bytes of data (`PIPE_BUF - 22` in mixed data mode). An empty
message is one part with no data. Parts from different writers can arrive
interleaved. The reader puts them back together by process and thread id.

When you use a plain pipe instead of mixed data mode, a burst is sent as raw
bytes with no header, and it may not be longer than `PIPE_BUF`.

In mixed data mode every burst and message part is a frame. A frame starts
with the shift-out byte (`\x0E`) and a type byte, and a 4-byte check follows
the burst's length or the part's header:

    burst:        "\x0E\x11" . pack('nN', $size, $size ^ 0xA55A3CC3) . $data
    message part: "\x0E\x10" . $header . pack('N', unpack('%32N4', $header) ^ 0xA55A3CC3) . $data

`$size` is the length of `$data`. The check is always big-endian, and the
sum is taken over the header's four 32-bit words read as big-endian. Frames
carry their length and have no end marker, so bursts and messages may hold any
bytes. A burst frame must fit in `PIPE_BUF`, and its data is at most 65535
bytes.

The reader takes bytes for a frame only when the check matches and the length
fits in one atomic write, so printed binary data is very unlikely to be
mistaken for a frame. Bytes outside a frame are line text, and so is a
`\x0E` that does not start a frame.

# ATTRIBUTES AND METHODS

## CLASS METHODS

- $bytes = Atomic::Pipe->PIPE\_BUF

    Returns the most bytes one write to a pipe can send atomically, or 512 if
    POSIX does not report it.

- $name = Atomic::Pipe->BACKEND

    Returns `'XS'` when the [Atomic::Pipe::XS](https://metacpan.org/pod/Atomic%3A%3APipe%3A%3AXS) backend is in use, and `'PP'`
    otherwise.

    ["XS ENHANCEMENTS"](#xs-enhancements) says when the XS backend is used. Set
    `ATOMIC_PIPE_NO_XS` before loading Atomic::Pipe, because the backend is
    chosen at load time.

    **NOTES:**

    1. The XS backend replaces `write_message()`, `write_burst()`, `flush()`,
    `read_message()`, and `get_line_burst_or_data()`.
    2. While XS is in use, overriding private helpers such as `_write_burst()` or
    `_extract_message()` in a subclass has no effect, except on
    `read_message(debug => 1)`.

- $bool = Atomic::Pipe->HAVE\_IO\_SELECT

    Returns 1 if [IO::Select](https://metacpan.org/pod/IO%3A%3ASelect) is installed, and 0 otherwise. When IO::Select
    is installed, `fill_buffer()` uses it by default to wait for the pipe to
    become readable, except on Windows.

- ($r, $w) = Atomic::Pipe->pair
- ($r, $w) = Atomic::Pipe->pair(%params)

    Creates a pipe and returns a reader and a writer for it.

    **Arguments:**

    - max\_read => $bytes - Optional: Sets `max_read()`.
    - mixed\_data\_mode => $bool - Optional: Turns on mixed data mode, see ["MIXED DATA MODE"](#mixed-data-mode).
    - partial\_timeout => $seconds - Optional: Sets `partial_timeout()` on a reader. A writer ignores it.
    - read\_blocking => $bool - Optional: Sets `read_blocking()` on a reader. A writer ignores it.
    - read\_size => $bytes - Optional: Sets `read_size()`.
    - use\_io\_select => $bool - Optional: Sets `use_io_select()`. Croaks if true and IO::Select is not installed.
    - write\_blocking => $bool - Optional: Sets `write_blocking()` on a writer. A reader ignores it.

    Every constructor takes these options and croaks on any other, naming the
    valid ones. To change the blocking mode later, call `blocking()`.

- $p = Atomic::Pipe->new
- $p = Atomic::Pipe->new(%params)

    Returns one object that holds both ends of a new pipe. Most code wants
    `pair()` instead. To split the object into a reader and a writer, see
    ["SPLITTING THE PIPE INTO READER AND WRITER"](#splitting-the-pipe-into-reader-and-writer).

    **NOTES:**

    1. Close every handle you do not need, or the reader never sees EOF.

- $r = Atomic::Pipe->read\_fifo($FIFO\_PATH, %params)
- $w = Atomic::Pipe->write\_fifo($FIFO\_PATH, %params)

    Open the FIFO at `$FIFO_PATH` and return a reader or a writer.

    These are separate constructors because the mode a FIFO reader needs is not
    obvious. `read_fifo()` opens the FIFO with `'+<'`, for reading and
    writing.

    **NOTES:**

    1. A reader from `read_fifo()` never sees EOF, because it holds a write end
    itself.
    2. Blocking reads wait forever once all writers are gone. Send your own "done"
    message, or use a non-blocking reader with your own exit condition.
    3. `write_fifo()` blocks until some process has the FIFO open for reading.

- $p = Atomic::Pipe->from\_fh($fh, %params)
- $p = Atomic::Pipe->from\_fh($mode, $fh, %params)

    Returns a reader or a writer for `$fh`. Croaks if `$fh` is not a pipe.
    Without `$mode`, it works out from `$fh` whether to make a reader or a
    writer, and duplicates the handle.

    Valid modes:

    - '>&'

        Write-only. Duplicates the handle.

    - '>&='

        Write-only. Reuses the same file descriptor instead of duplicating it.

    - '<&'

        Read-only. Duplicates the handle.

    - '<&='

        Read-only. Reuses the same file descriptor instead of duplicating it.

    **NOTES:**

    1. Working out the mode from the handle works on Linux but not on BSD or
    Solaris. Pass `$mode` on other platforms.
    2. Working out the mode also fails if the handle has extra flags set, such as
    `O_NONBLOCK`.

- $p = Atomic::Pipe->from\_fd($mode, $fd, %params)

    Returns a reader or a writer for file descriptor number `$fd`. Croaks if
    `$fd` is not a pipe. `$mode` is required and takes the same values as for
    `from_fh()`.

## OBJECT METHODS

### PRIMARY INTERFACE

- $parts = $w->write\_message($msg)

    Sends `$msg` as one or more atomic parts and returns the number of parts. An
    empty string is sent as one part. It croaks before queueing anything if
    `$msg` is undefined, if this object has no write handle, if the handle was
    closed, or if the pipe is disconnected.

    On a non-blocking writer some parts may still be queued when this returns.
    Call `flush()` to send them, or call `pending_output()` to see whether any
    are left.

    **NOTES:**

    1. If the reader is gone, the write raises `SIGPIPE`, which kills the process
    by default.
    2. If `SIGPIPE` is ignored (`$SIG{PIPE} = 'IGNORE'`), the write croaks
    with `"Disconnected pipe"`. Every later `write_message()` and non-empty
    `write_burst()` on this object croaks the same way.

- $msg = $r->read\_message
- $info = $r->read\_message(debug => 1)

    Returns the next message. A blocking reader waits for one. A non-blocking
    reader returns undef when no whole message is ready. At EOF it returns undef.

    **Arguments:**

    - debug => $bool - Optional: Return a hashref instead: `{message => $msg, parts => [...], pid => $pid, tid => $tid}`. `parts` lists the part ids received, in order, such as `[2, 1, 0]`. `pid` and `tid` are the writer's process and thread ids (`tid` is 0 if threads are not loaded).

    **NOTES:**

    1. In mixed data mode this croaks with `"read_message cannot be used in
    mixed_data_mode"`. Use `get_line_burst_or_data()` instead.
    2. If a message cannot be completed, this croaks once. The next call carries on
    with the other writers' messages. To keep reading, wrap the call in `eval`:

            while (1) {
                my $msg = eval { $r->read_message } // do { last unless $@; warn $@; next };
                ...
            }

        The error reads `"Lost a message from pid PID tid TID: REASON (got N of M
        parts)"`. If the number of parts is unknown, it ends with `"(got N bytes)"`
        instead. If no header arrived, it names `"an unknown writer"` in place of the
        pid and tid. The reasons are listed under ["LOST MESSAGES"](#lost-messages).

    3. If a part has a size no writer could have sent, the stream is out of step,
    and plain mode cannot find the next part. The read throws
    `"Pipe is in an invalid state '...'"`. After that, every read throws the same
    error, and so do `eof()` and `fill_buffer()`.
    4. If reading fails with an error such as `"Bad file descriptor"`, this croaks
    with `"Could not read from the pipe: ..."`.

- $bool = $p->blocking
- $p->blocking($bool)

    Returns the blocking value last set, or 1 if it was never set. When given a
    value, it sets the blocking mode first. It works on readers and writers. A
    pipe blocks until you turn blocking off.

    A non-blocking writer sends what the pipe takes and queues the rest. Later
    writes and `flush()` send what is queued. Destroying the writer blocks until
    the queue is sent.

    **NOTES:**

    1. On an object with both handles, setting the blocking mode changes both
    ends. If the read and write ends differ, the getter returns undef.
    2. Queued output belongs to the process and thread that queued it. A forked
    child or a new thread inherits the queue but never sends it. The child drops
    the queue on its first write or `flush()`, or when the object is destroyed.
    The original process or thread sends it.

- $bool = $r->read\_blocking
- $r->read\_blocking($bool)

    Returns 1 if the reader blocks and 0 if it does not. Blocking is the default.
    When given a value, it sets the mode first, treating any true value as 1. Croaks with `"Not a reader"` if the object is only a
    writer.

- $bool = $w->write\_blocking
- $w->write\_blocking($bool)

    Returns 1 if the writer blocks and 0 if it does not. Blocking is the default.
    When given a value, it sets the mode first, treating any true value as 1. Croaks with `"Not a writer"` if the object is only a
    reader.

- $bool = $p->pending\_output

    Returns 1 if output is queued and not yet written, and 0 otherwise. In a
    forked child or new thread this counts the inherited queue until the child's
    first write or `flush()` drops it.

- $w->flush()
- $w->flush(blocking => 1)

    Sends queued output. A non-blocking writer sends what fits and leaves the
    rest queued. If nothing is queued, it does nothing.

    **Arguments:**

    - blocking => $bool - Optional: If true, wait until everything is sent. The writer's blocking mode does not change.

- $bool = $r->eof()

    Returns 1 once every writer has closed and the buffers hold nothing left to
    read, and 0 otherwise. Data left to read includes bytes not yet processed and
    whole messages or bursts that `read_message()` or `get_line_burst_or_data()`
    can still return.

    If anything is buffered, it returns 0 at once. Otherwise it tries to read
    more data, and a blocking reader waits until data arrives or every writer
    closes. A lost message that has not been reported counts as data, so
    `eof()` returns 0 until it is reported. It throws if the pipe is in an
    invalid state.

- $p->close()

    Closes this end of the pipe, or both ends if the object has not been split.
    Before closing the write handle, it sends any output queued by non-blocking
    writes and blocks until that is sent. It skips that step if the pipe already
    hit `EPIPE` or is in an invalid state.

- $undef\_or\_bytes = $p->fits\_in\_burst($data)

    Returns undef if `$data` does not fit in one burst. Otherwise it returns the
    number of bytes the burst would write. In mixed data mode, that number
    includes the 8 bytes of framing. On a plain pipe, an empty string returns 0,
    so test the result with `defined()`.

- $undef\_or\_true = $w->write\_burst($data)

    Sends `$data` in one atomic write and returns 1, even if a non-blocking
    writer only queued it. If `$data` does not fit (see `fits_in_burst()`), it
    sends nothing and returns undef.

    Use bursts when several writers send short messages, each small enough for
    one atomic write, and the reader is not Atomic::Pipe. Mixed data mode uses
    bursts too.

    **NOTES:**

    1. On a plain pipe the bytes are sent as they are, with no header. Do not call
    `read_message()` on a plain pipe that carries bursts.
    2. On a plain pipe, writing an empty string sends nothing.
    3. In mixed data mode a burst is sent as a frame. On the reader,
    `get_line_burst_or_data()` returns it with the type `'burst'`.
    4. A plain burst holds at most `PIPE_BUF` bytes. A mixed data mode burst holds
    at most `PIPE_BUF - 8` bytes, and never more than 65535.
    5. Bursts carry no UTF-8 flag. The reader gets the stored bytes, which are UTF-8
    if the string was stored as UTF-8 and one byte per character otherwise.
    6. Decode bursts on the reading side. If the reader expects UTF-8, call
    `utf8::upgrade()` on the string before `write_burst()`.

- $fh = $p->rh

    Returns the read handle, or undef if this object is only a writer.

- $fh = $p->wh

    Returns the write handle, or undef if this object is only a reader.

- $bytes = $p->read\_size()
- $p->read\_size($bytes)

    Returns how many bytes `fill_buffer()` tries to read at a time. When given
    a value, it sets the size first. The default is 65536, the default pipe size
    on Linux, or `SSIZE_MAX` if that is smaller. Setting 0 or undef restores the
    default.

- $bytes = $p->max\_read
- $p->max\_read($bytes)

    Limits how much one `get_line_burst_or_data()` call reads, so a fast writer
    cannot keep a non-blocking reader in the call. When given a value, it sets the
    limit first. The default is 131072. Setting undef restores the default, and
    setting 0 removes the limit.

    **NOTES:**

    1. A blocking reader ignores the limit.
    2. A call can go over the limit by up to `read_size()` bytes.

- $bool = $p->use\_io\_select
- $p->use\_io\_select($bool)

    Returns 1 if `fill_buffer()` waits for data with [IO::Select](https://metacpan.org/pod/IO%3A%3ASelect), and 0 if it
    uses a plain `sysread()`. Either way, a blocking read keeps waiting when a
    signal handler returns. When given a value, it sets the value first. It
    croaks if asked to turn it on when IO::Select is not installed, or to turn it
    off while `partial_timeout()` is set.

    The default is 1 when IO::Select is installed, except on Windows. A
    non-blocking reader on Windows checks the pipe with `PeekNamedPipe()`
    instead. A constructor can set it too:
    `Atomic::Pipe->pair(use_io_select => 0)`.

- $seconds = $r->partial\_timeout
- $r->partial\_timeout($seconds)

    Returns the timeout, or undef when none is set, which is the default. When
    given a value, it sets the timeout. When given undef, it turns the timeout
    off.

    A timeout lets the reader detect an incomplete message earlier than EOF (see
    ["LOST MESSAGES"](#lost-messages)). The timeout only applies when the writer has had plenty
    of time and buffer room to send the rest of the message. The clock for a
    message starts once the reader has found the pipe empty, or has read a pipe's
    worth of data, since the message's last part. Once the timeout has passed, the
    reader still reads what is already in the pipe, and reports the message lost
    only when the pipe is empty or another pipe's worth has been read without the
    rest of it. Blocking readers stop waiting when the timeout passes.

    **NOTES:**

    1. A timeout needs `use_io_select()`. Setting a timeout croaks if
    `use_io_select()` is off, and `use_io_select(0)` croaks while a timeout is
    set. Timeouts are not available on Windows.
    2. A non-blocking writer leaves parts queued until it next writes or calls
    `flush()`. If that can take longer than the timeout, the reader reports the
    message as lost, and its remaining parts as lost when they arrive.

- $bytes = $p->fill\_buffer

    Reads once from the pipe into the internal buffer and returns the number of
    bytes read, or 0 if it read nothing. Use it to drain the pipe, so writers do
    not block, without processing the data yet. Other methods call it as needed,
    so most code never calls it.

    On a blocking reader it waits for data. It returns 0 only at EOF, or when the
    timeout set with `partial_timeout()` passes for a pending message.

### RESIZING THE PIPE BUFFER

On Linux these get and set the size of the pipe buffer. Where that is not
supported, `size()`, `resize()` and `resize_or_max()` do nothing and
return undef (an empty list in list context). `max_size()` still returns a
number there.

**NOTES:**

1. The pipe buffer size is not `PIPE_BUF`, which cannot change. It limits how
much data can wait in the pipe before writers block, not the size of an
atomic write.

- $bytes = $p->size

    Returns the size of the pipe buffer in bytes.

- $bytes = $p->max\_size

    Returns the largest size the pipe buffer can be set to. On Linux it reads
    `/proc/sys/fs/pipe-max-size`. Where that cannot be read, it returns 1MB.

- $bytes = $p->resize($bytes)

    Asks to set the pipe buffer to `$bytes`. Returns the new size, which the
    kernel may round up, or undef if the kernel refuses. Call `size()` afterward
    to check. Croaks unless `$bytes` is a whole number from 1 to 2\*\*31-1.

- $bytes = $p->resize\_or\_max($bytes)

    Like `resize()`, but uses `max_size()` instead when `$bytes` is larger.

### SPLITTING THE PIPE INTO READER AND WRITER

An object from `new()` holds both ends of the pipe. These methods split it
into a reader and a writer.

- $bool = $p->is\_reader

    Returns 1 if this object has only the read handle, and undef otherwise.

- $bool = $p->is\_writer

    Returns 1 if this object has only the write handle, and undef otherwise.

- $r = $p->clone\_reader

    Returns a new reader on a copy of the read handle. The clone keeps mixed data
    mode, `read_size()`, `max_read()`, `use_io_select()`,
    `partial_timeout()`, and the blocking setting. The two handles share one
    O\_NONBLOCK flag, so setting the blocking mode on one object changes the
    other's handle too. Each object still keeps its own setting, which decides
    whether it waits for data, so set the mode on both.

- $w = $p->clone\_writer

    Returns a new writer on a copy of the write handle. The clone keeps mixed data
    mode, `read_size()`, `max_read()`, `use_io_select()`, and the blocking
    setting. The two handles share one O\_NONBLOCK flag, so setting the blocking
    mode on one object changes the other's handle too. Each object still keeps its
    own setting, which decides whether it waits for room, so set the mode on both.

    **NOTES:**

    1. Messages from the clone and the original carry the same process and thread
    id, so the reader cannot tell them apart. If one object still has queued
    output (see `pending_output()`) and you write a message with the other in
    the same thread, the reader reports the unfinished message as lost. Call
    `flush()` on the first object before writing with the second. This applies
    to any two objects that write to one pipe from one thread.

- $p->reader

    Closes the write handle, leaving this object a reader only. It first sends any
    output queued by non-blocking writes, blocking until that is sent. Croaks if
    this object is already only a writer.

    **NOTES:**

    1. If no other object holds the write handle, nothing can write to the pipe
    after this.

- $p->writer

    Closes the read handle, leaving this object a writer only. Croaks if this
    object is already only a reader.

    **NOTES:**

    1. If no other object holds the read handle, nothing can read from the pipe
    after this.

### MIXED DATA MODE METHODS

- $p->set\_mixed\_data\_mode

    Turns on mixed data mode. On a reader it also turns off blocking. A writer
    keeps its blocking mode.

- ($type, $data) = $r->get\_line\_burst\_or\_data()
- ($type, $data) = $r->get\_line\_burst\_or\_data(peek\_line => 1)

    Returns the next printed line, burst, or message from the pipe. The reader is
    non-blocking in mixed data mode, so this returns an empty list when nothing
    whole is ready. If you set the reader back to blocking, it waits instead.

    A non-blocking reader also returns an empty list, or `'peek'` if you asked
    for it, once it has read `max_read()` bytes and still has nothing whole. The
    data read so far stays buffered, and the next call continues from there. The
    pipe may still hold data, so call again or wait with `select()` instead of
    sleeping.

    `$type` is `'line'`, `'burst'`, `'message'`, `'peek'`, or `'error'`.
    `$data` is the line, burst, or message. For `'error'`, it is a hashref
    that describes a message that cannot be completed (see ["LOST MESSAGES"](#lost-messages)).

    A line ends at `\n`, `\r\n`, or a lone `\r`. If the buffer ends with
    `\r`, the reader waits for the next byte, in case it is `\n`. At EOF, any
    unfinished line is returned as a line.

    **Arguments:**

    - peek\_line => $bool - Optional: When nothing whole is ready but part of a line is buffered, return `'peek'` and that partial line. Later calls return the same line plus anything added since, until the line ends or the pipe reaches EOF.

    **NOTES:**

    1. Croaks with `"Not in mixed_data_mode"` on a plain pipe.
    2. `get_line_burst_or_data()` never dies for a lost message or a frame cut off
    at EOF. It returns `'error'` once for each, and the next call carries on.

# SOURCE

The source code repository for Atomic-Pipe can be found at
[https://github.com/exodist/Atomic-Pipe](https://github.com/exodist/Atomic-Pipe).

# MAINTAINERS

- Chad Granum <exodist7@gmail.com>

# AUTHORS

- Chad Granum <exodist7@gmail.com>

# COPYRIGHT

Copyright Chad Granum <exodist7@gmail.com>.

This program is free software; you can redistribute it and/or
modify it under the same terms as Perl itself.

See [https://dev.perl.org/licenses/](https://dev.perl.org/licenses/)
