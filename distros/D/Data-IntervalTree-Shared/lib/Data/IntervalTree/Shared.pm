package Data::IntervalTree::Shared;
use strict;
use warnings;
our $VERSION = '0.06';
require XSLoader;
XSLoader::load('Data::IntervalTree::Shared', $VERSION);

sub CLONE_SKIP { 1 }  # blessed C-pointer handle: never clone into ithreads (double-free)
1;
__END__

=encoding utf-8

=head1 NAME

Data::IntervalTree::Shared - shared-memory interval tree (overlap / stabbing queries)

=head1 SYNOPSIS

    use Data::IntervalTree::Shared;

    # up to 100_000 intervals
    my $it = Data::IntervalTree::Shared->new(undef, 100_000);

    $it->add($start, $end, $booking_id) for @bookings;   # each interval carries an id

    # which intervals contain a point?
    my @at = $it->stab($t);              # e.g. "what's booked at time $t"

    # which intervals overlap a range?
    my @ov = $it->overlaps($lo, $hi);    # e.g. "any booking touching [$lo,$hi]"
    printf "id %d: [%d, %d]\n", $_->{id}, $_->{lo}, $_->{hi} for @ov;

    # share the index across processes via a backing file
    my $shared = Data::IntervalTree::Shared->new("/tmp/bookings.it", 100_000);

=head1 DESCRIPTION

An B<interval tree> in shared memory: a set of intervals C<[lo, hi]> that
answers B<overlap> and B<stabbing> queries far faster than scanning every
interval -- "which stored intervals contain point C<p>?" and "which overlap the
range C<[lo, hi]>?". It complements L<Data::SegmentTree::Shared> (range-aggregate
over indexed positions) and L<Data::KDTree::Shared> (multi-dimensional points):
this one indexes a B<set of intervals> for containment/overlap. Classic uses:
scheduling and calendar conflict detection, IP-range to owner lookup, genomic
feature overlap, and "what is active at time C<t>".

Endpoints default to B<signed 64-bit integers>. Floating-point timestamps
can use B<binary64> endpoints. Each interval carries a 64-bit B<id>
(defaulting to its slot index at insertion), returned with
every match. Internally it is an B<augmented balanced binary search tree> keyed
by the low endpoint, each node caching the maximum high endpoint of its subtree
so a query prunes whole subtrees that end before it.

Intervals are B<added in O(1)> and the balanced tree is B<bulk-built on the
first query> after a successful edit. Query recursion is O(log n)
deep regardless of insertion order.
Because the intervals live in a shared mapping, B<several processes build and
query one index>: any process that opens the same backing file, inherits the
anonymous mapping across C<fork>, or reopens a passed memfd sees the same
intervals. A write-preferring futex rwlock with dead-process recovery guards
mutation; once the tree is built, queries take only the read lock. B<Linux-only>.
Requires 64-bit Perl.

The index has a fixed B<capacity>; adding beyond it croaks. Memory is
C<capacity * 40> bytes for the intervals plus a build scratch of C<capacity * 4>
bytes and a fixed header.

=head1 METHODS

=head2 Constructors

    my $it = Data::IntervalTree::Shared->new($path, $capacity, $mode);
    my $it = Data::IntervalTree::Shared->new(undef, $capacity);
    my $it = Data::IntervalTree::Shared->new($path, $capacity, endpoints => 'f64');
    my $it = Data::IntervalTree::Shared->new_memfd($name, $capacity);
    my $it = Data::IntervalTree::Shared->new_memfd($name, $capacity, endpoints => 'f64');
    my $it = Data::IntervalTree::Shared->new_from_fd($fd);
    my $ro = Data::IntervalTree::Shared->new_readonly($path);   # frozen file, read-only

C<$capacity> is the maximum number of intervals (1..2^24). C<new> and
C<new_memfd> croak on an out-of-range C<$capacity>. When reopening an existing
file or memfd the stored geometry wins and the caller's argument does not
resize it, though it is still range-checked and an out-of-range value croaks;
reopening a B<sealed> (frozen) file read-write is refused -- use
C<new_readonly> instead (see L</"FROZEN (READ-ONLY) MODE">). An optional file
B<mode> may be passed as the third argument to C<new> (e.g. C<0660>)
for cross-user sharing; it defaults to C<0600> (owner-only).

C<endpoints> accepts C<i64> (the default for new trees) or C<f64>. For
C<new>, it goes after the optional file mode. An existing tree supplies its
stored mode, and a conflicting explicit option croaks. In C<f64> mode,
endpoints and query points accept both infinities and reject NaN.

C<new> and C<new_memfd> create a new segment sparse: pages are allocated as
they are first written, and once the filesystem is full, an C<add> or query
that touches a page not yet allocated dies with C<SIGBUS>. Set
C<DATA_INTERVALTREE_SHARED_SPARSE=0> to reserve the whole segment at creation,
so a full filesystem makes them croak instead; on tmpfs and memfd that commits
the segment's memory at once, and a memory cgroup too small for it gets an OOM
kill rather than a croak.

=head2 Editing intervals

    my $i = $it->add($lo, $hi);          # id defaults to the slot index at insertion
    my $i = $it->add($lo, $hi, $id);     # attach an explicit 64-bit id
    my $removed = $it->remove($id);
    my $updated = $it->update($id, $lo, $hi);
    $it->build;                          # (optional) force a rebuild now

C<add> appends one interval with C<$lo E<lt>= $hi> and an optional integer
C<$id>, returning its slot index. It croaks if the tree is full or the
endpoints are reversed. Intervals are B<closed> (both endpoints inclusive).
Default ids can repeat after removals.

C<remove($id)> removes every interval with that id and fills gaps with
intervals from the tail, preserving their ids. It returns true if any
interval was removed, false if the id was absent.

C<update($id, $lo, $hi)> replaces the endpoints of every interval with
that id. It returns true if the id was found, false if it was absent, and
croaks if C<$lo E<gt> $hi>.

C<build> completes a pending rebuild immediately. Queries do this automatically.

=head2 Queries

    my @at = $it->stab($point);          # intervals containing $point (lo <= p <= hi)
    my @ov = $it->overlaps($lo, $hi);    # intervals overlapping [$lo, $hi]

C<stab> returns every stored interval that B<contains> the point C<$point>.
C<overlaps> returns every stored interval that B<intersects> the closed range
C<[$lo, $hi]> (i.e. C<interval.lo E<lt>= $hi> and C<interval.hi E<gt>= $lo>);
C<$lo E<gt> $hi> croaks. Both return a list of hash references
C<< { id => ..., lo => ..., hi => ... } >>, sorted by C<lo> ascending. A point
stab is exactly C<overlaps($p, $p)>.

=head2 Introspection and lifecycle

    $it->count;         # number of live intervals
    $it->capacity;      # maximum number of intervals
    $it->clear;         # remove all intervals
    $it->stats;         # { count, capacity, dirty, ops, mmap_size, frozen, readonly }
    $it->frozen;        # 1 if sealed by freeze, else 0
    $it->readonly;      # 1 if this handle is a read-only view, else 0
    $it->path; $it->memfd; $it->sync; $it->unlink;

C<clear> empties the index. C<sync> flushes the mapping to its backing store (a
no-op for anonymous and memfd trees, and for any read-only view); C<unlink>
removes the backing file (also callable as C<< Class->unlink($path) >>);
C<path> returns the backing path (C<undef> for anonymous, memfd, or
fd-reopened trees) and C<memfd> the backing descriptor. C<frozen> and
C<readonly> report whether the tree has been sealed and whether this handle is
a read-only view, respectively (see L</"FROZEN (READ-ONLY) MODE">).

=head1 SHARING ACROSS PROCESSES

The index lives in a shared mapping, shared the same three ways as the rest of
the family: a B<backing file>, an B<anonymous mapping inherited across
C<fork>>, or a B<memfd> passed to an unrelated process and reopened with C<<
new_from_fd($fd) >>. The descriptor you pass is duplicated
(C<F_DUPFD_CLOEXEC>), so it stays yours to close and closing it does not
disturb the handle. Any process can edit intervals. The first query that
finds a pending rebuild runs it under the write lock, and subsequent
queries run concurrently under the read lock.

=head1 FROZEN (READ-ONLY) MODE

A file-backed tree can be B<frozen> and then shipped to other machines, where
consumers open it B<read-only> and query it with B<no locking at all>.

    # producer: build, freeze, ship the file
    my $it = Data::IntervalTree::Shared->new("/tmp/bookings.it", 100_000);
    $it->add($_->[0], $_->[1], $_->[2]) for @known;
    $it->freeze;                 # seal: now immutable, and $it itself is read-only
    # ... copy /tmp/bookings.it to another host ...

    # consumer (any process, same architecture): read-only, lock-free
    my $ro = Data::IntervalTree::Shared->new_readonly("/tmp/bookings.it");
    $ro->stab($t);                # or $ro->overlaps($lo, $hi)

C<freeze> takes the write lock, force-completes any balanced-tree build still
pending (so a frozen tree is never left C<dirty>), marks the tree B<permanently
immutable> (there is no unfreeze -- rebuild the file to change it), and flushes
the seal to disk. A frozen tree rejects every mutator (C<add>, C<remove>,
C<update>, C<build>, C<clear>) with a croak, and refuses a read-write reopen
(C<< new($path, ...) >>).

C<new_readonly($path)> maps the file C<O_RDONLY> / C<PROT_READ> and B<requires it
to be frozen> (it croaks on a file that was never C<freeze>d). Because
C<freeze> guarantees the balanced tree is already built, and a sealed tree's
intervals and links are immutable, C<stab>, C<overlaps>, C<count> and C<stats>
read them B<directly, taking no reader lock and never rebuilding> -- the
mapping is never written, so a read-only view works from a read-only file
descriptor or a read-only filesystem, and any number of processes can share one
C<PROT_READ> mapping. C<frozen> and C<readonly> report the two states.

B<Portability.> The on-disk format is native binary (native-endian 64-bit
words), so a frozen file may be copied only between machines of the B<same
architecture>; a wrong-endian file is rejected at open by the magic check.
B<Copy the file to each consumer> -- do not share one file over a network
filesystem: the lock is a Linux futex (process-local to one kernel), and the
"no live writer" contract assumes a static copy. Linux-only; 64-bit Perl.

=head1 SECURITY

Backing files are created with mode C<0600> (owner-only) by default; pass an
explicit octal mode (e.g. C<0660>) as the third argument to C<new> for cross-user
sharing. The file is opened with C<O_NOFOLLOW> and C<O_EXCL>, and the header is
validated on attach. Any process granted write access is trusted not to corrupt
the mapping.

=head1 CRASH SAFETY

Mutation is guarded by a futex-based write-preferring rwlock with PID-encoded
ownership and dead-owner recovery. An interrupted add survives only if it
published the count. Recovery finishes a pending tail move and removal,
reapplies a pending endpoint update, or completes a pending clear. An
interrupted build remains pending for the next query. B<Limitation>: PID
reuse is not detected (very unlikely in practice).

Reader-slot exhaustion (slotless readers): dead-process recovery attributes a
crashed lock holder's contribution through its reader-slot. The slot table holds
1024 entries (one per concurrent reader process). If more than that many reader
processes share one mapping at once, a reader that cannot claim a slot proceeds
"slotless" -- it still takes the read lock but leaves no per-process record. If
such a slotless reader is then killed while holding the read lock, its share of
the lock cannot be attributed to a dead process, so writer recovery cannot
reclaim it and writers may block until the mapping is recreated. Reaching this
needs more than 1024 concurrent reader processes on one mapping plus a crash in
the brief read-lock window; the dead-process slot reclaim keeps the table from
filling with stale entries, so in practice it is very unlikely.

An interrupted create is recovered too. A creator killed after the backing
file is sized but before its header is committed leaves a full-size, all-zero
file. C<new> re-initializes such a file automatically, but only when it is
exactly the size the requested geometry needs, is owned by your effective uid,
and is still entirely zero -- a file holding data is never re-initialized. If
the creator got as far as writing part of the header, the file cannot be told
apart from a corrupt one and C<new> croaks with C<incomplete interval tree
file left by an interrupted create; remove it and retry>. A file left behind
by an interrupted create never held data, so removing it is safe -- but a file
whose header was corrupted after the fact reaches the same croak, so confirm
it is an abandoned create before deleting anything you care about.

=head1 SEE ALSO

L<Data::SegmentTree::Shared> (range-aggregate over indexed positions),
L<Data::KDTree::Shared> (multi-dimensional point index), and the rest of the
C<Data::*::Shared> family.

=head1 AUTHOR

vividsnow

=head1 LICENSE

This is free software; you can redistribute it and/or modify it under the same
terms as Perl itself.

=cut
