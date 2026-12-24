use v5.40;
use Test2::V0;
use Config;
use Scalar::Util qw(blessed);
use FindBin;
use File::Spec;

use lib "$FindBin::Bin/lib";
use DriverAPITest qw(no_device_reason);
use CUDA::DriverAPI;

my $no_device = no_device_reason();
skip_all $no_device if defined $no_device;

my $path = File::Spec->catfile($FindBin::Bin, qw/ ptx 01_simple.ptx /);

my @warnings;
local $SIG{__WARN__} = sub { push @warnings, @_ };

subtest 'errors from the driver are exception objects' => sub {
    my $dev     = CUDA::DriverAPI->device;
    my $program = $dev->load_file($path);

    my $error = dies { $program->kernel('no_such_kernel') };
    isa_ok $error, 'CUDA::DriverAPI::Error';
    is $error->kind, 'CUDA';
    is $error->call, 'LibraryGetKernel';
    is $error->name, 'CUDA_ERROR_NOT_FOUND';
    is $error->code, 500;
    like $error->description, qr/not found/, 'description';
    is $error->log, undef;
    like $error->message, qr/\ACUDA error at LibraryGetKernel: CUDA_ERROR_NOT_FOUND \(500\)/, 'message';
    like "$error", qr/\A\Q${\ $error->message }\E at \Q${\ __FILE__ }\E line \d+\.\n\z/,
        'stringifies with the caller\'s file and line';
    ok $error ? 1 : 0, 'true in boolean context';
};

subtest 'destroy' => sub {
    my $dev    = CUDA::DriverAPI->device;
    my $buffer = $dev->buffer(size => 16);

    ok $dev->destroy;
    ok !$dev->destroy, 'second destroy is a no-op';
    like dies { $dev->buffer(size => 16) }, qr/The device has already been destroyed/;
    like dies { $buffer->read },            qr/The buffer has already been freed/;
};

subtest 'invalid device' => sub {
    like dies { CUDA::DriverAPI->device(9999) }, qr/CUDA error at DeviceGet: CUDA_ERROR_INVALID_DEVICE/;
    like dies { CUDA::DriverAPI->device(-1) },   qr/Invalid device ordinal: -1/;
    like dies { CUDA::DriverAPI->device('x') },  qr/Invalid device ordinal: x/;
};

subtest 'objects are not cloned into ithreads' => sub {
    skip_all 'perl is built without ithreads' unless $Config{useithreads};
    require threads;

    my $dev    = CUDA::DriverAPI->device;
    my $buffer = $dev->buffer(data => 'x' x 16);

    # CLONE_SKIP turns the clone into an unblessed placeholder, so no DESTROY runs there.
    my $seen = threads->create(
        sub {
            join ',', map { blessed($_) // 'unblessed' } $dev, $buffer;
        }
    )->join;

    is $seen, 'unblessed,unblessed';
    is $buffer->read, 'x' x 16, 'the parent still owns its allocation';
};

subtest 'argument errors from C are reported at the caller' => sub {
    my $buffer = CUDA::DriverAPI->device->buffer(size => 16);
    my $file   = __FILE__;
    like dies { $buffer->write_array([ [ 1, 2 ], [ 3, 4 ] ], type => 'f32', rank => 1) },
        qr/is a reference, not a number at \Q$file\E line \d+\.\n\z/;
};

is \@warnings, [], 'no warnings, including from DESTROY';

done_testing;
