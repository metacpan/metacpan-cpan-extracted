package Data::Struct::Shared;

use strict;
use warnings;

our $VERSION = '0.01';
require XSLoader;
XSLoader::load(__PACKAGE__, $VERSION);

sub CLONE_SKIP { 1 }

1;
__END__

=head1 NAME

Data::Struct::Shared - typed records and arrays in shared memory

=head1 SYNOPSIS

    use Data::Struct::Shared;
    my $s = Data::Struct::Shared->new(undef, [
        k => 'f64', mode => 'i32', error => 'str[64]',
        points => 'f32[32768,3]',
    ]);
    $s->set_many(k => 1.5, mode => 2);
    my ($k, $mode) = $s->snapshot(qw(k mode));
    $s->set_at('points', 42, 1, 0.25);

=head1 DESCRIPTION

A named, typed record in a Linux shared mapping. Scalar updates can
publish several values together. Arrays share the same mapping and can
be used directly by native code and PDL.

A layout is an ordered array of alternating field names and types.
Use unique, nonempty byte names of up to 255 bytes, without NULs.
A record holds 1 to 4096 fields. Numeric types are C<i8>, C<i16>, C<i32>,
C<i64>, C<u8>, C<u16>, C<u32>, C<u64>, C<f32>, and C<f64>. C<str[N]>
holds up to N bytes, including embedded NULs, with N from 1 to 4096.
Use a numeric type followed by 1 to 8 positive decimal dimensions in
brackets, such as C<f32[32768,3]>, for a row-major array.
All values start at zero or the empty string.

=head1 METHODS

=head2 Constructors

=over

=item C<< Data::Struct::Shared->new($path, $layout, %opts) >>

Create or reopen a file, or use C<undef> for an anonymous mapping. An
existing file can supply its own layout when C<$layout> is omitted or
C<undef>. A supplied layout must match exactly. C<mode> sets permissions
on creation (default 0600). C<notify> enables automatic signaling on
the handle's configured eventfd (default off).

=item C<< Data::Struct::Shared->new_memfd($name, $layout, %opts) >>

Create a size-sealed memfd with the given layout. C<notify> is supported.

=item C<< Data::Struct::Shared->new_from_fd($fd, %opts) >>

Attach using the stored layout and an owned duplicate of C<$fd>.
C<notify> is supported.

=back

=head2 Scalar access

=over

=item C<< $s->get($name) >>

Return a scalar field.

=item C<< $s->set($name, $value) >>

Store one scalar. Integer values use the low bits of the field width.
A string longer than the field capacity croaks.

=item C<< $s->set_many(name => $value, ...) >>

Publish one or more scalar updates together. All arguments are
prepared before taking the writer lock. A repeated name uses its last value.

=item C<< $s->snapshot >>

Return a hash reference containing all scalar fields from one snapshot.

=item C<< $s->snapshot(@names) >>

Return the named scalar values in the requested order from one snapshot.

=item C<< $s->add($name, $delta) >>

Atomically add to an integer scalar and return its new value, wrapping
at the field width. Lock-free; see L</CONCURRENCY>.

=item C<< $s->cas($name, $old, $new) >>

Atomically replace an integer scalar if it equals the low bits of
C<$old> at the field width. Return true
on a match. Lock-free; see L</CONCURRENCY>.

=back

=head2 Array access

Array accesses are outside scalar snapshots. Coordinate bulk access
between processes. Array data is aligned to 64 bytes, or to a page
boundary for arrays of at least 4096 bytes.

=over

=item C<< $s->ptr($name) >>

Return the writable array address as an integer. Keep the handle alive
while using this address.

=item C<< $s->get_bytes($name) >>

Return a copy of the array in native byte order.

=item C<< $s->set_bytes($name, $bytes) >>

Copy an entire array from a byte string of the exact array size.

=item C<< $s->get_at($name, @indices) >>

Return one array element. Supply one zero-based index per dimension.

=item C<< $s->set_at($name, @indices, $value) >>

Store one array element.

=item C<< $s->shape($name) >>

Return an array's dimensions in row-major order.

=item C<< $s->dtype($name) >>

Return the base type of a field, including C<str> for strings.

=back

=head2 Change notification

=over

=item C<< $s->generation >>

Return the wrapping 32-bit generation. Each C<set>, C<set_many>, C<add>,
successful C<cas>, C<set_at>, C<set_bytes>, and C<touch> increments it
once.

=item C<< $s->touch >>

Advance the generation after direct array writes and return the new
generation.

=item C<< $s->wait_for_change($gen, $timeout) >>

Wait until the generation differs from C<$gen>. Return the new
generation or C<undef> on timeout. The timeout is in seconds. Zero
polls. An omitted timeout, C<undef>, or -1 waits indefinitely.

=item C<< $s->eventfd >>

Return the handle's eventfd, first creating a nonblocking, close-on-exec
one if none is set.

=item C<< $s->eventfd_set($fd) >>

Take ownership of a nonblocking eventfd, closing any previous one.
Pass -1 to detach and close it. Duplicate a descriptor before sharing
ownership between handles in one process.

=item C<< $s->fileno >>

Return the eventfd descriptor or -1.

=item C<< $s->notify >>

Signal the configured eventfd and return true on success.

=item C<< $s->eventfd_consume >>

Drain the eventfd and return its accumulated count, or C<undef> if
there is no count to read.

=back

=head2 Accessors

=over

=item C<< $s->fields >>

Return the list of field names in layout order.

=item C<< $s->layout >>

Return a new array reference containing the stored name/type pairs.

=item C<< $s->path >>

Return the mapped path, or C<undef> for anonymous and fd-backed handles.

=item C<< $s->memfd >>

Return the backing descriptor for a memfd or fd attachment, or -1.

=back

=head2 Lifecycle

=over

=item C<< $s->sync >>

Flush the mapping with C<msync(MS_SYNC)>.

=item C<< $s->unlink >> or C<< Data::Struct::Shared->unlink($path) >>

Remove the backing path. Existing mappings remain usable.

=back

=head1 STATS

C<< $s->stats >> returns a hash reference with C<fields>, C<scalars>,
C<arrays>, C<mmap_size>, C<generation>, and the scalar C<sequence>.

=head1 PDL INTEROP

=over

=item C<< $s->as_pdl_alias($name) >>

Return a writable zero-copy piddle over an array. Its dimensions are
C<reverse $s->shape($name)>, since PDL lists the fastest-varying axis
first. The piddle keeps the mapping alive. Use in-place operations that
preserve its shape and type, and C<touch> to publish the writes. This
method requires PDL 2.100 or newer at build time and loads PDL::Lite
when called. C<get_dataref> on the piddle caches a copy on first use;
read current data with piddle operations or C<get_bytes>.

=item C<< Data::Struct::Shared::built_with_pdl() >>

Return true if the module was compiled with the PDL C API.

=back

=head1 SHARING ACROSS PROCESSES

Anonymous mappings, memfds, and eventfds are inherited across C<fork>.
With a separately attached handle, share the backing fd and eventfd
independently. Enable C<notify> on the publishing handle to signal its
eventfd on each generation bump. Use C<notify> for manual signaling.

=head1 CONCURRENCY

C<set> and C<set_many> run under a writer lock and a sequence counter
(a seqlock). C<snapshot> and C<get> of a string retry until they read
values from a single update; numeric C<get> is one atomic load. Readers
never write to the mapping and never block a writer.

C<add> and C<cas> are single-field atomics that bypass the writer lock.
A snapshot returns, for each such field, a value it held while the
snapshot was taken, consistent with the fields written by C<set_many>,
but two fields changed by C<add> or C<cas> are not ordered against each
other within one snapshot. Keep values that must change together in one
C<set_many>.

Array fields are not covered by the seqlock. Coordinate bulk data with
the generation, a separate flag, or L<Data::TripleBuffer::Shared>.

=head1 SECURITY

Use only with trusted peers on Linux with a 64-bit Perl. Files use the
native byte order. Attaching validates the stored layout and caches its
geometry. A peer with backing-file access can still change values,
interfere with synchronization, or truncate an ordinary file.

=head1 CRASH SAFETY

Readers leave the mapping untouched. If a writer dies mid-update,
readers stop waiting once its PID is gone and can see a mix of old and
new fields (each string whole, old or new); the next writer takes over
the lock and repairs the sequence. A crash can prevent change
notification. Writer recovery uses PIDs in a shared PID namespace and
waits while a dead writer's PID is reused by a live process.

=head1 SEE ALSO

L<Data::NDArray::Shared>, L<Data::TripleBuffer::Shared>,
L<Data::RingBuffer::Shared>

=head1 AUTHOR

vividsnow

=head1 LICENSE

This is free software; you can redistribute it and/or modify it under the same
terms as Perl itself.

=cut
