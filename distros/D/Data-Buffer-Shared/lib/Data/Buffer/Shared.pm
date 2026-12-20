package Data::Buffer::Shared;
use strict;
use warnings;
our $VERSION = '0.11';

require XSLoader;
XSLoader::load('Data::Buffer::Shared', $VERSION);

# ithreads: blessed shared-memory handles must never be cloned into a
# child thread -- the clone would double-free the handle on thread exit.
{ no strict 'refs'; *{"${_}::CLONE_SKIP"} = sub { 1 } for qw(
  Data::Buffer::Shared::U8
  Data::Buffer::Shared::I8
  Data::Buffer::Shared::U16
  Data::Buffer::Shared::I16
  Data::Buffer::Shared::U32
  Data::Buffer::Shared::I32
  Data::Buffer::Shared::U64
  Data::Buffer::Shared::I64
  Data::Buffer::Shared::F32
  Data::Buffer::Shared::F64
  Data::Buffer::Shared::Str
); }

1;

__END__

=encoding utf-8

=head1 NAME

Data::Buffer::Shared - Type-specialized shared-memory buffers for multiprocess access

=head1 SYNOPSIS

    use Data::Buffer::Shared::I64;

    # Create or open a shared buffer (file-backed mmap)
    my $buf = Data::Buffer::Shared::I64->new('/tmp/mybuf.shm', 1024);

    # Keyword API (fastest)
    buf_i64_set $buf, 0, 42;
    my $val = buf_i64_get $buf, 0;

    # Method API
    $buf->set(0, 42);
    my $v = $buf->get(0);

    # Lock-free atomic operations (integer types)
    buf_i64_incr $buf, 0;
    buf_i64_add $buf, 0, 10;
    buf_i64_cas $buf, 0, 52, 100;

    # Multiprocess
    if (fork() == 0) {
        my $child = Data::Buffer::Shared::I64->new('/tmp/mybuf.shm', 1024);
        buf_i64_incr $child, 0;   # atomic, visible to parent
        exit;
    }
    wait;

=head1 DESCRIPTION

Data::Buffer::Shared provides type-specialized fixed-capacity buffers stored in
file-backed shared memory (C<mmap(MAP_SHARED)>), enabling efficient multiprocess
data sharing on Linux.

B<Linux-only>. Requires 64-bit Perl.

=head2 Features

=over

=item * File-backed mmap for cross-process sharing

=item * Lock-free atomic get/set for numeric types (single-element)

=item * Lock-free atomic counters: incr/decr/add/cas (integer types)

=item * Seqlock-guarded bulk operations (slice, fill)

=item * Write-preferring futex read-write lock with dead-process recovery

=item * eventfd-based cross-process notification (optional)

=item * Keyword API via XS::Parse::Keyword

=item * Presized: fixed capacity, no growing

=back

=head2 Variants

=over

=item L<Data::Buffer::Shared::I8> - int8

=item L<Data::Buffer::Shared::U8> - uint8

=item L<Data::Buffer::Shared::I16> - int16

=item L<Data::Buffer::Shared::U16> - uint16

=item L<Data::Buffer::Shared::I32> - int32

=item L<Data::Buffer::Shared::U32> - uint32

=item L<Data::Buffer::Shared::I64> - int64

=item L<Data::Buffer::Shared::U64> - uint64

=item L<Data::Buffer::Shared::F32> - float

=item L<Data::Buffer::Shared::F64> - double

=item L<Data::Buffer::Shared::Str> - fixed-length string

=back

The C<Str> variant stores each value in a fixed C<$max_len>-byte slot,
B<NUL-padded>, and trims trailing NULs on the way out. Values longer than
C<$max_len> cause C<set>, C<set_slice>, and C<fill> to croak before writing.
C<set> and nonempty C<set_slice> return false for out-of-range destinations
before checking lengths.
Embedded and leading NULs are preserved, so
C<"a\0b"> round-trips exactly -- but B<trailing> NULs do not: C<"abc\0"> reads
back as C<"abc">, and a value that is all NULs reads back as the empty string.
For binary payloads that may end in NUL, store an explicit length alongside the
value or use a numeric variant.

=head2 Constructors

    my $buf = Data::Buffer::Shared::I64->new($path, $capacity);         # file-backed
    my $buf = Data::Buffer::Shared::I64->new_anon($capacity);           # anonymous
    my $buf = Data::Buffer::Shared::I64->new_memfd($name, $capacity);   # memfd
    my $buf = Data::Buffer::Shared::I64->new_from_fd($fd);              # reopen memfd

The C<Str> variant takes an additional C<$max_len> argument giving the
per-element fixed byte width:

    my $buf = Data::Buffer::Shared::Str->new($path, $capacity, $max_len);
    my $buf = Data::Buffer::Shared::Str->new_anon($capacity, $max_len);
    my $buf = Data::Buffer::Shared::Str->new_memfd($name, $capacity, $max_len);
    my $buf = Data::Buffer::Shared::Str->new_from_fd($fd, $max_len);

C<new_from_fd> duplicates the caller's fd internally; the caller keeps
ownership of the passed fd. The C<Str> variant requires the same C<$max_len>
the original was created with: it is recorded in the header as the element
size and checked on attach, so passing a different C<$max_len> dies with an
"elem_size mismatch" error. The descriptor you pass is duplicated
(C<F_DUPFD_CLOEXEC>), so it stays yours to close and closing it does not
disturb the handle.

=head2 Lifecycle

    my $p  = $buf->path;    # backing file path, or undef for anon/memfd
    my $fd = $buf->fd;      # owned fd for memfd/fd-backed, undef otherwise
    my $fd = $buf->memfd;   # alias of fd()
    $buf->clear;            # zero all elements (write-locked)
    $buf->sync;             # msync(MS_SYNC) mmap to backing store
    $buf->unlink;           # remove backing file (dies for anonymous buffers)
    my $h = $buf->stats;    # diagnostic hashref

C<unlink> also works as a class method: C<< Data::Buffer::Shared::I64->unlink($path) >>.
It croaks if the removal fails -- except when the file is already gone, which is
what you asked for, so a cleanup path may safely run twice.

C<memfd> is an alias of C<fd>: both return the descriptor held by C<new_memfd>
and C<new_from_fd> handles, or C<undef> for C<new> and C<new_anon> handles.

=head2 API

Replace C<xx> with variant prefix: C<i8>, C<u8>, C<i16>, C<u16>,
C<i32>, C<u32>, C<i64>, C<u64>, C<f32>, C<f64>, C<str>.

    buf_xx_set $buf, $idx, $value;    # set element (lock-free atomic for numeric)
    my $v = buf_xx_get $buf, $idx;    # get element (lock-free atomic for numeric)
    my @v = buf_xx_slice $buf, $from, $count;  # bulk read (seqlock)
    buf_xx_fill $buf, $value;         # fill all elements (write-locked)
    buf_xx_clear $buf;                # zero all elements (write-locked)

C<set_slice> is a method only (its variadic argument list has no keyword form);
it writes a run of elements starting at C<$from> and returns true on success:

    $buf->set_slice($from, @values);  # bulk write (write-locked)

Numeric variants also have:

    my $v = $buf->load_acquire($idx);         # acquire load, undef out of bounds
    my $ok = $buf->store_release($idx, $val); # release store, false out of bounds

Integer variants also have:

    my $n = buf_xx_incr $buf, $idx;          # atomic increment, returns new value
    my $n = buf_xx_decr $buf, $idx;          # atomic decrement
    my $n = buf_xx_add $buf, $idx, $delta;   # atomic add
    my $ok = buf_xx_cas $buf, $idx, $old, $new;          # compare-and-swap
    my $p = buf_xx_cmpxchg $buf, $idx, $old, $new;       # CAS, returns prior value
    my $n = buf_xx_atomic_and $buf, $idx, $mask;         # atomic AND (integer variants)
    my $n = buf_xx_atomic_or  $buf, $idx, $mask;         # atomic OR
    my $n = buf_xx_atomic_xor $buf, $idx, $mask;         # atomic XOR

Raw / bulk:

    my $raw = buf_xx_get_raw $buf, $byte_off, $nbytes;   # raw bytes, seqlock-guarded
    buf_xx_set_raw $buf, $byte_off, $raw;                # raw bytes, write-locked
    $buf->add_slice($from, @deltas);                     # batch atomic add (integer variants; flat list)
    my $ptr = buf_xx_ptr $buf;           # raw pointer to data, for FFI use
    my $ptr = buf_xx_ptr_at $buf, $idx;  # pointer to element at index

C<get_raw> and C<set_raw> address the data area in B<bytes>, not element
indices -- unlike every other accessor here. On an C<I64> buffer
C<< $buf->get_raw(4, 4) >> returns bytes 4..7 of element 0. Multiply by the
element size to address elements. Out-of-bounds C<get_raw> croaks;
C<set_raw> returns false.

Zero-copy:

    my $sv = $buf->as_scalar;   # mmap-aliased read-only scalar ref

The scalar aliases mapped bytes and keeps the buffer alive. For a coherent
view, hold a read lock and have peers write under the write lock.

C<< $buf->as_pdl_alias >> returns a writable 1-D PDL piddle of C<capacity>
elements with the numeric variant's type. The piddle keeps the mapping
alive and accesses it without locking. This method is available on numeric
variants built with PDL 2.100 or newer. C<get_dataref> on the piddle caches a
copy on first use; read current data with piddle operations or C<get_raw>.

C<Data::Buffer::Shared::built_with_pdl()> reports whether XS was built with
PDL alias support.

Cross-process notification (all variants):

    my $efd = $buf->create_eventfd;   # create + attach an eventfd, returns the fd
    $buf->attach_eventfd($fd);        # borrow a non-blocking eventfd
    my $efd = $buf->eventfd;          # current eventfd, or undef if none
    $buf->notify;                     # signal (eventfd write)
    my $n = $buf->wait_notify;        # drain the counter, non-blocking (undef if 0)

These are a thin wrapper over an C<eventfd(2)> descriptor stored in the handle,
letting one process signal another that the buffer changed. The eventfd is
created non-blocking, so C<wait_notify> does B<not> block: it reads and clears
the counter, returning the accumulated notify count, or C<undef> when the counter
is zero (nothing pending) or no eventfd is attached. Nothing else in the API
depends on them; watch the descriptor for readability in an event loop rather
than expecting a blocking wakeup.

Diagnostics:

    my $c = buf_xx_capacity $buf;
    my $s = buf_xx_mmap_size $buf;
    my $e = buf_xx_elem_size $buf;
    my $h = $buf->stats;    # hashref: capacity/elem_size/mmap_size/variant_id/recoveries

Persistence:

    $buf->sync;             # msync(MS_SYNC) mmap to backing store

Explicit locking (for batch operations):

    buf_xx_lock_wr $buf;    # write lock + seqlock begin
    buf_xx_unlock_wr $buf;  # seqlock end + write unlock
    buf_xx_lock_rd $buf;    # read lock
    buf_xx_unlock_rd $buf;  # read unlock

Write locks are B<non-recursive> and B<non-upgradable>: calling
C<lock_wr> while holding C<lock_rd> on the same handle, or calling C<lock_wr>
twice without an intervening C<unlock_wr>, self-deadlocks. Closing a handle
releases the locks it acquired in the current process.

=head1 CONCURRENCY AND CRASH SAFETY

Numeric lock-free operations bypass the rwlock and seqlock. Their memory
orders are:

=over

=item * Relaxed: C<get>, C<set>, C<incr>, C<decr>, C<add>, C<atomic_and>,
C<atomic_or>, C<atomic_xor>, and each element update in C<add_slice>.

=item * Acquire: C<load_acquire>.

=item * Release: C<store_release>.

=item * Acquire-release on success, relaxed on failure: C<cas> and C<cmpxchg>.

=back

An acquire load that observes a release store on the same element makes
the publishing process's preceding writes visible to the acquiring process.
C<set_slice>, C<fill>, C<clear>, C<set_raw>, and C<Str> C<set> take the write
lock and advance the seqlock. C<slice>, C<get_raw>, and C<Str> C<get> retry
under the seqlock without taking a read lock. These methods reuse a write
lock already held through C<lock_wr>. Use C<lock_rd> and C<unlock_rd> to
hold the rwlock for reading explicitly.

The write/read lock is a write-preferring futex read-write lock with
dead-process recovery: if a process crashes while holding the lock, another
process detects the dead holder and reclaims its contribution so the mapping
does not deadlock. See L</Reader-slot exhaustion> for the one narrow case this
recovery cannot cover.

An interrupted create is also recovered. A creator killed after the backing
file is sized but before its header is committed leaves a full-size, all-zero
file; C<new> re-initializes such a file automatically, but only when it is
owned by your effective uid and is still entirely zero, so a file holding data
is never re-initialized. If the creator got as far as writing part of the
header, the file cannot be told apart from a corrupt one and C<new> refuses it
with C<uninitialized file is not empty>. If that path has only ever been used
for this buffer, the file never held data and removing it is safe -- but the
same refusal is given for any file of the right size whose first bytes are
zero, so check before deleting. An initialized buffer is never re-initialized,
resized, or truncated by a later C<new>. On attach the stored geometry wins:
the capacity you pass is ignored and the existing capacity is used, so check
C<< $buf->capacity >> if it matters. A variant, element-size or version
mismatch is reported as an error.

B<Disk space.> C<new> and C<new_memfd> create a new segment B<sparse>: blocks
are allocated only as you write, so a large buffer costs almost nothing until
it is used. The cost of that is a late failure: a write to a page the
filesystem cannot back raises C<SIGBUS> and kills the process (an C<mmap> store
has no way to report C<ENOSPC>), and an error the filesystem hits later, while
writing the page back, loses the write, which C<sync> reports by croaking with
the underlying error. Call C<sync> when you need to know your writes reached
disk. Set
C<DATA_BUFFER_SHARED_SPARSE=0> to reserve the whole segment at creation, so a
full filesystem makes the constructor croak instead; on tmpfs and memfd that
commits the segment's memory at once, and a memory cgroup too small for it
gets an OOM kill rather than a croak.

=head1 SEE ALSO

L<Data::HashMap::Shared> - concurrent hash table

L<Data::Queue::Shared> - FIFO queue

L<Data::PubSub::Shared> - publish-subscribe ring

L<Data::ReqRep::Shared> - request-reply

L<Data::Sync::Shared> - synchronization primitives

L<Data::Pool::Shared> - fixed-size object pool

L<Data::Stack::Shared> - LIFO stack

L<Data::Deque::Shared> - double-ended queue

L<Data::Log::Shared> - append-only log (WAL)

L<Data::Heap::Shared> - priority queue

L<Data::Graph::Shared> - directed weighted graph

L<Data::RingBuffer::Shared> - fixed-size overwriting ring buffer

L<Data::BitSet::Shared> - shared bitset (lock-free per-bit ops)

=head1 SECURITY

Backing files are created with mode C<0600> (owner-only) by default, so only
the creating user can open and attach them. To share a backing file across
users, pass an explicit octal file mode such as C<0660> as the last argument
to C<new>; the mode is applied only when the file is created or initialized,
never to a buffer that is already in use. A pre-existing file is initialized
-- and so has the mode applied to it via C<fchmod> -- only when it is owned by
your effective uid and is either empty or entirely zero (what an interrupted
create leaves behind, see L</CONCURRENCY AND CRASH SAFETY>); in every other
case the file keeps its own permissions and its contents. The file is opened
with C<O_NOFOLLOW>, so a symlink planted at the path is refused, and created
with C<O_EXCL>; the on-disk header is validated when the file is attached. Any
process you grant write access to a shared mapping is trusted not to corrupt
its contents while other processes are using it.

=head2 Reader-slot exhaustion

Reader-slot exhaustion (slotless readers): dead-process recovery attributes a
crashed lock holder's contribution through its reader-slot. The slot table
holds 1024 entries (one per handle that has acquired a lock). If more than that
many handles share one mapping at once, a reader that cannot claim a slot
proceeds "slotless" -- it still takes the read lock but leaves no per-process
record. If such a slotless reader is then killed while holding the read lock,
its share of the lock cannot be attributed to a dead process, so writer
recovery cannot reclaim it and writers may block until the mapping is
recreated. Reaching this needs more than 1024 concurrent handles on
one mapping plus a crash in the brief read-lock window; the dead-process slot
reclaim keeps the table from filling with stale entries, so in practice it is
very unlikely. Those preconditions cover the live-process route only. The
count lives in the mapping and C<new> validates the geometry, not this
transient value, so a backing file damaged at rest -- bit rot, a partial copy,
or a process that scribbled on the mapping -- can present a non-zero slotless
count and block every writer the same way, with none of the above. If writers
hang on a file no live reader is using, recreate it.

=head1 AUTHOR

vividsnow

=head1 LICENSE

This is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
