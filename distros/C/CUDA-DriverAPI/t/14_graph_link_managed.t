use v5.40;
use Test2::V0;
use File::Temp ();

use CUDA::DriverAPI;

skip_all "CUDA device is not available: $@" unless eval { CUDA::DriverAPI->device };

my $dev     = CUDA::DriverAPI->device;
my $program = $dev->compile(<<'CUDA');
extern "C" __global__ void add(int *data, int n, int value)
{
    int i = blockIdx.x * blockDim.x + threadIdx.x;
    if (i < n) data[i] += value;
}
extern "C" __global__ void unused_kernel() {}
__device__ int unused_variable;
CUDA
my $add = $program->kernel('add', signature => [qw(ptr i32 i32)]);
my $n   = 256;
my %all = (grid => 1, block => $n);

subtest 'capture a graph and replay it' => sub {
    my $stream = $dev->stream;
    my $data   = $dev->buffer(size => 4 * $n)->fill(0);
    my $step   = $add->configure(%all);

    my $graph = $stream->capture(sub { $step->($data, $n, 1) for 1 .. 10 });
    isa_ok $graph, 'CUDA::DriverAPI::Graph';
    is $data->read_array(type => 'i32', dims => [1]), [0], 'capturing runs nothing';

    is $graph->launch(stream => $stream), $graph, 'launch returns the graph';
    $graph->launch(stream => $stream);
    $stream->synchronize;
    is $data->read_array(type => 'i32', dims => [$n]), [ (20) x $n ];

    $dev->with_stream($stream, sub { $graph->launch });
    $graph->launch;    # the legacy default stream
    $dev->synchronize;
    is $data->read_array(type => 'i32', dims => [1]), [40], 'on the current or the legacy default stream';
};

subtest 'graphs record fills and copies with host buffers' => sub {
    my $stream = $dev->stream;
    my $host   = $dev->host_buffer(size => 4 * $n);
    my $data   = $dev->buffer(size => 4 * $n);

    my $graph = $stream->capture(
        sub {
            $data->copy_from($host);
            $add->launch(%all, args => [ $data, $n, 100 ]);
            $data->copy_to($host);
        }
    );
    for my $round (1 .. 3) {
        $host->write_array([ (0 + $round) x $n ], type => 'i32');
        $graph->launch(stream => $stream);
        $stream->synchronize if $round == 1;    # later rounds rely on the host buffer waiting
        is $host->read_array(type => 'i32', dims => [2]), [ (100 + $round) x 2 ], "round $round";
    }

    my $fill = $stream->capture(sub { $data->fill(7) });
    $fill->launch(stream => $stream);
    $stream->synchronize;
    is $data->read, "\x07" x (4 * $n), 'fill';
};

subtest 'a graph keeps what it uses alive' => sub {
    my $stream = $dev->stream;
    my $graph  = do {
        my $data   = $dev->buffer(size => 4 * $n)->fill(0);
        my $kernel = $dev->compile(<<'CUDA')->kernel('mark', signature => ['ptr']);
extern "C" __global__ void mark(int *data) { data[threadIdx.x] = 1; }
CUDA
        $stream->capture(sub { $kernel->launch(%all, args => [$data]) });
    };
    ok lives { $graph->launch(stream => $stream); $stream->synchronize },
        'its buffer and program outlived their variables';

    my $data  = $dev->buffer(size => 4 * $n);
    my $other = $stream->capture(sub { $add->launch(%all, args => [ $data, $n, 1 ]) });
    $data->free;
    like dies { $other->launch }, qr/The buffer has already been freed/, 'an explicit free is detected';
};

subtest 'invalid work during a capture' => sub {
    my $stream = $dev->stream;
    my $data   = $dev->buffer(size => 16);

    for my $code (sub { $data->write('x') }, sub { $data->read }, sub { $data->write_array([1], type => 'i32') }) {
        like dies { $stream->capture($code) },
            qr/Perl data cannot be copied during a capture; use copy_from and copy_to with a host buffer/;
    }
    like dies {
        $stream->capture(sub { die "inner\n" })
    }, qr/\Ainner\n\z/, 'errors from the code are rethrown';
    like dies { $stream->capture('x') }, qr/Expected a code reference/;
    like dies {
        $stream->capture(sub { $program->kernel('unused_kernel') })
    }, qr/Looking up a kernel for the first time is not allowed during a capture/;
    like dies {
        $stream->capture(sub { $program->global('unused_variable') })
    }, qr/Looking up a variable for the first time is not allowed during a capture/;
    ok lives {
        $stream->capture(sub { $program->kernel('add') })
    }, 'a kernel looked up before is fine';
    like dies {
        $stream->capture(sub { $dev->buffer(size => 4) })
    }, qr/Allocating is not allowed during a capture/;
    like dies {
        $stream->capture(sub { $stream->synchronize })
    }, qr/Synchronizing is not allowed during a capture/;
    like dies {
        $stream->capture(sub { $dev->synchronize })
    }, qr/Synchronizing is not allowed during a capture/;
    like dies {
        $stream->capture(sub { $stream->is_done })
    }, qr/Querying a stream is not allowed during a capture/;
    my $other = $dev->stream;
    my $event = $dev->event->record($other);
    like dies {
        $stream->capture(sub { $other->wait_for($event) })
    }, qr/During a capture, work must go to the capturing stream/, 'waits on another stream too';
    like dies {
        $stream->capture(sub { $data->fill(0, stream => $other) })
    }, qr/During a capture, work must go to the capturing stream/, 'work on another stream would run at once';
    like dies {
        $stream->capture(
            sub {
                $other->capture(sub { });
            }
        )
    }, qr/A capture is already running; captures cannot nest/;
    ok lives { $data->fill(0, stream => $stream); $stream->synchronize }, 'the stream is usable afterwards';
};

subtest 'events inside a capture are kept, each object once' => sub {
    my $stream = $dev->stream;
    my $data   = $dev->buffer(size => 4 * $n)->fill(0);
    my $graph  = do {
        my $event = $dev->event(timing => 0);
        $stream->capture(
            sub {
                $add->launch(%all, args => [ $data, $n, 1 ]);
                $event->record;
                $add->launch(%all, args => [ $data, $n, 1 ]);
            }
        );
    };
    ok lives { $graph->launch(stream => $stream); $stream->synchronize }, 'the event outlived its variable';
    is $data->read_array(type => 'i32', dims => [1]), [2];
    my %kept;
    $kept{ ref $_ }++ for @{ $graph->{keep} };
    is \%kept, { 'CUDA::DriverAPI::Event' => 1, 'CUDA::DriverAPI::Buffer' => 1, 'CUDA::DriverAPI::Program' => 1 };

    like dies {
        $stream->capture(sub { $graph->launch })
    }, qr/A graph cannot be launched during a capture/;

    # Events recorded inside a graph carry no timing; time the launch instead.
    my ($start, $end) = map { $dev->event } 1 .. 2;
    my $timed = $stream->capture(sub { $start->record; $add->launch(%all, args => [ $data, $n, 1 ]); $end->record });
    like dies { $end->elapsed_since($start) }, qr/The event has not been recorded yet/, 'capturing records nothing';
    $start->record($stream);
    $timed->launch(stream => $stream);
    $end->record($stream)->synchronize;
    ok $end->elapsed_since($start) >= 0, 'events around a graph launch time it';
};

subtest 'buffers freed during a capture are freed after it' => sub {
    my $stream = $dev->stream;
    my $data   = $dev->buffer(size => 4 * $n)->fill(0);
    my $victim = $dev->buffer(size => 16);
    my $ptr    = $victim->ptr;

    my $graph = $stream->capture(
        sub {
            $victim->free;
            $add->launch(%all, args => [ $data, $n, 1 ]);
        }
    );
    ok !exists $dev->{allocations}{$ptr},                                 'the free ran once the capture had ended';
    ok lives { $graph->launch(stream => $stream); $stream->synchronize }, 'and the capture succeeded';
    is $data->read_array(type => 'i32', dims => [1]), [1];

    # A buffer the graph uses but that was freed during the capture: the
    # graph never runs on the freed memory.
    my $used   = $dev->buffer(size => 4 * $n);
    my $unsafe = $stream->capture(sub { $add->launch(%all, args => [ $used, $n, 1 ]); $used->free });
    like dies { $unsafe->launch(stream => $stream) }, qr/The buffer has already been freed/;
};

subtest 'release and destroy' => sub {
    my $stream = $dev->stream;
    my $buffer = $dev->buffer(size => 4 * $n);
    my $graph  = $stream->capture(sub { $add->launch(%all, args => [ $buffer, $n, 1 ]) });
    ok $graph->release;
    ok !$graph->release, 'second release is a no-op';
    like dies { $graph->launch }, qr/The graph has already been released/;

    my $scoped = CUDA::DriverAPI->device;
    my $small  = $scoped->buffer(size => 4);
    my $kept   = $scoped->stream->capture(sub { $small->fill(0) });
    ok $scoped->destroy, 'destroy releases graphs';
    like dies { $kept->launch }, qr/The graph has already been released/;
};

subtest 'link relocatable code' => sub {
    my $linked = $dev->link_code(
        [
            { source => <<'CUDA', name => 'main.cu' },
__device__ int helper(int x);
extern "C" __global__ void use_helper(int *data) { data[threadIdx.x] = helper(threadIdx.x); }
CUDA
            { source => '__device__ int helper(int x) { return 10 * x; }', name => 'helper.cu' },
        ]
    );
    isa_ok $linked, 'CUDA::DriverAPI::Program';
    like substr($linked->image, 0, 4), qr/\A\x7fELF\z/, 'the image is the linked cubin';
    my $data = $dev->buffer(size => 16);
    $linked->kernel('use_helper')->launch(grid => 1, block => 4, args => [$data]);
    is $data->read_array(type => 'i32', dims => [4]), [ 0, 10, 20, 30 ];

    # The same from PTX, through a file and from data.
    my $helper_ptx = $dev->compile('__device__ int helper(int x) { return x + 1; }',
        options => [ '--relocatable-device-code=true', '--gpu-architecture=compute_75' ])->image;
    my $file = File::Temp->new(SUFFIX => '.ptx');
    print {$file} $helper_ptx;
    close $file;
    my $main_ptx = $dev->compile(
        "__device__ int helper(int x);\nextern \"C\" __global__ void use_helper(int *data) { data[0] = helper(41); }",
        options => [ '--relocatable-device-code=true', '--gpu-architecture=compute_75' ])->image;
    my $from_ptx = $dev->link_code([ { ptx => $main_ptx, name => 'main.ptx' }, { file => "$file" } ]);
    $from_ptx->kernel('use_helper')->launch(grid => 1, block => 1, args => [$data]);
    is $data->read_array(type => 'i32', dims => [1]), [42];
    $data->fill(0);
    $dev->link_code([ { ptx => "$main_ptx\0" }, { file => "$file" } ])
        ->kernel('use_helper')
        ->launch(grid => 1, block => 1, args => [$data]);
    is $data->read_array(type => 'i32', dims => [1]), [42], 'PTX that already ends with a NUL';

    my $error = dies {
        $dev->link_code(
            [ { source => '__device__ int missing(); extern "C" __global__ void k(int *d) { d[0] = missing(); }' } ])
    };
    isa_ok $error, 'CUDA::DriverAPI::Error';
    is $error->call, 'LinkComplete';
    like $error->log, qr/missing/, 'the linker log names the symbol';

    like dies { $dev->link_code([]) },                               qr/link_code takes an array reference of inputs/;
    like dies { $dev->link_code(['x']) },                            qr/Link input 0 must be a hash reference/;
    like dies { $dev->link_code([ { ptx => 'a', cubin => 'b' } ]) }, qr/Link input 0 needs exactly one of/;
    like dies { $dev->link_code([ { ptx => '' } ]) },                qr/Link input 0 is empty/;
    like dies { $dev->link_code([ { file => "$file.txt" } ]) },      qr/No such file/;
    like dies { $dev->link_code([ { source => 'x', arch => 1 } ]) }, qr/Unknown key in link input 0: arch/;
};

subtest 'managed memory' => sub {
    skip_all 'the device does not support managed memory' unless $dev->attribute('managed_memory');
    my $managed = $dev->managed_buffer(size => 4 * $n);
    isa_ok $managed, 'CUDA::DriverAPI::Buffer';
    $managed->fill(0);
    $add->launch(%all, args => [ $managed, $n, 3 ]);
    is $managed->read_array(type => 'i32', dims => [$n]), [ (3) x $n ];
    is $dev->managed_buffer(data => 'unified')->read,     'unified';
    my $ptr = $managed->ptr;
    ok $managed->free;
    ok !exists $dev->{allocations}{$ptr}, 'freed';
};

done_testing;
