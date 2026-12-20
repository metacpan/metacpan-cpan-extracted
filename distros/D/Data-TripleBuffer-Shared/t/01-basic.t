use strict;
use warnings;
use Test::More;
use POSIX qw(sysconf _SC_PAGESIZE);
use Time::HiRes qw(clock_gettime CLOCK_MONOTONIC);
use Data::TripleBuffer::Shared;

my $class = 'Data::TripleBuffer::Shared';
my $tb = $class->new(undef, 'f32', [3, 5]);
isa_ok $tb, $class;
is $tb->dtype, 'f32', 'dtype';
is_deeply [$tb->shape], [3, 5], 'row-major shape';
is $tb->slots, 3, 'default slots';
is $tb->keep, 1, 'default keep';
is $tb->itemsize, 4, 'element size';
is $tb->frame_bytes, 60, 'frame size excludes alignment';
is_deeply $tb->stats, {
    slots => 3, keep => 1, dtype => 'f32', shape => [3, 5], itemsize => 4,
    frame_bytes => 60, seq => 0, published => 0, claims_failed => 0,
    recoveries => 0, readers => 0,
}, 'empty stats';
is $tb->path, undef, 'anonymous path';
is $tb->memfd, -1, 'anonymous backing descriptor';
is_deeply [$tb->acquire_latest], [], 'no latest before publication';
is_deeply [$tb->acquire_recent(5)], [], 'no history before publication';
my $started = clock_gettime(CLOCK_MONOTONIC);
is $tb->wait_for_publish(0, 0.01), undef, 'publish wait times out';
cmp_ok clock_gettime(CLOCK_MONOTONIC) - $started, '>=', 0.008, 'publish timeout waits';
is $tb->seq, 0, 'initial sequence';

my $w = $tb->writer_slot;
ok defined $w, 'immediate writer claim';
is $tb->ptr($w) % 64, 0, 'small frame is cache-line aligned';
is $tb->writer_slot, undef, 'one outstanding writer claim';
my $bytes = pack 'f*', 1 .. 15;
is $tb->write($w, $bytes), length($bytes), 'write returns frame size';
is_deeply [$tb->acquire_latest], [], 'unpublished bytes are invisible';
is $tb->publish($w, 1.25), 1, 'first publication';
is $tb->wait_for_publish(0, 0), 1, 'poll returns a newer sequence';
is $tb->wait_for_publish(1, 0), undef, 'poll requires a newer sequence';
my ($slot, $seq, $ts) = $tb->acquire_latest;
is_deeply [$slot, $seq, $ts], [$w, 1, 1.25], 'latest slot, sequence and timestamp';
is $tb->read($slot), $bytes, 'read returns a byte copy';
my $ptr = $tb->ptr($slot);
ok $ptr && $ptr % 64 == 0, 'reader pointer is cache-line aligned';
is unpack('P' . length($bytes), pack('J', $ptr)), $bytes, 'reader pointer addresses frame data';
is_deeply [$tb->acquire_recent(0)], [], 'zero-sized recent request';
my @same = $tb->acquire_recent(900);
is_deeply \@same, [[$slot, 1, 1.25]], 'recent limited to keep';
is $tb->stats->{readers}, 1, 'nested pin reuses the same reader record';
$tb->release($slot);
is $tb->read($slot), $bytes, 'one release leaves the second pin intact';
$tb->release($slot);
is $tb->stats->{readers}, 0, 'last release clears the reader record';

$w = $tb->writer_slot(0);
isnt $w, $slot, 'latest frame is not reclaimed';
$tb->write($w, 'a' x length($bytes));
$tb->abort($w);
is $tb->seq, 1, 'abort leaves the head unchanged';
($slot) = $tb->acquire_latest;
is $tb->read($slot), $bytes, 'abort leaves the published frame intact';
$tb->release($slot);
is $tb->stats->{published}, 1, 'abort does not increment the publish count';
is $tb->stats->{claims_failed}, 1, 'failed claim counted';

sub dies_like {
    my ($code, $pattern, $description) = @_;
    my $ok = eval { $code->(); 1 };
    ok !$ok, $description;
    like $@, $pattern, "$description diagnostic";
}

dies_like sub { $class->new(undef, 'half', [1]) }, qr/unknown dtype/, 'invalid dtype';
dies_like sub { $class->new(undef, 'u8', 4) }, qr/array reference/, 'shape reference required';
dies_like sub { $class->new(undef, 'u8', []) }, qr/dimensions/, 'empty shape';
dies_like sub { $class->new(undef, 'u8', [(1) x 9]) }, qr/dimensions/, 'too many dimensions';
dies_like sub { $class->new(undef, 'u8', [0]) }, qr/dimensions/, 'zero dimension';
dies_like sub { $class->new(undef, 'u8', [-1]) }, qr/integer/, 'negative dimension';
dies_like sub { $class->new(undef, 'u8', [1.5]) }, qr/integer/, 'fractional dimension';
dies_like sub { $class->new(undef, 'f64', [2**39, 2**39]) }, qr/overflow/, 'overflowing geometry';
dies_like sub { $class->new(undef, 'u8', [1], slots => 2) }, qr/slots/, 'too few slots';
dies_like sub { $class->new(undef, 'u8', [1], slots => 65) }, qr/slots/, 'too many slots';
dies_like sub { $class->new(undef, 'u8', [1], keep => 2) }, qr/keep/, 'keep leaves too few slots';
dies_like sub { $class->new(undef, 'u8', [1], keep => 0) }, qr/keep/, 'keep must be positive';
dies_like sub { $class->new(undef, 'u8', [1], mode => 01000) }, qr/file mode/, 'mode out of range';
dies_like sub { $class->new(undef, 'u8', [1], plz => 1) }, qr/unknown option/, 'unknown option';
dies_like sub { $class->new(undef, 'u8', [1], 'slots') }, qr/key\/value/, 'odd option count';
dies_like sub { $class->new("bad\0path", 'u8', [1]) }, qr/null byte/, 'embedded null path';
dies_like sub { $tb->ptr(3) }, qr/out of range/, 'out-of-range slot';
dies_like sub { $tb->ptr(-1) }, qr/integer/, 'negative slot';
dies_like sub { $tb->ptr($slot) }, qr/not claimed or held/, 'no pointer from released slot';
dies_like sub { $tb->read($slot) }, qr/not held/, 'no read outside pin';
dies_like sub { $tb->release($slot) }, qr/not held/, 'duplicate release';
dies_like sub { $tb->write($slot, $bytes) }, qr/not claimed/, 'published frame cannot be written';
dies_like sub { $tb->publish($slot, 2) }, qr/not claimed/, 'publish requires claim';
dies_like sub { $tb->abort($slot) }, qr/not claimed/, 'abort requires claim';
dies_like sub { $tb->writer_slot(-1) }, qr/timeout/, 'negative writer timeout';
dies_like sub { $tb->wait_for_publish('bad', 0) }, qr/sequence/, 'invalid sequence';
dies_like sub { $tb->wait_for_publish(1, 'NaN') }, qr/finite/, 'non-finite timeout';
dies_like sub { my $frame = $tb->acquire_latest }, qr/list context/, 'scalar context cannot leak a pin';
is $tb->stats->{readers}, 0, 'scalar-context acquire left no pin';
dies_like sub { my @frames = $tb->acquire_recent(-1) }, qr/frame count/, 'negative recent count';
dies_like sub { $tb->unlink }, qr/cannot unlink/, 'anonymous unlink';
$w = $tb->writer_slot;
dies_like sub { $tb->write($w, 'short') }, qr/expected 60 bytes/, 'wrong byte count';
dies_like sub { $tb->publish($w, 'Inf') }, qr/finite/, 'non-finite timestamp';
$tb->abort($w);

my $recent = $class->new(undef, 'u8', [4097], slots => 4, keep => 2);
my @pinned;
for my $n (1 .. 4) {
    my $claim = $recent->writer_slot;
    ok defined $claim, "claim frame $n";
    is $recent->ptr($claim) % sysconf(_SC_PAGESIZE), 0, "page-aligned frame $n";
    $recent->write($claim, chr($n) x 4097);
    is $recent->publish($claim, $n + 0.5), $n, "sequence $n";
    my ($pin) = $recent->acquire_latest;
    push @pinned, $pin;
}
is $recent->writer_slot, undef, 'all slots pinned';
$recent->release($pinned[3]);
$recent->release($pinned[2]);
$started = clock_gettime(CLOCK_MONOTONIC);
is $recent->writer_slot(0.01), undef, 'last two publications remain reserved without pins';
cmp_ok clock_gettime(CLOCK_MONOTONIC) - $started, '>=', 0.008, 'writer timeout waits';
is $recent->read($pinned[0]), chr(1) x 4097, 'old pin survives multiple publications';
my @history = $recent->acquire_recent(100);
is_deeply \@history, [[$pinned[3], 4, 4.5], [$pinned[2], 3, 3.5]], 'history is newest first';
$recent->release($_->[0]) for @history;
$recent->release($pinned[0]);
is $recent->writer_slot, $pinned[0], 'only unpinned slot outside the window is reusable';

my $wide = $class->new(undef, 'u8', [1], slots => 64, keep => 62);
my @all;
for my $n (1 .. 64) {
    my $claim = $wide->writer_slot;
    $wide->write($claim, chr($n));
    $wide->publish($claim, $n);
    my ($pin) = $wide->acquire_latest;
    push @all, $pin;
}
is_deeply [sort { $a <=> $b } @all], [0 .. 63], 'each bit in the pin mask maps to its own slot';
my @last = $wide->acquire_recent(64);
is_deeply [map $_->[1], @last], [reverse 3 .. 64], 'all 62 retained sequences are readable';
is $wide->read($all[-1]), chr(64), 'last bit pins the last slot';
$wide->release($_->[0]) for @last;
$wide->release($_) for @all;

done_testing;
