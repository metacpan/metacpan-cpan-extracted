use v5.40;
use Test2::V0;

use Config     ();
use File::Temp ();
use POSIX      ();
use FindBin;
use lib "$FindBin::Bin/lib";
use DriverAPITest qw(no_device_reason);
use CUDA::DriverAPI;

my $no_device = no_device_reason();
skip_all $no_device if defined $no_device;

my $dev = CUDA::DriverAPI->device;

my $program = $dev->compile(<<'CUDA');
extern "C" __global__ void scale(float *data, int n, double factor)
{
    int i = blockIdx.x * blockDim.x + threadIdx.x;
    if (i < n) data[i] *= (float)factor;
}
CUDA
my $scale = $program->kernel('scale');

subtest 'matching kernel arguments run' => sub {
    my $buffer = $dev->buffer(size => 8);
    $buffer->write_array([ 1, 2 ], type => 'f32');

    $scale->launch(grid => 1, block => 32, args => [ $buffer, [ i32 => 2 ], [ f64 => 3 ] ]);
    is $buffer->read_array(type => 'f32', dims => [2]), [ 3, 6 ];
};

subtest 'kernel arguments are checked against the kernel' => sub {

    # cuFuncGetParamInfo needs a CUDA 12.4 driver; older ones launch unchecked.
    skip_all 'the driver cannot report kernel parameters' unless $scale->{sizes};

    my $buffer = $dev->buffer(size => 8);
    $buffer->write_array([ 1, 2 ], type => 'f32');
    my @config = (grid => 1, block => 32);

    like dies { $scale->launch(@config, args => [ $buffer, [ i32 => 2 ] ]) }, qr/Kernel scale takes 3 arguments, got 2/;
    like dies { $scale->launch(@config, args => [ $buffer, [ i32 => 2 ], [ f32 => 3 ] ]) },
        qr/Argument 2 of scale is 4 bytes, the kernel parameter is 8 bytes/;
    like dies { $scale->launch(@config, args => [ $buffer, [ i64 => 2 ], [ f64 => 3 ] ]) },
        qr/Argument 1 of scale is 8 bytes, the kernel parameter is 4 bytes/, 'longer arguments are refused too';
    like dies { $scale->launch(@config, args => [ $buffer, [ i32 => 2 ], [ f64 => 3 ], [ i32 => 0 ] ]) },
        qr/Kernel scale takes 3 arguments, got 4/, 'and extra ones';
    is $buffer->read_array(type => 'f32', dims => [2]), [ 1, 2 ], 'nothing ran';
};

subtest 'without parameter sizes, short arguments still launch' => sub {
    my $unchecked = $program->kernel('scale');
    $unchecked->{sizes} = undef;    # as with a driver before CUDA 12.4
    my $buffer = $dev->buffer(size => 8);
    $buffer->write_array([ 1, 2 ], type => 'f32');
    my @lengths;
    {
        no warnings 'redefine';
        my $launch = \&CUDA::DriverAPI::_launch;
        local *CUDA::DriverAPI::_launch = sub (@args) {
            @lengths = map { length } @{ $args[2] };
            $launch->(@args);
        };
        ok lives {
            $unchecked->launch(grid => 1, block => 32, args => [ $buffer, [ i32 => 2 ], [ f32 => 1 ] ]);
            $dev->synchronize;
        }, 'a short argument launches';
    }
    is \@lengths, [ (32764) x 3 ], 'every argument is padded to the largest parameter size';
};

subtest 'numbers that C types cannot hold are refused' => sub {
    like dies { CUDA::DriverAPI->device('4294967296') }, qr/Invalid device ordinal: 4294967296 at \Q${\__FILE__}\E/,
        'not device 0 again';
    like dies { $dev->attribute('4294967297') },           qr/Unknown device attribute: 4294967297/;
    like dies { $dev->limit('4294967296') },               qr/Unknown limit: 4294967296/;
    like dies { $scale->attribute('4294967296') },         qr/Unknown kernel attribute: 4294967296/;
    like dies { $dev->stream(priority => '-2147483649') }, qr/Invalid priority: -2147483649/;
    ok lives { $dev->stream(priority => '-2147483648') }, 'the smallest int is a priority';
    like dies { $dev->wrap_buffer(ptr => '18446744073709551616', size => 1) },    qr/Invalid pointer/;
    like dies { $dev->wrap_buffer(ptr => 4096, size => '18446744073709551616') }, qr/Invalid buffer size/;

    my $ptr = $program->kernel('scale', signature => [qw(ptr i32 f64)]);
    like dies { $ptr->launch(grid => 1, block => 1, args => [ '18446744073709551616', 0, 1 ]) },
        qr/Argument 0 of scale must be a buffer or a device pointer/;

    # Reading more than a Perl string can hold croaks instead of aborting.
    my $huge = $dev->wrap_buffer(ptr => 4096, size => '18446744073709551615');
    like dies { $huge->read(size => '9223372036854775808') },  qr/Cannot allocate 9223372036854775808 bytes/;
    like dies { $huge->read(size => '18446744073709551615') }, qr/Cannot allocate 18446744073709551615 bytes/;
    like dies { $huge->read(size => '4611686018427387904') },
        qr/Out of memory: cannot allocate 4611686018427387904 bytes/, 'more than the host has';
    like dies { $huge->read_array(type => 'u8', dims => ['4611686018427387904']) },
        qr/Out of memory: cannot allocate 4611686018427387904 bytes for the data read/, 'read_array too';
    like dies { $huge->read_array(type => 'u64', dims => ['2305843009213693952']) },
        qr/Array is too large/, 'and its byte count does not wrap';

    like dies { $scale->max_active_blocks(block => 32, shared => 4294967296) },
        qr/Invalid shared memory size: 4294967296/;
    like dies { $scale->suggested_block_size(shared => 4294967296) }, qr/Invalid shared memory size: 4294967296/;
    ok lives { $scale->max_active_blocks(block => 32, shared => 0) }, 'within range';
};

subtest 'string arguments' => sub {
    my $line   = qr/ at \Q${\__FILE__}\E line \d+\.$/;
    my $wide   = "\x{263a}";
    my $buffer = $dev->buffer(size => 8);
    like dies { $buffer->write($wide) },       qr/Wide character in subroutine entry$line/, 'write names the caller';
    like dies { $dev->buffer(data => $wide) }, qr/Wide character in subroutine entry$line/, 'buffer';
    like dies { $dev->host_buffer(data => $wide) }, qr/Wide character in subroutine entry$line/, 'host_buffer';
    like dies { $dev->host_buffer(size => 8)->write($wide) }, qr/Wide character in subroutine entry$line/,
        'host buffer write';
    like dies { $dev->load($wide) },                     qr/Wide character in subroutine entry$line/, 'load';
    like dies { $dev->link_code([ { ptx => $wide } ]) }, qr/Wide character in subroutine entry$line/, 'link_code';

    like dies { $dev->compile(undef) },            qr/The source is required$line/;
    like dies { $dev->compile("int x;\0junk") },   qr/The source cannot contain a NUL byte/;
    like dies { $program->kernel("scale\0junk") }, qr/A kernel name cannot contain a NUL byte/;
    like dies { $program->global("x\0junk") },     qr/A variable name cannot contain a NUL byte/;
    like dies { $dev->compile('int x;', name_expressions => ["f\0x"]) },
        qr/A name expression cannot contain a NUL byte$line/;
    like dies { $dev->compile('int x;', name => "a\0b") },             qr/The name cannot contain a NUL byte$line/;
    like dies { $dev->compile('int x;', options => ["-G\0-O3"]) },     qr/An option cannot contain a NUL byte$line/;
    like dies { $dev->link_code([ { source => "int x;\0" } ]) },       qr/The source cannot contain a NUL byte$line/;
    like dies { $dev->link_code([ { ptx => 'x', name => "a\0b" } ]) }, qr/The name cannot contain a NUL byte$line/;
    like dies { $dev->load('x', lowered_names => { f => "_Z1fv\0x" }) },
        qr/The lowered name of f cannot contain a NUL byte$line/;
    like dies { $buffer->read_array(type => "u8\0junk", dims => [1]) }, qr/Unknown array element type/;
    like dies { $buffer->write_array([1], type => "u8\0junk") },        qr/Unknown array element type/;
    like dies { $buffer->write(undef) },                                qr/No data to write$line/;

    my $stream = $dev->stream;
    like dies { $stream->record('x') },                 qr/Expected a CUDA::DriverAPI::Event$line/;
    like dies { $stream->record(bless {}, 'Foreign') }, qr/Expected a CUDA::DriverAPI::Event/;

    # A path is used as Perl stores it, as for file tests.
    my $dir  = File::Temp->newdir;
    my $path = "$dir/\x{e9}.ptx";
    utf8::upgrade($path);    # as with `use utf8` and a literal name
    my $ptx = $dev->compile('extern "C" __global__ void k() {}',
        options => [ '--gpu-architecture=compute_80', '--relocatable-device-code=true' ])->image;
    open my $fh, '>:raw', $path or die "$path: $!";
    print {$fh} $ptx;
    close $fh;
    ok lives { $dev->link_code([ { file => $path } ])->kernel('k') }, 'link_code finds a non-ASCII file';
};

subtest 'views of views stay usable when a view is freed' => sub {
    my $buffer = $dev->buffer(size => 64)->fill(7);
    my $view   = $buffer->slice(0, 32);
    my $inner  = $view->slice(0, 16);
    ok $view->free, 'the view is detached';
    is length $inner->read, 16, 'a slice of it still reads the memory';

    my $globals = $dev->compile('__device__ int gvar[4];');
    my $global  = $globals->global('gvar');
    my $part    = $global->slice(0, 4);
    $global->free;
    is length $part->read, 4, 'a slice of a freed global variable';
    $globals->release;
    like dies { $part->read }, qr/The program has already been released/, q{until the program is released};

    my $wrapped = $dev->wrap_buffer(ptr => $buffer->ptr, size => 64);
    my $piece   = $wrapped->slice(8, 8);
    $wrapped->free;
    is length $piece->read, 8, 'a slice of a freed wrapped buffer';
    $buffer->free;
    like dies { $inner->read }, qr/The buffer has already been freed/, 'the owner still decides';
};

subtest 'state checks' => sub {
    my $line = qr/ at \Q${\__FILE__}\E line \d+\.$/;
    my $gone = CUDA::DriverAPI->device;
    $gone->destroy;
    like dies {
        $gone->with_stream($dev->stream, sub { 1 })
    }, qr/The device has already been destroyed$line/;

    # A misshaped into croaks before anything changes.
    my $buffer = $dev->buffer(size => 16);
    $buffer->write_array([ [ 1, 2 ], [ 3, 4 ] ], type => 'i32', rank => 2);
    my $into = [ [ 9, 9 ], 'x' ];
    like dies { $buffer->read_array(type => 'i32', dims => [ 2, 2 ], into => $into) },
        qr/Element \[1\] is not an array reference/;
    is $into, [ [ 9, 9 ], 'x' ], 'into is untouched';
    my @row = (9, 9);
    Internals::SvREADONLY($row[1], 1);
    my $fixed = [ [ 9, 9 ], \@row ];
    like dies { $buffer->read_array(type => 'i32', dims => [ 2, 2 ], into => $fixed) },
        qr/Element \[1\]\[1\] of into is read-only/;
    is $fixed->[0], [ 9, 9 ], 'also with a read-only element';

    # A read-only array of the right length is filled in place.
    my @readonly = (0, 0);
    Internals::SvREADONLY(@readonly, 1);
    is $buffer->read_array(type => 'i32', dims => [2], into => \@readonly), [ 1, 2 ], 'read-only array';
    is \@readonly,                                                          [ 1, 2 ], 'filled';
    my @short = (0);
    Internals::SvREADONLY(@short, 1);
    like dies { $buffer->read_array(type => 'i32', dims => [2], into => \@short) },
        qr/Modification of a read-only array in into/, 'but not resized';
    my @undef_row = (undef);
    Internals::SvREADONLY($undef_row[0], 1);
    like dies { $buffer->read_array(type => 'i32', dims => [ 1, 2 ], into => \@undef_row) },
        qr/Element \[0\] of into is read-only/, 'nor a read-only undef row replaced';
    my @sparse;
    $sparse[1] = 0;
    Internals::SvREADONLY(@sparse, 1);
    like dies { $buffer->read_array(type => 'i32', dims => [2], into => \@sparse) },
        qr/Element \[0\] of into is read-only/, 'nor a missing element stored';
    is \@sparse, [ undef, 0 ], 'untouched';
    my @rows;
    $rows[1] = [ 0, 0 ];
    Internals::SvREADONLY(@rows, 1);
    like dies { $buffer->read_array(type => 'i32', dims => [ 2, 2 ], into => \@rows) },
        qr/Element \[0\] of into is read-only/, 'also a missing row';

    # f32 from an integer beyond 2**53 rounds once.
    my $big = 1152921573326323713;    # 2**60 + 2**36 + 1, an integer
    $buffer->write_array([$big], type => 'f32');
    is unpack('f', $buffer->read(size => 4)), unpack('f', pack 'f', 2**60 + 2**37), 'write_array';
    $buffer->fill($big, type => 'f32');
    is unpack('f', $buffer->read(size => 4)), unpack('f', pack 'f', 2**60 + 2**37), 'fill';
    $buffer->write_array(["$big"], type => 'f32');
    is unpack('f', $buffer->read(size => 4)), unpack('f', pack 'f', 2**60 + 2**37), 'an integer string';
    $buffer->write_array(["-$big"], type => 'f32');
    is unpack('f', $buffer->read(size => 4)), unpack('f', pack 'f', -(2**60 + 2**37)), 'a negative one';
};

subtest 'empty arrays have a bounded number of rows' => sub {
    my $buffer = $dev->buffer(size => 4);

    is $buffer->read_array(type => 'f32', dims => [ 3, 0 ]),                    [ [], [], [] ], 'a few empty rows';
    is scalar @{ $buffer->read_array(type => 'f32', dims => [ 100, 100, 0 ]) }, 100, 'up to 65536 for a small buffer';
    is $buffer->read_array(type => 'f32', dims => [ 0, 1_000_000_000 ]),        [],  'no rows';
    like dies { $buffer->read_array(type => 'f32', dims => [ 1_000_000_000, 0 ]) },
        qr/dims \[1000000000 0\] describe 1000000000 empty rows, more than the limit of 65536/;
    like dies { $buffer->read_array(type => 'f32', dims => [ 1_000_000_000, 0, 5 ]) },
        qr/describe 1000000000 empty rows/, 'a zero in the middle';

    my $large = $dev->buffer(size => 100_000);
    is scalar @{ $large->read_array(type => 'u8', dims => [ 100_000, 0 ]) }, 100_000, 'one row per byte';
};

subtest 'a forked child leaves the parent\'s objects alone' => sub {
    my $buffer = $dev->buffer(size => 8);
    $buffer->write_array([ 1, 2 ], type => 'f32');
    my $stderr = File::Temp->new;

    my $pid = fork // die "fork: $!";
    if ($pid == 0) {
        open STDERR, '>&', $stderr or die $!;
        my $error = dies { $buffer->read };
        print STDERR "unexpected: ", $error // 'no error', "\n"
            unless ($error // '') =~ /CUDA objects cannot be used in a forked child process/;
        undef $buffer;
        undef $program;
        undef $scale;
        $dev->destroy;
        POSIX::_exit(0);    # skip Test2's END blocks in the child
    }
    waitpid $pid, 0;
    is $?,                                                                    0,  'the child exited cleanly';
    is do { local $/; open my $fh, '<', $stderr->filename or die $!; <$fh> }, '', 'nothing on its STDERR';

    is $buffer->read_array(type => 'f32', dims => [2]), [ 1, 2 ], 'the parent\'s buffer still works';
    $scale->launch(grid => 1, block => 32, args => [ $buffer, [ i32 => 2 ], [ f64 => 2 ] ]);
    is $buffer->read_array(type => 'f32', dims => [2]), [ 2, 4 ], 'and so does its program';
};

subtest 'a child forked inside a capture ends nothing' => sub {
    my $stream = $dev->stream;
    my $stderr = File::Temp->new;
    my $child;
    my $graph = eval {
        $stream->capture(sub { $child = fork // die "fork: $!" });
    };
    if (defined $child && $child == 0) {

        # The child leaves the capture code too, and must not end the
        # parent's capture.
        open STDERR, '>&', $stderr or die $!;
        print STDERR "unexpected: ", $@ || 'no error', "\n"
            unless $@ =~ /CUDA objects cannot be used in a forked child process/;
        POSIX::_exit(0);
    }
    waitpid $child, 0;
    is $?,                                                                    0,  'the child exited cleanly';
    is do { local $/; open my $fh, '<', $stderr->filename or die $!; <$fh> }, '', 'nothing on its STDERR';
    ok lives { $graph->launch(stream => $stream); $stream->synchronize }, 'the parent\'s capture is intact';
};

subtest 'threads started inside with_stream or capture' => sub {
    skip_all 'no ithreads' unless $Config::Config{useithreads} && eval { require threads; 1 };
    my $work = sub {
        threads->create(
            sub {
                my $d = CUDA::DriverAPI->device;
                my $r = eval {
                    my $b = $d->buffer(size => 4);
                    $b->fill(0);
                    join ',', defined $d->current_stream ? 'stream' : 'none', unpack 'i', $b->read;
                };
                $r // $@;
            }
        )->join;
    };
    is $dev->with_stream($dev->stream, $work), 'none,0', 'no current stream in the thread';

    # The driver refuses context-wide synchronization from any thread during
    # a capture, so the thread keeps the capture's restrictions.
    my $result;
    ok lives {
        $dev->stream->capture(sub { $result = $work->() })
    }, 'the capture survives';
    like $result, qr/Allocating is not allowed during a capture/;
};

done_testing;
