#!/usr/bin/env perl
# y = a * x + y on the GPU: compile a kernel, move data, launch, read back.
#
#   perl -Mblib eg/axpy.pl [n]
use v5.40;
use Scalar::Util ();
use CUDA::DriverAPI;

my $n = (shift // 1_000_000) =~ tr/_//dr;    # 1e6 and 1_000_000 work too

# The kernel indexes with int: the last block must not pass 2**31-1.
die "usage: $0 [n], with n an integer from 1 to 2**31-256\n"
    unless Scalar::Util::looks_like_number($n) && $n >= 1 && $n <= 2**31 - 256 && $n == int $n;
$n = int $n;

my $dev     = CUDA::DriverAPI->device;
my $program = $dev->compile(<<'CUDA');
extern "C" __global__ void axpy(float a, const float *x, float *y, int n)
{
    int i = blockIdx.x * blockDim.x + threadIdx.x;
    if (i < n) {
        y[i] = a * x[i] + y[i];
    }
}
CUDA

my $x = $dev->buffer(size => 4 * $n);
my $y = $dev->buffer(size => 4 * $n);
$x->write_array([ 1 .. $n ],  type => 'f32');
$y->write_array([ (1) x $n ], type => 'f32');

my $threads = 256;
my $axpy    = $program->kernel('axpy', signature => [qw(f32 ptr ptr i32)]);
$axpy->launch(
    grid  => [ int(($n + $threads - 1) / $threads) ],
    block => [$threads],
    args  => [ 2, $x, $y, $n ],
);

my $result = $y->read_array(type => 'f32', dims => [$n]);
say "y[0] = $result->[0], y[-1] = $result->[-1]";    # 2 * x + 1
