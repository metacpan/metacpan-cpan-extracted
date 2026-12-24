use v5.40;
use Test2::V0;
use File::Temp qw(tempfile);

use FindBin;
use lib "$FindBin::Bin/lib";
use DriverAPITest qw(no_device_reason);
use CUDA::DriverAPI;

my $no_device = no_device_reason();
skip_all $no_device if defined $no_device;

my $dev = CUDA::DriverAPI->device;

my $source = <<'CUDA';
extern "C" __global__ void scale(float factor, float *data, int n)
{
    int i = blockIdx.x * blockDim.x + threadIdx.x;
    if (i < n) {
        data[i] *= factor;
    }
}
CUDA

subtest 'compile and run' => sub {
    my $program = $dev->compile($source);
    isa_ok $program, 'CUDA::DriverAPI::Program';
    is $program->log,    '';
    is $program->device, $dev;

    my $n      = 100;
    my $data   = $dev->buffer(data => pack('f*', 1 .. $n));
    my $kernel = $program->kernel('scale');
    isa_ok $kernel, 'CUDA::DriverAPI::Kernel';
    is $kernel->name,    'scale';
    is $kernel->program, $program;
    $kernel->launch(grid => 1, block => 128, args => [ [ f32 => 0.5 ], $data, [ i32 => $n ] ]);

    is [ unpack('f*', $data->read) ], [ map { $_ / 2 } 1 .. $n ];
};

subtest 'compiled for the device architecture by default' => sub {
    my ($major, $minor) = $dev->compute_capability;
    my $program = $dev->compile($source);

    # A cubin is an ELF file; PTX is text.
    is substr($program->image, 0, 4), "\x7fELF", 'cubin';
    like $dev->_default_arch, qr/\A--gpu-architecture=(?:sm|compute)_\d+\z/;
    note "compute capability $major.$minor: " . $dev->_default_arch;
};

subtest 'options' => sub {
    my $program = $dev->compile(
        "#ifndef FACTOR\n#error FACTOR\n#endif\n$source",
        name    => 'scale.cu',
        options => [ '-DFACTOR=1', '-std=c++20', '--gpu-architecture=compute_75' ],
    );
    like $program->image, qr/\.version \d+\.\d+/, 'a virtual architecture yields PTX';

    my $data = $dev->buffer(data => pack('f', 3));
    $program->kernel('scale')->launch(grid => 1, block => 1, args => [ [ f32 => 2 ], $data, [ i32 => 1 ] ]);
    is unpack('f', $data->read), 6;

    like dies { $dev->compile($source, options => '-std=c++20') }, qr/options must be an array reference/;
    like dies { $dev->compile($source, arch    => 'sm_89') },      qr/Unknown argument: arch/;
};

subtest 'the image can be saved and run from a file' => sub {
    my ($fh, $file) = tempfile(SUFFIX => '.cubin', UNLINK => 1);
    binmode $fh;
    print {$fh} $dev->compile($source)->image;
    close $fh;

    my $data = $dev->buffer(data => pack('f', 5));
    $dev->load_file($file)
        ->kernel('scale')
        ->launch(grid => 1, block => 1, args => [ [ f32 => 3 ], $data, [ i32 => 1 ] ]);
    is unpack('f', $data->read), 15;
};

subtest 'compile errors carry the log' => sub {
    my $error = dies { $dev->compile("__global__ void broken() { undefined_symbol; }", name => 'broken.cu') };
    isa_ok $error, 'CUDA::DriverAPI::Error';
    is $error->kind, 'NVRTC';
    is $error->name, 'NVRTC_ERROR_COMPILATION';
    like $error->log, qr/broken\.cu.*undefined_symbol/s;
    like "$error",    qr/\ANVRTC error at CompileProgram: NVRTC_ERROR_COMPILATION \(6\)\n.*undefined_symbol/s;
};

subtest 'toolkit headers are found without options' => sub {
    my $program = $dev->compile(<<'CUDA');
#include <cuda_fp16.h>
#include <cuda/std/cstdint>
extern "C" __global__ void halve(float *data, int n)
{
    int i = blockIdx.x * blockDim.x + threadIdx.x;
    if (i < n) {
        cuda::std::int32_t unused = 0;
        data[i] = __half2float(__float2half(data[i]) * __float2half(0.5f)) + unused;
    }
}
CUDA
    my $data = $dev->buffer(data => pack('f*', 2, 4, 6));
    $program->kernel('halve')->launch(grid => 1, block => 32, args => [ $data, [ i32 => 3 ] ]);
    is [ unpack('f*', $data->read) ], [ 1, 2, 3 ];
};

subtest 'warnings are kept in the log' => sub {
    my $program = $dev->compile(qq{#warning "kept in the log"\nextern "C" __global__ void k() {}\n});
    like $program->log, qr/kept in the log/;
};

subtest 'unloaded when it and its kernels go out of scope' => sub {
    my ($key, $kernel);
    {
        my $program = $dev->compile($source);
        $key    = $program->{key};
        $kernel = $program->kernel('scale');
        ok exists $dev->{libraries}{$key};
    }
    ok exists $dev->{libraries}{$key}, 'a kernel keeps its program loaded';
    undef $kernel;
    ok !exists $dev->{libraries}{$key};
};

subtest 'destroy unloads programs that are still alive' => sub {
    my $scoped  = CUDA::DriverAPI->device;
    my $program = $scoped->compile($source);

    ok $scoped->destroy;
    ok lives { undef $program }, 'releasing afterwards is a no-op';
};

subtest 'buffers from another object for the same device work' => sub {
    my $other  = CUDA::DriverAPI->device($dev->ordinal);
    my $kernel = $dev->compile($source)->kernel('scale');
    my $buffer = $other->buffer(data => pack('f', 2));
    $kernel->launch(grid => 1, block => 1, args => [ [ f32 => 3 ], $buffer, [ i32 => 1 ] ]);
    is unpack('f', $buffer->read), 6, 'they share the primary context';

    skip_all 'a second device is needed to see buffers refused' unless CUDA::DriverAPI->device_count > 1;
    my $second = CUDA::DriverAPI->device(1)->buffer(size => 4);
    like dies { $kernel->launch(grid => 1, block => 1, args => [ [ f32 => 1 ], $second, [ i32 => 1 ] ]) },
        qr/The buffer belongs to device 1, not 0/;
};

done_testing;
