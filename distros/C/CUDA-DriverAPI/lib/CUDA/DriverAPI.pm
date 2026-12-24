package CUDA::DriverAPI;
use v5.40;
use Carp ();

our $VERSION = "v0.0.2";

use XSLoader;
XSLoader::load(__PACKAGE__, $VERSION);

use CUDA::DriverAPI::Error;
use CUDA::DriverAPI::Constants;
use CUDA::DriverAPI::Device;
use CUDA::DriverAPI::Memory;
use CUDA::DriverAPI::Buffer;
use CUDA::DriverAPI::HostBuffer;
use CUDA::DriverAPI::Stream;
use CUDA::DriverAPI::Event;
use CUDA::DriverAPI::Graph;
use CUDA::DriverAPI::Program;
use CUDA::DriverAPI::Kernel;

# Errors are reported at the caller's line, not inside this distribution.
$Carp::Internal{$_}++
    for 'CUDA::DriverAPI',
    map { "CUDA::DriverAPI::$_" } qw(Error Device Memory Buffer HostBuffer Stream Event Graph Program Kernel);

sub device ($class, $ordinal = 0) {
    return CUDA::DriverAPI::Device->_new($ordinal);
}

sub device_count ($class) {
    return CUDA::DriverAPI::Memory::_at_caller(\&_device_count);    # loads the driver
}

sub driver_version ($class) {
    my $version = CUDA::DriverAPI::Memory::_at_caller(\&_driver_version);
    return (int($version / 1000), int($version % 1000 / 10));
}

sub nvrtc_version ($class) {
    return _nvrtc_version();
}

1;

__END__

=encoding utf-8

=for stopwords cubin fatbin NVRTC JIT ndarray ndarrays ms

=head1 NAME

CUDA::DriverAPI - Run CUDA kernels from Perl with the CUDA Driver API and NVRTC

=head1 SYNOPSIS

    use CUDA::DriverAPI;

    my $dev = CUDA::DriverAPI->device(0);

    my $program = $dev->compile(<<'CUDA');
    extern "C" __global__ void axpy(float a, const float *x, float *y, int n)
    {
        int i = blockIdx.x * blockDim.x + threadIdx.x;
        if (i < n) y[i] = a * x[i] + y[i];
    }
    CUDA

    my $n = 1000;
    my $x = $dev->buffer(size => 4 * $n);
    my $y = $dev->buffer(size => 4 * $n);
    $x->write_array([ 1 .. $n ], type => 'f32');
    $y->write_array([ (1) x $n ], type => 'f32');

    # Explicit types for each argument...
    my $kernel = $program->kernel('axpy');
    $kernel->launch(
        grid  => [ int(($n + 255) / 256) ],
        block => [256],
        args  => [ [ f32 => 2 ], $x, $y, [ i32 => $n ] ],
    );

    # ...or a signature once, then plain values.
    my $axpy = $program->kernel('axpy', signature => [qw(f32 ptr ptr i32)])
        ->configure(grid => [ int(($n + 255) / 256) ], block => [256]);
    $axpy->(2, $x, $y, $n);

    my $result = $y->read_array(type => 'f32', dims => [$n]);    # 4 * x + 1

    # Buffers, programs and the device are released when they go out of scope.

=head1 DESCRIPTION

CUDA::DriverAPI runs CUDA kernels from Perl. It uses each device's primary
context (shared with the CUDA Runtime API), loads code with the
context-independent C<cuLibrary*> API, and compiles CUDA C++ source at run
time with NVRTC.

This is a prototype: until v1.0.0 the API may change between releases, as
recorded in F<Changes>.

The objects are:

=over 4

=item L<CUDA::DriverAPI::Device>

A device and its primary context; allocates memory and loads code.

=item L<CUDA::DriverAPI::Buffer>

Device memory, freed automatically, with conversion from and to Perl arrays
and L<PDL> ndarrays.

=item L<CUDA::DriverAPI::HostBuffer>

Page-locked host memory for asynchronous copies.

=item L<CUDA::DriverAPI::Memory>

The methods both kinds of buffer share (C<write>, C<read>, the array
conversions).

=item L<CUDA::DriverAPI::Stream>, L<CUDA::DriverAPI::Event>

Queues of device work that may overlap, and markers in them for ordering and
timing. Without a stream, everything runs in order on the legacy default
stream.

=item L<CUDA::DriverAPI::Graph>

Work recorded from a stream with C<capture> and replayed with one call.

=item L<CUDA::DriverAPI::Program>

Compiled or loaded code.

=item L<CUDA::DriverAPI::Kernel>

A kernel function, launched with explicit argument types or a signature.

=item L<CUDA::DriverAPI::Error>

The exception thrown when the driver or NVRTC reports an error.

=back

=head1 CLASS METHODS

=over 4

=item C<< CUDA::DriverAPI->device($ordinal) >>

Returns a L<CUDA::DriverAPI::Device> for the device C<$ordinal> (default: 0),
retaining its primary context.

=item C<< CUDA::DriverAPI->device_count >>

The number of CUDA devices.

=item C<< CUDA::DriverAPI->driver_version >>

The CUDA version the driver supports, as C<($major, $minor)>, e.g.
C<(13, 0)>. Call it, like every method returning such a pair, in list
context: in scalar context it returns the minor version only.

=item C<< CUDA::DriverAPI->nvrtc_version >>

The version of NVRTC the module uses, as C<($major, $minor)>.

=back

=head1 PERFORMANCE

=over 4

=item *

Kernel launches, C<fill> and the copies queued before them do not wait for
the GPU. Launch as many kernels as needed and read the results once at the
end; reading waits for everything launched before it.

=item *

Use C<write_array> and C<read_array> for nested Perl arrays instead of
C<pack>/C<unpack>: they convert in C and avoid an intermediate string. Pass
C<into> to C<read_array> in loops to reuse the same Perl array.

=item *

If the data already lives in L<PDL> ndarrays, pass them to the same methods:
they are copied without any conversion. For 1024x1024 f32 on an RTX 4070,
C<write_array> takes about 0.25 ms with an ndarray against 2.3 ms with a
nested array, and C<read_array> into an ndarray 0.4 ms against 4.5 ms.

=item *

Use C<fill> instead of writing a string of zeros to initialize output buffers.

=item *

To overlap copies with kernels, stage data in a
L<CUDA::DriverAPI::HostBuffer> and copy it with C<copy_from>/C<copy_to> on
L<streams|CUDA::DriverAPI::Stream>; copies from Perl strings and arrays wait
for the driver to take or return the data. Time GPU work with events rather
than with the wall clock.

=item *

Look kernels up once and reuse them (C<configure> returns a reusable
launcher), rather than calling C<kernel> before every launch. For a fixed
sequence of launches repeated many times, capture it once into a
L<graph|CUDA::DriverAPI::Graph> and replay that.

=item *

NVRTC takes a noticeable time on the first compile. Save C<< $program->image >>
to a file keyed by C<compute_capability> and C<load> it in later runs; see
F<eg/matmul.pl>.

=back

=head1 ERRORS

Invalid arguments croak with a message before any driver call. Errors from
the driver and from NVRTC die with a L<CUDA::DriverAPI::Error>, which
stringifies to e.g. C<CUDA error at LibraryGetKernel: CUDA_ERROR_NOT_FOUND
(500): named symbol not found at script.pl line 12.> and has methods for the
error name, code and compiler log.

Because launches are asynchronous, an error raised while a kernel runs (such
as an illegal memory access) is reported by the next call that waits for the
GPU. Such errors are sticky: the device's primary context, shared by every
object for that device, stays unusable for the rest of the process.

=head1 THREADS

Objects are not cloned into new Perl ithreads; create a new device object in
each thread instead.

After C<fork>, the child cannot use the parent's objects: their methods croak,
and when they go away in the child, they release nothing, leaving the parent's
memory and code intact. A child that needs the GPU should C<exec> a new
program, as the CUDA driver does not support using it in a forked child of a
process that has already used it.

=head1 INSTALLATION

Requirements: Perl 5.40 or later and the CUDA Toolkit 12.0 or later including
NVRTC (C<cuda.h>, C<nvrtc.h> and C<libnvrtc>) to build; an NVIDIA driver for
CUDA 12.0 or later to run kernels. The driver's C<libcuda> is loaded when a
device is first used, so the module builds and loads without it (for example
in a container build stage), and C<< CUDA::DriverAPI->device >> then croaks
with C<CUDA driver not found: ...>.

    cpanm CUDA::DriverAPI

or from a checkout:

    cpanm --with-configure --installdeps .
    perl Build.PL
    ./Build
    ./Build test
    ./Build install

The toolkit is found without configuration in the usual places, in this
order: the directory of C<nvcc> on C<PATH>, F</usr/local/cuda>, the newest
C</usr/local/cuda-X.Y>, F</opt/cuda>, C<$CONDA_PREFIX>, and F</usr>
(distribution packages). C<perl Build.PL> prints the one it uses. To choose
another, set C<CUDA_HOME> (or C<CUDA_PATH>) to the directory that contains
C<include/cuda.h>; it is then the only place looked at.

On WSL, C<libcuda> is taken from F</usr/lib/wsl/lib>;
install only the toolkit (e.g. the C<cuda-toolkit-13-3> package from NVIDIA's
C<wsl-ubuntu> repository), not a Linux driver. Tests that need a GPU are
skipped when no CUDA device is available.

=head1 EXAMPLES

=over 4

=item F<eg/axpy.pl>

Compiles a kernel, moves data with C<write_array>/C<read_array> and launches it.

=item F<eg/matmul.pl>

Matrix multiplication with the compiled kernel cached on disk.

=item C<author/bench-array.pl>

Compares C<write_array>/C<read_array> with C<pack>/C<unpack>.

=back

=head1 SEE ALSO

L<CUDA Driver API|https://docs.nvidia.com/cuda/cuda-driver-api/>,
L<NVRTC|https://docs.nvidia.com/cuda/nvrtc/>

=head1 LICENSE

Copyright (C) papix.

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself.

=head1 AUTHOR

papix E<lt>mail@papix.netE<gt>

=cut
