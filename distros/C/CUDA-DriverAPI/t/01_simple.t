use v5.40;
use Test2::V0;
use FindBin;
use File::Spec;

use lib "$FindBin::Bin/lib";
use DriverAPITest qw(no_device_reason);
use CUDA::DriverAPI;

my $no_device = no_device_reason();
skip_all $no_device if defined $no_device;

my $max  = 10;
my $path = File::Spec->catfile($FindBin::Bin, qw/ ptx 01_simple.ptx /);
my $dev  = CUDA::DriverAPI->device;

my @buffers = map { $dev->buffer(data => pack('f*', 1 .. $max)) } 1 .. 3;
my $count   = $dev->buffer(data => pack('i', $max));

subtest 'run a kernel from a PTX file' => sub {
    my $program = $dev->load_file($path);
    isa_ok $program, 'CUDA::DriverAPI::Program';
    is $program->image, undef, 'no image for a file';

    $program->kernel('kernel_sum')->launch(grid => $max, block => 1, args => [ @buffers, $count ]);
    is [ unpack('f*', $buffers[2]->read) ], [ map { $_ * 2 } 1 .. $max ];
};

subtest 'kernels can be launched again' => sub {
    my $kernel = $dev->load_file($path)->kernel('kernel_sum');
    $buffers[2]->fill;
    $kernel->launch(grid => [$max], block => [1], args => [ @buffers, $count ]) for 1 .. 2;
    is [ unpack('f*', $buffers[2]->read) ], [ map { $_ * 2 } 1 .. $max ];
};

subtest 'missing files' => sub {
    like dies { $dev->load_file(File::Spec->catfile($FindBin::Bin, 'no_such.ptx')) }, qr/No such file: .*no_such\.ptx/;
};

subtest 'run with a signature' => sub {
    my $add     = 12.5;
    my $add_buf = $dev->buffer(data => pack('f', $add));
    my @floats  = map { $dev->buffer(data => pack('f*', 1 .. $max)) } 1 .. 3;
    my $sum     = $dev->load_file(File::Spec->catfile($FindBin::Bin, qw/ ptx 02_float.ptx /))
        ->kernel('kernel_sum', signature => [ ('ptr') x 5 ]);
    $sum->launch(grid => $max, block => 1, args => [ @floats, $add_buf, $count ]);

    is [ unpack('f*', $floats[2]->read) ], [ map { $_ * 2 + $add } 1 .. $max ];
};

done_testing;
