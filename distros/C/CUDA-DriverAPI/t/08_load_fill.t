use v5.40;
use Test2::V0;

use FindBin;
use lib "$FindBin::Bin/lib";
use DriverAPITest qw(no_device_reason);
use CUDA::DriverAPI;

my $no_device = no_device_reason();
skip_all $no_device if defined $no_device;

my $dev = CUDA::DriverAPI->device;

my $source = <<'CUDA';
extern "C" __global__ void add_one(int *data, int n)
{
    int i = blockIdx.x * blockDim.x + threadIdx.x;
    if (i < n) data[i] += 1;
}
CUDA

subtest 'fill' => sub {
    my $buffer = $dev->buffer(data => 'x' x 16);

    is $buffer->fill,            $buffer,   'returns the buffer';
    is $buffer->read,            "\0" x 16, 'zero by default';
    is $buffer->fill(255)->read, "\xff" x 16;

    like dies { $buffer->fill(256) }, qr/Invalid byte: 256/;
    like dies { $buffer->fill(-1) },  qr/Invalid byte: -1/;
};

subtest 'fill is ordered with kernels' => sub {
    my $add_one =
        $dev->compile($source)->kernel('add_one', signature => [qw(ptr i32)])->configure(grid => 1, block => 64);
    my $buffer = $dev->buffer(size => 4 * 64);

    $buffer->fill;
    $add_one->($buffer, 64);
    $buffer->fill;
    $add_one->($buffer, 64);
    is $buffer->read_array(type => 'i32', dims => [64]), [ (1) x 64 ];
};

subtest 'compute_capability' => sub {
    my ($major, $minor) = $dev->compute_capability;
    like $major, qr/\A[1-9][0-9]*\z/;
    like $minor, qr/\A[0-9]+\z/;
};

subtest 'load a cached image in another device object' => sub {
    my $image = $dev->compile($source)->image;

    my $other   = CUDA::DriverAPI->device;
    my $program = $other->load($image);
    isa_ok $program, 'CUDA::DriverAPI::Program';
    is $program->log,   '';
    is $program->image, $image;

    my $buffer = $other->buffer(size => 16)->fill;
    $program->kernel('add_one')->launch(grid => 1, block => 4, args => [ $buffer, [ i32 => 4 ] ]);
    is $buffer->read_array(type => 'i32', dims => [4]), [ 1, 1, 1, 1 ];
};

subtest 'load PTX' => sub {
    my $ptx     = $dev->compile($source, options => ['--gpu-architecture=compute_75'])->image;
    my $program = $dev->load($ptx);

    my $buffer = $dev->buffer(size => 4)->fill;
    $program->kernel('add_one')->launch(grid => 1, block => 1, args => [ $buffer, [ i32 => 1 ] ]);
    is $buffer->read_array(type => 'i32', dims => [1]), [1];
};

subtest 'invalid image' => sub {

    # The driver loads code lazily, so a broken image is reported when its
    # first kernel is looked up.
    like dies { $dev->load('not an image')->kernel('add_one') }, qr/CUDA error at Library\w+: CUDA_ERROR_INVALID_IMAGE/;
    like dies { $dev->load('') },                                qr/The image is empty/;
};

subtest 'PTX newer than the driver comes with a hint' => sub {
    my $ptx = ".version 99.0\n.target sm_50\n.address_size 64\n\n.visible .entry k()\n{\n\tret;\n}\n\0";
    like dies { $dev->load($ptx)->kernel('k') },
        qr/CUDA_ERROR_UNSUPPORTED_PTX_VERSION .* Hint: the PTX needs a newer driver/;
};

done_testing;
