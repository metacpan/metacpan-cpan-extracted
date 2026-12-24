use v5.40;
use Test2::V0;

use FindBin;
use lib "$FindBin::Bin/lib";
use DriverAPITest qw(no_device_reason);
use CUDA::DriverAPI;

my $no_device = no_device_reason();
skip_all $no_device if defined $no_device;

my $dev = CUDA::DriverAPI->device;

# slow_set spins for a while before writing, so that anything not ordered
# after it would see the old value.
my $program = $dev->compile(<<'CUDA');
extern "C" __global__ void slow_set(int *data, int value, long long cycles)
{
    long long start = clock64();
    while (clock64() - start < cycles) {}
    data[0] = value;
}
extern "C" __global__ void copy_one(const int *src, int *dst)
{
    dst[0] = src[0];
}
extern "C" __global__ void add(int *data, int n, int value)
{
    int i = blockIdx.x * blockDim.x + threadIdx.x;
    if (i < n) data[i] += value;
}
CUDA

my $cycles   = 200_000_000;    # about 0.1 s on current GPUs
my $slow_set = $program->kernel('slow_set', signature => [qw(ptr i32 i64)]);
my $copy_one = $program->kernel('copy_one', signature => [qw(ptr ptr)]);
my $add      = $program->kernel('add',      signature => [qw(ptr i32 i32)]);
my %one      = (grid => 1, block => 1);

subtest 'create streams' => sub {
    my $stream = $dev->stream;
    isa_ok $stream, 'CUDA::DriverAPI::Stream';
    is $stream->device,   $dev;
    is $stream->priority, 0;
    ok !$stream->non_blocking;
    ok $stream->is_done, 'an empty stream is done';

    my ($least, $greatest) = $dev->stream_priority_range;
    note "priorities $least (least) to $greatest (greatest)";
    is $dev->stream(priority => $greatest)->priority, $greatest;
    ok $dev->stream(non_blocking => 1)->non_blocking;

    like dies { $dev->stream(priority => 'x') }, qr/Invalid priority: x/;
    like dies { $dev->stream(flags    => 1) },   qr/Unknown argument: flags/;
};

subtest 'kernels on a stream are ordered before reads without a stream' => sub {
    my $stream = $dev->stream;
    my $data   = $dev->buffer(data => pack('l', 0));

    $slow_set->launch(%one, args => [ $data, 7, $cycles ], stream => $stream);
    ok !$stream->is_done, 'the launch returned before the kernel finished';
    is unpack('l', $data->read), 7, 'a read on the legacy default stream waits for a blocking stream';
    ok $stream->is_done;
};

subtest 'reads and writes on a stream' => sub {
    my $stream = $dev->stream(non_blocking => 1);
    my $data   = $dev->buffer(size => 4);

    $data->write(pack('l', 1), stream => $stream);
    $slow_set->launch(%one, args => [ $data, 9, $cycles ], stream => $stream);
    is unpack('l', $data->read(stream => $stream)), 9, 'read waits for its stream';

    $data->fill(0, stream => $stream);
    is $data->read_array(type => 'i32', dims => [1], stream => $stream), [0], 'fill and read_array';
    $data->write_array([5], type => 'i32', stream => $stream);
    is $data->read_array(type => 'i32', dims => [1], stream => $stream), [5], 'write_array';

    like dies { $data->read(stream => 'x') }, qr/stream must be a CUDA::DriverAPI::Stream/;
    like dies { $data->read(queue  => 1) },   qr/Unknown argument: queue/;
};

subtest 'events order streams and measure time' => sub {
    my ($first, $second) = map { $dev->stream(non_blocking => 1) } 1 .. 2;
    my $src = $dev->buffer(data => pack('l', 0));
    my $dst = $dev->buffer(data => pack('l', 0));

    my $start = $dev->event->record($first);
    $slow_set->launch(%one, args => [ $src, 42, $cycles ], stream => $first);
    my $done = $first->record;
    isa_ok $done, 'CUDA::DriverAPI::Event';
    is $second->wait_for($done), $second, 'wait_for returns the stream';
    $copy_one->launch(%one, args => [ $src, $dst ], stream => $second);

    $second->synchronize;
    is unpack('l', $dst->read), 42, 'the second stream waited for the event';
    ok $done->is_done;
    is $done->synchronize, $done;
    my $ms = $done->elapsed_since($start);
    ok $ms > 0, "elapsed_since: $ms ms";

    my $untimed = $dev->event(timing => 0);
    ok !$untimed->timing;
    $untimed->record($first);
    like dies { $untimed->elapsed_since($start) },    qr/Timing is disabled for this event/;
    like dies { $dev->event->elapsed_since($start) }, qr/The event has not been recorded yet/;
    like dies { $second->wait_for('x') },             qr/Expected a CUDA::DriverAPI::Event/;
};

subtest 'with_stream sets the current stream' => sub {
    my $stream = $dev->stream(non_blocking => 1);
    my $data   = $dev->buffer(data => pack('l', 0));
    my $step   = $add->configure(%one);

    is $dev->current_stream, undef;
    my @result = $dev->with_stream(
        $stream,
        sub {
            is $dev->current_stream, $stream;
            $slow_set->launch(%one, args => [ $data, 1, $cycles ]);
            $step->($data, 1, 10);
            my $event = $dev->event->record;
            ok !$stream->is_done, 'the kernels went to the stream';
            $event->synchronize;
            return (1, 2);
        }
    );
    is \@result,                 [ 1, 2 ], 'returns what the code returns';
    is unpack('l', $data->read), 11;
    is $dev->current_stream,     undef, 'restored afterwards';

    ok dies {
        $dev->with_stream($stream, sub { die "inner\n" })
    };
    is $dev->current_stream, undef, 'restored after an exception';

    my $other = $dev->stream;
    $dev->with_stream(
        $stream,
        sub {
            $add->launch(%one, args => [ $data, 1, 1 ], stream => $other);
            ok $stream->is_done, 'an explicit stream wins';
        }
    );

    like dies {
        $dev->with_stream('x', sub { })
    }, qr/Expected a CUDA::DriverAPI::Stream/;
    like dies { $dev->with_stream($stream, 'x') }, qr/Expected a code reference/;
};

subtest 'configure can fix the stream' => sub {
    my $stream = $dev->stream;
    my $data   = $dev->buffer(data => pack('l', 0));
    my $set    = $slow_set->configure(%one, stream => $stream);

    $set->($data, 3, $cycles);
    ok !$stream->is_done;
    $stream->synchronize;
    is unpack('l', $data->read), 3;
};

subtest 'pinned host buffers and asynchronous copies' => sub {
    my $n      = 1024;
    my $stream = $dev->stream(non_blocking => 1);
    my $host   = $dev->host_buffer(size => 4 * $n);
    my $device = $dev->buffer(size => 4 * $n);
    isa_ok $host, 'CUDA::DriverAPI::HostBuffer';
    is $host->size,   4 * $n;
    is $host->device, $dev;

    $host->write_array([ 1 .. $n ], type => 'i32');
    is $device->copy_from($host, stream => $stream), $device, 'copy_from returns the buffer';
    $add->launch(grid => $n / 256, block => 256, args => [ $device, $n, 100 ], stream => $stream);
    is $device->copy_to($host, stream => $stream), $device, 'copy_to returns the buffer';
    $stream->synchronize;
    is $host->read_array(type => 'i32', dims => [$n]), [ map { $_ + 100 } 1 .. $n ];

    is $dev->host_buffer(data => 'pinned')->read,                         'pinned';
    is $dev->host_buffer(data => 'abcdef')->read(offset => 2, size => 3), 'cde';
    my $bytes = $dev->host_buffer(size => 4);
    $bytes->write('wxyz');
    is $bytes->read, 'wxyz';
    is $dev->host_buffer(size => 0)->size, 0, 'empty host buffers';
    my $kept = $dev->host_buffer(data => pack('f*', 9, 9, 9));
    ok dies { $kept->write_array([ [ 1, 2 ], [3] ], type => 'f32', rank => 2) }, 'a ragged array croaks';
    is [ unpack 'f*', $kept->read ], [ 9, 9, 9 ], 'and leaves the host buffer unchanged';

    like dies { $host->read(stream => $stream) }, qr/A host buffer is read and written directly, without a stream/;
    like dies { $bytes->write('12345') },         qr/Range 0\.\.5 is outside the buffer of 4 bytes/;
    like dies { $dev->buffer(size => 4)->copy_from($host) }, qr/Range 0\.\.4096 is outside the buffer of 4 bytes/;
    like dies { $dev->buffer(size => 4)->copy_to($host, size => 8) }, qr/Range 0\.\.8 is outside the buffer of 4 bytes/;
};

subtest 'copies between device buffers' => sub {
    my $src = $dev->buffer(data => 'abcdefgh');
    my $dst = $dev->buffer(size => 8)->fill(ord '.');

    $dst->copy_from($src, size => 4);
    is $dst->read, 'abcd....';
    $src->slice(4)->copy_to($dst->slice(4));
    is $dst->read, 'abcdefgh', 'slices work';

    my $stream = $dev->stream;
    $dst->fill(0);
    $dst->copy_from($src, stream => $stream);
    $stream->synchronize;
    is $dst->read, 'abcdefgh', 'on a stream';

    like dies { $dst->copy_from($dev->buffer(size => 16)) }, qr/Range 0\.\.16 is outside the buffer of 8 bytes/;
    like dies { $dst->copy_from($src, size => 9) }, qr/Range 0\.\.9 is outside the buffer of 8 bytes/;
    like dies { $dev->buffer(size => 16)->copy_from($src, size => 9) },
        qr/Copy of 9 bytes exceeds the source of 8 bytes/;
    like dies { $dst->copy_from('x') }, qr/copy_from takes a CUDA::DriverAPI::Buffer or CUDA::DriverAPI::HostBuffer/;
    like dies { $dst->copy_to('x') },   qr/copy_to takes a CUDA::DriverAPI::Buffer or CUDA::DriverAPI::HostBuffer/;
    like dies { $dst->copy_from($src, at => 1) },                qr/Unknown argument: at/;
    like dies { $src->slice(0, 6)->copy_to($src->slice(2, 6)) }, qr/The source and target of the copy overlap/;
    ok lives { $src->slice(0, 4)->copy_to($src->slice(4, 4)) }, 'adjacent ranges are fine';
};

subtest 'freeing memory or code that a stream still uses waits for it' => sub {
    my $stream = $dev->stream(non_blocking => 1);
    {
        my $data = $dev->buffer(size => 4);
        $slow_set->launch(%one, args => [ $data, 1, $cycles ], stream => $stream);
        ok !$stream->is_done, 'the kernel is running';
    }
    ok $stream->is_done, 'freeing its buffer waited for the kernel';

    # The program exists only for this statement, so it is unloaded while
    # its kernel still runs; the buffer outlives it.
    my $kept = $dev->buffer(data => pack('l', 0));
    $dev->load($program->image)
        ->kernel('slow_set', signature => [qw(ptr i32 i64)])
        ->launch(%one, args => [ $kept, 5, $cycles ], stream => $stream);
    ok $stream->is_done, 'unloading its program waited for the kernel';
    is unpack('l', $kept->read), 5;

    {
        my $host = $dev->host_buffer(size => 4);
        my $data = $dev->buffer(size => 4);
        $slow_set->launch(%one, args => [ $data, 1, $cycles ], stream => $stream);
        $data->copy_to($host, stream => $stream);
    }
    ok $stream->is_done,            'freeing a host buffer waited for its copy';
    ok lives { $dev->synchronize }, 'and nothing failed';
};

subtest 'host buffers wait for copies still using them' => sub {
    my $stream = $dev->stream(non_blocking => 1);
    my $host   = $dev->host_buffer(data => pack('l', 0));
    my $data   = $dev->buffer(size => 4);

    $slow_set->launch(%one, args => [ $data, 77, $cycles ], stream => $stream);
    $data->copy_to($host, stream => $stream);
    ok !$stream->is_done, 'the copy is still queued';
    is unpack('l', $host->read), 77, 'a read waits for the download';

    $slow_set->launch(%one, args => [ $data, 1, $cycles ], stream => $stream);
    $data->copy_from($host, stream => $stream);    # uploads 77 once the kernel is done
    $host->write(pack('l', 5));    # must not change what is uploaded
    is unpack('l', $data->read(stream => $stream)), 77, 'a write waits for the upload';
    is $host->read_array(type => 'i32', dims => [1]), [5];

    # Copies on two streams: the read waits for both, not only the last one.
    my $fast  = $dev->stream(non_blocking => 1);
    my $pair  = $dev->host_buffer(data => pack('l', 0));
    my $other = $dev->buffer(size => 4);
    $slow_set->launch(%one, args => [ $data, 33, $cycles ], stream => $stream);
    $data->copy_to($pair, stream => $stream);    # download, after the slow kernel
    $other->copy_from($pair, stream => $fast);    # upload on another stream, queued last
    is unpack('l', $pair->read), 33, 'the read waited for the slow stream too';
    ok $stream->is_done;
    is [ keys %{ $pair->{waiting}{write} } ], [], 'no events are kept once waited for';

    # A copy that only reads a host buffer makes host writes wait, not reads.
    $slow_set->launch(%one, args => [ $data, 1, $cycles ], stream => $stream);
    $data->copy_from($pair, stream => $stream);
    is unpack('l', $pair->read), 33, 'a read does not wait for an upload';
    ok !$stream->is_done, 'the upload is still queued';
    $pair->write(pack('l', 44));
    ok $stream->is_done, 'a write waited for it';
    is unpack('l', $data->read), 33;

    like dies { $data->copy_to($pair, size => 0, stream => 'x') }, qr/stream must be a CUDA::DriverAPI::Stream/,
        'an empty copy still checks its stream';

    $data->copy_to($pair, stream => $stream);
    like dies {
        $stream->capture(sub { $pair->read })
    }, qr/Waiting for a copy of a host buffer is not allowed during a capture/;
    $pair->read;    # waits outside the capture
    ok lives {
        $stream->capture(sub { $pair->read })
    }, 'nothing to wait for: host access is fine';
};

subtest 'release and destroy' => sub {
    my $stream = $dev->stream;
    my $event  = $dev->event;
    my $host   = $dev->host_buffer(size => 4);
    ok $stream->release;
    ok !$stream->release, 'second release is a no-op';
    like dies { $stream->synchronize }, qr/The stream has already been released/;
    ok $event->release;
    like dies { $event->record }, qr/The event has already been released/;
    ok $host->free;
    like dies { $host->read }, qr/The host buffer has already been freed/;

    my $scoped  = CUDA::DriverAPI->device;
    my @objects = ($scoped->stream, $scoped->event, $scoped->host_buffer(size => 4));
    my $program = $scoped->compile(qq{extern "C" __global__ void k() {}\n});
    ok $scoped->destroy, 'destroy releases streams, events and host buffers';
    like dies { $objects[0]->is_done }, qr/The stream has already been released/;
    ok !$objects[0]->release,    'releasing a stream afterwards returns false';
    ok !$objects[1]->release,    'and an event';
    ok !$objects[2]->free,       'and a host buffer';
    ok !$program->release,       'and a program';
    ok lives { undef @objects }, 'releasing them afterwards is a no-op';
};

subtest 'host buffer writes are bounded by the copied length' => sub {

    package Growing {
        use overload '""' => sub ($self, @) { $self->{calls}++ ? 'x' x 64 : 'ab' }, fallback => 1;
    }
    my $host = $dev->host_buffer(size => 16);
    like dies { $host->write(bless {}, 'Growing') }, qr/Transfer of 64 bytes exceeds the allocation of 16 bytes/,
        'a value that stringifies longer the second time is refused';
    like dies { $host->write(bless({}, 'Growing'), offset => 8) },
        qr/Transfer of 64 bytes exceeds the allocation of 8 bytes/, 'counting from the offset';
};

subtest 'a host buffer freed despite a failed wait is not freed again' => sub {
    my $device = CUDA::DriverAPI->device;
    my $host   = $device->host_buffer(size => 16);
    my $key    = $host->{key};

    # _host_free frees the memory even when the synchronization before it
    # fails; simulate that failure after a real free.
    my $resource = $device->{resources}{$key};
    my $free     = $resource->[0];
    $resource->[0] = sub (@args) {
        $free->(@args);
        CUDA::DriverAPI::Error::_throw('CUDA', 'CtxSynchronize', 999, 'CUDA_ERROR_UNKNOWN', undef, undef);
    };
    like dies { $host->free }, qr/CUDA error at CtxSynchronize: CUDA_ERROR_UNKNOWN/;
    ok !exists $device->{resources}{$key}, 'no record is left to free it twice';
    ok lives { $device->destroy },         'destroy does not free it again' or note $@;
};

subtest 'host buffers take PDL ndarrays' => sub {
    skip_all 'PDL is not installed' unless eval { require PDL::Lite; 1 };
    my $host = $dev->host_buffer(size => 24);
    is $host->write_array(PDL->sequence(3, 2)->float), [ 2, 3 ];
    my $pdl = $host->read_array(type => 'f32', dims => [ 2, 3 ], as => 'pdl');
    is [ $pdl->dims ], [ 3, 2 ];
    is [ $pdl->list ], [ 0 .. 5 ];
};

subtest 'streams work across objects for the same device' => sub {
    my $other  = CUDA::DriverAPI->device($dev->ordinal);
    my $stream = $other->stream;
    my $data   = $dev->buffer(data => pack('l', 0));
    $add->launch(%one, args => [ $data, 1, 5 ], stream => $stream);
    $stream->synchronize;
    is unpack('l', $data->read), 5;
};

done_testing;
