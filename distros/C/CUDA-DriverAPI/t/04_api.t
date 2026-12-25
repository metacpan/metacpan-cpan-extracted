use v5.40;
use Test2::V0;
use FindBin;
use File::Spec;

use lib "$FindBin::Bin/lib";
use DriverAPITest qw(no_device_reason);
use CUDA::DriverAPI;

my $no_device = no_device_reason();
skip_all $no_device if defined $no_device;

my $path   = File::Spec->catfile($FindBin::Bin, qw/ ptx 03_scalar.ptx /);
my $n      = 1000;
my $dev    = CUDA::DriverAPI->device;
my $axpy   = $dev->load_file($path)->kernel('kernel_axpy');
my %config = (grid => [ int(($n + 255) / 256) ], block => [256]);

sub fresh_xy () {
    my $x = $dev->buffer(size => 4 * $n);
    my $y = $dev->buffer(size => 4 * $n);
    $x->write_array([ 1 .. $n ],  type => 'f32');
    $y->write_array([ (1) x $n ], type => 'f32');
    return ($x, $y);
}

subtest 'class methods' => sub {
    my $count = CUDA::DriverAPI->device_count;
    ok $dev->ordinal < $count, "the device is one of the $count";

    # The driver and NVRTC versions are major.minor numbers, in list context.
    my ($major, $minor) = CUDA::DriverAPI->driver_version;
    like "$major.$minor", qr/\A[0-9]+\.[0-9]+\z/, 'driver_version';
    ok $major >= 12, "driver_version $major.$minor is CUDA 12 or later";
    my ($nv_major, $nv_minor) = CUDA::DriverAPI->nvrtc_version;
    like "$nv_major.$nv_minor", qr/\A[0-9]+\.[0-9]+\z/, 'nvrtc_version';
    ok $nv_major >= 12, "nvrtc_version $nv_major.$nv_minor is CUDA 12 or later";
};

subtest 'device queries' => sub {
    is $dev->ordinal, 0;
    like $dev->name, qr/\S/, 'name: ' . $dev->name;
    my ($free, $total) = $dev->memory_info;
    is $total, $dev->total_memory, 'memory_info total matches total_memory';
    ok $free > 0 && $free <= $total, "free $free of $total bytes";
};

subtest 'grid limits are those of the device' => sub {

    # n = 0 makes every thread return at once, so only the launch limits count.
    my ($x, $y) = fresh_xy();
    my @args = ([ f32 => 2 ], $x, $y, [ i32 => 0 ]);
    my ($max_y, $max_z) = map { $dev->attribute("max_grid_dim_$_") } qw(y z);
    for my $grid ([ 65536, $max_y ], [ 1, 1, $max_z ], [ 1 << 20 ]) {
        ok lives { $axpy->launch(grid => $grid, block => 1, args => \@args); $dev->synchronize },
            "grid @$grid is allowed";
    }
    for my $grid ([ 1, $max_y + 1 ], [ 1, 1, $max_z + 1 ], [ 1, 4294967295 ]) {
        my $error = dies { $axpy->launch(grid => $grid, block => 1, args => \@args); $dev->synchronize };
        isa_ok $error, ['CUDA::DriverAPI::Error'], "grid @$grid";
        is $error->name, 'CUDA_ERROR_INVALID_VALUE', "grid @$grid is refused by the driver";
    }
    is $y->read_array(type => 'f32', dims => [$n]), [ (1) x $n ], 'and nothing ran';
    ok lives { $axpy->launch(%config, args => [ [ f32 => 2 ], $x, $y, [ i32 => $n ] ]); $dev->synchronize },
        'the device still works';
};

subtest 'typed arguments and asynchronous launches' => sub {
    my ($x, $y) = fresh_xy();

    # y = 2x + y, three times; launches queue up without waiting.
    $axpy->launch(%config, args => [ [ f32 => 2 ], $x, $y, [ i32 => $n ] ]) for 1 .. 3;
    $dev->synchronize;

    is $y->read_array(type => 'f32', dims => [$n]), [ map { 6 * $_ + 1 } 1 .. $n ];
};

subtest 'a signature takes plain values' => sub {
    my ($x, $y) = fresh_xy();
    my $kernel = $dev->load_file($path)->kernel('kernel_axpy', signature => [qw(f32 ptr ptr i32)]);
    is $kernel->signature, [qw(f32 ptr ptr i32)];

    $kernel->launch(%config, args => [ 2, $x, $y, $n ]);
    $kernel->launch(%config, args => [ [ f32 => 1 ], $x->ptr, [ ptr => $y ], [ i32 => $n ] ]);
    is $y->read_array(type => 'f32', dims => [$n]), [ map { 3 * $_ + 1 } 1 .. $n ],
        'matching pairs and raw pointers work too';

    like dies { $kernel->launch(%config, args => [ 2, $x, $y ]) }, qr/Kernel kernel_axpy takes 4 arguments, got 3/;
    like dies { $kernel->launch(%config, args => [ [ f64 => 2 ], $x, $y, $n ]) },
        qr/Argument 0 of kernel_axpy must be a f32 value or \[f32 => value\]/;
    like dies { $kernel->launch(%config, args => [ 'abc', $x, $y, $n ]) },
        qr/Argument 0 of kernel_axpy must be a f32 value, got abc \(not a number\)/;
    like dies { $kernel->launch(%config, args => [ 2, $x, $y, 2.5 ]) },
        qr/Argument 3 of kernel_axpy must be a i32 value, got 2.5 \(not an integer\)/;
    like dies { $kernel->launch(%config, args => [ 2, $x, $y, 3_000_000_000 ]) },
        qr/Argument 3 of kernel_axpy must be a i32 value, got 3000000000 \(outside -2147483648..2147483647\)/;
    like dies { $kernel->launch(%config, args => [ 2, 'abc', $y, $n ]) },
        qr/Argument 1 of kernel_axpy must be a buffer or a device pointer/;
    like dies { $kernel->launch(%config, args => [ 2, '18446744073709551616', $y, $n ]) },
        qr/Argument 1 of kernel_axpy must be a buffer or a device pointer/, 'a pointer beyond 64 bits';
    like dies { $axpy->launch(%config, args => [ [ i64 => '9223372036854775808' ] ]) },
        qr/Argument 0 of kernel_axpy must be a i64 value, got 9223372036854775808 \(outside/,
        'the range of 64-bit arguments is checked';
};

subtest 'configure returns a reusable launcher' => sub {
    my ($x, $y) = fresh_xy();
    my $launch = $dev->load_file($path)->kernel('kernel_axpy', signature => [qw(f32 ptr ptr i32)])->configure(%config);
    is ref $launch, 'CODE';

    $launch->(1, $x, $y, $n) for 1 .. 2;
    is $y->read_array(type => 'f32', dims => [$n]), [ map { 2 * $_ + 1 } 1 .. $n ];

    like dies { $axpy->configure(%config, args => []) }, qr/Unknown launch option: args/;
};

subtest 'untyped arguments must say their type' => sub {
    my ($x, $y) = fresh_xy();
    like dies { $axpy->launch(%config, args => [ 2, $x, $y, [ i32 => $n ] ]) },
        qr/Argument 0 of kernel_axpy has no type: pass a buffer or \[type => value\], or give the kernel a signature/;
    like dies { $axpy->launch(%config, args => [ [ f16 => 1 ] ]) }, qr/Unknown type of argument 0 of kernel_axpy: f16/;
    like dies { $axpy->launch(%config, args => [ [ i32 => [1] ] ]) },
        qr/Argument 0 of kernel_axpy must be a i32 value, got ARRAY\(0x[0-9a-f]+\) \(not a number\)/;
    like dies { $axpy->launch(%config, args => [ ['f32'] ]) }, qr/Argument 0 of kernel_axpy has no type/;
    like dies { $axpy->launch(%config, args => [ {} ]) },      qr/Argument 0 of kernel_axpy has no type/;
    like dies { $axpy->launch(%config, args => {}) },          qr/args must be an array reference/;

    my $freed = $dev->buffer(size => 4);
    $freed->free;
    like dies { $axpy->launch(%config, args => [ [ f32 => 1 ], [ ptr => $freed ], $y, [ i32 => 1 ] ]) },
        qr/The buffer has already been freed/, '[ptr => $buffer] is checked like a plain buffer';
};

subtest 'bytes arguments pass packed structs' => sub {
    my $program = $dev->compile(<<'CUDA');
struct pair { int a; float b; };
extern "C" __global__ void store(pair p, float *out) { out[0] = p.a + p.b; }
CUDA
    my $out = $dev->buffer(size => 4);
    $program->kernel('store')->launch(grid => 1, block => 1, args => [ [ bytes => pack('l f', 2, 0.5) ], $out ]);
    is unpack('f', $out->read), 2.5;

    $program->kernel('store', signature => [qw(bytes ptr)])
        ->launch(grid => 1, block => 1, args => [ pack('l f', 4, 0.25), $out ]);
    is unpack('f', $out->read), 4.25;

    like dies {
        $program->kernel('store', signature => [qw(bytes ptr)])
            ->launch(grid => 1, block => 1, args => [ "\x{3042}", $out ])
    }, qr/Argument 0 of store must be a byte string/;
};

subtest 'signatures are checked' => sub {
    my $program = $dev->load_file($path);
    like dies { $program->kernel('kernel_axpy', signature => 'f32') },
        qr/signature must be an array reference of argument types/;
    like dies { $program->kernel('kernel_axpy', signature => [qw(f32 ptr ptr f16)]) },
        qr/Unknown argument type in signature: f16/;
    like dies { $program->kernel('kernel_axpy', unknown => 1) }, qr/Unknown argument: unknown/;
};

subtest 'signatures are checked against the kernel' => sub {

    # cuFuncGetParamInfo needs a CUDA 12.4 driver; older ones launch unchecked.
    skip_all 'the driver cannot report kernel parameters' unless $axpy->{sizes};
    my $program = $dev->load_file($path);
    like dies { $program->kernel('kernel_axpy', signature => [qw(f32 ptr ptr)]) },
        qr/Kernel kernel_axpy takes 4 arguments, the signature lists 3/;
    like dies { $program->kernel('kernel_axpy', signature => [qw(f64 ptr ptr i32)]) },
        qr/Argument 0 of kernel_axpy is 4 bytes, the signature says f64 \(8 bytes\)/;
};

subtest 'launch options are checked' => sub {
    my ($x, $y) = fresh_xy();
    my @args = (args => [ [ f32 => 2 ], $x, $y, [ i32 => 1 ] ]);

    for my $bad (0, -1, 4294967296, 1.5, 'x', undef) {
        like dies { $axpy->launch(grid => 1, block => [ 1, $bad ], @args) },
            qr/Invalid block size: @{[ $bad \/\/ 'undef' ]}/;
    }
    like dies { $axpy->launch(block => 1, @args) },                         qr/grid is required/;
    like dies { $axpy->launch(grid => 1, @args) },                          qr/block is required/;
    like dies { $axpy->launch(grid => [ 1, 1, 1, 1 ], block => 1, @args) }, qr/grid must have 1 to 3 sizes/;
    like dies { $axpy->launch(grid => [], block => 1, @args) },             qr/grid must have 1 to 3 sizes/;
    like dies { $axpy->launch(grid => {}, block => 1, @args) }, qr/grid must be a number or an array reference/;
    like dies { $axpy->launch(grid => 1, block => 1, shared => -1, @args) }, qr/Invalid shared memory size: -1/;
    like dies { $axpy->launch(grid => 1, block => 1, stream => 1, @args) },
        qr/stream must be a CUDA::DriverAPI::Stream/;
    like dies { $axpy->launch(grid => 1, block => 1, queue => 1, @args) }, qr/Unknown launch option: queue/;
    like dies { $axpy->launch(grid => 1, block => 2048, @args) },
        qr/CUDA error at LaunchKernel: CUDA_ERROR_INVALID_VALUE/, 'the driver checks the limits';
};

done_testing;
