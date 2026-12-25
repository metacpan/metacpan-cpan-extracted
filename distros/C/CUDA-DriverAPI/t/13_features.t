use v5.40;
use Test2::V0;

use FindBin;
use lib "$FindBin::Bin/lib";
use DriverAPITest qw(no_device_reason);
use CUDA::DriverAPI;

my $no_device = no_device_reason();
skip_all $no_device if defined $no_device;

my $dev = CUDA::DriverAPI->device;

subtest 'device attributes and identity' => sub {
    is $dev->attribute('warp_size'), 32;
    is $dev->attribute(10), 32, 'by number';
    my ($major) = $dev->compute_capability;
    is $dev->attribute('compute_capability_major'), $major;

    # The same for every object of the device.
    my $again = CUDA::DriverAPI->device;
    like $dev->uuid,       qr/\A[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\z/, 'uuid: ' . $dev->uuid;
    like $dev->pci_bus_id, qr/\A[0-9a-f]{4,8}:[0-9a-f]{2}:[0-9a-f]{2}\.[0-9a-f]\z/i, 'pci_bus_id: ' . $dev->pci_bus_id;
    is $dev->uuid,       $again->uuid,       'uuid is stable';
    is $dev->pci_bus_id, $again->pci_bus_id, 'pci_bus_id is stable';

    like dies { $dev->attribute('no_such_attribute') }, qr/Unknown device attribute: no_such_attribute/;
    like dies { $dev->attribute(undef) },               qr/A device attribute name is required/;
};

subtest 'context limits' => sub {
    my $old = $dev->limit('printf_fifo_size');
    ok $old > 0, "printf_fifo_size: $old";

    # The driver may round the size up; restore it either way.
    my $new   = eval { $dev->limit(printf_fifo_size => 2 * $old) };
    my $error = $@;
    $dev->limit(printf_fifo_size => $old);
    ok defined $new && $new >= 2 * $old, 'set and return the new value' or diag $error;
    like dies { $dev->limit('no_such_limit') },  qr/Unknown limit: no_such_limit/;
    like dies { $dev->limit(stack_size => -1) }, qr/Invalid limit value: -1/;
};

subtest 'global and constant variables' => sub {
    my $program = $dev->compile(<<'CUDA');
__constant__ float scale[4];
__device__ int counter;
extern "C" __global__ void apply(float *data)
{
    int i = threadIdx.x;
    data[i] *= scale[i];
    atomicAdd(&counter, 1);
}
CUDA
    my $scale = $program->global('scale');
    isa_ok $scale, 'CUDA::DriverAPI::Buffer';
    is $scale->size, 16;
    $scale->write_array([ 1, 2, 3, 4 ], type => 'f32');
    my $counter = $program->global('counter')->fill(0);

    my $data = $dev->buffer(size => 16);
    $data->write_array([ (10) x 4 ], type => 'f32');
    $program->kernel('apply')->launch(grid => 1, block => 4, args => [$data]);
    is $data->read_array(type => 'f32', dims => [4]),    [ 10, 20, 30, 40 ];
    is $counter->read_array(type => 'i32', dims => [1]), [4];

    like dies { $program->global('missing') }, qr/CUDA error at LibraryGetGlobal: CUDA_ERROR_NOT_FOUND/;

    ok $program->release;
    like dies { $scale->read }, qr/The program has already been released/, 'a global lives as long as its program';
    ok !$scale->free, 'freeing a global of released code returns false';
};

subtest 'templates through name expressions' => sub {
    my @names   = ('add<float>', 'add<int>', '&offset');
    my $program = $dev->compile(<<'CUDA', name_expressions => \@names);
template <typename T> __global__ void add(T *data, T value) { data[threadIdx.x] += value; }
__device__ int offset;
CUDA
    my $lowered = $program->lowered_names;
    is [ sort keys %$lowered ], [ sort @names ];
    like $lowered->{'add<float>'}, qr/\A_Z/, 'mangled';

    my $floats = $dev->buffer(size => 8);
    $floats->write_array([ 1, 2 ], type => 'f32');
    $program->kernel('add<float>', signature => [qw(ptr f32)])->launch(grid => 1, block => 2, args => [ $floats, 0.5 ]);
    is $floats->read_array(type => 'f32', dims => [2]), [ 1.5, 2.5 ];

    my $ints = $dev->buffer(size => 8)->fill(0);
    $program->kernel('add<int>')->launch(grid => 1, block => 2, args => [ $ints, [ i32 => 3 ] ]);
    is $ints->read_array(type => 'i32', dims => [2]), [ 3, 3 ];
    is $program->global('offset')->size, 4, 'globals by expression too';

    my $cached = $dev->load($program->image, lowered_names => $lowered);
    ok lives { $cached->kernel('add<int>') }, 'a cached image keeps working with the saved names';

    like dies { $dev->compile('int x;', name_expressions => 'x') }, qr/name_expressions must be an array reference/;
    like dies { $dev->compile('int x;', name_expressions => ['missing<int>']) }, qr/NVRTC error at/;
    like dies { $dev->compile('int x;', name_expressions => [undef]) },          qr/Invalid name expression: undef/;
    like dies { $dev->compile('int x;', name_expressions => ['']) },             qr/Invalid name expression: /;
    like dies { $dev->load($program->image, lowered_names => []) }, qr/lowered_names must be a hash reference/;
};

subtest 'kernel attributes, dynamic shared memory and occupancy' => sub {
    my $program = $dev->compile(<<'CUDA');
extern "C" __global__ void reverse(int *data, int n)
{
    extern __shared__ int tile[];
    int i = threadIdx.x;
    tile[i] = data[i];
    __syncthreads();
    data[i] = tile[n - 1 - i];
}
CUDA
    my $kernel = $program->kernel('reverse', signature => [qw(ptr i32)]);
    ok $kernel->attribute('max_threads_per_block') >= 256;
    ok defined $kernel->attribute('num_regs'), 'num_regs: ' . $kernel->attribute('num_regs');
    like dies { $kernel->attribute('nope') }, qr/Unknown kernel attribute: nope/;

    my $n    = 256;
    my $data = $dev->buffer(size => 4 * $n);
    $data->write_array([ 0 .. $n - 1 ], type => 'i32');
    $kernel->launch(grid => 1, block => $n, shared => 4 * $n, args => [ $data, $n ]);
    is $data->read_array(type => 'i32', dims => [$n]), [ reverse 0 .. $n - 1 ];

    my $blocks = $kernel->max_active_blocks(block => 256, shared => 1024);
    ok $blocks >= 1, "max_active_blocks: $blocks";
    my ($min_grid, $block) = $kernel->suggested_block_size(shared => 0);
    is scalar($kernel->suggested_block_size(shared => 0)), $block,
        'scalar context gives the block size, last in the list';
    ok $block >= 32 && $min_grid >= 1, "suggested_block_size: $block threads, grid of at least $min_grid";
    ok scalar($kernel->suggested_block_size(max_block => 64)) <= 64, 'max_block';
    like dies { $kernel->max_active_blocks(shared => 0) },               qr/block is required/;
    like dies { $kernel->max_active_blocks(block => [ 65536, 65536 ]) }, qr/A block of 4294967296 threads is too large/;
    like dies { $kernel->suggested_block_size(max_block => 5_000_000_000) }, qr/Invalid block size limit: 5000000000/;
    like dies { $kernel->set_attribute(max_dynamic_shared_size_bytes => 3_000_000_000) },
        qr/Invalid attribute value: 3000000000/;

    my $big = 64 * 1024;
    skip_all 'the device has less than 64 KB of shared memory per block'
        if $dev->attribute('max_shared_memory_per_block_optin') < $big;
    like dies { $kernel->launch(grid => 1, block => 1, shared => $big, args => [ $data, 1 ]); $dev->synchronize },
        qr/CUDA_ERROR_INVALID_VALUE/, 'more than 48 KB needs an opt-in';
    is $kernel->max_dynamic_shared($big), $kernel, 'max_dynamic_shared returns the kernel';
    is $kernel->attribute('max_dynamic_shared_size_bytes'), $big;
    is $program->kernel('reverse')->attribute('max_dynamic_shared_size_bytes'), $big,
        'attributes belong to the function, shared by its kernel objects';
    ok lives { $kernel->launch(grid => 1, block => $n, shared => $big, args => [ $data, $n ]); $dev->synchronize },
        'then it launches';
};

subtest 'cooperative launch' => sub {
    skip_all 'the device does not support cooperative launches' unless $dev->attribute('cooperative_launch');
    my $program = $dev->compile(<<'CUDA');
#include <cooperative_groups.h>
namespace cg = cooperative_groups;
extern "C" __global__ void two_phase(int *data, int n)
{
    cg::grid_group grid = cg::this_grid();
    int i = grid.thread_rank();
    if (i < n) data[i] = i;
    grid.sync();
    if (i < n) data[i] = data[n - 1 - i];
}
CUDA
    my $n      = 512;
    my $data   = $dev->buffer(size => 8 * $n);
    my $kernel = $program->kernel('two_phase', signature => [qw(ptr i32)]);
    $kernel->launch(grid => 2, block => 256, cooperative => 1, args => [ $data, $n ]);
    my $result = $data->read_array(type => 'i32', dims => [$n]);
    is $result->[0],        $n - 1;
    is $result->[ $n - 1 ], 0;
};

subtest 'typed fill' => sub {
    my $buffer = $dev->buffer(size => 16);
    is $buffer->fill(1.5, type => 'f32'),               $buffer;
    is $buffer->read_array(type => 'f32', dims => [4]), [ (1.5) x 4 ];
    $buffer->fill(-2, type => 'i16');
    is $buffer->read_array(type => 'i16', dims => [8]), [ (-2) x 8 ];
    $buffer->fill(7, type => 'u8');
    is $buffer->read, "\x07" x 16;
    $buffer->fill(0, type => 'f64');
    is $buffer->read_array(type => 'f64', dims => [2]), [ 0, 0 ], 'an 8-byte zero';

    like dies { $buffer->fill(1.5, type => 'f64') }, qr/fill cannot repeat the 8-byte f64 value 1.5/;
    like dies { $dev->buffer(size => 6)->fill(1, type => 'i32') },
        qr/The buffer of 6 bytes is not a whole number of i32 elements/;
    like dies { $buffer->fill('x', type => 'f32') }, qr/Invalid f32 value: x/;
    like dies { $buffer->fill(1,   type => 'ptr') }, qr/Unknown element type: ptr/;
    like dies { $buffer->fill(1,   type => undef) }, qr/type must be an element type, not undef/;
    like dies { $buffer->slice(2, 8)->fill(1, type => 'f32') },
        qr/Filling f32 values sets 4 bytes at a time, so the buffer must start at a multiple of 4/;
    like dies { $buffer->slice(2, 8)->fill(0, type => 'u64') },
        qr/Filling u64 values sets 4 bytes at a time, so the buffer must start at a multiple of 4/, 'an 8-byte zero';
    like dies { $buffer->fill(undef) }, qr/Invalid byte: undef/;
    is $dev->buffer(size => 0)->fill(1, type => 'f32')->size, 0, 'empty buffers';
    like dies { $buffer->fill(300, type => 'u8') },  qr/Invalid u8 value: 300 \(outside 0\.\.255\)/;
    like dies { $buffer->fill(1.5, type => 'i32') }, qr/Invalid i32 value: 1\.5 \(not an integer\)/;
    like dies { $buffer->fill(-1,  type => 'u64') }, qr/Invalid u64 value: -1 \(negative\)/;
    like dies { $buffer->fill('99999999999999999999', type => 'i64') },
        qr/Invalid i64 value: 99999999999999999999 \(outside -9223372036854775808\.\.9223372036854775807\)/,
        'the range of 64-bit types is checked too';
    like dies { $buffer->fill(1e30, type => 'u64') },
        qr/Invalid u64 value: 1e\+30 \(outside 0\.\.18446744073709551615\)/;
    like dies { $dev->buffer(size => 0)->fill(0, stream => 'x') }, qr/stream must be a CUDA::DriverAPI::Stream/,
        'an empty fill still checks its stream';
};

done_testing;
