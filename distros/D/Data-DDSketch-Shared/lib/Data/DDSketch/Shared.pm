package Data::DDSketch::Shared;
use strict;
use warnings;
our $VERSION = '0.06';
require XSLoader;
XSLoader::load('Data::DDSketch::Shared', $VERSION);

*insert = \&add;                 # zero-overhead alias (same CV via typeglob)
sub median { my $self = shift; $self->quantile(0.5, @_) }

sub CLONE_SKIP { 1 }  # blessed C-pointer handle: never clone into ithreads (double-free)
1;
__END__

=encoding utf-8

=head1 NAME

Data::DDSketch::Shared - shared-memory DDSketch relative-error quantile sketch

=head1 SYNOPSIS

    use Data::DDSketch::Shared;

    # 1% relative-error quantiles
    my $dd = Data::DDSketch::Shared->new(undef, 0.01);

    $dd->add($_) for @latencies;    # feed values (e.g. request latencies)

    my $p50 = $dd->quantile(0.50);  # median, within 1% of the true value
    my $p99 = $dd->quantile(0.99);  # tail latency
    my $max = $dd->max;             # exact min/max are tracked too

    my $live = Data::DDSketch::Shared->new(undef, window => 5, buckets => 10);
    $live->add($frame_time);
    my $p99_recent = $live->quantile(0.99);

    # share the sketch across processes via a backing file
    my $shared = Data::DDSketch::Shared->new("/tmp/latency.dd", 0.01);

    # freeze and ship: query it read-only (lock-free) on other machines
    $shared->freeze;
    my $ro = Data::DDSketch::Shared->new_readonly("/tmp/latency.dd");
    $ro->quantile(0.99);

=head1 DESCRIPTION

A B<DDSketch> in shared memory: it estimates any B<quantile> of a stream of
numbers to within a configured B<relative accuracy> C<alpha> (default 1%), in a
fixed amount of memory, no matter how many values are added. Unlike a fixed
histogram, the guarantee is B<relative>: the returned value for any quantile is
within a factor C<alpha> of the true value, whether that quantile is a
microsecond or an hour -- which is what you want for latencies and other
long-tailed, wide-dynamic-range data.

Each value C<v> falls into a logarithmic bucket keyed by
C<ceil(log_gamma(|v|))>, with C<gamma = (1 + alpha) / (1 - alpha)>; every value
in a bucket is within C<alpha> of the bucket's representative value. Positive and
negative magnitudes use separate bucket stores and exact zeros a dedicated
counter, so the full real line is covered. The sketch also tracks the exact
count, minimum, and maximum, plus a running sum, giving mean and true extremes
for free.

Because the buckets live in a shared mapping, B<several processes feed one
sketch>: any process that opens the same backing file, inherits the anonymous
mapping across C<fork>, or reopens a passed memfd contributes to and reads the
same distribution. A write-preferring futex rwlock with dead-process recovery
guards mutation. B<Linux-only>. Requires 64-bit Perl.

Memory is bounded at C<num_buckets> counters per sign (default 2048), per time
bucket for a windowed sketch: the buckets
form a fixed window centred on value 1, and values whose magnitude falls outside
the window collapse into the nearest extreme bucket. With the defaults the window
spans roughly C<1.3e-9> to C<7.6e8>, so ordinary data never reaches the edges;
raise C<num_buckets> for a wider exact range.

=head1 METHODS

=head2 Constructors

    my $dd = Data::DDSketch::Shared->new($path, $alpha, $num_buckets, $mode);
    my $dd = Data::DDSketch::Shared->new(undef, 0.01);            # anonymous, 2048 buckets
    my $dd = Data::DDSketch::Shared->new_memfd($name, $alpha, $num_buckets);
    my $dd = Data::DDSketch::Shared->new($path, $alpha, $num_buckets, $mode,
                                       window => $seconds, buckets => $n);
    my $dd = Data::DDSketch::Shared->new_memfd($name, window => $seconds, buckets => $n);
    my $dd = Data::DDSketch::Shared->new_from_fd($fd);
    my $ro = Data::DDSketch::Shared->new_readonly($path);         # frozen file, read-only

C<$alpha> is the relative accuracy (default 0.01 = 1%; between 1e-6 and 0.5).
C<$num_buckets> is the number of counters per sign (default 2048; between 8
and 2^24) and sets both the memory use (C<2 * num_buckets * 8> bytes for each
pair of stores) and the exact value range. C<new> and C<new_memfd> croak on an
out-of-range C<$alpha> or C<$num_buckets>. When reopening an existing file or
memfd the stored geometry wins and the caller's arguments do not resize it --
but they are still range-checked, so an out-of-range value croaks. An optional
file B<mode> may be passed after C<$num_buckets> to C<new> (e.g. C<0660>) for
cross-user sharing; it defaults to C<0600> (owner-only). C<new_readonly> opens
a B<frozen> file read-only for lock-free querying (see L</"FROZEN (READ-ONLY)
MODE">).

C<new> and C<new_memfd> accept C<window> and C<buckets> together after the
positional arguments. C<window> is a positive finite duration in seconds and
C<buckets> a positive integer up to C<2**32 - 1>. Each time bucket has its own
pair of value stores and covers C<window / buckets> seconds. Without these
options the sketch is cumulative. Reopening uses the stored time geometry.

=head2 Feeding values

    my $n = $dd->add($value [, $now]);  # returns the live count after insertion
    $dd->insert($value [, $now]);      # alias for add
    $dd->add_many(\@values [, $now]);   # returns the number added
    $dd->clear;                        # empty every bucket

C<add> adds one finite number (croaks on C<NaN> or infinity) and returns the
count at the insertion time. C<add_many> validates the entire array reference
first, then adds it to one time bucket under a single write lock. Negative values
and zero are supported. An insertion older than the window ending at the
newest stored epoch croaks.

=head2 Querying

    my $v   = $dd->quantile($q [, $now]);  # value at quantile $q in 0 .. 1
    my $med = $dd->median([$now]);        # quantile(0.5)
    $dd->min([$now]); $dd->max([$now]);   # exact smallest / largest value
    $dd->mean([$now]);                    # running mean
    $dd->sum([$now]); $dd->count([$now]); # running sum and exact number of values
    $dd->zero_count([$now]);              # exact-zero values

C<quantile> returns the estimated value at quantile C<$q> (e.g. C<0.99> for the
99th percentile), guaranteed within relative error C<alpha> of the true value; it
returns C<undef> for an empty sketch and croaks if C<$q> is outside C<[0, 1]>.
C<min>, C<max>, and C<count> are B<exact> (tracked separately from the
buckets; a writer crash can turn C<min> and C<max> into estimates, see
L</"CRASH SAFETY">);
C<sum> and C<mean> are double-precision running values subject to
floating-point rounding. C<min>, C<max>, and C<mean> return C<undef> when empty.

Windowed queries include the bucket containing C<$now> and the preceding
C<buckets - 1> epochs still stored in the ring. Epochs start at integer
multiples of the bucket width, so values can expire up to one bucket width
early. Explicit queries can include later samples in the same epoch.
For reads and writes, C<$now> is a nonnegative finite timestamp in seconds and
must fit the epoch range. Omit it or pass C<undef> for Linux C<CLOCK_MONOTONIC>.
Use one time base for the sketch. Clear a writable window before switching
clocks, for example after a reboot. For a frozen copy on another host, query
with explicit timestamps from the source's time base. Cumulative sketches
accept timestamps without applying expiration.

=head2 Merging and introspection

    $dd->merge($other [, $now]);
    $dd->alpha; $dd->gamma; $dd->num_buckets;
    $dd->stats([$now]);

C<merge> requires matching C<alpha>, C<num_buckets>, and time geometry. It
combines live source buckets with the destination at their original epochs,
skipping epochs older than the destination still retains. C<stats> returns the
live summary and lifetime operation count as a hash reference. It also reports
C<window> and C<buckets> for windowed sketches.

=head2 Lifecycle

    $dd->path; $dd->memfd; $dd->sync; $dd->unlink;

C<sync> flushes the mapping to its backing store (a no-op for anonymous and
memfd sketches); C<unlink> removes the backing file (also callable as C<<
Class->unlink($path) >>) and croaks if the removal fails -- except when the
file is already gone, which is what you asked for; it is likewise a no-op when
there is no backing file (anonymous or memfd); C<path> returns the backing
path (C<undef> for anonymous, memfd, or fd-reopened sketches) and C<memfd> the
backing descriptor.

=head1 ACCURACY

For any quantile, the returned value C<e> and the true value C<v> satisfy
C<|e - v| <= alpha * |v|> -- a relative guarantee that holds across the whole
range, so the 99.9th percentile of a heavy tail is as accurate (in relative
terms) as the median. This is the property a fixed-bucket histogram lacks. The
count, minimum, and maximum are exact; the sum and mean are double-precision
running values subject to floating-point rounding. The only approximation is
the per-quantile value, and only for magnitudes inside the representable window;
magnitudes outside it collapse into the extreme bucket and lose accuracy.

=head1 SHARING ACROSS PROCESSES

The sketch lives in a shared mapping, shared the same three ways as the rest
of the family: a B<backing file>, an B<anonymous mapping inherited across
C<fork>>, or a B<memfd> passed to an unrelated process and reopened with C<<
new_from_fd($fd) >>. The descriptor you pass is duplicated
(C<F_DUPFD_CLOEXEC>), so it stays yours to close and closing it does not
disturb the handle. Every process's C<add> feeds the one shared sketch, so a
fleet of workers can each measure part of a workload into a single
distribution.

C<new> and C<new_memfd> create a new segment sparse: pages are allocated as
they are first written, and once the filesystem is full, a write to a page not
yet allocated dies with SIGBUS. Set C<DATA_DDSKETCH_SHARED_SPARSE=0> to
reserve the whole segment at creation, so a full filesystem makes them croak
instead; on tmpfs and memfd that commits the segment's memory at once, and a
memory cgroup too small for it gets an OOM kill rather than a croak.

=head1 FROZEN (READ-ONLY) MODE

A file-backed sketch can be B<frozen> and then shipped to other machines, where
consumers open it B<read-only> and query it with B<no locking at all>.

    # producer: build, freeze, ship the file
    my $dd = Data::DDSketch::Shared->new("/tmp/latency.dd", 0.01);
    $dd->add($_) for @known_latencies;
    $dd->freeze;                  # seal: now immutable, and $dd itself is read-only
    # ... copy /tmp/latency.dd to another host ...

    # consumer (any process, same architecture): read-only, lock-free
    my $ro = Data::DDSketch::Shared->new_readonly("/tmp/latency.dd");
    $ro->quantile(0.99);
    $ro->count;

C<freeze> takes the write lock, marks the sketch B<permanently immutable>
(there is no unfreeze -- rebuild the file to change it), and flushes the seal
to disk. A frozen sketch rejects every mutator (C<add>, C<add_many>, C<merge>,
C<clear>) with a croak, and a read-write reopen (C<< new($path, ...) >>) of a
sealed file is B<refused> -- so a shipped artifact can never be silently
mutated out from under its readers. The current on-disk format is version 2;
version 1 files must be rebuilt. C<freeze> itself is not idempotent: the handle
that seals the file becomes a read-only view of it, so calling C<freeze> on
that handle again croaks.

C<new_readonly($path)> maps the file C<O_RDONLY> / C<PROT_READ> and B<requires it
to be frozen> (it croaks on a file that was never C<freeze>d). Because a sealed
sketch's buckets and geometry are immutable, C<quantile>, C<min>, C<max>,
C<mean>, C<sum>, C<count>, C<zero_count>, and C<stats> read them B<directly,
taking no reader lock> -- the mapping is never written, so a read-only view
works from a read-only file descriptor or a read-only filesystem, and any number
of processes can share one C<PROT_READ> mapping. C<frozen> and C<readonly>
report the two states. Frozen windows still age at query time.

B<Portability.> The on-disk format is native binary (native-endian 64-bit
words), so a frozen file may be copied only between machines of the B<same
architecture>; a wrong-endian file is rejected at open by the magic check.
B<Copy the file to each consumer> -- do not share one file over a network
filesystem: the lock is a Linux futex (process-local to one kernel), and the
"no live writer" contract assumes a static copy. Linux-only; 64-bit Perl.

=head1 SECURITY

Backing files are created with mode C<0600> (owner-only) by default; pass an
explicit octal mode (e.g. C<0660>) after C<$num_buckets> to C<new> for cross-user
sharing. The file is opened with C<O_NOFOLLOW> and C<O_EXCL>, and the header is
validated on attach. Any process granted write access is trusted not to corrupt
the mapping.

=head1 CRASH SAFETY

Mutation is guarded by a futex-based write-preferring rwlock with PID-encoded
ownership and dead-owner recovery. The process that recovers the lock also
repairs what the dead writer left half done: the buckets and C<zero_count> are
authoritative, and C<count> is recounted from them. So an interrupted C<add>
reads as done once its bucket was bumped, and an interrupted C<clear>,
C<add_many> or C<merge> as partly applied. When the recount changes C<count>,
the exact values of C<sum>, C<min> and C<max> are lost: recovery sets C<min>
and C<max> to the representative values of the lowest and highest non-empty
buckets and C<sum> to the bucket-weighted sum of the representatives. Outside
the collapsed end buckets each representative is within C<alpha> of the values
it stands for, so C<sum> can be off by C<alpha> times the sum of the absolute
values, which is large next to a sum of mixed-sign values. An C<add> killed
after its count but before its sum, min and max updates leaves those three
missing that one value, or estimated as above if the sketch was empty.
B<Limitation>: PID reuse is not detected (very unlikely in practice).

Each mutable handle claims a reader slot at its first locked operation; the
mapping has 1024 slots. Dead slots are reclaimed, but when all slots belong to
live processes, an extra handle reads without a slot. Killing that process
during a read can strand its reader count and block writers. A damaged backing
file can strand the slotless count too; if writers hang with no live readers,
recreate the mapping.

An interrupted create is recovered too. A creator killed after the backing
file is sized but before its header is committed leaves a full-size, all-zero
file. C<new> re-initializes such a file automatically, but only when it is
exactly the size the requested geometry needs, is owned by your effective uid,
and is still entirely zero -- a file holding data is never re-initialized. If
the creator got as far as writing part of the header, the file cannot be told
apart from a corrupt one and C<new> croaks with C<incomplete DDSketch file
left by an interrupted create; remove it and retry>. A file left behind by an
interrupted create never held data, so removing it is safe -- but a file whose
header was corrupted after the fact reaches the same croak, so confirm it is
an abandoned create before deleting anything you care about.

B<Disk space.> The backing file is created B<sparse>: C<new> sizes it, but
blocks are allocated only as you write, so a large sketch costs almost
nothing on disk until it is used. The cost of that is a late failure, and how
it reaches you depends on the filesystem. Where blocks are allocated at fault
time -- tmpfs, so C</dev/shm> and many C</tmp> mounts -- a write to a page that
cannot be backed raises C<SIGBUS> and kills the process, because an C<mmap>
store has no way to report C<ENOSPC>. Where allocation is delayed to writeback
(ext4, xfs), the store lands in page cache and the failure appears later: the
write is lost, and C<sync> is what reports it, croaking with the underlying
error. Keep the filesystem sized for the sketch you asked for, and call
C<sync> when you need to know your writes reached disk.

=head1 SEE ALSO

L<Data::Histogram::Shared> (fixed-bucket histogram), the DDSketch paper (Masson,
Rim, Lee, 2019), and the rest of the C<Data::*::Shared> family.

=head1 AUTHOR

vividsnow

=head1 LICENSE

This is free software; you can redistribute it and/or modify it under the same
terms as Perl itself.

=cut
