use strict;
use warnings;
use Test::More;
use Config;
use POSIX qw(_exit);
use Scalar::Util qw(weaken);
use Data::Pool::Shared;

ok !exists $INC{'PDL/Core.pm'}, 'loading the pool does not load PDL';
my $probe = Data::Pool::Shared::I64->new(undef, 1);
my $probe_slot = $probe->try_alloc;
unless (Data::Pool::Shared::built_with_pdl()) {
    eval { $probe->slot_pdl($probe_slot) };
    like $@, qr/slot_pdl needs the module built with PDL installed/,
        'the optional build croaks when slot_pdl is called';
    done_testing;
    exit;
}

my ($thread, $ready);
if ($Config{useithreads}) {
    require threads;
    require Thread::Queue;
    $ready = Thread::Queue->new;
    $thread = threads->create(sub {
        $ready->dequeue;
        my $pool = Data::Pool::Shared::I64->new(undef, 1);
        my $idx = $pool->try_alloc;
        $pool->set($idx, 19);
        my $view = $pool->slot_pdl($idx);
        return [!!exists $INC{'PDL/Core.pm'}, $view->at(0)];
    });
}

my $view = eval { $probe->slot_pdl($probe_slot) };
my $error = $@;
$ready->enqueue(1) if $ready;
if ($error) {
    $thread->join if $thread;
    die $error;
}
isa_ok $view, 'PDL', 'slot_pdl loads PDL on first use';
undef $view;

SKIP: {
    skip 'requires a Perl built with ithreads', 1 unless $thread;
    is_deeply $thread->join, [1, 19], 'a second interpreter loads PDL after Core was cached';
}

for my $case (
    [I64 => longlong => -9_000_000_001],
    [I32 => long => -1_234_567],
    [F64 => double => 1.25],
) {
    my ($variant, $type, $value) = @$case;
    my $class = "Data::Pool::Shared::$variant";
    my $pool = $class->new(undef, 2, align => 64, meta_size => 3);
    $pool->alloc_n(2, 0);
    $pool->set(1, $value);
    $pool->set_meta(1, 'tag');
    my $piddle = $pool->slot_pdl(1);
    is '' . $piddle->type, $type, "$variant uses the matching PDL type";
    is_deeply [$piddle->dims], [1], "$variant exposes one element";
    is $piddle->at(0), $value, "$variant reads an existing payload";
    $piddle += 2;
    is $pool->get(1), $value + 2, "$variant in-place arithmetic writes through";
    $pool->set(1, $value - 3);
    is $piddle->at(0), $value - 3, "$variant view sees subsequent XS writes";
    is $pool->meta(1), 'tag', "$variant view leaves metadata intact";
    undef $piddle;
    is $pool->get(1), $value - 3, "$variant survives view destruction";
}

my $pool = Data::Pool::Shared->new_memfd('pdl', 2, 35, align => 64);
my ($unused, $idx) = @{ $pool->alloc_n(2, 0) };
$pool->free($unused);
$pool->set($idx, pack('d4a3', 1, 2, 3, 4, 'end'));
my $piddle = $pool->slot_pdl($idx, 'double', 2, 2);
is_deeply [$piddle->dims], [2, 2], 'raw view uses the requested dimensions';
is $piddle->at(1, 0), 2, 'raw view uses PDL axis order';
is ${ $piddle->get_dataref }, pack('d4', 1, 2, 3, 4), 'get_dataref returns the full byte image';
$piddle .= $piddle * 2;
is $pool->get($idx), pack('d4a3', 2, 4, 6, 8, 'end'), 'raw write leaves unused bytes intact';
$piddle->update_data_from(pack('d4', 4, 6, 8, 10));
is $pool->get($idx), pack('d4a3', 4, 6, 8, 10, 'end'), 'update_data_from writes through to the pool';

my $pid = fork;
die "fork: $!" unless defined $pid;
if ($pid == 0) {
    _exit(1) unless $piddle->at(1, 1) == 10;
    my $child = Data::Pool::Shared->new_from_fd($pool->memfd);
    my $child_view = $child->slot_pdl($idx, 'double', 2, 2);
    $child_view->set(1, 0, 12);
    $child_view += 1;
    _exit(0);
}
waitpid($pid, 0);
is $?, 0, 'child reads inherited view and writes through its own mapping';
is $piddle->at(1, 0), 13, 'parent view sees child write';
is $pool->get($idx), pack('d4a3', 5, 13, 9, 11, 'end'), 'parent pool sees child write';

for my $case (
    [[$idx],                          qr/require a PDL type name and dimensions/],
    [[$idx, 'bogus', 1],              qr/unknown PDL type/],
    [[$idx, 'double', 2, 3],          qr/dimensions exceed elem_size/],
    [[$idx, 'double', '9223372036854775808', 4], qr/dimensions exceed elem_size/],
    [[$idx, 'double', 1.5],           qr/dimensions must be positive integers/],
    [[$idx, 'double', 0],             qr/dimensions must be positive integers/],
    [[$unused, 'double', 1],          qr/not allocated/],
    [[2, 'double', 1],                qr/out of range/],
) {
    my ($args, $error) = @$case;
    eval { $pool->slot_pdl(@$args) };
    like $@, $error, 'slot_pdl rejects invalid arguments';
}
my $raw = Data::Pool::Shared->new(undef, 2, 9);
$raw->alloc_n(2, 0);
eval { $raw->slot_pdl(1, 'double', 1) };
like $@, qr/misaligned/, 'raw view rejects misaligned payloads';
eval { $probe->slot_pdl($probe_slot, 'longlong', 1) };
like $@, qr/take only the slot index/, 'typed view rejects raw-style arguments';
my $str = Data::Pool::Shared::Str->new(undef, 1, 5);
eval { $str->slot_pdl($str->try_alloc) };
like $@, qr/unsupported pool variant/, 'Str slot is rejected';

my $weak = $pool;
weaken($weak);
undef $pool;
ok defined $weak, 'view pins the original pool object';
$piddle .= 21;
is_deeply [$piddle->list], [21, 21, 21, 21], 'view stays writable after dropping the pool';
is $weak->get($idx), pack('d4a3', (21) x 4, 'end'), 'writes still land in the original mapping';
undef $piddle;
ok !defined $weak, 'last view releases the mapping owner';

done_testing;
