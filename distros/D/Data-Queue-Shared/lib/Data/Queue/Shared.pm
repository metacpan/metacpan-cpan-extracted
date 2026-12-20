package Data::Queue::Shared;
use strict;
use warnings;
our $VERSION = '0.13';

require XSLoader;
XSLoader::load('Data::Queue::Shared', $VERSION);

# ithreads: blessed shared-memory handles must never be cloned into a
# child thread -- the clone would double-free the handle on thread exit.
{ no strict 'refs'; *{"${_}::CLONE_SKIP"} = sub { 1 } for qw(
  Data::Queue::Shared::Int
  Data::Queue::Shared::Int16
  Data::Queue::Shared::Int32
  Data::Queue::Shared::Str
  Data::Queue::Shared::Rec
); }

# Keyword API hint activation (requires XS::Parse::Keyword)
sub _enable_keywords {
    my ($pkg, @kws) = @_;
    $^H{"$pkg/$_"} = 1 for @kws;
}

for my $variant (qw(Int Int32 Int16 Str)) {
    my $lc = lc $variant;
    my $pkg = "Data::Queue::Shared::$variant";
    my @kws = map { "q_${lc}_$_" } qw(push pop peek size);
    no strict 'refs';
    *{"${pkg}::import"} = sub {
        my $class = shift;
        return unless $Data::Queue::Shared::HAVE_KEYWORDS;
        _enable_keywords($pkg, @kws);
    };
    *{"${pkg}::unimport"} = sub {
        my $class = shift;
        delete $^H{"$pkg/$_"} for @kws;
    };
}

1;

__END__

=encoding utf-8

=head1 NAME

Data::Queue::Shared - High-performance shared-memory MPMC queues for Linux

=head1 SYNOPSIS

    use Data::Queue::Shared;

    # Integer queue (lock-free Vyukov MPMC)
    my $q = Data::Queue::Shared::Int->new('/tmp/myq.shm', 1024);

    $q->push(42);                    # non-blocking, false if full
    my $val = $q->pop;               # non-blocking, undef if empty

    # Blocking pop (waits for data)
    $val = $q->pop_wait;             # infinite wait
    $val = $q->pop_wait(1.5);        # 1.5 second timeout

    # Batch operations
    my $pushed = $q->push_multi(1, 2, 3, 4, 5);
    my @vals   = $q->pop_multi(10);  # pop up to 10

    # Anonymous queue (fork-inherited, no filesystem)
    my $aq = Data::Queue::Shared::Int->new(undef, 1024);

    # memfd-backed queue (shareable via fd passing)
    my $mq = Data::Queue::Shared::Int->new_memfd("my_queue", 1024);
    my $fd = $mq->memfd;             # pass via SCM_RIGHTS or fork
    my $mq2 = Data::Queue::Shared::Int->new_from_fd($fd);

    # String queue (mutex-protected, circular arena)
    my $sq = Data::Queue::Shared::Str->new('/tmp/strq.shm', 1024);
    $sq->push("hello world");
    my $msg = $sq->pop;

    # With explicit arena size (default: capacity * 256)
    $sq = Data::Queue::Shared::Str->new('/tmp/strq.shm', 1024, 1048576);

    # Multiprocess
    if (fork() == 0) {
        my $child = Data::Queue::Shared::Int->new('/tmp/myq.shm', 1024);
        $child->push(99);
        exit;
    }
    wait;
    print $q->pop;                   # 99

=head1 DESCRIPTION

Data::Queue::Shared provides bounded MPMC (multi-producer, multi-consumer)
queues stored in file-backed shared memory (C<mmap(MAP_SHARED)>), enabling
efficient multiprocess data sharing on Linux.

B<Linux-only>. Requires 64-bit Perl.

=head2 Variants

=over

=item L<Data::Queue::Shared::Int> - int64 values, lock-free (16 bytes/slot)

Uses the Vyukov bounded MPMC algorithm. Push and pop are lock-free
(CAS-based). Optimal for integer job IDs, counters, indices.

=item L<Data::Queue::Shared::Int32> - int32 values, lock-free (8 bytes/slot)

=item L<Data::Queue::Shared::Int16> - int16 values, lock-free (8 bytes/slot)

Compact variants with 32-bit Vyukov sequence numbers. Half the memory
footprint per slot = double the cache density. Same lock-free algorithm.
Same API as Int. Values outside the type range are silently truncated
(standard C cast semantics).

=item L<Data::Queue::Shared::Str> - byte string values, mutex-protected

Uses a futex-based mutex with a circular arena for variable-length string
storage. Supports UTF-8 flag preservation. Optimal for messages,
serialized data, filenames.

Memory-efficient for mixed lengths (short + occasional long strings share
the arena), but throughput degrades under heavy multi-producer contention
because all pushes serialize on one mutex.

B<For fixed-length FIFO workloads that need maximum throughput:> use
L<Data::Deque::Shared::Str> with only C<push_back> / C<pop_front>. It's
fixed-slot-per-entry (memory use = capacity x max_len), uses a per-slot
publication state machine instead of a shared mutex, and measures
1.3x-4.7x faster than Queue::Str depending on contention (1 vs 8 writers,
32-byte payloads, single box). Use that if your messages share an upper
bound and you want lock-free-style scaling.

=item C<Data::Queue::Shared::Rec> - fixed-size packed byte records

Uses the Int variant's per-slot reservation and FIFO publication. Push
methods require exactly C<record_size> bytes per value. Pop and peek
return byte strings.

=back

=head2 Features

=over

=item * File-backed mmap for cross-process sharing

=item * Lock-free MPMC for integer queues (Vyukov algorithm)

=item * Futex-based blocking wait with timeout (no busy-spin)

=item * PID-based stale lock recovery (dead process detection)

=item * Batch push/pop operations

=item * Circular arena for zero-fragmentation string storage

=item * Optional keyword API via XS::Parse::Keyword (zero method-dispatch overhead)

=back

=head2 Constructor

    # Int queue
    my $q = Data::Queue::Shared::Int->new($path, $capacity);

    # Str queue
    my $q = Data::Queue::Shared::Str->new($path, $capacity);
    my $q = Data::Queue::Shared::Str->new($path, $capacity, $arena_bytes);

    my $q = Data::Queue::Shared::Rec->new($path, $capacity, $record_size, $mode);
    my $q = Data::Queue::Shared::Rec->new_readonly($path);

Creates or opens a shared queue backed by file C<$path>.
C<$capacity> is rounded up to the next power of 2.
When opening an existing file, parameters are read from the stored header.
Multiple processes can open the same file simultaneously.
All processes sharing a queue must run the same module version. Files created
by 0.11 or older must be recreated; opening one croaks.

Rec accepts an optional file mode (default C<0600>). Reopening by path
requires the stored record size. C<new_readonly> permits peek and status
operations on an existing Rec file.

Pass C<undef> for C<$path> to create an anonymous queue using
C<MAP_SHARED|MAP_ANONYMOUS>. Anonymous queues are shared with child
processes via C<fork()> but cannot be opened by unrelated processes.

C<new> and C<new_memfd> reserve the segment when they create it, so a full
filesystem makes them croak instead of a later write dying with SIGBUS. An
Int, Int32, Int16 or Rec queue reserves all of it. A Str queue reserves its header
and slots and allocates its arena as pushes first reach it: on Linux 5.14 or
later, a push the filesystem has no room for returns false with C<$!> set to
C<ENOSPC>. C<DATA_QUEUE_SHARED_SPARSE=0> reserves a Str arena at creation too,
and C<DATA_QUEUE_SHARED_SPARSE=1> reserves nothing. On tmpfs and memfd the
segment is memory, and a memory cgroup too small for it gets an OOM kill
rather than a croak.

=head2 memfd Constructor

    my $q = Data::Queue::Shared::Int->new_memfd($name, $capacity);
    my $q = Data::Queue::Shared::Str->new_memfd($name, $capacity);
    my $q = Data::Queue::Shared::Str->new_memfd($name, $cap, $arena);
    my $q = Data::Queue::Shared::Rec->new_memfd($name, $capacity, $record_size);

Creates a queue backed by C<memfd_create(2)>. No filesystem path -- the
backing memory is identified by a file descriptor. Use C<memfd()> to
retrieve the fd and pass it to other processes via C<SCM_RIGHTS>
(Unix domain socket fd passing) or C<fork()> inheritance.

    my $q2 = Data::Queue::Shared::Int->new_from_fd($fd);
    my $q2 = Data::Queue::Shared::Str->new_from_fd($fd);
    my $q2 = Data::Queue::Shared::Rec->new_from_fd($fd);

Opens a queue from a received memfd. The fd is dup'd internally
(C<F_DUPFD_CLOEXEC>), so it stays yours to close and closing it does not
disturb the queue.

    my $fd = $q->memfd;    # backing fd (-1 if file-backed/anonymous)

For Str queues, C<$arena_bytes> sets the string storage arena size
(default: C<$capacity * 256>, minimum 4096, maximum 4GB). Strings are
stored in a circular arena; total stored string bytes cannot exceed the
arena capacity. Any single string is likewise bounded by the arena capacity
(and by a ~2GB hard limit); pushing one that does not fit croaks.

=head2 API

=head3 Core operations

    my $ok  = $q->push($value);             # non-blocking, false if full
    my $val = $q->pop;                       # non-blocking, undef if empty
    my $ok  = $q->push_wait($value);         # blocking, infinite wait
    my $ok  = $q->push_wait($value, $secs);  # blocking with timeout
    my $val = $q->pop_wait;                  # blocking, infinite wait
    my $val = $q->pop_wait($secs);           # blocking with timeout
    my $val = $q->peek;                      # read front without consuming

C<peek> returns the front element without removing it (C<undef> if empty).
For Int, this is a best-effort snapshot (racy in concurrent MPMC).
For Str, this is exact (mutex-protected).
For Rec, an overlapping slot reuse can return C<undef>.

=head3 Deque operations (Str only)

    my $ok  = $q->push_front($value);           # non-blocking push to front
    my $ok  = $q->push_front_wait($value);       # blocking push to front
    my $ok  = $q->push_front_wait($val, $secs);  # with timeout
    my $val = $q->pop_back;                 # non-blocking pop from back
    my $val = $q->pop_back_wait;            # blocking pop from back
    my $val = $q->pop_back_wait($timeout);  # with timeout

C<push_front> inserts at the head -- useful for requeueing failed jobs.
C<pop_back> removes from the tail -- useful for work-stealing or undo.
Not available for Int (Vyukov algorithm is strictly FIFO).

=head3 Lock timeout (Str only)

    $q->lock_timeout(0.001);    # wait at most 1 ms for the lock
    $q->lock_timeout(undef);    # no limit (the default)
    my $t = $q->lock_timeout;

Str operations take a lock shared by all processes. With a lock timeout set,
an operation that cannot take it in time changes nothing and fails with C<$!>
set to C<EAGAIN>; one that finds the queue full or empty sets C<$!> to 0. The
timeout bounds every lock acquisition of this handle, including those inside
the C<_wait> methods; see F<eg/sharded.pl>.

=head3 Batch operations

    my $n  = $q->push_multi(@values);          # non-blocking, returns pushed count
    my @v  = $q->pop_multi($count);            # non-blocking, pop up to $count
    my $n  = $q->push_wait_multi($timeout, @values);  # blocking batch push
    my @v  = $q->pop_wait_multi($n, $timeout); # block for >=1, grab up to $n
    my @v  = $q->drain;                        # pop all elements
    my @v  = $q->drain($max);                  # pop up to $max elements

C<pop_wait_multi> blocks until at least one element is available (or timeout),
then grabs up to C<$n> elements non-blocking. Returns empty list on timeout.

    my @v  = $q->pop_multi($count, $max_bytes);           # Str only
    my @v  = $q->pop_wait_multi($n, $timeout, $max_bytes);

On a Str queue, C<$max_bytes> ends the batch before an element that would
take its total stored bytes past it; the first element comes regardless.

C<push_wait_multi> pushes all values, blocking if the queue is full.
C<$timeout> is seconds (C<-1> = infinite, C<0> = try once) and bounds the
whole call: once it has run out, it stops at the first value that does not fit.
Rec batch pushes validate every record length before publishing any records.

=head3 Status

    my $n   = $q->size;         # approximate under concurrent access
    my $cap = $q->capacity;     # max elements
    my $ok  = $q->is_empty;
    my $ok  = $q->is_full;
    my $len = $q->record_size;  # Rec only, bytes per record

=head3 Management

    $q->clear;                  # remove all elements
    $q->sync;                   # msync -- flush mapped pages to disk
    $q->unlink;                 # remove backing file
    Class->unlink($path);       # class method form
    my $p = $q->path;           # backing file path
    my $s = $q->stats;          # diagnostic hashref

Stats keys: C<size>, C<capacity>, C<mmap_size>, C<push_ok>, C<pop_ok>,
C<push_full>, C<pop_empty>, C<recoveries>, C<push_waiters>, C<pop_waiters>.
Str queues additionally include C<arena_cap> and C<arena_used>, and for their
lock C<lock_waits> (acquisitions that had to sleep), C<lock_wait_time> and
C<lock_wait_max> (seconds), C<lock_timeouts> and C<last_recovery> (epoch
seconds of the last takeover from a dead holder, 0 if none).
All counters are approximate under concurrent access (diagnostic only).
C<push_waiters>/C<pop_waiters> show currently blocked producers/consumers.

=head2 Event Loop Integration (eventfd)

    my $fd = $q->eventfd;           # create eventfd, returns fd number
    $q->eventfd_set($fd);           # use an existing fd (e.g. inherited via fork)
    my $fd = $q->fileno;            # current eventfd (-1 if none)
    $q->notify;                     # signal eventfd (call after push)
    $q->eventfd_consume;            # drain notification counter

Notification is B<opt-in>: C<push> does not write to the eventfd
automatically. Call C<notify> explicitly after pushing. This gives full
control over batching (push N items, notify once) and avoids any overhead
when eventfd is not used.

    use EV;
    my $q = Data::Queue::Shared::Str->new($path, 1024);
    my $fd = $q->eventfd;
    my $w = EV::io $fd, EV::READ, sub {
        $q->eventfd_consume;
        while (defined(my $item = $q->pop)) {
            process($item);
        }
    };
    # Producer side:
    $q->push($item);
    $q->notify;   # wake the EV watcher
    EV::run;

For cross-process notification, create the eventfd B<before> C<fork()>.
Child processes inherit the fd and should call C<eventfd_set($fd)> on
their queue handle. Writes from any process sharing the fd will wake
all event-loop watchers.

=head2 Crash Safety

A process waiting for the Str queue lock checks whether its holder is alive
after 1 ms, then at intervals doubling up to 2 seconds, and takes over the
lock of a holder that died. Processes in different PID namespaces cannot see
each other's PIDs, so once they share a queue the first check waits 2
seconds. An operation cut short by its process's death
either took full effect or left no trace: no element is partially written,
duplicated or lost. Integer and Rec queues cannot recover a worker killed
after reserving a slot. Recreate the queue after such a crash.
C<sync> flushes pages; it does not make operations transactional across a
system crash.

=head2 Keyword API

When L<XS::Parse::Keyword> is installed at build time, keyword forms
are available that bypass method dispatch:

    use Data::Queue::Shared::Int;    # activates q_int_* keywords

    q_int_push $q, $value;
    my $val = q_int_pop $q;
    my $val = q_int_peek $q;
    my $n   = q_int_size $q;

Replace C<int> with C<int32>, C<int16>, or C<str> for other variants.
Keywords are lexically scoped and require C<use> (not C<require>).

=head1 BENCHMARKS

Throughput versus other Perl queue/IPC modules, 200K items,
single process and cross-process, Linux x86_64.
Run C<perl -Mblib bench/vs.pl 200000> to reproduce.

    SINGLE-PROCESS INTEGER PUSH+POP (interleaved)
                               Rate
    Data::Queue::Shared::Int  5.0M/s
    MCE::Queue                1.8M/s
    POSIX::RT::MQ             806K/s
    IPC::Msg (SysV)           802K/s
    IPC::Transit               58K/s
    Forks::Queue (Shmem)       11K/s

    SINGLE-PROCESS STRING PUSH+POP (~50B, interleaved)
                               Rate
    Data::Queue::Shared::Str  2.6M/s
    MCE::Queue                1.5M/s
    POSIX::RT::MQ             990K/s
    IPC::Msg (SysV)           857K/s
    Forks::Queue (Shmem)       11K/s

    BATCH PUSH+POP (100 per batch, integers)
                               Rate
    Shared::Int push_multi    14.9M/s
    MCE::Queue                 4.5M/s

    CROSS-PROCESS (1 producer + 1 consumer, integers)
                               Rate
    Shared::Int               6.0M/s
    MCE::Queue                4.1M/s
    POSIX::RT::MQ             1.2M/s
    IPC::Msg (SysV)           956K/s
    Forks::Queue (Shmem)        4K/s

Key takeaways:

=over

=item * B<2.8x> faster than MCE::Queue for single-process integer ops

=item * B<1.5x> faster than MCE::Queue for cross-process integers

=item * B<6x> faster than kernel IPC (POSIX mq / SysV msgq)

=item * B<3.3x> faster batch ops (single mutex hold vs per-item)

=item * True concurrent MPMC (MCE::Queue is workers-to-manager only)

=back

=head1 CRASH SAFETY

An interrupted create is recovered too. A creator killed after the backing
file is sized but before its header is committed leaves a full-size, all-zero
file. C<new> re-initializes such a file automatically, but only when it is
exactly the size the requested geometry needs, is owned by your effective uid,
and is still entirely zero -- a file holding data is never re-initialized. If
the creator got as far as writing part of the header, the file cannot be told
apart from a corrupt one and C<new> croaks with C<incomplete queue file left
by an interrupted create; remove it and retry>. A file left behind by an
interrupted create never held data, so removing it is safe -- but a file whose
header was corrupted after the fact reaches the same croak, so confirm it is
an abandoned create before deleting anything you care about.

=head1 SEE ALSO

L<Data::Buffer::Shared> - typed shared array

L<Data::HashMap::Shared> - concurrent hash table

L<Data::PubSub::Shared> - publish-subscribe ring

L<Data::ReqRep::Shared> - request-reply

L<Data::Sync::Shared> - synchronization primitives

L<Data::Pool::Shared> - fixed-size object pool

L<Data::Stack::Shared> - LIFO stack

L<Data::Deque::Shared> - double-ended queue

L<Data::Log::Shared> - append-only log (WAL)

L<Data::Heap::Shared> - priority queue

L<Data::Graph::Shared> - directed weighted graph

L<Data::BitSet::Shared> - shared bitset (lock-free per-bit ops)

L<Data::RingBuffer::Shared> - fixed-size overwriting ring buffer

=head1 SECURITY

Backing files are created with mode C<0600> (owner-only) by default, so only
the creating user can open and attach them. To share a backing file across
users, pass an explicit octal file mode such as C<0660> as the last argument
to C<new>; the mode is applied when the file is created, and when a file left
behind by an interrupted create is re-initialized (see L</CRASH SAFETY>); a
file already in use keeps its own permissions. The file is opened with
C<O_NOFOLLOW>, so a symlink planted at the path is refused, and created with
C<O_EXCL>; the on-disk header is validated when the file is attached. Any
process you grant write access to a shared mapping is trusted not to corrupt
its contents while other processes are using it.

=head1 AUTHOR

vividsnow

=head1 LICENSE

This is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
