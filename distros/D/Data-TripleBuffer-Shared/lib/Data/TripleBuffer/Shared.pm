package Data::TripleBuffer::Shared;
use strict;
use warnings;
our $VERSION = '0.02';
require XSLoader;
XSLoader::load('Data::TripleBuffer::Shared', $VERSION);

sub CLONE_SKIP { 1 }

1;
__END__

=head1 NAME

Data::TripleBuffer::Shared - shared-memory publication of bulk numeric frames on Linux

=head1 SYNOPSIS

    use Data::TripleBuffer::Shared;

    my $tb = Data::TripleBuffer::Shared->new(
        undef, 'f32', [32768, 3], slots => 4, keep => 2,
    );

    # Compute process
    if (defined(my $slot = $tb->writer_slot)) {
        $tb->write($slot, pack('f*', (0, 1, 2) x 32768));
        $tb->publish($slot, time);
    }

    # Render process
    for my $frame ($tb->acquire_recent(2)) {
        my ($slot, $seq, $timestamp) = @$frame;
        my $ptr = $tb->ptr($slot);  # pass to GL before releasing the pin
        $tb->release($slot);
    }

    my $record = Data::TripleBuffer::Shared->new(undef, [point => 'f32[2]', count => 'i32']);
    my $slot = $record->writer_slot;
    $record->set($slot, 'point', pack('f*', 10, 20));
    $record->set($slot, 'count', 1); $record->publish($slot, time);

=head1 DESCRIPTION

A shared mmap of fixed-size, typed frame slots. A writer can fill a slot
in place and publish it atomically. Readers can pin the newest frame or
a window of recent frames for zero-copy access. A writer can skip a frame
when all reusable slots are pinned.

Requires 64-bit little-endian Linux with lock-free 64-bit atomics.
Frame elements are in native binary representation and row-major order.
Each frame starts on a 64-byte boundary, or a system page boundary when
the frame is at least 4096 bytes.

=head2 Struct-layout frames

A frame can contain an ordered layout of named numeric fields, all published
together. Give alternating names and types, as in L<Data::Struct::Shared>.
Use 1 to 4096 unique names of 1 to 255 bytes without NULs. A bare dtype is a
scalar. Append 1 to 8 positive decimal dimensions for an array, as in
C<f32[32768,3]>. String fields are unsupported. Each field starts on a
64-byte boundary. Single-dtype files remain compatible with release 0.01.

=head1 METHODS

=head2 Constructors

=over

=item C<new($path, $dtype, \@shape, %opt)>, C<new($path, \@layout, %opt)> or C<new($path, undef, %opt)>

Create or attach a file-backed buffer. Pass C<undef> for a shared anonymous
mapping inherited across fork. An existing file must match the requested
geometry. Pass C<undef> as the second argument to attach to an existing path
using its stored geometry. Any explicit C<slots> or C<keep> must match.
With a dtype and shape or layout, an owned file with zero magic is reinitialized
as an interrupted creation. Options are C<slots> (3 to 64, default 3),
C<keep> (1 to slots minus 2, default 1), C<mode> (new file permissions,
default 0600), and C<notify> (enable automatic eventfd notification on
this handle, default false). Dtypes are C<f32>, C<f64>, and C<i8>, C<i16>,
C<i32>, C<i64>, C<u8>, C<u16>, C<u32>, C<u64>. Give 1 to 8 positive dimensions.

=item C<new_memfd($name, $dtype, \@shape, %opt)> or C<new_memfd($name, \@layout, %opt)>

Create a memfd-backed buffer. Pass C<undef> for the default label. Uses
the same options as C<new>; C<mode> applies only to path-backed files.

=item C<new_from_fd($fd)>

Attach to an existing writable buffer through a duplicated close-on-exec
descriptor. Geometry, including any layout, comes from the file. The caller
retains its descriptor.

=back

=head2 Publishing

=over

=item C<writer_slot([$timeout])>

Return an exclusive writable slot index, or C<undef> if unavailable.
Omit the timeout or pass C<undef> or zero to try immediately. A positive
timeout waits up to that many seconds. A handle with an outstanding
claim returns C<undef> immediately.

=item C<write($slot, $bytes)>

Copy exactly C<frame_bytes> bytes into a slot claimed by this handle,
including any padding between fields. Returns the byte count.

=item C<set($slot, $name, $value)>

Write a number or exact-length packed array bytes to a named field in a
slot claimed by this handle. Integer values use the low bits of the field width.

=item C<publish($slot, $timestamp)>

Publish a claimed slot with a finite numeric timestamp (stored as f64),
end the claim, and return the next sequence number, starting at 1.

=item C<abort($slot)>

End a write claim and discard the unpublished frame.

=back

=head2 Reading

=over

=item C<acquire_latest()>

In list context, return C<($slot, $seq, $timestamp)> for the newest
complete frame, or an empty list before the first publication.

=item C<acquire_recent($n)>

In list context, pin up to C<$n> of the retained frames from one publication
snapshot and return C<[$slot, $seq, $timestamp]> arrayrefs, newest first.

=item C<read($slot)>

Return a byte copy of a frame pinned by this handle, including any padding
between fields.

=item C<get($slot, $name)>

Return the number or packed array bytes from a named field in a claimed or
pinned slot.

=item C<release($slot)>

Release one pin. Each acquisition requires a release, including repeated
acquisitions of the same slot on the same handle.

=item C<wait_for_publish($seq [, $timeout])>

Return the newest sequence greater than C<$seq>, or C<undef> on timeout.
The timeout is in seconds, zero polls, and omitted or C<undef> waits
indefinitely.

=back

=head2 Accessors

=over

=item C<dtype([$name])>

Return the element type name. A layout frame requires a field name.

=item C<shape([$name])>

Return the dimensions as a list, slowest axis first. A layout frame requires
a field name. A scalar field has an empty shape.

=item C<fields()>

Return the field names in layout order, or an empty list for a single dtype.

=item C<layout()>

Return an arrayref of alternating names and types, or C<undef> for a single dtype.

=item C<slots()>

Return the number of frame slots.

=item C<keep()>

Return the number of newest published frames protected from reclamation.

=item C<frame_bytes()>

Return the size in bytes of one frame.

=item C<itemsize()>

Return the size in bytes of one element in a single-dtype buffer. Croaks
for layout frames.

=item C<seq()>

Return the latest published sequence, or zero before publication.

=item C<path()>

Return the backing path, or C<undef> for an anonymous or descriptor handle.

=item C<memfd()>

Return the handle's owned backing descriptor, or -1 for a path or anonymous
handle. Duplicate the descriptor if you need independent ownership.

=item C<ptr($slot [, $name])>

Return the address of a claimed or pinned frame, or of the named field
within it. Treat pinned addresses as read-only. Finish all uses of the
address, including external consumers, before publishing, aborting or
releasing the corresponding slot.

=back

=head2 Eventfd

=over

=item C<eventfd()>

Return the handle's eventfd, creating a nonblocking close-on-exec one if
none is set.

=item C<eventfd_set($fd)>

Take ownership of an existing nonblocking eventfd. Pass -1 to clear it.
Replacing a descriptor closes the previous one.

=item C<fileno()>

Return the current eventfd, or -1 if unset.

=item C<notify()>

Increment the eventfd counter. Return true if the write succeeds.

=item C<eventfd_consume()>

Drain and return the accumulated counter, or C<undef> if unavailable.

=back

Publish sends a notification only on a handle created with C<notify =E<gt> 1>
and an eventfd set. The counter is a wakeup hint. Use C<seq> or acquisition
to determine which frames are available.

=head2 Lifecycle

=over

=item C<sync()>

Flush the mapping with C<msync>.

=item C<unlink()> or C<< Data::TripleBuffer::Shared->unlink($path) >>

Remove the backing path. Existing mappings remain usable.

=back

=head1 STATS

=over

=item C<stats()>

Return a hashref with C<slots>, C<keep>, C<dtype>, C<shape> (arrayref),
C<itemsize>, C<frame_bytes>, C<seq>, C<published> (publication count),
C<claims_failed> (C<writer_slot> calls returning C<undef>), C<recoveries>
(owners reclaimed), and C<readers> (reader records with pins, including
dead owners until reaped). For layout frames, C<layout> describes the
fields and C<dtype>, C<shape> and C<itemsize> are C<undef>.

=back

=head1 PDL INTEROP

=over

=item C<as_pdl_alias($slot [, $name])>

Return a zero-copy PDL ndarray over a claimed or pinned frame. A layout
frame requires a field name. Dimensions are reversed for PDL, and a scalar
field gives a zero-dimensional ndarray. Requires PDL 2.100 or later at
build time and a matching PDL C API at runtime. The alias keeps the mapping
alive. Treat pinned aliases as read-only and finish using the alias and its views before
publishing, aborting or releasing. C<get_dataref> on the alias caches a copy on
first use; read current data with piddle operations or C<read>.

=item C<Data::TripleBuffer::Shared::built_with_pdl()>

Return true if this build includes PDL alias support.

=back

=head1 SHARING ACROSS PROCESSES

Anonymous mappings and eventfds are inherited across fork. Each process
takes its own claims and pins. Open the same path or pass a backing
descriptor to attach independently. To share an eventfd between handles,
pass a duplicate to C<eventfd_set>. Do not use an inherited pointer or
PDL alias in a child under the parent's claim or pin.

=head1 CONCURRENCY

The buffer permits one outstanding writer claim and many reader handles.
The writer skips the newest C<keep> sequences and all pins recorded in
per-process handle masks. Readers record their pins before rechecking the
publication sequence. If it changed, the readers discard the tentative
pins and retry. A writer that can reclaim an older slot has already seen a
newer sequence, so its mask scan either sees a validated pin or the reader
rejects its old snapshot. The release store of the publication sequence
makes the frame data and timestamp visible to acquiring readers. Only
explicit waits park on futexes.

=head1 SECURITY

Use the mapping with cooperating processes in the same PID namespace.
Slots, dimensions and byte offsets are validated and cached at attach.
Peers with write access to the file can corrupt data or coordination.
Do not truncate a mapped file. Acquisition requires a writable mapping.

=head1 CRASH SAFETY

A writer encountering a dead claimant can take its claim and discard any
staged, unpublished sequence. When no frame slot is free, a writer scans for
dead reader owners. A reader can also recover an entry when the reader table
is full (1024 entries). Clean destruction gives back this handle's claims
and pins. Liveness uses C<kill(pid, 0)>.
PID reuse and unreaped zombies can delay recovery.
A publication committed before a crash stays visible even if the eventfd
notification was lost. This is process-crash recovery, not power-loss
transactional durability.

=head1 SEE ALSO

L<Data::NDArray::Shared>, L<Data::RingBuffer::Shared>,
L<Data::Buffer::Shared>, and the rest of the C<Data::*::Shared> family.

=head1 AUTHOR

vividsnow

=head1 LICENSE

This is free software; you can redistribute it and/or modify it under the same
terms as Perl itself.

=cut
