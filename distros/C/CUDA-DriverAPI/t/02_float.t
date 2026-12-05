use v5.40;
use Test2::V0;
use FindBin;
use File::Spec;

use CUDA::DriverAPI;

skip_all "CUDA device is not available: $@" unless eval { CUDA::DriverAPI->device };

my $max  = 10;
my $add  = 12.5;
my $path = File::Spec->catfile($FindBin::Bin, qw/ ptx 02_float.ptx /);
my $dev  = CUDA::DriverAPI->device;

my @buffers = map { $dev->buffer(data => pack('f*', 1 .. $max)) } 1 .. 3;
my $add_buf = $dev->buffer(data => pack('f', $add));
my $count   = $dev->buffer(data => pack('i', $max));

subtest 'run with a signature' => sub {
    my $sum = $dev->load_file($path)->kernel('kernel_sum', signature => [ ('ptr') x 5 ]);
    $sum->launch(grid => $max, block => 1, args => [ @buffers, $add_buf, $count ]);

    is [ unpack('f*', $buffers[2]->read) ], [ map { $_ * 2 + $add } 1 .. $max ];
};

done_testing;
