# NAME

Atomic::Pipe - Send atomic messages from multiple writers across a POSIX pipe.

# DESCRIPTION

Normally if you write to a pipe from multiple processes/threads, the messages
will come mixed together unpredictably. Some messages may be interrupted by
parts of messages from other writers. This module takes advantage of some POSIX
specifications to allow multiple writers to send arbitrary data down a pipe in
atomic chunks to avoid the issue.

**NOTE:** This only works for POSIX compliant pipes on POSIX compliant systems,
and on Windows with [Win32::API](https://metacpan.org/pod/Win32%3A%3AAPI) and [Win32API::File](https://metacpan.org/pod/Win32API%3A%3AFile). Also some features may
not be available on older systems, or some platforms.

Also: [https://man7.org/linux/man-pages/man7/pipe.7.html](https://man7.org/linux/man-pages/man7/pipe.7.html)

    POSIX.1 says that write(2)s of less than PIPE_BUF bytes must be
    atomic: the output data is written to the pipe as a contiguous
    sequence.  Writes of more than PIPE_BUF bytes may be nonatomic: the
    kernel may interleave the data with data written by other processes.
    POSIX.1 requires PIPE_BUF to be at least 512 bytes.  (On Linux,
    PIPE_BUF is 4096 bytes.) [...]

Under the hood this module will split your message into small sections of
slightly smaller than the PIPE\_BUF limit. Each section is sent as 1 atomic
chunk with a 16 byte header consisting of four 32-bit fields: the process id it
came from, the thread id it came from, a chunk ID (in descending order, so if
there are 3 chunks the first will have id 2, the second 1, and the final chunk
is always 0 allowing a flush as it knows it is done) and the length of the data
section to follow. ["WIRE FORMAT"](#wire-format) has the details. It calls the chunks
parts, and so do the error messages.

**NOTE:** Bursts and printed lines are byte strings. If you have a
wide-character (unicode) string, encode it (e.g. with ["encode" in Encode](https://metacpan.org/pod/Encode#encode)) before
passing it to `write_burst()`; decode on the read side. You do not need to
encode what you pass to `write_message()`, the reader returns an equal string.

On the receiving end this module will read chunks and re-assemble them based on
the header data. So the reader will always get complete messages. Note that
message order is not guaranteed when messages are sent from multiple processes
or threads. Though all messages from any given thread/process should be in
order.

**NOTES:**

1. After a fork, call `close()` on the unused end in each process. The reader
reaches EOF only once every copy of the write handle is closed, including the
copy in the reading process. A writer finds out that the reader is gone only
once every copy of the read handle is closed.
2. Use only one reader for each pipe. If two objects or two processes read from
the same pipe, each of them gets only part of the data, and messages can be
lost or damaged.
3. To encode everything that you print in ["MIXED DATA MODE"](#mixed-data-mode), put a layer such
as `:utf8` on the handle that you print to. Do not put a layer on the handles
returned by `rh()` and `wh()`. From perl 5.30 on, reads and writes on such a
handle can die.
4. Both ends of a pipe must run the same version of Atomic::Pipe. Mixing
versions is not supported and can lose messages.
5. On GNU/Hurd, messages and bursts from several writers to one named FIFO can
arrive mixed together when the FIFO is nearly full. Unnamed pipes keep them
whole. Each time an unnamed pipe fills, a blocking writer waits about 20 ms
before it tries again. A writer that outpaces its reader is therefore slower
on Hurd than on other systems.

# SYNOPSIS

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
["MIXED DATA MODE"](#mixed-data-mode). To wait for several pipes at once, see `rh()`.

# XS ENHANCEMENTS

If you need more speed, install [Atomic::Pipe::XS](https://metacpan.org/pod/Atomic%3A%3APipe%3A%3AXS). Atomic::Pipe then uses it
automatically, with the same API and the same bytes on the pipe.
`Atomic::Pipe->BACKEND` returns `'XS'` if it is in use, and `'PP'` if
not.

In these cases Atomic::Pipe uses its pure-Perl code instead, without a
warning:

- The `ATOMIC_PIPE_NO_XS` environment variable was true when Atomic::Pipe was loaded.
- Atomic::Pipe::XS fails to load, or its version does not fit this version of Atomic::Pipe. To fix that, install the latest version of both.

These numbers come from one writer process and one reader on Linux, perl
5.44, with a 64 KB pipe. Each number is the median of three runs.

    Operation             Pure Perl         XS                Speedup
    message, 100 bytes    438,000/s         3,140,000/s       7.2x
    message, 16 KB        117,000/s         402,000/s         3.4x
    message, 1.6 MB       1,370/s           4,490/s           3.3x
    mixed, 100 B message  412,000/s         3,270,000/s       8.0x
    mixed, 100 B burst    469,000/s         4,130,000/s       8.8x
    mixed, 80 B line      1,970,000/s       5,370,000/s       2.7x

# MIXED DATA MODE

Mixed data mode is a special use-case for Atomic::Pipe. In this mode the
assumption is that the writer end of the pipe uses the pipe as STDOUT or
STDERR, and as such a lot of random non-atomic prints can happen on the writer
end of the pipe. The special case is when you want to send atomic-chunks of
data inline with the random prints, and in the end extract the data from the
noise. The atomic nature of messages and bursts makes this possible.

Please note that mixed data mode makes use of 3 ASCII control characters:

- SHIFT OUT (^N or \\x0E)

    Used to start a burst

- DEVICE CONTROL 1 (^Q or \\x11)

    If this directly follows a SHIFT-OUT it marks a burst that is not part of a
    data-message.

- DATA LINK ESCAPE (^P or \\x10)

    If this directly follows a SHIFT-OUT it marks the burst as being part of a
    data-message.

If the random prints include SHIFT OUT followed by what looks like a valid
header (see ["WIRE FORMAT"](#wire-format)) then they will confuse the read-side parser and
some data can be lost. In practice this is unlikely to cause issues, even when
printing a binary file or random noise.

Bursts and data-messages may contain any data/characters/bytes as they include
a length.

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

**NOTE:** Only messages and bursts are protected from mixing. If several
processes print to the pipe, turn on autoflush and print each line with a
single `print`. Lines that are longer than `PIPE_BUF` bytes can still mix.

# LOST MESSAGES

If a writer stops partway through a message, only that message is lost. What
the reader sees depends on how it reads:

- If you use `read_message()`, it croaks once for the lost message. Catch that error to keep reading the other writers (see the loop under `read_message()`).
- If you use `get_line_burst_or_data()`, it returns `('error', \%info)` instead of croaking.

`eof()` stays false until every lost message has been reported.

`%info` holds:

- pid, tid - The writer's process and thread ids. They are undef for a burst.
- reason - One of the reasons below.
- parts\_expected - How many parts the message has. It is undef for a burst, or if the first part of the message did not arrive whole.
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

While other writers keep the pipe open, the reader does not notice a lost
message at once. It reports the message when the pipe closes, or when the same
process and thread sends another message.

# SIGNAL HANDLERS

When a signal handler returns, the interrupted read or write goes on.

- A handler can write through the same object as the main program, and every message arrives whole. Do not write through a second object for the same pipe, such as a clone, because messages can be lost. A message that a handler writes while `close()` runs can be lost if the writer is non-blocking.
- Do not read through one object in both a handler and the main program, because messages can be lost or damaged. Set a flag in the handler instead, and read in the main program.
- Do not use `die` in a handler to stop a read, for example with `alarm()`, because messages can be lost. Make the reader non-blocking instead, and wait with `can_read()` from [IO::Select](https://metacpan.org/pod/IO%3A%3ASelect) (see `rh()`). `can_read()` returns when a signal arrives, and you can give it a timeout.
- Do not use `die` in a handler to stop a write. The message can be lost, or a later write or `flush()` can still send it, and you cannot tell which. If you then write it again, the reader can get it twice. Make the writer non-blocking instead (see `blocking()`), so that a write does not wait.

# ATTRIBUTES AND METHODS

## CLASS METHODS

- $bytes = Atomic::Pipe->PIPE\_BUF

    Get the maximum number of bytes for an atomic write to a pipe. This is 512 if
    POSIX does not report it.

- $name = Atomic::Pipe->BACKEND

    Returns `'XS'` if [Atomic::Pipe::XS](https://metacpan.org/pod/Atomic%3A%3APipe%3A%3AXS) is in use, and `'PP'` if not.
    ["XS ENHANCEMENTS"](#xs-enhancements) lists the cases where the pure-Perl code is used.

- ($r, $w) = Atomic::Pipe->pair
- ($r, $w) = Atomic::Pipe->pair(%params)

    Create a pipe, returns a list consisting of a reader and a writer.

    All constructors accept the same optional `%params`, and croak if given any
    other option:

    - max\_read => $bytes - Optional: Limits how much one `get_line_burst_or_data()` call reads on a non-blocking reader, see `max_read()`. The default is 131072.
    - mixed\_data\_mode => $bool - Optional: When true, printed lines can share the pipe with messages and bursts, see ["MIXED DATA MODE"](#mixed-data-mode). The default is off.
    - read\_blocking => $bool - Optional: When true, reading waits for data. When false, reading returns at once. The default is 1, or 0 in mixed data mode.
    - read\_size => $bytes - Optional: Sets how many bytes the reader tries to read at a time. The default is 65536 on most systems.
    - write\_blocking => $bool - Optional: When true, writing waits until the pipe has room. When false, writing queues what does not fit. The default is 1.

    A writer ignores `read_blocking`, and a reader ignores `write_blocking`. To
    change an option later, call the method with the same name. To turn on mixed
    data mode later, call `set_mixed_data_mode()`.

- $p = Atomic::Pipe->new
- $p = Atomic::Pipe->new(%params)

    If you really must have a `new()` method it is here for you to abuse. The
    returned pipe has both handles, it is your job to then turn it into 2 clones
    one with the reader and one with the writer. It is also your job to make sure
    you do not have too many handles floating around preventing an EOF. See
    ["SPLITTING THE PIPE INTO READER AND WRITER"](#splitting-the-pipe-into-reader-and-writer).

    **NOTES:**

    1. Until you split the object, reading from it never reaches EOF, because the
    object holds a write handle itself.
    2. Split the object before you write more than the pipe holds. While the object is
    the only reader, nothing makes room in the pipe. The program then waits
    forever, in the write, in `close()`, or when it ends.

- $r = Atomic::Pipe->read\_fifo($FIFO\_PATH, %params)
- $w = Atomic::Pipe->write\_fifo($FIFO\_PATH, %params)

    These 2 constructors let you connect to a FIFO by filesystem path.

    The interface difference (read\_fifo and write\_fifo vs specifying a mode) is
    because the modes to use for fifo's are not obvious (`'+<'` for reading).

    **NOTE:** THERE IS NO EOF for the read-end in the process that opened the fifo
    with `read_fifo()`, because it holds a write handle itself. You need to figure
    out when the last message is received on your own somehow. If you use blocking
    reads in a loop with no loop exit condition then the loop will never end even
    after all writers are gone.

    Both croak if `$FIFO_PATH` is not a FIFO. To create a FIFO, call `mkfifo()`
    from [POSIX](https://metacpan.org/pod/POSIX). `write_fifo()` blocks until some process has the FIFO open for
    reading. To limit the wait, use `alarm()` with a handler that dies.

- $p = Atomic::Pipe->from\_fh($fh, %params)
- $p = Atomic::Pipe->from\_fh($mode, $fh, %params)

    Create an instance around an existing filehandle (A clone of the handle will be
    made and kept internally). Closing the instance does not close `$fh`, so close
    both when you are done.

    This will fail if the handle is not a pipe.

    If no mode is provided this constructor will determine the mode (reader or
    writer) for you from the given handle. **Note:** This works on linux, but not
    BSD or Solaris, on most platforms you must provide a mode.

    Valid modes:

    - '>&'

        Write-only.

    - '>&='

        Write-only and reuse fileno.

    - '<&'

        Read-only.

    - '<&='

        Read-only and reuse fileno.

- $p = Atomic::Pipe->from\_fd($mode, $fd, %params)

    `$fd` must be a file descriptor number.

    This will fail if the fd is not a pipe.

    You must specify one of these modes (as a string):

    - '>&'

        Write-only.

    - '>&='

        Write-only and reuse fileno.

    - '<&'

        Read-only.

    - '<&='

        Read-only and reuse fileno.

## OBJECT METHODS

### PRIMARY INTERFACE

- $chunks = $p->write\_message($msg)

    Send a message in atomic chunks. Returns the number of chunks, which is always
    1 or more.

    `$msg` is a string of any length. An empty string is a valid message. To send
    a data structure, serialize it first, for example with [JSON::PP](https://metacpan.org/pod/JSON%3A%3APP).

    A non-blocking writer can return before everything is sent. Later writes and
    `flush()` send the rest, and `pending_output()` tells you whether anything
    is left.

    Croaks if `$msg` is undefined, if this object has no open write handle, or if
    the reader is gone (see the notes).

    **NOTES:**

    1. If the reader is gone, sending raises `SIGPIPE`, which kills the process by
    default. Sending includes `flush()`, `close()`, and destroying a writer that
    still has queued output.
    2. To get an error instead, set `$SIG{PIPE} = 'IGNORE'`. The call then croaks
    with `"Disconnected pipe"`, and so does every later `write_message()` and
    `write_burst()` on this object. When a writer is destroyed, you get a warning
    instead of an error.

- $msg = $p->read\_message
- $info = $p->read\_message(debug => 1)

    Get the next message. This will block until a message is received unless you
    set `$p->blocking(0)`. If blocking is turned off, and no message is ready,
    this will return undef. This will also return undef when the pipe is closed
    (EOF). Call `eof()` to find out which of the two it is.

    A message can be an empty string or `"0"`, so test the result with
    `defined()`. In list context you get an empty list instead of undef.

    **Arguments:**

    - debug => $bool - Optional: Return a hashref instead: `{message => $msg, parts => [...], pid => $pid, tid => $tid}`. `parts` lists the part ids received, in order, such as `[2, 1, 0]`. `pid` and `tid` are the writer's process and thread ids (`tid` is 0 if threads are not loaded).

    **NOTES:**

    1. In mixed data mode this croaks with `"read_message cannot be used in
    mixed_data_mode"`. Use `get_line_burst_or_data()` instead.
    2. If a message cannot be completed, this croaks once. The next call carries on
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

        The error reads `"Lost a message from pid PID tid TID: REASON (got N of M
        parts)"`. If the number of parts is unknown, it ends with `"(got N bytes)"`
        instead. If the writer is unknown, it starts with `"Lost a message from an
        unknown writer"`. The reasons are listed under ["LOST MESSAGES"](#lost-messages).

    3. Send only messages through a plain pipe. After a print or a burst, the reader
    cannot tell where the next message starts. Reads then usually throw
    `"Pipe is in an invalid state '...'"`. Once that happens, every later read
    throws the same error, and so do `eof()` and `fill_buffer()`. To print to
    the pipe as well, use ["MIXED DATA MODE"](#mixed-data-mode).
    4. If reading fails with an error such as `"Bad file descriptor"`, this croaks
    with `"Could not read from the pipe: ..."`.

- $p->blocking($bool)
- $bool = $p->blocking

    Get/Set blocking status. This works on read and write handles. On non-blocking
    writers this will write as many chunks/bursts as it can, then buffer any
    remaining until your next write\_message(), write\_burst(), or flush(), at which
    point it will write as much as it can again. If the instance is garbage
    collected with chunks/bursts in the buffer it will block until all can be
    written.

    The default is to block, except for a reader in mixed data mode. If a signal
    handler returns, the wait goes on (see ["SIGNAL HANDLERS"](#signal-handlers)).

    **NOTES:**

    1. On an object with both handles, setting the blocking mode changes both ends.
    To change one end, call `read_blocking()` or `write_blocking()`. If the two
    ends differ, `blocking()` returns undef.
    2. Queued output belongs to the process and thread that queued it. A forked
    child or a new thread inherits the queue but never sends it. The child drops
    the queue on its first write or `flush()`, or when the object is destroyed.
    The original process or thread sends it.

- $bool = $r->read\_blocking
- $r->read\_blocking($bool)

    Returns 1 if reading waits for data, and 0 if it does not. When given a value,
    it sets the mode first. The default is 1, or 0 in mixed data mode. Croaks with
    `"Not a reader"` if the object is only a writer.

- $bool = $w->write\_blocking
- $w->write\_blocking($bool)

    Returns 1 if writing waits until the pipe has room, and 0 if it queues what
    does not fit. When given a value, it sets the mode first. The default is 1.
    Croaks with `"Not a writer"` if the object is only a reader.

- $bool = $p->pending\_output

    True if the pipe is a non-blocking writer and there is pending output waiting
    for a flush (and for the pipe to have room for the new data).

- $w->flush()
- $w->flush(blocking => 1)

    Write any buffered items. This is only useful on writers that are in
    non-blocking mode, it is a no-op everywhere else. It writes what fits, and
    leaves the rest in the buffer.

    **Arguments:**

    - blocking => $bool - Optional: If true, wait until everything is sent. The writer's blocking mode does not change.

- $bool = $r->eof()
- $bool = $r->eof(no\_read => 1)

    True if all writers are closed, and the buffers do not contain any usable data.

    Usable data means raw data that has yet to be processed, complete messages, or
    complete data bursts. Any of these can still be retrieved using
    `read_message()`, or `get_line_burst_or_data()`.

    On a blocking reader, `eof()` waits until data arrives or every writer closes
    the pipe. If the reader already has data that you have not read, `eof()`
    returns 0 at once.

    `eof()` also returns 0 until every lost message has been reported (see
    ["LOST MESSAGES"](#lost-messages)). It throws if the pipe is in an invalid state (see
    `read_message()`).

    With `no_read => 1`, `eof()` does not read from the pipe. It returns 1
    only if an earlier read has found that every writer closed.

- $p->close()
- $p->close(discard => 1)

    Close this end of the pipe (or both ends if this is not yet split into
    reader/writer pairs).

    If the writer has output buffered by non-blocking writes, it is flushed
    (blocking) before the write handle is closed so the data is not lost. The
    flush is skipped if the pipe already hit `EPIPE` or is in an invalid state.

    If the reader is gone, the flush fails (see `write_message()`). The handles are
    closed even if `close()` croaks.

    If a signal handler dies during a write, the unsent parts of that message stay
    queued. Use `discard` if you do not want to wait until the reader makes room
    for them. A signal handler can also call `close(discard => 1)` to end a
    write or a `close()` that waits. The write then returns as if it had sent the
    whole message.

    **Arguments:**

    - discard => $bool - Optional: When true, drops queued output instead of sending it. If the reader already has some parts of a dropped message, it reports that message as lost (see ["LOST MESSAGES"](#lost-messages)). The default is off.

- $undef\_or\_bytes = $p->fits\_in\_burst($data)

    This will return `undef` if the data DOES NOT fit in a burst. This will return
    the size of the data in bytes if it will fit in a burst. In mixed data mode the
    size includes 8 bytes of framing. The size of an empty string is 0 on a plain
    pipe, so test the result with `defined()`.

- $undef\_or\_true = $p->write\_burst($data)

    Attempt to write `$data` in a single atomic burst. If the data is too big to
    write atomically this method will not write any data and will return `undef`.
    If the data does fit in an atomic write then a true value will be returned.

    **Note:** YOU MUST NOT USE `read_message()` when writing bursts. Outside of
    mixed data mode this method sends the data as-is with no data-header or
    modification. There, this method should be used when the other side is reading
    the pipe directly without an Atomic::Pipe on the receiving end. In mixed data
    mode, `get_line_burst_or_data()` returns the burst.

    The primary use case of this is if you have multiple writers sending short
    plain-text messages that will not exceed the atomic pipe buffer limit (minimum
    of 512 bytes on systems that support atomic pipes according to POSIX).

    The limit is `PIPE_BUF` bytes. In mixed data mode it is `PIPE_BUF - 8` bytes,
    and never more than 65535.

    Croaks if `$data` is undefined, if this object has no open write handle, or
    if the reader is gone (see `write_message()`).

- $fh = $p->rh
- $fh = $p->wh

    Get the read or write handles. You get undef if this object does not have that
    handle.

    Use the read handle to wait for data with `select()`, on one pipe or on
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

    On Windows `select()` works only on sockets, so it cannot wait for a pipe.

- $read\_size = $p->read\_size()
- $p->read\_size($read\_size)

    Get/set the read size. This is how much data to ATTEMPT to read each time
    `fill_buffer()` is called. The default is 65,536 which is the default pipe
    size on linux, though the value is hardcoded currently. Setting 0 or undef
    restores the default.

- $bytes = $p->max\_read
- $p->max\_read($bytes)

    Limits how much one `get_line_burst_or_data()` call reads, so a fast writer
    cannot keep a non-blocking reader in the call. When given a value, it sets the
    limit first. The default is 131072. Setting undef restores the default, and
    setting 0 removes the limit.

    **NOTES:**

    1. A blocking reader ignores the limit.
    2. A call can go over the limit by up to `read_size()` bytes.

- $bytes = $p->fill\_buffer

    Read a chunk of data from the pipe and store it in the internal buffer. Bytes
    read are returned. This is only useful if you want to pull data out of the pipe
    (maybe to unblock the writer?) but do not want to process any of the data yet.

    This is automatically called as needed by other methods, usually you do not
    need to use it directly.

    On a blocking reader it waits for data, and returns 0 only at EOF.

### RESIZING THE PIPE BUFFER

On some newer linux systems it is possible to get/set the pipe size. On
supported systems these allow you to do that, on other systems they are no-ops,
and any that return a value will return undef, except for `max_size()`. This
needs perl 5.22 or later.

**Note:** This has nothing to do with the similarly named `PIPE_BUF` which
cannot be changed. This simply affects how much data can sit in a pipe before
the writers block, it does not affect the max size of atomic writes.

To let writers send as much as possible before they have to wait for the
reader:

    $w->resize($w->max_size);

- $bytes = $p->size

    Current size of the pipe buffer.

- $bytes = $p->max\_size

    Maximum size the pipe buffer can be resized to. On Linux this is read from
    `/proc/sys/fs/pipe-max-size`; on systems where it cannot be determined this
    falls back to a conservative 1MB.

- $bytes = $p->resize($bytes)

    Attempt to set the pipe size in bytes. It may not work, so check
    `$p->size`.

    Returns the new size, which the kernel may round up, or undef if it did not
    work. Croaks unless `$bytes` is a whole number from 1 to 2\*\*31-1.

- $bytes = $p->resize\_or\_max($bytes)

    Attempt to set the pipe to the specified size, but if the size is larger than
    the maximum fall back to the maximum size instead.

### SPLITTING THE PIPE INTO READER AND WRITER

If you used `Atomic::Pipe->new()` you need to now split the one object
into readers and writers. These help you do that.

For example, call `writer()` in one process and `reader()` in the other, so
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

- $bool = $p->is\_reader

    This returns true if this instance is ONLY a reader.

- $bool = $p->is\_writer

    This returns true if this instance is ONLY a writer.

- $r = $p->clone\_reader

    This copies the object into a reader-only copy.

- $w = $p->clone\_writer

    This copies the object into a writer-only copy.

    Both die if the object does not have that handle.

    **NOTES:**

    1. Read with only one of the two readers. If you read with both, messages can be
    lost or damaged. A clone does not get data that the original has already taken
    out of the pipe.
    2. Set the same blocking mode on the original and the clone, because their handles
    share one mode. Otherwise a writer that you set not to block can still block.
    3. Messages from the clone and the original carry the same process and thread
    id, so the reader cannot tell them apart. If one object still has queued
    output (see `pending_output()`) and you write a message with the other in
    the same thread, the reader reports the unfinished message as lost. Call
    `flush(blocking => 1)` on the first object before writing with the
    second. This applies to any two objects that write to one pipe from one
    thread.

- $p->reader

    This turns the object into a reader-only. Note that if you have no
    writer-copies then effectively makes it impossible to write to the pipe as you
    cannot get a writer anymore.

    Any output buffered by non-blocking writes is flushed (blocking) before the
    write handle is closed.

- $p->writer

    This turns the object into a writer-only. Note that if you have no
    reader-copies then effectively makes it impossible to read from the pipe as you
    cannot get a reader anymore.

### MIXED DATA MODE METHODS

- $p->set\_mixed\_data\_mode

    Enable mixed-data mode. Also makes read-side non-blocking. Call it on both ends
    of the pipe.

- ($type, $data) = $r->get\_line\_burst\_or\_data()
- ($type, $data) = $r->get\_line\_burst\_or\_data(peek\_line => 1)
- ($type, $data) = $r->get\_line\_burst\_or\_data(no\_read => 1)

    Get a line, a burst, or a message from the pipe. Non-blocking by default, will
    return an empty list if no complete line/burst/message is ready. If you set the
    reader to block, you get an empty list only at EOF.

    $type will be one of: `undef`, `'line'`, `'burst'`, `'message'`, `'peek'`, or `'error'`.

    $data will either be `undef`, or a complete line, burst, message, or a buffered line that has no newline termination.
    For `'error'` it is a hashref that describes a lost message (see ["LOST MESSAGES"](#lost-messages)).

    The `peek_line` option, when true, will cause this to return `'peek'` and a
    buffered line not terminated by a newline, if such a line has been read and is
    pending in the buffer. Calling this multiple times will return the same peek
    line (and anything added to the buffer since the last read) until the buffer
    reads a newline or hits EOF. A blocking reader waits for the whole line instead.

    The `no_read` option, when true, will cause this to return only what is already
    buffered. The call does not read from the pipe, and a blocking reader does not
    wait. An event loop can then do all reads with `fill_buffer()`, which returns
    how much it read:

        my $bytes = $r->fill_buffer;
        while (my ($type, $data) = $r->get_line_burst_or_data(no_read => 1)) {
            ...
        }
        my $done = $r->eof(no_read => 1);

    Do this after each `fill_buffer()`, even after one that returned 0, because at
    EOF there can still be an unfinished line or a lost message.

    **NOTES:**

    1. A line ends at `\n`, `\r\n`, or a lone `\r`. If the buffer ends with
    `\r`, the reader waits for the next byte, in case it is `\n`. At EOF, any
    unfinished line is returned as a line.
    2. A non-blocking reader also returns an empty list, or `'peek'`, once it has read
    `max_read()` bytes and still has nothing complete. The data read so far stays
    buffered. The pipe may still hold data, so call again or wait with `select()`
    instead of sleeping.
    3. Croaks with `"Not in mixed_data_mode"` on a plain pipe.

# COMPRESSION

Atomic::Pipe does not compress data. To shrink large payloads, compress them
yourself and send the result with `write_message()`:

    use Compress::Zstd qw/compress decompress/;

    # In the writer
    $w->write_message(compress($data));

    # In the reader
    my $copy = decompress($r->read_message);

On a local pipe compression does not make a stream faster. It helps only when
writers must not wait for a slow reader, because compressed messages take less
room in the pipe buffer.

# WIRE FORMAT

The format can change in any release.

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
