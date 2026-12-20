package Data::KDTree::Shared;
use strict;
use warnings;
our $VERSION = '0.06';
require XSLoader;
XSLoader::load('Data::KDTree::Shared', $VERSION);

sub CLONE_SKIP { 1 }  # blessed C-pointer handle: never clone into ithreads (double-free)
1;
__END__

=encoding utf-8

=head1 NAME

Data::KDTree::Shared - shared-memory k-d tree (nearest-neighbour + range search)

=head1 SYNOPSIS

    use Data::KDTree::Shared;

    # up to 100_000 points in 2 dimensions
    my $kd = Data::KDTree::Shared->new(undef, 2, 100_000);

    $kd->add([$lon, $lat], $city_id) for @cities;   # each point carries an id

    my $near = $kd->nearest([$x, $y]);          # { id => ..., dist => ... }
    my @k5   = $kd->knn([$x, $y], 5);           # 5 nearest, closest first
    my @box  = $kd->range([$x0, $y0], [$x1, $y1]); # ids inside a bounding box
    my @ball = $kd->radius([$x, $y], 3.0);      # points within distance 3

    # share the index across processes via a backing file
    my $shared = Data::KDTree::Shared->new("/tmp/points.kd", 2, 100_000);

=head1 DESCRIPTION

A B<k-d tree> in shared memory: a spatial index over points in up to 16
dimensions that answers B<nearest-neighbour>, B<k-nearest>, B<bounding-box>, and
B<radius> queries far faster than scanning every point. It complements
L<Data::SpatialHash::Shared> (a uniform grid, ideal for fixed-radius proximity):
a k-d tree adapts to the point density and answers exact k-NN and arbitrary-box
queries.

Points are B<appended in O(1)> and each carries a user-supplied 64-bit B<id>
(defaulting to its insertion index). To keep queries fast regardless of insertion
order, the tree is B<bulk-built balanced> (median split on a cycling axis) the
first time it is queried after an edit, so query recursion is O(log n) deep --
there is no risk of a degenerate, deep tree from sorted inserts.

Because the points live in a shared mapping, B<several processes build and query
one index>: any process that opens the same backing file, inherits the anonymous
mapping across C<fork>, or reopens a passed memfd sees the same points. A
write-preferring futex rwlock with dead-process recovery guards mutation; once
the tree is built, queries take only the read lock, so many run concurrently.
Coordinates are C<double>; a non-finite coordinate croaks. B<Linux-only>.
Requires 64-bit Perl.

The index has a fixed B<capacity>; adding beyond it croaks. Memory is
C<capacity * (dims * 8 + 16)> bytes for the points plus a build scratch of
C<capacity * 4> bytes and a fixed header.

=head1 METHODS

=head2 Constructors

    my $kd = Data::KDTree::Shared->new($path, $dims, $capacity, $mode);
    my $kd = Data::KDTree::Shared->new(undef, $dims, $capacity);
    my $kd = Data::KDTree::Shared->new_memfd($name, $dims, $capacity);
    my $kd = Data::KDTree::Shared->new_from_fd($fd);
    my $kd = Data::KDTree::Shared->new_readonly($path);   # frozen file, lock-free

C<$dims> is the number of dimensions (1..16) and C<$capacity> the maximum
number of points (1..2^24). C<new> and C<new_memfd> croak on an out-of-range
C<$dims> or C<$capacity>. When reopening an existing file or memfd the stored
geometry wins and the caller's arguments do not resize it -- but they are
still range-checked, so an out-of-range value croaks. An optional file B<mode>
may be passed as the last argument to C<new> (e.g. C<0660>) for cross-user
sharing; it defaults to C<0600> (owner-only). A read-write reopen of a
B<frozen> file is refused; use C<new_readonly> instead (see L</"FROZEN
(READ-ONLY) MODE">).

C<new> and C<new_memfd> create a new segment sparse: pages are allocated as
they are first written, and once the filesystem is full, an C<add> or query
that touches a page not yet allocated dies with C<SIGBUS>. Set
C<DATA_KDTREE_SHARED_SPARSE=0> to reserve the whole segment at creation, so a
full filesystem makes them croak instead; on tmpfs and memfd that commits the
segment's memory at once, and a memory cgroup too small for it gets an OOM
kill rather than a croak.

=head2 Editing points

    my $i = $kd->add(\@coords);          # id defaults to the insertion index
    my $i = $kd->add(\@coords, $id);     # attach an explicit 64-bit id
    my $n = $kd->add_packed($ids, $coords);
    my $removed = $kd->remove($id);
    my $moved = $kd->move($id, \@coords);
    $kd->build;                          # (optional) force a rebuild now

C<add> appends one point (an array reference of exactly C<$dims> finite
coordinates) with an optional integer C<$id> and returns its insertion index; it
croaks if the tree is full or a coordinate is missing or non-finite. C<build>
forces the balanced tree to be (re)built immediately; you rarely need it, since
queries build automatically after edits.

C<add_packed> appends a batch under one write lock and returns the number added.
C<$ids> uses C<pack('Q*', ...)> and C<$coords> uses C<pack('d*', ...)> with
C<$dims> consecutive finite doubles per point. A malformed or oversized batch
croaks before publishing any points.

C<remove> removes every point carrying C<$id> and returns true if found, false
otherwise. It frees capacity and may reassign insertion indices.

C<move> sets every point carrying C<$id> to the given finite coordinates and
returns true if found, false otherwise.

=head2 Queries

    my $near  = $kd->nearest(\@point);       # { id, dist } or undef if empty
    my @knn   = $kd->knn(\@point, $m);       # up to $m nearest, closest first
    my @ids   = $kd->range(\@lo, \@hi);      # ids whose coords lie in [lo, hi] per axis
    my @ball  = $kd->radius(\@point, $r);    # { id, dist } within Euclidean distance $r
    my ($ids, $dists) = $kd->knn_packed($coords, $k);
    my ($ball_ids, $ball_dists, $counts) = $kd->radius_packed($coords, $r);

C<nearest> returns the single closest point as C<< { id => ..., dist => ... } >>
(Euclidean distance), or C<undef> if the index is empty. C<knn> returns up to
C<$m> such hash references sorted by increasing distance. C<range> returns a plain
list of the ids of every point inside the axis-aligned box with corners C<\@lo>
and C<\@hi> (order unspecified). C<radius> returns C<< { id, dist } >> hash
references for every point within Euclidean distance C<$r>, closest first. Their
query points and box corners are array references of exactly C<$dims> finite
coordinates.

C<knn_packed> takes consecutive query points as C<pack('d*', ...)> and returns
flat C<Q*> ids and C<d*> Euclidean distances, closest first within each group of
C<min($k, count)> results in query order.

C<radius_packed> takes the same packed query points and returns flat C<Q*> ids,
C<d*> Euclidean distances, and one C<L*> count per query. Results within C<$r>
are closest first in each group.

The binary templates are native-endian: C<Q*> is unsigned 64-bit, C<L*> is
unsigned 32-bit, and C<d*> is native double.

Pass the bytes of a matching physical PDL piddle as C<< ${ $pdl->get_dataref } >>.

=head2 Introspection and lifecycle

    $kd->count;         # number of live points
    $kd->capacity;      # maximum number of points
    $kd->dims;          # number of dimensions
    $kd->clear;         # remove all points
    $kd->stats;         # { count, dims, capacity, dirty, ops, mmap_size, frozen, readonly }
    $kd->frozen;        # 1 if sealed by freeze, else 0
    $kd->readonly;      # 1 if this handle is a read-only view, else 0
    $kd->path; $kd->memfd; $kd->sync; $kd->unlink;

C<clear> empties the index. C<sync> flushes the mapping to its backing store (a
no-op for anonymous and memfd trees, and for any read-only view); C<unlink>
removes the backing file (also callable as C<< Class->unlink($path) >>);
C<path> returns the backing path (C<undef> for anonymous, memfd, or fd-reopened
trees) and C<memfd> the backing descriptor. C<frozen> and C<readonly> report
whether the tree has been sealed and whether this handle is a read-only view,
respectively (see L</"FROZEN (READ-ONLY) MODE">).

=head1 FROZEN (READ-ONLY) MODE

A file-backed tree can be B<frozen> and then shipped to other machines, where
consumers open it B<read-only> and query it with B<no locking at all>.

    # producer: build, freeze, ship the file
    my $kd = Data::KDTree::Shared->new("/tmp/points.kd", 2, 100_000);
    $kd->add([$_->[0], $_->[1]], $_->[2]) for @known;
    $kd->freeze;                 # seal: now immutable, and $kd itself is read-only
    # ... copy /tmp/points.kd to another host ...

    # consumer (any process, same architecture): read-only, lock-free
    my $ro = Data::KDTree::Shared->new_readonly("/tmp/points.kd");
    my $n  = $ro->nearest([$x, $y]);   # or knn / range / radius

C<freeze> takes the write lock, force-completes any balanced-tree build still
pending (so a frozen tree is never left C<dirty>), marks the tree B<permanently
immutable> (there is no unfreeze -- rebuild the file to change it), and flushes
the seal to disk. A frozen tree rejects every mutator with a croak, and a
read-write reopen (C<< new($path, ...) >>) of a
sealed file is B<refused> -- so a shipped artifact can never be silently mutated
out from under its readers.

C<new_readonly($path)> maps the file C<O_RDONLY> / C<PROT_READ> and B<requires it
to be frozen> (it croaks on a file that was never C<freeze>d). Because C<freeze>
guarantees the balanced tree is already built, and a sealed tree's points and
links are immutable, queries, C<count> and C<stats> read them
B<directly, taking no reader lock and never rebuilding> --
the mapping is never written, so a read-only view works from a read-only file
descriptor or a read-only filesystem, and any number of processes can share one
C<PROT_READ> mapping. C<frozen> and C<readonly> report the two states.

B<Portability.> The on-disk format is native binary (native-endian 64-bit
words), so a frozen file may be copied only between machines of the B<same
architecture>; a wrong-endian file is rejected at open by the magic check.
B<Copy the file to each consumer> -- do not share one file over a network
filesystem: the lock is a Linux futex (process-local to one kernel), and the
"no live writer" contract assumes a static copy. Linux-only; 64-bit Perl.

=head1 SHARING ACROSS PROCESSES

The index lives in a shared mapping, shared the same three ways as the rest of
the family: a B<backing file>, an B<anonymous mapping inherited across
C<fork>>, or a B<memfd> passed to an unrelated process and reopened with C<<
new_from_fd($fd) >>. The descriptor you pass is duplicated
(C<F_DUPFD_CLOEXEC>), so it stays yours to close and closing it does not
disturb the handle. Any process can edit points; the first query after an edit
rebuilds the shared tree once (under the write lock), and subsequent queries
run concurrently under the read lock.

=head1 SECURITY

Backing files are created with mode C<0600> (owner-only) by default; pass an
explicit octal mode (e.g. C<0660>) as the last argument to C<new> for cross-user
sharing. The file is opened with C<O_NOFOLLOW> and C<O_EXCL>, and the header is
validated on attach. Any process granted write access is trusted not to corrupt
the mapping.

=head1 CRASH SAFETY

Mutation is guarded by a futex-based write-preferring rwlock with PID-encoded
ownership and dead-owner recovery. Appends publish the new count once the points
are written. Recovery finishes a published remove or move and marks an interrupted
build for rebuilding. B<Limitation>: PID reuse is not detected (very unlikely in
practice).

Reader-slot exhaustion (slotless readers): dead-process recovery attributes a
crashed lock holder's contribution through its reader-slot. The slot table holds
1024 entries (one per open handle in each reader process). If more than that many
handles share one mapping at once, a reader that cannot claim a slot proceeds
"slotless" -- it still takes the read lock but leaves no per-process record. If
such a slotless reader is then killed while holding the read lock, its share of
the lock cannot be attributed to a dead process, so writer recovery cannot
reclaim it and writers may block until the mapping is recreated. Reaching this
needs more than 1024 concurrent reader handles on one mapping plus a crash in
the brief read-lock window; the dead-process slot reclaim keeps the table from
filling with stale entries, so in practice it is very unlikely.

An interrupted create is recovered too. A creator killed after the backing
file is sized but before its header is committed leaves a full-size, all-zero
file. C<new> re-initializes such a file automatically, but only when it is
exactly the size the requested geometry needs, is owned by your effective uid,
and is still entirely zero -- a file holding data is never re-initialized. If
the creator got as far as writing part of the header, the file cannot be told
apart from a corrupt one and C<new> croaks with C<incomplete k-d tree file
left by an interrupted create; remove it and retry>. A file left behind by an
interrupted create never held data, so removing it is safe -- but a file whose
header was corrupted after the fact reaches the same croak, so confirm it is
an abandoned create before deleting anything you care about.

=head1 SEE ALSO

L<Data::SpatialHash::Shared> (uniform-grid proximity), and the rest of the
C<Data::*::Shared> family.

=head1 AUTHOR

vividsnow

=head1 LICENSE

This is free software; you can redistribute it and/or modify it under the same
terms as Perl itself.

=cut
