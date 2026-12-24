use v5.40;
use Test2::V0;
use File::Temp ();

use FindBin;
use lib "$FindBin::Bin/lib";
use DriverAPITest qw(no_device_reason);
use CUDA::DriverAPI;

my $no_device = no_device_reason();
skip_all $no_device if defined $no_device;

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
    like dies {
        $stream->capture(sub { $dev->destroy })
    }, qr/Destroying the device is not allowed during a capture/;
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
    my $timed    = $stream->capture(sub { $start->record; $add->launch(%all, args => [ $data, $n, 1 ]); $end->record });
    my $captured = qr/The event was recorded during a capture; record it again outside one/;
    like dies { $end->elapsed_since($start) }, $captured, 'capturing records nothing';
    like dies { $end->synchronize },           $captured, 'synchronize refuses a captured event';
    like dies { $end->is_done },               $captured, 'is_done too';
    like dies { $stream->wait_for($end) },     $captured, 'and wait_for';
    $timed->launch(stream => $stream);
    like dies { $end->synchronize }, $captured, 'also after the graph ran';
    $start->record($stream);
    $timed->launch(stream => $stream);
    $end->record($stream)->synchronize;
    ok $end->elapsed_since($start) >= 0, 'events around a graph launch time it';

    # Within its capture, a captured event orders work; an event recorded
    # outside cannot be waited for there.
    my $inner = $dev->event;
    ok lives {
        $stream->capture(sub { $inner->record; $stream->wait_for($inner) })
    }, 'waiting for an event of the same capture';
    like dies {
        $stream->capture(sub { $stream->wait_for($start) })
    }, qr/During a capture, a stream can only wait for events recorded in the capture/;
    like dies { $inner->synchronize }, $captured, 'an event of an earlier capture stays refused';
    ok lives { $inner->record($stream)->synchronize; $stream->wait_for($inner) }, 'until it is recorded again';
    ok lives {
        $stream->capture(sub { $stream->wait_for($dev->event) })
    }, 'a never recorded event is fine';

    my $timing;
    $stream->capture(
        sub {
            $start->record;
            $end->record;
            $timing = dies { $end->elapsed_since($start) };
        }
    );
    like $timing, qr/The event was recorded during a capture, which records no timing/, 'no timing inside a capture';
};

subtest 'leaving the capture code with next ends the capture' => sub {
    my $stream = $dev->stream;
    my $data   = $dev->buffer(size => 4 * $n)->fill(0);
    my $victim = $dev->buffer(size => 16);
    my $ptr    = $victim->ptr;
    for my $round (1) {
        no warnings 'exiting';
        $stream->capture(sub { $add->launch(%all, args => [ $data, $n, 1 ]); $victim->free; next });
    }
    ok lives { $stream->synchronize; $dev->synchronize }, 'the stream and the device work again';
    ok !exists $dev->{allocations}{$ptr},                 'the deferred free ran';
    is $data->read_array(type => 'i32', dims => [1]), [0], 'nothing captured ran';
    ok lives {
        $stream->capture(sub { $add->launch(%all, args => [ $data, $n, 1 ]) })->launch(stream => $stream)
    }, 'the stream can capture again';
    $stream->synchronize;
    is $data->read_array(type => 'i32', dims => [1]), [1];
};

subtest 'buffers freed during a capture are freed after it' => sub {
    my $stream = $dev->stream;
    my $data   = $dev->buffer(size => 4 * $n)->fill(0);
    my $victim = $dev->buffer(size => 16);
    my $ptr    = $victim->ptr;

    my $freed;
    my $graph = $stream->capture(
        sub {
            $freed = $victim->free;
            $add->launch(%all, args => [ $data, $n, 1 ]);
        }
    );
    ok $freed,                                                            'free during a capture returns true';
    ok !exists $dev->{allocations}{$ptr},                                 'the free ran once the capture had ended';
    ok lives { $graph->launch(stream => $stream); $stream->synchronize }, 'and the capture succeeded';
    is $data->read_array(type => 'i32', dims => [1]), [1];

    # A buffer the graph uses but that was freed during the capture: the
    # graph never runs on the freed memory.
    my $used   = $dev->buffer(size => 4 * $n);
    my $unsafe = $stream->capture(sub { $add->launch(%all, args => [ $used, $n, 1 ]); $used->free });
    like dies { $unsafe->launch(stream => $stream) }, qr/The buffer has already been freed/;

    # The graph is instantiated before the deferred frees run: a fill of a
    # buffer freed during the capture, or a kernel of a program released
    # there (which crashed the driver), still makes a graph.
    my $filled = $dev->buffer(size => 16);
    my $refill = $stream->capture(sub { $filled->fill(1); $filled->free });
    like dies { $refill->launch(stream => $stream) }, qr/The buffer has already been freed/;
    my $short = $dev->compile('extern "C" __global__ void touch(int *d) { d[0] = 7; }');
    my $touch = $short->kernel('touch', signature => ['ptr']);
    my $gone  = $stream->capture(sub { $touch->launch(grid => 1, block => 1, args => [$data]); $short->release });
    like dies { $gone->launch(stream => $stream) }, qr/The program has already been released/;

    # A deferred free that fails warns, and destroy retries it.
    my $scoped = CUDA::DriverAPI->device;
    my $doomed = $scoped->buffer(size => 16);
    my $where  = $doomed->ptr;
    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, @_ };
    {
        no warnings 'redefine';
        my $fail = 1;
        my $free = \&CUDA::DriverAPI::_free;
        local *CUDA::DriverAPI::_free = sub (@args) { die "injected\n" if $fail-- > 0; $free->(@args) };
        ok lives {
            $scoped->stream->capture(sub { $doomed->free })
        }, 'the capture still succeeds';
    }
    like \@warnings, [qr/\A\t\(in cleanup\) injected\n\z/], 'the failure is reported like DESTROY';
    ok exists $scoped->{allocations}{$where}, 'the record is kept';
    ok $scoped->destroy,                      'destroy retries it';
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
    ok !$kept->release, 'releasing it afterwards returns false';
};

subtest 'device objects during a capture' => sub {
    my $stream = $dev->stream;
    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, @_ };

    my $gone = CUDA::DriverAPI->device;
    ok $gone->destroy;
    ok lives {
        $stream->capture(sub { ok !$gone->destroy, 'destroying a destroyed device is still a no-op' })
    };
    ok lives {
        $stream->capture(sub { undef $gone })
    }, 'and so is dropping it';

    my @destroyed;
    no warnings 'redefine';
    my $release = \&CUDA::DriverAPI::_destroy;
    local *CUDA::DriverAPI::_destroy = sub (@args) {
        push @destroyed, $CUDA::DriverAPI::Graph::KEEP ? 'during' : 'after';
        $release->(@args);
    };
    ok lives {
        $stream->capture(
            sub {
                my $scoped = CUDA::DriverAPI->device;
                my $event  = $scoped->event;    # released with it, after the capture
            }
        )
    }, 'another device object can go out of scope';
    is \@destroyed, ['after'], 'and is destroyed once the capture has ended';
    like dies {
        $stream->capture(sub { my $scoped = CUDA::DriverAPI->device; die "inner\n" })
    }, qr/\Ainner\n\z/, 'also when the code dies';
    is \@destroyed, [ 'after', 'after' ];
    is \@warnings, [], 'without warnings';

    {
        local *CUDA::DriverAPI::_synchronize = sub (@) { die "injected\n" };
        ok lives {
            $stream->capture(sub { my $scoped = CUDA::DriverAPI->device })
        }, 'a failed deferred destroy does not die';
    }
    like \@warnings, [qr/\(in cleanup\) injected/], 'but warns like DESTROY';
    is \@destroyed, [ 'after', 'after', 'after' ], 'and still releases the context';
    ok lives { $dev->buffer(size => 4)->fill(0)->read }, 'the device is usable afterwards';
};

subtest 'a failed graph release is retried without destroying a handle twice' => sub {
    my $scoped = CUDA::DriverAPI->device;
    my $small  = $scoped->buffer(size => 4);
    my $graph  = $scoped->stream->capture(sub { $small->fill(0) });

    my (%destroyed, $fail);
    no warnings 'redefine';
    my $exec_destroy  = \&CUDA::DriverAPI::_graph_exec_destroy;
    my $graph_destroy = \&CUDA::DriverAPI::_graph_destroy;
    local *CUDA::DriverAPI::_graph_exec_destroy = sub ($ctx, $handle) {
        die "injected\n" if $fail-- > 0;
        $destroyed{exec}++;
        $exec_destroy->($ctx, $handle);
    };
    local *CUDA::DriverAPI::_graph_destroy =
        sub ($ctx, $handle) { $destroyed{graph}++; $graph_destroy->($ctx, $handle) };

    $fail = 1;
    like dies { $graph->release }, qr/\Ainjected\n\z/, 'the failure is reported';
    is \%destroyed, { graph => 1 }, 'the graph itself was destroyed';
    is [ $graph->{keep}->@*, $graph->{copied}->@* ], [], 'and the objects it kept alive were let go';
    $fail = 0;
    ok lives { $scoped->destroy }, 'destroy retries the release';
    is \%destroyed, { graph => 1, exec => 1 }, 'each handle is destroyed once';

    my $other      = CUDA::DriverAPI->device;
    my $tiny       = $other->buffer(size => 4);
    my $kept       = $other->stream->capture(sub { $tiny->fill(0) });
    my $fail_graph = 1;
    local *CUDA::DriverAPI::_graph_destroy = sub ($ctx, $handle) {
        die "graph failed\n" if $fail_graph-- > 0;
        $destroyed{graph}++;
        $graph_destroy->($ctx, $handle);
    };
    %destroyed = ();
    like dies { $kept->release }, qr/\Agraph failed\n\z/, 'a failed graph destroy is reported';
    is \%destroyed, { exec => 1 }, 'after the exec was destroyed';
    ok lives { $other->destroy }, 'destroy retries the graph';
    is \%destroyed, { graph => 1, exec => 1 }, 'each handle is destroyed once';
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

    # The driver links nothing from data that is not an object or archive,
    # without an error.
    like dies { $dev->link_code([ { object  => 'garbage' } ]) }, qr/Link input 0 is not an ELF object file/;
    like dies { $dev->link_code([ { library => 'garbage' } ]) }, qr/Link input 0 is not an ar archive/;
    my $fake = File::Temp->new(SUFFIX => '.o');
    print {$fake} 'garbage';
    close $fake;
    like dies { $dev->link_code([ { file => "$fake" } ]) }, qr/\Q$fake\E is not an ELF object file/;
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
